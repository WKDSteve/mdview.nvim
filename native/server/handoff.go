package main

// Reuse of a preview tab whose session ended. The tab waits for a new relay on
// its own origin and connects to /handoff; the next Neovim session claims it
// and sends it the URL of that session.
//
// The old token never leaves the tab: whoever holds the port after the relay
// ended would otherwise learn it and could claim the next session with it. The
// tab names itself by SHA-256("id:"+old) and gets the new URL encrypted with
// SHA-256("key:"+old), which Neovim hands to its relay when it claims. The
// Origin check keeps web pages out; it proves nothing about local programs.

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"strings"
	"sync"
	"time"

	"nhooyr.io/websocket"

	"github.com/WKDSteve/mdview.nvim/native/server/internal/relay"
)

const (
	maxTabIDBytes    = sha256.Size * 2
	maxWaitingTabs   = 16
	handoffHelloWait = 10 * time.Second
)

type waitingTab struct {
	id  string
	url chan string // closed when the tab is dropped from the list
}

type handoffHub struct {
	mu      sync.Mutex
	waiting []*waitingTab
}

// add keeps tab. A full list drops the oldest one and ends its connection, so
// that a real tab asks again.
func (h *handoffHub) add(tab *waitingTab) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if len(h.waiting) >= maxWaitingTabs {
		close(h.waiting[0].url)
		h.waiting = h.waiting[1:]
	}
	h.waiting = append(h.waiting, tab)
}

func (h *handoffHub) remove(tab *waitingTab) {
	h.mu.Lock()
	defer h.mu.Unlock()
	for i, t := range h.waiting {
		if t == tab {
			h.waiting = append(h.waiting[:i], h.waiting[i+1:]...)
			return
		}
	}
}

// seal encrypts text with AES-256-GCM: base64(nonce || ciphertext).
func seal(key []byte, text string) (string, error) {
	block, err := aes.NewCipher(key)
	if err != nil {
		return "", err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return "", err
	}
	nonce := make([]byte, gcm.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return "", err
	}
	return base64.StdEncoding.EncodeToString(gcm.Seal(nonce, nonce, []byte(text), nil)), nil
}

// claim hands url, sealed for it, to the newest waiting tab of an accepted
// session (id -> key) and forgets it, so one tab is claimed once.
func (h *handoffHub) claim(accept map[string][]byte, url string) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	for i := len(h.waiting) - 1; i >= 0; i-- {
		tab := h.waiting[i]
		key, ok := accept[tab.id]
		if !ok {
			continue
		}
		sealed, err := seal(key, url)
		if err != nil {
			return false
		}
		h.waiting = append(h.waiting[:i], h.waiting[i+1:]...)
		tab.url <- sealed
		return true
	}
	return false
}

// handleHandoff serves both ends: GET is the waiting tab (a WebSocket whose
// first message is its id), POST is Neovim claiming one
// (?accept=<id.key,...>&url=<query of the new preview URL>).
func handleHandoff(hub *handoffHub, token string, port int) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		switch r.Method {
		case http.MethodPost:
			q := r.URL.Query()
			if !relay.ValidToken(token, q.Get("token")) {
				http.Error(w, "forbidden", http.StatusForbidden)
				return
			}
			url := q.Get("url")
			if !strings.HasPrefix(url, "?") {
				http.Error(w, "url must be a query string", http.StatusBadRequest)
				return
			}
			accept := map[string][]byte{}
			for _, pair := range strings.Split(q.Get("accept"), ",") {
				id, hexKey, _ := strings.Cut(pair, ".")
				key, err := hex.DecodeString(hexKey)
				if err == nil && len(id) == sha256.Size*2 && len(key) == sha256.Size {
					accept[id] = key
				}
			}
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode(map[string]bool{"taken": hub.claim(accept, url)})
		case http.MethodGet:
			serveWaitingTab(hub, port, w, r)
		default:
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		}
	}
}

func serveWaitingTab(hub *handoffHub, port int, w http.ResponseWriter, r *http.Request) {
	if !relay.IsAllowedOrigin(r.Header.Get("Origin"), port) {
		http.Error(w, "forbidden origin", http.StatusForbidden)
		return
	}
	c, err := websocket.Accept(w, r, &websocket.AcceptOptions{
		OriginPatterns: []string{"*"}, // Origin already validated above
	})
	if err != nil {
		return
	}
	defer c.CloseNow()
	c.SetReadLimit(maxTabIDBytes)

	hello, cancel := context.WithTimeout(r.Context(), handoffHelloWait)
	_, id, err := c.Read(hello)
	cancel()
	if err != nil || len(id) != maxTabIDBytes {
		return
	}
	tab := &waitingTab{id: string(id), url: make(chan string, 1)}
	hub.add(tab)
	defer hub.remove(tab)

	// Done when the tab goes away; it sends nothing else.
	ctx := c.CloseRead(r.Context())
	select {
	case url, ok := <-tab.url:
		if !ok {
			return
		}
		_ = c.Write(ctx, websocket.MessageText, []byte(url))
		_ = c.Close(websocket.StatusNormalClosure, "claimed")
	case <-ctx.Done():
	}
}

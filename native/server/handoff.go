package main

// Reuse of a preview tab whose session ended. The tab waits for a new relay on
// its own origin and connects to /handoff; the next Neovim session claims it
// and sends it the URL of that session.
//
// The new session token goes only to a connection that (1) comes from our own
// origin, so no other web page can ask, and (2) shows the token of the ended
// session: the Origin header alone can be forged by any local program. Neovim
// names the sessions it accepts by the SHA-256 of their tokens.

import (
	"context"
	"crypto/sha256"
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
	maxOldTokenBytes = 256
	maxWaitingTabs   = 16
	handoffHelloWait = 10 * time.Second
)

type waitingTab struct {
	hash string
	url  chan string
}

type handoffHub struct {
	mu      sync.Mutex
	waiting []*waitingTab
}

// add keeps tab, dropping the oldest one when the list is full.
func (h *handoffHub) add(tab *waitingTab) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if len(h.waiting) >= maxWaitingTabs {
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

// claim hands url to the newest waiting tab of an accepted session and forgets
// it, so one tab is claimed once.
func (h *handoffHub) claim(accept map[string]bool, url string) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	for i := len(h.waiting) - 1; i >= 0; i-- {
		tab := h.waiting[i]
		if accept[tab.hash] {
			h.waiting = append(h.waiting[:i], h.waiting[i+1:]...)
			tab.url <- url
			return true
		}
	}
	return false
}

// handleHandoff serves both ends: GET is the waiting tab (a WebSocket whose
// first message is its old token), POST is Neovim claiming one
// (?accept=<hash,...>&url=<query of the new preview URL>).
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
			accept := map[string]bool{}
			for _, hash := range strings.Split(q.Get("accept"), ",") {
				if len(hash) == sha256.Size*2 {
					accept[hash] = true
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
	c.SetReadLimit(maxOldTokenBytes)

	hello, cancel := context.WithTimeout(r.Context(), handoffHelloWait)
	_, old, err := c.Read(hello)
	cancel()
	if err != nil || len(old) == 0 {
		return
	}
	sum := sha256.Sum256(old)
	tab := &waitingTab{hash: hex.EncodeToString(sum[:]), url: make(chan string, 1)}
	hub.add(tab)
	defer hub.remove(tab)

	// Done when the tab goes away; it sends nothing else.
	ctx := c.CloseRead(r.Context())
	select {
	case url := <-tab.url:
		_ = c.Write(ctx, websocket.MessageText, []byte(url))
		_ = c.Close(websocket.StatusNormalClosure, "claimed")
	case <-ctx.Done():
	}
}

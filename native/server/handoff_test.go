package main

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strconv"
	"strings"
	"testing"
	"time"

	"nhooyr.io/websocket"
)

func sum(text string) []byte {
	s := sha256.Sum256([]byte(text))
	return s[:]
}

func unseal(t *testing.T, key []byte, sealed []byte) string {
	t.Helper()
	raw, err := base64.StdEncoding.DecodeString(string(sealed))
	if err != nil {
		t.Fatalf("not sealed: %q", sealed)
	}
	block, _ := aes.NewCipher(key)
	gcm, _ := cipher.NewGCM(block)
	plain, err := gcm.Open(nil, raw[:gcm.NonceSize()], raw[gcm.NonceSize():], nil)
	if err != nil {
		t.Fatal(err)
	}
	return string(plain)
}

func TestHandoffDropsTheOldestTabByEndingIt(t *testing.T) {
	hub := &handoffHub{}
	first := &waitingTab{id: "first", url: make(chan string, 1)}
	hub.add(first)
	for i := 0; i < maxWaitingTabs; i++ {
		hub.add(&waitingTab{url: make(chan string, 1)})
	}
	select {
	case _, ok := <-first.url:
		if ok {
			t.Fatal("the dropped tab got a URL")
		}
	default:
		t.Fatal("the dropped tab is left hanging")
	}
}

func TestHandoffGivesTheURLOnlyToTheTabOfAnAcceptedSession(t *testing.T) {
	hub := &handoffHub{}
	var handler http.HandlerFunc
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { handler(w, r) }))
	defer srv.Close()
	_, portText, _ := net.SplitHostPort(srv.Listener.Addr().String())
	port, _ := strconv.Atoi(portText)
	handler = handleHandoff(hub, "new-token", port)
	origin := "http://127.0.0.1:" + portText
	wsURL := "ws" + strings.TrimPrefix(srv.URL, "http") + "/handoff"

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	dial := func(from string) (*websocket.Conn, error) {
		c, _, err := websocket.Dial(ctx, wsURL, &websocket.DialOptions{
			HTTPHeader: http.Header{"Origin": []string{from}},
		})
		return c, err
	}
	if _, err := dial("http://evil.example"); err == nil {
		t.Fatal("a foreign origin was accepted")
	}

	tab, err := dial(origin)
	if err != nil {
		t.Fatal(err)
	}
	defer tab.CloseNow()
	if err := tab.Write(ctx, websocket.MessageText, []byte(hex.EncodeToString(sum("id:old-token")))); err != nil {
		t.Fatal(err)
	}

	claim := func(token, accepted string) string {
		q := url.Values{
			"token":  {token},
			"accept": {hex.EncodeToString(sum("id:"+accepted)) + "." + hex.EncodeToString(sum("key:"+accepted))},
			"url":    {"?key=a&token=new-token"},
		}
		rec := httptest.NewRecorder()
		handler(rec, httptest.NewRequest(http.MethodPost, "/handoff?"+q.Encode(), nil))
		return strings.TrimSpace(rec.Body.String())
	}

	waiting := func() int {
		hub.mu.Lock()
		defer hub.mu.Unlock()
		return len(hub.waiting)
	}
	for i := 0; waiting() == 0 && i < 500; i++ {
		time.Sleep(10 * time.Millisecond)
	}

	if got := claim("wrong", "old-token"); got != "forbidden" {
		t.Fatalf("claim without the session token: %q", got)
	}
	if got := claim("new-token", "another-session"); got != `{"taken":false}` {
		t.Fatalf("claim for another session: %q", got)
	}
	if got := claim("new-token", "old-token"); got != `{"taken":true}` {
		t.Fatalf("claim: %q", got)
	}
	_, msg, err := tab.Read(ctx)
	if err != nil || strings.Contains(string(msg), "new-token") {
		t.Fatalf("the tab got %q, %v", msg, err)
	}
	if got := unseal(t, sum("key:old-token"), msg); got != "?key=a&token=new-token" {
		t.Fatalf("the tab reads %q", got)
	}
	if got := claim("new-token", "old-token"); got != `{"taken":false}` {
		t.Fatalf("a tab was claimed twice: %q", got)
	}
}

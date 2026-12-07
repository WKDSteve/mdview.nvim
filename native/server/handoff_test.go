package main

import (
	"context"
	"crypto/sha256"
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
	if err := tab.Write(ctx, websocket.MessageText, []byte("old-token")); err != nil {
		t.Fatal(err)
	}

	claim := func(token, accepted string) string {
		sum := sha256.Sum256([]byte(accepted))
		q := url.Values{
			"token":  {token},
			"accept": {hex.EncodeToString(sum[:])},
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
	if err != nil || string(msg) != "?key=a&token=new-token" {
		t.Fatalf("the tab got %q, %v", msg, err)
	}
	if got := claim("new-token", "old-token"); got != `{"taken":false}` {
		t.Fatalf("a tab was claimed twice: %q", got)
	}
}

package main

// handleControl tests: the size cap. The bars of Neovim tabs and buffers
// (lua/mdview/core/tab_bar.lua) send their lists as one control message, a few
// KiB with a dozen buffers; a body over the cap must be refused, never cut and
// broadcast as broken JSON.

import (
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/WKDSteve/mdview.nvim/native/server/internal/relay"
)

func controlRequest(body string) *http.Request {
	return httptest.NewRequest(http.MethodPost, "/control?token="+testToken+"&key=/doc/a.md", strings.NewReader(body))
}

// barsBody is a control message as the buffer and group bars send it for n buffers.
func barsBody(n int) string {
	entries := make([]string, n)
	for i := range entries {
		entries[i] = fmt.Sprintf(`{"id":%d,"name":"projekt-notizen-%02d.md","md":true,"modified":false,"current":false}`, i+1, i+1)
	}
	list := "[" + strings.Join(entries, ",") + "]"
	return `{"tabs":false,"buffers":` + list + `,"groups":[{"id":1,"nr":1,"current":true,"buffers":` + list + `}]}`
}

func TestHandleControl_BroadcastsTheBarsOfManyBuffersWhole(t *testing.T) {
	registry := relay.NewRegistry()
	c := &recordingConn{}
	registry.Join("/doc/a.md", c)
	body := barsBody(200) // MAX_BUFS of tab_bar.lua
	w := httptest.NewRecorder()
	handleControl(registry, testToken).ServeHTTP(w, controlRequest(body))
	if w.Code != http.StatusNoContent {
		t.Fatalf("expected 204, got %d: %s", w.Code, w.Body.String())
	}
	if len(c.received) != 1 || c.received[0] != controlMessagePrefix+body {
		t.Fatalf("expected the whole %d-byte body, got %d message(s) of %v bytes", len(body), len(c.received), lengths(c.received))
	}
}

func TestHandleControl_RefusesABodyOverTheCapInsteadOfCuttingIt(t *testing.T) {
	registry := relay.NewRegistry()
	c := &recordingConn{}
	registry.Join("/doc/a.md", c)
	w := httptest.NewRecorder()
	handleControl(registry, testToken).ServeHTTP(w, controlRequest(strings.Repeat("x", maxControlBodyBytes+1)))
	if w.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("expected 413, got %d", w.Code)
	}
	if len(c.received) != 0 {
		t.Fatalf("a refused body must not reach a tab, got %v bytes", lengths(c.received))
	}
}

func lengths(msgs []string) []int {
	out := make([]int, len(msgs))
	for i, m := range msgs {
		out[i] = len(m)
	}
	return out
}

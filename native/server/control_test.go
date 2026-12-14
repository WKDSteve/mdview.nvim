package main

// handleControl tests: the size cap. The bars of Neovim tabs and buffers
// (lua/mdview/core/tab_bar.lua) send their lists as one control message, a few
// KiB with a dozen buffers; a body over the cap must be refused, never cut and
// broadcast as broken JSON. And the answer: which tabs got the control, so
// Neovim sends it again only for a tab that missed it.

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/WKDSteve/mdview.nvim/native/server/internal/relay"
)

func controlRequest(body string) *http.Request {
	return controlRequestQuery(body, "")
}

func controlRequestQuery(body, extra string) *http.Request {
	return httptest.NewRequest(http.MethodPost, "/control?token="+testToken+"&key=/doc/a.md"+extra, strings.NewReader(body))
}

// reachedTabs decodes the answer of /control.
func reachedTabs(t *testing.T, w *httptest.ResponseRecorder) []uint64 {
	t.Helper()
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", w.Code, w.Body.String())
	}
	var answer struct {
		Tabs []uint64 `json:"tabs"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &answer); err != nil || answer.Tabs == nil {
		t.Fatalf("expected {\"tabs\":[...]}, got %q (%v)", w.Body.String(), err)
	}
	return answer.Tabs
}

type failingConn struct{}

func (failingConn) Send([]byte) error { return fmt.Errorf("gone") }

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
	reachedTabs(t, w)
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

// Neovim keeps a control sent while a new tab connects; the answer tells it
// whether that tab got it after all.
func TestHandleControl_AnswersTheTabsItReached(t *testing.T) {
	registry := relay.NewRegistry()
	w := httptest.NewRecorder()
	handleControl(registry, testToken).ServeHTTP(w, controlRequest(`{"sourceView":"toggle"}`))
	if got := reachedTabs(t, w); len(got) != 0 {
		t.Fatalf("no tab yet, expected [], got %v", got)
	}

	a, b := &recordingConn{}, &recordingConn{}
	registry.Join("/doc/a.md", a)
	registry.Join("/doc/b.md", &recordingConn{})
	registry.Join("/doc/a.md", failingConn{})
	registry.Join("/doc/a.md", b)
	w = httptest.NewRecorder()
	handleControl(registry, testToken).ServeHTTP(w, controlRequest(`{"zoom":1.5}`))
	if got := fmt.Sprint(reachedTabs(t, w)); got != "[1 4]" {
		t.Fatalf("expected the tabs 1 and 4 of the room (3 failed), got %s", got)
	}
	if len(a.received) != 1 || len(b.received) != 1 {
		t.Fatalf("expected one message each, got %d and %d", len(a.received), len(b.received))
	}
}

// A second tab in the same room: the control sent again for the new tab must
// not reach the old one twice ("toggle" twice undoes itself).
func TestHandleControl_AfterReachesOnlyTheNewerTabs(t *testing.T) {
	registry := relay.NewRegistry()
	old, fresh := &recordingConn{}, &recordingConn{}
	registry.Join("/doc/a.md", old)
	registry.Join("/doc/a.md", fresh)
	w := httptest.NewRecorder()
	handleControl(registry, testToken).ServeHTTP(w, controlRequestQuery(`{"sourceView":"toggle"}`, "&after=1"))
	if got := fmt.Sprint(reachedTabs(t, w)); got != "[2]" {
		t.Fatalf("expected only tab 2, got %s", got)
	}
	if len(old.received) != 0 || len(fresh.received) != 1 {
		t.Fatalf("expected 0 and 1 messages, got %d and %d", len(old.received), len(fresh.received))
	}

	w = httptest.NewRecorder()
	handleControl(registry, testToken).ServeHTTP(w, controlRequestQuery(`{}`, "&after=x"))
	if w.Code != http.StatusBadRequest || len(fresh.received) != 1 {
		t.Fatalf("a bad after must be refused unsent, got %d", w.Code)
	}
}

// /attach tells Neovim the newest tab of each room before it opens another.
func TestHandleAttach_ReportsTheNewestTabOfEachRoom(t *testing.T) {
	registry := relay.NewRegistry()
	registry.Join("/doc/a.md", &recordingConn{})
	registry.Join("/doc/b.md", &recordingConn{})
	registry.Join("/doc/a.md", &recordingConn{})
	rec := httptest.NewRecorder()
	handleAttach(nil, registry, testToken)(rec, httptest.NewRequest(http.MethodGet, "/attach?token="+testToken, nil))
	var st relay.Status
	if err := json.Unmarshal(rec.Body.Bytes(), &st); err != nil {
		t.Fatal(err)
	}
	if st.TabSeq["/doc/a.md"] != 3 || st.TabSeq["/doc/b.md"] != 2 || len(st.TabSeq) != 2 {
		t.Fatalf("tabSeq = %v", st.TabSeq)
	}
}

func lengths(msgs []string) []int {
	out := make([]int, len(msgs))
	for i, m := range msgs {
		out[i] = len(m)
	}
	return out
}

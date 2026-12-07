package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/WKDSteve/mdview.nvim/native/server/internal/relay"
)

func TestEventsDrainsEveryQueueOnce(t *testing.T) {
	src := eventSources{
		nav:    relay.NewNavQueue(),
		toggle: relay.NewToggleQueue(),
		field:  relay.NewFieldQueue(),
		edit:   relay.NewEditQueue(),
		scroll: relay.NewScrollBox(),
	}
	src.nav.Push(relay.NavRequest{Key: "/a.md", Href: "b.md"})
	src.toggle.Push(relay.ToggleRequest{Key: "/a.md", Line: 3, Checked: true})
	src.scroll.Set(relay.ScrollHint{Key: "/a.md", Ratio: 0.5})
	handler := handleEvents(src, "tok")

	get := func(url string) *httptest.ResponseRecorder {
		rec := httptest.NewRecorder()
		handler(rec, httptest.NewRequest(http.MethodGet, url, nil))
		return rec
	}

	if code := get("/events?token=nope").Code; code != http.StatusForbidden {
		t.Fatalf("wrong token: got %d", code)
	}
	rec := httptest.NewRecorder()
	handler(rec, httptest.NewRequest(http.MethodPost, "/events?token=tok", nil))
	if rec.Code != http.StatusMethodNotAllowed {
		t.Fatalf("POST: got %d", rec.Code)
	}

	var first eventsResponse
	if err := json.Unmarshal(get("/events?token=tok").Body.Bytes(), &first); err != nil {
		t.Fatal(err)
	}
	if len(first.Nav) != 1 || len(first.Toggle) != 1 || first.Toggle[0].Line != 3 ||
		first.Scrollback == nil || first.Scrollback.Ratio != 0.5 {
		t.Fatalf("unexpected answer: %+v", first)
	}

	var second eventsResponse
	if err := json.Unmarshal(get("/events?token=tok").Body.Bytes(), &second); err != nil {
		t.Fatal(err)
	}
	if second.Nav != nil || second.Toggle != nil || second.Scrollback != nil {
		t.Fatalf("the queues were not emptied: %+v", second)
	}
}

func TestNavTakesOnlyTheNewIntent(t *testing.T) {
	queue := relay.NewNavQueue()
	handler := handleNav(queue, "tok")
	for _, url := range []string{"/nav?token=tok&key=k&intent=new", "/nav?token=tok&key=k&intent=bogus"} {
		rec := httptest.NewRecorder()
		handler(rec, httptest.NewRequest(http.MethodPost, url, strings.NewReader("b.md")))
		if rec.Code != http.StatusNoContent {
			t.Fatalf("%s: %d", url, rec.Code)
		}
	}
	got := queue.Drain()
	if len(got) != 2 || got[0].Intent != "new" || got[1].Intent != "" {
		t.Fatalf("unexpected queue: %+v", got)
	}
}

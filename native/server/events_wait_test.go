package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/WKDSteve/mdview.nvim/native/server/internal/relay"
)

func waitSources(tabs int) eventSources {
	return eventSources{
		nav:    relay.NewNavQueue(),
		toggle: relay.NewToggleQueue(),
		field:  relay.NewFieldQueue(),
		edit:   relay.NewEditQueue(),
		scroll: relay.NewScrollBox(),
		cursor: relay.NewCursorBox(),
		tabs:   func() int { return tabs },
		queued: newBell(),
	}
}

func askEvents(t *testing.T, src eventSources, ctx context.Context, url string) <-chan *httptest.ResponseRecorder {
	t.Helper()
	done := make(chan *httptest.ResponseRecorder, 1)
	go func() {
		rec := httptest.NewRecorder()
		handleEvents(src, "tok")(rec, httptest.NewRequest(http.MethodGet, url, nil).WithContext(ctx))
		done <- rec
	}()
	return done
}

func answer(t *testing.T, done <-chan *httptest.ResponseRecorder) (eventsResponse, string) {
	t.Helper()
	select {
	case rec := <-done:
		var res eventsResponse
		body := rec.Body.String()
		if body != "" {
			if err := json.Unmarshal([]byte(body), &res); err != nil {
				t.Fatal(err)
			}
		}
		return res, body
	case <-time.After(5 * time.Second):
		t.Fatal("no answer")
		return eventsResponse{}, ""
	}
}

func stillOpen(t *testing.T, done <-chan *httptest.ResponseRecorder) {
	t.Helper()
	select {
	case rec := <-done:
		t.Fatalf("answered early: %s", rec.Body.String())
	case <-time.After(150 * time.Millisecond):
	}
}

func TestEventsWaitAnswersWhenSomethingIsQueued(t *testing.T) {
	src := waitSources(1)
	done := askEvents(t, src, context.Background(), "/events?token=tok&wait=20000")
	stillOpen(t, done)
	post := src.queued.ringing(handleNav(src.nav, "tok"))
	post(httptest.NewRecorder(), httptest.NewRequest(http.MethodPost, "/nav?token=tok&key=k", strings.NewReader("b.md")))
	res, _ := answer(t, done)
	if len(res.Nav) != 1 || !res.Waited {
		t.Fatalf("unexpected answer: %+v", res)
	}
}

func TestEventsWaitAnswersAtOnce(t *testing.T) {
	// no tab: nothing can queue
	res, _ := answer(t, askEvents(t, waitSources(0), context.Background(), "/events?token=tok&wait=20000"))
	if res.Tabs != 0 || !res.Waited {
		t.Fatalf("no tab: %+v", res)
	}
	// an older plugin does not say `wait`
	res, body := answer(t, askEvents(t, waitSources(1), context.Background(), "/events?token=tok"))
	if res.Waited || strings.Contains(body, "waited") {
		t.Fatalf("without wait: %s", body)
	}
	// something is there already
	src := waitSources(1)
	src.toggle.Push(relay.ToggleRequest{Key: "/a.md", Line: 3, Checked: true})
	res, _ = answer(t, askEvents(t, src, context.Background(), "/events?token=tok&wait=20000"))
	if len(res.Toggle) != 1 {
		t.Fatalf("queued before: %+v", res)
	}
	// too many are waiting already
	src = waitSources(1)
	for range maxEventsWaiting {
		src.queued.enter()
	}
	res, _ = answer(t, askEvents(t, src, context.Background(), "/events?token=tok&wait=20000"))
	if res.Waited {
		t.Fatalf("over the limit: %+v", res)
	}
}

func TestEventsWaitEndsByItself(t *testing.T) {
	src := waitSources(1)
	res, _ := answer(t, askEvents(t, src, context.Background(), "/events?token=tok&wait=50"))
	if !res.Waited || !res.empty() {
		t.Fatalf("after the wait: %+v", res)
	}
	if src.queued.waiting != 0 {
		t.Fatalf("still counted as waiting: %d", src.queued.waiting)
	}
}

func TestEventsWaitDrainsNothingForACallerThatLeft(t *testing.T) {
	src := waitSources(1)
	ctx, cancel := context.WithCancel(context.Background())
	done := askEvents(t, src, ctx, "/events?token=tok&wait=20000")
	stillOpen(t, done)
	cancel()
	if _, body := answer(t, done); body != "" {
		t.Fatalf("answered a caller that left: %s", body)
	}
	src.nav.Push(relay.NavRequest{Key: "k", Href: "b.md"})
	src.queued.ring()
	if got := src.nav.Drain(); len(got) != 1 {
		t.Fatalf("the click was lost: %+v", got)
	}
}

func TestEventsWaitIsCapped(t *testing.T) {
	get := func(q string) time.Duration {
		return eventsWait(httptest.NewRequest(http.MethodGet, "/events?"+q, nil))
	}
	for q, want := range map[string]time.Duration{
		"": 0, "wait=x": 0, "wait=-5": 0, "wait=1500": 1500 * time.Millisecond,
		"wait=999999999999999": maxEventsWait,
	} {
		if got := get(q); got != want {
			t.Fatalf("%q: %v, want %v", q, got, want)
		}
	}
}

package main

// GET /events: everything the browser queued for Neovim in one answer. The
// poller used to ask one route per queue, several processes per tick; the
// single routes stay for older plugins and scripts.

import (
	"context"
	"encoding/json"
	"net/http"
	"strconv"
	"sync"
	"time"

	"github.com/WKDSteve/mdview.nvim/native/server/internal/relay"
)

// eventSources are the queues /events empties.
type eventSources struct {
	nav    *relay.NavQueue
	toggle *relay.ToggleQueue
	field  *relay.FieldQueue
	edit   *relay.EditQueue
	scroll *relay.ScrollBox
	cursor *relay.CursorBox
	// tabs counts the connected preview tabs; only they queue anything.
	tabs func() int
	// queued wakes the requests that wait for something to arrive.
	queued *bell
}

// Limits of `?wait=`: how long one request is held at most, and how many at
// once (one per Neovim instance is all the plugin opens).
const (
	maxEventsWait    = 25 * time.Second
	maxEventsWaiting = 32
)

// bell wakes every waiting /events request when the browser queued something.
type bell struct {
	mu      sync.Mutex
	ch      chan struct{}
	waiting int
}

func newBell() *bell { return &bell{ch: make(chan struct{})} }

// next returns the channel the following ring closes. Taken before the queues
// are looked at, so nothing queued in between is missed.
func (b *bell) next() <-chan struct{} {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.ch
}

func (b *bell) ring() {
	b.mu.Lock()
	defer b.mu.Unlock()
	close(b.ch)
	b.ch = make(chan struct{})
}

func (b *bell) enter() bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.waiting >= maxEventsWaiting {
		return false
	}
	b.waiting++
	return true
}

func (b *bell) leave() {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.waiting--
}

// ringing rings after a POST to one of the queues' routes. A refused one rings
// too: the waiting request finds nothing and waits on.
func (b *bell) ringing(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		next(w, r)
		if r.Method == http.MethodPost {
			b.ring()
		}
	}
}

// eventsResponse names each part like the single route it replaces; an empty
// queue is null, as there.
type eventsResponse struct {
	Nav        []relay.NavRequest    `json:"nav"`
	Toggle     []relay.ToggleRequest `json:"toggle"`
	Field      []relay.FieldRequest  `json:"field"`
	Edit       []relay.EditRequest   `json:"edit"`
	Scrollback *relay.ScrollHint     `json:"scrollback"`
	Cursor     *relay.CursorHint     `json:"cursor"`
	// Tabs is 0 while no preview is open: the poller asks less often then.
	Tabs int `json:"tabs"`
	// Waited says `?wait=` is understood: the poller may leave the request open.
	Waited bool `json:"waited,omitempty"`
}

func (e *eventsResponse) empty() bool {
	return len(e.Nav) == 0 && len(e.Toggle) == 0 && len(e.Field) == 0 && len(e.Edit) == 0 &&
		e.Scrollback == nil && e.Cursor == nil
}

func (src eventSources) drain(mine func(string) bool) eventsResponse {
	return eventsResponse{
		Nav:        src.nav.DrainFor(mine),
		Toggle:     src.toggle.DrainFor(mine),
		Field:      src.field.DrainFor(mine),
		Edit:       src.edit.DrainFor(mine),
		Scrollback: src.scroll.TakeFor(mine),
		Cursor:     src.cursor.TakeFor(mine),
		Tabs:       src.tabs(),
	}
}

// collect drains the queues. With `wait` it holds on while there is nothing and
// a tab is connected. ok is false when the caller went away meanwhile: nothing
// is drained for nobody.
func (src eventSources) collect(ctx context.Context, mine func(string) bool, wait time.Duration) (eventsResponse, bool) {
	if wait <= 0 || src.queued == nil {
		return src.drain(mine), true
	}
	deadline := time.NewTimer(wait)
	defer deadline.Stop()
	held := false
	for {
		rung := src.queued.next()
		if ctx.Err() != nil {
			return eventsResponse{}, false
		}
		res := src.drain(mine)
		res.Waited = true
		if !res.empty() || res.Tabs == 0 {
			return res, true
		}
		if !held {
			if !src.queued.enter() {
				res.Waited = false
				return res, true
			}
			held = true
			defer src.queued.leave()
		}
		select {
		case <-rung:
		case <-ctx.Done():
			return eventsResponse{}, false
		case <-deadline.C:
			return res, true
		}
	}
}

// eventsWait reads `?wait=<ms>`, capped; 0 without it.
func eventsWait(r *http.Request) time.Duration {
	ms, err := strconv.Atoi(r.URL.Query().Get("wait"))
	if err != nil || ms <= 0 {
		return 0
	}
	if int64(ms) > maxEventsWait.Milliseconds() {
		return maxEventsWait
	}
	return time.Duration(ms) * time.Millisecond
}

// handleEvents drains every queue for the poller (on a shared relay: the
// entries of the rooms it owns). Token-gated, GET only.
func handleEvents(src eventSources, token string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet {
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
			return
		}
		if !relay.ValidToken(token, r.URL.Query().Get("token")) {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		res, ok := src.collect(r.Context(), ownerFilter(r), eventsWait(r))
		if !ok {
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		_ = json.NewEncoder(w).Encode(res)
	}
}

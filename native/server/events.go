package main

// GET /events: everything the browser queued for Neovim in one answer. The
// poller used to ask one route per queue, several processes per tick; the
// single routes stay for older plugins and scripts.

import (
	"encoding/json"
	"net/http"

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
		mine := ownerFilter(r)
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		_ = json.NewEncoder(w).Encode(eventsResponse{
			Nav:        src.nav.DrainFor(mine),
			Toggle:     src.toggle.DrainFor(mine),
			Field:      src.field.DrainFor(mine),
			Edit:       src.edit.DrainFor(mine),
			Scrollback: src.scroll.TakeFor(mine),
			Cursor:     src.cursor.TakeFor(mine),
			Tabs:       src.tabs(),
		})
	}
}

package main

// The browser->Neovim half of "a click in the preview moves the cursor".

import (
	"encoding/json"
	"io"
	"net/http"

	"github.com/WKDSteve/mdview.nvim/native/server/internal/relay"
)

const maxCursorBodyBytes = 64 // {"line":123456,"col":123456}

// handleCursor takes POST {line, col} (line 1-based, byte column 0-based) for a
// room; Neovim consumes the latest one with /events. Nobody reads it in
// standalone mode, so it is refused there.
func handleCursor(box *relay.CursorBox, watchKey, token string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !relay.ValidToken(token, r.URL.Query().Get("token")) {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		if r.Method != http.MethodPost {
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
			return
		}
		if watchKey != "" {
			http.Error(w, "no editor to move", http.StatusNotFound)
			return
		}
		_, key, doc, ok := writeBackParams(w, r, watchKey)
		if !ok {
			return
		}
		body, err := io.ReadAll(io.LimitReader(r.Body, maxCursorBodyBytes))
		if err != nil {
			http.Error(w, "failed to read body", http.StatusBadRequest)
			return
		}
		var req struct {
			Line int `json:"line"`
			Col  int `json:"col"`
		}
		if err := json.Unmarshal(body, &req); err != nil || req.Line < 1 || req.Col < 0 {
			http.Error(w, "invalid cursor payload", http.StatusBadRequest)
			return
		}
		box.Set(relay.CursorHint{Key: key, Doc: doc, Line: req.Line, Col: req.Col})
		w.WriteHeader(http.StatusNoContent)
	}
}

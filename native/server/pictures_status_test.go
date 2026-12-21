package main

import (
	"encoding/json"
	"strings"
	"testing"

	"github.com/WKDSteve/mdview.nvim/native/server/internal/relay"
)

// The Lua side sends a picture buffer to a shared relay only when it says so.
func TestStatus_SaysPictures(t *testing.T) {
	st := relay.NewClients().Status(nil)
	if !st.Pictures {
		t.Fatal("the shared status must announce pictures")
	}
	body, err := json.Marshal(st)
	if err != nil || !strings.Contains(string(body), `"pictures":true`) {
		t.Fatalf("expected pictures in %s (%v)", body, err)
	}
}

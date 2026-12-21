package main

import (
	"io/fs"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/WKDSteve/mdview.nvim/native/server/internal/relay"
)

func serveAsset(dir, path string) *httptest.ResponseRecorder {
	registry := relay.NewRegistry()
	registry.SetDocDir("session-1", dir)
	w := httptest.NewRecorder()
	handleAsset(registry, testToken).ServeHTTP(w, assetRequest("session-1", path, testToken))
	return w
}

// A volume that answers "path not found" for a file that is there must not get
// the file served on the lexical check alone.
func TestHandleAsset_RefusesExistingFileThatDoesNotResolve(t *testing.T) {
	dir := t.TempDir()
	mustWriteFile(t, dir, "photo.png", "png-bytes")

	orig := resolvePath
	t.Cleanup(func() { resolvePath = orig })
	resolvePath = func(path string) (string, error) {
		return "", &fs.PathError{Op: "open", Path: path, Err: fs.ErrNotExist}
	}

	if w := serveAsset(dir, "photo.png"); w.Code != http.StatusForbidden {
		t.Fatalf("expected 403, got %d: %s", w.Code, w.Body.String())
	}
	if w := serveAsset(dir, "missing.png"); w.Code != http.StatusNotFound {
		t.Fatalf("a missing file stays 404, got %d", w.Code)
	}
}

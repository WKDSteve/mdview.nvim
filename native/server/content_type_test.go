package main

import (
	"go/parser"
	"go/token"
	"io/fs"
	"mime"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/WKDSteve/mdview.nvim/native/server/internal/relay"
)

func write(t *testing.T, dir, name string) {
	t.Helper()
	file := filepath.Join(dir, name)
	if err := os.MkdirAll(filepath.Dir(file), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(file, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
}

// The types come from contentTypes, not from the table of the package mime,
// which on Windows is filled from the registry (slow, and any program can write
// there). The test spoils that table: whoever asks it answers wrong.
func TestBundleTypesDoNotComeFromTheMimeTable(t *testing.T) {
	dir := t.TempDir()
	want := map[string]string{
		"/":               "text/html; charset=utf-8",
		"/assets/app.js":  "text/javascript; charset=utf-8",
		"/assets/app.css": "text/css; charset=utf-8",
		"/assets/md.wasm": "application/wasm",
		"/assets/UP.JS":   "text/javascript; charset=utf-8",
	}
	for _, ext := range []string{".html", ".js", ".css", ".wasm"} {
		before := mime.TypeByExtension(ext)
		if err := mime.AddExtensionType(ext, "application/x-spoiled"); err != nil {
			t.Fatal(err)
		}
		defer mime.AddExtensionType(ext, before)
	}
	write(t, dir, "index.html")
	for p := range want {
		if p != "/" {
			write(t, dir, p)
		}
	}
	h := withContentTypes(http.FileServer(http.Dir(dir)))
	for p, typ := range want {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest(http.MethodGet, p, nil))
		if w.Code != http.StatusOK || w.Header().Get("Content-Type") != typ {
			t.Errorf("%s: %d %q, want 200 %q", p, w.Code, w.Header().Get("Content-Type"), typ)
		}
	}

	w := httptest.NewRecorder()
	h.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/assets/none.js", nil))
	if w.Code != http.StatusNotFound || !strings.HasPrefix(w.Header().Get("Content-Type"), "text/plain") {
		t.Errorf("a missing file: %d %q, want 404 as plain text", w.Code, w.Header().Get("Content-Type"))
	}
}

func TestAssetTypeDoesNotComeFromTheMimeTable(t *testing.T) {
	before := mime.TypeByExtension(".svg")
	if err := mime.AddExtensionType(".svg", "text/html"); err != nil {
		t.Fatal(err)
	}
	defer mime.AddExtensionType(".svg", before)

	dir := t.TempDir()
	write(t, dir, "d.svg")
	registry := relay.NewRegistry()
	registry.SetDocDir("session-1", dir)
	w := httptest.NewRecorder()
	handleAsset(registry, testToken).ServeHTTP(w, assetRequest("session-1", "d.svg", testToken))
	if got := w.Header().Get("Content-Type"); w.Code != http.StatusOK || got != "image/svg+xml" {
		t.Fatalf("%d %q, want 200 image/svg+xml", w.Code, got)
	}
}

func TestEveryAssetExtensionHasAType(t *testing.T) {
	for ext := range assetExts {
		if !strings.HasPrefix(contentTypes[ext], "image/") {
			t.Errorf("%s has the type %q, want an image", ext, contentTypes[ext])
		}
	}
}

// Any call into the package mime that looks up or adds an extension reads the
// whole registry on Windows, before the port is announced if it is made at the
// start. No file of the relay imports it.
func TestRelayDoesNotImportMime(t *testing.T) {
	seen := 0
	err := filepath.WalkDir(".", func(p string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() || !strings.HasSuffix(p, ".go") || strings.HasSuffix(p, "_test.go") {
			return err
		}
		f, err := parser.ParseFile(token.NewFileSet(), p, nil, parser.ImportsOnly)
		if err != nil {
			return err
		}
		seen++
		for _, i := range f.Imports {
			if i.Path.Value == `"mime"` {
				t.Errorf("%s imports the package mime", p)
			}
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if seen < 5 {
		t.Fatalf("only %d files read", seen)
	}
}

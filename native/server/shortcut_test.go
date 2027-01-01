package main

import (
	"archive/zip"
	"bytes"
	"net/http"
	"net/http/httptest"
	"os"
	"runtime"
	"strings"
	"testing"
)

// The start menu of the test is an empty folder, never the person's own.
func ownStartMenu(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	for _, name := range []string{"XDG_DATA_HOME", "XDG_CONFIG_HOME", "APPDATA", "LOCALAPPDATA"} {
		t.Setenv(name, dir)
	}
	return dir
}

func TestShortcut_IsMadeAndRemoved(t *testing.T) {
	if runtime.GOOS != "linux" && runtime.GOOS != "windows" {
		t.Skip("Windows and Linux only")
	}
	dir := ownStartMenu(t)
	if err := installShortcut(); err != nil {
		t.Fatal(err)
	}
	files, err := shortcutFiles()
	if err != nil {
		t.Fatal(err)
	}
	for _, file := range files {
		if !containedIn(file, dir) {
			t.Fatalf("%s is outside %s", file, dir)
		}
		if info, err := os.Stat(file); err != nil || info.Size() == 0 {
			t.Fatalf("%s: %v %v", file, info, err)
		}
	}
	if err := installShortcut(); err != nil {
		t.Fatalf("a second time: %v", err)
	}
	if err := uninstallShortcut(); err != nil {
		t.Fatal(err)
	}
	for _, file := range files {
		if _, err := os.Stat(file); !os.IsNotExist(err) {
			t.Fatalf("%s is still there: %v", file, err)
		}
	}
	if err := uninstallShortcut(); err != nil {
		t.Fatalf("with nothing to remove: %v", err)
	}
}

func TestZippedClient(t *testing.T) {
	var buf bytes.Buffer
	z := zip.NewWriter(&buf)
	for name, body := range map[string]string{"index.html": "<p>hi", "assets/a-1.js": "1"} {
		w, err := z.Create(name)
		if err != nil {
			t.Fatal(err)
		}
		_, _ = w.Write([]byte(body))
	}
	_ = z.Close()
	h, err := zippedClient(buf.Bytes())
	if err != nil {
		t.Fatal(err)
	}
	for path, want := range map[string]string{"/": "200 text/html", "/assets/a-1.js": "200 text/javascript", "/assets/": "404 text/plain", "/../x": "404 text/plain"} {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, &http.Request{Method: http.MethodGet, URL: httptest.NewRequest(http.MethodGet, "http://x"+path, nil).URL})
		code, kind, _ := strings.Cut(want, " ")
		if w.Code != map[string]int{"200": 200, "404": 404}[code] || !strings.HasPrefix(w.Header().Get("Content-Type"), kind) {
			t.Errorf("%s: %d %s, want %s", path, w.Code, w.Header().Get("Content-Type"), want)
		}
	}
}

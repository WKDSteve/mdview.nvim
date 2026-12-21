package main

// Junctions are the Windows link every account can create (no privilege, unlike
// symlinks), and filepath.EvalSymlinks does not follow them.

import (
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func junction(t *testing.T, link, target string) {
	t.Helper()
	out, err := exec.Command("cmd", "/c", "mklink", "/J", link, target).CombinedOutput()
	if err != nil {
		t.Skipf("junctions unavailable: %v: %s", err, out)
	}
	// Removed before TempDir's RemoveAll, so the cleanup never walks through it.
	t.Cleanup(func() { _ = os.Remove(link) })
}

func TestHandleAsset_RejectsJunctionOutOfDocDir(t *testing.T) {
	dir := t.TempDir()
	outside := t.TempDir()
	mustWriteFile(t, outside, "secret.png", "SECRET-CONTENTS")
	junction(t, filepath.Join(dir, "linked"), outside)

	w := serveAsset(dir, "linked/secret.png")
	if w.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for a junction leaving the doc dir, got %d: %s", w.Code, w.Body.String())
	}
	if strings.Contains(w.Body.String(), "SECRET-CONTENTS") {
		t.Fatalf("the file outside the doc dir was served")
	}
}

func TestHandleAsset_AllowsJunctionInsideAndAsDocDir(t *testing.T) {
	dir := t.TempDir()
	mustWriteFile(t, dir, "assets/photo.png", "png-bytes")
	junction(t, filepath.Join(dir, "linked"), filepath.Join(dir, "assets"))
	if w := serveAsset(dir, "linked/photo.png"); w.Code != http.StatusOK {
		t.Fatalf("junction inside the doc dir: expected 200, got %d: %s", w.Code, w.Body.String())
	}

	// The document folder itself may be reached through a junction.
	via := filepath.Join(t.TempDir(), "via")
	junction(t, via, dir)
	if w := serveAsset(via, "assets/photo.png"); w.Code != http.StatusOK {
		t.Fatalf("doc dir behind a junction: expected 200, got %d: %s", w.Code, w.Body.String())
	}
}

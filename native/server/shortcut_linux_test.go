package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestShortcut_LeavesAForeignEntry(t *testing.T) {
	dir := ownStartMenu(t)
	file := mustWriteFile(t, dir, filepath.Join("applications", "mdview.desktop"), "[Desktop Entry]\nName=other\n")
	if installShortcut() == nil || uninstallShortcut() == nil {
		t.Fatal("a desktop file of another program was not refused")
	}
	if raw, _ := os.ReadFile(file); !strings.Contains(string(raw), "Name=other") {
		t.Fatalf("it was changed: %q", raw)
	}
}

func TestExecQuote(t *testing.T) {
	for arg, want := range map[string]string{
		"/opt/my apps/mdview": `"/opt/my apps/mdview"`,
		`/a"b$c%d`:            `"/a\\"b\\$c%%d"`,
	} {
		if got := execQuote(arg); got != want {
			t.Errorf("%s: %s, want %s", arg, got, want)
		}
	}
}

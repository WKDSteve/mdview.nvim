package main

import (
	"bytes"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

// ownEntry marks the desktop file as ours: another one of that name is left alone.
const ownEntry = "X-Mdview-Entry=true"

func shortcutFiles() ([]string, error) {
	data := os.Getenv("XDG_DATA_HOME")
	if !filepath.IsAbs(data) {
		home, err := os.UserHomeDir()
		if err != nil {
			return nil, err
		}
		data = filepath.Join(home, ".local", "share")
	}
	entry := filepath.Join(data, "applications", "mdview.desktop")
	if raw, err := os.ReadFile(entry); err == nil && !bytes.Contains(raw, []byte(ownEntry)) {
		return nil, fmt.Errorf("%s is not from mdview: left as it is", entry)
	}
	return []string{entry, filepath.Join(data, "icons", "hicolor", "scalable", "apps", "mdview.svg")}, nil
}

// execQuote quotes one argument of Exec= (Desktop Entry Specification: quoted,
// then escaped once more as a string value; % begins a field code).
func execQuote(arg string) string {
	quoted := strings.NewReplacer(`\`, `\\`, `"`, `\"`, "`", "\\`", `$`, `\$`).Replace(arg)
	return `"` + strings.NewReplacer(`\`, `\\`, `%`, `%%`).Replace(quoted) + `"`
}

func createShortcut(exe string) (string, error) {
	if strings.ContainsAny(exe, "\n\r=") {
		return "", errors.New("the path of the program cannot stand in a desktop file")
	}
	files, err := shortcutFiles()
	if err != nil {
		return "", err
	}
	entry := strings.Join([]string{
		"[Desktop Entry]",
		"Type=Application",
		"Name=mdview",
		"Comment=Read and write Markdown in the browser",
		"Exec=" + execQuote(exe) + " --app %F",
		"Icon=" + strings.ReplaceAll(files[1], `\`, `\\`),
		"Terminal=false",
		"Categories=Office;Viewer;TextEditor;",
		"MimeType=text/markdown;",
		ownEntry,
		"",
	}, "\n")
	for i, content := range [][]byte{[]byte(entry), iconSVG} {
		if err := os.MkdirAll(filepath.Dir(files[i]), 0o755); err != nil {
			return "", err
		}
		if err := os.WriteFile(files[i], content, 0o644); err != nil {
			return "", err
		}
	}
	// Only some desktops need to be told; without the tool they find it later.
	_ = exec.Command("update-desktop-database", filepath.Dir(files[0])).Run()
	return files[0], nil
}

package main

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"

	"golang.org/x/sys/windows"
)

func shortcutFiles() ([]string, error) {
	roaming, local := os.Getenv("APPDATA"), os.Getenv("LOCALAPPDATA")
	if roaming == "" || local == "" {
		return nil, errors.New("APPDATA or LOCALAPPDATA is not set")
	}
	return []string{
		filepath.Join(roaming, "Microsoft", "Windows", "Start Menu", "Programs", "mdview.lnk"),
		filepath.Join(local, "mdview", "mdview.ico"),
	}, nil
}

// The paths come through the environment: they are never part of the script.
const linkScript = `$ErrorActionPreference = 'Stop'
$link = (New-Object -ComObject WScript.Shell).CreateShortcut($env:MDVIEW_LINK)
$link.TargetPath = $env:MDVIEW_TARGET
$link.Arguments = '--app'
$link.IconLocation = $env:MDVIEW_ICON
$link.Description = 'Read and write Markdown in the browser'
$link.Save()`

func createShortcut(exe string) (string, error) {
	files, err := shortcutFiles()
	if err != nil {
		return "", err
	}
	for _, file := range files {
		if err := os.MkdirAll(filepath.Dir(file), 0o755); err != nil {
			return "", err
		}
	}
	if err := os.WriteFile(files[1], iconICO, 0o644); err != nil {
		return "", err
	}
	cmd := exec.Command("powershell.exe", "-NoProfile", "-NonInteractive", "-Command", linkScript)
	cmd.Env = append(os.Environ(), "MDVIEW_LINK="+files[0], "MDVIEW_TARGET="+exe, "MDVIEW_ICON="+files[1])
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	if out, err := cmd.CombinedOutput(); err != nil {
		return "", fmt.Errorf("PowerShell could not create the shortcut: %w: %s", err, strings.TrimSpace(string(out)))
	}
	return files[0], nil
}

// useParentConsole lets the program speak in the terminal it was started from.
// It is built without a console of its own, so that the start menu opens no
// black window; output that was redirected stays redirected.
func useParentConsole() {
	if h, err := windows.GetStdHandle(windows.STD_OUTPUT_HANDLE); err == nil && h != 0 && h != windows.InvalidHandle {
		return
	}
	const parent = ^uintptr(0) // ATTACH_PARENT_PROCESS
	if ok, _, _ := windows.NewLazySystemDLL("kernel32.dll").NewProc("AttachConsole").Call(parent); ok == 0 {
		return
	}
	if out, err := os.OpenFile("CONOUT$", os.O_WRONLY, 0); err == nil {
		os.Stdout, os.Stderr = out, out
	}
}

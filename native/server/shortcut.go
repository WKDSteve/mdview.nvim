package main

// The entry in the start menu (`--install`, `--uninstall`). It points at this
// program where it lies; nothing is copied, nothing starts by itself, and no
// other program stops being the one that opens Markdown files.

import (
	_ "embed"
	"errors"
	"fmt"
	"os"
	"path/filepath"
)

//go:embed icon/mdview.svg
var iconSVG []byte

//go:embed icon/mdview.ico
var iconICO []byte

func installShortcut() error {
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	if exe, err = truePath(exe); err != nil {
		return err
	}
	file, err := createShortcut(exe)
	if err != nil {
		return err
	}
	fmt.Printf("created: %s\nIt starts %s: move that file, and run --install again.\n", file, exe)
	return nil
}

func uninstallShortcut() error {
	files, err := shortcutFiles()
	if err != nil {
		return err
	}
	gone := 0
	for _, file := range files {
		err := os.Remove(file)
		if err == nil {
			fmt.Printf("removed: %s\n", file)
			gone++
		} else if !errors.Is(err, os.ErrNotExist) {
			return err
		}
	}
	if gone == 0 {
		fmt.Println("there is no entry to remove")
	}
	if base, err := os.UserConfigDir(); err == nil {
		fmt.Printf("Settings and recent files stay in %s\n", filepath.Join(base, "mdview"))
	}
	return nil
}

//go:build !windows && !linux

package main

import "errors"

func shortcutFiles() ([]string, error) {
	return nil, errors.New("an entry in the start menu is made on Windows and Linux only")
}

func createShortcut(string) (string, error) {
	_, err := shortcutFiles()
	return "", err
}

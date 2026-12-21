//go:build !windows

package main

import "path/filepath"

// realPath is where path really leads, every symlink followed.
func realPath(path string) (string, error) {
	return filepath.EvalSymlinks(path)
}

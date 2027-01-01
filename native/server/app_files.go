package main

// What the local app may read: a file the person opened, and everything in a
// folder they opened. Paths are kept as they really are (every link followed),
// so a link inside an opened folder that leads out of it is outside.

import (
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"slices"
	"strings"
)

var (
	errNotOpened = errors.New("not in a folder you opened")
	errMoved     = errors.New("now leads somewhere else")
	errNotText   = errors.New("not a Markdown or text file")
)

const (
	maxFolderFiles = 2000  // listed per opened folder
	maxFolderWalk  = 50000 // looked at per opened folder
	maxBrowse      = 1000  // entries of one folder in the dialog
)

// isDocument: the kinds the app opens. As for /preview, source files are left out on purpose.
func isDocument(name string) bool {
	return previewExts[strings.ToLower(filepath.Ext(name))]
}

// truePath is the absolute path of an existing file or folder with every link
// followed, in the usual spelling.
func truePath(path string) (string, error) {
	abs, err := filepath.Abs(path)
	if err != nil {
		return "", err
	}
	real, err := realPath(abs)
	if err != nil {
		return "", err
	}
	// Windows answers in the \\?\ form.
	if rest, ok := strings.CutPrefix(real, `\\?\UNC\`); ok {
		return `\\` + rest, nil
	}
	return strings.TrimPrefix(real, `\\?\`), nil
}

// fromPerson reads a path a person typed or chose.
func fromPerson(path string) string {
	home, err := os.UserHomeDir()
	if err != nil {
		return path
	}
	if path == "~" {
		return home
	}
	if rest, ok := strings.CutPrefix(path, "~/"); ok {
		return filepath.Join(home, rest)
	}
	if !filepath.IsAbs(path) {
		return filepath.Join(home, path)
	}
	return path
}

// inRoots: path (a true path) lies in one of the opened folders.
func inRoots(roots []string, path string) bool {
	return slices.ContainsFunc(roots, func(root string) bool { return containedIn(path, root) })
}

// unchanged refuses a path that leads somewhere else than when it was opened:
// a part of it became a link.
func unchanged(path string) error {
	now, err := truePath(path)
	if err != nil {
		return err
	}
	if now != path {
		return errMoved
	}
	return nil
}

func hiddenName(name string) bool {
	return strings.HasPrefix(name, ".") || name == "node_modules"
}

// folderFiles lists the documents under root, as paths relative to it with
// slashes. Links are not followed and hidden folders are left out.
func folderFiles(root string) (files []string, truncated bool) {
	seen := 0
	_ = filepath.WalkDir(root, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			if d != nil && d.IsDir() {
				return fs.SkipDir
			}
			return nil
		}
		if seen++; seen > maxFolderWalk || len(files) >= maxFolderFiles {
			truncated = true
			return fs.SkipAll
		}
		if path != root && hiddenName(d.Name()) {
			if d.IsDir() {
				return fs.SkipDir
			}
			return nil
		}
		if d.Type().IsRegular() && isDocument(d.Name()) {
			if rel, err := filepath.Rel(root, path); err == nil {
				files = append(files, filepath.ToSlash(rel))
			}
		}
		return nil
	})
	return files, truncated
}

// browsed is one folder in the dialog that chooses what to open. It names
// things and reads none of them.
type browsed struct {
	Dir       string   `json:"dir"`
	Parent    string   `json:"parent,omitempty"`
	Dirs      []string `json:"dirs"`
	Files     []string `json:"files"`
	Truncated bool     `json:"truncated"`
}

func browseFolder(path string) (browsed, error) {
	dir, err := truePath(path)
	if err != nil {
		return browsed{}, err
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		return browsed{}, err
	}
	out := browsed{Dir: dir, Dirs: []string{}, Files: []string{}}
	if parent := filepath.Dir(dir); parent != dir {
		out.Parent = parent
	}
	for _, e := range entries {
		if hiddenName(e.Name()) {
			continue
		}
		isDir, regular := e.IsDir(), e.Type().IsRegular()
		if e.Type()&(fs.ModeSymlink|fs.ModeIrregular) != 0 {
			info, err := os.Stat(filepath.Join(dir, e.Name()))
			if err != nil {
				continue
			}
			isDir, regular = info.IsDir(), info.Mode().IsRegular()
		}
		if len(out.Dirs)+len(out.Files) >= maxBrowse {
			out.Truncated = true
			break
		}
		if isDir {
			out.Dirs = append(out.Dirs, e.Name())
		} else if regular && isDocument(e.Name()) {
			out.Files = append(out.Files, e.Name())
		}
	}
	return out, nil
}

// plainError says why a path could not be opened, without the path.
func plainError(err error) string {
	switch {
	case errors.Is(err, fs.ErrNotExist):
		return "it does not exist"
	case errors.Is(err, fs.ErrPermission):
		return "no permission to read it"
	case errors.Is(err, errNotOpened), errors.Is(err, errNotText), errors.Is(err, errMoved):
		return err.Error()
	}
	return "it cannot be read"
}

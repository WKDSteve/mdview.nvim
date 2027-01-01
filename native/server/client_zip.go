package main

import (
	"archive/zip"
	"bytes"
	"io"
	"net/http"
	"path"
	"strings"
	"time"
)

// zippedClient serves the client bundle from a zip file in memory.
func zippedClient(data []byte) (http.Handler, error) {
	archive, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil {
		return nil, err
	}
	files := map[string]*zip.File{}
	for _, f := range archive.File {
		files["/"+f.Name] = f
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		name := path.Clean("/" + r.URL.Path)
		if name == "/" {
			name = "/index.html"
		}
		f, ok := files[name]
		if !ok || f.FileInfo().IsDir() {
			http.NotFound(w, r)
			return
		}
		in, err := f.Open()
		if err != nil {
			http.Error(w, "cannot read the client", http.StatusInternalServerError)
			return
		}
		defer in.Close()
		body, err := io.ReadAll(in)
		if err != nil {
			http.Error(w, "cannot read the client", http.StatusInternalServerError)
			return
		}
		setContentType(w, name)
		if strings.HasPrefix(name, "/assets/") {
			// Their names change with their content.
			w.Header().Set("Cache-Control", "private, max-age=31536000, immutable")
		} else {
			w.Header().Set("Cache-Control", "no-cache")
		}
		http.ServeContent(w, r, name, time.Time{}, bytes.NewReader(body))
	}), nil
}

package main

import (
	"net/http"
	"path"
	"strings"
)

// contentTypes names the type of every file the relay serves: the client
// bundle and the pictures of assetExts. The package mime is not asked: on
// Windows its first call reads the "Content Type" of every extension in the
// registry (thousands of small reads). That took 2 to 5 s on a busy machine,
// more than a minute at a low priority, and the relay did it before it
// announced its port. A table also cannot be changed by what some program
// wrote into the registry.
var contentTypes = map[string]string{
	".html":  "text/html; charset=utf-8",
	".js":    "text/javascript; charset=utf-8",
	".mjs":   "text/javascript; charset=utf-8",
	".css":   "text/css; charset=utf-8",
	".json":  "application/json",
	".map":   "application/json",
	".wasm":  "application/wasm",
	".txt":   "text/plain; charset=utf-8",
	".woff":  "font/woff",
	".woff2": "font/woff2",
	".ttf":   "font/ttf",

	".png":  "image/png",
	".jpg":  "image/jpeg",
	".jpeg": "image/jpeg",
	".gif":  "image/gif",
	".svg":  "image/svg+xml",
	".webp": "image/webp",
	".avif": "image/avif",
	".bmp":  "image/bmp",
	".ico":  "image/vnd.microsoft.icon",
}

// setContentType sets the type of a file by its name, before net/http looks it
// up in the table of the package mime. A name that is not in contentTypes is
// left to net/http.
func setContentType(w http.ResponseWriter, name string) {
	if t, ok := contentTypes[strings.ToLower(path.Ext(name))]; ok {
		w.Header().Set("Content-Type", t)
	}
}

// withContentTypes wraps the file server of the client bundle. A directory
// answers with its index.html; an error and a redirect set their own type.
func withContentTypes(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		name := r.URL.Path
		if strings.HasSuffix(name, "/") {
			name += "index.html"
		}
		setContentType(w, name)
		next.ServeHTTP(w, r)
	})
}

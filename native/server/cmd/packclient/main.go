// Command packclient writes the built client bundle into one zip file, which
// the single program embeds (client_embed.go).
//
//	go run ./cmd/packclient <client bundle dir> <zip file>
package main

import (
	"archive/zip"
	"compress/flate"
	"io"
	"log"
	"os"
	"path/filepath"
)

func main() {
	if len(os.Args) != 3 {
		log.Fatal("usage: packclient <client bundle dir> <zip file>")
	}
	if err := pack(os.Args[1], os.Args[2]); err != nil {
		log.Fatalf("packclient: %v", err)
	}
}

func pack(dir, target string) error {
	if _, err := os.Stat(filepath.Join(dir, "index.html")); err != nil {
		return err
	}
	out, err := os.Create(target)
	if err != nil {
		return err
	}
	defer out.Close()
	z := zip.NewWriter(out)
	z.RegisterCompressor(zip.Deflate, func(w io.Writer) (io.WriteCloser, error) {
		return flate.NewWriter(w, flate.BestCompression)
	})
	if err := z.AddFS(os.DirFS(dir)); err != nil {
		return err
	}
	if err := z.Close(); err != nil {
		return err
	}
	return out.Close()
}

//go:build !embedclient

package main

// The relay for Neovim brings no client: the plugin downloads it (--web-root).
var embeddedClient []byte

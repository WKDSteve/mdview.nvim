//go:build embedclient

package main

import _ "embed"

// The client bundle inside the program: `npm run build:app` packs dist/client
// into client.zip and builds with this tag.
//
//go:embed client.zip
var embeddedClient []byte

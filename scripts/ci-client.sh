#!/usr/bin/env bash
# Builds the client bundle (WASM render module and dist/client) on the hosted ubuntu leg of .github/workflows/ci.yml
# (`ci.workflow.setup` in .testing.lua): without it the browser sheets and the browser cases of the suite are a skip.
set -euo pipefail

npm ci
rustup target add wasm32-unknown-unknown
curl https://rustwasm.github.io/wasm-pack/installer/init.sh -sSf | sh
npm run build

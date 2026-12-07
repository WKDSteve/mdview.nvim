#!/usr/bin/env bash
# Installs wasm-pack on a hosted Linux runner (ci.yml through scripts/ci-client.sh, and native.yml): one release,
# checked against its pinned sha256, instead of an installer script fetched and piped into a shell.
set -euo pipefail

version=0.15.1
name="wasm-pack-v${version}-x86_64-unknown-linux-musl"
sum=410101009739b9d01c7d5affaaad6e9c9a24b4cba6791a4805db8e89b9bf7af2

dir=$(mktemp -d)
curl -fsSL -o "$dir/$name.tar.gz" "https://github.com/wasm-bindgen/wasm-pack/releases/download/v${version}/${name}.tar.gz"
echo "$sum  $dir/$name.tar.gz" | sha256sum -c -
tar -xzf "$dir/$name.tar.gz" -C "$dir"
install -D -m 755 "$dir/$name/wasm-pack" "$HOME/.cargo/bin/wasm-pack"

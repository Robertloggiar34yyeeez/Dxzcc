#!/usr/bin/env bash
set -euo pipefail
repo_root=$(cd "$(dirname "$0")/.." && pwd)
dest="$repo_root/ios-starter/MegaRuntime/Sources/MEGASDK"
sha=8775533fe50255723c45ab8abf4e14285a592d51
mkdir -p "$(dirname "$dest")"
if [[ ! -d "$dest/.git" ]]; then
  git init "$dest"
  git -C "$dest" remote add origin https://github.com/meganz/sdk.git
fi
if [[ "$(git -C "$dest" rev-parse HEAD 2>/dev/null || true)" != "$sha" ]]; then
  git -C "$dest" fetch --depth=1 origin "$sha"
  git -C "$dest" checkout --detach "$sha"
fi
test "$(git -C "$dest" rev-parse HEAD)" = "$sha"
git -C "$dest" submodule update --init --recursive --depth=1
test -f "$dest/bindings/ios/MEGASdk.mm"

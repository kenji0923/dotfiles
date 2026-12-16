#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/checkout.sh"

export PATH="$HOME/.local/bin:$PATH"
stage=
cleanup() {
  if [[ -n $stage ]]; then
    rm -rf -- "$stage"
  fi
}
trap cleanup EXIT

install_cli() {
  local name=$1 url=$2 shell=$3 path
  if path=$(type -P "$name"); then
    echo "Keeping existing $name: $path"
    return
  fi
  path="$HOME/.local/bin/$name"
  if [[ -e $path || -L $path ]]; then
    echo "Cannot install $name over existing path: $path" >&2
    exit 1
  fi
  if "$dry_run"; then
    echo "Would install $name at $path using $url"
    return
  fi
  if [[ -z $stage ]]; then
    mkdir -p "$HOME/.local/bin" "$HOME/.cache"
    stage=$(mktemp -d "$HOME/.cache/coding-agents.XXXXXXXX")
    export TMPDIR="$stage"
  fi
  curl -fsSL --retry 3 --proto '=https' "$url" -o "$stage/$name.sh"
  "$shell" "$stage/$name.sh"
  "$path" --version
}

install_cli codex https://chatgpt.com/codex/install.sh sh
install_cli claude https://claude.ai/install.sh bash

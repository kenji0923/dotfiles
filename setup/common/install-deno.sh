#!/usr/bin/env bash
# Denops and dpp still need Deno. Keep existing installations intact.
set -euo pipefail

if (( $# > 1 )) || [[ $# == 1 && $1 != --dry-run ]]; then
  echo "Usage: $0 [--dry-run]" >&2
  exit 2
fi

bin="$HOME/.local/bin"
for candidate in "$bin/deno" "$HOME/.deno/bin/deno" "$(type -P deno || true)"; do
  if [[ -f $candidate && -x $candidate ]]; then
    echo "Deno already installed: $candidate"
    exit 0
  fi
done
if [[ -e $bin/deno || -L $bin/deno ]]; then
  echo "Cannot install Deno over existing path: $bin/deno" >&2
  exit 1
fi

arch=$(uname -m)
case "$arch" in
  x86_64|aarch64) ;;
  *) echo "Unsupported Deno architecture: $arch" >&2; exit 1 ;;
esac
archive="deno-$arch-unknown-linux-gnu.zip"
if [[ ${1:-} == --dry-run ]]; then
  echo "Would download and verify denoland/deno $archive and install $bin/deno"
  exit 0
fi

if ! gh auth status --hostname github.com >/dev/null; then
  echo "Sign in with gh auth login and rerun the installer." >&2
  exit 1
fi
command -v unzip >/dev/null || { echo "Deno requires unzip." >&2; exit 1; }
mkdir -p "$bin" "$HOME/.cache/deno"
stage=$(mktemp -d "$HOME/.cache/deno/install.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
cd "$stage"
gh release download --repo denoland/deno --pattern "$archive" --pattern "$archive.sha256sum"
sha256sum --check "$archive.sha256sum"
unzip -q "$archive" deno
./deno --version
mv -nT deno "$bin/deno"
test -x "$bin/deno"

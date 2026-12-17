#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/checkout.sh"

bin="$HOME/.local/bin"
export PATH="$bin:$PATH"
if current=$(type -P fzf); then
  echo "Keeping existing fzf: $current"
  exit 0
fi
if [[ -e $bin/fzf || -L $bin/fzf ]]; then
  echo "Cannot install fzf over existing path: $bin/fzf" >&2
  exit 1
fi

release=0.76.0
case "$(uname -m)" in
  x86_64) arch=amd64; sha=7eb7b8db41cd3d996979cc816e79221613aa841ab895943b4156fca44177d4a5 ;;
  aarch64) arch=arm64; sha=1c392676742a34bbadbfd8d8b5223836016a6da9afdc35e6785e32d57d5e85b4 ;;
  *) echo "Unsupported fzf architecture: $(uname -m)" >&2; exit 1 ;;
esac
if "$dry_run"; then
  echo "Would install fzf $release at $bin/fzf"
  exit 0
fi
if ! gh auth status --hostname github.com >/dev/null; then
  echo 'Sign in with gh auth login and rerun the installer.' >&2
  exit 1
fi
mkdir -p "$bin" "$HOME/.cache"
stage=$(mktemp -d "$HOME/.cache/fzf.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
cd "$stage"
archive="fzf-$release-linux_$arch.tar.gz"
gh release download "v$release" --repo junegunn/fzf --pattern "$archive"
echo "$sha  $archive" | sha256sum --check
tar -xzf "$archive" fzf
./fzf --version
mv -nT fzf "$bin/fzf"
test -x "$bin/fzf"

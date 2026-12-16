#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/checkout.sh"

bin="$HOME/.local/bin"
export PATH="$bin:$PATH"
minimum=0.26.1
if current=$(tree-sitter --version 2>/dev/null); then
  version=${current#tree-sitter }
  version=${version%% *}
  if [[ $version =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]] &&
     printf '%s\n' "$minimum" "$version" | sort -VC; then
    echo "Keeping existing $current"
    exit 0
  fi
fi
if [[ -e $bin/tree-sitter || -L $bin/tree-sitter ]]; then
  echo "Need tree-sitter >= $minimum. Cannot overwrite $bin/tree-sitter." >&2
  exit 1
fi

release=0.27.3
case "$(uname -m)" in
  x86_64) arch=x64; sha=7e2749220beb2aa6cfdde777b71539bd6dfbbcaf6ad5ecf5c2fe19eeeabb2c6e ;;
  aarch64) arch=arm64; sha=e6f441fac912f570d5acb20102207d72ed7dd45ce4f14db6396e1a72efbbb1e5 ;;
  *) echo "Unsupported tree-sitter architecture: $(uname -m)" >&2; exit 1 ;;
esac
if "$dry_run"; then
  echo "Would install tree-sitter $release at $bin/tree-sitter"
  exit 0
fi
if ! gh auth status --hostname github.com >/dev/null; then
  echo 'Sign in with gh auth login and rerun the installer.' >&2
  exit 1
fi
mkdir -p "$bin" "$HOME/.cache"
stage=$(mktemp -d "$HOME/.cache/tree-sitter.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
cd "$stage"
archive="tree-sitter-linux-$arch.gz"
gh release download "v$release" --repo tree-sitter/tree-sitter --pattern "$archive"
echo "$sha  $archive" | sha256sum --check
gzip -dc "$archive" > tree-sitter
chmod 755 tree-sitter
./tree-sitter --version
mv -nT tree-sitter "$bin/tree-sitter"
test -x "$bin/tree-sitter"

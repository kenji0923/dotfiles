#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/checkout.sh"

prefix="$HOME/opt/neovim"
link="$HOME/.local/bin/nvim"
cache="$HOME/.cache/neovim"
if [[ -e $link || -L $link ]]; then
  if [[ ! -L $link || $(realpath -m -- "$link") != "$(realpath -m -- "$prefix/bin/nvim")" ]]; then
    echo "Keeping existing nvim: $link"
    exit 0
  fi
fi
if [[ -e $prefix || -L $prefix ]] && [[ ! -f $prefix/.nightly-commit && ! -f $prefix/.stable-tag ]]; then
  echo "Keeping existing Neovim installation: $prefix"
  exit 0
fi
if "$dry_run"; then
  echo "Would check the latest stable Neovim release, build in $cache, install in $prefix and link $link"
  exit 0
fi
if ! gh auth status --hostname github.com >/dev/null; then
  echo 'Sign in with gh auth login and rerun the installer.' >&2
  exit 1
fi
tag=$(gh api repos/neovim/neovim/releases/latest --jq .tag_name)
if [[ ! $tag =~ ^v[0-9]+[.][0-9]+[.][0-9]+$ ]]; then
  echo "Unexpected Neovim release tag: $tag" >&2
  exit 1
fi
echo "Neovim stable $tag"
if [[ ! -x $prefix/bin/nvim || ! -f $prefix/.stable-tag || $(<"$prefix/.stable-tag") != "$tag" ]]; then
  mkdir -p "$cache" "$HOME/opt"
  stage=$(mktemp -d "$cache/build.XXXXXXXX")
  cleanup() {
    if [[ -d $stage/previous && ! -e $prefix ]]; then
      mv -T "$stage/previous" "$prefix" || return 1
    fi
    rm -rf -- "$stage"
  }
  trap cleanup EXIT
  export TMPDIR="$stage"
  gh api "repos/neovim/neovim/tarball/$tag" | tar -xz -C "$stage" --strip-components=1
  make -C "$stage" CMAKE_BUILD_TYPE=Release CMAKE_INSTALL_PREFIX="$prefix"
  DESTDIR="$stage/dest" cmake --install "$stage/build"
  install_dir="$stage/dest$prefix"
  NVIM_LOG_FILE=/dev/null "$install_dir/bin/nvim" --version
  printf '%s\n' "$tag" > "$install_dir/.stable-tag"
  if [[ -d $prefix ]]; then
    mv -T "$prefix" "$stage/previous"
  fi
  mv -T "$install_dir" "$prefix"
fi
if [[ ! -L $link ]]; then
  mkdir -p "$HOME/.local/bin"
  ln -sT "$prefix/bin/nvim" "$link"
fi

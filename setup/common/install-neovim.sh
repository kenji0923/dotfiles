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
if [[ -e $prefix || -L $prefix ]] && [[ ! -f $prefix/.nightly-commit ]]; then
  echo "Keeping existing Neovim installation: $prefix"
  exit 0
fi
if "$dry_run"; then
  echo "Would check Neovim nightly, build in $cache, install in $prefix and link $link"
  exit 0
fi
if ! gh auth status --hostname github.com >/dev/null; then
  echo 'Sign in with gh auth login and rerun the installer.' >&2
  exit 1
fi
revision=$(gh api repos/neovim/neovim/commits/nightly --jq .sha)
[[ $revision =~ ^[0-9a-f]{40}$ ]]
echo "Neovim nightly $revision"
if [[ ! -x $prefix/bin/nvim || ! -f $prefix/.nightly-commit || $(<"$prefix/.nightly-commit") != "$revision" ]]; then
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
  # The bundled libghostty-vt requires Zig 0.17.x.
  if [[ $(zig version 2>/dev/null || true) != 0.17.* ]]; then
    arch=$(uname -m)
    case "$arch" in
      x86_64) sha=3581863e3cbcfd0fce0efc682ce7e9e93da96668a977791d356a26d2a7e9b17a ;;
      aarch64) sha=a1546d5646eb184437918d6635ca6b762a0e889eac09cef720ee7a1ed3fe7795 ;;
      *) echo "Install Zig 0.17.x for $arch." >&2; exit 1 ;;
    esac
    zig_dir="zig-$arch-linux-0.17.1"
    if [[ ! -x $cache/$zig_dir/zig ]]; then
      curl -fsSL --retry 3 "https://ziglang.org/download/0.17.1/$zig_dir.tar.xz" -o "$stage/zig.tar.xz"
      echo "$sha  $stage/zig.tar.xz" | sha256sum --check
      tar -xJf "$stage/zig.tar.xz" -C "$stage"
      mv -T "$stage/$zig_dir" "$cache/$zig_dir"
    fi
    export PATH="$cache/$zig_dir:$PATH"
  fi
  export ZIG_GLOBAL_CACHE_DIR="$cache/zig-cache"
  gh api "repos/neovim/neovim/tarball/$revision" | tar -xz -C "$stage" --strip-components=1
  make -C "$stage" CMAKE_BUILD_TYPE=Release CMAKE_INSTALL_PREFIX="$prefix"
  DESTDIR="$stage/dest" cmake --install "$stage/build"
  install_dir="$stage/dest$prefix"
  NVIM_LOG_FILE=/dev/null "$install_dir/bin/nvim" --version
  printf '%s\n' "$revision" > "$install_dir/.nightly-commit"
  if [[ -d $prefix ]]; then
    mv -T "$prefix" "$stage/previous"
  fi
  mv -T "$install_dir" "$prefix"
fi
if [[ ! -L $link ]]; then
  mkdir -p "$HOME/.local/bin"
  ln -sT "$prefix/bin/nvim" "$link"
fi

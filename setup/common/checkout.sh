#!/usr/bin/env bash
set -euo pipefail

dry_run=false
if [[ ${1:-} == --dry-run ]]; then
  dry_run=true
  shift
fi
if (( $# )); then
  echo "Usage: $0 [--dry-run]" >&2
  exit 2
fi

run() {
  printf '+'
  printf ' %q' "$@"
  printf '\n'
  "$dry_run" || "$@"
}

# Install a CLI checkout, preserving local edits. By default the repository
# is kenji0923/<name> and the checkout ~/opt/<name>.
# Usage: install_checkout <name> [<owner/repository> [<checkout>]]
install_checkout() {
  local name=$1 origin changes
  local repository=${2:-kenji0923/$name}
  local checkout=${3:-$HOME/opt/$name}
  if [[ ! -e $checkout && ! -L $checkout ]]; then
    if ! "$dry_run" && ! gh auth status --hostname github.com >/dev/null; then
      echo 'Sign in with gh auth login and rerun the installer.' >&2
      exit 1
    fi
    run mkdir -p "$(dirname -- "$checkout")"
    run gh repo clone "$repository" "$checkout"
    return
  fi

  origin=$(git -C "$checkout" config --get remote.origin.url 2>/dev/null || true)
  case "${origin%.git}" in
    "https://github.com/$repository"|"git@github.com:$repository") ;;
    *) echo "Unexpected $name checkout: $checkout" >&2; exit 1 ;;
  esac
  if [[ ! -d $checkout/.git ]]; then
    echo "Expected a standalone Git checkout at $checkout" >&2
    exit 1
  fi
  changes=$(git -C "$checkout" status --porcelain --ignore-submodules=all)
  if [[ -n $changes ]]; then
    echo "Skipping update of modified checkout: $checkout" >&2
    exit 0
  fi
  # gh's credentials, as for the clone, whatever git is set up with.
  run git -C "$checkout" -c credential.https://github.com.helper= \
    -c 'credential.https://github.com.helper=!gh auth git-credential' \
    pull --ff-only
}

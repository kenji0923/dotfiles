#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/checkout.sh"

checkout="$HOME/opt/kstudy"
launcher="$checkout/bin/kstudy"
command_path="$HOME/.local/bin/kstudy"

# Leave developer checkouts and other installations under their owner's control.
if [[ -e $command_path || -L $command_path ]]; then
  if [[ ! -L $command_path || $(realpath -m -- "$command_path") != "$(realpath -m -- "$launcher")" ]]; then
    echo "Keeping existing kstudy: $command_path"
    exit 0
  fi
fi

if ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 11))'; then
  echo 'kstudy requires Python 3.11 or later on PATH as python3.' >&2
  exit 1
fi

install_checkout kstudy

# Fetch the pinned Typst themes, including on retry after an interrupted clone.
run git -C "$checkout" submodule update --init --recursive
run env PYTHONDONTWRITEBYTECODE=1 "$launcher" --version
if [[ ! -L $command_path ]]; then
  run mkdir -p "$HOME/.local/bin"
  run ln -sT "$launcher" "$command_path"
fi

#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/checkout.sh"

# kslb keeps the task directories of ~/labbook in step between machines
# through the GitHub organization kslabbook. It is software of the labbook,
# so it lives in ~/labbook/software like the rest.
checkout="$HOME/labbook/software/kslabbook-tools"
launcher="$checkout/kslb.py"
command_path="$HOME/.local/bin/kslb"

# Leave other installations under their owner's control.
if [[ -e $command_path || -L $command_path ]]; then
  if [[ ! -L $command_path || $(realpath -m -- "$command_path") != "$(realpath -m -- "$launcher")" ]]; then
    echo "Keeping existing kslb: $command_path"
    exit 0
  fi
fi

if ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 10))'; then
  echo 'kslb requires Python 3.10 or later on PATH as python3.' >&2
  exit 1
fi

install_checkout kslabbook-tools kslabbook/kslabbook-tools "$checkout"
if [[ ! -L $command_path ]]; then
  run mkdir -p "$HOME/.local/bin"
  run ln -sT "$launcher" "$command_path"
fi

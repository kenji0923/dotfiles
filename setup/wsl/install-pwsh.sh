#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/../common/checkout.sh"

bin="$HOME/.local/bin"
path="$bin/pwsh"
legacy="$HOME/pwsh"
if [[ -e $path || -L $path ]]; then
  echo "Keeping existing path: $path"
  exit 0
fi

# Only absolute symlinks keep their target when moved to another directory.
if [[ -L $legacy && -f $legacy && -x $legacy && $(readlink -- "$legacy") == /*/pwsh.exe ]]; then
  run mkdir -p "$bin"
  run mv -nT -- "$legacy" "$path"
  exit 0
fi

for exe in "$HOME/winhome/scoop/shims/pwsh.exe" \
           "/mnt/c/Users/${USER:-$(id -un)}/scoop/shims/pwsh.exe" \
           "/mnt/c/Program Files/PowerShell/7/pwsh.exe"; do
  if [[ -f $exe && -x $exe ]]; then
    run mkdir -p "$bin"
    run ln -sT -- "$(realpath -e -- "$exe")" "$path"
    exit 0
  fi
done
echo 'Skipping pwsh: Windows PowerShell 7 not found.'

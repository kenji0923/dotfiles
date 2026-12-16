#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/checkout.sh"

checkout="$HOME/opt/cppprojbuilder"
commands=(CreateCppProject AddCppLibrary)
for name in "${commands[@]}"; do
  path="$HOME/.local/bin/$name"
  if [[ -L $path ]]; then
    target=$(realpath -m -- "$path")
    if [[ $target == "$(realpath -m -- "$checkout/$name")" ||
          $target == "$(realpath -m -- "$HOME/.local/cppprojbuilder/$name")" ]]; then
      continue
    fi
  fi
  if [[ -e $path || -L $path ]]; then
    echo "Keeping existing command: $path; skipping cppprojbuilder"
    exit 0
  fi
done

install_checkout cppprojbuilder
if ! "$dry_run"; then
  for name in "${commands[@]}"; do
    if [[ ! -x $checkout/$name ]]; then
      echo "Missing executable: $checkout/$name" >&2
      exit 1
    fi
  done
fi
run mkdir -p "$HOME/.local/bin"
for name in "${commands[@]}"; do
  path="$HOME/.local/bin/$name"
  if [[ -L $path && $path -ef $checkout/$name ]]; then
    continue
  fi
  run ln -sfnT "$checkout/$name" "$path"
done

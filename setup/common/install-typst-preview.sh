#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/checkout.sh"

venv="$HOME/.local/share/typst-preview/venv"
check='import aiohttp, fcntl; from yarl import URL; URL("http://127.0.0.1:8000").host_port_subcomponent'
if [[ -x $venv/bin/python ]]; then
  if "$venv/bin/python" -c "$check" 2>/dev/null; then
    echo "Keeping existing Typst viewer environment: $venv"
    exit 0
  fi
elif python3 -c "$check" 2>/dev/null; then
  echo "Using existing python3 with aiohttp for Typst previews"
  exit 0
else
  run python3 -m venv "$venv"
fi
run "$venv/bin/python" -m pip install 'aiohttp>=3.10,<4' 'yarl>=1.17,<2'
run "$venv/bin/python" -c "$check"

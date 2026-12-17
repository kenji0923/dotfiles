#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/../common/checkout.sh"

# wsl2-ssh-agent lets ssh in WSL use the keys of Windows' OpenSSH agent.
# The WSL bashrc starts it when it is in ~/.local/bin.
bin="$HOME/.local/bin"
path="$bin/wsl2-ssh-agent"
if [[ -x $path ]]; then
  echo "Keeping existing wsl2-ssh-agent: $path"
  exit 0
fi
if [[ -e $path || -L $path ]]; then
  echo "Cannot install wsl2-ssh-agent over existing path: $path" >&2
  exit 1
fi
# An older installation in ~/local/bin is copied, not downloaded again.
if [[ -x $HOME/local/bin/wsl2-ssh-agent ]]; then
  run mkdir -p "$bin"
  run cp -p "$HOME/local/bin/wsl2-ssh-agent" "$path"
  exit 0
fi

release=v0.9.7
case "$(uname -m)" in
  x86_64) asset=wsl2-ssh-agent; sha=281c64f6079598de1a455292d533f3ae21837980a3d3012074bc14ad695325d8 ;;
  aarch64) asset=wsl2-ssh-agent-arm64; sha=e9cb0347a72ca68a511e48779080b80a22af1bf670e5a52c9f35f95951ce5221 ;;
  *) echo "Unsupported wsl2-ssh-agent architecture: $(uname -m)" >&2; exit 1 ;;
esac
if "$dry_run"; then
  echo "Would install wsl2-ssh-agent $release at $path"
  exit 0
fi
if ! gh auth status --hostname github.com >/dev/null; then
  echo 'Sign in with gh auth login and rerun the installer.' >&2
  exit 1
fi
mkdir -p "$bin" "$HOME/.cache"
stage=$(mktemp -d "$HOME/.cache/wsl2-ssh-agent.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
cd "$stage"
gh release download "$release" --repo mame/wsl2-ssh-agent --pattern "$asset"
echo "$sha  $asset" | sha256sum --check
chmod +x "$asset"
mv -nT "$asset" "$path"
test -x "$path"

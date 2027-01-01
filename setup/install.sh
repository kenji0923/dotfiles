#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: setup/install.sh --distro DISTRO --site SITE [--dry-run] [--backup] [--skk-sync DIR] [--tunnels]

Supported profiles:
  setup/install.sh --distro rhel --site harvard
  setup/install.sh --distro wsl --site personal
  bash setup/install.sh --distro android --site personal

Android/personal only (Termux Bash): install openssh if needed, link its
agent startup via ~/.bashrc and link ~/.ssh/config. No tmux.
Initialize the ssh submodule first: git submodule update --init -- ssh
Open a new shell after installation. Private keys are not provisioned.

Run as the target user. For RHEL and WSL, link the selected ~/.bashrc, Bash helpers, tmux, Vim, Neovim, ROOT,
Codex, Claude Code and OpenCode from this checkout into your home directory.
Existing files and conflicting links are skipped by default.
For Neovim Typst previews, use python3 with aiohttp or install it in a private
environment under ~/.local/share/typst-preview (requires Python 3 with venv).
For rhel/harvard, run LinuxSetup's compute/setup-user.sh separately to
generate ~/.config/linux-setup/compute.sh, which the profile loads if present.

Then install the same tools on both profiles, in ~/.local/bin and ~/opt,
keeping the ones already there. A tool that cannot be installed is reported
at the end and the others are still installed.
- Codex CLI and Claude Code, with their native installers (curl).
- Codex display settings from CodingAgent/codex-tui.toml (Python 3.11+).
- fzf (authenticated gh, tar, gzip), Deno for Neovim (unzip), tree-sitter
  CLI 0.26.1 or later for nvim-treesitter (gzip).
- Six SKK dictionaries and an initial skkeleton user dictionary in ~/.skk (Python 3).
- Neovim, the latest stable release built in ~/.cache/neovim, installed in
  ~/opt/neovim and linked as ~/.local/bin/nvim (a C toolchain, Make, CMake,
  Ninja, gettext, curl, tar).
- cppprojbuilder and kstudy under ~/opt, linked as CreateCppProject,
  AddCppLibrary and kstudy (Git, authenticated gh, Python 3.11+). Links to
  ~/.local/cppprojbuilder are migrated.
- kslb: kslabbook/kslabbook-tools cloned into
  ~/labbook/software/kslabbook-tools (gh with access to kslabbook, Python
  3.10+).
- roothelper, built into ~/opt/roothelper with /opt/root or the ROOT on PATH,
  linked as rooti, ProcessPDF and CreateRootClangd. Skipped without ROOT.
For wsl, also wsl2-ssh-agent in ~/.local/bin, so that ssh uses the keys of
Windows' ssh-agent (authenticated gh).
On WSL, migrate an existing ~/pwsh link to Windows pwsh.exe into ~/.local/bin.
Otherwise link PowerShell 7 from Scoop (~/winhome or /mnt/c/Users/$USER)
or Program Files if available.
Link open-sumatra.sh into ~/.local/bin on WSL for VimTeX. Install SumatraPDF
with setup/install.ps1 -Component Apps on Windows.

  --tunnels   Android only. Install Python and net-tools if needed, plus
              ~/.termux/tasker/tunnels for Tasker. See script/ssh-termux/README.md.
  --skk-sync DIR  WSL only, after :DppInstall. Share the skkeleton user dictionary
                  with CorvusSKK under DIR (OneDrive/data/CorvusSKK).
                  Replace a linked dictionary with a local copy, keeping the target.
  --dry-run   Show planned changes without writing anything.
  --backup    Save conflicting files and links as NAME.~1~, NAME.~2~, etc.
              Existing directories are always skipped.
  -h, --help  Show this help.
USAGE
}

tunnels=false
dry_run=false
backup=false
distro=
site=
skk_sync=
while (( $# )); do
  case "$1" in
    --distro|--site|--skk-sync)
      if [[ -z ${2:-} || $2 == --* ]]; then
        echo "Missing value for $1" >&2
        exit 2
      fi
      if [[ $1 == --distro ]]; then
        distro=$2
      elif [[ $1 == --skk-sync ]]; then
        skk_sync=$2
      else
        site=$2
      fi
      shift 2
      ;;
    --tunnels) tunnels=true; shift ;;
    --dry-run) dry_run=true; shift ;;
    --backup) backup=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$distro/$site" in
  rhel/harvard|wsl/personal|android/personal) ;;
  *) echo "Missing or unsupported profile: $distro/$site" >&2; usage >&2; exit 2 ;;
esac
if "$tunnels" && [[ $distro != android ]]; then
  echo '--tunnels needs the Android profile' >&2
  exit 2
fi
if [[ -n $skk_sync && $distro != wsl ]]; then
  echo '--skk-sync needs a WSL profile' >&2
  exit 2
fi

script=$(readlink -f -- "${BASH_SOURCE[0]}")
repo=$(realpath -e -- "$(dirname -- "$script")/..")
config=${XDG_CONFIG_HOME:-"$HOME/.config"}
printf 'Dotfiles: %s (%s/%s)\n' "$repo" "$distro" "$site"

link_file() {
  local source="$repo/$1" destination=$2
  local -a options=(-sT)
  link_skipped=false
  if [[ ! -e $source ]]; then
    echo "Missing source: $source" >&2
    exit 1
  fi
  if [[ -L $destination && $destination -ef $source ]]; then
    echo "Already linked: $destination"
    return 0
  fi
  if [[ -e $destination || -L $destination ]]; then
    if ! "$backup" || [[ -d $destination && ! -L $destination ]]; then
      echo "Skipped existing path: $destination" >&2
      link_skipped=true
      return 0
    fi
    echo "Back up: $destination"
    options+=(--backup=numbered)
  fi
  printf 'Link: %s -> %s\n' "$destination" "$source"
  if ! "$dry_run"; then
    mkdir -p -- "$(dirname -- "$destination")"
    ln "${options[@]}" -- "$source" "$destination"
  fi
}

if [[ $distro == android ]]; then
  prefix=${TERMUX__PREFIX:-${PREFIX:-}}
  if ! "$dry_run" && [[ ! -x $prefix/bin/pkg || -z $prefix ]]; then
    echo 'Run the Android profile in Termux.' >&2
    exit 1
  fi
  if [[ ! -f $repo/ssh/ssh_config ]]; then
    echo "Initialize the SSH submodule: git -C '$repo' submodule update --init -- ssh" >&2
    exit 1
  fi
  if [[ ! -r $prefix/libexec/source-ssh-agent.sh || ! -x $prefix/bin/ssh-agent ]]; then
    echo 'pkg install openssh'
    if ! "$dry_run"; then
      "$prefix/bin/pkg" install openssh
      if [[ ! -r $prefix/libexec/source-ssh-agent.sh || ! -x $prefix/bin/ssh-agent ]]; then
        echo 'Termux OpenSSH agent support is missing.' >&2
        exit 1
      fi
    fi
  fi
  umask 077
  link_file ssh/ssh_config "$HOME/.ssh/config"
  link_file bash/android/personal/bashrc "$HOME/.bashrc"
  if "$link_skipped"; then
    echo "To enable ssh-agent, add to ~/.bashrc: source '$repo/bash/android/personal/bashrc'"
  fi
  if "$tunnels"; then
    # shellcheck source=android/install-tunnels.sh
    source "$repo/setup/android/install-tunnels.sh"
  fi
  exit 0
fi

link_file bash "$HOME/.bash"
if ! "$link_skipped"; then
  link_file "bash/$distro/$site/bashrc" "$HOME/.bashrc"
fi
link_file tmux/tmux.conf "$HOME/.tmux.conf"
install_preview=false
link_file vim/vim "$HOME/.vim"
if ! "$link_skipped"; then
  link_file vim/vimrc "$HOME/.vimrc"
  if ! "$link_skipped"; then
    link_file vim/init.vim "$config/nvim/init.vim"
    if ! "$link_skipped"; then install_preview=true; fi
  fi
fi
if [[ $distro == wsl ]]; then
  link_file wsl2/script/open-sumatra.sh "$HOME/.local/bin/open-sumatra.sh"
fi
link_file ROOT/rootrc "$HOME/.rootrc"
link_file CodingAgent/AGENTS.md "$HOME/.codex/AGENTS.md"
link_file CodingAgent/AGENTS.md "$HOME/.claude/AGENTS.md"
if ! "$link_skipped"; then
  link_file CodingAgent/CLAUDE.md "$HOME/.claude/CLAUDE.md"
fi
link_file CodingAgent/AGENTS.md "$config/opencode/AGENTS.md"

# Tools: the same on every profile, in ~/.local/bin and ~/opt. A tool that
# cannot be installed (a missing prerequisite, say) is reported at the end;
# the others are still installed.
tool_args=()
"$dry_run" && tool_args+=(--dry-run)
# On WSL, look for tools as the WSL shells will: without the Windows PATH,
# which bash/wsl/personal/bashrc removes. A Windows npm shim of codex, say,
# must not count as installed.
if [[ $distro == wsl ]]; then
  PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep -v '^/mnt/[a-z]/' |
         paste -sd:)
  export PATH
fi
failed=()
install_tool() {
  "$@" "${tool_args[@]}" || failed+=("$(basename -- "${@: -1}")")
}
common="$repo/setup/common"
install_tool "$common/install-coding-agents.sh"
install_tool python3 "$common/sync-codex-tui.py"
install_tool "$common/install-fzf.sh"
install_tool "$common/install-deno.sh"
install_tool python3 "$common/install-skk.py"
install_tool "$common/install-tree-sitter.sh"
install_tool "$common/install-neovim.sh"
if "$install_preview"; then
  install_tool "$common/install-typst-preview.sh"
fi
install_tool "$common/install-cppprojbuilder.sh"
install_tool "$common/install-kstudy.sh"
install_tool "$common/install-kslb.sh"
if [[ -f /opt/root/bin/thisroot.sh ]] || command -v root-config >/dev/null; then
  install_tool "$common/install-roothelper.sh"
else
  echo 'Skipping roothelper: no ROOT in /opt/root or on PATH.'
fi

# WSL only.
if [[ $distro == wsl ]]; then
  install_tool "$repo/setup/wsl/install-pwsh.sh"
  install_tool "$repo/setup/wsl/install-wsl2-ssh-agent.sh"
  if [[ -n $skk_sync ]]; then
    if ! "$install_preview"; then
      echo 'Cannot enable WordSync without the managed Neovim configuration.' >&2
      failed+=(skkeleton_sync.py)
    elif "$dry_run"; then
      printf 'Would migrate the skkeleton dictionary and publish it to %s\n' "$skk_sync"
    else
      python3 -B "$repo/script/corvusskk-sync/skkeleton_sync.py" --install "$skk_sync" ||
        failed+=(skkeleton_sync.py)
    fi
  fi
fi

if (( ${#failed[@]} )); then
  printf 'Not installed: %s\n' "${failed[*]}" >&2
  exit 1
fi

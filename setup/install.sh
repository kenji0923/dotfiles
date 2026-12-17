#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: setup/install.sh --distro DISTRO --site SITE [--dry-run] [--backup]

Supported profiles:
  setup/install.sh --distro rhel --site harvard
  setup/install.sh --distro wsl --site personal

Run as the target user. Link the selected ~/.bashrc, Bash helpers, tmux, Vim, Neovim, ROOT,
Codex, Claude Code and OpenCode from this checkout into your home directory.
Existing files and conflicting links are skipped by default.
For Neovim Typst previews, use python3 with aiohttp or install it in a private
environment under ~/.local/share/typst-preview (requires Python 3 with venv).
For rhel/harvard, run LinuxSetup's compute/setup-user.sh separately to
generate ~/.config/linux-setup/compute.sh, which the profile loads if present.
Install Codex CLI and Claude Code in ~/.local/bin using their native installers
if missing (requires curl).
Sync Codex display settings from CodingAgent/codex-tui.toml (Python 3.11+).
Install fzf in ~/.local/bin if missing (requires authenticated gh, tar and gzip).
Install Deno in ~/.local/bin for Neovim if missing (requires unzip).
Install tree-sitter CLI for nvim-treesitter if version 0.26.1 or later is missing (requires gzip).
Build the latest stable Neovim release in ~/.cache/neovim, install in ~/opt/neovim and link
~/.local/bin/nvim. Requires a C toolchain, Make, CMake, Ninja, gettext,
curl and tar.
For this profile, install cppprojbuilder and kstudy under ~/opt and link
CreateCppProject, AddCppLibrary and kstudy into ~/.local/bin. This requires
Git, authenticated gh and Python 3.11+. Links to ~/.local/cppprojbuilder
are migrated. Build roothelper into ~/opt/roothelper using /opt/root or ROOT
on PATH and link rooti, ProcessPDF and CreateRootClangd into ~/.local/bin.

  --dry-run   Show planned changes without writing anything.
  --backup    Save conflicting files and links as NAME.~1~, NAME.~2~, etc.
              Existing directories are always skipped.
  -h, --help  Show this help.
USAGE
}

dry_run=false
backup=false
distro=
site=
while (( $# )); do
  case "$1" in
    --distro|--site)
      if [[ -z ${2:-} || $2 == --* ]]; then
        echo "Missing value for $1" >&2
        exit 2
      fi
      if [[ $1 == --distro ]]; then
        distro=$2
      else
        site=$2
      fi
      shift 2
      ;;
    --dry-run) dry_run=true; shift ;;
    --backup) backup=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$distro/$site" in
  rhel/harvard|wsl/personal) ;;
  *) echo "Missing or unsupported profile: $distro/$site" >&2; usage >&2; exit 2 ;;
esac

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

tool_args=()
"$dry_run" && tool_args+=(--dry-run)

link_file bash "$HOME/.bash"
if ! "$link_skipped"; then
  link_file "bash/$distro/$site/bashrc" "$HOME/.bashrc"
fi
link_file tmux/tmux.conf "$HOME/.tmux.conf"
link_file vim/vim "$HOME/.vim"
if ! "$link_skipped"; then
  link_file vim/vimrc "$HOME/.vimrc"
  if ! "$link_skipped"; then
    link_file vim/init.vim "$config/nvim/init.vim"
    if ! "$link_skipped"; then
      if ! "$repo/setup/common/install-typst-preview.sh" "${tool_args[@]}"; then
        echo 'Typst viewer setup failed. Neovim will use the plain preview URL.' >&2
      fi
    fi
  fi
fi
link_file ROOT/rootrc "$HOME/.rootrc"
link_file CodingAgent/AGENTS.md "$HOME/.codex/AGENTS.md"
link_file CodingAgent/AGENTS.md "$HOME/.claude/AGENTS.md"
if ! "$link_skipped"; then
  link_file CodingAgent/CLAUDE.md "$HOME/.claude/CLAUDE.md"
fi
link_file CodingAgent/AGENTS.md "$config/opencode/AGENTS.md"

# Site-specific tools.
if [[ $distro/$site == rhel/harvard ]]; then
  "$repo/setup/common/install-coding-agents.sh" "${tool_args[@]}"
  python3 "$repo/setup/common/sync-codex-tui.py" "${tool_args[@]}"
  "$repo/setup/common/install-fzf.sh" "${tool_args[@]}"
  "$repo/setup/common/install-deno.sh" "${tool_args[@]}"
  "$repo/setup/common/install-tree-sitter.sh" "${tool_args[@]}"
  "$repo/setup/common/install-neovim.sh" "${tool_args[@]}"
  "$repo/setup/common/install-cppprojbuilder.sh" "${tool_args[@]}"
  "$repo/setup/common/install-kstudy.sh" "${tool_args[@]}"
  "$repo/setup/common/install-roothelper.sh" "${tool_args[@]}"
fi

#!/usr/bin/env bash
# Build and install roothelper (https://github.com/kenji0923/roothelper) for
# the user who runs it, against one ROOT, and do its one-time user setup.
#
# Usage: setup/common/install-roothelper.sh [--root DIR] [--source DIR]
#            [--prefix DIR] [--force] [--dry-run]
#
#   --root DIR    ROOT to build against: DIR/bin/thisroot.sh is loaded.
#                 Default: /opt/root if it exists, else the ROOT on PATH.
#   --source DIR  A roothelper checkout to build. Default: a clone kept in
#                 ~/.cache/roothelper/src, updated with git pull.
#   --prefix DIR  Where to install. Default: ~/opt/roothelper
#   --force       Build even if this ROOT version and source commit are
#                 installed already (see <prefix>/share/roothelper/stamp).
#   --dry-run     Show what would be done.
#
# The build directory is ~/.cache/roothelper/build-<ROOT version>-<source>.
# Without --source, the version on GitHub is built, which can be older than a
# checkout of your own: give --source for that. Run it
# again after a new ROOT: programs and libraries built against another ROOT
# version do not load. The site's bashrc sets ROOT_INCLUDE_PATH and
# CMAKE_PREFIX_PATH. This script links the CLI tools into ~/.local/bin
# and sets up ~/.rootlogon.C and the fontconfig link.

set -euo pipefail

root_dir=
source_dir=
prefix="${HOME}/opt/roothelper"
force=false
dry_run=false
while (( $# )); do
  case "$1" in
    --root|--source|--prefix)
      [[ -n "${2:-}" ]] || { echo "Missing value for $1" >&2; exit 2; }
      case "$1" in
        --root) root_dir=$2 ;;
        --source) source_dir=$2 ;;
        --prefix) prefix=$2 ;;
      esac
      shift 2
      ;;
    --force) force=true; shift ;;
    --dry-run) dry_run=true; shift ;;
    -h|--help) sed -n '2,/^$/s/^# \{0,1\}//p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

readonly kRepository=https://github.com/kenji0923/roothelper.git
readonly kCache="${HOME}/.cache/roothelper"

Run() {
  printf '+ %s\n' "$*"
  "${dry_run}" || "$@"
}

# ROOT. thisroot.sh replaces the ROOT already in the environment.
if [[ -z "${root_dir}" && -f /opt/root/bin/thisroot.sh ]]; then
  root_dir=/opt/root
fi
if [[ -n "${root_dir}" ]]; then
  [[ -f "${root_dir}/bin/thisroot.sh" ]] || {
    echo "No ${root_dir}/bin/thisroot.sh" >&2; exit 1; }
  set +u
  # shellcheck disable=SC1091
  . "${root_dir}/bin/thisroot.sh"
  set -u
fi
command -v root-config > /dev/null || { echo "No ROOT found" >&2; exit 1; }
root_version="$(root-config --version)"
echo "ROOT ${root_version} in $(root-config --prefix)"

# Source.
if [[ -z "${source_dir}" ]]; then
  source_dir="${kCache}/src"
  if [[ -d "${source_dir}/.git" ]]; then
    Run git -C "${source_dir}" pull --ff-only --quiet
  else
    Run mkdir -p "${kCache}"
    Run git clone --quiet "${kRepository}" "${source_dir}"
  fi
fi
if "${dry_run}" && [[ ! -d "${source_dir}" ]]; then
  echo "(dry run: no source yet, stopping here)"
  exit 0
fi
commit="$(git -C "${source_dir}" rev-parse --short HEAD 2>/dev/null || echo unknown)"
if [[ -n "$(git -C "${source_dir}" status --porcelain 2>/dev/null)" ]]; then
  commit+="+changes"
fi
echo "roothelper ${commit} from ${source_dir}"

stamp="${prefix}/share/roothelper/stamp"
wanted="root=${root_version} commit=${commit}"
if ! "${force}" && [[ "${commit}" != *+changes && -f "${stamp}" &&
      "$(cat "${stamp}")" == "${wanted}" ]]; then
  echo "Installed already (${wanted}); --force to build again."
else
  # One build directory per source and ROOT version: CMake refuses to reuse a
  # build directory for another source.
  build="${kCache}/build-${root_version}-$(printf '%s' "$(realpath "${source_dir}")" | md5sum | cut -c1-8)"
  Run cmake -S "${source_dir}/src" -B "${build}" \
    -DCMAKE_INSTALL_PREFIX="${prefix}" -DCMAKE_BUILD_TYPE=Release
  Run cmake --build "${build}" -j "$(nproc)"
  Run cmake --install "${build}"
  if ! "${dry_run}"; then
    printf '%s\n' "${wanted}" > "${stamp}"
  fi
fi

# One-time user setup (roothelper README, "Installation").
Run mkdir -p "$HOME/.local/bin"
for tool in rooti ProcessPDF CreateRootClangd; do
  executable="$prefix/bin/$tool"
  link="$HOME/.local/bin/$tool"
  if [[ ! -x $executable ]] && ! "$dry_run"; then
    echo "Missing executable: $executable" >&2
    exit 1
  fi
  if [[ -L $link && $link -ef $executable ]]; then
    continue
  fi
  if [[ -e $link || -L $link ]]; then
    echo "Keeping existing command: $link" >&2
    continue
  fi
  Run ln -sT "$(realpath -m -- "$executable")" "$link"
done

setup="${prefix}/share/roothelper"
if [[ ! -e "${HOME}/.rootlogon.C" ]]; then
  Run cp "${setup}/setup/rootlogon.C" "${HOME}/.rootlogon.C"
elif ! cmp -s "${setup}/setup/rootlogon.C" "${HOME}/.rootlogon.C"; then
  echo "Note: ~/.rootlogon.C differs from ${setup}/setup/rootlogon.C; left alone."
fi
fonts="${XDG_CONFIG_HOME:-${HOME}/.config}/fontconfig/conf.d"
Run mkdir -p "${fonts}"
Run ln -sfn "${setup}/fontconfig/99-roothelper-fonts.conf" \
  "${fonts}/99-roothelper-fonts.conf"

echo "Done. New shells pick it up; programs built against roothelper or ROOT"
echo "need a rebuild after a ROOT version change."

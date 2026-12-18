#!/usr/bin/env bash

set -euo pipefail

pdf_path=''
sumatra_args=()
for original_arg in "$@"; do
  if [[ "$original_arg" == /*.pdf ]]; then
    pdf_path="$original_arg"
  fi

  if [[ "$original_arg" == /* ]]; then
    sumatra_args+=("$(wslpath -w -- "$original_arg")")
  else
    sumatra_args+=("$original_arg")
  fi
done

rewrite_plain_synctex() {
  local synctex_path="$1"
  local synctex_directory
  local synctex_name
  local rewritten_path

  if ! LC_ALL=C grep -qE '/mnt/[[:alpha:]]/' "$synctex_path"; then
    return 0
  fi

  synctex_directory="$(dirname -- "$synctex_path")"
  synctex_name="$(basename -- "$synctex_path")"
  rewritten_path="$(mktemp --tmpdir="$synctex_directory" \
    ".${synctex_name}.sumatra.XXXXXX")"

  if sed -E 's@/mnt/([[:alpha:]])/@\1:/@g' \
    "$synctex_path" >"$rewritten_path"; then
    chmod --reference="$synctex_path" "$rewritten_path" 2>/dev/null || true
    mv -f -- "$rewritten_path" "$synctex_path"
  else
    rm -f -- "$rewritten_path"
    return 1
  fi
}

rewrite_gzip_synctex() {
  local synctex_path="$1"
  local synctex_directory
  local synctex_name
  local task_temp_root
  local plain_path
  local rewritten_path

  task_temp_root="${TMPDIR:-/tmp}"
  plain_path="$(mktemp "$task_temp_root/open-sumatra-synctex.XXXXXX")"
  synctex_directory="$(dirname -- "$synctex_path")"
  synctex_name="$(basename -- "$synctex_path")"
  rewritten_path="$(mktemp --tmpdir="$synctex_directory" \
    ".${synctex_name}.sumatra.XXXXXX")"

  if ! gzip -cd -- "$synctex_path" >"$plain_path"; then
    rm -f -- "$plain_path" "$rewritten_path"
    return 1
  fi

  if ! LC_ALL=C grep -qE '/mnt/[[:alpha:]]/' "$plain_path"; then
    rm -f -- "$plain_path" "$rewritten_path"
    return 0
  fi

  if sed -E 's@/mnt/([[:alpha:]])/@\1:/@g' "$plain_path" |
      gzip -c >"$rewritten_path" &&
    gzip -t -- "$rewritten_path"; then
    chmod --reference="$synctex_path" "$rewritten_path" 2>/dev/null || true
    mv -f -- "$rewritten_path" "$synctex_path"
    rm -f -- "$plain_path"
  else
    rm -f -- "$plain_path" "$rewritten_path"
    return 1
  fi
}

rewrite_synctex_for_sumatra() {
  local pdf_file="$1"
  local synctex_gzip="${pdf_file%.pdf}.synctex.gz"
  local synctex_plain="${pdf_file%.pdf}.synctex"

  if [[ -f "$synctex_gzip" ]]; then
    rewrite_gzip_synctex "$synctex_gzip"
  elif [[ -f "$synctex_plain" ]]; then
    rewrite_plain_synctex "$synctex_plain"
  fi
}

find_sumatra() {
  local exe scoop
  if [[ -n ${SUMATRA_PDF_EXE:-} ]]; then
    printf '%s\n' "$SUMATRA_PDF_EXE"
    return
  fi
  if exe=$(type -P sumatrapdf.exe || type -P SumatraPDF.exe); then
    printf '%s\n' "$exe"
    return
  fi

  # WSL's bashrc strips Windows PATH entries. Avoid starting PowerShell
  # when the Windows home directory is already linked.
  local relative=apps/sumatrapdf/current/SumatraPDF.exe
  exe="$HOME/winhome/scoop/$relative"
  if [[ -f $exe && -x $exe ]]; then
    printf '%s\n' "$exe"
    return
  fi

  # The Windows login and Scoop root need not match the WSL defaults.
  local powershell=/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe
  [[ -x $powershell ]] || return 1
  scoop=$("$powershell" -NoProfile -NonInteractive -Command \
    '[Console]::OutputEncoding = [Text.Encoding]::UTF8; if ($env:SCOOP) { $env:SCOOP } else { "$env:USERPROFILE\scoop" }') || return 1
  wslpath -u -- "${scoop%$'\r'}\\$relative"
}

if [[ ${SUMATRA_LAUNCHER_DRY_RUN:-0} == 1 || ${SUMATRA_LAUNCHER_REWRITE_ONLY:-0} != 1 ]]; then
  sumatra_executable=$(find_sumatra || true)
  if [[ ${SUMATRA_LAUNCHER_DRY_RUN:-0} == 1 && -n $sumatra_executable ]]; then
    printf '%q ' "$sumatra_executable" "${sumatra_args[@]}"
    printf '\n'
    exit 0
  fi
  if [[ ! -f $sumatra_executable || ! -x $sumatra_executable ]]; then
    printf 'SumatraPDF was not found or is not executable: %s\n' "$sumatra_executable" >&2
    printf 'Install with scoop install extras/sumatrapdf or set SUMATRA_PDF_EXE to its WSL path.\n' >&2
    exit 127
  fi
fi

if [[ -n $pdf_path ]]; then
  rewrite_synctex_for_sumatra "$pdf_path"
fi
if [[ ${SUMATRA_LAUNCHER_REWRITE_ONLY:-0} != 1 ]]; then
  "$sumatra_executable" "${sumatra_args[@]}" >/dev/null 2>&1 &
fi

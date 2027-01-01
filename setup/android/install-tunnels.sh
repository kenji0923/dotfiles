# Sourced by setup/install.sh after the Termux OpenSSH setup.
packages=()
if ! "$prefix/bin/python" -c 'import tomllib' 2>/dev/null; then packages+=(python); fi
if [[ ! -x $prefix/bin/ifconfig ]]; then packages+=(net-tools); fi
if (( ${#packages[@]} )); then
  echo "pkg install ${packages[*]}"
  if ! "$dry_run"; then "$prefix/bin/pkg" install "${packages[@]}"; fi
fi

# Keep a regular executable in Tasker's private directory. No need to enable
# allow-external-apps, even when the repository lives outside ~/.termux.
target=$HOME/.termux/tasker/tunnels
printf -v launcher '#!%s/bin/bash\nexec %q %q "$@"' \
  "$prefix" "$prefix/bin/python" "$repo/script/ssh-termux/tunnels.py"
if [[ -f $target && ! -L $target ]] && cmp -s "$target" <<< "$launcher"; then
  echo "Already installed: $target"
  if ! "$dry_run"; then chmod 700 "$target"; fi
  return 0
fi
if [[ -e $target || -L $target ]]; then
  if ! "$backup" || [[ -d $target && ! -L $target ]]; then
    echo "Skipped existing path: $target" >&2
    return 0
  fi
  echo "Back up: $target"
  if ! "$dry_run"; then
    n=1
    while [[ -e $target.~$n~ || -L $target.~$n~ ]]; do ((++n)); done
    mv -T -- "$target" "$target.~$n~"
  fi
fi
echo "Install: $target"
if ! "$dry_run"; then
  mkdir -p "$HOME/.termux/tasker"
  chmod 700 "$HOME/.termux/tasker"
  printf '%s\n' "$launcher" > "$target"
  chmod 700 "$target"
fi

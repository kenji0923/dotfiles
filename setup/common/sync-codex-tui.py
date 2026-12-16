#!/usr/bin/env python3
"""Merge shared display preferences into a local Codex config."""
import argparse
import json
import os
from pathlib import Path
import re
import tempfile
import tomllib


def merge(text, shared):
    original = tomllib.loads(text)
    current = original.get("tui", {})
    if all(current.get(key) == value for key, value in shared.items()):
        return text

    lines = text.splitlines(keepends=True)
    start = next((i + 1 for i, line in enumerate(lines)
                  if re.fullmatch(r"\s*\[tui\]\s*(?:#.*)?", line)), None)
    if start is None:
        lines.append("\n[tui]\n" if text else "[tui]\n")
        start = len(lines)
    elif not lines[start - 1].endswith("\n"):
        lines[start - 1] += "\n"

    # Keep local comments, other tables and Codex-managed fields intact.
    for key, value in shared.items():
        if current.get(key) == value:
            continue
        entry = f"{key} = {json.dumps(value)}\n"
        if key not in current:
            lines.insert(start, entry)
            start += 1
            continue
        for i in range(start, len(lines)):
            if lines[i].lstrip().startswith("["):
                break
            if not re.match(rf"\s*{re.escape(key)}\s*=", lines[i]):
                continue
            # A status_line array can span several lines.
            for end in range(i + 1, len(lines) + 1):
                try:
                    tomllib.loads("".join(lines[i:end]))
                except tomllib.TOMLDecodeError:
                    continue
                lines[i:end] = [entry]
                break
            break

    result = "".join(lines)
    expected = original | {"tui": current | shared}
    if tomllib.loads(result) != expected:
        raise ValueError("Cannot safely merge Codex TUI preferences")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    source = Path(__file__).resolve().parents[2] / "CodingAgent/codex-tui.toml"
    shared = tomllib.loads(source.read_text(encoding="utf-8"))["tui"]
    path = Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex") / "config.toml"
    path = path.resolve()
    old = path.read_bytes() if path.exists() else b""
    new = merge(old.decode(), shared).encode()
    if new == old:
        print(f"Codex display settings already synced: {path}")
        return
    if args.dry_run:
        print(f"Would sync Codex display settings: {path}")
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as tmp:
        tmp.write(new)
    try:
        if (path.read_bytes() if path.exists() else b"") != old:
            raise RuntimeError("Codex config changed during sync. Retry.")
        os.replace(tmp.name, path)
    finally:
        Path(tmp.name).unlink(missing_ok=True)
    print(f"Synced Codex display settings: {path}")


if __name__ == "__main__":
    main()

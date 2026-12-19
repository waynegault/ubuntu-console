#!/usr/bin/env bash
# venv-version-info.sh — write the venv's FULL version into pyvenv.cfg.
#
# WHY (measured 2026-12-12): `uv 0.13.13` writes `version_info = 3.14` — major.minor only —
# and the VS Code Python extension reads that line to label the interpreter.  With two
# components it reports micro = -1 and logs
#
#   [error] Invalid version for .venv/bin/python:
#   {"version":{"sysVersion":"3.14","major":3,"minor":14,"micro":-1}, ...}
#
# and the Testing panel will not use the environment, so the whole suite reads as absent.
# The interpreter itself is fine (`3.14.10`); only the metadata is short.
#
# The fix is the full version, and it is per-venv state, so it is written here rather than
# guessed in a config: install.sh calls this whenever a venv exists, so a rebuild on either
# box carries it too.
#
# Usage: venv-version-info.sh [<venv-dir>]      (default: <repo>/.venv)
#
# Module Version: 1
#   v1 (2026-12-12): first cut, from the Invalid-version error above.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENV="${1:-$REPO_ROOT/.venv}"

# warn — one message per call, on stderr, the shape tools/check-hooks-path.sh uses.
warn() {
    {
        printf 'venv-version-info: %s\n' "$*"
    } >&2
}

[[ -x "$VENV/bin/python" ]] || { warn "no interpreter at $VENV/bin/python"; exit 1; }
[[ -f "$VENV/pyvenv.cfg" ]] || { warn "no pyvenv.cfg at $VENV"; exit 1; }

# swallow-ok: an unreadable interpreter leaves it empty, refused on the next line
full="$("$VENV/bin/python" -c 'import sys; print("%d.%d.%d" % sys.version_info[:3])' 2>/dev/null)"
[[ -n "$full" ]] || { warn "could not read the interpreter's version"; exit 1; }

current="$(sed -n 's/^version_info *= *//p' "$VENV/pyvenv.cfg" | head -1)"
if [[ "$current" == "$full" ]]; then
    printf 'venv-version-info: already %s\n' "$full"
    exit 0
fi

# Rewrite just that line, in place, keeping every other line's order (uv's own layout).
tmp="$(mktemp)"
while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == version_info* ]]; then
        printf 'version_info = %s\n' "$full"
    else
        printf '%s\n' "$line"
    fi
done < "$VENV/pyvenv.cfg" > "$tmp"
mv "$tmp" "$VENV/pyvenv.cfg"

printf 'venv-version-info: %s -> %s (VS Code labels the env from this line)\n' "${current:-<none>}" "$full"

# end of file

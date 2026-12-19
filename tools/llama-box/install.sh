#!/usr/bin/env bash
# shellcheck shell=bash
# ==============================================================================
# install.sh — put this box's llama.cpp setup into a checkout, from ubuntu-console.
# ==============================================================================
# WHY THIS LIVES HERE (2026-12-12): the llama.cpp checkout is upstream's tree and this box
# can never push to it (origin is ggml-org/llama.cpp, push refused 403).  Anything versioned
# inside it therefore cannot reach the other box, and a pull replays it as local commits that
# collide with the files sitting untracked on disk -- measured 2026-12-10 and 2026-12-12, the
# second time stopping a rebase at pick 1/5 and then deleting pyproject.toml from the worktree.
# So the checkout stays a pure upstream mirror, and this repo owns the box content.
#
# USAGE
#   tools/llama-box/install.sh                 # install into this box's LLAMA_SRC
#   tools/llama-box/install.sh --check         # report what would change, write nothing
#   tools/llama-box/install.sh /path/to/repo   # an explicit checkout
#
# WHAT IT INSTALLS, all inside the checkout and all UNTRACKED there:
#   .vscode/settings.json   this box's editor test adapter (rendered from the profile)
#   .vscode/test.env        the served binary and model store, from the profile
#   BOX-RULES.md            a pointer to docs/box-sensitive-code.md, this repo's canonical text
#   pytest.ini              upstream's three markers, for a run started at the repo root
#   .git/info/exclude       those paths, so `git status` stays silent about them
# and it RETIRES tools/build-box.sh, the duplicate build recipe that `llm-build` now covers
# through LLAMA_SRC.
#
# NOTHING TRACKED IS MODIFIED.  An earlier revision edited pyproject.toml (to drop the undeclared
# `source = "pypi"` and to declare the markers); that left a permanent modification in a repo whose
# whole point is to stay a mirror, and a pull silently reverted it.  The markers now go in the
# untracked pytest.ini, and the pypi defect is upstream's to fix.
# ==============================================================================
set -euo pipefail

REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"

# shellcheck source=/dev/null
source "$REPO/tools/host-profile.sh"
# Fail closed: every path this installs is a box fact, so an unresolved profile must stop here
# rather than fall through to one box's defaults with the other box's checkout.
if ! tac_host_profile_apply >/dev/null; then
    printf 'ERROR: cannot resolve this box host profile (set LLM_HOST_PROFILE)\n'
    exit 1
fi

check=0
if [[ "${1:-}" == "--check" ]]; then
    check=1
    shift
fi
checkout="${1:-${LLAMA_SRC:-${LLAMA_ROOT:-$HOME/llama.cpp}}}"

# say <text> - one line of narration, to stdout so a caller can read it.
say() { printf '%s\n' "$*"; }

# refuse <text> - name the reason and exit non-zero; nothing is written after this.
refuse() { printf 'ERROR: %s\n' "$*"; exit 1; }

# same_or_write <source> <destination> <mode> - copy only when the bytes differ, so a second
# run reports "unchanged" instead of touching mtimes (the editor caches envFile contents).
same_or_write() {
    local src="$1" dst="$2" mode="$3"
    if [[ -f "$dst" ]] && cmp -s -- "$src" "$dst"; then
        say "unchanged: $dst"
        return 0
    fi
    if (( check == 1 )); then
        say "would install: $dst"
        return 0
    fi
    install -D -m "$mode" -- "$src" "$dst"
    say "installed: $dst"
}

# render <destination> <mode> - write stdin to the destination unless it already says that.
render() {
    local dst="$1" mode="$2" content
    content="$(cat)"
    if [[ -f "$dst" ]] && [[ "$content" == "$(cat "$dst")" ]]; then
        say "unchanged: $dst"
        return 0
    fi
    if (( check == 1 )); then
        say "would render: $dst"
        return 0
    fi
    mkdir -p "$(dirname -- "$dst")"
    printf '%s\n' "$content" > "$dst"
    chmod "$mode" "$dst"
    say "rendered: $dst"
}

# box_files_dir - this box's editor files, or nothing when the box has none yet.  A box that
# is not the ProArt has no editor setup here on purpose: none has been measured on it.
box_files_dir() {
    local id="${TAC_HOST_PROFILE_ID:-}"
    local dir="$REPO/tools/llama-box/$id"
    [[ -n "$id" && -d "$dir" ]] && printf '%s\n' "$dir"
    return 0
}

[[ -d "$checkout" ]] || refuse "no such checkout: $checkout"
[[ -d "$checkout/.git" ]] || refuse "$checkout is not a git checkout (no .git)"

say "checkout:  $checkout"
say "profile:   ${TAC_HOST_PROFILE_ID:-unresolved}"
say "build dir: ${LLAMA_BUILD_DIR:-unset}"
say "mode:      $([[ $check == 1 ]] && echo check || echo install)"
say ""

files="$(box_files_dir)"
if [[ -n "$files" ]]; then
    same_or_write "$files/settings.json" "$checkout/.vscode/settings.json" 0644
    render "$checkout/.vscode/test.env" 0600 <<EOF
# Rendered by ubuntu-console tools/llama-box/install.sh from this box's host profile.
# tools/server/tests defaults to ../../../build/bin/llama-server, a tree this checkout does not
# have; the box serves the CUDA build named by LLAMA_BUILD_DIR instead.
LLAMA_SERVER_BIN_PATH=${LLAMA_BUILD_DIR:-$checkout/build}/bin/llama-server
# The box's Hugging Face store, so models already fetched resolve without a download.
LLAMA_CACHE=${LLAMA_MODEL_DIR:-$HOME/models/active}
EOF
else
    say "editor files: none for profile '${TAC_HOST_PROFILE_ID:-unresolved}' - skipped"
fi

render "$checkout/BOX-RULES.md" 0644 < "$REPO/tools/llama-box/BOX-RULES.md"

# The markers a root-level pytest run needs.  Upstream declares them in
# tools/server/tests/pytest.ini, which pytest does not read when the run starts at the repo root,
# and the editor's adapter rejects both `-c` (it loses test ids) and `-o markers=` ("Unknown
# command line option").  A root pytest.ini is the shape that works - and it is UNTRACKED, unlike
# the pyproject.toml edit this replaces: a tracked upstream file carrying a local change shows as a
# modification, and a pull reverts it silently (measured 2026-12-12, twice).
render "$checkout/pytest.ini" 0644 <<'EOF'
# Rendered by ubuntu-console tools/llama-box/install.sh.  Untracked in this checkout on purpose.
# pytest reads the config nearest its rootdir, so a run started at the repo root never sees
# tools/server/tests/pytest.ini.  These are upstream's own three markers, repeated so that a root
# run and the editor's discovery understand -m heavy/slow/serial.
[pytest]
markers =
    heavy: requires a dedicated runner and large model downloads
    slow: marks tests as slow (deselect with '-m "not slow"')
    serial
EOF

# The checkout is a pure upstream mirror, so everything above is untracked there.  Excluding it
# in .git/info/exclude (never in a tracked .gitignore) keeps `git status` honest without adding
# a local commit the next pull would have to replay.
exclude="$checkout/.git/info/exclude"
if (( check == 1 )); then
    say "would ensure exclusions in: $exclude"
else
    mkdir -p "$(dirname -- "$exclude")"
    touch "$exclude"
    for path in BOX-RULES.md .vscode/ pytest.ini; do
        if ! grep -qxF -- "/$path" "$exclude"; then
            printf '/%s\n' "$path" >> "$exclude"
            say "excluded: /$path in .git/info/exclude"
        fi
    done
fi

# Retired by LLAMA_SRC: `llm-build` now builds a checkout that is not the tree's parent, which is
# the only reason this duplicate existed.  Leaving it behind is how two recipes drift apart.
retired="$checkout/tools/build-box.sh"
if [[ -e "$retired" ]]; then
    if (( check == 1 )); then
        say "would retire: $retired (superseded by llm-build + LLAMA_SRC)"
    else
        rm -f -- "$retired"
        say "retired: $retired (superseded by llm-build + LLAMA_SRC)"
    fi
fi

say ""
say "note: nothing tracked is modified - 'git status' in the checkout stays empty."
say "      upstream still names an undeclared source = \"pypi\", so a manual 'poetry check' there"
say "      exits 1; that is their file to fix, not a local edit to carry."

# end of file

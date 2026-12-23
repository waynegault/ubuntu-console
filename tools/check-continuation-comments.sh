#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 3
#   v3 (2026-12-22): set -e joins set -uo pipefail.  Audit: every fallible command is
#     already guarded — corpus probes run inside process substitutions (their status
#     never reaches the parent), awk reads files verified with -f, and the verdict
#     exits are explicit.
#   v2 (2026-12-03): both `exit 2` sites carry the reason the code is not 0/1 (§18.3 9.7 counts
#     a literal non-0/1 exit with no comment on or above it; the pre-push ratchet refused the
#     v1 commit for these two).  Behaviour unchanged: 2 still means "named a file that does not
#     exist" or "cannot enumerate the corpus", never a pass.
#   v1 (2026-12-03): the guard extracted from tools/lint.sh v34, so a suite can drive it
#     on fixtures.  It sits in tools/ rather than nested in lint.sh for two measured
#     reasons: the swallow classifier does not read `$( … )` bodies, so the first inline
#     cut put the marker on the wrong line — where placing it correctly is a violation of
#     the very rule the marker excuses; and a gate living inside a helper is reachable
#     only through the whole lint run, so nothing could show it failing.  It now has its
#     own cases (tests/unit/103), including the pre-fix files from HEAD as fixtures.
# ==============================================================================
# check-continuation-comments.sh — refuse a comment placed inside a `\` continuation.
# ==============================================================================
# WHY (measured 2026-12-03, ubuntu-console):
#
#   timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" \
#       # swallow-ok: an unreadable clocks field is handled below
#       nvidia-smi --query-gpu=clocks.sm,clocks.max.sm ...
#
# The backslash joins the next physical line into the logical line, so the `#` comment
# swallows the rest of it and the next line starts a NEW command.  `timeout` therefore got
# NO command ("error: the following required arguments were not provided: <command>..." —
# 31 times in one autotune row's log, 40% of it) and the clocks read ran with no bound at
# all.  The same shape in scripts/11e-llm-model.sh left a `bash -lc` prelude with no
# `$1`/`$2`: both commands ran, nothing failed visibly, and the wrapper was inert.
#
# Neither `bash -n` nor shellcheck reports this, because the result is valid shell.  It is
# a shellrule, not a style preference: the comment must sit ABOVE the statement it
# excuses (the same rule as a `# swallow-ok:` marker directly above its swallow line).
#
# A COMMENT ENDS A LOGICAL LINE.  A `\` at the end of a comment line and a comment after a
# bare `\` are both prose, never a join — measured on the first cut of this tool, which
# reported 179 header-documentation lines as findings.
#
# Exempt, by construction:
#   * a comment outside a continuation, wherever it sits;
#   * a line holding only `\` — an empty continuation ends the logical line;
#   * heredoc bodies — `#` there is data, not a comment.
#
# Usage: tools/check-continuation-comments.sh [file...]
#        (no arguments: the repo's shell corpus — *.sh plus bin/*, tools/hooks/*, .bashrc)
# Exit: 2 when a FILE named on the command line does not exist (a mistyped path must not
#       read as a clean pass), or when the corpus cannot be enumerated; 1 when a finding
#       is reported; 0 otherwise.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# warn <message> — one message per call, on stderr (18.3 10.7: one helper, not hand-written
# redirections at every site).
warn() {
    {
        printf 'check-continuation-comments: %s\n' "$*"
    } >&2
}

# _scan <file> — print "line<TAB>text" for every comment inside a continuation, in order.
_scan() {
    awk '
        # a heredoc body is data: a `#` in it is not a comment
        _hd != "" {
            if ($0 == _hd) { _hd = "" }
            next
        }
        { sub(/\r$/, "") }
        # a comment ENDS a logical line: the following line starts a new statement, so a
        # `\` at the end of a comment line is prose in a usage block, never a join
        /^[[:space:]]*#/ {
            if (_run == 0) { next }
            printf "%d\t%s\n", FNR, $0
            next
        }
        /\\[[:space:]]*$/ {
            # a line holding only a backslash ENDS the logical line (an empty continuation)
            if ($0 ~ /^[[:space:]]*\\[[:space:]]*$/) { _run = 0; next }
            if (_run == 0) { _run = FNR }
            next
        }
        { _run = 0 }
    ' "$1"
}

# _tracked — the tracked shell corpus, one path per line.  An unreadable index prints
# NOTHING, and the caller's empty-count refusal makes that a refusal, not a clean pass.
_tracked() {
    git -C "$REPO_ROOT" ls-files '*.sh'
    git -C "$REPO_ROOT" ls-files 'bin/*' 'tools/hooks/*' 'tactical-console.bashrc'
}

# _is_shell <path> — the corpus test tools/lint.sh applies: *.sh, the extensionless entry
# points, and the interactive rc file; a non-bash entry point (bin/ has one Python tool)
# is excluded.
_is_shell() {
    local _p="$1"
    case "$_p" in
        *.sh|tactical-console.bashrc) return 0 ;;
        bin/*|tools/hooks/*) ;;
        *) return 1 ;;
    esac
    [[ -f "$_p" ]] || return 1
    local _head
    _head="$(head -1 "$_p")"
    [[ "$_head" == *bash* ]]
}

if (( $# > 0 ))
then
    declare -a _files=("$@")
    for _f in "${_files[@]}"
    do
        if [[ ! -f "$_f" ]]
        then
            warn "no such file: $_f"
            # 2 = bad invocation: a mistyped path must not read as a clean pass
            exit 2
        fi
    done
else
    # The corpus tools/lint.sh scans: every tracked *.sh, plus the extensionless entry
    # points and the interactive rc file.
    _all=()
    while IFS= read -r _p
    do
        [[ -n "$_p" ]] && _all+=("$_p")
    done < <(_tracked | sort -u)
    _files=()
    for _p in "${_all[@]}"
    do
        _is_shell "$REPO_ROOT/$_p" && _files+=("$_p")
    done
    if (( ${#_files[@]} == 0 ))
    then
        warn "cannot enumerate the shell corpus (not a git work tree?)"
        # 2 = cannot verify: judging nothing must not read as a clean pass
        exit 2
    fi
fi

_rc=0
_hits=0
for _f in "${_files[@]}"
do
    [[ -f "$_f" ]] || continue
    _out="$(_scan "$_f")"
    [[ -n "$_out" ]] || continue
    _rc=1
    while IFS=$'\t' read -r _line _text
    do
        [[ -n "$_line" ]] || continue
        _hits=$((_hits + 1))
        _trimmed="${_text#"${_text%%[![:space:]]*}"}"
        printf '  FAIL  %s:%s  (comment inside a \\ continuation — move it above the statement)\n' \
            "$_f" "$_line"
        printf '        %s\n' "$_trimmed"
    done <<< "$_out"
done

if (( _rc == 0 ))
then
    printf 'check-continuation-comments: %d file(s), no comment inside a continuation\n' "${#_files[@]}"
else
    warn "$_hits finding(s) — a comment joined to a command ends its arguments"
fi
exit "$_rc"

# end of file

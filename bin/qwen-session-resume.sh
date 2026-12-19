#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 2
#   v2 (2026-12-12): the BOOT check runs before the client check.  Found while scrutinising this tool:
#     an unchanged boot with no qwen on PATH reported "no qwen client found" — the wrong reason, and
#     it sends the reader after a missing binary instead of a missing reboot.
# qwen-session-resume.sh - continue a Qwen session's work after a WSL restart, headless, in two stages.
#
# WHY THIS EXISTS. A restart returns the conversation but not the work: the panel resumes the session
# and sits on "The previous request was interrupted before the response completed" with a Continue
# button. That banner is webview UI - an onClick that POSTs /session/<id>/continue - so nothing outside
# the webview can press it, and a companion extension in the host cannot reach it either. This drives the
# CLI instead: the same daemon protocol with no UI in the way.
#
# TWO STAGES (Wayne, 2026-12-12: "assess, then act"). The interrupted call may have been a push, a
# delete or a registry write, so the first pass must not be able to repeat it:
#   STAGE 1  assessment under --approval-mode plan. It cannot edit or execute, and its tools are the
#            ones a non-interactive run may use unaided - read_file works, anything wanting an approval
#            prompt (grep_search, shell) is refused, so the prompt says so.
#   STAGE 2  action under --approval-mode yolo, reached ONLY when stage 1 printed VERDICT: CONTINUE and
#            named an existing TARGET file - and proved by that file's sha256 changing, never by stage
#            2's own report.
#
# MEASURED FACTS THIS ENCODES (all 2026-12-12, see the module notes in bin/wsl-restart.sh's siblings):
#   * `--session-id` CREATES a session and refuses an existing one; `--continue` resumes the latest.
#   * `-y` cannot be combined with `--approval-mode`: "Cannot use both --yolo (-y) and --approval-mode".
#   * A second headless attach to a LIVE conversation breaks the stream ("The stream ended before
#     completion") - hence --fresh, and one retry on that specific error.
#   * A verdict with no artefact behind it is unfalsifiable and the loop re-judges itself forever -
#     hence TARGET plus the hash proof, and a CONTINUE without a target STOPS.
#
# USAGE
#   qwen-session-resume.sh [--workspace DIR] [--force] [--fresh]
#   qwen-session-resume.sh --arm [--workspace DIR]
#   qwen-session-resume.sh --verify
#   qwen-session-resume.sh --status
#
#   --fresh   run in a NEW session instead of resuming this conversation. The unattended route: it
#             cannot contend with a live panel, and the work is what gets continued, not the chat.
#   --force   re-resume a boot already marked finished (operator request; always logged).
#
# EXIT: 0 nothing to do, resume finished, or an assessment said DONE/UNCLEAR; 1 armed but nothing to
# resume yet, or stage 2 claimed work and the target did not change (UNPROVEN); 2 usage.
set -uo pipefail

# _say - one timestamped line, in the shape the wrapper's log uses.
_say() { printf '[%s] qwen-session-resume: %s\n' "$(date '+%F %T %Z')" "$*"; }
# _die - a refusal carries the reason and the usage exit code.
_die() { _say "REFUSED: $*"; exit 2; }  # 2 = usage
# _boot - the boot-scoped id every guard compares against.
_boot() { tr -d '-' < /proc/sys/kernel/random/boot_id | cut -c1-12; }

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
STATE_DIR="${TAC_SESSION_RESUME_DIR:-$HOME/.llm/session-resume}"
STATE="$STATE_DIR/state.env"
DONE="$STATE_DIR/resumed-boot"
LOCK="$STATE_DIR/resume.lock"
LOG="$STATE_DIR/resume.log"
WORKSPACE="$REPO_ROOT"
force=0
fresh=0
mode=resume

while (( $# )); do
    case "$1" in
        --workspace) WORKSPACE="${2:?--workspace needs a directory}"; shift 2 ;;
        --force)     force=1; shift ;;
        --fresh)     fresh=1; shift ;;
        --arm)       mode=arm; shift ;;
        --verify)    mode=verify; shift ;;
        --status)    mode=status; shift ;;
        --help|-h)   sed -n '2,40p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) _die "unknown argument: $1" ;;
    esac
done

[[ -d "$WORKSPACE" ]] || _die "no such workspace: $WORKSPACE"
# swallow-ok: an absent client is refused by name below; this probe only looks it up
QWEN="${TAC_QWEN_BIN:-$(command -v qwen 2>/dev/null || true)}"

# ── --arm: record the boot we are about to leave, so the resume can prove it changed ──
if [[ "$mode" == arm ]]; then
    mkdir -p "$STATE_DIR"
    printf 'armed_at=%s\nboot_id=%s\nworkspace=%s\n' \
        "$(date -u '+%FT%TZ')" "$(_boot)" "$WORKSPACE" > "$STATE"
    chmod 600 "$STATE"
    rm -f "$DONE" "$STATE_DIR/pending.done.txt"
    _say "armed on boot $(_boot) for workspace $WORKSPACE"
    _say "after the restart: $0${fresh:+ --fresh}"
    exit 0
fi

[[ -r "$STATE" ]] || _die "no arm record at $STATE (run --arm before the restart)"
WS=$(sed -n 's/^workspace=//p' "$STATE")
[[ -n "$WS" ]] && WORKSPACE="$WS"
cd "$WORKSPACE" || _die "cannot enter workspace $WORKSPACE"

# ── --status / --verify: read-only ───────────────────────────────────────────────────
if [[ "$mode" == status || "$mode" == verify ]]; then
    _say "state: $STATE"
    [[ -r "$STATE" ]] && sed 's/^/    /' "$STATE"
    _say "guard stamp: ${DONE}"
    [[ -r "$DONE" ]] && sed 's/^/    /' "$DONE" || _say "    (none)"
    _say "pending task: $STATE_DIR/pending.txt"
    [[ -r "$STATE_DIR/pending.txt" ]] && sed 's/^/    /' "$STATE_DIR/pending.txt" || _say "    (none)"
    exit 0
fi

# ORDER: the BOOT CHECK COMES FIRST (2026-12-12).  Measured while scrutinising this tool: with no
# `qwen` on PATH and an unchanged boot, the run said "no qwen client found" — true, but the wrong
# reason, because nothing was there to resume in the first place.  A guard reporting a symptom of the
# wrong problem sends the reader after a missing binary instead of a missing reboot.
recorded=$(sed -n 's/^boot_id=//p' "$STATE")
current=$(_boot)
if [[ -z "$recorded" || "$recorded" == "$current" ]]; then
    _say "boot unchanged ($current): the restart has not happened, nothing to resume"
    exit 1
fi

[[ -n "$QWEN" && -x "$QWEN" ]] || _die "no qwen client found (set TAC_QWEN_BIN)"

# _guard - "finished", "running" or "fresh" for THIS boot. A finished boot never repeats; a resume that
# died mid-way leaves state=running and may be retried, which is the point of recording the state.
_guard() {
    [[ -r "$DONE" ]] || { printf 'fresh'; return 0; }
    local b s
    b=$(sed -n 's/^boot=//p' "$DONE"); s=$(sed -n 's/^state=//p' "$DONE")
    if [[ "$b" == "$current" && "$s" == "finished" ]]; then printf 'finished'; else printf 'running'; fi
}

guard=$(_guard)
if [[ "$guard" == "finished" && "$force" == 0 ]]; then
    _say "already resumed and finished on boot $current - not resuming again (--force to re-run)"
    exit 0
fi
[[ "$guard" == "finished" && "$force" == 1 ]] && _say "FORCED: re-resuming a boot already marked finished"

exec 9>"$LOCK"
flock -n 9 || { _say "another resume holds $LOCK - exiting"; exit 0; }

printf 'boot=%s\nstate=running\nstarted_at=%s\n' "$current" "$(date -u '+%FT%TZ')" > "$DONE"
trap '_say "interrupted by a signal - guard stays state=running, so a retry is allowed"' INT TERM

_label="this conversation"; (( fresh )) && _label="a fresh session"
_say "restart confirmed ${recorded} -> ${current}; resuming ${_label} (guard: ${guard})"

# run_stage <mode> <timeout> <prompt> - one CLI pass, streamed to the log, retried once on a broken
# stream (the transient a second attach produces), bounded so a stall is reported rather than waited on.
run_stage() {
    local amode="$1" budget="$2" prompt="$3" out rc attempt=1
    local -a sargs=()
    (( fresh )) || sargs+=(--continue)
    while :; do
        out=$(timeout "$budget" "$QWEN" --approval-mode "$amode" "${sargs[@]}" "$prompt" 2>&1 | tee -a "$LOG")
        rc=${PIPESTATUS[0]}
        if (( rc == 0 )) || (( attempt >= 2 )) || ! printf '%s' "$out" | grep -q 'stream ended before completion'; then
            printf '%s' "$out"; return "$rc"
        fi
        _say "stage ($amode) stream broke on attempt $attempt - retrying once"
        attempt=$((attempt + 1)); sleep 3
    done
}

# ── STAGE 1: assess, under plan mode (no edits, no commands) ─────────────────────────
# swallow-ok: `read -d ''` returns non-zero at EOF; the heredoc body is what matters
read -r -d '' ASSESS_PROMPT <<'PROMPT' || true
A WSL restart interrupted the previous turn. This pass is ANALYSIS ONLY (plan mode): assess the state of
the work, do not modify anything.

TOOLS IN THIS PASS: only read_file works. grep_search, shell commands and any tool needing an approval
prompt are refused in a non-interactive plan-mode run, so read the specific files you need.

Read what is available: the arm record and guard stamp in this tool's state directory, the tail of
/mnt/c/Users/wayne/wsl-restart-action.log if it exists, the git state of this workspace, and any autotune
log or registry row that was in flight.

If a file named pending.txt exists in the state directory, it is an OPERATOR-DECLARED outstanding task:
its first line names the file to change and the rest says what to do. Treat it as the work to finish.

Then print these lines, each on its own line, starting at column 1:

VERDICT: CONTINUE    outstanding work remains and should be finished now
VERDICT: DONE        the interrupted work already landed, or nothing is outstanding
VERDICT: UNCLEAR     the evidence does not settle it - a human must decide
REASON: <what evidence you read, one sentence>
TARGET: <absolute path of the ONE file stage 2 will change>

TARGET is mandatory for CONTINUE and must be a file that does NOT yet contain the change. If you cannot
name one such file, the verdict is DONE or UNCLEAR, never CONTINUE. An assessment that finds only "the
previous attempt was unproven" is NOT outstanding work: proving the mechanism is a demonstration, and it
is finished once it has run.
PROMPT

_say "stage 1 (assess, plan mode) on $_label"
stage1_out=$(run_stage plan "${TAC_RESUME_STAGE1_TIMEOUT:-300}" "$ASSESS_PROMPT")
rc1=$?

# The LAST matching line, because the model quotes the prompt's own examples before its answer.
_strip='s/^[[:space:]>*`#-]*'
verdict=$(printf '%s\n' "$stage1_out" \
    | sed -n "${_strip}VERDICT:[[:space:]]*\(CONTINUE\|DONE\|UNCLEAR\).*/\1/p" | tail -1)
reason=$(printf '%s\n' "$stage1_out" \
    | sed -n "${_strip}REASON:[[:space:]]*//p" | tail -1 | cut -c1-160)
target=$(printf '%s\n' "$stage1_out" \
    | sed -n "${_strip}TARGET:[[:space:]]*//p" | tail -1 | sed 's/[`"]//g' | awk '{print $1}')
_say "stage 1 verdict: ${verdict:-<none>}${reason:+ - $reason}${target:+ | target: $target}"

# _finish - stamp this boot finished, with the verdict and target it ended on.
_finish() {
    printf 'boot=%s\nstate=finished\nverdict=%s\ntarget=%s\nfinished_at=%s\n' \
        "$current" "${1:-NONE}" "${2:-}" "$(date -u '+%FT%TZ')" > "$DONE"
}

if [[ "$verdict" != "CONTINUE" ]]; then
    _finish "${verdict:-NONE}"
    case "$verdict" in
        DONE)    _say "nothing outstanding (VERDICT: DONE) - no action taken" ;;
        UNCLEAR) _say "NOT acting: VERDICT: UNCLEAR - a human must decide" ;;
        *)       _say "NOT acting: no verdict parsed (stage 1 exited $rc1) - a human must decide" ;;
    esac
    exit 0
fi

if [[ -z "$target" ]]; then
    _finish CONTINUE ""
    _say "NOT acting: CONTINUE with no TARGET - nothing could be verified"
    exit 0
fi
if [[ ! -e "$target" ]]; then
    _finish CONTINUE "$target"
    _say "NOT acting: TARGET $target does not exist - a path the assessment invented is not a task"
    exit 0
fi
# swallow-ok: an unreadable target leaves before_sum empty, and the proof then reports UNPROVEN
before_sum=$(sha256sum "$target" 2>/dev/null | awk '{print $1}')
_say "target before: $target sha256=${before_sum:-unreadable}"

# ── STAGE 2: act. yolo is Wayne's explicit grant (2026-12-12), reachable only through stage 1's gate.
# swallow-ok: same EOF status; the heredoc body is what matters
read -r -d '' ACT_PROMPT <<PROMPT || true
Stage 1 assessed this restart as CONTINUE and named exactly one file to change:

  $target

Make the change the assessment described IN THAT FILE, and nothing else. Do not touch any other path, do
not invent additional work, and do not repeat anything the assessment showed already landed. When done,
print one line: CHANGED: <what you changed>
PROMPT

_say "stage 2 (act, AUTHORITY: yolo - granted by Wayne 2026-12-12) on $_label"
run_stage yolo "${TAC_RESUME_STAGE2_TIMEOUT:-900}" "$ACT_PROMPT" >/dev/null
rc2=$?
_say "stage 2 exited $rc2"

# swallow-ok: same read after the pass; empty falls into the UNPROVEN branch
after_sum=$(sha256sum "$target" 2>/dev/null | awk '{print $1}')
if [[ -n "$before_sum" && "$before_sum" == "$after_sum" ]]; then
    _say "UNPROVEN: $target is byte-identical after stage 2 (sha256=$after_sum) - nothing changed"
    _finish CONTINUE "$target"
    exit 1
fi
_say "PROVEN: $target changed sha256=${before_sum:-?} -> ${after_sum:-?}"
_finish CONTINUE "$target"

# Retire an operator-declared task once proved, or every future boot would redo it.
if [[ -r "$STATE_DIR/pending.txt" ]]; then
    mv "$STATE_DIR/pending.txt" "$STATE_DIR/pending.done.txt"
    _say "retired pending.txt -> pending.done.txt"
fi
exit 0

# end of file

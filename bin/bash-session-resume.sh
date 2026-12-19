#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 2
#   v2 (2026-12-13): the rebuilt session is created with tmux's status bar OFF.  Wayne asked for
#     "a bash session that survives restarts. i just dont want it to say [demo] 0:bash* ..." —
#     the bar returns with every rebuild because only the session is recreated, never its
#     options, so `status` is now set on the session this run created or reused.
# bash-session-resume.sh - bring a BASH session back after a WSL restart, and continue it.
#
# WHAT "CONTINUE" CAN MEAN FOR A TERMINAL. tmux dies with the VM - it cannot survive it - so the session
# is REBUILT with the same name, in the same working directory, running the same command. The old
# scrollback is gone. The honest claim is "recreated and re-attached", never "the same process ran on".
#
# It reuses the shape proved on the Qwen side rather than inventing a second one:
#   * a state file written BEFORE the restart, carrying the boot_id to compare against;
#   * a guard: an unchanged boot_id means nothing to resume;
#   * one resume per boot, keyed on boot_id and a `state=finished` flag, so a resume that died may be
#     retried but a finished one never repeats, plus flock so two cannot race;
#   * PROOF rather than a report - the pane's own witness line, and the session tmux must list.
#
# USAGE
#   bash-session-resume.sh --arm [--session NAME] [--cwd DIR] [--cmd CMD]
#   bash-session-resume.sh --resume
#   bash-session-resume.sh --verify
#   bash-session-resume.sh --check
#
# EXIT: 0 nothing to do / resumed / all checks clear; 1 a precondition or a guard stopped it.
set -uo pipefail

# _say - one timestamped line, in the shape the wrapper's log uses.
_say()  { printf '[%s] bash-session-resume: %s\n' "$(date '+%F %T %Z')" "$*"; }
# _die - a refusal carries the reason and a non-zero exit.
_die()  { _say "REFUSED: $*"; exit 1; }
# _boot - the boot-scoped id every guard compares against.
_boot() { tr -d '-' < /proc/sys/kernel/random/boot_id | cut -c1-12; }

STATE_DIR="${TAC_BASH_RESUME_DIR:-$HOME/.llm/bash-resume}"
STATE="$STATE_DIR/state.env"
DONE="$STATE_DIR/resumed-boot"
PROOF="$STATE_DIR/proof.txt"
LOCK="$STATE_DIR/resume.lock"
LOG="$STATE_DIR/resume.log"
ATTACH="${TAC_BASH_RESUME_ATTACH:-}"

session=work
cwd="$HOME"
cmd='exec bash -i'
mode=''
while (( $# )); do
    case "$1" in
        --arm|--resume|--verify|--check) mode="$1"; shift ;;
        --session) session="${2:?--session needs a name}"; shift 2 ;;
        --cwd)     cwd="${2:?--cwd needs a directory}"; shift 2 ;;
        --cmd)     cmd="${2:?--cmd needs a command}"; shift 2 ;;
        --help|-h) sed -n '2,32p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) _die "unknown argument: $1" ;;
    esac
done
[[ -n "$mode" ]] || _die "no mode given (--arm|--resume|--verify|--check)"

# ── --check: read-only, changes nothing ─────────────────────────────────────────────
check() {
    local fails=0
    # ck <label> <ok 0|1> <evidence> - one precondition row.
    ck() { if [[ "$2" == 1 ]]; then _say "  ok    $1 - $3"; else _say "  STOP  $1 - $3"; fails=$((fails + 1)); fi; }
    # rc is captured BEFORE ck runs: inside the "$(...)" argument the substitution's own last
    # command sets $?, so reading $? there made every row pass (shellcheck SC2319 caught it).
    # rc is set by `|| rc=1`, never read from $?: inside the "$(...)" argument a substitution's own
    # last command overwrites $?, which made every row pass (shellcheck SC2319 caught it).
    local rc
    rc=0; command -v tmux >/dev/null 2>&1 || rc=1
    # swallow-ok: a missing tmux is reported by the ck row itself
    ck "tmux installed" "$(( 1 - rc ))" "$(tmux -V 2>/dev/null || echo 'tmux not found')"
    rc=0; [[ -d "$cwd" ]] || rc=1
    ck "working directory exists" "$(( 1 - rc ))" "$cwd"
    rc=0; [[ "$session" =~ ^[A-Za-z0-9_-]+$ ]] || rc=1
    ck "session name is safe" "$(( 1 - rc ))" "$session"
    if [[ -r "$STATE" ]]; then
        local rec; rec=$(sed -n 's/^boot_id=//p' "$STATE")
        ck "restart has happened since the arm" "$([[ -n "$rec" && "$rec" != "$(_boot)" ]] && echo 1 || echo 0)" \
            "armed on boot ${rec:-?}, now $(_boot)"
    else
        ck "state recorded" 0 "$STATE is absent - run --arm before the restart"
    fi
    (( fails == 0 )) || { _say "$fails precondition(s) would stop a resume"; return 1; }
    _say "all preconditions clear"
}

# ── --arm: record what to rebuild ───────────────────────────────────────────────────
arm() {
    mkdir -p "$STATE_DIR"
    printf 'armed_at=%s\nboot_id=%s\nsession=%s\ncwd=%s\ncmd=%s\n' \
        "$(date -u '+%FT%TZ')" "$(_boot)" "$session" "$cwd" "$cmd" > "$STATE"
    chmod 600 "$STATE"
    rm -f "$DONE"
    _say "armed: session '$session' in $cwd"
    _say "state: $STATE (boot $(_boot))"
}

# _guard - finished / running / fresh for THIS boot.
_guard() {
    [[ -r "$DONE" ]] || { printf 'fresh'; return 0; }
    local b s
    b=$(sed -n 's/^boot=//p' "$DONE"); s=$(sed -n 's/^state=//p' "$DONE")
    if [[ "$b" == "$(_boot)" && "$s" == "finished" ]]; then printf 'finished'; else printf 'running'; fi
}

# ── --resume: rebuild the session ───────────────────────────────────────────────────
resume() {
    [[ -r "$STATE" ]] || _die "no arm record at $STATE"
    local rec cur guard s_name s_cwd s_cmd witness
    rec=$(sed -n 's/^boot_id=//p' "$STATE"); cur=$(_boot)
    [[ -n "$rec" && "$rec" != "$cur" ]] || { _say "boot unchanged ($cur): nothing to resume"; exit 0; }

    guard=$(_guard)
    [[ "$guard" == "finished" ]] && { _say "already resumed on boot $cur - not resuming again"; exit 0; }

    mkdir -p "$STATE_DIR"
    exec 9>"$LOCK"
    flock -n 9 || { _say "another resume holds $LOCK - exiting"; exit 0; }
    printf 'boot=%s\nstate=running\nstarted_at=%s\n' "$cur" "$(date -u '+%FT%TZ')" > "$DONE"

    s_name=$(sed -n 's/^session=//p' "$STATE")
    s_cwd=$(sed -n 's/^cwd=//p' "$STATE")
    s_cmd=$(sed -n 's/^cmd=//p' "$STATE")
    [[ -d "$s_cwd" ]] || _die "recorded working directory no longer exists: $s_cwd"

    # swallow-ok: "no such session" is the answer, not an error to surface
    if tmux has-session -t "$s_name" 2>/dev/null; then
        _say "session '$s_name' already exists - reusing it"
    else
        _say "creating session '$s_name' in $s_cwd"
        tmux new-session -d -s "$s_name" -c "$s_cwd" "$s_cmd" >>"$LOG" 2>&1 \
            || _die "tmux could not create the session"
    fi

    sleep 2 # intentional-sleep: let tmux register the session before it is read back
    # swallow-ok: read-back after creation; absence is the failure this checks for
    if ! tmux has-session -t "$s_name" 2>/dev/null; then
        printf 'boot=%s\nstate=failed\n' "$cur" > "$DONE"
        _die "the session does not exist after creation - resume FAILED"
    fi

    # A REBUILT SESSION CARRIES NO STATUS BAR (Wayne, 2026-12-13: "i want a bash session that
    # survives restarts. i just dont want it to say [demo] 0:bash* ...").  The bar is what printed
    # that line at the foot of his terminal, and it returns with every rebuild because only the
    # session is recreated — its options are not.  `status` is a SESSION option, so it is set on
    # the session this run created or reused, every time.  Reported, not fatal: losing the bar is
    # not a reason to lose the session.
    tmux set-option -t "$s_name" status off \
        || _say "could not hide the status bar on '$s_name' (the session itself is usable)"

    # swallow-ok: an empty witness is reported in the proof line rather than aborting the resume
    witness=$(tmux list-panes -t "$s_name" -F '#{pane_pid} #{pane_current_path}' 2>/dev/null | head -1)
    printf 'resumed on boot %s at %s: session=%s cwd=%s witness=%s\n' \
        "$cur" "$(date -u '+%FT%TZ')" "$s_name" "$s_cwd" "$witness" >> "$PROOF"
    printf 'boot=%s\nstate=finished\nresumed_at=%s\nwitness=%s\n' \
        "$cur" "$(date -u '+%FT%TZ')" "$witness" > "$DONE"
    _say "resumed: '$s_name' alive, witness: $witness"

    # Optional: put a window on it. A background process cannot take the foreground, so this is a
    # Windows-side launcher invoked by path, and it only runs when one is configured.
    if [[ -n "$ATTACH" && -x "$ATTACH" ]]; then
        "$ATTACH" "$s_name" >>"$LOG" 2>&1 || _say "WARN: the attach helper returned non-zero"
    fi
}

# verify - print the state, the guard and the proof; changes nothing.
verify() {
    _say "state:";    [[ -r "$STATE" ]] && sed 's/^/    /' "$STATE" || _say "    (none)"
    _say "guard:";    [[ -r "$DONE" ]] && sed 's/^/    /' "$DONE" || _say "    (none)"
    _say "sessions:"; tmux ls 2>&1 | sed 's/^/    /' | head -5
    _say "proof (last 2):"; [[ -r "$PROOF" ]] && tail -2 "$PROOF" | sed 's/^/    /' || _say "    (none)"
}

case "$mode" in
    --check)  check ;;
    --arm)    arm ;;
    --resume) resume ;;
    --verify) verify ;;
    *)        _die "unhandled mode: $mode" ;;   # unreachable: the parser refuses anything else
esac

# end of file

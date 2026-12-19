#!/usr/bin/env bats
# Tests for bin/qwen-session-resume.sh and bin/bash-session-resume.sh.
#
# The point of every case here is a GUARD, not a happy path: the resume must refuse before a restart,
# refuse twice on one boot, refuse to act without a verifiable target, and prove an action by hashing the
# target rather than trusting the acting pass. Each expectation below comes from the criterion measured on
# 2026-12-12 (see the scripts' headers), not from reading the implementation.

setup() {
    REPO_ROOT=$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd -P)
    SANDBOX=$(mktemp -d "${TMPDIR:-/tmp}/session-resume.XXXXXX")
    TAC_SESSION_RESUME_DIR="$SANDBOX/qwen"
    TAC_BASH_RESUME_DIR="$SANDBOX/bash"
    export TAC_SESSION_RESUME_DIR TAC_BASH_RESUME_DIR

    # A fake client: stage 1 (plan) prints an assessment, stage 2 (yolo) edits the named target. This
    # exercises the PARSER, the GATE and the HASH PROOF without calling a real model.
    cat > "$SANDBOX/fake-qwen" <<'FAKE'
#!/usr/bin/env bash
amode=''
while (( $# )); do
    case "$1" in
        --approval-mode) amode="$2"; shift 2 ;;
        *) shift ;;
    esac
done
target="$SANDBOX_TARGET"
if [[ "$amode" == "yolo" ]]; then
    printf 'acted\n' >> "$target"
    printf 'CHANGED: appended a line\n'
    exit 0
fi
printf 'VERDICT: %s\n' "${SANDBOX_VERDICT:-CONTINUE}"
printf 'REASON: the fake client says so\n'
printf 'TARGET: %s\n' "${SANDBOX_TARGET:-}"
exit 0
FAKE
    chmod +x "$SANDBOX/fake-qwen"
    TAC_QWEN_BIN="$SANDBOX/fake-qwen"
    export TAC_QWEN_BIN
}

teardown() {
    rm -rf "$SANDBOX"
}

# _boot - the current boot id, the same way both scripts read it.
_boot() { tr -d '-' < /proc/sys/kernel/random/boot_id | cut -c1-12; }

@test "qwen-session-resume: refuses with no arm record, exit 2" {
    run "$REPO_ROOT/bin/qwen-session-resume.sh"
    [ "$status" -eq 2 ]
    [[ "$output" == *"no arm record"* ]]
}

@test "qwen-session-resume: --arm records THIS boot, and a resume then refuses (boot unchanged)" {
    run "$REPO_ROOT/bin/qwen-session-resume.sh" --arm
    [ "$status" -eq 0 ]
    grep -q "^boot_id=$(_boot)$" "$TAC_SESSION_RESUME_DIR/state.env"

    # Criterion: an unchanged boot_id means the restart has not happened, so there is nothing to resume.
    run "$REPO_ROOT/bin/qwen-session-resume.sh"
    [ "$status" -eq 1 ]
    [[ "$output" == *"boot unchanged"* ]]
}

@test "qwen-session-resume: one resume per boot, and --force re-runs it (logged)" {
    "$REPO_ROOT/bin/qwen-session-resume.sh" --arm
    sed -i 's/^boot_id=.*/boot_id=aabbccddeeff/' "$TAC_SESSION_RESUME_DIR/state.env"
    export SANDBOX_VERDICT=DONE

    run "$REPO_ROOT/bin/qwen-session-resume.sh"
    [ "$status" -eq 0 ]
    grep -q '^state=finished$' "$TAC_SESSION_RESUME_DIR/resumed-boot"

    # Criterion: a finished boot never repeats by itself...
    run "$REPO_ROOT/bin/qwen-session-resume.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"already resumed and finished"* ]]

    # ...but an operator asking again is allowed, and the override is never silent.
    run "$REPO_ROOT/bin/qwen-session-resume.sh" --force
    [ "$status" -eq 0 ]
    [[ "$output" == *"FORCED"* ]]
}

@test "qwen-session-resume: CONTINUE without a TARGET does not act" {
    "$REPO_ROOT/bin/qwen-session-resume.sh" --arm
    sed -i 's/^boot_id=.*/boot_id=aabbccddeeff/' "$TAC_SESSION_RESUME_DIR/state.env"
    export SANDBOX_VERDICT=CONTINUE SANDBOX_TARGET=''

    run "$REPO_ROOT/bin/qwen-session-resume.sh"
    [ "$status" -eq 0 ]
    # Criterion: a verdict with no artefact behind it is unfalsifiable, so it must stop.
    [[ "$output" == *"no TARGET"* ]]
    grep -q '^verdict=CONTINUE$' "$TAC_SESSION_RESUME_DIR/resumed-boot"
}

@test "qwen-session-resume: a TARGET that does not exist is refused, not created" {
    "$REPO_ROOT/bin/qwen-session-resume.sh" --arm
    sed -i 's/^boot_id=.*/boot_id=aabbccddeeff/' "$TAC_SESSION_RESUME_DIR/state.env"
    export SANDBOX_VERDICT=CONTINUE SANDBOX_TARGET="$SANDBOX/does-not-exist.txt"

    run "$REPO_ROOT/bin/qwen-session-resume.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"does not exist"* ]]
    [ ! -e "$SANDBOX/does-not-exist.txt" ]
}

@test "qwen-session-resume: an action is proved by the target's hash, and UNPROVEN exits 1" {
    local target="$SANDBOX/target.txt"
    printf 'before\n' > "$target"
    "$REPO_ROOT/bin/qwen-session-resume.sh" --arm
    sed -i 's/^boot_id=.*/boot_id=aabbccddeeff/' "$TAC_SESSION_RESUME_DIR/state.env"
    export SANDBOX_VERDICT=CONTINUE SANDBOX_TARGET="$target"

    run "$REPO_ROOT/bin/qwen-session-resume.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"PROVEN"* ]]
    grep -qx 'acted' "$target"

    # A pass that reports CHANGED but leaves the file byte-identical is UNPROVEN, not done.
    printf 'before\n' > "$target"
    : > "$SANDBOX/noop-qwen"
    cat > "$SANDBOX/noop-qwen" <<'FAKE'
#!/usr/bin/env bash
amode=''
while (( $# )); do case "$1" in --approval-mode) amode="$2"; shift 2 ;; *) shift ;; esac; done
if [[ "$amode" == "yolo" ]]; then printf 'CHANGED: claimed\n'; exit 0; fi
printf 'VERDICT: CONTINUE\nREASON: fake\nTARGET: %s\n' "$SANDBOX_TARGET"
FAKE
    chmod +x "$SANDBOX/noop-qwen"
    run env TAC_QWEN_BIN="$SANDBOX/noop-qwen" "$REPO_ROOT/bin/qwen-session-resume.sh" --force
    [ "$status" -eq 1 ]
    [[ "$output" == *"UNPROVEN"* ]]
}

@test "bash-session-resume: --arm records the session, --resume refuses an unchanged boot" {
    mkdir -p "$SANDBOX/work"
    run "$REPO_ROOT/bin/bash-session-resume.sh" --arm --session t1 --cwd "$SANDBOX/work" --cmd 'true'
    [ "$status" -eq 0 ]
    grep -q '^session=t1$' "$TAC_BASH_RESUME_DIR/state.env"

    # Criterion: no changed boot_id, nothing to rebuild.
    run "$REPO_ROOT/bin/bash-session-resume.sh" --resume
    [ "$status" -eq 0 ]
    [[ "$output" == *"boot unchanged"* ]]
}

@test "bash-session-resume: --check names a missing arm record as a blocker" {
    run "$REPO_ROOT/bin/bash-session-resume.sh" --check --session t1 --cwd "$SANDBOX"
    [ "$status" -eq 1 ]
    [[ "$output" == *"state recorded"* ]]
}

@test "bash-session-resume: the unit carries KillMode=process (a oneshot kills its own daemon)" {
    # Criterion (measured 2026-12-12 02:16): without this the rebuilt session vanished with the unit.
    grep -q '^KillMode=process$' "$REPO_ROOT/systemd/bash-session-resume.service"
    grep -q '^RemainAfterExit=yes$' "$REPO_ROOT/systemd/bash-session-resume.service"
}

@test "bash-session-resume: a rebuilt session carries no tmux status bar (v2)" {
    # Wayne, 2026-12-13: "i want a bash session that survives restarts. i just dont want it to say
    # [demo] 0:bash* ...".  The bar returns with every rebuild because only the SESSION is
    # recreated, never its options — so the resume must set `status off` on the session it creates
    # or reuses.  Catches: a creation path that drops the option, which brings the bar back at the
    # next boot and nowhere else.
    local work="$SANDBOX/w2"
    mkdir -p "$work"
    run "$REPO_ROOT/bin/bash-session-resume.sh" --arm --session barless --cwd "$work" --cmd 'sleep 30'
    [ "$status" -eq 0 ]
    sed -i 's/^boot_id=.*/boot_id=aabbccddeeff/' "$TAC_BASH_RESUME_DIR/state.env"

    run "$REPO_ROOT/bin/bash-session-resume.sh" --resume
    [ "$status" -eq 0 ] || { echo "the resume itself must succeed (got '$output')"; return 1; }
    tmux has-session -t barless 2>/dev/null \
        || { echo "the resume did not create the session it claims"; return 1; }
    # The observable: the session's own option, read back from tmux.
    if [ "$(tmux show-options -t barless -v status 2>/dev/null)" != "off" ]; then
        echo "the rebuilt session carries a status bar"
        tmux kill-session -t barless 2>/dev/null
        return 1
    fi
    tmux kill-session -t barless 2>/dev/null
}

@test "session resume scripts shell-parse clean, and are executable" {
    # NOT an ASCII check: this repo's shell comments use em dashes deliberately. The ASCII rule belongs to
    # Windows .cmd/.ps1 helpers, where cmd.exe reads the bytes (measured 2026-12-11).
    for f in bin/qwen-session-resume.sh bin/bash-session-resume.sh; do
        bash -n "$REPO_ROOT/$f"
        [ -x "$REPO_ROOT/$f" ] || { echo "$f is not executable"; return 1; }
    done
}

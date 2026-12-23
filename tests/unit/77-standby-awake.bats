#!/usr/bin/env bats
# ==============================================================================
# Unit — the run scope of the Modern-Standby keeper
# ==============================================================================
# WHY. Windows Modern Standby clamps this box's dGPU to ~700 MHz and cost 3.3x at c=1 while looking
# exactly like a bad configuration (rows A3 vs A3R, 2026-11-04). The keeper defends against that, and
# Wayne's rule for it is narrow: "standby-keeper.service should only operate during runs".
#
# The dangerous failure is not "keeper off" — that is loud, because the rows come back at a third of
# the throughput. The dangerous failure is "keeper on when nothing is running", which is invisible: the
# box simply never idles, forever, and nobody correlates it with a battery that drains. So these cases
# pin the STOP side first and the START side second.
#
# Hermetic: both systemctl and gpu-busy.sh are stubs first on PATH, so no real unit is started and no
# real card is probed.
setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export SCRIPT="$REPO_ROOT/bin/standby-awake.sh"
    export STUB_STATE="$BATS_TEST_TMPDIR/state"
    mkdir -p "$STUB_STATE/stub"
    printf "inactive\n" > "$STUB_STATE/standby-keeper.service"
    printf "inactive\n" > "$STUB_STATE/autotune-resume.service"
    printf "0\n" > "$STUB_STATE/busy_rc"
    : > "$STUB_STATE/calls"
    cat > "$STUB_STATE/stub/systemctl" <<'SH'
#!/usr/bin/env bash
# stub: systemctl [--user] <action> <unit>
action=$2; unit=$3
f="$STUB_STATE/$unit"
[ -f "$f" ] || printf "inactive\n" > "$f"
case "$action" in
  is-active) cat "$f" ;;
  start) printf "active\n" > "$f"; printf "start %s\n" "$unit" >> "$STUB_STATE/calls" ;;
  stop)  printf "inactive\n" > "$f"; printf "stop %s\n" "$unit" >> "$STUB_STATE/calls" ;;
  *) exit 0 ;;
esac
SH
    cat > "$STUB_STATE/stub/gpu-busy.sh" <<'SH'
#!/usr/bin/env bash
# stub: prints a reason, exits with the test's chosen verdict (0 free, non-zero busy). A
# silent verdict is a real shape: gpu-busy.sh has exited non-zero with no text on this box
# (standby-awake.log, 2026-11-04T23:59:13Z, logged only "gpu:").
[[ -e "$STUB_STATE/busy_silent" ]] || printf "stub-reason\n"
exit "$(cat "$STUB_STATE/busy_rc")"
SH
    chmod +x "$STUB_STATE/stub/systemctl" "$STUB_STATE/stub/gpu-busy.sh"
    export PATH="$STUB_STATE/stub:$PATH"
    export STANDBY_AWAKE_MARKER="$BATS_TEST_TMPDIR/marker"
    export STANDBY_AWAKE_LOG="$BATS_TEST_TMPDIR/awake.log"
}

# A run in progress is any one of the three signals; nothing else may start the keeper.
@test "idle box stops a running keeper" {
    printf "active\n" > "$STUB_STATE/standby-keeper.service"
    run bash "$SCRIPT"
    [ "$status" -eq 0 ]
    grep -qx "stop standby-keeper.service" "$STUB_STATE/calls"
    [ "$(cat "$STUB_STATE/standby-keeper.service")" = "inactive" ]
    grep -q "STOP keeper: no run in progress" "$STANDBY_AWAKE_LOG"
}

@test "an idle box with an already-stopped keeper records no state change" {
    run bash "$SCRIPT"
    [ "$status" -eq 0 ]
    [ ! -s "$STUB_STATE/calls" ]
    [ ! -s "$STANDBY_AWAKE_LOG" ]
}

@test "the exclusive-card marker starts the keeper" {
    printf "%s\n" "$$" > "$STANDBY_AWAKE_MARKER"
    run bash "$SCRIPT"
    [ "$status" -eq 0 ]
    grep -qx "start standby-keeper.service" "$STUB_STATE/calls"
    grep -q "START keeper because marker" "$STANDBY_AWAKE_LOG"
}

@test "a stale marker with a dead owner does not start the keeper" {
    # v4: existence alone kept the box awake forever after a SIGKILLed
    # holder.  A dead owner's marker is not a run; the GPU probe (free
    # here) decides instead.
    printf "999999\n" > "$STANDBY_AWAKE_MARKER"
    run bash "$SCRIPT"
    [ "$status" -eq 0 ]
    [ ! -s "$STUB_STATE/calls" ]
}

@test "an empty marker does not start the keeper" {
    : > "$STANDBY_AWAKE_MARKER"
    run bash "$SCRIPT"
    [ "$status" -eq 0 ]
    [ ! -s "$STUB_STATE/calls" ]
}

@test "autotune owning the box starts the keeper" {
    printf "active\n" > "$STUB_STATE/autotune-resume.service"
    run bash "$SCRIPT"
    [ "$status" -eq 0 ]
    grep -qx "start standby-keeper.service" "$STUB_STATE/calls"
    grep -q "autotune" "$STANDBY_AWAKE_LOG"
}

@test "a bare sanctioned lane serving does not start the keeper" {
    # gpu-busy.sh answers FREE (rc 0) for our own lane; that is normal traffic, not a run.
    printf "0\n" > "$STUB_STATE/busy_rc"
    run bash "$SCRIPT"
    [ "$status" -eq 0 ]
    [ ! -s "$STUB_STATE/calls" ]
    [ "$(cat "$STUB_STATE/standby-keeper.service")" = "inactive" ]
}

@test "an unsanctioned workload on the card starts the keeper" {
    printf "1\n" > "$STUB_STATE/busy_rc"
    run bash "$SCRIPT"
    [ "$status" -eq 0 ]
    grep -qx "start standby-keeper.service" "$STUB_STATE/calls"
    grep -q "START keeper because gpu:stub-reason" "$STANDBY_AWAKE_LOG"
}

@test "an already-running keeper is not restarted on every tick" {
    printf "%s\n" "$$" > "$STANDBY_AWAKE_MARKER"
    printf "active\n" > "$STUB_STATE/standby-keeper.service"
    run bash "$SCRIPT"
    [ "$status" -eq 0 ]
    [ ! -s "$STUB_STATE/calls" ]
    [ ! -s "$STANDBY_AWAKE_LOG" ]
}

@test "a silent GPU verdict still says why the box is being held awake" {
    # Fail-safe direction: a non-zero exit keeps the keeper on. But an empty reason made the log
    # entry unreadable ("gpu:"), so the exit code must appear in it.
    printf "3\n" > "$STUB_STATE/busy_rc"
    : > "$STUB_STATE/busy_silent"
    run bash "$SCRIPT"
    [ "$status" -eq 0 ]
    grep -qx "start standby-keeper.service" "$STUB_STATE/calls"
    grep -q "START keeper because gpu:gpu-busy.sh exited 3 with no output" "$STANDBY_AWAKE_LOG"
}

@test "a silent BUSY verdict is named busy, not as a failed probe" {
    # Exit 1 is gpu-busy.sh's ordinary BUSY answer — busy() returns 0 for busy and the
    # dispatcher exits 1 — and plain mode prints nothing (only --json does), so the silent
    # shape IS the normal busy verdict. Logged as "exited 1 with no output" it read as a
    # broken probe; measured 2026-12-08 against a live card: idle answered 0, and the two
    # START lines this box logged were real GPU-busy moments.
    printf "1\n" > "$STUB_STATE/busy_rc"
    : > "$STUB_STATE/busy_silent"
    run bash "$SCRIPT"
    [ "$status" -eq 0 ]
    grep -qx "start standby-keeper.service" "$STUB_STATE/calls"
    grep -q "START keeper because gpu:card is BUSY (gpu-busy.sh exited 1)" "$STANDBY_AWAKE_LOG"
    # The old wording must be gone: it is what misled the 2026-12-08 report.
    ! grep -q "exited 1 with no output" "$STANDBY_AWAKE_LOG"
}

@test "the GPU probe is not run when a cheap signal already answers" {
    printf "%s\n" "$$" > "$STANDBY_AWAKE_MARKER"
    # The stub would record nothing here; instead prove the probe is skipped by making it explosive.
    printf "#!/usr/bin/env bash\nexit 42\n" > "$STUB_STATE/stub/gpu-busy.sh"
    chmod +x "$STUB_STATE/stub/gpu-busy.sh"
    run bash "$SCRIPT"
    [ "$status" -eq 0 ]
    grep -qx "start standby-keeper.service" "$STUB_STATE/calls"
}

# ─────────────────────────────────────────────────────────────────────────────
# The keeper's own sample row (v2).  The loop cannot be run to completion, so the
# sample lives in __keeper_sample and is driven here with a stub driver: clocks.log
# is the only evidence that a damped row was the CARD and not the configuration, and
# it has to explain that before anyone can act on it.
# ─────────────────────────────────────────────────────────────────────────────
@test "one sample row carries the plateau fields after the original four" {
    eval "$(sed -n '/^function __keeper_sample()/,/^}/p' "$REPO_ROOT/bin/standby-keeper.sh")"
    declare -f __keeper_sample >/dev/null

    local stub="$BATS_TEST_TMPDIR/nvidia-smi" row
    cat > "$stub" <<'EOF'
#!/usr/bin/env bash
printf '2411, 19.80 W, 22 %%, P0, 69, 3003, 0x0000000000000400\n'
EOF
    chmod +x "$stub"

    row=$(__keeper_sample "$stub")
    [[ "$row" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z, ]] \
        || { echo "the row must start with the UTC timestamp (got: $row)"; return 1; }
    # Appended, not reordered: the original four fields keep their positions.
    [[ "$row" == *",2411,19.80W,22%,P0,69,3003,0x0000000000000400" ]] \
        || { echo "the sample must append temp/max-clock/throttle after the original four (got: $row)"; return 1; }

    # A failing probe still writes ONE legible row with an empty tail (the keeper must not die).
    cat > "$stub" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
    chmod +x "$stub"
    row=$(__keeper_sample "$stub")
    [[ "$row" =~ Z,$ ]] || { echo "a failed probe must leave a timestamp-only row (got: $row)"; return 1; }

    # Wiring: the loop appends through the tested function, not a second copy of the query.
    grep -qF '__keeper_sample "$SMI" >> "$LOG"' "$REPO_ROOT/bin/standby-keeper.sh"
}

# ─────────────────────────────────────────────────────────────────────────────
# The keeper's DEFENCE (v5).  A keeper that runs but holds nothing is the worst
# shape here: standby-awake.timer reports active, the unit exits 0, and the card
# clamps anyway.  Measured 2026-12-15: the F15 tap it used to send is not
# delivered from a process with no Windows input desktop — which is every context
# this unit runs in — while it logged `nudge rc=0` for 24 minutes.
# ─────────────────────────────────────────────────────────────────────────────
# keeper_with <check-rc> <seconds> — run the real keeper against a stub host.
# The stub answers `-Check` with the verdict the case chooses and, for the
# long-lived call, records its own pid and sleeps.  Sets KEEPER_PID: a command
# substitution would return only when the backgrounded keeper exited, and `wait`
# on a pid captured that way is not a child of this shell.
keeper_with() {
    printf '%s\n' "$1" > "$STUB_STATE/hold_check_rc"
    local secs="$2"
    STANDBY_KEEPER_POWERSHELL="$STUB_STATE/stub/powershell.exe" \
    STANDBY_KEEPER_HOLD_PS="hold-awake.ps1" \
    STANDBY_KEEPER_INTERVAL=1 \
    STANDBY_KEEPER_SMI="$STUB_STATE/stub/nvidia-smi" \
    STANDBY_KEEPER_LOG="$STUB_STATE/clocks.log" \
    STANDBY_KEEPER_STATE_LOG="$STUB_STATE/keeper.log" \
        timeout -k 5 "$secs" bash "$REPO_ROOT/bin/standby-keeper.sh" >/dev/null 2>&1 &
    KEEPER_PID=$!
}

# teardown — never leave a keeper or a holder behind, whatever the case asserted.
# It asserts nothing: the recorded holder list includes pids the case already killed, and a
# `kill` that finds nothing to do is not a failure.
teardown() {
    local p
    [ -n "${KEEPER_PID:-}" ] && kill "$KEEPER_PID" 2>/dev/null
    if [ -s "${STUB_STATE:-/nonexistent}/holder_pids" ]; then
        while read -r p; do kill "$p" 2>/dev/null; done < "$STUB_STATE/holder_pids"
    fi
    return 0
}

# wait_for <file> <greppable> <seconds> — poll for a line, up to a bound.
wait_for() {
    local f="$1" pat="$2" bound="$3" i=0
    while (( i < bound * 10 )); do
        grep -qE "$pat" "$f" 2>/dev/null && return 0
        sleep 0.1
        i=$(( i + 1 ))
    done
    return 1
}

setup_keeper_stubs() {
    printf '0\n' > "$STUB_STATE/hold_check_rc"
    : > "$STUB_STATE/holder_pids"
    cat > "$STUB_STATE/stub/powershell.exe" <<'SH'
#!/usr/bin/env bash
# stub host: -Check answers the case's verdict; the long-lived call records a pid and sleeps.
for a in "$@"; do [ "$a" = "-Check" ] && check=1; done
if [ "${check:-0}" = "1" ]; then
    rc=$(cat "$STUB_STATE/hold_check_rc")
    echo "hold-awake: stub check rc=$rc"
    exit "$rc"
fi
echo "$$" >> "$STUB_STATE/holder_pids"
exec sleep 300
SH
    chmod +x "$STUB_STATE/stub/powershell.exe"
}

@test "the keeper refuses to run when the host will not accept the request" {
    # Catches: a keeper that stays up, logs nothing, and holds no request at all — the
    # exact shape of the F15 tap, which reported success while doing nothing.
    setup_keeper_stubs
    local status=0
    keeper_with 1 10
    wait "$KEEPER_PID" || status=$?
    [ "$status" -ne 0 ] || { echo "the keeper must exit non-zero when the request is refused"; return 1; }
    grep -q "hold-check rc=1" "$STUB_STATE/keeper.log" \
        || { echo "the refusal must be recorded (got: $(cat "$STUB_STATE/keeper.log" 2>/dev/null))"; return 1; }
    ! grep -q "holder started" "$STUB_STATE/keeper.log" \
        || { echo "no holder may be started after a refusal"; return 1; }
    [ ! -s "$STUB_STATE/holder_pids" ] || { echo "the holder was started despite the refusal"; return 1; }
}

@test "the keeper holds a request, and a holder that dies is recorded and restarted" {
    # Catches: the holder dying silently — the card then clamps with the unit still "active".
    setup_keeper_stubs
    local pid newpid
    keeper_with 0 25
    wait_for "$STUB_STATE/keeper.log" "holder started" 5 \
        || { echo "the keeper never reported a started holder (got: $(cat "$STUB_STATE/keeper.log"))"; return 1; }
    grep -q "SYSTEM_REQUIRED|DISPLAY_REQUIRED held" "$STUB_STATE/keeper.log" \
        || { echo "the started holder must name what it holds"; return 1; }

    pid=$(head -1 "$STUB_STATE/holder_pids")
    kill "$pid" 2>/dev/null
    wait_for "$STUB_STATE/keeper.log" "holder DIED" 5 \
        || { echo "a dead holder must be recorded (got: $(cat "$STUB_STATE/keeper.log"))"; return 1; }
    wait_for "$STUB_STATE/keeper.log" "holder restarted" 5 \
        || { echo "a dead holder must be restarted (got: $(cat "$STUB_STATE/keeper.log"))"; return 1; }
    newpid=$(tail -1 "$STUB_STATE/holder_pids")
    [ "$newpid" != "$pid" ] || { echo "the restart must be a NEW process (pid $pid again)"; return 1; }

    kill "$KEEPER_PID" 2>/dev/null
    wait_for "$STUB_STATE/keeper.log" "holder stopped" 5 \
        || { echo "stopping the keeper must release the request"; return 1; }
}

@test "the synthetic tap is no longer the keeper's defence" {
    # Catches: the inert mechanism coming back. The tap exits 0 whether or not it landed, so
    # any keeper that relies on it is a keeper that cannot tell you it is doing nothing.
    # Comments are excluded: the changelog MUST name the tap to record why it was dropped.
    ! grep -vE '^[[:space:]]*#' "$REPO_ROOT/bin/standby-keeper.sh" | grep -qE 'nudge' \
        || { echo "the keeper must not drive the F15 tap (it does not reach the host from a unit)"; return 1; }
    grep -q 'hold-awake\.ps1' "$REPO_ROOT/bin/standby-keeper.sh" \
        || { echo "the keeper must name the holder it depends on"; return 1; }
}

@test "the holder requests DISPLAY as well as SYSTEM" {
    # Catches: SYSTEM_REQUIRED alone, which measured 2026-12-22/23 does NOT stop this
    # S0-only box entering Modern Standby on Video Idle Timeout (seven Kernel-Power 506
    # entries during one autotune, SM clamped to 721/3003 MHz, row refused).  The display
    # request is the load-bearing half; dropping it must red here, not in a measurement.
    grep -q 'ES_DISPLAY_REQUIRED = 2' "$REPO_ROOT/dotfiles/hold-awake.ps1" \
        || { echo "hold-awake.ps1 must define ES_DISPLAY_REQUIRED"; return 1; }
    grep -qE 'HOLD = .*ES_SYSTEM_REQUIRED.*ES_DISPLAY_REQUIRED' "$REPO_ROOT/dotfiles/hold-awake.ps1" \
        || { echo "the held mask must include both SYSTEM and DISPLAY requests"; return 1; }
}

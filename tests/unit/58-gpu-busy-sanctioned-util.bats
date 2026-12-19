#!/usr/bin/env bats
# ==============================================================================
# Unit Tests — utilisation must not accuse the CUDA lane of being foreign to itself
# ==============================================================================
# THE REGRESSION (2026-10-23 02:34:06):
#
#   [watchdog] GPU busy — stopping llama-cuda-llama32-3b-chat (freeing VRAM;
#              Xe lane serves) [probe: util=74%>=15%]
#
# The card's only compute-app resident at that moment was the sanctioned CUDA
# lane, generating tokens for an investigator bench case. A serving llama-server
# pins utilisation far past UTIL_THRESHOLD (15%), and `busy()` asked util FIRST
# in a short-circuiting OR chain — so the probe answered BUSY about our own
# lane's work, the lock/owner/foreign signals that would have said "ours" were
# never consulted, and the watchdog stopped a healthy lane mid-request.
#
# The fix has two halves, both pinned here:
#   1. sanctioned_residents_only() — when EVERY compute-app resident is one of
#      the two sanctioned server binaries, utilisation is our own lane working
#      and must not count.
#   2. busy() asks definitive ownership evidence first and the utilisation
#      heuristic last, because only the first answer is recorded as the reason.
#
# The fail-closed direction is preserved and pinned too: an unsanctioned
# resident, or a card busy with NO compute-app listing at all, still reports
# BUSY. A false FREE would leave the lane running while a stranger holds the
# card; a false BUSY is what took the lane down.
#
# NOTE: these tests never execute bin/gpu-busy.sh's main body. They extract the
# function definitions verbatim and drive them with a stubbed nvidia-smi, so no
# real GPU state, lane or server is touched.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
SRC="$REPO_ROOT/bin/gpu-busy.sh"

setup() {
    TAC_TEST_TMPDIR="$(mktemp -d)"
    export TAC_TEST_TMPDIR
    # Keep the two real locks out of the picture: a stale /tmp/llm-bench.lock or a
    # live investigator gpu.lock on the host would make these tests pass or fail
    # for reasons that have nothing to do with the assertions.
    export LLM_BENCH_LOCK_FILE="$TAC_TEST_TMPDIR/bench.lock"
    export INVESTIGATOR_GPU_LOCK="$TAC_TEST_TMPDIR/nonexistent-gpu.lock"
    unset INVESTIGATOR_PRODUCTION_OUTPUT
    unset LLAMA_XE_SERVER_BIN
    # The host profile exports this in a real session, and the shared-memory fallback
    # (v1.16.0) changes what an empty compute-apps table means.  Default to the
    # DISCRETE reading so the pre-existing cases keep their meaning; the shared-memory
    # case sets it to 1 explicitly.
    unset TAC_HOST_PROFILE_SHARED_MEMORY
    # The per-process device-memory figure the no-device-memory exemption reads (v1.17.0).
    # `[N/A]` when unset, so the column is answerable and the asked-for-permission line
    # below is exercised; the cases that turn it off unset this to model an unreadable table.
    export STUB_APP_MEM="[N/A]"

    mkdir -p "$TAC_TEST_TMPDIR/bin"
    cat > "$TAC_TEST_TMPDIR/bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
# Stub: answers only the queries gpu-busy.sh makes, from the test environment.
case "$*" in
    # The per-process form (v1.17.0) is asked FIRST: its column list is a superset, so a
    # bare-pid match would read it as the plain table and lose the memory figure.
    *--query-compute-apps=pid,used_gpu_memory*)
        [ -n "${STUB_PIDS:-}" ] || exit 0
        while IFS= read -r _p; do
            [ -n "$_p" ] && printf '%s, %s\n' "$_p" "${STUB_APP_MEM:-[N/A]}"
        done <<< "$STUB_PIDS" ;;
    *--query-compute-apps=pid*)  printf '%s\n' "${STUB_PIDS:-}" ;;
    *--query-gpu=utilization.gpu*) printf '%s\n' "${STUB_UTIL:-0}" ;;
    *--query-gpu=memory.used*)   printf '%s\n' "${STUB_VRAM:-0}" ;;
    *) exit 0 ;;
esac
EOS
    chmod +x "$TAC_TEST_TMPDIR/bin/nvidia-smi"
    # The process table is LIVE state on this shared box: declared_workload_busy() runs
    # `pgrep -f model_selection_bench.py` (and `pgrep -x llama-bench`), so a bench running
    # while the suite executes makes it answer BUSY and flips the free-card cases.
    # Measured 2026-10-23 in CI: `reasons=declared:model_selection_bench` on cases that
    # assert "free".  Pin the probe, as the nvidia-smi stub already pins the device.
    cat > "$TAC_TEST_TMPDIR/bin/pgrep" <<'EOS'
#!/usr/bin/env bash
# Stub: no process matches in this sandbox, whatever the pattern.
exit 1
EOS
    chmod +x "$TAC_TEST_TMPDIR/bin/pgrep"
    # The lane set is LIVE state too: v1.12.0 derives each lane's port from its running
    # unit, and this box has two (:18087 chat, :18080 embedding). A suite that read them
    # would pass or fail on what is serving at that moment. Default: no units, which is
    # also the fallback path (the configured port alone).
    cat > "$TAC_TEST_TMPDIR/bin/systemctl" <<'EOS'
#!/usr/bin/env bash
# Stub: STUB_LLAMA_UNITS is "<unit> <port>" per line — the CUDA lane set as TEST state.
case "$*" in
    *list-units*)
        [ -n "${STUB_LLAMA_UNITS:-}" ] || exit 0
        awk '{print $1}' <<<"$STUB_LLAMA_UNITS"
        ;;
    *show*--value*)
        _u="${*: -1}"
        _p=$(awk -v u="$_u" '$1 == u {print $2}' <<<"${STUB_LLAMA_UNITS:-}")
        [ -n "$_p" ] || exit 1
        printf '{ path=/usr/bin/llama-cuda-server ; argv[]=/usr/bin/llama-cuda-server --port %s ; }\n' "$_p"
        ;;
    *) exit 0 ;;
esac
EOS
    chmod +x "$TAC_TEST_TMPDIR/bin/systemctl"
    # The lane-metrics probe is a live HTTP read (sanctioned_lane_serving). Pin it: a real
    # lane serving on the box while the suite runs would otherwise flip these cases, and
    # the default answers "no metric" so fail-closed is what is tested. Per-port bodies,
    # because v1.12.0 asks EVERY lane: a case makes one serve while another is idle.
    cat > "$TAC_TEST_TMPDIR/bin/curl" <<'EOS'
#!/usr/bin/env bash
_url="${*: -1}"; _port="${_url##*:}"; _port="${_port%%/*}"
_var="STUB_METRICS_${_port}"
_body="${!_var:-${STUB_METRICS:-}}"
[ -n "$_body" ] || exit 7
printf '%s\n' "$_body"
EOS
    chmod +x "$TAC_TEST_TMPDIR/bin/curl"
    export LLAMA_CUDA_LANE_PORT=18087
    unset STUB_METRICS STUB_LLAMA_UNITS
    export PATH="$TAC_TEST_TMPDIR/bin:$PATH"

    # Extract the real definitions, stopping before the script's own main block.
    # _tac-bin-lib.sh is copied beside the extract: the script sources it by a path
    # relative to its own location, and without it _self_chain/_process_executes are
    # undefined — which silently weakens the declared-workload signal AND writes a
    # "No such file" line to stderr, which BATS merges into $output.
    cp "$REPO_ROOT/bin/_tac-bin-lib.sh" "$TAC_TEST_TMPDIR/_tac-bin-lib.sh"
    cp "$REPO_ROOT/bin/_tac-lib-"*.sh "$TAC_TEST_TMPDIR/"
    local last
    last=$(grep -n '^if busy; then$' "$SRC" | tail -1 | cut -d: -f1)
    [ -n "$last" ] || { echo "could not locate the main block in $SRC" >&2; return 1; }
    # Functions only, so a case can override one predicate (the /proc scan) and still
    # drive the real busy() chain.  probe.sh is the ordinary entry point.
    head -n "$((last - 2))" "$SRC" > "$TAC_TEST_TMPDIR/probe-funcs.sh"
    cat > "$TAC_TEST_TMPDIR/probe.sh" <<'EOS'
source "$TAC_TEST_TMPDIR/probe-funcs.sh"
REASONS=()
if busy; then
    printf 'busy reasons=%s\n' "${REASONS[*]}"
else
    # v1.9.1: a FREE answer carries its own audit line, so the assertions below can
    # tell "quiet card" (reasons=none) from "free because the lane was serving its own
    # prefill" — the state that used to be indistinguishable from idle.
    printf 'free reasons=%s\n' "${REASONS[*]:-none}"
fi
EOS
}

teardown() {
    [ -n "${RESIDENT_PID:-}" ] && kill "$RESIDENT_PID" 2>/dev/null
    rm -rf "$TAC_TEST_TMPDIR"
}

# A live process whose /proc/PID/exe resolves to a path we control the sanction
# list for, so "sanctioned" is decided by the same code path the probe uses in
# production (resolved exe, never the name).
start_resident() {
    sleep 60 &
    RESIDENT_PID=$!
    # let /proc settle
    for _ in $(seq 1 20); do
        [ -e "/proc/$RESIDENT_PID/exe" ] && break
        sleep 0.1
    done
}

run_probe() {
    bash "$TAC_TEST_TMPDIR/probe.sh"
}

# run_probe_scan <pid> <exe> — drive the real busy() chain with the /proc scan pinned
# to one resident.  The scan reads LIVE /proc, so without this the box's own lanes
# would decide the case; the predicate under test is what the scan's answer does.
run_probe_scan() {
    local _pid="$1" _exe="$2"
    bash -c '
        source "$1"
        _scan_pid="$2"; _scan_exe="$3"
        _proc_scan_residents() { printf "%s|%s\n" "$_scan_pid" "$_scan_exe"; }
        REASONS=()
        if busy; then
            printf "busy reasons=%s\n" "${REASONS[*]}"
        else
            printf "free reasons=%s\n" "${REASONS[*]:-none}"
        fi
    ' _ "$TAC_TEST_TMPDIR/probe-funcs.sh" "$_pid" "$_exe"
}

@test "sanctioned resident at high utilisation is NOT busy (the 02:34 regression)" {
    start_resident
    export LLAMA_CUDA_SERVER_BIN="$(readlink -f /bin/sleep)"
    export STUB_PIDS="$RESIDENT_PID"
    export STUB_UTIL=95

    run run_probe
    [ "$status" -eq 0 ]
    # Sanctioned residents at 95% util: suppressed, and the audit line says why.
    [[ "$output" == free\ reasons=*"util-suppressed:95%"* ]]
    [[ "$output" != *"cannot-attribute"* ]]
    [[ "$output" != *"busy"* ]]
}

@test "unsanctioned resident at high utilisation is busy, and named" {
    start_resident
    export LLAMA_CUDA_SERVER_BIN="$(readlink -f /usr/bin/true)"
    export STUB_PIDS="$RESIDENT_PID"
    export STUB_UTIL=95
    # The resident must actually HOLD device memory for this case to be about a tenant:
    # since v1.17.0 a resident with no accounted memory (the suite's `sleep`, or the
    # 2026-11-16 `python3`) is exempt by that fact alone.  Stated, not left to the stub's
    # default, so the case cannot quietly become a test of the exemption instead.
    export STUB_APP_MEM="18432.00"

    run run_probe
    [ "$status" -eq 0 ]
    [[ "$output" == *"foreign-app pid=$RESIDENT_PID"* ]]
    # The utilisation reason must NOT be the one recorded: ownership explains it.
    [[ "$output" != *"util="* ]]
}

@test "high utilisation with no compute-app listing still fails closed (discrete host)" {
    # No metric either: the lane is not serving, so an unattributable util is BUSY.
    # DISCRETE host: the /proc fallback is scoped to shared-memory hosts, so an empty
    # table here is still "no residents" (the shared-memory case is pinned below).
    export TAC_HOST_PROFILE_SHARED_MEMORY=0
    export STUB_PIDS=""
    export STUB_UTIL=95

    run run_probe
    [ "$status" -eq 0 ]
    [[ "$output" == *"util=95%"* ]]
}

@test "shared-memory host: an empty compute-apps table is answered by the /proc scan" {
    # WSL2 unified memory leaves the table EMPTY while our own lanes hold the card
    # (AGENTS.md §1).  Measured 2026-11-16 15:25:12: the watchdog SIGKILLed the chat
    # lane on `util=20%>=15%` with nothing else on the card.  The scan must find the
    # sanctioned server, so utilisation is suppressed instead of killing the lane.
    start_resident
    export LLAMA_CUDA_SERVER_BIN="$(readlink -f /bin/sleep)"
    export TAC_HOST_PROFILE_SHARED_MEMORY=1
    export STUB_PIDS=""
    export STUB_UTIL=26

    run run_probe_scan "$RESIDENT_PID" "$(readlink -f /bin/sleep)"
    [ "$status" -eq 0 ]
    [[ "$output" == free\ reasons=*"util-suppressed:26%"* ]]
    [[ "$output" != *"busy"* ]]
}

@test "discrete host: the same empty table still fails closed on utilisation" {
    # The control: the /proc fallback is scoped to shared-memory hosts, so a discrete
    # card keeps the old reading — an empty table is not evidence of our own residents.
    start_resident
    export LLAMA_CUDA_SERVER_BIN="$(readlink -f /bin/sleep)"
    export TAC_HOST_PROFILE_SHARED_MEMORY=0
    export STUB_PIDS=""
    export STUB_UTIL=26

    run run_probe_scan "$RESIDENT_PID" "$(readlink -f /bin/sleep)"
    [ "$status" -eq 0 ]
    [[ "$output" == *"util=26%"* ]]
}

@test "no compute-app listing while the lane serves its own request is NOT busy (00:13:53)" {
    # The measured fault, pinned end to end: empty residency read + high utilisation.
    # `requests_processing 1` is the server saying the utilisation is its own prefill,
    # and stopping on that is stopping the lane for being busy with itself.
    export STUB_PIDS=""
    export STUB_UTIL=90
    export STUB_METRICS='# TYPE llamacpp:requests_processing gauge
llamacpp:requests_processing 1'

    run run_probe
    [ "$status" -eq 0 ]
    # The 00:13:53 shape, now with its record: free BECAUSE the lane was serving, and
    # the residency read could not attribute the utilisation to a named resident.
    [[ "$output" == *"cannot-attribute:residency-empty"* ]]
    [[ "$output" == *"lane-serving"* ]]
    [[ "$output" == *"util-suppressed:90%"* ]]
    [[ "$output" != *"busy"* ]]
}

@test "an idle lane plus an empty residency listing is still busy on utilisation" {
    # The other side of the same arm: requests_processing 0 is not an excuse.
    export STUB_PIDS=""
    export STUB_UTIL=90
    export STUB_METRICS='llamacpp:requests_processing 0'

    run run_probe
    [ "$status" -eq 0 ]
    [[ "$output" == *"util=90%"* ]]
}

@test "an unparseable metric body does not excuse utilisation" {
    export STUB_PIDS=""
    export STUB_UTIL=90
    export STUB_METRICS='<html>not metrics</html>'

    run run_probe
    [ "$status" -eq 0 ]
    [[ "$output" == *"util=90%"* ]]
}

@test "the bench lock beats a sanctioned-only card" {
    start_resident
    export LLAMA_CUDA_SERVER_BIN="$(readlink -f /bin/sleep)"
    export STUB_PIDS="$RESIDENT_PID"
    export STUB_UTIL=95
    echo "$RESIDENT_PID" > "$LLM_BENCH_LOCK_FILE"

    run run_probe
    [ "$status" -eq 0 ]
    [[ "$output" == *"lock:$LLM_BENCH_LOCK_FILE"* ]]
}

@test "idle sanctioned-only card is free" {
    start_resident
    export LLAMA_CUDA_SERVER_BIN="$(readlink -f /bin/sleep)"
    export STUB_PIDS="$RESIDENT_PID"
    export STUB_UTIL=0

    run run_probe
    [ "$status" -eq 0 ]
    # Quiet card: nothing to attribute, so no annotation. An annotation here would be
    # noise on every idle poll and would make the 00:13:53 shape ordinary.
    [ "$output" = "free reasons=none" ]
}

@test "a sanctioned-only card at high utilisation records the suppressed reading" {
    start_resident
    export LLAMA_CUDA_SERVER_BIN="$(readlink -f /bin/sleep)"
    export STUB_PIDS="$RESIDENT_PID"
    export STUB_UTIL=95

    run run_probe
    [ "$status" -eq 0 ]
    [[ "$output" == *"util-suppressed:95%"* ]]
    # A listed, sanctioned resident is attributable: the card was NOT unreadable.
    [[ "$output" != *"cannot-attribute"* ]]
}

@test "a serving lane with no residency listing is free and says both reasons" {
    export STUB_PIDS=""
    export STUB_UTIL=90
    export STUB_METRICS='llamacpp:requests_processing 1'

    run run_probe
    [ "$status" -eq 0 ]
    [[ "$output" == *"cannot-attribute:residency-empty"* ]]
    [[ "$output" == *"lane-serving"* ]]
}

@test "a serving lane on a quiet card records nothing" {
    # Suppression without a threshold breach is not an event: no annotation, because
    # a reading below UTIL_THRESHOLD was never a candidate for a stop.
    export STUB_PIDS=""
    export STUB_UTIL=3
    export STUB_METRICS='llamacpp:requests_processing 1'

    run run_probe
    [ "$status" -eq 0 ]
    [ "$output" = "free reasons=none" ]
}

# ---------------------------------------------------------------------------------
# v1.12.0 (card 62fbc8cb) — the serving check covers EVERY CUDA lane on the card.
#
# 2026-11-08 03:23:27: the watchdog stopped llama-cuda-qwen3coder-30b-chat on
# `[probe: util=91%>=15%]` while the chat lane had ZERO requests in flight and the
# EMBEDDING lane on the same card (:18080) was working — 10 slot events in the half
# minute before. Arm 2 asked :18087 only, so it answered "not serving" and utilisation
# alone decided. The narrative call riding on the stopped lane died with it.
#
# The port set is DERIVED from each running `llama-cuda-*` unit's ExecStart, so these
# cases state the property that matters: a lane the probe has never heard of is covered
# without editing a list.
# ---------------------------------------------------------------------------------

@test "the card's embedding lane serving suppresses utilisation while the CHAT port is idle (03:23:27)" {
    _units=$'llama-cuda-qwen3coder-30b-chat.service 18087\n'
    _units+=$'llama-cuda-qwen3embedding-embed.service 18080'
    export STUB_LLAMA_UNITS="$_units"
    export STUB_METRICS_18087='llamacpp:requests_processing 0'
    export STUB_METRICS_18080='llamacpp:requests_processing 1'
    export STUB_UTIL=91
    # No compute-app listing: the state the incident was in, where the residency arm
    # cannot answer and utilisation is the last word.
    export STUB_PIDS=""

    run run_probe
    [ "$status" -eq 0 ]
    [[ "$output" == free\ reasons=*"lane-serving:18080"* ]]
    [[ "$output" == *"util-suppressed:91%"* ]]
    [[ "$output" != *"busy reasons"* ]]
}

@test "a lane the probe has never heard of is covered, because the port comes from its unit" {
    # The property, not the instance: a new lane at a new port needs no edit here or
    # in the probe — only a running unit that names its own port.
    export STUB_LLAMA_UNITS=$'llama-cuda-qwen3coder-30b-chat.service 18087\nllama-cuda-newlane-chat.service 18099'
    export STUB_METRICS_18087='llamacpp:requests_processing 0'
    export STUB_METRICS_18099='llamacpp:requests_processing 3'
    export STUB_UTIL=91
    export STUB_PIDS=""

    run run_probe
    [ "$status" -eq 0 ]
    [[ "$output" == free\ reasons=*"lane-serving:18099"* ]]
}

@test "a foreign resident still stops the lane even while a sanctioned lane reports a request" {
    # The falsifier the card names. foreign_apps_busy() runs BEFORE the utilisation arm
    # and is not suppressed by a serving lane, so widening the serving check can only
    # ever remove a util-driven stop — never shield a stranger holding the card.
    start_resident
    export LLAMA_CUDA_SERVER_BIN="$(readlink -f /usr/bin/true)"
    export STUB_PIDS="$RESIDENT_PID"
    export STUB_UTIL=91
    # A stranger worth shielding against is one holding device memory; see the note on
    # "unsanctioned resident at high utilisation" above.
    export STUB_APP_MEM="18432.00"
    export STUB_LLAMA_UNITS='llama-cuda-qwen3embedding-embed.service 18080'
    export STUB_METRICS_18080='llamacpp:requests_processing 1'

    run run_probe
    [ "$status" -eq 0 ]
    [[ "$output" == *"foreign-app pid=$RESIDENT_PID"* ]]
    [[ "$output" != *"lane-serving"* ]]
}

@test "no unit listing degrades to the configured port alone (the 1.11.0 behaviour)" {
    # Fail-closed direction: an unreadable unit set contributes nothing, and the
    # configured port is still asked — so the worst case is the single-port probe
    # this replaces, never a silent FREE.
    export STUB_LLAMA_UNITS=""
    export STUB_METRICS_18087='llamacpp:requests_processing 0'
    export STUB_UTIL=91

    run run_probe
    [ "$status" -eq 0 ]
    [[ "$output" == *"busy reasons=util=91%"* ]]
    [[ "$output" != *"lane-serving"* ]]
}

@test "a unit whose ExecStart names no port contributes nothing" {
    # Ports are parsed, never assumed: a lane started without --port must not make the
    # probe ask a guessed port, where an unrelated listener could answer for us.
    export STUB_LLAMA_UNITS='llama-cuda-noport-chat.service noport'
    export STUB_METRICS_18087='llamacpp:requests_processing 0'
    export STUB_UTIL=91

    run run_probe
    [ "$status" -eq 0 ]
    [[ "$output" == *"busy reasons=util=91%"* ]]
    [[ "$output" != *"lane-serving"* ]]
}

# ── FOREIGN-APP-001: a resident holding no device memory is not a tenant ────────
# Measured 2026-11-16, twice in one evening (17:39:49 and 18:04:50):
#   GPU busy — stopping llama-cuda-llama32-3b-chat to free VRAM ... [probe:
#     foreign-app pid=N python3 exe=/usr/bin/python3.12]
# The resident was a plain `python3 scripts/e2e_smoke.py` that matched neither cmdline
# pattern, so a healthy serving lane was taken down for a process nvidia-smi showed
# holding no accounted device memory.  Each case below states the wrong outcome it
# catches; the CONTROL case is what stops a blanket "any interpreter is exempt" fix —
# an interpreter that DOES hold device memory must still be foreign.

@test "foreign-app: an interpreter holding no device memory is not a tenant" {
    start_resident
    export LLAMA_CUDA_SERVER_BIN="$(readlink -f /usr/bin/true)"
    export STUB_PIDS="$RESIDENT_PID"
    export STUB_APP_MEM="[N/A]"
    export STUB_UTIL=0

    run run_probe
    # Catches: the 2026-11-16 stop — a resident with no device memory read as foreign.
    [ "$status" -eq 0 ]
    [[ "$output" == free* ]]
    [[ "$output" != *"foreign-app"* ]]
}

@test "foreign-app CONTROL: an interpreter holding device memory IS still foreign" {
    start_resident
    export LLAMA_CUDA_SERVER_BIN="$(readlink -f /usr/bin/true)"
    export STUB_PIDS="$RESIDENT_PID"
    export STUB_APP_MEM="18432.00"
    export STUB_UTIL=0

    run run_probe
    # Catches: a fix that exempts every non-sanctioned resident, or every interpreter —
    # which would let a real tenant hold the card while the lane kept serving.
    [ "$status" -eq 0 ] || { echo "expected busy, got: $output"; return 1; }
    [[ "$output" == *"foreign-app pid=$RESIDENT_PID"* ]]
}

@test "foreign-app: a reported ZERO is device memory, never an exemption" {
    start_resident
    export LLAMA_CUDA_SERVER_BIN="$(readlink -f /usr/bin/true)"
    export STUB_PIDS="$RESIDENT_PID"
    export STUB_APP_MEM="0"
    export STUB_UTIL=0

    run run_probe
    # Catches: reading 0 MiB as "no memory" — the class is "none REPORTED", and a driver
    # that can account 0 for a process can account more for it a second later.
    [[ "$output" == *"foreign-app pid=$RESIDENT_PID"* ]]
}

@test "foreign-app: an UNREADABLE memory table fails closed and is still foreign" {
    start_resident
    export LLAMA_CUDA_SERVER_BIN="$(readlink -f /usr/bin/true)"
    export STUB_PIDS="$RESIDENT_PID"
    export STUB_APP_MEM="[N/A]"
    export STUB_UTIL=0
    # Model a driver that answers the plain table but not the per-process one.
    cat > "$TAC_TEST_TMPDIR/bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
case "$*" in
    *--query-compute-apps=pid,used_gpu_memory*) exit 1 ;;
    *--query-compute-apps=pid*) printf '%s\n' "${STUB_PIDS:-}" ;;
    *) exit 0 ;;
esac
EOS
    chmod +x "$TAC_TEST_TMPDIR/bin/nvidia-smi"

    run run_probe
    # Catches: treating a FAILED READ as "no memory reported" — the exemption leaves a
    # lane UP, so its failure direction must be the foreign-app verdict.
    [[ "$output" == *"foreign-app pid=$RESIDENT_PID"* ]]
}

@test "foreign-app: a pid absent from the memory table is not exempt" {
    start_resident
    export LLAMA_CUDA_SERVER_BIN="$(readlink -f /usr/bin/true)"
    export STUB_PIDS="$RESIDENT_PID"
    export STUB_APP_MEM="[N/A]"
    export STUB_UTIL=0
    cat > "$TAC_TEST_TMPDIR/bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
case "$*" in
    *--query-compute-apps=pid,used_gpu_memory*) printf '999999, [N/A]\n' ;;
    *--query-compute-apps=pid*) printf '%s\n' "${STUB_PIDS:-}" ;;
    *) exit 0 ;;
esac
EOS
    chmod +x "$TAC_TEST_TMPDIR/bin/nvidia-smi"

    run run_probe
    # Catches: reading another process's row as this one's. A table that does not name
    # the pid is not a reading about it.
    [[ "$output" == *"foreign-app pid=$RESIDENT_PID"* ]]
}

# ==============================================================================
# ADMITTANCE (T-JARVIS-134, 2026-11-26) — an unattributable reading must not
# strand the lane it stopped.
# ==============================================================================
# The defect these pin is SELF-PERPETUATING by construction: when residency is
# unreadable and no lane is serving, utilisation could only ever answer BUSY, the
# watchdog stopped the lane, and a stopped lane can never become "serving" to
# clear the verdict. Nothing the watchdog itself did could ever lift it.
#
# The fix is an ADMITTANCE test, and its direction is the reason it is safe: it
# can only ever DECLINE a stop. Two conditions must both hold — residency really
# is empty, and free memory is at least a whole lane's footprint. Anything else
# falls through to the pre-existing fail-closed path, so every case that used to
# answer BUSY still does.

@test "admittance: empty residency + room for a footprint declines the stop, and says why" {
    export GPU_LANE_FOOTPRINT_MIB=20000
    export STUB_PIDS=""
    export STUB_UTIL=95
    export STUB_VRAM=1000
    cat > "$TAC_TEST_TMPDIR/bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
case "$*" in
    *--query-compute-apps*) exit 0 ;;
    *--query-gpu=utilization.gpu*) printf '%s\n' "${STUB_UTIL:-0}" ;;
    *--query-gpu=memory.free*) printf '40000\n' ;;
    *--query-gpu=memory.used*) printf '%s\n' "${STUB_VRAM:-0}" ;;
    *) exit 0 ;;
esac
EOS
    chmod +x "$TAC_TEST_TMPDIR/bin/nvidia-smi"

    run run_probe
    # The verdict, the label, and the arithmetic that decided it. A stop that is
    # declined silently is the 1.9.1 defect again, so the figures must travel.
    [[ "$output" == "free reasons="* ]]
    [[ "$output" == *"cannot-attribute:residency-empty"* ]]
    [[ "$output" == *"admittance:free=40000MiB>=footprint=20000MiB"* ]]
    [[ "$output" == *"util-suppressed:95%>=15%"* ]]
}

@test "admittance: empty residency WITHOUT room still stops the lane (fail-closed intact)" {
    export GPU_LANE_FOOTPRINT_MIB=20000
    export STUB_PIDS=""
    export STUB_UTIL=95
    export STUB_VRAM=15000
    cat > "$TAC_TEST_TMPDIR/bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
case "$*" in
    *--query-compute-apps*) exit 0 ;;
    *--query-gpu=utilization.gpu*) printf '%s\n' "${STUB_UTIL:-0}" ;;
    *--query-gpu=memory.free*) printf '1179\n' ;;
    *--query-gpu=memory.used*) printf '%s\n' "${STUB_VRAM:-0}" ;;
    *) exit 0 ;;
esac
EOS
    chmod +x "$TAC_TEST_TMPDIR/bin/nvidia-smi"

    run run_probe
    # Catches: treating "unreadable residency" as "probably ours". The card cannot
    # fit a lane, so something else holds the memory and the stop must stand.
    [[ "$output" == "busy reasons="* ]]
    [[ "$output" == *"util=95%>=15%"* ]]
}

@test "admittance: an UNDECLARED footprint is skipped, never compared as zero" {
    unset GPU_LANE_FOOTPRINT_MIB
    export STUB_PIDS=""
    export STUB_UTIL=95
    export STUB_VRAM=1000
    cat > "$TAC_TEST_TMPDIR/bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
case "$*" in
    *--query-compute-apps*) exit 0 ;;
    *--query-gpu=utilization.gpu*) printf '%s\n' "${STUB_UTIL:-0}" ;;
    *--query-gpu=memory.free*) printf '40000\n' ;;
    *--query-gpu=memory.used*) printf '%s\n' "${STUB_VRAM:-0}" ;;
    *) exit 0 ;;
esac
EOS
    chmod +x "$TAC_TEST_TMPDIR/bin/nvidia-smi"

    run run_probe
    # Catches the fail-open this test was written for: `(( x >= ))` reads an empty
    # operand as 0, so an unset footprint admitted every card with any free memory
    # and the probe answered FREE on a busy card. Measured before the fix:
    # `admittance:free=40000MiB>=footprint=MiB`. An undeclared machine fact must
    # leave the pre-existing behaviour alone.
    [[ "$output" == "busy reasons="* ]]
    [[ "$output" != *"admittance:"* ]]
}

#!/usr/bin/env bats
# =============================================================================
# Stop-and-fix (2026-12-23): bench signal halt, CI-gate bounded wait,
# autotune live-server reuse, clean-room restore health bound.
#
# Measured defects these falsify:
#   * TERM during bench row 2 ran cleanup, restored production, then the
#     sweep CONTINUED to row 3 autotune (signal rc set, never read).
#   * Bench waited 3600s at the CI gate, refused, relaunched, waited
#     3060s more: 111 minutes, zero rows, no heartbeat.
#   * Autotune row 2 (67.1G): 11 launches, most of 2h45 was reloads of
#     identical parameters between phases.
#   * Clean-room restore health bound 90s < a large tenant's ~110s load.
# Hermetic: stubs only, no server, no GPU, no CI.
# =============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

setup() {
    TMP="$(mktemp -d)"
    export HOME="$TMP/home"; mkdir -p "$HOME"
}

teardown() { rm -rf "$TMP"; }

@test "ci gate: default [w] bound is 600s with heartbeat, then named refusal" {
    run env -u TAC_CI_WAIT_SECONDS -u TAC_CI_POLL_SECONDS \
        TAC_CI_GATE_CHOICE=w TAC_GH_BIN=/nonexistent-gh bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_cleanroom_runners_in_flight() { return 0; }
        sleep() { :; }
        _tac_ci_gate
    ' _ "$REPO_ROOT"
    [ "$status" -eq 7 ]
    [[ "$output" == *"waiting up to 600s"* ]]
    [[ "$output" == *"still waiting for CI: 60s elapsed"* ]]
    [[ "$output" == *"STILL in flight after 600s"* ]]
    [[ "$output" == *"TAC_CI_WAIT_SECONDS"* ]]
    [[ "$output" != *"3600s"* ]]
}

@test "ci gate: banner quotes the real wait and poll defaults" {
    printf 'r\n' > "$TMP/answer"
    run env -u TAC_CI_WAIT_SECONDS -u TAC_CI_POLL_SECONDS \
        TAC_CI_PROMPT_FD="$TMP/answer" bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_ci_gate_ask "" 1
    ' _ "$REPO_ROOT"
    [[ "$output" == *"wait up to 600s"* ]]
    [[ "$output" == *"polling every 30s"* ]]
    [[ "$output" != *"3600s"* ]]
    [[ "$output" != *"polling every 300s"* ]]
}

# Extract the live-server helpers from autotune-model.sh (sourcing the whole
# file would run a sweep) and exercise them with stub curl/pids.
_live_harness() {
    awk '/^_bench_stop\(\)/,/^}$/' \
        "$REPO_ROOT/scripts/autotune-model.sh" > "$TMP/live.sh"
    awk '/^__autotune_live_signature\(\)/,/^}$/' \
        "$REPO_ROOT/scripts/autotune-model.sh" >> "$TMP/live.sh"
    awk '/^__autotune_live_reusable\(\)/,/^}$/' \
        "$REPO_ROOT/scripts/autotune-model.sh" >> "$TMP/live.sh"
    awk '/^__autotune_live_record\(\)/,/^}$/' \
        "$REPO_ROOT/scripts/autotune-model.sh" >> "$TMP/live.sh"
    awk '/^__autotune_live_forget\(\)/,/^}$/' \
        "$REPO_ROOT/scripts/autotune-model.sh" >> "$TMP/live.sh"
    awk '/^__autotune_live_stop\(\)/,/^}$/' \
        "$REPO_ROOT/scripts/autotune-model.sh" >> "$TMP/live.sh"
    grep -q "__autotune_live_reusable" "$TMP/live.sh"
}

@test "autotune reuse: signature separates every launch-changing parameter" {
    _live_harness
    run bash -c '
        source "$1/live.sh"
        MODEL_PATH=/m.gguf TUNE_THREADS=10 _arch=qwen
        a=$(__autotune_live_signature bench 1000 1024 256 auto 999 q8_0 q8_0 off 1)
        b=$(__autotune_live_signature bench 2000 1024 256 auto 999 q8_0 q8_0 off 1)
        c=$(__autotune_live_signature ttft 1000 1024 256 auto 999 q8_0 q8_0 off 1)
        TUNE_THREADS=8
        d=$(__autotune_live_signature bench 1000 1024 256 auto 999 q8_0 q8_0 off 1)
        [ "$a" != "$b" ] && [ "$a" != "$d" ] && [ "$a" = "$c" ] && echo SIG_OK
    ' _ "$TMP"
    [ "$status" -eq 0 ]
    [[ "$output" == *"SIG_OK"* ]]
}

@test "autotune reuse: exact match + health reuses; mismatch/dead/opt-out refuse" {
    _live_harness
    run bash -c '
        source "$1/live.sh"
        warn() { printf "%s\n" "$*" >&2; }
        curl() { printf "{\"status\":\"ok\"}"; }
        MODEL_PATH=/m.gguf TUNE_THREADS=10 _arch=qwen AUTOTUNE_PORT=18082
        sig=$(__autotune_live_signature bench 1000 1024 256 auto 999 q8_0 q8_0 off 1)
        sleep 30 & live_pid=$!
        _BENCH_PID=$live_pid _BENCH_LOG=/tmp/x.log
        __autotune_live_record "$sig"
        __autotune_live_reusable bench "$sig" || { echo NO_REUSE; kill $live_pid; exit 1; }
        [ "$_BENCH_PID" = "$live_pid" ] || { echo WRONG_PID; kill $live_pid; exit 1; }
        if __autotune_live_reusable bench "${sig}X"; then echo MISMATCH_REUSED; kill $live_pid; exit 1; fi
        if LLM_AUTOTUNE_REUSE_SERVER=0 __autotune_live_reusable bench "$sig"; then
            echo OPTOUT_REUSED; kill $live_pid; exit 1
        fi
        __autotune_live_stop
        sleep 1
        if kill -0 $live_pid 2>/dev/null; then echo NOT_STOPPED; kill -9 $live_pid; exit 1; fi
        if __autotune_live_reusable bench "$sig"; then echo DEAD_REUSED; exit 1; fi
        echo REUSE_OK
    ' _ "$TMP"
    [ "$status" -eq 0 ]
    [[ "$output" == *"REUSE_OK"* ]]
    [[ "$output" == *"reusing live server"* ]]
}

@test "autotune reuse: forget stops the recorded server, not just its record" {
    # Falsifier for v278: mismatch/mainline callers forget then cleanup_gpu;
    # hermetic cleanup skips the CUDA kill and waits on the port, so a
    # record-only forget leaves our own server holding it (e2e 120s timeout).
    _live_harness
    run bash -c '
        source "$1/live.sh"
        warn() { :; }
        MODEL_PATH=/m.gguf TUNE_THREADS=10 _arch=qwen AUTOTUNE_PORT=18082
        sig=$(__autotune_live_signature bench 1000 1024 256 auto 999 q8_0 q8_0 off 1)
        sleep 30 & live_pid=$!
        _BENCH_PID=$live_pid _BENCH_LOG=/tmp/x.log
        __autotune_live_record "$sig"
        __autotune_live_forget
        sleep 1
        if kill -0 $live_pid 2>/dev/null; then echo FORGET_LEFT_SERVER; kill -9 $live_pid; exit 1; fi
        [ ! -e "/tmp/at-live-server-$$" ] || { echo RECORD_LEFT; exit 1; }
        echo FORGET_OK
    ' _ "$TMP"
    [ "$status" -eq 0 ]
    [[ "$output" == *"FORGET_OK"* ]]
}

@test "autotune reuse: ttft refuses a flash-attn-off fallback server" {
    _live_harness
    run bash -c '
        source "$1/live.sh"
        warn() { :; }
        curl() { printf "{\"status\":\"ok\"}"; }
        MODEL_PATH=/m.gguf TUNE_THREADS=10 _arch=qwen AUTOTUNE_PORT=18082
        sig=$(__autotune_live_signature ttft 1000 1024 256 auto 999 q8_0 q8_0 off 1)
        sleep 30 & live_pid=$!
        _BENCH_PID=$live_pid _BENCH_LOG=/tmp/x.log _LIVE_FA=off
        __autotune_live_record "$sig"
        if __autotune_live_reusable ttft "$sig"; then echo FA_OFF_REUSED; kill $live_pid; exit 1; fi
        kill $live_pid
        echo FA_OK
    ' _ "$TMP"
    [ "$status" -eq 0 ]
    [[ "$output" == *"FA_OK"* ]]
}

@test "bench: signal rc is checked at gate, row top, row end and final return" {
    local f="$REPO_ROOT/scripts/11g-llm-bench.sh" n
    n=$(grep -c 'if (( __bench_signal_rc != 0 ))' "$f")
    [ "$n" -ge 4 ]
    grep -q 'return "$__bench_signal_rc"   # 130/143' "$f"
    grep -q "_bench_halt_rc=\"\$__bench_signal_rc\"" "$f"
}

@test "autotune: reuse is wired into bench_once, bench_once_multi, ttft, quality" {
    local f="$REPO_ROOT/scripts/autotune-model.sh" n
    n=$(grep -c '__autotune_live_reusable' "$f")
    [ "$n" -ge 5 ]
    grep -q "trap 'exit 130' INT" "$f"
    grep -q "trap 'exit 143' TERM" "$f"
    # exit trap stops the live server before restoring lanes
    local stop_line restore_line
    stop_line=$(grep -n '__autotune_live_stop' "$f" | head -1 | cut -d: -f1)
    restore_line=$(grep -n '__llm_restore_stopped_lanes' "$f" | head -1 | cut -d: -f1)
    [ "$stop_line" -lt "$restore_line" ]
}

@test "cleanroom: restore health bound defaults to 240s" {
    grep -q 'TAC_CLEANROOM_RESTORE_HEALTH_TIMEOUT_S:-240' \
        "$REPO_ROOT/bin/_tac-lib-cleanroom.sh"
    ! grep -q 'TAC_CLEANROOM_RESTORE_HEALTH_TIMEOUT_S:-90' \
        "$REPO_ROOT/bin/_tac-lib-cleanroom.sh"
}

@test "stop-fix: probe payloads carry a fresh nonce so reuse cannot serve prefill from cache" {
    run grep -c '_bench_nonce_payload "$payload_file"' scripts/autotune-model.sh
    [ "$output" -ge 1 ]
    # filled payload regenerates every probe (no existence cache)
    run grep -c 'gen_fill_payload "$c" "$payload_file"' scripts/autotune-model.sh
    [ "$output" -ge 1 ]
    ! grep -q '\[\[ -f $payload_file \]\] || gen_fill_payload' scripts/autotune-model.sh
    # TTFT payload builder nonces too
    grep -q 'uuid.uuid4' tools/autotune/http_probe.py
    local py="${TAC_PYTHON:-.venv/bin/python3}"
    [ -x "$py" ] || skip "no repo venv python for payload import"
    run "$py" -c "
import json, tempfile, pathlib, sys
sys.path.insert(0, '.')
from tools.autotune.http_probe import build_ttft_payload
d = pathlib.Path(tempfile.mkdtemp())
build_ttft_payload(128, d/'a.json', 'hello world ')
build_ttft_payload(128, d/'b.json', 'hello world ')
a = json.loads((d/'a.json').read_text())['messages'][0]['content']
b = json.loads((d/'b.json').read_text())['messages'][0]['content']
assert a != b and a.startswith('[probe '), (a[:40], b[:40])
print('nonce-ok')"
    [ "$status" -eq 0 ]
    [[ "$output" == *"nonce-ok"* ]]
}

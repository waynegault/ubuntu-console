#!/usr/bin/env bats
# ==============================================================================
# Unit Tests — .basalt packs in model scan/list/use (BASALT-MODEL-001)
# ==============================================================================
# Wayne, 2026-12-18: "model scan should see .basalt packs and be able to set
# it as an active model."  A pack is a registry row tagged backend=basalt,
# discovered only on the Spark/aarch64 profile, listed distinctly from GGUF
# rows, and served only through bin/basalt-lane.sh — never llama.cpp,
# llama-bench or the depth probe.  Every case here is hermetic: temp store,
# fake pack, stub lane script, stub health endpoint (a python http server on
# an ephemeral port would still be a socket; the lane stub instead writes the
# health body the curl stub serves — no, simpler: BASALT_PORT points at a
# one-shot python server the stub lane starts, exactly like the real lane).
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

setup() {
    TMP="$(mktemp -d)"
    export HOME="$TMP/home"
    # Hermetic: the CI pytest bridge holds a batch heavy-job lock and exports
    # HEAVY_JOB_HELD, which makes the Basalt lock preflight skip its stub and
    # start the lane — the busy-lock case then fails only in CI. The stub is
    # the holder under test, so no enclosing hold may leak in.
    unset HEAVY_JOB_HELD
    mkdir -p "$HOME"
    source "$REPO_ROOT/scripts/01-constants.sh"
    source "$REPO_ROOT/scripts/11a-llm-registry.sh"
    source "$REPO_ROOT/scripts/03-design-tokens.sh"
    source "$REPO_ROOT/scripts/05-ui-engine.sh"
    source "$REPO_ROOT/scripts/_startup-env.sh"
    source "$REPO_ROOT/scripts/prompt-sets.sh"
    source "$REPO_ROOT/scripts/11c-llm-server.sh"
    source "$REPO_ROOT/scripts/11d-llm-gpu.sh"
    source "$REPO_ROOT/scripts/11e-llm-model.sh"
    export LLM_REGISTRY="$TMP/models.conf"
    export LLAMA_MODEL_DIR="$TMP/active"
    export LLAMA_DRIVE_ROOT="$TMP"
    export LLM_STATE_DIR="$TMP/state"
    export TAC_STATE_DIR="$TMP/tac-state"
    export ACTIVE_LLM_FILE="$TMP/active_llm"
    export LLM_DEFAULT_FILE="$TMP/default_model.conf"
    export QUANT_GUIDE="$TMP/no-quant-guide.conf"
    export __LLAMA_DRIVE_MOUNTED=1
    mkdir -p "$LLAMA_MODEL_DIR/qwen4-35b-a3b/basalt-NVFP4" "$LLM_STATE_DIR" "$TAC_STATE_DIR"
    printf 'fake-pack-bytes' > "$LLAMA_MODEL_DIR/qwen4-35b-a3b/basalt-NVFP4/Qwen4-35B-A3B-NVFP4.basalt"
    truncate -s 400M "$LLAMA_MODEL_DIR/alpha.gguf"
    __gguf_metadata() { printf 'Alpha|qwen2|40|8192|8\n'; }
    # Stubs for the llama-server probes sync_state/list would otherwise run.
    __llm_server_running() { return 1; }
    __test_port() { return 1; }
    __llm_quant_rating() { printf 'unknown\n'; }
    # Spark profile by declaration, as on the ASUS.
    export TAC_HOST_PROFILE_ID="asus-n1n-rtx-spark"
    export TAC_HOST_PROFILE_ARCH="aarch64"
    export TAC_HOST_PROFILE_SHARED_MEMORY=1
    export TAC_HOST_PROFILE_CUDA=1
    # Fake engine binary + stub lane that serves /health like the real one.
    export BASALT_BIN="$TMP/basalt-bin"
    printf '#!/bin/sh\nexit 0\n' > "$BASALT_BIN"; chmod +x "$BASALT_BIN"
    export BASALT_PORT=18099
    export BASALT_LANE_BIN="$TMP/basalt-lane-stub.sh"
    cat > "$BASALT_LANE_BIN" <<'STUB'
#!/usr/bin/env bash
# Stub basalt-lane: record argv, serve /health like Basalt (json.dumps
# spacing, '"loaded": true'), die on SIGTERM.
printf '%s\n' "$@" > "$BASALT_STUB_ARGV"
_ctx=32768; _prev=""
for _a in "$@"; do [ "$_prev" = "--ctx" ] && _ctx="$_a"; _prev="$_a"; done
python3 - "$BASALT_PORT" "$_ctx" <<'PY' &
import http.server, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        import json, os
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length else b""
        req = os.environ.get("BASALT_STUB_REQUESTS")
        if req:
            with open(req, "a", encoding="utf-8") as fh:
                fh.write(body.decode("utf-8", "replace") + "\n")
        out = json.dumps({"choices": [{"message": {"role": "assistant",
            "content": "OK"}, "finish_reason": "stop"}],
            "usage": {"prompt_tokens": 1, "completion_tokens": 1}}).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(out)))
        self.end_headers(); self.wfile.write(out)
    def do_GET(self):
        import json
        body = json.dumps({"status": "ok", "loaded": True,
                           "loading": False, "service": "basalt",
                           "max_context": int(sys.argv[2])}).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PY
child=$!
trap 'kill $child 2>/dev/null; exit 0' TERM INT
while :; do sleep 1; done
STUB
    chmod +x "$BASALT_LANE_BIN"
    export BASALT_STUB_ARGV="$TMP/lane-argv.txt"
    export BASALT_STUB_REQUESTS="$TMP/lane-requests.jsonl"
    # Isolate the heavy-job locks: preflight must never read the real
    # box locks, or a serving lane on the ASUS fails hermetic tests
    # with its own BUSY record (2026-12-19).  Lock tests override this.
    export BASALT_HEAVY_JOB_BIN="$TMP/heavy-job-free-stub"
    printf '#!/bin/sh\necho "heavy-job: free"\n' > "$BASALT_HEAVY_JOB_BIN"
    chmod +x "$BASALT_HEAVY_JOB_BIN"
    export BASALT_LOAD_TIMEOUT_S=30
    export BASALT_HEALTH_POLL_S=1
    export BASALT_STOP_TIMEOUT_S=10
    printf '%s\n' "$LLM_REGISTRY_HEADER" > "$LLM_REGISTRY"
}

teardown() {
    # Never leave a stub lane (or its health server) behind.
    if [[ -f "$LLM_STATE_DIR/basalt-lane.pid" ]]; then
        kill -TERM "$(cat "$LLM_STATE_DIR/basalt-lane.pid")" 2>/dev/null || true
        sleep 1
    fi
    # The systemd-served case deletes the pid file on purpose; the stub
    # then holds bats' stdout pipe open forever and the file wedges
    # (measured 2026-12-30, CI 111 wedged 900s, local stubs left behind).
    # Kill by the stub's unique TMP path regardless of the pid file.
    pkill -TERM -f "$BASALT_LANE_BIN" 2>/dev/null || true
    sleep 1
    pkill -KILL -f "$BASALT_LANE_BIN" 2>/dev/null || true
    rm -rf "$TMP"
}

basalt_row() { awk -F'|' '$15 == "basalt" {print; exit}' "$LLM_REGISTRY"; }
basalt_num() { awk -F'|' '$15 == "basalt" {print $1; exit}' "$LLM_REGISTRY"; }

@test "basalt: scan registers the pack as backend=basalt at full schema width" {
    run __model_scan
    [ "$status" -eq 0 ] || { echo "scan failed: $output"; return 1; }
    local row; row="$(basalt_row)"
    [ -n "$row" ] || { echo "no basalt row: $(cat "$LLM_REGISTRY")"; return 1; }
    # Full schema width is the header's width (53 since spec_draft_sampling
    # joined as col 53; pack_sha256 stays col 52) — derive it from the one
    # definition so the next column cannot strand a stale literal here.
    [ "$(awk -F'|' '{print NF}' <<< "$LLM_REGISTRY_HEADER")" -eq 53 ] \
        || { echo "header is not 53 fields: $LLM_REGISTRY_HEADER"; return 1; }
    [ "$(awk -F'|' '{print NF}' <<< "$row")" \
        -eq "$(awk -F'|' '{print NF}' <<< "$LLM_REGISTRY_HEADER")" ] \
        || { echo "row is not full schema width: $row"; return 1; }
    [ "$(awk -F'|' '{print $3}' <<< "$row")" = "qwen4-35b-a3b/basalt-NVFP4/Qwen4-35B-A3B-NVFP4.basalt" ]
    [ "$(awk -F'|' '{print $6}' <<< "$row")" = "basalt" ]
    # The GGUF row is untouched and still llama.
    [ "$(awk -F'|' '$3 == "alpha.gguf" {print $15}' "$LLM_REGISTRY")" = "llama_server" ]
}

@test "basalt: scan on the Dell profile registers no pack and says why" {
    export TAC_HOST_PROFILE_ID="intel-xe-cuda"
    export TAC_HOST_PROFILE_ARCH="x86_64"
    export TAC_HOST_PROFILE_SHARED_MEMORY=0
    run __model_scan
    [ "$status" -eq 0 ] || { echo "scan failed: $output"; return 1; }
    [ -z "$(basalt_row)" ] || { echo "Dell profile registered a pack"; return 1; }
    [[ "$output" == *".basalt pack(s)"* && "$output" == *"Spark/aarch64"* ]] \
        || { echo "the skip was not named: $output"; return 1; }
}

@test "basalt: plain scan does not hash; --hash-basalt records the pack hash" {
    run __model_scan
    [ "$status" -eq 0 ]
    # Fake pack is not the known 32.0 GiB pack, so no hash is invented.
    [ -z "$(awk -F'|' '$15 == "basalt" {print $52}' "$LLM_REGISTRY")" ] \
        || { echo "plain scan recorded a hash it never took"; return 1; }
    run __model_scan --hash-basalt
    [ "$status" -eq 0 ] || { echo "hash scan failed: $output"; return 1; }
    local want; want=$(sha256sum "$LLAMA_MODEL_DIR/qwen4-35b-a3b/basalt-NVFP4/Qwen4-35B-A3B-NVFP4.basalt" | cut -d' ' -f1)
    [ "$(awk -F'|' '$15 == "basalt" {print $52}' "$LLM_REGISTRY")" = "$want" ] \
        || { echo "recorded hash is not the pack hash"; return 1; }
    # And a later plain scan carries it instead of dropping it.
    run __model_scan
    [ "$(awk -F'|' '$15 == "basalt" {print $52}' "$LLM_REGISTRY")" = "$want" ] \
        || { echo "plain rescan dropped the recorded hash"; return 1; }
}

@test "basalt: list shows the pack distinctly (human ENGINE, json engine)" {
    __model_scan >/dev/null
    run __model_list
    [ "$status" -eq 0 ] || { echo "list failed: $output"; return 1; }
    [[ "$output" == *"ENGINE"* && "$output" == *"basalt"* && "$output" == *"llama"* ]] \
        || { echo "ENGINE column missing/distinctness lost: $output"; return 1; }
    run __model_list --json
    [[ "$output" == *'"engine":"basalt"'* && "$output" == *'"engine":"llama"'* ]] \
        || { echo "json engine tags missing: $output"; return 1; }
    run __model_list --plain
    [[ "$output" == *"|basalt"* ]] || { echo "plain engine tag missing: $output"; return 1; }
}

@test "basalt: model use serves through the lane and flags the row active" {
    __model_scan >/dev/null
    local n; n="$(basalt_num)"
    run __model_use "$n"
    [ "$status" -eq 0 ] || { echo "use failed: $output"; return 1; }
    [ "$(cat "$ACTIVE_LLM_FILE")" = "qwen4-35b-a3b/basalt-NVFP4/Qwen4-35B-A3B-NVFP4.basalt" ]
    grep -q -- "--pack" "$BASALT_STUB_ARGV" \
        || { echo "lane was not given --pack: $(cat "$BASALT_STUB_ARGV")"; return 1; }
    grep -qx -- "--serve" "$BASALT_STUB_ARGV" \
        || { echo "lane was not given --serve (CI gate would prompt): $(cat "$BASALT_STUB_ARGV")"; return 1; }
    [ "$(awk -F'|' '$15 == "basalt" {print $21}' "$LLM_REGISTRY")" = "yes" ] \
        || { echo "row not flagged in_vram/active"; cat "$LLM_REGISTRY"; return 1; }
    run __model_status --plain
    [[ "$output" == *"engine=basalt"* && "$output" == *"online=1"* ]] \
        || { echo "status does not report the basalt lane: $output"; return 1; }
    run __model_stop
    [ "$status" -eq 0 ] || { echo "stop failed: $output"; return 1; }
    [ ! -f "$ACTIVE_LLM_FILE" ] || { echo "active pointer survived stop"; return 1; }
}

@test "basalt: missing binary refuses and leaves the active model unchanged" {
    __model_scan >/dev/null
    printf 'alpha.gguf\n' > "$ACTIVE_LLM_FILE"
    export BASALT_BIN="$TMP/no-such-binary"
    run __model_use "$(basalt_num)"
    [ "$status" -ne 0 ]
    [[ "$output" == *"BASALT_BIN"* && "$output" == *"active model unchanged"* ]] \
        || { echo "refusal not named: $output"; return 1; }
    [ "$(cat "$ACTIVE_LLM_FILE")" = "alpha.gguf" ]
}

@test "basalt: wrong host refuses and leaves the active model unchanged" {
    __model_scan >/dev/null
    printf 'alpha.gguf\n' > "$ACTIVE_LLM_FILE"
    export TAC_HOST_PROFILE_ID="intel-xe-cuda"
    export TAC_HOST_PROFILE_ARCH="x86_64"
    export TAC_HOST_PROFILE_SHARED_MEMORY=0
    run __model_use "$(basalt_num)"
    [ "$status" -ne 0 ]
    [[ "$output" == *"Spark/aarch64"* ]] || { echo "refusal not named: $output"; return 1; }
    [ "$(cat "$ACTIVE_LLM_FILE")" = "alpha.gguf" ]
}

@test "basalt: recorded-hash mismatch refuses under BASALT_VERIFY_SHA256=1" {
    __model_scan --hash-basalt >/dev/null
    printf 'tampered' >> "$LLAMA_MODEL_DIR/qwen4-35b-a3b/basalt-NVFP4/Qwen4-35B-A3B-NVFP4.basalt"
    printf 'alpha.gguf\n' > "$ACTIVE_LLM_FILE"
    export BASALT_VERIFY_SHA256=1
    run __model_use "$(basalt_num)"
    [ "$status" -ne 0 ]
    [[ "$output" == *"hash mismatch"* ]] || { echo "mismatch not named: $output"; return 1; }
    [ "$(cat "$ACTIVE_LLM_FILE")" = "alpha.gguf" ]
}

@test "basalt: missing pack refuses and leaves the active model unchanged" {
    __model_scan >/dev/null
    rm "$LLAMA_MODEL_DIR/qwen4-35b-a3b/basalt-NVFP4/Qwen4-35B-A3B-NVFP4.basalt"
    printf 'alpha.gguf\n' > "$ACTIVE_LLM_FILE"
    run __model_use "$(basalt_num)"
    [ "$status" -ne 0 ]
    [[ "$output" == *"pack not found"* ]] || { echo "refusal not named: $output"; return 1; }
    [ "$(cat "$ACTIVE_LLM_FILE")" = "alpha.gguf" ]
}

@test "basalt: autotune-rows refuses a pack explicitly and skips it in derived scopes" {
    __model_scan >/dev/null
    run env LLM_REGISTRY="$LLM_REGISTRY" HEAVY_JOB_HELD=1 LLAMA_CUDA_LANE_UNIT="llama-cuda-test.service" TAC_HOST_PRIMARY_LANE="llama-cuda-test.service" \
        "$REPO_ROOT/bin/autotune-rows.sh" "$(basalt_num)"
    [ "$status" -ne 0 ]
    [[ "$output" == *".basalt pack"* ]] || { echo "explicit refusal missing: $output"; return 1; }
    # Derived scope selection is an awk over the registry; pin its predicate
    # against the real file so a scope edit cannot re-add the pack silently.
    grep -q '\$15 != "basalt"' "$REPO_ROOT/bin/autotune-rows.sh" \
        || { echo "derived scopes no longer exclude backend=basalt"; return 1; }
}

@test "basalt: scan names its Basalt outcome, never silence (PR #16 validation)" {
    run __model_scan
    [ "$status" -eq 0 ] || { echo "scan failed: $output"; return 1; }
    [[ "$output" == *"1 pack(s) registered as engine=basalt"* ]] \
        || { echo "scan did not name the registered pack: $output"; return 1; }
}

@test "gguf metadata: NUL bytes in a name emit no null-byte warning" {
    # Restore the real reader (setup stubs it) and feed it a GGUF whose
    # general.name carries a NUL byte: awk sprintf("%c",0) used to emit the
    # NUL into command substitution (repeated bash warnings on every scan).
    source "$REPO_ROOT/scripts/11d-llm-gpu.sh"
    python3 - "$TMP/nul.gguf" <<'PY'
import struct, sys
def kv_str(key, val):
    kb, vb = key.encode(), val
    return struct.pack('<Q', len(kb)) + kb + struct.pack('<I', 8) + struct.pack('<Q', len(vb)) + vb
data = b'GGUF' + struct.pack('<I', 3) + struct.pack('<Q', 0) + struct.pack('<Q', 2)
data += kv_str('general.architecture', b'qwen2')
data += kv_str('general.name', b'Alpha\x00Beta')
open(sys.argv[1], 'wb').write(data)
PY
    run bash -c 'source "$1/scripts/11d-llm-gpu.sh"; meta=$(__gguf_metadata "$2"); printf "%s\n" "$meta"' _ "$REPO_ROOT" "$TMP/nul.gguf"
    [ "$status" -eq 0 ] || { echo "metadata read failed: $output"; return 1; }
    [[ "$output" != *"ignored null byte"* ]] \
        || { echo "null-byte warning still emitted: $output"; return 1; }
    [[ "$output" == *"AlphaBeta|qwen2|"* ]] \
        || { echo "name/arch not parsed past the NUL: $output"; return 1; }
}

@test "basalt: busy heavy-job lock refuses up front naming the holder, no lane started" {
    __model_scan >/dev/null
    printf 'alpha.gguf\n' > "$ACTIVE_LLM_FILE"
    export BASALT_HEAVY_JOB_BIN="$TMP/heavy-job-stub"
    printf '#!/bin/sh\necho "heavy-job: BUSY — class=measure pid=4242 cmd=model bench 4"\n' > "$BASALT_HEAVY_JOB_BIN"
    chmod +x "$BASALT_HEAVY_JOB_BIN"
    run __model_use "$(basalt_num)"
    [ "$status" -ne 0 ]
    [[ "$output" == *"BUSY"* && "$output" == *"pid=4242"* && "$output" == *"active model unchanged"* ]] \
        || { echo "lock refusal did not name holder: $output"; return 1; }
    [ ! -f "$BASALT_STUB_ARGV" ] || { echo "lane was started behind a busy lock"; return 1; }
    [ "$(cat "$ACTIVE_LLM_FILE")" = "alpha.gguf" ]
}

@test "basalt: a batch (CI pytest) holder does not refuse model use" {
    __model_scan >/dev/null
    printf 'alpha.gguf\n' > "$ACTIVE_LLM_FILE"
    export BASALT_HEAVY_JOB_BIN="$TMP/heavy-job-stub"
    cat > "$BASALT_HEAVY_JOB_BIN" <<'STUB'
#!/bin/sh
case "$*" in
    *"--class serve"*) echo "heavy-job: free" ;;
    *) echo "heavy-job: BUSY — class=batch pid=4242 cmd=pytest tests/ --timeout=120 -q" ;;
esac
STUB
    chmod +x "$BASALT_HEAVY_JOB_BIN"
    run __model_use "$(basalt_num)"
    [ "$status" -eq 0 ] || { echo "batch holder refused model use: $output"; return 1; }
    [[ "$output" == *"is the active model"* ]] \
        || { echo "lane did not become active: $output"; return 1; }
}

@test "basalt: a class-less legacy pytest holder is batch, not measure" {
    __model_scan >/dev/null
    printf 'alpha.gguf\n' > "$ACTIVE_LLM_FILE"
    export BASALT_HEAVY_JOB_BIN="$TMP/heavy-job-stub"
    cat > "$BASALT_HEAVY_JOB_BIN" <<'STUB'
#!/bin/sh
case "$*" in
    *"--class serve"*) echo "heavy-job: free" ;;
    *) echo "heavy-job: BUSY — pid=4242 started=2026-12-19T13:03:54+00:00 cmd=pytest tests/ --timeout=120 -q" ;;
esac
STUB
    chmod +x "$BASALT_HEAVY_JOB_BIN"
    run __model_use "$(basalt_num)"
    [ "$status" -eq 0 ] || { echo "legacy pytest holder refused model use: $output"; return 1; }
    [[ "$output" == *"is the active model"* ]] \
        || { echo "lane did not become active: $output"; return 1; }
}

@test "basalt: load timeout kills the whole lane group, no orphan wrapper" {
    __model_scan >/dev/null
    printf 'alpha.gguf\n' > "$ACTIVE_LLM_FILE"
    # Lane stub that never serves health and spawns a child, like the
    # heavy-job wrapper waiting on the lock.
    cat > "$BASALT_LANE_BIN" <<'STUB'
#!/usr/bin/env bash
sleep 60 &
echo $! > "$BASALT_STUB_CHILD_PID"
wait
STUB
    chmod +x "$BASALT_LANE_BIN"
    export BASALT_STUB_CHILD_PID="$TMP/lane-child.pid"
    export BASALT_LOAD_TIMEOUT_S=2
    export BASALT_STOP_TIMEOUT_S=5
    run __model_use "$(basalt_num)"
    [ "$status" -ne 0 ]
    [[ "$output" == *"did not report loaded"* ]] \
        || { echo "timeout not named: $output"; return 1; }
    [ "$(cat "$ACTIVE_LLM_FILE")" = "alpha.gguf" ]
    [ ! -f "$LLM_STATE_DIR/basalt-lane.pid" ] \
        || { echo "pid file survived timeout cleanup"; return 1; }
    local child; child="$(cat "$BASALT_STUB_CHILD_PID")"
    sleep 1
    if kill -0 "$child" 2>/dev/null; then
        kill -KILL "$child" 2>/dev/null || true
        echo "orphan lane child $child survived timeout cleanup"; return 1
    fi
}

@test "suspend: aged legacy bare-shell marker is stale; purpose markers protected" {
    # 2026-12-18: marker owned by Wayne's interactive bash (aged 1h01m) wedged
    # model use 5. Legacy pid-only + bare shell + aged => stale; a v59
    # purpose=serve marker of the same age is a deliberate hold.
    source "$REPO_ROOT/bin/_tac-bin-lib.sh"
    local f="$TMP/legacy.suspend"
    printf '%s\n' "$$" > "$f"
    touch -d "@$(( $(date +%s) - 7200 ))" "$f"
    run _tac_suspend_held "$f"
    [ "$status" -ne 0 ] || { echo "aged legacy shell marker read HELD: $output"; return 1; }
    [[ "$output" == *"bare shell"* && ! -e "$f" ]] \
        || { echo "stale shell marker not named/cleared: $output"; return 1; }
    TAC_SUSPEND_PURPOSE=serve _tac_suspend_acquire "$f"
    touch -d "@$(( $(date +%s) - 7200 ))" "$f"
    _tac_suspend_held "$f" \
        || { echo "purpose=serve marker wrongly stale"; return 1; }
    [ "$(_tac_suspend_pid "$f")" = "$$" ]
    _tac_suspend_release "$f"
}

@test "suspend: recycled pid (start-time mismatch) is stale" {
    source "$REPO_ROOT/bin/_tac-bin-lib.sh"
    local f="$TMP/recycled.suspend"
    printf '%s 1 measure bash\n' "$$" > "$f"
    run _tac_suspend_held "$f"
    [ "$status" -ne 0 ]
    [[ "$output" == *"recycled"* && ! -e "$f" ]] \
        || { echo "pid reuse not named/cleared: $output"; return 1; }
}

@test "ci gate: no controlling terminal refuses at once, never prompts" {
    # setsid lane: stdin may be a tty, /dev/tty does not open. The gate must
    # refuse rc7 immediately, not prompt 60s and default to WAIT (2026-12-18).
    run setsid bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_cleanroom_runners_in_flight() { return 0; }
        TAC_GH_BIN=/bin/true _tac_ci_gate
    ' _ "$REPO_ROOT" </dev/null
    [ "$status" -eq 7 ] || { echo "gate status $status: $output"; return 1; }
    [[ "$output" == *"REFUSING"* && "$output" != *"choice:"* && "$output" != *"defaulting to WAIT"* ]] \
        || { echo "gate prompted or waited: $output"; return 1; }
}

@test "basalt: health probe matches json.dumps spacing, rejects loading" {
    # PR #16 validation 4: the real server loaded in 11.7 s but the probe
    # waited 240 s for the compact '"loaded":true', which Basalt's
    # json.dumps serialisation never emits.
    curl() { printf '%s' '{"status": "ok", "loaded": true, "loading": false}'; }
    run __model_basalt_health_ok
    [ "$status" -eq 0 ]
    curl() { printf '%s' '{"loaded":true}'; }
    run __model_basalt_health_ok
    [ "$status" -eq 0 ]
    curl() { printf '%s' '{"loaded": true, "loading": true}'; }
    run __model_basalt_health_ok
    [ "$status" -ne 0 ]
    curl() { printf '%s' '{"loaded": false, "loading": true}'; }
    run __model_basalt_health_ok
    [ "$status" -ne 0 ]
}

@test "basalt: autotune saves measured tps/verdict and tuned kv to the row" {
    source "$REPO_ROOT/scripts/11b-llm-autotune.sh"
    __model_scan >/dev/null
    cat > "$BASALT_LANE_BIN" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$BASALT_STUB_ARGV"
out=""
while (( $# )); do case "$1" in --out) out="$2"; shift 2 ;; *) shift ;; esac; done
printf '%s\n' '{"serving_kv":"nvfp4","tps":101.5,"prefill_tps":900.0,"meas_spread_pct":1.2,"meas_drift_pct":17.5,"meas_state":"certified","status":"certified"}' > "$out"
STUB
    chmod +x "$BASALT_LANE_BIN"
    run __model_basalt_autotune "$(basalt_num)"
    [ "$status" -eq 0 ] || { echo "autotune failed: $output"; return 1; }
    grep -qx -- "--autotune" "$BASALT_STUB_ARGV" \
        || { echo "lane not given --autotune: $(cat "$BASALT_STUB_ARGV")"; return 1; }
    [ "$(awk -F'|' '$15 == "basalt" {print $18}' "$LLM_REGISTRY")" = "101.5" ] \
        || { echo "tps not saved: $(basalt_row)"; return 1; }
    [ "$(awk -F'|' '$15 == "basalt" {print $19}' "$LLM_REGISTRY")" = "yes" ]
    [ "$(awk -F'|' '$15 == "basalt" {print $45}' "$LLM_REGISTRY")" = "certified" ] \
        || { echo "meas_state not saved: $(basalt_row)"; return 1; }
    [ "$(__model_basalt_row_kv "qwen4-35b-a3b/basalt-NVFP4/Qwen4-35B-A3B-NVFP4.basalt")" = "nvfp4" ] \
        || { echo "tuned kv not read back: $(basalt_row)"; return 1; }
}

@test "basalt: clock sampler start returns promptly under command substitution" {
    # 2026-12-18 hang: sampler subshell inherited the $(...) pipe, so the
    # substitution never returned and autotune sat 40+ min, engine loaded.
    mkdir -p "$TMP/bin"
    printf '#!/bin/sh\necho "1000,2000,50"\n' > "$TMP/bin/nvidia-smi"
    chmod +x "$TMP/bin/nvidia-smi"
    sed -n '/^__basalt_sample_clocks()/,/^}/p' "$REPO_ROOT/bin/basalt-lane.sh" > "$TMP/sampler.sh"
    run timeout 5 env PATH="$TMP/bin:$PATH" bash -c '
        source "$1"
        pid="$(__basalt_sample_clocks "$2")"
        kill "$pid" 2>/dev/null
        printf "%s\n" "$pid"
    ' _ "$TMP/sampler.sh" "$TMP/clocks.csv"
    [ "$status" -eq 0 ] || { echo "sampler start hung/failed: $output"; return 1; }
    [[ "$output" =~ ^[0-9]+$ ]] || { echo "no sampler pid: $output"; return 1; }
}

@test "suspend: own-shell serve marker does not wedge claim; stop releases it" {
    # 2026-12-19: GGUF claim stamps the interactive shell pid purpose=serve;
    # the next model use from that shell refused its own hold and model
    # stop would not release it — Wayne rm'd the marker by hand.
    source "$REPO_ROOT/bin/_tac-bin-lib.sh"
    export LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$TMP/cuda.suspend"
    TAC_SUSPEND_PURPOSE=serve _tac_suspend_acquire "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE"
    [ "$(_tac_suspend_pid "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE")" = "$$" ]
    __llm_gpu_foreign_owner() { return 1; }
    _tac_vram_holder_identities() { return 0; }
    systemctl() { return 1; }
    export LLAMA_CUDA_LANE_UNIT="" LLAMA_LANE_SPECS="" LLAMA_LANE_KEEP_UNITS=""
    run __model_use_claim_cuda_card
    [ "$status" -eq 0 ] || { echo "own-shell marker refused claim: $output"; return 1; }
    [[ "$output" != *"held by a live sweep"* ]] || { echo "own hold named foreign: $output"; return 1; }
    # Re-acquire is re-entrant for the owner pid.
    TAC_SUSPEND_PURPOSE=serve _tac_suspend_acquire "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE"
}

@test "active pointer: record re-asserts over a stale Basalt pointer" {
    # 2026-12-19 Basalt->GGUF restore: server loaded, witness found the
    # pointer no longer recording the GGUF file and stopped the healthy
    # server. The launch re-asserts its own pointer before failing.
    printf 'qwen4-35b-a3b/basalt-NVFP4/Qwen4-35B-A3B-NVFP4.basalt\n' > "$ACTIVE_LLM_FILE"
    run __model_use_record_active "alpha.gguf"
    [ "$status" -eq 0 ] || { echo "record failed: $output"; return 1; }
    [ "$(cat "$ACTIVE_LLM_FILE")" = "alpha.gguf" ]
    rm -f "$ACTIVE_LLM_FILE"
    run __model_use_record_active "alpha.gguf"
    [ "$status" -eq 0 ]
    [ "$(cat "$ACTIVE_LLM_FILE")" = "alpha.gguf" ]
}

@test "basalt: own-shell serve marker handed to lane, not refused" {
    # 2026-12-19: model use 4 stamped Wayne's shell purpose=serve; model
    # use 5 launched basalt-lane setsid-detached, so the lane could not
    # see the marker owner as an ancestor and refused its own console.
    __model_scan >/dev/null
    export LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$TMP/cuda.suspend"
    TAC_SUSPEND_PURPOSE=serve _tac_suspend_acquire "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE"
    [ "$(_tac_suspend_pid "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE")" = "$$" ]
    run __model_use "$(basalt_num)"
    [ "$status" -eq 0 ] || { echo "own-shell marker refused basalt use: $output"; return 1; }
    [ ! -f "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE" ] \
        || { echo "own-shell marker not handed over: $(cat "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE")"; return 1; }
    run __model_stop
    [ "$status" -eq 0 ]
}

@test "suspend: serve and measure children take over ancestor serve marker" {
    # 2026-12-20: model use 4 stamped Wayne's shell purpose=serve, then
    # model autotune 4 (measure child of that shell) refused its own
    # shell's marker. A serve marker is the shell's card claim, so a
    # measure run inherits it; only an ancestor MEASURE marker (parent
    # sweep) is refused.
    export LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$TMP/cuda.suspend"
    TAC_SUSPEND_PURPOSE=serve _tac_suspend_acquire "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE"
    run env TAC_SUSPEND_PURPOSE=measure bash -c \
        'source "$1"; _tac_suspend_acquire "$2" && _tac_suspend_pid "$2"' _ \
        "$REPO_ROOT/bin/_tac-bin-lib.sh" "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE"
    [ "$status" -eq 0 ] || { echo "measure child refused ancestor serve marker: $output"; return 1; }
    [ "$(_tac_suspend_pid "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE")" != "$$" ]
    [ "$(_tac_suspend_field "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE" 3)" = "measure" ]
    # Parent re-stamps serve (child is gone) for the serve-child leg.
    TAC_SUSPEND_PURPOSE=serve _tac_suspend_acquire "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE"
    [ "$(_tac_suspend_pid "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE")" = "$$" ]
    run env TAC_SUSPEND_PURPOSE=serve bash -c \
        'source "$1"; _tac_suspend_acquire "$2" && _tac_suspend_pid "$2"' _ \
        "$REPO_ROOT/bin/_tac-bin-lib.sh" "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE"
    [ "$status" -eq 0 ] || { echo "serve child refused ancestor marker: $output"; return 1; }
    [ "$(_tac_suspend_pid "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE")" != "$$" ]
}

@test "basalt: already active with a new --ctx-size restarts at that ctx" {
    __model_scan >/dev/null
    local n; n="$(basalt_num)"
    run __model_use "$n"
    [ "$status" -eq 0 ] || { echo "first use failed: $output"; return 1; }
    # Same ctx: early return, no restart.
    run __model_use "$n"
    [ "$status" -eq 0 ] || { echo "second use failed: $output"; return 1; }
    [[ "$output" == *"already active"* && "$output" == *"ctx 32768"* ]] \
        || { echo "same-ctx reuse not named: $output"; return 1; }
    # New ctx: must restart, never silently ignore the request.
    export TAC_CTX_SIZE=65536
    run __model_use "$n"
    [ "$status" -eq 0 ] || { echo "ctx-change use failed: $output"; return 1; }
    [[ "$output" == *"serving ctx 32768, requested ctx 65536"* \
        && "$output" == *"restarting"* ]] \
        || { echo "ctx mismatch not named: $output"; return 1; }
    grep -A1 -x -- "--ctx" "$BASALT_STUB_ARGV" | grep -qx "65536" \
        || { echo "lane not relaunched at 65536: $(cat "$BASALT_STUB_ARGV")"; return 1; }
    run curl -s "http://127.0.0.1:$BASALT_PORT/health"
    [[ "$output" == *'"max_context": 65536'* ]] \
        || { echo "health does not report 65536: $output"; return 1; }
}

@test "basalt: ctx-change restart is not refused by our own lane's serve lock" {
    __model_scan >/dev/null
    local n; n="$(basalt_num)"
    run __model_use "$n"
    [ "$status" -eq 0 ] || { echo "first use failed: $output"; return 1; }
    # The serving lane holds the serve lock under its own pid, exactly
    # as on the ASUS: preflight must exempt it, not refuse the restart.
    local lane_pid; lane_pid="$(cat "$LLM_STATE_DIR/basalt-lane.pid")"
    export BASALT_HEAVY_JOB_BIN="$TMP/heavy-job-own-lane-stub"
    cat > "$BASALT_HEAVY_JOB_BIN" <<STUB
#!/bin/sh
if [ "\$1" = "--class" ]; then
    echo "heavy-job: BUSY — class=serve pid=$lane_pid started=2026-12-19T22:58:17+00:00 cmd=bash basalt-lane.sh --serve --ctx 32768"
else
    echo "heavy-job: free"
fi
STUB
    chmod +x "$BASALT_HEAVY_JOB_BIN"
    export TAC_CTX_SIZE=65536
    run __model_use "$n"
    [ "$status" -eq 0 ] || { echo "ctx-change restart refused: $output"; return 1; }
    [[ "$output" == *"restarting"* ]] \
        || { echo "restart not named: $output"; return 1; }
    run curl -s "http://127.0.0.1:$BASALT_PORT/health"
    [[ "$output" == *'"max_context": 65536'* ]] \
        || { echo "health does not report 65536: $output"; return 1; }
}

# _fake_outcome_tool — a stand-in llm_outcome_cases.py that records its
# argv and writes a scored artefact, so the eval dispatch/artefact/report
# wiring is proved without asking a fake pack 13 questions.
_fake_outcome_tool() {
    mkdir -p "$TMP/fake-repo/tools"
    cat > "$TMP/fake-repo/tools/llm_outcome_cases.py" <<'PY'
import json, os, sys
args = sys.argv[1:]
with open(os.environ["OUTCOME_ARGV"], "w", encoding="utf-8") as fh:
    fh.write("\n".join(args) + "\n")
write = args[args.index("--write") + 1]
artefact = {
    "tool": "llm_outcome_cases",
    "model": args[args.index("--model") + 1],
    "summary": {"cases": 13, "accuracy": 0.5,
                "counts": {"correct": 6, "incorrect": 4, "abstain": 2, "invalid": 1}},
    "results": [],
}
with open(write, "w", encoding="utf-8") as fh:
    json.dump(artefact, fh)
print(json.dumps(artefact))
PY
    cat > "$TMP/fake-repo/tools/llm_task_quality.py" <<'PY'
import json, os, sys
args = sys.argv[1:]
workload = args[args.index("--workload") + 1]
lines = [ln for ln in sys.stdin.read().splitlines() if ln.strip()]
log = os.environ.get("CHECKER_LOG")
if log:
    with open(log, "a", encoding="utf-8") as fh:
        fh.write("%s %d\n" % (workload, len(lines)))
if os.environ.get("FAKE_CHECKER_FAIL_WORKLOAD") == workload:
    print(json.dumps({"workload": workload, "error": "fake broken checker"}))
    sys.exit(2)
print(json.dumps({"workload": workload, "passed": len(lines),
                  "probes": len(lines), "policy": "strict"}))
PY
    export TACTICAL_REPO_ROOT="$TMP/fake-repo"
    export TAC_PYTHON="$(command -v python3)"
    export OUTCOME_ARGV="$TMP/outcome-argv.txt"
    export CHECKER_LOG="$TMP/checker-log.txt"
}

@test "basalt eval: outcome cases run against the lane, artefacts and report land, lane stops" {
    __model_scan >/dev/null
    _fake_outcome_tool
    local n; n="$(basalt_num)"
    run model eval "$n"
    [ "$status" -eq 0 ] || { echo "eval failed: $output"; return 1; }
    [[ "$output" == *"evaluated"* ]] || { echo "not evaluated: $output"; return 1; }
    grep -qx -- "--run" "$OUTCOME_ARGV"
    grep -A1 -x -- "--base-url" "$OUTCOME_ARGV" | grep -qx "http://127.0.0.1:$BASALT_PORT/v1" \
        || { echo "outcome tool not pointed at the Basalt lane: $(cat "$OUTCOME_ARGV")"; return 1; }
    local safe="qwen4-35b-a3b_basalt-NVFP4_Qwen4-35B-A3B-NVFP4.basalt"
    [ -f "$LLM_STATE_DIR/evals/latest/${safe}.outcomes.json" ] \
        || { echo "latest outcomes artefact missing"; return 1; }
    [ -f "$LLM_STATE_DIR/outcomes/${safe}.json" ] \
        || { echo "outcomes/ artefact missing"; return 1; }
    local report="$LLM_STATE_DIR/evals/latest/${safe}.capability.json"
    grep -q '"status": "evaluated"' "$report" || { echo "report: $(cat "$report")"; return 1; }
    grep -q '"accuracy": 0.5' "$report"
    grep -q '"host_supported": true' "$report"
    # The lane this eval started is stopped; nothing was active before.
    [ ! -f "$ACTIVE_LLM_FILE" ] || { echo "active pointer left behind"; return 1; }
    run curl -s --max-time 2 "http://127.0.0.1:$BASALT_PORT/health"
    [ "$status" -ne 0 ] || { echo "lane left serving after eval: $output"; return 1; }
}

@test "basalt eval: a lane already serving the pack is left serving" {
    __model_scan >/dev/null
    _fake_outcome_tool
    local n; n="$(basalt_num)"
    run __model_use "$n"
    [ "$status" -eq 0 ] || { echo "use failed: $output"; return 1; }
    run model eval "$n"
    [ "$status" -eq 0 ] || { echo "eval failed: $output"; return 1; }
    [[ "$output" == *"evaluated"* ]]
    run curl -s --max-time 2 "http://127.0.0.1:$BASALT_PORT/health"
    [[ "$output" == *'"loaded": true'* ]] \
        || { echo "pre-existing lane was stopped by eval: $output"; return 1; }
    [ "$(cat "$ACTIVE_LLM_FILE")" = "qwen4-35b-a3b/basalt-NVFP4/Qwen4-35B-A3B-NVFP4.basalt" ]
}

@test "basalt eval: the previously active model is restored afterwards" {
    __model_scan >/dev/null
    _fake_outcome_tool
    local n alpha_num
    n="$(basalt_num)"
    alpha_num="$(awk -F'|' '$3 == "alpha.gguf" {print $1; exit}' "$LLM_REGISTRY")"
    printf 'alpha.gguf\n' > "$ACTIVE_LLM_FILE"
    # Record the restore call instead of launching the fake GGUF; the
    # Basalt arm delegates to the real __model_use.
    eval "$(declare -f __model_use | sed '1s/__model_use/__model_use_real/')"
    __model_use() {
        if [[ "$1" == "$alpha_num" ]]
        then
            printf 'restored %s\n' "$1" > "$TMP/restore-call"
            return 0
        fi
        __model_use_real "$@"
    }
    run model eval "$n"
    [ "$status" -eq 0 ] || { echo "eval failed: $output"; return 1; }
    grep -qx "restored $alpha_num" "$TMP/restore-call" \
        || { echo "prior model not restored: $output"; return 1; }
}

@test "basalt eval: identity mismatch fails and scores nothing" {
    __model_scan >/dev/null
    _fake_outcome_tool
    __llm_serving_identity() { printf 'Other-Pack.basalt\n'; return 1; }
    run model eval "$(basalt_num)"
    [ "$status" -eq 1 ] || { echo "rc=$status: $output"; return 1; }
    [[ "$output" == *"failed_identity_mismatch"* ]]
    [ ! -f "$OUTCOME_ARGV" ] || { echo "outcome tool ran against the wrong model"; return 1; }
    local report="$LLM_STATE_DIR/evals/latest/qwen4-35b-a3b_basalt-NVFP4_Qwen4-35B-A3B-NVFP4.basalt.capability.json"
    grep -q '"status": "failed_identity_mismatch"' "$report"
    grep -q '"identity": "mismatch"' "$report"
}

@test "basalt eval: contract probes run beside outcomes and promote to latest" {
    __model_scan >/dev/null
    _fake_outcome_tool
    local n; n="$(basalt_num)"
    run model eval "$n"
    [ "$status" -eq 0 ] || { echo "eval failed: $output"; return 1; }
    local safe="qwen4-35b-a3b_basalt-NVFP4_Qwen4-35B-A3B-NVFP4.basalt"
    [ -f "$LLM_STATE_DIR/evals/latest/${safe}.contract.json" ] \
        || { echo "latest contract artefact missing: $output"; return 1; }
    # Same probes, same repeat as the GGUF phase: legal x3, agentic x3.
    grep -qx "legal 3" "$CHECKER_LOG" || { echo "checker: $(cat "$CHECKER_LOG")"; return 1; }
    grep -qx "agentic 3" "$CHECKER_LOG"
    [ "$(wc -l < "$BASALT_STUB_REQUESTS")" -eq 6 ] \
        || { echo "probe POSTs: $(cat "$BASALT_STUB_REQUESTS")"; return 1; }
    grep -q '"max_tokens": 4096' "$BASALT_STUB_REQUESTS" \
        || grep -q '"max_tokens":4096' "$BASALT_STUB_REQUESTS" \
        || { echo "contract budget not 4096: $(cat "$BASALT_STUB_REQUESTS")"; return 1; }
    local report="$LLM_STATE_DIR/evals/latest/${safe}.capability.json"
    grep -q '"contract": "evaluated"' "$report" || { echo "report: $(cat "$report")"; return 1; }
    grep -q '"contract_artefact":' "$report"
    grep -q '"passed": 3' "$report"
}

@test "basalt eval: contract-only run skips outcomes entirely" {
    __model_scan >/dev/null
    _fake_outcome_tool
    local n; n="$(basalt_num)"
    export LLM_BENCH_SKIP_OUTCOMES=1
    run model eval "$n"
    [ "$status" -eq 0 ] || { echo "eval failed: $output"; return 1; }
    [ ! -f "$OUTCOME_ARGV" ] || { echo "outcome tool ran in a contract-only eval"; return 1; }
    local safe="qwen4-35b-a3b_basalt-NVFP4_Qwen4-35B-A3B-NVFP4.basalt"
    [ -f "$LLM_STATE_DIR/evals/latest/${safe}.contract.json" ] \
        || { echo "latest contract artefact missing: $output"; return 1; }
    [ ! -f "$LLM_STATE_DIR/evals/latest/${safe}.outcomes.json" ] \
        || { echo "outcomes artefact written by a contract-only eval"; return 1; }
    grep -q '"status": "evaluated"' \
        "$LLM_STATE_DIR/evals/latest/${safe}.capability.json"
}

@test "basalt eval: LLM_BENCH_SKIP_CONTRACT skips only the contract axis" {
    __model_scan >/dev/null
    _fake_outcome_tool
    local n; n="$(basalt_num)"
    export LLM_BENCH_SKIP_CONTRACT=1
    run model eval "$n"
    [ "$status" -eq 0 ] || { echo "eval failed: $output"; return 1; }
    local safe="qwen4-35b-a3b_basalt-NVFP4_Qwen4-35B-A3B-NVFP4.basalt"
    [ -f "$LLM_STATE_DIR/evals/latest/${safe}.outcomes.json" ]
    [ ! -f "$LLM_STATE_DIR/evals/latest/${safe}.contract.json" ] \
        || { echo "contract artefact written despite the skip knob"; return 1; }
    [ ! -f "$CHECKER_LOG" ] || { echo "checker ran despite the skip knob"; return 1; }
    grep -q '"contract": "skipped: LLM_BENCH_SKIP_CONTRACT=1"' \
        "$LLM_STATE_DIR/evals/latest/${safe}.capability.json" \
        || { echo "report: $(cat "$LLM_STATE_DIR/evals/latest/${safe}.capability.json")"; return 1; }
}

@test "basalt eval: a broken checker keeps contract per-run, latest untouched" {
    __model_scan >/dev/null
    _fake_outcome_tool
    local n; n="$(basalt_num)"
    export FAKE_CHECKER_FAIL_WORKLOAD=agentic
    run model eval "$n"
    [ "$status" -eq 0 ] || { echo "eval failed: $output"; return 1; }
    local safe="qwen4-35b-a3b_basalt-NVFP4_Qwen4-35B-A3B-NVFP4.basalt"
    [ ! -f "$LLM_STATE_DIR/evals/latest/${safe}.contract.json" ] \
        || { echo "partial contract promoted to latest/"; return 1; }
    ls "$LLM_STATE_DIR"/evals/*-basalt-"$n"/"${safe}.contract.json" >/dev/null \
        || { echo "per-run contract artefact missing"; return 1; }
    grep -q '"contract": "partial:' \
        "$LLM_STATE_DIR/evals/latest/${safe}.capability.json" \
        || { echo "report: $(cat "$LLM_STATE_DIR/evals/latest/${safe}.capability.json")"; return 1; }
}

@test "basalt eval: a systemd-served pack (no lane pid) is reused, not displaced" {
    __model_scan >/dev/null
    _fake_outcome_tool
    local n; n="$(basalt_num)"
    run __model_use "$n"
    [ "$status" -eq 0 ] || { echo "use failed: $output"; return 1; }
    # The systemd boot lane writes the active pointer but no lane pid
    # file; deleting it reproduces that state exactly.
    rm -f "$LLM_STATE_DIR/basalt-lane.pid"
    local argv_before; argv_before="$(cat "$BASALT_STUB_ARGV")"
    export LLM_BENCH_SKIP_OUTCOMES=1
    run model eval "$n"
    [ "$status" -eq 0 ] || { echo "eval failed: $output"; return 1; }
    [[ "$output" == *"evaluated"* ]] || { echo "not evaluated: $output"; return 1; }
    [ "$(cat "$BASALT_STUB_ARGV")" = "$argv_before" ] \
        || { echo "eval relaunched the lane instead of reusing it"; return 1; }
    run curl -s --max-time 2 "http://127.0.0.1:$BASALT_PORT/health"
    [[ "$output" == *'"loaded": true'* ]] \
        || { echo "resident lane was stopped by eval: $output"; return 1; }
}

@test "basalt eval: missing binary is a structured skip, not a refusal" {
    __model_scan >/dev/null
    export BASALT_BIN="$TMP/no-such-binary"
    run model eval "$(basalt_num)"
    [ "$status" -eq 0 ] || { echo "rc=$status: $output"; return 1; }
    [[ "$output" == *"skipped_missing_binary"* ]]
    [ ! -f "$BASALT_STUB_ARGV" ] || { echo "lane was started for a skipped eval"; return 1; }
    grep -q '"status": "skipped_missing_binary"' \
        "$LLM_STATE_DIR/evals/latest/qwen4-35b-a3b_basalt-NVFP4_Qwen4-35B-A3B-NVFP4.basalt.capability.json"
}

@test "status: serving identity mismatch is named in plain and json (basalt and GGUF)" {
    __model_scan >/dev/null
    run __model_use "$(basalt_num)"
    [ "$status" -eq 0 ] || { echo "use failed: $output"; return 1; }
    __llm_serving_identity() { printf 'Other-Pack.basalt\n'; return 1; }
    run __model_status --plain
    [[ "$output" == *"identity=mismatch"* && "$output" == *"serving_file=Other-Pack.basalt"* ]] \
        || { echo "basalt plain status hides mismatch: $output"; return 1; }
    run __model_status --json
    [[ "$output" == *'"health":"MISMATCH"'* && "$output" == *'"identity":"mismatch"'* ]] \
        || { echo "basalt json status hides mismatch: $output"; return 1; }
    run __model_stop
    [ "$status" -eq 0 ]
    # GGUF arm: healthy port, wrong file serving.
    printf 'alpha.gguf\n' > "$ACTIVE_LLM_FILE"
    export LLM_PORT=18098
    __llm_server_running() { return 0; }
    __test_port() { return 0; }
    __llm_is_healthy() { return 0; }
    __llm_serving_identity() { printf '/models/other.gguf\n'; return 1; }
    run __model_status --plain
    [[ "$output" == *"health=MISMATCH"* && "$output" == *"identity=mismatch"* \
        && "$output" == *"serving_file=/models/other.gguf"* ]] \
        || { echo "GGUF plain status hides mismatch: $output"; return 1; }
    run __model_status --json
    [[ "$output" == *'"health":"MISMATCH"'* && "$output" == *'"identity":"mismatch"'* ]] \
        || { echo "GGUF json status hides mismatch: $output"; return 1; }
}

@test "chat routing: loaded Basalt pack passes __require_llm and owns the chat URL" {
    # Catches: chat: probing only LLM_PORT (stood down for Basalt) and
    # reporting a serving pack OFFLINE (2026-12-22, model use 6).
    printf 'qwen4-35b-a3b/basalt-NVFP4/Qwen4-35B-A3B-NVFP4.basalt\n' > "$ACTIVE_LLM_FILE"
    __llm_basalt_lane_loaded() { return 0; }
    __test_port() { return 1; }
    run __require_llm
    [ "$status" -eq 0 ] || { echo "loaded Basalt must pass require: $output"; return 1; }
    run __llm_chat_url
    [ "$output" = "http://127.0.0.1:${BASALT_PORT:-18095}/v1/chat/completions" ] \
        || { echo "chat URL must route to Basalt lane: $output"; return 1; }
    __llm_basalt_lane_loaded() { return 1; }
    export LLM_SERVICE_PORT=18091
    run __require_llm
    [ "$status" -ne 0 ] || { echo "no lane serving must still refuse"; return 1; }
    run __llm_chat_url
    [ "$output" = "$LOCAL_LLM_URL" ] || { echo "GGUF lane keeps LOCAL_LLM_URL: $output"; return 1; }
    # Production service lane restored while model-use port closed and
    # Basalt unloaded: chat must route there, not read OFFLINE.
    __test_port() { [[ "$1" == "18091" ]]; }
    run __require_llm
    [ "$status" -eq 0 ] || { echo "service lane must pass require: $output"; return 1; }
    run __llm_chat_url
    [ "$output" = "http://127.0.0.1:18091/v1/chat/completions" ] \
        || { echo "chat URL must route to service lane: $output"; return 1; }
}

@test "chat routing matrix: orphan-unloaded, model-use port, and honest OFFLINE" {
    # Catches: an orphan Basalt server answering loaded:false (or a stale
    # active pointer naming a pack) capturing chat, the model-use port
    # losing to production, and a bare OFFLINE that names no lane probed.
    printf 'qwen4-35b-a3b/basalt-NVFP4/Qwen4-35B-A3B-NVFP4.basalt\n' > "$ACTIVE_LLM_FILE"
    export LLM_SERVICE_PORT=18091
    # Orphan-unloaded: pack not loaded, production serving -> production.
    __llm_basalt_lane_loaded() { return 1; }
    __test_port() { [[ "$1" == "18091" ]]; }
    run __require_llm
    [ "$status" -eq 0 ] || { echo "orphan must not block production chat: $output"; return 1; }
    run __llm_chat_url
    [ "$output" = "http://127.0.0.1:18091/v1/chat/completions" ] \
        || { echo "orphan-unloaded must route to production: $output"; return 1; }
    # Model-use port serving (8081 shape): it wins over production.
    __test_port() { return 0; }
    run __require_llm
    [ "$status" -eq 0 ] || { echo "model-use lane must pass require: $output"; return 1; }
    run __llm_chat_url
    [ "$output" = "$LOCAL_LLM_URL" ] \
        || { echo "model-use lane keeps LOCAL_LLM_URL: $output"; return 1; }
    # Nothing serving: refusal names every lane probed.
    __test_port() { return 1; }
    run __require_llm
    [ "$status" -ne 0 ] || { echo "nothing serving must refuse"; return 1; }
    [[ "$output" == *"OFFLINE"* && "$output" == *"Basalt"* \
        && "$output" == *"$LLM_PORT"* && "$output" == *"18091"* ]] \
        || { echo "OFFLINE must name the lanes probed: $output"; return 1; }
}

@test "model list loaded marker: Basalt, production, model-use, orphan, none" {
    # Catches: production serving on LLM_SERVICE_PORT with no '>' row
    # (2026-12-22: row 6 '* default', production row loaded unmarked), a
    # loaded default losing its '*', and an orphan pack pointer marking
    # the pack loaded while production actually serves.
    __model_scan >/dev/null
    local basalt_file alpha_num basalt_n
    basalt_file="qwen4-35b-a3b/basalt-NVFP4/Qwen4-35B-A3B-NVFP4.basalt"
    alpha_num=$(awk -F'|' '$3 == "alpha.gguf" {print $1; exit}' "$LLM_REGISTRY")
    basalt_n="$(basalt_num)"
    [ -n "$alpha_num" ] && [ -n "$basalt_n" ]
    printf '%s\n' "$basalt_file" > "$LLM_DEFAULT_FILE"
    export LLM_SERVICE_PORT=18091
    in_vram_of() { awk -F'|' -v n="$1" '$1 == n {print $21; exit}' "$LLM_REGISTRY"; }
    # Row markers sit at column 0 once colour is stripped; legend lines are
    # indented, so anchor every marker grep there. The unanchored
    # '>[ *][0-9]' matched the EVAL legend's "only if > 0" (added dfbd7780;
    # CI case 37 read the default row's '*' as a loaded claim) and matched
    # no single-digit loaded row (">  1", ">* 2"), so it was a false
    # positive and vacuous at once. The positive arms below use the same
    # anchored shape, so a pattern that matches nothing fails there first.
    # list_plain: the last __model_list output with ANSI colour stripped.
    list_plain() { sed -E 's/\x1b\[[0-9;]*m//g' <<< "$output"; }

    # Production serving alpha, no active pointer: alpha gets '>'.
    rm -f "$ACTIVE_LLM_FILE"
    __llm_basalt_lane_loaded() { return 1; }
    __llm_server_running() { return 1; }
    __test_port() { [[ "$1" == "18091" ]]; }
    __llm_serving_identity() { printf '%s\n' "$LLAMA_MODEL_DIR/alpha.gguf"; return 0; }
    __llm_registry_sync_state
    [ "$(in_vram_of "$alpha_num")" = "yes" ] \
        || { echo "production row not marked loaded: $(cat "$LLM_REGISTRY")"; return 1; }
    [ "$(in_vram_of "$basalt_n")" = "no" ]
    run __model_list
    [[ "$output" == *"> loaded now"* ]] || { echo "legend lost: $output"; return 1; }
    list_plain | grep -qE "^> +${alpha_num} " \
        || { echo "production row must show '> ${alpha_num}': $output"; return 1; }
    list_plain | grep -qE "^\\* +${basalt_n} " \
        || { echo "default row must keep '* ${basalt_n}' unloaded: $output"; return 1; }

    # Orphan pack pointer, pack unloaded, production still serving alpha.
    printf '%s\n' "$basalt_file" > "$ACTIVE_LLM_FILE"
    __llm_registry_sync_state
    [ "$(in_vram_of "$alpha_num")" = "yes" ] \
        || { echo "orphan pointer stole the loaded mark"; return 1; }
    [ "$(in_vram_of "$basalt_n")" = "no" ]

    # Basalt loaded and default: '>*' keeps both facts.
    __llm_basalt_lane_loaded() { return 0; }
    __test_port() { return 1; }
    __llm_registry_sync_state
    [ "$(in_vram_of "$basalt_n")" = "yes" ]
    [ "$(in_vram_of "$alpha_num")" = "no" ]
    run __model_list
    list_plain | grep -qE "^>\\* *${basalt_n} " \
        || { echo "loaded default must show >*: $output"; return 1; }

    # Model-use port serving alpha (identity unreported: pointer record).
    printf 'alpha.gguf\n' > "$ACTIVE_LLM_FILE"
    __llm_basalt_lane_loaded() { return 1; }
    __llm_server_running() { return 0; }
    __test_port() { [[ "$1" == "$LLM_PORT" ]]; }
    __llm_serving_identity() { return 2; }
    __llm_registry_sync_state
    [ "$(in_vram_of "$alpha_num")" = "yes" ]
    [ "$(in_vram_of "$basalt_n")" = "no" ]

    # Nothing serving: no row loaded, default still marked.
    __llm_server_running() { return 1; }
    __test_port() { return 1; }
    __llm_registry_sync_state
    [ "$(in_vram_of "$alpha_num")" = "no" ]
    [ "$(in_vram_of "$basalt_n")" = "no" ]
    run __model_list
    ! list_plain | grep -qE '^>[* ] *[0-9]' \
        || { echo "nothing serving but a row claims loaded: $output"; return 1; }
    list_plain | grep -qE "^\\* +${basalt_n} " \
        || { echo "default mark lost when nothing loaded: $output"; return 1; }
}

@test "basalt: model use output has no job-control leakage, shows heartbeat" {
    # Wayne, 2026-12-22: model use 6 worked but raw setsid job-control
    # lines leaked into his interactive shell ('[1] <pid>', '[1]+ Done
    # setsid ...' with the full command). Catches: launching the lane as
    # a direct background job of the interactive shell, and a silent
    # load wait. Driven through a real interactive bash so job control
    # is actually on; the lane stub is delayed so the heartbeat fires.
    __model_scan >/dev/null
    local n; n="$(basalt_num)"
    local slow_lane="$TMP/slow-lane.sh"
    cat > "$slow_lane" <<STUB
#!/usr/bin/env bash
sleep 3
exec "$BASALT_LANE_BIN" "\$@"
STUB
    chmod +x "$slow_lane"
    export BASALT_LANE_BIN="$slow_lane"
    export BASALT_LOAD_HEARTBEAT_S=1
    # LLM_HOST_PROFILE is pinned for the INNER shell: it re-sources 01-constants.sh, which
    # re-derives the profile from the box and replaces the Spark pin setup() exported with
    # intel-xe-cuda — where __model_use refuses a Basalt pack as Spark-only.  Measured on the
    # XPS 2026-12-23: the case read "Basalt packs need the Spark/aarch64 host ... this profile
    # is intel-xe-cuda" and lost its final active line.
    run env LLM_HOST_PROFILE=asus-n1n-rtx-spark bash --rcfile /dev/null -i -c '
        source "$1/scripts/01-constants.sh"
        source "$1/scripts/11a-llm-registry.sh"
        source "$1/scripts/03-design-tokens.sh"
        source "$1/scripts/05-ui-engine.sh"
        source "$1/scripts/_startup-env.sh"
        source "$1/scripts/prompt-sets.sh"
        source "$1/scripts/11c-llm-server.sh"
        source "$1/scripts/11d-llm-gpu.sh"
        source "$1/scripts/11e-llm-model.sh"
        # 01-constants re-derives these from the sandbox HOME; point them
        # back at the test registry/store the parent scan wrote.
        export LLM_REGISTRY="$3/models.conf"
        export LLAMA_MODEL_DIR="$3/active"
        export LLAMA_DRIVE_ROOT="$3"
        export LLM_STATE_DIR="$3/state"
        export TAC_STATE_DIR="$3/tac-state"
        export ACTIVE_LLM_FILE="$3/active_llm"
        export LLM_DEFAULT_FILE="$3/default_model.conf"
        __llm_server_running() { return 1; }
        __test_port() { return 1; }
        __model_use "$2"
        sleep 1
        echo USE-DONE
    ' _ "$REPO_ROOT" "$n" "$TMP"
    [ "$status" -eq 0 ] || { echo "interactive model use failed: $output"; return 1; }
    [[ "$output" == *"is the active model"* ]] \
        || { echo "final active line missing: $output"; return 1; }
    [[ "$output" == *"loading #"* ]] \
        || { echo "loading heartbeat missing: $output"; return 1; }
    [[ "$output" != *"setsid"* ]] \
        || { echo "setsid command leaked into output: $output"; return 1; }
    ! grep -qE '^\[[0-9]+\][+-]? ' <<< "$output" \
        || { echo "job-control line leaked into output: $output"; return 1; }
    run __model_stop
    [ "$status" -eq 0 ]
}

@test "basalt: a stop clears a server the pid file does not name, and names it" {
    # Measured 2026-12-22 on the ASUS: `model use 6` printed "stopping the
    # Basalt lane (pid 2845363)" while the server answering on 18095 was pid
    # 2054959, and only basalt-lane's own clear removed it — in a log the
    # operator never reads.  Catches: a stop that trusts the pid FILE, reports
    # an effect it never checked, and leaves the port to the next launcher.
    __model_scan >/dev/null
    local n lane_pid; n="$(basalt_num)"
    run __model_use "$n"
    [ "$status" -eq 0 ] || { echo "use failed: $output"; return 1; }
    lane_pid="$(cat "$LLM_STATE_DIR/basalt-lane.pid")"
    # The launcher is gone; its engine still answers on the port.
    printf '999999\n' > "$LLM_STATE_DIR/basalt-lane.pid"
    run __model_basalt_stop_lane
    kill -TERM "$lane_pid" 2>/dev/null || true
    [ "$status" -eq 0 ] || { echo "stop refused an orphan it should clear: $output"; return 1; }
    [[ "$output" == *"still holds port"* ]] \
        || { echo "orphan holder not named to the operator: $output"; return 1; }
    run __model_basalt_port_pids
    [ -z "$output" ] || { echo "port still held by $output after the stop"; return 1; }
}

@test "basalt: a stop refuses a foreign holder by pid and never signals it" {
    # 18095 is a PORT, not a Basalt-only socket: another program may own it.
    # Catches: a clear that signals whatever holds the port.
    python3 -c '
import http.server, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.end_headers(); self.wfile.write(b"{}")
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()' "$BASALT_PORT" &
    local fpid=$!
    local _i; for _i in $(seq 1 50); do
        ss -H -ltn "sport = :$BASALT_PORT" | grep -q . && break
        sleep 0.1
    done
    printf '999999\n' > "$LLM_STATE_DIR/basalt-lane.pid"
    run __model_basalt_stop_lane
    local survived=0
    kill -0 "$fpid" 2>/dev/null && survived=1
    kill -TERM "$fpid" 2>/dev/null || true
    [ "$status" -ne 0 ] || { echo "foreign holder accepted as ours: $output"; return 1; }
    [[ "$output" == *"not a Basalt server"* && "$output" == *"$fpid"* ]] \
        || { echo "foreign holder not refused by pid: $output"; return 1; }
    [ "$survived" -eq 1 ] || { echo "the foreign process was signalled"; return 1; }
}

@test "basalt: a recorded lane whose health stopped reporting loaded is NAMED" {
    # 2026-12-22: a lane recorded active whose server answered
    # {"loaded": false} was restarted with only "stopping ..." then
    # "starting ..." — the operator could not tell a degraded lane from a
    # routine swap.  Catches: the bare stop/start pair with no term.
    python3 -c '
import http.server, json, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = json.dumps({"status": "ok", "loaded": False, "loading": False,
                           "max_context": 32768}).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()' \
        "$BASALT_PORT" basalt-lane-stub.sh &
    local srv_pid=$!
    local _i; for _i in $(seq 1 50); do
        ss -H -ltn "sport = :$BASALT_PORT" | grep -q . && break
        sleep 0.1
    done
    local num name file _ctx
    # The row must EXIST: without a scan the registry holds only the header, and
    # num/name/file all read empty — "" == "" then satisfies the pointer check and
    # the case passes on a fixture that names no model at all (measured here).
    __model_scan >/dev/null
    num="$(basalt_num)"
    name="$(awk -F'|' -v n="$num" '$1 == n {print $2}' "$LLM_REGISTRY")"
    file="$(awk -F'|' -v n="$num" '$1 == n {print $3}' "$LLM_REGISTRY")"
    [ -n "$num" ] && [ -n "$file" ] \
        || { echo "fixture registered no pack row: $(cat "$LLM_REGISTRY")"; return 1; }
    _ctx=32768
    printf '%s\n' "$file" > "$ACTIVE_LLM_FILE"
    printf '%s\n' "$srv_pid" > "$LLM_STATE_DIR/basalt-lane.pid"
    run __model_basalt_already_active
    kill -TERM "$srv_pid" 2>/dev/null || true
    [ "$status" -eq 1 ] || { echo "degraded lane treated as active: $output"; return 1; }
    [[ "$output" == *"not loaded"* && "$output" == *"#$num"* && "$output" == *"$name"* ]] \
        || { echo "degradation not named with its row: $output"; return 1; }
}

@test "basalt: model stop reports the production lane it can WITNESS, not the request" {
    # 2026-12-22 12:50:00 GMT: `systemctl start` returned 0 while the arbiter
    # SKIPPED the unit by exec-condition (our own suspend hold was still up), and
    # model stop printed "production lane restored" with 18091 empty.  Catches:
    # reporting the start CALL instead of the port.
    export LLM_SERVICE_PORT=18098
    export TAC_HOST_PRIMARY_LANE="stub-production-lane.service"
    export BASALT_RESTORE_WAIT_S=1
    export LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$TMP/hold.suspend"
    printf '1\n' > "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE"
    __test_port() { return 1; }
    systemctl() { printf 'inactive\n'; return 3; }
    run __model_basalt_report_restore
    [ "$status" -eq 0 ]
    [[ "$output" == *"NOT serving"* && "$output" == *"inactive"* \
        && "$output" == *"suspend hold"* && "$output" == *"llama-lane-retry.timer"* ]] \
        || { echo "unwitnessed restore not named: $output"; return 1; }
    # A serving port is the witness the message must follow.
    __test_port() { [[ "$1" == "18098" ]]; }
    curl() { printf '{"status":"ok"}\n'; }
    run __model_basalt_report_restore
    [[ "$output" == *"production lane serving on port 18098"* ]] \
        || { echo "serving lane not reported: $output"; return 1; }
    # Listening but still loading (503) is STARTING, not serving.
    curl() { printf '{"error":{"message":"Loading model","code":503}}\n'; }
    systemctl() { printf 'active\n'; return 0; }
    run __model_basalt_report_restore
    [[ "$output" == *"STARTING"* && "$output" != *"lane serving"* ]] \
        || { echo "loading lane claimed serving: $output"; return 1; }
}

#!/usr/bin/env bats
# ==============================================================================
# Unit — the engram (per-layer token embedding) detection and offload argv (11d v64)
# ==============================================================================
# WHY: a Qwen4-family GGUF carries a ~20B-param per-layer token-embedding table,
# usually in the LAST shard of a split file.  Unsloth's recipe keeps it out of GPU
# buffers (`-ot per_layer_token_embd=CPU`) and lets --lazy-mode page it from the
# file instead of holding it resident.  Nothing else in the tree executes
# __llm_engram_detect, and a wrong answer is invisible: the lane launches, /health
# answers, and the table is resident on the card — or worse, `--lazy-mode` is
# passed on a lane that has no mmap and the server refuses to start.
#
# What has to stay true:
#
#   1. The marker is found in a single file AND in any shard of a split set — the
#      table is not always in shard 1, which is why every sibling is probed.
#   2. No marker means no flags: the ordinary argv, which is the safe direction.
#   3. --lazy-mode is emitted only when the lane kept mmap; -ot is emitted either
#      way (CPU placement still applies to a no-mmap lane).
#   4. LLM_ENGRAM_OFFLOAD=0 disables the whole thing, detection included.
#   5. Detection survives `set -uo pipefail`.  Measured 2026-12-07: the first
#      implementation piped `head -c 64M | grep -q`; `-q` exits at the first match
#      and SIGPIPEs head, and pipefail reports 141 — a false "no engram" that
#      silently disabled the feature inside scripts/autotune-model.sh, which runs
#      under -uo pipefail.  Case 6 pins that with a sparse file larger than the
#      pipe buffer, where the race is deterministic (a 1 MB fixture does NOT
#      reproduce it: head finishes writing before grep exits).
#
# Hermetic: both functions are extracted VERBATIM from the shipped module and run
# against fixtures under $BATS_TEST_TMPDIR.  Nothing touches a model store.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd -P)"
LIB="$REPO_ROOT/scripts/11d-llm-gpu.sh"
MARKER="per_layer_token_embd"

setup() {
    export SANDBOX="$BATS_TEST_TMPDIR/fixtures"
    mkdir -p "$SANDBOX"

    # The two functions, verbatim.  Extraction rather than sourcing: 11d is a module
    # fragment that expects the console's globals (C_Warning, LLM_REGISTRY, ...), and
    # sourcing it would test the loader's environment instead of these helpers.
    {
        awk '/^function __llm_engram_detect\(\)/,/^}/' "$LIB"
        awk '/^function __llm_engram_flags\(\)/,/^}/' "$LIB"
    } > "$SANDBOX/engram.sh"

    # A silent extraction failure would make every case pass against an empty file.
    grep -q "$MARKER" "$SANDBOX/engram.sh" ||
        { echo "FAIL: engram helpers not extracted from $LIB"; return 1; }
    grep -q '^function __llm_engram_detect()' "$SANDBOX/engram.sh" ||
        { echo "FAIL: __llm_engram_detect not extracted"; return 1; }
    grep -q '^function __llm_engram_flags()' "$SANDBOX/engram.sh" ||
        { echo "FAIL: __llm_engram_flags not extracted"; return 1; }
}

teardown() {
    rm -rf "${SANDBOX:-/tmp/bats-noop}"
}

# _model <name> [~marker] — a fixture model file, optionally carrying the marker at
# byte 0 (the header is where tensor names live, so that is where it belongs).
_model() {
    local _name="$1" _marked="${2:-}"
    printf '%s%s' "$_marked" 'GGUF-fixture' > "$SANDBOX/$_name"
}

# _detect <path> — run the shipped detector exactly as autotune-model.sh does: under
# `set -uo pipefail`.  Every case runs this way, not only the regression one, so a
# pipefail-hostile change cannot pass because the ordinary cases were lenient.
_detect() {
    run bash -c "source '$SANDBOX/engram.sh'; set -uo pipefail; __llm_engram_detect '$1'"
}

# _flags <path> <lazy_ok> [VAR=value ...] — the emitted argv lines, blank-line free.
_flags() {
    local _path="$1" _lazy="$2"
    shift 2
    run env "$@" bash -c "source '$SANDBOX/engram.sh'; set -uo pipefail; __llm_engram_flags '$_path' '$_lazy'"
}

@test "engram detect: the marker in a single-file model is found" {
    _model "plain.gguf" "$MARKER"
    _detect "$SANDBOX/plain.gguf"
    [ "$status" -eq 0 ]
}

@test "engram detect: a model without the marker is an ordinary lane" {
    _model "dense.gguf"
    _detect "$SANDBOX/dense.gguf"
    [ "$status" -ne 0 ]
}

@test "engram detect: the marker in the LAST shard of a split set is found" {
    # The reason every shard is probed: Qwen4 keeps the table at the end of the
    # file, and a split file's last shard is where it lands.  Probing shard 1 alone
    # reported "no engram" on the very model the feature exists for.
    printf 'shard-one' > "$SANDBOX/split-00001-of-00002.gguf"
    _model "split-00002-of-00002.gguf" "$MARKER"
    _detect "$SANDBOX/split-00001-of-00002.gguf"
    [ "$status" -eq 0 ]
}

@test "engram detect: a missing sibling shard does not abort the probe" {
    # A partly-downloaded or already-pruned shard is skipped; the shards that ARE
    # present still decide.  Failing closed here would launch the ordinary argv on a
    # model that has the table, and no error would say why.
    _model "gap-00002-of-00003.gguf" "$MARKER"
    _detect "$SANDBOX/gap-00002-of-00003.gguf"
    [ "$status" -eq 0 ]
}

@test "engram detect: split with no marker in any present shard is ordinary" {
    printf 'shard-one' > "$SANDBOX/none-00001-of-00002.gguf"
    printf 'shard-two' > "$SANDBOX/none-00002-of-00002.gguf"
    _detect "$SANDBOX/none-00001-of-00002.gguf"
    [ "$status" -ne 0 ]
}

@test "engram detect: a path that is not a file is ordinary, not an error" {
    _detect "$SANDBOX/does-not-exist.gguf"
    [ "$status" -ne 0 ]
}

@test "engram detect: survives set -uo pipefail on a model larger than the pipe buffer" {
    # THE REGRESSION THIS CASE EXISTS FOR (measured 2026-12-07).  `head -c 64M |
    # grep -q` makes grep exit at the first match and SIGPIPE head; pipefail turns
    # that into 141, which the detector reads as "no match".  The feature was
    # therefore dead inside scripts/autotune-model.sh — the consumer the parity
    # work added it to — while the serve path (no pipefail) worked.
    #
    # 200 MB sparse, not 1 MB: with a small file head finishes writing before grep
    # exits, so the old form returns 0 and the case would pass against the bug.
    # Verified 3/3 runs produced 141 with grep -q at this size.
    : > "$SANDBOX/huge.gguf"
    printf '%s' "$MARKER" > "$SANDBOX/huge.gguf"
    truncate -s 200M "$SANDBOX/huge.gguf"

    _detect "$SANDBOX/huge.gguf"
    [ "$status" -eq 0 ]
}

@test "engram flags: a detected table emits -ot on CPU and lazy paging" {
    _model "flags.gguf" "$MARKER"
    _flags "$SANDBOX/flags.gguf" 1
    [ "$status" -eq 0 ]
    [[ "$output" == *"-ot"* ]]
    [[ "$output" == *"${MARKER}=CPU"* ]]
    [[ "$output" == *"--lazy-mode"* ]]
    [[ "$output" == *"on"* ]]
}

@test "engram flags: a lane that lost mmap keeps -ot but drops --lazy-mode" {
    # --lazy-mode requires mmap; emitting it on a --load-mode none lane makes the
    # server refuse to start, which is louder than the resident table it replaced.
    _model "nommap.gguf" "$MARKER"
    _flags "$SANDBOX/nommap.gguf" 0
    [ "$status" -eq 0 ]
    [[ "$output" == *"-ot"* ]]
    [[ "$output" == *"${MARKER}=CPU"* ]]
    [[ "$output" != *"--lazy-mode"* ]]
}

@test "engram flags: an ordinary model emits nothing" {
    _model "none.gguf"
    _flags "$SANDBOX/none.gguf" 1
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "engram flags: LLM_ENGRAM_OFFLOAD=0 disables detection and the flags" {
    _model "off.gguf" "$MARKER"
    _flags "$SANDBOX/off.gguf" 1 LLM_ENGRAM_OFFLOAD=0
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "engram flags: LLM_ENGRAM_TENSOR and LLM_ENGRAM_BUFFER override the defaults" {
    _model "custom.gguf" "$MARKER"
    _flags "$SANDBOX/custom.gguf" 1 LLM_ENGRAM_TENSOR=other_embd LLM_ENGRAM_BUFFER=CUDA0
    [ "$status" -eq 0 ]
    [[ "$output" == *"other_embd=CUDA0"* ]]
    [[ "$output" != *"${MARKER}="* ]]
}

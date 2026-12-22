#!/usr/bin/env bats
# ==============================================================================
# Unit - the multimodal projector in the launch argv (11e v104)
# ==============================================================================
# The failure this file exists for: a vision row launched without --mmproj is
# HEALTHY.  /health answers, text completions work, and every image request fails
# on its own - so nothing in the lane's state says the projector is missing.  The
# launch is the only place that can say it.
#
# What has to stay true:
#
#   1. A projector beside the model (mmproj*.gguf) is passed as --mmproj.  The
#      preferred names are F16 then BF16; any other mmproj*.gguf is still used.
#   2. LLAMA_MMPROJ names another file deliberately, and it wins over a sibling.
#      A named file that does not exist WARNS and launches without one; it does
#      not silently substitute the sibling.
#   3. A row whose arch (or file name) reads as vision with no projector present
#      says so before launch.  A non-vision row stays silent.
#   4. Bench mode passes none: the autotune certifies an argv without a projector,
#      and `model bench` must reproduce that argv.
#
# Hermetic: the builder is extracted VERBATIM and run against fixture directories
# under $BATS_TEST_TMPDIR; __tac_info, __spec_launch_flags and
# __llm_registry_field are stubs.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
LAUNCHER="$REPO_ROOT/scripts/11e-llm-model.sh"

# _py — an interpreter that can actually RUN, resolved the way the shipped tools resolve
# it (repo venv when executable, else PATH).  `-x` is not enough: the CI runner's PATH
# python3 resolves but cannot load its own libpython, which is how case 1210 both exited
# 127 and then read every projector as compatible (measured 2026-11-14).  Each candidate
# is asked to run before it is trusted; same shape as tests/unit/88-slots-probe.bats.
_py() {
    local p
    for p in "$REPO_ROOT/.venv/bin/python3" "$(command -v python3 || true)" \
             "$(command -v python || true)"; do
        [[ -n "$p" && -x "$p" ]] || continue
        "$p" -c 'pass' >/dev/null 2>&1 && { printf '%s\n' "$p"; return 0; }
    done
    return 1
}

setup() {
    export SANDBOX="$BATS_TEST_TMPDIR/fixtures"
    mkdir -p "$SANDBOX"
    for _d in f16 bf16 other none
    do
        mkdir -p "$SANDBOX/$_d"
        : > "$SANDBOX/$_d/model.gguf"
    done
    : > "$SANDBOX/f16/mmproj-F16.gguf"
    : > "$SANDBOX/bf16/mmproj-BF16.gguf"
    : > "$SANDBOX/other/mmproj-ggml-model.gguf"
    : > "$SANDBOX/custom.gguf"
    mkdir -p "$SANDBOX/vlname"
    : > "$SANDBOX/vlname/Llama-3.2-11B-Vision-Instruct.gguf"
    : > "$SANDBOX/none/model.gguf"
}

teardown() {
    rm -rf "${SANDBOX:-/tmp/bats-noop}"
}

# _build <dir> <arch> [bench] [llama_mmproj] [model_name]
# Runs the shipped builder and prints its argv, one token per line.
_build() {
    local _dir="$1" _arch="$2" _bench="${3:-}" _mmproj="${4:-}" \
          _model_name="${5:-model.gguf}"
    awk '/^function __model_mmproj_candidates\(\)/,/^}/' "$LAUNCHER" \
        > "$SANDBOX/builder.sh"
    awk '/^function __model_mmproj_compatible\(\)/,/^}/' "$LAUNCHER" \
        >> "$SANDBOX/builder.sh"
    awk '/^function __model_use_build_command\(\)/,/^}/' "$LAUNCHER" \
        >> "$SANDBOX/builder.sh"
    grep -q -- '--mmproj' "$SANDBOX/builder.sh" \
        || { echo "FAIL: builder not extracted"; return 1; }

    cat > "$SANDBOX/harness.sh" <<'EOS'
set -uo pipefail
__spec_launch_flags() { :; }
__tac_info() { printf '%s\n' "$2"; }
__llm_registry_field() { :; }
# The shipped compatibility check reads TAC_PYTHON first; give it one that RUNS.  Left to
# PATH, the CI runner's python3 resolves but cannot load libpython, and the check then
# skipped every projector — measured 2026-11-14, case 1210 attaching a 5120-dim projector
# to a 4096-dim model on the runner while this box never reproduced it.
export TAC_PYTHON="$TAC_PY_FOR_TEST"
source "$1"
llm_backend="native"
LLAMA_SERVER_BIN="/stub/llama-server"
model_path="$2/${6:-model.gguf}"
LLM_PORT=18099
ctx=8192
batch_size=512
ubatch_size=256
threads=4
gpu_layers=99
fit_target_mb=1024
parallel_slots=1
row_flash_attn=true
row_kv_k=q8_0
row_kv_v=q8_0
row_mmap_mode=auto
arch="$3"
free_vram_mb=3000
model_bytes=1000000
C_Warning=""
if [[ "${4:-}" == "bench" ]]; then export __BENCH_MODE=1; else unset __BENCH_MODE; fi
if [[ -n "${5:-}" ]]; then export LLAMA_MMPROJ="$5"; fi
__model_use_build_command || { echo "FAIL: builder returned non-zero"; exit 1; }
printf '%s\n' "${cmd[@]}"
EOS
    TAC_PY_FOR_TEST="$(_py)" || { echo "FAIL: no runnable python3 for the compatibility check"; return 1; }
    TAC_PY_FOR_TEST="$TAC_PY_FOR_TEST" bash "$SANDBOX/harness.sh" "$SANDBOX/builder.sh" "$SANDBOX/$_dir" \
        "$_arch" "$_bench" "$_mmproj" "$_model_name"
}

# _has_flag_value <argv> <flag> <value> - true when the flag is followed by exactly
# that value.  A substring check would pass on a flag whose argument is missing.
_has_flag_value() {
    local _argv="$1" _flag="$2" _value="$3"
    printf '%s\n' "$_argv" | grep -A1 -x -- "$_flag" | grep -qxF -- "$_value"
}

# --------------------------------------------------------------- the projector
@test "mmproj: an F16 projector beside the model is passed as --mmproj" {
    run _build f16 qwen2
    [[ "$status" -eq 0 ]]
    _has_flag_value "$output" "--mmproj" "$SANDBOX/f16/mmproj-F16.gguf" \
        || { echo "the F16 projector was not passed; argv:"; printf '%s\n' "$output"; return 1; }
    [[ "$(printf '%s\n' "$output" | grep -c -x -- '--mmproj')" -eq 1 ]]
}

@test "mmproj: BF16 is preferred when it is the one present" {
    run _build bf16 qwen2
    [[ "$status" -eq 0 ]]
    _has_flag_value "$output" "--mmproj" "$SANDBOX/bf16/mmproj-BF16.gguf"
}

@test "mmproj: any other mmproj*.gguf is still used" {
    run _build other qwen2
    [[ "$status" -eq 0 ]]
    _has_flag_value "$output" "--mmproj" "$SANDBOX/other/mmproj-ggml-model.gguf"
}

@test "mmproj: LLAMA_MMPROJ wins over a sibling projector" {
    run _build f16 qwen2 "" "$SANDBOX/custom.gguf"
    [[ "$status" -eq 0 ]]
    _has_flag_value "$output" "--mmproj" "$SANDBOX/custom.gguf" \
        || { echo "the named projector was not used; argv:"; printf '%s\n' "$output"; return 1; }
    if _has_flag_value "$output" "--mmproj" "$SANDBOX/f16/mmproj-F16.gguf"
    then
        echo "the sibling projector was used instead of LLAMA_MMPROJ"
        return 1
    fi
}

@test "mmproj: a named projector that does not exist warns and launches without one" {
    run _build f16 qwen2 "" "$SANDBOX/no-such.gguf"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"does not exist"* ]] || { echo "the missing file was silent"; return 1; }
    [[ "$output" != *"--mmproj"$'\n'* ]] || { echo "a missing projector was still passed"; return 1; }
    # ...and it must NOT fall back to the sibling: the operator named a file.
    if printf '%s\n' "$output" | grep -q 'f16/mmproj-F16.gguf'
    then
        echo "a missing LLAMA_MMPROJ silently fell back to the sibling"
        return 1
    fi
}

@test "mmproj: a vision arch with no projector warns before launch" {
    run _build none qwen2vl
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"reads as a vision model"* ]] \
        || { echo "a vision arch with no projector was silent; argv:"; printf '%s\n' "$output"; return 1; }
    [[ "$output" != *"--mmproj"* ]]
}

@test "mmproj: a vision-looking file name with no projector warns before launch" {
    # The arch column comes from the GGUF, and a converted VL export can carry a
    # plain text arch; the file name is the second signal.
    run _build vlname llama "" "" "Llama-3.2-11B-Vision-Instruct.gguf"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"reads as a vision model"* ]] \
        || { echo "a VL file name with no projector was silent"; return 1; }
}

@test "mmproj: an inkling2 row with no projector warns before launch" {
    # Criterion: moeru-ai/Verre-26B-A3B-Preview-1129-GGUF's card ships mmproj-*.gguf files
    # and documents the full setup with `--mmproj`; its arch is inkling2_loop (an Inkling-2-
    # Mini finetune).  A row of that family with no projector beside it answers text and
    # fails every image request silently, so it must warn like the other vision archs.
    run _build none inkling2_loop
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"reads as a vision model"* ]] \
        || { echo "an inkling2_loop row with no projector was silent; argv:"; printf '%s\n' "$output"; return 1; }
    [[ "$output" != *"--mmproj"* ]]

    run _build none inkling2
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"reads as a vision model"* ]]
}

@test "mmproj: a model-named projector wins over a generic one in a shared store" {
    # Criterion: the store is shared and `mmproj-BF16.gguf` / `mmproj-F16.gguf` name no
    # model, while `mmproj-<model>-<quant>.gguf` (as Verre's card ships) does.  Tried
    # generic-first, a projector the compatibility check cannot parse reads as compatible
    # and attaches to a model it was never built for — /health still answers and only an
    # image request fails.  Both fixtures are stubs, so the compatibility check passes and
    # ORDER alone decides; that is the property under test.
    mkdir -p "$SANDBOX/sharedorder"
    : > "$SANDBOX/sharedorder/Verre-26B-A3B-Preview-1129-MXFP4_MOE.gguf"
    : > "$SANDBOX/sharedorder/mmproj-BF16.gguf"
    : > "$SANDBOX/sharedorder/mmproj-Verre-26B-A3B-Preview-1129-BF16.gguf"
    run _build sharedorder inkling2_loop "" "" "Verre-26B-A3B-Preview-1129-MXFP4_MOE.gguf"
    [[ "$status" -eq 0 ]]
    _has_flag_value "$output" "--mmproj" \
        "$SANDBOX/sharedorder/mmproj-Verre-26B-A3B-Preview-1129-BF16.gguf" \
        || { echo "a generic projector was chosen over the model-named one; argv:"; printf '%s\n' "$output"; return 1; }
    if _has_flag_value "$output" "--mmproj" "$SANDBOX/sharedorder/mmproj-BF16.gguf"
    then
        echo "the generic mmproj-BF16.gguf was attached to a model it does not name"
        return 1
    fi
    [[ "$(printf '%s\n' "$output" | grep -c -x -- '--mmproj')" -eq 1 ]]
}

@test "mmproj: a text row with no projector stays silent" {
    run _build none qwen2
    [[ "$status" -eq 0 ]]
    [[ "$output" != *"--mmproj"* ]]
    [[ "$output" != *"vision model"* ]]
    [[ "$output" != *"does not exist"* ]]
}

@test "mmproj: bench mode passes no projector, reproducing the certified argv" {
    run _build f16 qwen2vl bench
    [[ "$status" -eq 0 ]]
    [[ "$output" != *"--mmproj"* ]] \
        || { echo "a bench argv gained --mmproj; the certified argv moved"; return 1; }
    [[ "$output" != *"reads as a vision model"* ]] \
        || { echo "bench mode warned about a projector it deliberately omits"; return 1; }
}

@test "mmproj: shared directory skips mismatched GGUF projector and keeps matching GGUF projector" {
    mkdir -p "$SANDBOX/shared"
    PY="$(_py)" || { echo "FAIL: no usable python3 to build the fixture"; return 1; }
    "$PY" - "$SANDBOX/shared" <<'PY'
import struct, sys
from pathlib import Path

def write_gguf(path, kvs):
    buf = bytearray()
    buf += b"GGUF" + struct.pack("<IQQ", 3, 0, len(kvs))
    def pstr(s):
        b = s.encode("utf-8")
        return struct.pack("<Q", len(b)) + b
    for k, vt, v in kvs:
        buf += pstr(k) + struct.pack("<I", vt)
        if vt == 8:
            buf += pstr(v)
        elif vt == 4:
            buf += struct.pack("<I", v)
    Path(path).write_bytes(bytes(buf))

d = Path(sys.argv[1])
write_gguf(d / "mmproj-BF16.gguf", [
    ("general.architecture", 8, "clip"),
    ("general.basename", 8, "Qwen3.8-27B"),
    ("clip.vision.projection_dim", 4, 5120),
])
write_gguf(d / "Bolt-74B.gguf", [
    ("general.architecture", 8, "nemotron_h_moe"),
    ("general.name", 8, "NVIDIA-Nemotron-3.5-Bolt-74B-A9B"),
    ("nemotron_h_moe.embedding_length", 4, 4096),
])
write_gguf(d / "Qwen3.8-27B-Q4_K_M.gguf", [
    ("general.architecture", 8, "qwen35"),
    ("general.basename", 8, "Qwen3.8-27B"),
    ("qwen35.embedding_length", 4, 5120),
])
PY
    run _build shared nemotron_h_moe "" "" "Bolt-74B.gguf"
    [[ "$status" -eq 0 ]]
    [[ "$output" != *"--mmproj"* ]] \
        || { echo "mismatched projector was attached to Bolt-74B; argv:"; printf '%s\n' "$output"; return 1; }

    run _build shared qwen35 "" "" "Qwen3.8-27B-Q4_K_M.gguf"
    [[ "$status" -eq 0 ]]
    _has_flag_value "$output" "--mmproj" "$SANDBOX/shared/mmproj-BF16.gguf" \
        || { echo "matching projector was not attached to Qwen3.8-27B; argv:"; printf '%s\n' "$output"; return 1; }
}

@test "mmproj: a projector in a sibling quant directory is passed as --mmproj" {
    # Criterion: the store convention is <model>/<QUANT>/ (tools/hf_local.py) and a
    # mixed-quant download is refused, so a VL pair lands in TWO quant directories:
    # measured 2026-12-22, NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-Q4_0.gguf in Q4_0/
    # and mmproj-NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-Q8_0.gguf in Q8_0/.  A
    # same-directory-only search launched that row with NO projector and only the
    # vision warning.  Fixture metadata is captured from those two real files
    # (arch nemotron_h_moe / clip, embedding_length = projection_dim = 4096, the
    # same general.name on both, projector_type nemotron_omni), so the shipped
    # compatibility check is what admits the sibling, not a stub pass-through.
    mkdir -p "$SANDBOX/nemotron/Q4_0" "$SANDBOX/nemotron/Q8_0"
    PY="$(_py)" || { echo "FAIL: no usable python3 to build the fixture"; return 1; }
    "$PY" - "$SANDBOX/nemotron" <<'PYEOF'
import struct, sys
from pathlib import Path

def write_gguf(path, kvs):
    buf = bytearray()
    buf += b"GGUF" + struct.pack("<IQQ", 3, 0, len(kvs))
    def pstr(s):
        b = s.encode("utf-8")
        return struct.pack("<Q", len(b)) + b
    for k, vt, v in kvs:
        buf += pstr(k) + struct.pack("<I", vt)
        if vt == 8:
            buf += pstr(v)
        elif vt == 4:
            buf += struct.pack("<I", v)
    Path(path).write_bytes(bytes(buf))

d = Path(sys.argv[1])
write_gguf(d / "Q4_0" / "NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-Q4_0.gguf", [
    ("general.architecture", 8, "nemotron_h_moe"),
    ("general.type", 8, "model"),
    ("general.name", 8, "NVIDIA-Nemotron-3.5-Super-VL-120B-A12B"),
    ("nemotron_h_moe.block_count", 4, 88),
    ("nemotron_h_moe.context_length", 4, 1048576),
    ("nemotron_h_moe.embedding_length", 4, 4096),
    ("general.file_type", 4, 2),
])
write_gguf(d / "Q8_0" / "mmproj-NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-Q8_0.gguf", [
    ("general.architecture", 8, "clip"),
    ("general.type", 8, "mmproj"),
    ("general.name", 8, "NVIDIA-Nemotron-3.5-Super-VL-120B-A12B"),
    ("general.file_type", 4, 7),
    ("clip.vision.projection_dim", 4, 4096),
    ("clip.projector_type", 8, "nemotron_omni"),
])
PYEOF
    run _build nemotron/Q4_0 nemotron_h_moe "" "" \
        "NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-Q4_0.gguf"
    [[ "$status" -eq 0 ]]
    _has_flag_value "$output" "--mmproj" \
        "$SANDBOX/nemotron/Q8_0/mmproj-NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-Q8_0.gguf" \
        || { echo "the sibling-quant projector was not passed; argv:"; printf '%s\n' "$output"; return 1; }
    [[ "$(printf '%s\n' "$output" | grep -c -x -- '--mmproj')" -eq 1 ]]
    [[ "$output" != *"reads as a vision model"* ]] \
        || { echo "warned about a missing projector it had just attached"; return 1; }
}

@test "mmproj: a non-quant directory does not ascend to sibling directories" {
    # The sibling search is licensed by the <model>/<QUANT>/ shape alone.  A model
    # in a plain directory (muse-glimmer-1.5-30b/, or flat in the store root) has
    # the STORE as its parent, whose other subdirectories are other models: a
    # projector found there belongs to one of them and must not attach here.
    mkdir -p "$SANDBOX/store/modeldir" "$SANDBOX/store/other/Q8_0"
    : > "$SANDBOX/store/modeldir/Some-VL-Model.gguf"
    : > "$SANDBOX/store/other/Q8_0/mmproj-Some-VL-Model-Q8_0.gguf"
    run _build store/modeldir llama "" "" "Some-VL-Model.gguf"
    [[ "$status" -eq 0 ]]
    [[ "$output" != *"--mmproj"* ]] \
        || { echo "a projector from an unrelated sibling attached; argv:"; printf '%s\n' "$output"; return 1; }
    [[ "$output" == *"reads as a vision model"* ]] \
        || { echo "the missing projector was silent; argv:"; printf '%s\n' "$output"; return 1; }
}

# end of file

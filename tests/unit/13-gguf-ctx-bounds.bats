#!/usr/bin/env bats
# ==============================================================================
# Unit Tests — GGUF metadata parsing and autotune ctx-probe bounds
# ==============================================================================
# Two bug classes, both found on 2026-09-16 while re-certifying registry ctx
# values.  Both were previously catchable ONLY by burning a 4 GB card run —
# which is exactly why they cost what they cost.
#
#   1. __gguf_metadata matched the context key with an unanchored
#      /context_length/ and assigned last-wins, so a Phi-3.5 header's
#      phi3.rope.scaling.original_context_length (4096 — the LongRoPE *original*
#      window, not the usable one) overwrote phi3.context_length (131072).  Five
#      registry rows reported a 4096 window for a 131072-native model, and the
#      same value fed the autotune's ctx ceiling.
#
#   2. The ctx-probe ceiling could land BELOW its floor: MAX_CTX = the model's
#      native window (2048 for legalparam) with MIN_CTX = 4096 made the phase-1
#      loop `while [[ $c -ge $MIN_CTX ]]` run zero iterations, so the row aborted
#      as an "unsupported model" having attempted nothing — three consecutive
#      runs, 30 s each, zero CUDA cycles.
#
#   3. The Phase-4 TPS-floor descent walked a fixed x3/4 ladder and could step
#      OVER the value the registry held.  Row 12 (Phi-3.5-mini, native 131072)
#      went 9216 -> 6656, skipping 8192 — the value that row had recorded — and
#      certified 6,656 without ever measuring 8,192.  The filled-cache tps is
#      flat (5.05 -> 6.05 from 131K down to 9216) and then jumps to 25.65 at
#      6,656, so 8,192 sits exactly where the answer changes and the run settled
#      it by arithmetic instead of by measurement.  (That recorded 8,192 was
#      itself an artifact of the parser bug in (1) — never a measurement — which
#      is the point: a registry value nothing had verified.)
#      __autotune_descent_candidates now builds the candidate list up front and
#      injects the previously recorded ctx into it, so the walk still descends (a
#      genuinely unusable value is rejected on its own merits) but can no longer
#      skip a value without testing it.
#
# None of the three needs a GPU: a GGUF header is metadata, so a zero-tensor
# fixture is enough (tests/helpers/make-gguf-fixture.py), the bounds are
# arithmetic, and the descent candidates are pure integer arithmetic.
# The metadata tests are pinned against the fixtures that REPRODUCE the failure —
# verified to fail on the pre-fix parser (6a8b4e1a^) and pass after it, so they
# assert the bug rather than the current output.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
TMPDIR_BATS="$(mktemp -d)"

setup() {
    source "$REPO_ROOT/scripts/01-constants.sh"
    source "$REPO_ROOT/scripts/11d-llm-gpu.sh"
    source "$REPO_ROOT/scripts/11b-llm-autotune.sh"
}

teardown() {
    rm -rf "$TMPDIR_BATS"
}

# --- helpers ----------------------------------------------------------------
# __fixture <case> — generate a metadata-only GGUF and echo its path.
__fixture() {
    local case="$1" out="$TMPDIR_BATS/$1.gguf"
    "$TAC_PYTHON" "$REPO_ROOT/tests/helpers/make-gguf-fixture.py" "$case" "$out" >/dev/null
    printf '%s' "$out"
}

# __meta_field <file> <field> — 1=name 2=architecture 3=block_count 4=context_length
__meta_field() {
    __gguf_metadata "$1" 2>/dev/null | cut -d'|' -f"$2"
}

# --- GGUF metadata ----------------------------------------------------------
@test "gguf-metadata: the model's own context key beats the rope-scaling original" {
    local f; f="$(__fixture both-keys)"
    # 131072 is phi3.context_length; 4096 is rope.scaling.original_context_length,
    # which the unanchored last-wins match returned instead.
    [[ "$(__meta_field "$f" 4)" == "131072" ]]
    [[ "$(__meta_field "$f" 2)" == "phi3" ]]
    [[ "$(__meta_field "$f" 3)" == "32" ]]
}

@test "gguf-metadata: a rope-scaling key alone is not adopted as the window" {
    local f; f="$(__fixture rope-only)"
    # The fixture's only context-ish key is 2048 — a window the model does NOT
    # have.  Reporting it would be worse than reporting nothing, so the parser
    # must report unknown (0), never an invented 4096 window (v72).
    [[ "$(__meta_field "$f" 4)" != "2048" ]]
    [[ "$(__meta_field "$f" 4)" == "0" ]]
}

@test "gguf-metadata: general.context_length is accepted when that is all there is" {
    local f; f="$(__fixture general-ctx)"
    [[ "$(__meta_field "$f" 4)" == "8192" ]]
    [[ "$(__meta_field "$f" 2)" == "llama" ]]
}

@test "gguf-metadata: a plain <arch>.context_length parses" {
    local f; f="$(__fixture plain-ctx)"
    [[ "$(__meta_field "$f" 4)" == "32768" ]]
    [[ "$(__meta_field "$f" 3)" == "28" ]]
}

@test "gguf-metadata: a missing context key yields unknown, not an invented window" {
    local f; f="$(__fixture no-ctx)"
    [[ "$(__meta_field "$f" 4)" == "0" ]]
    [[ "$(__meta_field "$f" 2)" == "llama" ]]
}


@test "gguf-metadata: glimmer captured header parses ctx after the tokenizer arrays" {
    # Captured 2026-12-20 from Wayne's Muse-Glimmer-1.5-30B-INT4-Q4_K.gguf:
    # context_length is KV 33/39, after 202048 tokens + 439802 merges and
    # beyond 4 MiB. A fixed-window parser read GGUF unknown / CTX 4k on the
    # ASUS; the structural KV walk must reach ctx AND general.name (KV 37).
    local f; f="$(__fixture glimmer-like)"
    [[ "$(__meta_field "$f" 1)" == "Muse Glimmer 1.5 30B INT4 (Q4_K)" ]]
    [[ "$(__meta_field "$f" 2)" == "muse-glimmer" ]]
    [[ "$(__meta_field "$f" 3)" == "52" ]]
    [[ "$(__meta_field "$f" 4)" == "1048576" ]]
    [[ "$(__meta_field "$f" 5)" == "14" ]]
    [[ "$(__meta_field "$f" 6)" == "2" ]]
    [[ "$(__meta_field "$f" 7)" == "128" ]]
    [[ "$(__meta_field "$f" 9)" == "2048" ]]
    [[ "$(__meta_field "$f" 10)" == "39" ]]
}

@test "gguf-metadata: dotted architecture prefix still finds its ctx" {
    local f; f="$(__fixture dotted-arch)"
    [[ "$(__meta_field "$f" 4)" == "1048576" ]]
    [[ "$(__meta_field "$f" 3)" == "52" ]]
}

@test "gguf-metadata: nextn block_count neither replaces blocks nor hides ctx" {
    local f; f="$(__fixture nextn-block)"
    [[ "$(__meta_field "$f" 3)" == "48" ]]
    [[ "$(__meta_field "$f" 4)" == "262144" ]]
}

@test "gguf-metadata: a big chat template before arch keys does not hide ctx" {
    local f; f="$(__fixture big-template)"
    [[ "$(__meta_field "$f" 3)" == "32" ]]
    [[ "$(__meta_field "$f" 4)" == "131072" ]]
}

# --- ctx-probe bounds -------------------------------------------------------
# __autotune_ctx_bounds <start_raw> <native_ctx> <vram_mult> [min_ctx]
#   -> "start_ctx max_ctx min_ctx"
__bounds() { __autotune_ctx_bounds "$1" "$2" "$3" 4096; }

@test "ctx-bounds: the floor follows the ceiling down for a sub-MIN_CTX window" {
    # legalparam: native 2048, MIN_CTX 4096.  The bug left min_ctx at 4096 with
    # max_ctx 2048, so the phase-1 loop `while [[ $c -ge $MIN_CTX ]]` never ran and
    # the row was reported as an unsupported model having attempted nothing.
    read -r start max min < <(__bounds 8192 2048 2)
    [[ "$start" == "2048" ]]
    [[ "$max" == "2048" ]]
    [[ "$min" == "2048" ]]
    [[ "$min" -le "$start" ]]
}

@test "ctx-bounds: the native window is the binding ceiling when it is the smaller" {
    # cap would be 8192x8 = 65536, but the model's window is 4096: native wins.
    read -r start max _min < <(__bounds 8192 4096 8)
    [[ "$start" == "4096" ]]
    [[ "$max" == "4096" ]]
    # and when the native window is larger than the cap, the cap wins.
    read -r start2 max2 _m2 < <(__bounds 8192 32768 2)
    [[ "$start2" == "8192" ]]
    [[ "$max2" == "16384" ]]
}

@test "ctx-bounds: the VRAM multiplier caps the climb, and raising it raises the ceiling" {
    read -r _s max2  _m2 < <(__bounds 8192 131072 2)
    read -r _s max8  _m8 < <(__bounds 8192 131072 8)
    [[ "$max2" == "16384" ]]
    [[ "$max8" == "65536" ]]
    # Phi-3.5-mini serves 32768 FULL; a 2x cap cannot reach it, an 8x cap can.
    [[ "$max8" -ge 32768 ]]
}

@test "ctx-bounds: without a native window the ceiling stays at the KV-math start" {
    # Pre-existing behaviour, kept on purpose: max_ctx starts at start_ctx, and the
    # VRAM cap (16384 here) cannot RAISE a ceiling.  So a model whose GGUF yields no
    # context_length never climbs above where the KV math put it.
    read -r start max min < <(__bounds 8192 "" 2)
    [[ "$start" == "8192" ]]
    [[ "$max" == "8192" ]]
    [[ "$min" == "4096" ]]
}

@test "ctx-bounds: a junk start value cannot produce an empty or zero bound" {
    read -r start max min < <(__bounds "" "" 2)
    [[ "$start" =~ ^[0-9]+$ ]]
    [[ "$start" -ge 4096 ]]
    [[ "$max" =~ ^[0-9]+$ ]]
    [[ "$min" =~ ^[0-9]+$ ]]
}

@test "ctx-bounds: a junk multiplier falls back to 2 and warns" {
    run __autotune_ctx_bounds 8192 131072 "bogus" 4096
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"not a positive integer"* ]]
    [[ "$output" == *"8192 16384 4096"* ]]
}

@test "ctx-bounds: the invariant holds across the whole input space" {
    # 1 <= min <= start <= max, for every combination a real row can produce —
    # this is the property the phase-1 loop's `while [[ $c -ge $MIN_CTX ]]` needs,
    # and the one the 2026-09-16 bug violated.
    local start_raw native mult out start max min
    for start_raw in 0 100 2048 4096 8192 65536 5000000; do
        for native in "" 0 2048 4096 32768 131072 262144 4194304; do
            for mult in 2 8; do
                out="$(__autotune_ctx_bounds "$start_raw" "$native" "$mult" 4096)"
                read -r start max min <<< "$out"
                [[ "$start" =~ ^[0-9]+$ ]] || { echo "non-numeric start: '$out'"; return 1; }
                [[ "$max" =~ ^[0-9]+$ ]]   || { echo "non-numeric max: '$out'"; return 1; }
                [[ "$min" =~ ^[0-9]+$ ]]   || { echo "non-numeric min: '$out'"; return 1; }
                (( min >= 1 ))     || { echo "min < 1 for $start_raw/$native/$mult: '$out'"; return 1; }
                (( min <= start )) || { echo "min > start for $start_raw/$native/$mult: '$out'"; return 1; }
                (( start <= max )) || { echo "start > max for $start_raw/$native/$mult: '$out'"; return 1; }
            done
        done
    done
}

# --- Phase-4 descent candidates ---------------------------------------------
# __autotune_descent_candidates <from> <min_ctx> <prev> -> descending ctx list.
# Every value is below `from`, none below `min_ctx`, none repeated; a `prev`
# inside [min_ctx, from) is merged IN (that is the bug-3 fix), anything outside
# is ignored.

@test "descent-candidates: a previously recorded ctx is merged into the ladder" {
    # The measured row-12 walk, with the ctx that row had recorded (8192) added —
    # the value the ladder used to step over between 9216 and 6656.
    local out; out="$(__autotune_descent_candidates 131072 4096 8192 | tr '\n' ' ')"
    [[ "$out" == "98304 73728 55296 41472 30720 23040 16896 12288 9216 8192 6656 4608 4096 " ]]
}

@test "descent-candidates: without a held value it is the plain x3/4 walk" {
    local out; out="$(__autotune_descent_candidates 131072 4096 0 | tr '\n' ' ')"
    [[ "$out" == "98304 73728 55296 41472 30720 23040 16896 12288 9216 6656 4608 4096 " ]]
    # and 8192 is genuinely absent from that walk — the regression this guards.
    [[ "$out" != *" 8192 "* ]]
}

@test "descent-candidates: the start value is never itself a candidate" {
    # The walk starts BELOW the value that already failed the floor; repeating it
    # would burn a CUDA cycle re-testing the window that triggered the descent.
    local out; out="$(__autotune_descent_candidates 16384 4096 16384)"
    [[ "$(printf '%s\n' "$out" | grep -c '^16384$')" == "0" ]]
    # a prev equal to `from` is likewise not injected as a duplicate.
    [[ "$(printf '%s\n' "$out" | grep -c '^16384$')" == "0" ]]
}

@test "descent-candidates: a prev outside [min_ctx, from) is ignored" {
    local below above
    below="$(__autotune_descent_candidates 16384 4096 2048)"
    [[ "$below" != *"2048"* ]]
    above="$(__autotune_descent_candidates 16384 4096 65536)"
    [[ "$above" != *"65536"* ]]
}

@test "descent-candidates: a malformed min_ctx falls back to the 4096 floor" {
    local out; out="$(__autotune_descent_candidates 8192 "" 0 | tr '\n' ' ')"
    [[ "$out" == "6144 4608 4096 " ]]
    out="$(__autotune_descent_candidates 8192 0 0 | tr '\n' ' ')"
    [[ "$out" == "6144 4608 4096 " ]]
}

@test "descent-candidates: a malformed start value yields nothing and succeeds" {
    local junk
    for junk in "" "bogus" 0 "-4096"; do
        run __autotune_descent_candidates "$junk" 4096 8192
        [[ "$status" -eq 0 ]] || { echo "non-zero exit for from='$junk'"; return 1; }
        [[ -z "$output" ]] || { echo "output for from='$junk': '$output'"; return 1; }
    done
}

@test "descent-candidates: strictly descending and duplicate-free everywhere" {
    # The property the whole fix rests on: each rung is strictly lower than the
    # last, so the walk advances monotonically and never re-tests a window.
    local from min prev out last cur
    for from in 512 4096 8192 65536 131072; do
        for min in 512 4096 8192; do
            for prev in 0 512 4096 8192 65536 131072; do
                out="$(__autotune_descent_candidates "$from" "$min" "$prev")"
                [[ -z "$out" ]] && continue
                [[ "$(printf '%s\n' "$out" | grep -c "^${from}$")" == "0" ]] \
                    || { echo "contains from for $from/$min/$prev: '$out'"; return 1; }
                last=""
                while IFS= read -r cur; do
                    [[ "$cur" =~ ^[0-9]+$ ]] || { echo "non-numeric '$cur' for $from/$min/$prev"; return 1; }
                    [[ "$cur" -ge "$min" ]] || { echo "below min for $from/$min/$prev: '$out'"; return 1; }
                    if [[ -n "$last" ]]; then
                        (( cur < last )) || { echo "not strictly descending for $from/$min/$prev: '$out'"; return 1; }
                    fi
                    last="$cur"
                done <<< "$out"
            done
        done
    done
}

# --- __autotune_fa_retry -----------------------------------------------------
# Criterion (2026-11-03): an OOM is a FIT verdict and must NOT be retried with
# --flash-attn off, because FA off allocates the full attention buffer — it asks for
# MORE of the resource that just ran out. Measured: two such retries at ctx 131072 and
# 65536 with a 39.8 GB row on the 96 GiB pool drove the 29.8 GiB guest into the kernel
# OOM killer, which killed openclaw-gateway.service 7 times in 25 minutes.
# An arch that cannot run FA is the opposite case and still gets its one retry.

@test "fa-retry: an OOM descends instead of retrying with flash attention off" {
    # Fails if: the retry returns for an OOM (the defect), i.e. the probe asks for
    # more memory than the attempt that just failed.
    [ "$(__autotune_fa_retry oom on)" = "descend" ]
}

@test "fa-retry: a death with no evidence STOPS — it neither descends nor retries" {
    # Criterion (2026-11-04): OOM is a CLAIM and needs a witness. When the launch leaves no OOM
    # line, no kernel line naming its pid and no load signature, neither action that follows a
    # diagnosis is available — descending measures a ctx the failure never implicated, and an
    # FA-off retry asks for MORE host memory (the 2026-11-03 path that killed the gateway 7x).
    # Fails if: the unexplained death is retried as `other` (hazard back), descended as `oom`
    # (an unproven memory verdict), or retried with FA already off.
    [ "$(__autotune_fa_retry loader_crash_unknown on)" = "stop" ]
    [ "$(__autotune_fa_retry loader_crash_unknown off)" = "noop" ]
}

@test "oom-evidence: the server's own allocation line IS a witness" {
    # Criterion (2026-11-04): OOM is a claim, so the predicate must answer from evidence, and the
    # strongest evidence is the server naming the allocation it could not make. Measured shape:
    # "ggml_backend_buft_alloc_buffer_n_default: failed to allocate CUDA_Host buffer of size
    # 38400184320" followed by the kernel's kill.
    # Fails if: the patterns stop matching the real text, and a genuine OOM reads as unexplained.
    mkdir -p "$TMPDIR_BATS"
    local log="$TMPDIR_BATS/oom.log"
    printf '%s\n' \
        '0.02.811.638 E llama_model_load: error loading model: unable to allocate CUDA_Host buffer' \
        > "$log"
    run __autotune_oom_evidence "$log" 999999
    [ "$status" -eq 0 ]
}

@test "oom-evidence: an innocuous log with an unmatched pid is NOT a witness" {
    # The other direction, and the one that matters: this is the 70B's four-line log — a server that
    # printed "loading model" and then vanished. No allocation text, no kernel line naming it.
    # Fails if: the predicate answers 'oom' from silence, which is the defect being fixed.
    mkdir -p "$TMPDIR_BATS"
    local log="$TMPDIR_BATS/quiet.log"
    printf '%s\n' \
        '0.00.698.826 I srv  llama_server: initializing ...' \
        '0.00.708.400 I srv    load_model: loading model /models/thing.gguf' \
        > "$log"
    # 999999 is not a live pid, so no kernel OOM line can name it.
    run __autotune_oom_evidence "$log" 999999
    [ "$status" -eq 1 ]
}

@test "oom-evidence: an unreadable log is not evidence" {
    # A missing log must read as "no witness", never as a match — the empty-result trap.
    run __autotune_oom_evidence "$TMPDIR_BATS/does-not-exist.log" 999999
    [ "$status" -eq 1 ]
}

@test "oom-evidence: the symbol exists (a missing one passes the cases above vacuously)" {
    declare -f __autotune_oom_evidence >/dev/null
}

@test "fa-retry: a model load failure still gets one retry with flash attention off" {
    # Fails if: the gate becomes blanket and an FA-incompatible arch loses the only
    # recovery this script has for it.
    [ "$(__autotune_fa_retry load_fail on)" = "retry" ]
}

@test "fa-retry: an unclassified failure keeps the retry (never lose the recovery)" {
    # Fails if: an unknown/other failure is treated as OOM and the retry is dropped.
    [ "$(__autotune_fa_retry other on)" = "retry" ]
}

@test "fa-retry: with flash attention already off there is nothing to retry" {
    # Fails if: the decision ignores the current state and loops a retry forever.
    [ "$(__autotune_fa_retry oom off)" = "noop" ]
    [ "$(__autotune_fa_retry load_fail off)" = "noop" ]
}

@test "fa-retry: a quantised V cache is NOT retried with flash attention off" {
    # Criterion (2026-11-06): llama.cpp refuses a quantised V cache with flash attention
    # off, so the FA-off retry is a guaranteed second failure and the row would end up
    # recorded as an unsupported model.  The serve path already reflects this: every
    # autotune spawn passes --cache-type-v q8_0 by default, so the old retry could never
    # have worked for it.  REF: vramcalculator, llama.cpp performance flags, step 6.
    # Fails if: the retry fires with a quantised V (q8_0/q4_0) and burns a second load.
    [ "$(__autotune_fa_retry load_fail on q8_0)" = "fa_required" ]
    [ "$(__autotune_fa_retry other on q4_0)" = "fa_required" ]
}

@test "fa-retry: an unquantised V cache keeps the one recovery" {
    # f16/f32/bf16 run with or without flash attention, so an FA-incompatible arch
    # still gets its retry — the new rule must not become blanket.
    # Fails if: the fa_required arm swallows the reference dtypes.
    [ "$(__autotune_fa_retry load_fail on f16)" = "retry" ]
    [ "$(__autotune_fa_retry other on bf16)" = "retry" ]
    [ "$(__autotune_fa_retry load_fail on)" = "retry" ]
}

@test "fa-retry: an OOM with a quantised cache still descends, never retries" {
    # The OOM arm is decided before the cache type: FA off asks for MORE memory, and the
    # quantised-V rule must not turn that descent into a retry.
    [ "$(__autotune_fa_retry oom on q8_0)" = "descend" ]
}

@test "fa-retry: the bench spawn supplies its KV type to the decision" {
    # The decision cannot see the cache type unless the caller passes it; without this
    # wiring the fa_required arm is unreachable in production and the cases above would
    # pass vacuously.
    grep -q '__autotune_fa_retry "$_fa_cause" "$flash_attn" "$kv_v"' \
        "$REPO_ROOT/scripts/autotune-model.sh"
}

# --- __kv_mb_per_1k (KV geometry, card bf92711c) ------------------------------
# Criterion (2026-11-03): the KV estimate comes from the model's GEOMETRY when the header
# carries it, and falls back to the old shape-agnostic constant — saying so — when it does
# not. Measured on Qwen3-Coder-30B (48 layers, kv_heads 4, head_dim 128):
# 48*2*4*128*1.06*1024/1048576 = 50.88 MiB/1k against the old constant's 96.

@test "kv-estimate: geometry gives the arithmetic cost, not the layer constant" {
    [ "$(__kv_mb_per_1k 48 4 128 1.06)" = "50.88" ]
}

@test "kv-estimate: more KV heads cost more, and the constant ignores that" {
    # Same layers, 32 KV heads instead of 4 -> 8x the KV. A shape-blind constant cannot
    # tell these apart, which is the defect this closes.
    [ "$(__kv_mb_per_1k 48 32 128 1.06)" = "407.04" ]
}

@test "kv-estimate: no geometry falls back to the old constant" {
    # Fails if: a header without the KV keys returns a geometry-derived number.
    [ "$(__kv_mb_per_1k 48)" = "96.00" ]
}

@test "kv-estimate: the fallback is a PREDICATE the caller reports, not a silent value" {
    # Fails if: a missing geometry becomes indistinguishable from a measured one. The
    # warning lives in the caller (autotune-model's warn) so the function keeps one stream.
    ! __kv_geometry_known 0 0
    ! __kv_geometry_known 4 0
    ! __kv_geometry_known 0 128
    __kv_geometry_known 4 128
}

# --- KV geometry, END TO END through a fixture GGUF ---------------------------
# The cases above feed numbers to the estimate directly; these walk the same path a run
# does — header -> __gguf_metadata fields 6/7 -> __kv_mb_per_1k — so a parser that stops
# reporting the geometry cannot pass on the strength of the arithmetic alone.

@test "kv-geometry: a fixture with known geometry yields the arithmetic byte count" {
    local f; f="$(__fixture kv-geometry)"
    [[ "$(__meta_field "$f" 3)" == "48" ]]
    [[ "$(__meta_field "$f" 6)" == "4" ]]
    [[ "$(__meta_field "$f" 7)" == "128" ]]
    # 48 * 2 * 4 * 128 * 1.06 bytes/token, per 1k tokens.
    [[ "$(__kv_mb_per_1k 48 4 128 1.06)" == "50.88" ]]
    __kv_geometry_known 4 128
}

@test "kv-geometry: the ARRAY form MoE archs write is read, not skipped" {
    # Fails if: the array branch stops reading element 0 — the geometry then reads as
    # absent on exactly the models whose KV cost is largest (gpt-oss, Mixtral).
    local f; f="$(__fixture kv-array)"
    [[ "$(__meta_field "$f" 6)" == "8" ]]
    [[ "$(__meta_field "$f" 7)" == "128" ]]
    __kv_geometry_known 8 128
}

@test "kv-geometry: hybrid SSM/attention array yields non-zero effective KV heads instead of 0 fallback" {
    local f; f="$(__fixture hybrid-kv)"
    [[ "$(__meta_field "$f" 2)" == "nemotron_h_moe" ]]
    [[ "$(__meta_field "$f" 5)" == "39" ]]
    [[ "$(__meta_field "$f" 6)" == "1" ]]
    [[ "$(__meta_field "$f" 7)" == "128" ]]
    __kv_geometry_known 1 128
}

@test "kv-geometry: head_dim derives from embedding_length/head_count without key_length" {
    # Dell model 10 (2026-12-19): kv_heads=2 known, key_length absent, parser
    # fell back to 56.00 MiB/1k and clamped ctx 65,536 -> 47,104.  Fixture
    # values are explicit; 1536/12=128, and 28*2*2*128*1.06 per 1k = 14.84.
    local f; f="$(__fixture kv-derived)"
    [[ "$(__meta_field "$f" 6)" == "2" ]]
    [[ "$(__meta_field "$f" 7)" == "128" ]]
    [[ "$(__meta_field "$f" 8)" == "derived" ]]
    [[ "$(__kv_mb_per_1k 28 2 128 1.06)" == "14.84" ]]
    __kv_geometry_known 2 128
}

@test "kv-geometry: non-divisible embedding/head_count stays on the fallback" {
    local f; f="$(__fixture kv-derived-nondivisible)"
    [[ "$(__meta_field "$f" 6)" == "2" ]]
    [[ "$(__meta_field "$f" 7)" == "0" ]]
    [[ "$(__meta_field "$f" 8)" == "unknown" ]]
    [[ "$(__kv_mb_per_1k 28 2 0 1.06)" == "56.00" ]]
}

@test "kv-geometry: array-form derivation keys are read" {
    local f; f="$(__fixture kv-derived-array)"
    [[ "$(__meta_field "$f" 7)" == "128" ]]
    [[ "$(__meta_field "$f" 8)" == "derived" ]]
}

@test "kv-geometry: explicit key_length outranks the derived quotient" {
    local f; f="$(__fixture kv-explicit-wins)"
    [[ "$(__meta_field "$f" 7)" == "64" ]]
    [[ "$(__meta_field "$f" 8)" == "explicit" ]]
}

@test "kv-geometry: autotune reports derived head_dim and names only missing geometry" {
    grep -q 'head_dim=${_kv_dim_show}' "$REPO_ROOT/scripts/autotune-model.sh"
    grep -q '(derived)' "$REPO_ROOT/scripts/autotune-model.sh"
    ! grep -q 'KV heads and head dim are unknown' "$REPO_ROOT/scripts/autotune-model.sh"
}

@test "kv-geometry: a header with NO KV keys still yields the old constant, and says so" {
    # Both directions of the same acceptance: absent geometry is a FALLBACK, not a zero.
    # The caller's warning is pinned by the predicate here; the number is the old constant.
    local f; f="$(__fixture no-kv)"
    [[ "$(__meta_field "$f" 6)" == "0" ]]
    [[ "$(__meta_field "$f" 7)" == "0" ]]
    ! __kv_geometry_known "$(__meta_field "$f" 6)" "$(__meta_field "$f" 7)"
    [[ "$(__kv_mb_per_1k 24 0 0)" == "48.00" ]]
}

# --- the HOST budget (card bf92711c, second half) -----------------------------
# __autotune_host_weight_bytes <model_bytes> <n_layers> <ngl>
# The part of a row's weights that lands in GUEST RAM, not the GPU pool.

@test "host-budget: full offload leaves nothing in host RAM" {
    # -ngl 999 is what every bench spawn uses; it must not look like a host cost.
    [ "$(__autotune_host_weight_bytes 40000000000 80 999)" = "0" ]
    [ "$(__autotune_host_weight_bytes 40000000000 80 80)" = "0" ]
}

@test "host-budget: a partial offload puts the remainder in host RAM" {
    # 40 GB over 80 layers at ngl=40: half the weights are host-resident.
    [ "$(__autotune_host_weight_bytes 40000000000 80 40)" = "20000000000" ]
    # ngl=0 is the CPU-only case: all of it.
    [ "$(__autotune_host_weight_bytes 40000000000 80 0)" = "40000000000" ]
}

@test "host-budget: unknown geometry is 0 bytes, not a guess" {
    # Fails if: a header with no block_count invents a host cost (or a refund).
    [ "$(__autotune_host_weight_bytes 40000000000 0 40)" = "0" ]
    [ "$(__autotune_host_weight_bytes 0 80 40)" = "0" ]
}

@test "host-budget: a footprint over MemAvailable REFUSES" {
    # 39.8 GB of weights against 29.8 GiB available: the 2026-11-03 OOM shape.
    [ "$(__autotune_host_budget_verdict 40000000000 32000000000 100 75)" = "refuse" ]
}

@test "host-budget: a footprint in the tight band CLAMPS, and a comfortable one fits" {
    # 26 GB of 32 GB is above the 75% band but inside the bound.
    [ "$(__autotune_host_budget_verdict 26000000000 32000000000 100 75)" = "clamp" ]
    [ "$(__autotune_host_budget_verdict 20000000000 32000000000 100 75)" = "fits" ]
}

@test "host-budget: an unreadable MemAvailable is UNKNOWN, never a silent pass" {
    # Fails if: a missing host reading is treated as infinite memory.
    [ "$(__autotune_host_budget_verdict 40000000000 0 100 75)" = "unknown" ]
}

@test "host-budget: a lower stated factor refuses sooner" {
    [ "$(__autotune_host_budget_verdict 26000000000 32000000000 90 75)" = "clamp" ]
    [ "$(__autotune_host_budget_verdict 30000000000 32000000000 90 75)" = "refuse" ]
    [ "$(__autotune_host_budget_verdict 30000000000 32000000000 100 75)" = "clamp" ]
}

# --- __autotune_spec_worth_keeping (spec-decode, 2026-11-03) -------------------
# Criterion: a spec-decode block is only RECORDED when its draft actually placed tokens.
# Measured on gpt-oss-120b: the sweep's own line read `block 4: 31.28 tps (accept len 0,
# rate 0)` and the row then certified `spec_type=ngram spec_n_max=8 spec_accept_len=0`,
# so every token paid a draft lookup for zero gain and the recorded tps was measured with
# that overhead in place.

@test "spec-decode: a block that accepts nothing is NOT worth keeping" {
    # Fails if: tps alone can record a draft that never hits.
    ! __autotune_spec_worth_keeping 0 0
    ! __autotune_spec_worth_keeping 0 0.0
}

@test "spec-decode: a block that places tokens IS worth keeping" {
    # Fails if: the gate becomes blanket and a real spec win is discarded.
    __autotune_spec_worth_keeping 3 0.75
    __autotune_spec_worth_keeping 1
    # Float mean len values from llama-server (e.g. draft-mtp mean len = 2.26) must pass.
    __autotune_spec_worth_keeping 2.26 0.42
    ! __autotune_spec_worth_keeping 0.00 0.00000
    ! __autotune_spec_worth_keeping 2.00 0.00000
}

@test "spec-decode: a missing or unparsable metric is not evidence of a win" {
    # Fails if: an empty counter reads as success. 0 is the honest reading of "no evidence".
    ! __autotune_spec_worth_keeping "" ""
    ! __autotune_spec_worth_keeping "n/a" ""
}

@test "spec-decode: the predicate EXISTS (a missing function must not read as 'not worth keeping')" {
    # `! __missing` is TRUE — a nonexistent command also returns non-zero — so the two
    # negative cases above would pass vacuously if this function were ever lost (measured
    # 2026-11-03: a peer tree-restore removed it and two cases still went green).
    declare -f __autotune_spec_worth_keeping >/dev/null
}

@test "spec-decode: the block sweep stops after two zero-accept blocks" {
    # Each block costs a CUDA cycle plus a full model load; measured 2026-11-03 four
    # blocks were walked and every one accepted nothing. Two consecutive zeros is the stop.
    # Fails if: the sweep keeps spending cycles after the evidence is in, or stops early
    # on a single zero (a later, larger block can legitimately start hitting).
    declare -f __autotune_spec_sweep_stop >/dev/null
    ! __autotune_spec_sweep_stop 0
    ! __autotune_spec_sweep_stop 1
    __autotune_spec_sweep_stop 2
    __autotune_spec_sweep_stop 3
}

# --- model sizing across a shard set ---------------------------------------
# A row names ONE file and llama.cpp loads the whole SET, so a stat on the named path
# reports shard 1 and under-counts the model. Measured 2026-11-04 in this box's log:
# the 88.0 GiB Flash-Next row printed "model 42788 MiB" (shard 1 of 3) and derived
# START_CTX 262144 from it; the 53.9 GiB 70B row printed "model 38016 MiB".
# The fixtures are synthetic sizes so the cases assert the arithmetic, not this box.

@test "model-bytes: a split GGUF is the sum of its shards, not the named one" {
    # Fails if: sizing reads only the path the row names (7168 -> 4096), which is the
    # defect that made BUDGET and START_CTX describe half a model.
    mkdir -p "$TMPDIR_BATS"
    local stem="$TMPDIR_BATS/split-model"
    head -c 4096 /dev/zero > "$stem-00001-of-00003.gguf"
    head -c 2048 /dev/zero > "$stem-00002-of-00003.gguf"
    head -c 1024 /dev/zero > "$stem-00003-of-00003.gguf"
    run __autotune_model_bytes "$stem-00001-of-00003.gguf"
    [ "$status" -eq 0 ]
    [ "$output" = "7168" ]
}

@test "model-bytes: a single-file model is its own size" {
    # The other direction: a non-split path must not be inflated or zeroed.
    mkdir -p "$TMPDIR_BATS"
    local f="$TMPDIR_BATS/single-model.gguf"
    head -c 5000 /dev/zero > "$f"
    run __autotune_model_bytes "$f"
    [ "$status" -eq 0 ]
    [ "$output" = "5000" ]
}

@test "model-bytes: an absent path yields 0 rather than an error" {
    # Fails if: a missing model aborts under `set -e` instead of being reported as 0 —
    # the row then dies before it can refuse with a reason.
    run __autotune_model_bytes "$TMPDIR_BATS/absent-00001-of-00002.gguf"
    [ "$status" -eq 0 ]
    [ "$output" = "0" ]
}

@test "model-bytes: the symbol exists (a missing one passes the cases above vacuously)" {
    declare -f __autotune_model_bytes >/dev/null
}

# --- host staging: a split set stages one shard, a single file stages nothing ---
# The asymmetry is measured: a single file is mmapped (gpt-oss-120b, 62,340 MiB, certified
# on 16,052 MiB of MemAvailable), while a split set takes one WHOLE shard as a CUDA_Host
# buffer — the 88 GiB row staged 34.8 GiB and the kernel OOM killer ended it at 16:29:45
# with 70,351 MiB of VRAM free. A gate that applied to single files would refuse the 120b.

@test "staging: the LARGEST shard is the cost, not shard 1 and not the sum" {
    # Fails if: the gate sizes on the named shard (1000) or the whole set (12000). The
    # loader stages one shard, so 9000 is the figure that decides whether it can run.
    mkdir -p "$TMPDIR_BATS"
    local stem="$TMPDIR_BATS/staged-model"
    head -c 1000 /dev/zero > "$stem-00001-of-00003.gguf"
    head -c 9000 /dev/zero > "$stem-00002-of-00003.gguf"
    head -c 2000 /dev/zero > "$stem-00003-of-00003.gguf"
    run __autotune_staged_shard_bytes "$stem-00001-of-00003.gguf"
    [ "$status" -eq 0 ]
    [ "$output" = "9000" ]
}

@test "staging: a single-file model stages nothing (the mmap exemption)" {
    # Fails if: the gate treats a single file as a shard to stage — that is the regression
    # which would refuse every large model mmap already handles.
    mkdir -p "$TMPDIR_BATS"
    local f="$TMPDIR_BATS/single-staged.gguf"
    head -c 50000 /dev/zero > "$f"
    run __autotune_staged_shard_bytes "$f"
    [ "$status" -eq 0 ]
    [ "$output" = "0" ]
}

@test "staging: the margin decides the boundary, and equality fits" {
    # Fails if: the comparison is exclusive at the boundary (a row that exactly fits would be
    # refused) or the margin is ignored (a shard within margin of the wall would be launched).
    __autotune_staging_fits 1000 5000 4000      # 5000 <= 5000
    ! __autotune_staging_fits 1001 5000 4000    # 5001 > 5000
    ! __autotune_staging_fits 9000 5000 0
    __autotune_staging_fits 0 0 0               # non-split always fits
}

@test "staging: both symbols exist (a missing one passes the cases above vacuously)" {
    declare -f __autotune_staged_shard_bytes >/dev/null
    declare -f __autotune_staging_fits >/dev/null
}

# --- TENSOR-TABLE CENSUS and the file-layout verdict (2026-11-24) ------------
# Criterion, from the two rows measured that day:
#  * Inkling-2-Mini (row 4) declared `inkling2.block_count=48` over physical blocks
#    0..23.  llama.cpp said only "check_tensor_dims: tensor 'blk.24.attn_q.weight' not
#    found", which names the FIRST absent layer and reads as a stale build.
#  * Calme-4x7B-MoE (row 1) was a hash-perfect download whose tensor LAYOUT was old.
#    The census deliberately does NOT claim to catch that one — see the note on
#    __gguf_layout_verdict.  These cases pin what it does catch, and the "unknown"
#    direction that would otherwise read as a pass.

@test "layout-census: the census reports block_count, split and the PHYSICAL maximum" {
    # Fails if: the walk reuses the estimator's offset (its metadata walk BREAKS early —
    # on the real Inkling header it stopped at 11,931,826 while the tensor table starts
    # at 11,978,691), or miscounts tensor rows.  Either way max_blk is not the highest
    # blk.<N> present, and the verdict built on it is wrong.
    local f; f="$(__fixture layout-complete)"
    [ "$(__gguf_layout_census "$f")" = "5|0|4|6" ]   # 5 blk.* rows + token_embd
}

@test "layout-census: the estimator's own read is untouched by the census" {
    # Fails if: the census is bolted onto __gguf_metadata.  That function is every row's
    # hot path (256 KB, ~47 ms; a 128 MB window measured ~25 s), and its field 6/7 are
    # what the KV estimate reads — a census field shifting those columns would silently
    # misprice every model on the box.  Field 8 (head_dim source, 2026-12-19)
    # appends after 6/7 without shifting them; fields 9/10 (SWA, 2026-12-20) likewise.
    local f; f="$(__fixture kv-geometry)"
    local row; row="$(__gguf_metadata "$f")"
    [ "$(awk -F'|' '{print NF}' <<< "$row")" = "10" ]
    [ "$(cut -d'|' -f6 <<< "$row")" = "4" ]
    [ "$(cut -d'|' -f7 <<< "$row")" = "128" ]
    [ "$(cut -d'|' -f8 <<< "$row")" = "explicit" ]
}

@test "layout-verdict: a file declaring 8 blocks but carrying 5 is SHORT" {
    # The Inkling-2-Mini shape.  Fails if: the verdict reads the declared count as the
    # measurement (then a truncated file passes), or only checks that block 0 exists.
    local f; f="$(__fixture layout-short)"
    local blocks split maxb _nt
    IFS='|' read -r blocks split maxb _nt <<< "$(__gguf_layout_census "$f")"
    [ "$blocks" = "8" ]
    [ "$maxb" = "4" ]
    [ "$(__gguf_layout_verdict "$blocks" "$split" "$maxb")" = "short" ]
}

@test "layout-verdict: a complete file is OK, and the boundary is inclusive" {
    # Fails if: the comparison is exclusive at the boundary — max_blk == blocks-1 is a
    # COMPLETE model (blocks 0..N-1), and a `-lt blocks` test would reject every
    # healthy file in the store.
    [ "$(__gguf_layout_verdict 5 0 4)" = "ok" ]
    [ "$(__gguf_layout_verdict 48 0 47)" = "ok" ]
    [ "$(__gguf_layout_verdict 48 0 23)" = "short" ]
    [ "$(__gguf_layout_verdict 1 0 0)" = "ok" ]
}

@test "layout-verdict: one shard of a split model is SPLIT, not OK" {
    # Fails if: split.count is ignored.  A shard carries its declared blocks in full, so
    # the block census calls it complete while it cannot load alone.
    local f; f="$(__fixture layout-split)"
    local blocks split maxb _nt
    IFS='|' read -r blocks split maxb _nt <<< "$(__gguf_layout_census "$f")"
    [ "$split" = "3" ]
    [ "$(__gguf_layout_verdict "$blocks" "$split" "$maxb")" = "split" ]
}

@test "layout-verdict: an ABSENT measurement is unknown, never a pass" {
    # Fails if: -1 (the window never reached the tensor table) or -2 (the walk stopped
    # part-way) is treated as a maximum.  A low maximum would read as a healthy file,
    # which is the silent-failure shape this check exists to avoid.
    [ "$(__gguf_layout_verdict 48 0 -1)" = "unknown" ]
    [ "$(__gguf_layout_verdict 48 0 -2)" = "unknown" ]
    [ "$(__gguf_layout_verdict 0 0 31)" = "unknown" ]
    [ "$(__gguf_layout_verdict "" "" "")" = "unknown" ]
    [ "$(__gguf_layout_verdict 48 0 "garbage")" = "unknown" ]
}

@test "layout-verdict: the refusal REASON names the repository check, not a rebuild" {
    # Fails if: the loader_vintage text reverts to claiming a hash-perfect file is
    # "incomplete or misnamed".  Measured 2026-11-24: row 1's sha256 equalled the Hub
    # LFS oid, so re-fetching that repo could never fix it, yet the message invited
    # exactly that — and the row had already failed three times.
    eval "$(sed -n '/^__autotune_failure_label()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    local label
    label="$(__autotune_failure_label loader_vintage)"
    [[ "$label" == *"sha256"* ]]
    [[ "$label" == *"oid"* ]]
    [[ "$label" == *"LAYOUT mismatch"* ]]
    [[ "$label" == *"STALE BUILD"* ]]
    [[ "$label" != *"incomplete or misnamed"* ]]
}

# --- __autotune_batch_descent (2026-11-25) -----------------------------------
@test "batch-descent: steps down ubatch first, then batch, maintaining ubatch <= batch down to 256:128" {
    [ "$(__autotune_batch_descent 2048 512)" = "2048:256" ]
    [ "$(__autotune_batch_descent 1024 512)" = "1024:256" ]
    [ "$(__autotune_batch_descent 1024 256)" = "1024:128" ]
    [ "$(__autotune_batch_descent 1024 128)" = "512:128" ]
    [ "$(__autotune_batch_descent 512 128)" = "256:128" ]
    [ -z "$(__autotune_batch_descent 256 128)" ]
    [ -z "$(__autotune_batch_descent 128 64)" ]
}

@test "batch-descent: rejects non-integers cleanly with empty stdout" {
    run __autotune_batch_descent "bad" "256"
    [ "$status" -eq 0 ]
    [[ "$output" == *"not two integers"* ]]
}

@test "probe-ceiling: fmt() is defined before LLAMA_MAX_PROBE_CTX logs so /usr/bin/fmt never runs" {
    local fmt_line ceil_line
    fmt_line=$(grep -n '^fmt()' "$REPO_ROOT/scripts/autotune-model.sh" | head -1 | cut -d: -f1)
    ceil_line=$(grep -n '_MAX_PROBE_CTX="\${LLAMA_MAX_PROBE_CTX:-}"' "$REPO_ROOT/scripts/autotune-model.sh" | head -1 | cut -d: -f1)
    [[ "$fmt_line" =~ ^[0-9]+$ && "$ceil_line" =~ ^[0-9]+$ ]]
    (( fmt_line < ceil_line ))
}

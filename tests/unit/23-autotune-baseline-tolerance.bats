#!/usr/bin/env bats
# ==============================================================================
# Unit Tests — the autotune VRAM-baseline tolerance covers the lane it spares
# ==============================================================================
# `scripts/autotune-model.sh` refuses to autotune when total-free VRAM exceeds
# LLM_AUTOTUNE_BASELINE_GAP_MAX.  The host profile sizes that tolerance for the
# DRIVER's reservation alone (~2.9 GiB on this Blackwell box, "no process attached").
#
# But the guard runs AFTER `__llm_stand_down_cuda_lanes`, which deliberately SPARES
# the lanes named in LLAMA_LANE_KEEP_UNITS — on this host the embedding lane.  So the
# tolerated gap must cover the driver PLUS that spared lane's footprint.  It did not:
#
#   measured 2026-11-02, only `llama-cuda-qwen3embedding-embed.service` holding:
#     total 81920 MiB, free 77826 MiB -> gap 4094 MiB
#   tolerance in the host profile: 3500 MiB
#   -> refused by 594 MiB, and the refusal names no remedy that can help, because the
#      holder is the lane the same script is told to keep.
#
# The existing suite could not catch this: `08-autotune-workload.bats` sets
# LLM_AUTOTUNE_BASELINE_GAP_MAX=999999 to bypass the guard, so every case in it runs
# with the guard switched OFF.  An allow arm is not a test of the bound.  This file is
# the refusal-side arm: it pins the shipped value against the measured footprint.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
PROFILE="$REPO_ROOT/config/hosts.d/asus-n1n-rtx-spark.conf"

# The measured gap on this box with the spared embedding lane the only holder.
# A pin, not a derivation: nvidia-smi reports used_gpu_memory as [N/A] per PID on
# WSL2 dxgkrnl, so the lane's own footprint cannot be read individually — it can
# only be observed as the whole-card delta while it is alone.
SPARED_LANE_FOOTPRINT_MIB=4094

@test "the host profile records the conflict instead of numbing the guard" {
    [ -f "$PROFILE" ]
    run bash -c "source '$PROFILE' >/dev/null 2>&1; printf '%s' \"\${LLM_AUTOTUNE_BASELINE_GAP_MAX:-}\""
    [ "$status" -eq 0 ]
    local tol="$output"
    [ -n "$tol" ]
    # NOT an assertion that the tolerance covers the lane.  Covering it would accept
    # contended measurements, which is the defect the guard exists to prevent.  This
    # pins the OPEN state so nobody quietly raises the number to make a batch pass
    # without recording why: if the value moves above the measured footprint, the
    # unresolved-trade-off note must have moved with it.
    if [ "$tol" -ge "$SPARED_LANE_FOOTPRINT_MIB" ]; then
        run grep -c "KNOWN CONFLICT, 2026-11-02" "$PROFILE"
        [ "$output" -ge 1 ]
    fi
}

@test "the tolerance is still a bound, not a bypass" {
    # A concurrent serving lane holds multiples of the spared lane, and that is what
    # the bound exists to catch.  This control must pass before and after any fix.
    run bash -c "source '$PROFILE' >/dev/null 2>&1; printf '%s' \"\${LLM_AUTOTUNE_BASELINE_GAP_MAX:-}\""
    local tol="$output"
    if [ "$tol" -gt 16384 ]; then
        printf 'LLM_AUTOTUNE_BASELINE_GAP_MAX=%s no longer distinguishes a spared lane from a full card\n' "$tol" >&2
        return 1
    fi
}

@test "the guard's own default is documented as the driver bound, not a lane bound" {
    # scripts/autotune-model.sh defaults to 800 for boxes with no CUDA lane at all.
    # The comment there used to justify it with a "~430 MiB memory-core embedding
    # worker" — a Node worker this box does not run and which the guard's pkill
    # already removes.  The real holder is a CUDA llama-server 5x the tolerance.
    #
    # The assertion is POSITIVE: name the measurement that sized the profile value.
    # An absence check (grep -c "430 MiB" == 0) would also fail on a comment that
    # QUOTES the old figure to explain why it was wrong — which is what the fix does.
    # A test that forbids a string forbids the correction that mentions it.
    #
    # It is searched across the files that can carry it, not one: the guard's rationale
    # moved from scripts/autotune-model.sh into _tac_vram_baseline_verdict
    # (bin/_tac-bin-lib.sh) when the verdict became a shared predicate, and pinning the
    # old file turned a correct relocation into a red case (measured 2026-11-14: the
    # figure is still documented, in the library and in 11d/autotune-rows).
    run grep -rl "4094 MiB" "$REPO_ROOT/scripts/autotune-model.sh" \
        "$REPO_ROOT/bin/_tac-bin-lib.sh" "$REPO_ROOT/scripts/11d-llm-gpu.sh" \
        "$REPO_ROOT/bin/autotune-rows.sh"
    [ "$status" -eq 0 ] || { echo "FAIL: no file documents the 4094 MiB driver+lane measurement"; return 1; }
    [ -n "$output" ]
}

# ── The census (owner decision 2026-11-05, card AUTOTUNE-BASELINE-002) ─────────
# The gate cannot use nvidia-smi for identity on this box: `--query-compute-apps`
# answers "No running processes found" even at 36 GiB used (measured 2026-11-05).
# Identity is therefore the process table, and every arm is driven through the
# injection seam so no case depends on what happens to be resident.
BINLIB="$REPO_ROOT/bin/_tac-bin-lib.sh"

@test "census: the LEAF unit is named, never the user manager" {
    # Catches: `grep -o ... | head -1`, which answered user@1000.service for every
    # user unit — measured in a real refusal ("pid 242004 user@1000.service").
    run bash -c 'source "$1"; _tac_cgroup_unit "0::/user.slice/user-1000.slice/user@1000.service/app.slice/llama-x.service"' _ "$BINLIB"
    [ "$status" -eq 0 ]
    [ "$output" = "llama-x.service" ]
}

@test "census: a declared tenant resident is a CONTENDED pass" {
    # Catches: a census that refuses the very lane its own profile says to keep.
    #
    # LLAMA_LANE_KEEP_UNITS is PINNED EMPTY here, and that is the fix for a host-dependent
    # case (measured 2026-11-16): the host profile keeps the embedding lane, so leaving the
    # variable to the environment made this holder a KEEP unit as well as a census tenant,
    # and v33 excludes keep units from tenant_count — the case read tenant_count=0 on this
    # box and 1 on a box with no keep list.  The keep-unit exclusion has its own three cases
    # below; this one pins the COUNT for a genuine census tenant.
    printf '4242|llama-cuda-qwen3embedding-embed.service|llama-server\n' > "$BATS_TEST_TMPDIR/holders"
    run env LLM_AUTOTUNE_VRAM_HOLDERS_FILE="$BATS_TEST_TMPDIR/holders" \
        LLM_AUTOTUNE_CENSUS=llama-cuda-qwen3embedding-embed.service \
        LLAMA_LANE_KEEP_UNITS="" \
        LLM_AUTOTUNE_CENSUS_MAX_MIB=6144 \
        bash -c 'source "$1"; _tac_vram_baseline_verdict 77826 81920' _ "$BINLIB"
    [ "$status" -eq 0 ]
    [[ "$output" == *"mode=census"* ]]
    [[ "$output" == *"verdict=pass"* ]]
    [[ "$output" == *"tenant_count=1"* ]]
}

@test "census: an UNLISTED holder refuses, and the refusal names it" {
    # Catches: a byte-only cap silently admitting a foreign server.  The name must
    # reach the operator — the first cut printed nothing because of "\$_VRAM_VERDICT".
    printf '4242|llama-other.service|llama-server\n' > "$BATS_TEST_TMPDIR/holders"
    run env LLM_AUTOTUNE_VRAM_HOLDERS_FILE="$BATS_TEST_TMPDIR/holders" \
        LLM_AUTOTUNE_CENSUS=llama-cuda-qwen3embedding-embed.service \
        LLM_AUTOTUNE_CENSUS_MAX_MIB=6144 \
        bash -c 'source "$1"; _tac_vram_baseline_verdict 77826 81920' _ "$BINLIB"
    [ "$status" -eq 1 ]
    [[ "$output" == *"reason=unlisted-holder"* ]]
    [[ "$output" == *"4242:llama-other.service:llama-server"* ]]
}

@test "census: a hold above the declared cap refuses even with no holder derived" {
    # Measures the cap as the real bound: with both lanes resident the gap was
    # 36,147 MiB, so a cap of 6144 must refuse — this is the serving-chat-lane case.
    : > "$BATS_TEST_TMPDIR/holders"
    run env LLM_AUTOTUNE_VRAM_HOLDERS_FILE="$BATS_TEST_TMPDIR/holders" \
        LLM_AUTOTUNE_CENSUS=llama-cuda-qwen3embedding-embed.service \
        LLM_AUTOTUNE_CENSUS_MAX_MIB=6144 \
        bash -c 'source "$1"; _tac_vram_baseline_verdict 37581 73728' _ "$BINLIB"
    [ "$status" -eq 1 ]
    [[ "$output" == *"reason=held-exceeds-census-cap"* ]]
}

@test "census: a census with no bound is rc 2, never a pass" {
    # Catches: LLM_AUTOTUNE_CENSUS set without a cap becoming an unbounded allow.
    run env LLM_AUTOTUNE_CENSUS=llama-cuda-qwen3embedding-embed.service \
        bash -c 'source "$1"; unset LLM_AUTOTUNE_CENSUS_MAX_MIB; _tac_vram_baseline_verdict 77826 81920' _ "$BINLIB"
    [ "$status" -eq 2 ]
    [[ "$output" == *"reason=census-unbounded"* ]]
}

@test "exclusive: within the tolerance the verdict is unchanged" {
    # The bound itself: 800 MiB of hold is tolerated on a box that declares no tenant.
    : > "$BATS_TEST_TMPDIR/holders"
    # -u the census: this box's host profile EXPORTS LLM_AUTOTUNE_CENSUS, so an inherited
    # value put the verdict on the census arm and these cases read mode=census against the
    # REAL lanes (measured 2026-12-11).  The exclusive arm is the one under test here.
    # -u the shared-memory fact too: this box EXPORTS TAC_HOST_PROFILE_SHARED_MEMORY=1,
    # which skips the drift arm and refused the 1431 MiB case as a byte breach
    # (measured 2026-12-11).  The shared-memory CONTROL below sets it back to 1.
    run env -u LLM_AUTOTUNE_CENSUS -u LLM_AUTOTUNE_CENSUS_MAX_MIB \
        -u TAC_HOST_PROFILE_SHARED_MEMORY \
        LLM_AUTOTUNE_VRAM_HOLDERS_FILE="$BATS_TEST_TMPDIR/holders" \
        LLM_AUTOTUNE_BASELINE_GAP_MAX=800 \
        bash -c 'source "$1"; _tac_vram_baseline_verdict 81120 81920' _ "$BINLIB"
    [ "$status" -eq 0 ]
    [[ "$output" == *"mode=exclusive"* ]]
    [[ "$output" == *"held_mib=800"* ]]
    [[ "$output" == *"verdict=pass"* ]]
    # No drift reason: nothing exceeded the bound, so there is nothing to explain.
    [[ "$output" != *"post-boot-drift"* ]]
}

@test "exclusive: a gap no process owns passes as post-boot drift" {
    # THE MEASURED CASE (2026-12-10 12:33-12:47, XPS15-9520).  Row 1 of an 18-row bench
    # measured and spent 27 of the boot's 60 CUDA cycles; the next row read 2665 MiB free
    # of 4096 (gap 1431) with NO CUDA llama-server resident — the run's own dxgkrnl drift.
    # The old byte-only verdict refused it as "another process", so rows 2-18 each burned a
    # row's turnaround and nothing was measured.  Criterion: the gap belongs to a PROCESS
    # only when one can be named; with none, the row sizes against the free it actually has.
    : > "$BATS_TEST_TMPDIR/holders"
    # -u the census: this box's host profile EXPORTS LLM_AUTOTUNE_CENSUS, so an inherited
    # value put the verdict on the census arm and these cases read mode=census against the
    # REAL lanes (measured 2026-12-11).  The exclusive arm is the one under test here.
    # -u the shared-memory fact too: this box EXPORTS TAC_HOST_PROFILE_SHARED_MEMORY=1,
    # which skips the drift arm and refused the 1431 MiB case as a byte breach
    # (measured 2026-12-11).  The shared-memory CONTROL below sets it back to 1.
    run env -u LLM_AUTOTUNE_CENSUS -u LLM_AUTOTUNE_CENSUS_MAX_MIB \
        -u TAC_HOST_PROFILE_SHARED_MEMORY \
        LLM_AUTOTUNE_VRAM_HOLDERS_FILE="$BATS_TEST_TMPDIR/holders" \
        LLM_AUTOTUNE_BASELINE_GAP_MAX=800 \
        bash -c 'source "$1"; _tac_vram_baseline_verdict 2665 4096' _ "$BINLIB"
    [ "$status" -eq 0 ]
    [[ "$output" == *"verdict=pass"* ]]
    [[ "$output" == *"reason=post-boot-drift"* ]]
    [[ "$output" == *"drift_mib=1431"* ]]
}

@test "exclusive: a NAMED holder still refuses, at the same 1431 MiB gap" {
    # The other half of the same measurement: the attribution must not become a bypass.
    # Same free/total, one resident CUDA server -> the byte refusal stands.
    printf '4242|llama-cuda-llama32-3b-chat.service|llama-server\n' > "$BATS_TEST_TMPDIR/holders"
    # -u the census: this box's host profile EXPORTS LLM_AUTOTUNE_CENSUS, so an inherited
    # value put the verdict on the census arm and these cases read mode=census against the
    # REAL lanes (measured 2026-12-11).  The exclusive arm is the one under test here.
    # -u the shared-memory fact too: this box EXPORTS TAC_HOST_PROFILE_SHARED_MEMORY=1,
    # which skips the drift arm and refused the 1431 MiB case as a byte breach
    # (measured 2026-12-11).  The shared-memory CONTROL below sets it back to 1.
    run env -u LLM_AUTOTUNE_CENSUS -u LLM_AUTOTUNE_CENSUS_MAX_MIB \
        -u TAC_HOST_PROFILE_SHARED_MEMORY \
        LLM_AUTOTUNE_VRAM_HOLDERS_FILE="$BATS_TEST_TMPDIR/holders" \
        LLM_AUTOTUNE_BASELINE_GAP_MAX=800 \
        bash -c 'source "$1"; _tac_vram_baseline_verdict 2665 4096' _ "$BINLIB"
    [ "$status" -eq 1 ]
    [[ "$output" == *"reason=gap-exceeds-bound"* ]]
}

@test "exclusive: a shared-memory box keeps the byte bound" {
    # Two-box control.  On the arm64 box the card's "total" is ONE BOOT's carve of a shared
    # pool, so an unattributed gap there is not evidence of a driver leak and must never be
    # waved through.  That box declares a census, which never reaches this arm; this pins
    # the exclusive arm itself so a census-less shared box cannot inherit the discrete rule.
    : > "$BATS_TEST_TMPDIR/holders"
    # -u the census: this box's host profile EXPORTS LLM_AUTOTUNE_CENSUS, so an inherited
    # value put the verdict on the census arm and these cases read mode=census against the
    # REAL lanes (measured 2026-12-11).  The exclusive arm is the one under test here.
    # -u the shared-memory fact too: this box EXPORTS TAC_HOST_PROFILE_SHARED_MEMORY=1,
    # which skips the drift arm and refused the 1431 MiB case as a byte breach
    # (measured 2026-12-11).  The shared-memory CONTROL below sets it back to 1.
    run env -u LLM_AUTOTUNE_CENSUS -u LLM_AUTOTUNE_CENSUS_MAX_MIB \
        -u TAC_HOST_PROFILE_SHARED_MEMORY \
        LLM_AUTOTUNE_VRAM_HOLDERS_FILE="$BATS_TEST_TMPDIR/holders" \
        TAC_HOST_PROFILE_SHARED_MEMORY=1 \
        LLM_AUTOTUNE_BASELINE_GAP_MAX=800 \
        bash -c 'source "$1"; _tac_vram_baseline_verdict 77826 81920' _ "$BINLIB"
    [ "$status" -eq 1 ]
    [[ "$output" == *"reason=gap-exceeds-bound"* ]]
}

@test "a repeated failure earns a halt at the configured bound, and only then" {
    # Wayne's 2026-09-10 rule: after 2 consecutive failures stop and fix the cause.  The
    # measured case (2026-12-10) is the counter-example this predicate must catch: an
    # 18-row bench repeated the SAME autotune refusal for rows 2-18.  Every arm is driven
    # here because the bench's own loop is too heavy to run for arithmetic.
    run bash -c 'source "$1"
        _tac_streak_reached 1 2 && echo one; :
        _tac_streak_reached 2 2 && echo two
        _tac_streak_reached 3 2 && echo three
        _tac_streak_reached 2 0 && echo disabled
        _tac_streak_reached x 2 && echo garbage
        _tac_streak_reached 5 5 && echo five' _ "$BINLIB"
    [ "$status" -eq 0 ]
    [ "$output" = $'two\nthree\nfive' ]
}

@test "tombstone: a listed row is retired, and comments/blank lines are ignored" {
    # Catches: run-autotune-batch.sh / --all-but-done re-selecting an archived row.
    printf '# retired\n\na.gguf|wrong artefact\n\nb.gguf|too slow\n' > "$BATS_TEST_TMPDIR/retired"
    run env TAC_RESUME_RETIRED="$BATS_TEST_TMPDIR/retired" \
        bash -c 'source "$1"; _tac_is_retired a.gguf && ! _tac_is_retired c.gguf' _ "$BINLIB"
    [ "$status" -eq 0 ]
}

@test "tombstone: an absent tombstone retires nothing" {
    run env TAC_RESUME_RETIRED="$BATS_TEST_TMPDIR/absent.rows" \
        bash -c 'source "$1"; _tac_is_retired a.gguf' _ "$BINLIB"
    [ "$status" -eq 1 ]
}


@test "tombstone: an explicit override can read WHY the row was retired" {
    # Measured 2026-11-10 00:53 — the registry was renumbered at 00:11, so `autotune-rows.sh 5`
    # named a DIFFERENT model than the plan meant and staged Qwen3.8-Flash-Next-Coder-cut240,
    # retired as "qwen4exp.expert_count is an array, the loader reads u32 — re-convert".  The
    # run said nothing.  Naming a row is a deliberate override and stays honoured; what it must
    # no longer do is stay silent about the retirement.
    printf '# c\n\na.gguf|wrong artefact — re-convert\nb.gguf|no reason given\n' > "$BATS_TEST_TMPDIR/ret2"
    run env TAC_RESUME_RETIRED="$BATS_TEST_TMPDIR/ret2" \
        bash -c 'source "$1"; _tac_retired_reason a.gguf' _ "$BINLIB"
    [ "$status" -eq 0 ]
    [ "$output" = "wrong artefact — re-convert" ]
    # An unlisted file answers nothing and says so through its status, so a caller cannot
    # mistake "no reason recorded" for "not retired".
    run env TAC_RESUME_RETIRED="$BATS_TEST_TMPDIR/ret2" \
        bash -c 'source "$1"; _tac_retired_reason c.gguf; echo "rc=$?"' _ "$BINLIB"
    [ "$output" = "rc=1" ]
}

@test "tombstone: the caller WARNS on an explicitly named retired row" {
    # The call-site half. The helper above cannot see whether autotune-rows asks it, so this
    # pins the caller: the warning must name the row and carry the recorded reason, and it must
    # be emitted BEFORE the lock is taken.
    local src="$REPO_ROOT/bin/autotune-rows.sh"
    grep -q '_tac_retired_reason "\$_rfile"' "$src" \
        || { echo "autotune-rows no longer asks for the retirement reason"; return 1; }
    grep -q "row '\$_r' is RETIRED" "$src" \
        || { echo "the explicit-override warning is gone"; return 1; }
    # ...and it sits above the quiet gate, which is where the run stops mattering.
    local warn_n gate_n
    warn_n=$(grep -n "row '\$_r' is RETIRED" "$src" | head -1 | cut -d: -f1)
    gate_n=$(grep -n 'AUTOTUNE_QUIET_GATE:-' "$src" | head -1 | cut -d: -f1)
    [ -n "$warn_n" ] && [ -n "$gate_n" ] && [ "$warn_n" -lt "$gate_n" ] \
        || { echo "the warning must precede the quiet gate ($warn_n vs $gate_n)"; return 1; }
}

# ── The CUDA reap's attribution, and its selftest guard ───────────────────────
# nvidia-smi lists NO compute app on this box even at 73 GiB used, so the reaper
# killed nothing and a non-systemd server survived to refuse the census.  The
# collector falls back to /proc/PID/exe; the reaper itself must never run under a
# selftest, whose cases execute on a box whose real lanes are serving.

@test "cuda sweep: an empty nvidia-smi list falls back to /proc by exe, and skips build-opencl" {
    local root="$BATS_TEST_TMPDIR/llama.cpp"
    mkdir -p "$root/build-cuda/bin" "$root/build-opencl/bin" "$BATS_TEST_TMPDIR/bin"
    # A bash COPY, not /bin/sleep: this box's coreutils is uutils, a multicall binary
    # that rejects a renamed copy ("unknown program 'llama-server'").
    cp /bin/bash "$root/build-cuda/bin/llama-server"
    cp /bin/bash "$root/build-opencl/bin/llama-server"
    "$root/build-cuda/bin/llama-server" -c 'while :; do sleep 1; done' &
    local cuda_pid=$!
    "$root/build-opencl/bin/llama-server" -c 'while :; do sleep 1; done' &
    local xe_pid=$!
    # The stub answers the compute-app query with NOTHING — this box's real behaviour.
    printf '#!/usr/bin/env bash\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/nvidia-smi"
    chmod +x "$BATS_TEST_TMPDIR/bin/nvidia-smi"
    sleep 0.2

    run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" bash -c \
        'source "$1"; __llm_cuda_server_pids' _ "$REPO_ROOT/scripts/11d-llm-gpu.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"$cuda_pid"* ]]
    [[ "$output" != *"$xe_pid"* ]]

    kill "$cuda_pid" "$xe_pid" 2>/dev/null || true
    wait "$cuda_pid" "$xe_pid" 2>/dev/null || true
}

@test "cuda sweep: a selftest never runs the reaper against the live card" {
    # Catches: the /proc fallback making a SELFTEST reap the box's real lanes.  The
    # guard must fire before the foreign-owner probe and the scan.
    local root="$BATS_TEST_TMPDIR/llama.cpp"
    mkdir -p "$root/build-cuda/bin"
    cp /bin/bash "$root/build-cuda/bin/llama-server"
    "$root/build-cuda/bin/llama-server" -c 'while :; do sleep 1; done' &
    local pid=$!
    sleep 0.2

    run env AUTOTUNE_SELFTEST=1 bash -c \
        'source "$1"; __llm_kill_cuda_llama_servers' _ "$REPO_ROOT/scripts/11d-llm-gpu.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"selftest"* ]]
    kill -0 "$pid"   # still alive: no reap happened

    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
}

@test "the stale 2026-08-28 sizing note is gone from the guard" {
    run grep -c "on this box, 2026-08-28" "$REPO_ROOT/scripts/autotune-model.sh"
    [ "$output" -eq 0 ]
}

@test "clean-room: only no-unit CUDA holders are named for reaping" {
    # Measured 2026-11-11 09:39: `model autotune 1` refused on pid 278370 (no unit, :8081)
    # beside two unit-owned lanes.  A unit-owned server must never be reaped by pid —
    # systemd would restart it — so only the empty-unit rows may come back.
    local f="$BATS_TEST_TMPDIR/holders"
    printf '%s\n' \
        "2911479|llama-cuda-qwen3embedding-embed.service|llama-server" \
        "278370||llama-server" \
        "2911684|llama-cuda-qwen3coder-30b-chat.service|llama-server" > "$f"
    run env LLM_AUTOTUNE_VRAM_HOLDERS_FILE="$f" bash -c \
        'source "$1"; _tac_unsupervised_cuda_pids' _ "$REPO_ROOT/bin/_tac-bin-lib.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "278370" ]
}

@test "clean-room: model autotune routes through the wrapper with flags as env" {
    # Catches: `model autotune N` calling the inner engine, which never stops a lane and so
    # can only refuse a busy card.  The wrapper is stubbed; the call it receives is the test.
    local stub="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$stub"
    run env STUB_DIR="$stub" bash -c '
        source "$1/scripts/11e-llm-model.sh" >/dev/null 2>&1
        __autotune_script_path() { printf "%s/rows.sh\n" "$STUB_DIR"; }
        printf "#!/usr/bin/env bash\nprintf \"wl=%%s cont=%%s args=%%s\\\\n\" \"\$LLM_AUTOTUNE_WORKLOAD\" \"\$TAC_CONTENDED\" \"\$*\"\n" \
            > "$STUB_DIR/rows.sh"
        __model_autotune_clean_room 3 --workload legal --allow-contended' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [ "$output" = "wl=legal cont=1 args=3" ]
}

@test "clean-room: model autotune leaves TAC_CONTENDED unset unless --allow-contended is passed" {
    local stub="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$stub"
    run env -u TAC_CONTENDED STUB_DIR="$stub" bash -c '
        source "$1/scripts/11e-llm-model.sh" >/dev/null 2>&1
        __autotune_script_path() { printf "%s/rows.sh\n" "$STUB_DIR"; }
        printf "#!/usr/bin/env bash\nprintf \"wl=%%s cont=%%s args=%%s\\\\n\" \"\$LLM_AUTOTUNE_WORKLOAD\" \"\${TAC_CONTENDED-<unset>}\" \"\$*\"\n" \
            > "$STUB_DIR/rows.sh"
        __model_autotune_clean_room 3 --workload chat' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [ "$output" = "wl=chat cont=<unset> args=3" ]
}

@test "clean-room: a bare --workload is refused, not forwarded" {
    run bash -c '
        source "$1/scripts/01-constants.sh" >/dev/null 2>&1 || true
        source "$1/scripts/05-ui-engine.sh" >/dev/null 2>&1 || true
        source "$1/scripts/11e-llm-model.sh" >/dev/null 2>&1
        __model_autotune_clean_room 3 --workload' _ "$REPO_ROOT"
    [ "$status" -eq 2 ]
    [[ "$output" == *"--workload needs a value"* ]]
}

@test "census: a KEEP unit resident is LISTED, not an unlisted holder" {
    # Catches: the guard refusing the clean-room's own intended end state.
    #
    # The match tested each holder against LLM_AUTOTUNE_CENSUS alone.  That read as
    # correct only because the census happened to NAME the kept embedding lane -- which
    # it should never have done (a census tenant is STOPPED by the clean-room, and the
    # keep list exists to say which lanes must survive).  Once the census was corrected
    # to SPECS-KEEP, the kept lane became resident-and-omitted BY DESIGN and the guard
    # refused it as unlisted on every run:
    #   measured 2026-11-15T11:06Z  unlisted=<pid>:llama-cuda-qwen3embedding-embed.service:llama-server
    #   verdict=refuse reason=unlisted-holder
    # The embedding lane backs memory search and is always on, so that refusal is permanent.
    printf '4242|llama-cuda-qwen3embedding-embed.service|llama-server\n' > "$BATS_TEST_TMPDIR/holders"
    run env LLM_AUTOTUNE_VRAM_HOLDERS_FILE="$BATS_TEST_TMPDIR/holders" \
        LLM_AUTOTUNE_CENSUS="llama-cuda-qwen3coder-30b-chat.service llama-cuda-qwen25-3b-measure.service" \
        LLAMA_LANE_KEEP_UNITS="llama-cuda-qwen3embedding-embed.service" \
        LLM_AUTOTUNE_CENSUS_MAX_MIB=6144 \
        bash -c 'source "$1"; _tac_vram_baseline_verdict 77826 81920' _ "$BINLIB"
    [ "$status" -eq 0 ]
    [[ "$output" == *"verdict=pass"* ]]
    [[ "$output" != *"unlisted-holder"* ]]
    # A keep lane is not a CONTENDER, so it must not inflate tenant_count -- that value
    # drives the "readings are CONTENDED" warning at autotune-model.sh:509.
    [[ "$output" == *"tenant_count=0"* ]]
}

@test "census: a KEEP unit resident alongside a census tenant counts only the tenant" {
    # The union must not swallow real contention.  With the kept lane AND a census
    # tenant both resident, tenant_count is 1: the kept lane is listed but not a tenant.
    printf '4242|llama-cuda-qwen3embedding-embed.service|llama-server\n4343|llama-cuda-qwen25-3b-measure.service|llama-server\n' \
        > "$BATS_TEST_TMPDIR/holders"
    run env LLM_AUTOTUNE_VRAM_HOLDERS_FILE="$BATS_TEST_TMPDIR/holders" \
        LLM_AUTOTUNE_CENSUS="llama-cuda-qwen3coder-30b-chat.service llama-cuda-qwen25-3b-measure.service" \
        LLAMA_LANE_KEEP_UNITS="llama-cuda-qwen3embedding-embed.service" \
        LLM_AUTOTUNE_CENSUS_MAX_MIB=6144 \
        bash -c 'source "$1"; _tac_vram_baseline_verdict 77826 81920' _ "$BINLIB"
    [ "$status" -eq 0 ]
    [[ "$output" == *"verdict=pass"* ]]
    [[ "$output" == *"tenant_count=1"* ]]
}

@test "census: a stranger still refuses while a KEEP unit is resident" {
    # The union must not become a blanket allowance.  Adding keep-list membership to the
    # matched set proves nothing unless a genuinely foreign holder is STILL refused.
    printf '4242|llama-cuda-qwen3embedding-embed.service|llama-server\n4343|llama-rogue.service|llama-server\n' \
        > "$BATS_TEST_TMPDIR/holders"
    run env LLM_AUTOTUNE_VRAM_HOLDERS_FILE="$BATS_TEST_TMPDIR/holders" \
        LLM_AUTOTUNE_CENSUS="llama-cuda-qwen3coder-30b-chat.service llama-cuda-qwen25-3b-measure.service" \
        LLAMA_LANE_KEEP_UNITS="llama-cuda-qwen3embedding-embed.service" \
        LLM_AUTOTUNE_CENSUS_MAX_MIB=6144 \
        bash -c 'source "$1"; _tac_vram_baseline_verdict 77826 81920' _ "$BINLIB"
    [ "$status" -eq 1 ]
    [[ "$output" == *"reason=unlisted-holder"* ]]
    [[ "$output" == *"llama-rogue.service"* ]]
    # and the kept lane must NOT be named among the unlisted
    [[ "$output" != *"llama-cuda-qwen3embedding-embed.service:llama-server"* ]]
}

# ── The banner must state what the census PROVED (2026-12-04) ──────────────────
# Measured in the row-2 run (autotune-20261204-124829-rows-2_to_2.log): the baseline
# banner printed "no declared tenant resident …; readings are single-tenant" while the
# SAME run's save stamped "single-tenancy was not proved" — 3659 MiB was held by an
# in-flight CI job the census cannot name, and the drain had warned "still moving".
# Two lines of one report disagreeing is the defect; the weaker true fact wins.
_am_fn() {
    awk -v n="$1" '
        index($0, n "() {") != 1 { if (!on) next }
        { on = 1; print }
        on && /^}/ { exit }
    ' "$REPO_ROOT/scripts/autotune-model.sh"
}

@test "census: an unsettled drain NEVER prints 'readings are single-tenant'" {
    # CATCHES the row-2 contradiction above.  Behavioural: the banner is CALLED, not
    # grepped, so a reworded but still-lying line fails here.
    local fn="$BATS_TEST_TMPDIR/banner.sh"
    _am_fn __autotune_census_banner > "$fn"
    [ -s "$fn" ]

    run env AUTOTUNE_DRAIN_UNSETTLED=1 bash -c '
        warn() { printf "%s\n" "$*"; }
        source "$1"
        __autotune_census_banner 0 "llama-cuda-qwen3coder-30b-chat.service"' _ "$fn"
    [ "$status" -eq 0 ]
    [[ "$output" == *"no declared tenant resident"* ]]
    [[ "$output" == *"NOT proved"* ]]
    [[ "$output" != *"readings are single-tenant"* ]]
}

@test "census: a SETTLED drain still names single-tenancy (the control)" {
    # CATCHES a guard so blunt it never claims single-tenancy again: on a drain that
    # settled, the banner must keep its old, stronger statement.
    local fn="$BATS_TEST_TMPDIR/banner.sh"
    _am_fn __autotune_census_banner > "$fn"
    [ -s "$fn" ]

    run bash -c '
        warn() { printf "%s\n" "$*"; }
        source "$1"
        __autotune_census_banner 0 "llama-cuda-qwen3coder-30b-chat.service"' _ "$fn"
    [ "$status" -eq 0 ]
    [[ "$output" == *"readings are single-tenant"* ]]
    [[ "$output" != *"NOT proved"* ]]
}

@test "census: a declared tenant resident is still CONTENDED, drain or not" {
    # The tenant arm must not be swallowed by the drain branch: a declared tenant is
    # contention whether or not the drain settled.
    local fn="$BATS_TEST_TMPDIR/banner.sh"
    _am_fn __autotune_census_banner > "$fn"
    [ -s "$fn" ]

    run env AUTOTUNE_DRAIN_UNSETTLED=1 bash -c '
        warn() { printf "%s\n" "$*"; }
        source "$1"
        __autotune_census_banner 1 "llama-cuda-qwen3embedding-embed.service"' _ "$fn"
    [ "$status" -eq 0 ]
    [[ "$output" == *"declared tenants resident"* ]]
    [[ "$output" == *"CONTENDED"* ]]
    [[ "$output" != *"single-tenant"* ]]
}

# ── The drain term itself: a BAND, not an equality (2026-12-08) ────────────────
# Measured in the autotune-1 run of 2026-12-08: the drain printed "still moving
# (2347 MiB) after 30s" and stamped the row INDICATIVE, while the census in the same
# run proved single tenancy (tenant_count=0, held 2361 of 6144).  The gate required
# three BIT-EXACT consecutive memory.used readings, and on a unified-memory box the
# value never repeats — the WSL2 compositor holds 1.6-2.4 GiB and drifts by tens of
# MiB (idle samples the same day: 1639 1619 1608 1591 1612 1606 1604 1607 1608
# 1606 1605 1626).  Both directions are pinned below: the jitter must SETTLE, and a
# tenant still unloading must still be refused, or the term has lost its teeth.
_drain_harness() {
    # SOURCE THE LIBRARY, do not extract three functions by name (2026-12-11).  The
    # 2026-12-10 split moved _tac_gpu_used_mib into _tac-lib-gpu.sh and
    # _tac_cleanroom_drain_card into _tac-lib-cleanroom.sh, so the awk extractors read
    # bin/_tac-bin-lib.sh, found nothing, and both cases died at the fixture.  The library
    # sources its own modules, so it is the one seam that cannot go stale this way.
    local _out="$1"
    printf 'source %q\n' "$BINLIB" > "$_out"
    bash -c 'source "$1"; declare -F _tac_cleanroom_drain_card >/dev/null &&
        declare -F _tac_gpu_used_mib >/dev/null' _ "$_out"
}

# _seq_smi <name> <v1> <v2> ... — a stub nvidia-smi that walks the list, holding the
# last value, so the drain sees a scripted card.
_seq_smi() {
    local _name="$1"
    shift
    local _stub="$BATS_TEST_TMPDIR/$_name"
    local _state="$BATS_TEST_TMPDIR/$_name.state"
    {
        printf '#!/usr/bin/env bash\n'
        printf 'vals=(%s)\n' "$*"
        printf 'n=$(cat "%s" 2>/dev/null || echo 0)\n' "$_state"
        printf 'printf "%%s\\n" "${vals[$(( n >= ${#vals[@]} ? ${#vals[@]} - 1 : n ))]}"\n'
        printf 'echo $(( n + 1 )) > "%s"\n' "$_state"
    } > "$_stub"
    chmod +x "$_stub"
    printf '%s' "$_stub"
}

@test "drain: a card that only BREATHES settles instead of stamping every row INDICATIVE" {
    local harness="$BATS_TEST_TMPDIR/drain.sh"
    _drain_harness "$harness" || { echo "FAIL: drain helpers not extracted from $BINLIB"; return 1; }
    # The measured idle sequence.  No three readings are equal, so the old equality form
    # could never settle on this box.
    local smi
    smi=$(_seq_smi smi-jitter 1639 1619 1608 1591 1612 1606 1604 1607 1608 1606 1605 1626)
    run env TAC_SMI_BIN="$smi" TAC_CLEANROOM_DRAIN_INTERVAL_S=0 \
        bash -c 'source "$1"; _tac_cleanroom_drain_card' _ "$harness"
    [ "$status" -eq 0 ]
    [[ "$output" == *"card drained"* ]]
    [[ "$output" == *"band"* ]]
}

@test "drain: a tenant still UNLOADING is still refused (the control)" {
    local harness="$BATS_TEST_TMPDIR/drain.sh"
    _drain_harness "$harness" || { echo "FAIL: drain helpers not extracted from $BINLIB"; return 1; }
    # 1.4 GiB released per sample: a model that is still going away.  This is the fact the
    # term exists to catch, so the band must not swallow it.
    local smi
    smi=$(_seq_smi smi-drain 24000 22600 21200 19800 18400 17000 15600 14200 12800 11400 10000 8600 7200 5800 4400)
    run env TAC_SMI_BIN="$smi" TAC_CLEANROOM_DRAIN_INTERVAL_S=0 \
        bash -c 'source "$1"; _tac_cleanroom_drain_card' _ "$harness"
    [ "$status" -eq 1 ]
    [[ "$output" == *"still moving"* ]]
}

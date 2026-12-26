#!/usr/bin/env bats
# ==============================================================================
# Unit — bench resume: a sweep survives a restart
# ==============================================================================
# bench-rows.sh writes its planned rows to a resume plan before measuring and
# clears it only on success; bench-resume.sh --run claims that plan after a
# boot.  These cases pin the plan contract with a stubbed bench command, so no
# GPU is touched and no real sweep runs.  A plan kept on failure is the point:
# the next boot retries it instead of losing the run.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
SCRIPT="$REPO_ROOT/bin/bench-resume.sh"

setup() {
    export BENCH_RESUME_PLAN="$BATS_TEST_TMPDIR/bench-resume.rows"
    export BENCH_RESUME_CMD=/bin/true
    # A registry fixture with the real column shape (1 = row, 3 = file), so
    # row-number resolution is exercised against the layout it reads.
    export BENCH_RESUME_REGISTRY="$BATS_TEST_TMPDIR/models.conf"
    cat > "$BENCH_RESUME_REGISTRY" <<'EOF'
#|name|file|size_gb
4|Delta|delta.gguf|1.0G
6|Zeta|zeta.gguf|1.0G
8|Eta|eta.gguf|1.0G
28|Omega|omega.gguf|1.0G
EOF
    export BENCH_ARGV="$BATS_TEST_TMPDIR/bench.argv"
    cat > "$BATS_TEST_TMPDIR/bench-stub.sh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$BENCH_ARGV"
printf 'claimed=%s\n' "${BENCH_RESUME_CLAIMED:-}" >> "$BENCH_ARGV"
exit "${BENCH_STUB_RC:-0}"
EOS
    chmod +x "$BATS_TEST_TMPDIR/bench-stub.sh"
}

@test "bench-resume: --plan stores FILE NAMES, resolving row numbers at plan time" {
    # A stored number is reassigned by the next model scan; the file name
    # is the row identity.  Numbers resolve through the registry here, at
    # the moment they still mean what the operator meant.
    run "$SCRIPT" --plan 4 6 8
    [ "$status" -eq 0 ]
    [ "$(cat "$BENCH_RESUME_PLAN")" = $'delta.gguf\nzeta.gguf\neta.gguf' ]
    run "$SCRIPT" --status
    [ "$status" -eq 0 ]
    [[ "$output" == *"(3 row(s))"* ]]
}

@test "bench-resume: --plan refuses an unresolvable row number and writes nothing" {
    run "$SCRIPT" --plan 99
    [ "$status" -eq 1 ]
    [[ "$output" == *"cannot be resolved"* ]]
    [ ! -e "$BENCH_RESUME_PLAN" ]
}

@test "bench-resume: --run clears the plan on success" {
    "$SCRIPT" --plan 28
    run "$SCRIPT" --run
    [ "$status" -eq 0 ]
    [ ! -e "$BENCH_RESUME_PLAN" ]
    # No claimed file is left behind either.
    [ -z "$(ls "$BENCH_RESUME_PLAN".claimed-* 2>/dev/null)" ]
}

@test "bench-resume: --run keeps the plan when the bench fails" {
    "$SCRIPT" --plan 28
    export BENCH_RESUME_CMD=/bin/false
    run "$SCRIPT" --run
    [ "$status" -eq 1 ]
    [ -s "$BENCH_RESUME_PLAN" ]
    [ "$(cat "$BENCH_RESUME_PLAN")" = "omega.gguf" ]
}

@test "bench-resume: a legacy numeric plan resolves to file names at --run" {
    printf '4\n28\n' > "$BENCH_RESUME_PLAN"
    export BENCH_RESUME_CMD="$BATS_TEST_TMPDIR/bench-stub.sh"
    run "$SCRIPT" --run
    [ "$status" -eq 0 ]
    [ "$(cat "$BENCH_ARGV")" = $'delta.gguf\nomega.gguf\nclaimed=1' ]
    [ ! -e "$BENCH_RESUME_PLAN" ]
}

@test "bench-resume: an unresolvable legacy number refuses and keeps the plan" {
    printf '99\n' > "$BENCH_RESUME_PLAN"
    export BENCH_RESUME_CMD="$BATS_TEST_TMPDIR/bench-stub.sh"
    run "$SCRIPT" --run
    [ "$status" -eq 1 ]
    [[ "$output" == *"cannot resolve"* ]]
    [ "$(cat "$BENCH_RESUME_PLAN")" = "99" ]
    [ ! -e "$BENCH_ARGV" ]
}

@test "bench-resume: success does not delete a newer plan written during the sweep" {
    "$SCRIPT" --plan delta.gguf
    cat > "$BATS_TEST_TMPDIR/bench-newplan.sh" <<'EOS'
#!/usr/bin/env bash
printf 'zeta.gguf\n' > "$BENCH_RESUME_PLAN"
exit 0
EOS
    chmod +x "$BATS_TEST_TMPDIR/bench-newplan.sh"
    export BENCH_RESUME_CMD="$BATS_TEST_TMPDIR/bench-newplan.sh"
    run "$SCRIPT" --run
    [ "$status" -eq 0 ]
    [ "$(cat "$BENCH_RESUME_PLAN")" = "zeta.gguf" ]
    [ -z "$(ls "$BENCH_RESUME_PLAN".claimed-* 2>/dev/null)" ]
}

@test "bench-resume: failure keeps both the failed claim and a newer plan" {
    "$SCRIPT" --plan delta.gguf
    cat > "$BATS_TEST_TMPDIR/bench-newplan-fail.sh" <<'EOS'
#!/usr/bin/env bash
printf 'zeta.gguf\n' > "$BENCH_RESUME_PLAN"
exit 5
EOS
    chmod +x "$BATS_TEST_TMPDIR/bench-newplan-fail.sh"
    export BENCH_RESUME_CMD="$BATS_TEST_TMPDIR/bench-newplan-fail.sh"
    run "$SCRIPT" --run
    [ "$status" -eq 5 ]
    [ "$(cat "$BENCH_RESUME_PLAN")" = "zeta.gguf" ]
    # The failed rows survive as the claim, adoptable by a later --run.
    local claimed
    claimed=$(ls "$BENCH_RESUME_PLAN".claimed-*)
    [ "$(cat "$claimed")" = "delta.gguf" ]
}

@test "bench-resume: an orphaned claimed plan is adopted by the next --run" {
    printf 'eta.gguf\n' > "$BENCH_RESUME_PLAN.claimed-4242"
    export BENCH_RESUME_CMD="$BATS_TEST_TMPDIR/bench-stub.sh"
    run "$SCRIPT" --run
    [ "$status" -eq 0 ]
    [[ "$output" == *"adopting orphaned claimed"* ]]
    [ "$(cat "$BENCH_ARGV")" = $'eta.gguf\nclaimed=1' ]
}

@test "bench-resume: a held plan lock refuses --run/--plan/--clear by name (rc 3)" {
    "$SCRIPT" --plan delta.gguf
    local ready="$BATS_TEST_TMPDIR/lock-ready"
    setsid flock -x "$BENCH_RESUME_PLAN.lock" -c "touch '$ready'; sleep 30" &
    local holder=$!
    local i
    for i in $(seq 1 100); do [[ -e "$ready" ]] && break; sleep 0.05; done
    run "$SCRIPT" --run
    local run_rc="$status" run_out="$output"
    run "$SCRIPT" --plan zeta.gguf
    local plan_rc="$status"
    run "$SCRIPT" --clear
    local clear_rc="$status"
    run "$SCRIPT" --status
    local status_rc="$status"
    kill -- "-$holder" 2>/dev/null
    [ "$run_rc" -eq 3 ] && [[ "$run_out" == *"another bench-resume holds"* ]]
    [ "$plan_rc" -eq 3 ]
    [ "$clear_rc" -eq 3 ]
    # Status is a read: it never queues behind a sweep.
    [ "$status_rc" -eq 0 ]
    [ "$(cat "$BENCH_RESUME_PLAN")" = "delta.gguf" ]
}

@test "bench-resume: --run with no plan is a no-op" {
    run "$SCRIPT" --run
    [ "$status" -eq 0 ]
    [[ "$output" == *"nothing to resume"* ]]
}

@test "bench-rows: the plan is written before measuring and cleared on success" {
    local src
    src=$(< "$REPO_ROOT/bin/bench-rows.sh")
    [[ "$src" == *'BENCH_RESUME_PLAN'* ]] || {
        echo "bench-rows must name the resume plan"
        return 1
    }
    [[ "$src" == *'_bench_plan_clear'* ]] || {
        echo "bench-rows must clear the plan on success (only if unchanged)"
        return 1
    }
    [[ "$src" == *'BENCH_RESUME_CLAIMED'* ]] || {
        echo "bench-rows must honour bench-resume's claimed-plan ownership"
        return 1
    }
}


@test "bench-rows: a busy plan lock skips the plan write and clear by name, never unlocked" {
    # bench-rows' plan helpers are extracted verbatim (the script runs a
    # sweep on source, so it cannot be sourced) and driven against a REAL
    # held flock.  A timeout must skip both mutations by name: writing or
    # clearing unlocked is the interleaving the plan flock exists to stop.
    printf 'delta.gguf\n' > "$BENCH_RESUME_PLAN"
    local ready="$BATS_TEST_TMPDIR/bench-plan-lock-ready"
    setsid flock -x "$BENCH_RESUME_PLAN.lock" -c "touch '$ready'; sleep 30" &
    local holder=$!
    local i
    for i in $(seq 1 100); do [[ -e "$ready" ]] && break; sleep 0.05; done
    run bash -c '
        BENCH_RESUME_PLAN="$1"
        LLM_REGISTRY="$2"
        _bench_plan_lock_wait=0
        _bench_plan_content="delta.gguf"
        eval "$(awk "/^_bench_plan_write\(\)/,/^}/" "$3")"
        eval "$(awk "/^_bench_plan_clear\(\)/,/^}/" "$3")"
        _bench_plan_write zeta.gguf
        printf "content-after-write=[%s]\n" "$_bench_plan_content"
        _bench_plan_content="delta.gguf"
        _bench_plan_clear
    ' _ "$BENCH_RESUME_PLAN" "$BENCH_RESUME_REGISTRY" "$REPO_ROOT/bin/bench-rows.sh"
    local busy_rc="$status" busy_out="$output"
    kill -- "-$holder" 2>/dev/null
    [ "$busy_rc" -eq 0 ] || { echo "busy-lock helpers rc=$busy_rc: $busy_out"; return 1; }
    [[ "$busy_out" == *"skipping plan write (not writing unlocked)"* ]] \
        || { echo "plan write skip not named: $busy_out"; return 1; }
    [[ "$busy_out" == *"skipping plan clear (not clearing unlocked)"* ]] \
        || { echo "plan clear skip not named: $busy_out"; return 1; }
    [[ "$busy_out" == *"content-after-write=[]"* ]] \
        || { echo "skipped write still claims resumable content: $busy_out"; return 1; }
    # Neither mutation landed under the held lock.
    [ "$(cat "$BENCH_RESUME_PLAN")" = "delta.gguf" ]
    # The other direction, lock free: write lands, clear removes it.
    run bash -c '
        BENCH_RESUME_PLAN="$1"
        LLM_REGISTRY="$2"
        _bench_plan_lock_wait=0
        _bench_plan_content=""
        eval "$(awk "/^_bench_plan_write\(\)/,/^}/" "$3")"
        eval "$(awk "/^_bench_plan_clear\(\)/,/^}/" "$3")"
        _bench_plan_write zeta.gguf
        printf "plan=[%s]\n" "$(cat "$BENCH_RESUME_PLAN")"
        _bench_plan_clear
        [[ -e "$BENCH_RESUME_PLAN" ]] && printf "plan-kept\n" || printf "plan-cleared\n"
    ' _ "$BENCH_RESUME_PLAN" "$BENCH_RESUME_REGISTRY" "$REPO_ROOT/bin/bench-rows.sh"
    [ "$status" -eq 0 ] || { echo "free-lock helpers rc=$status: $output"; return 1; }
    [[ "$output" == *"plan=[zeta.gguf]"* && "$output" == *"plan-cleared"* ]] \
        || { echo "free-lock write/clear broken: $output"; return 1; }
}

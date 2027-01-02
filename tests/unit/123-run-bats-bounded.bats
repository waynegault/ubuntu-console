#!/usr/bin/env bats
# Module Version: 1
#   v1 (2027-01-02): tools/run-bats-bounded.sh is the recovery path the BATS-wedge card
#     (2affb8ce) depends on — a wedge now costs one FILE and names it, instead of hitting
#     the job cap and discarding every verdict after it. The runner had no test, so the
#     mitigation itself could not disagree: a bound that never fired, or one that killed
#     the file without naming it, would look exactly like a working one. These cases pin
#     the documented exit contract (0 pass / 1 failed / 2 wedged / 64 usage) and the two
#     properties the card needs: the wedged file is NAMED, and the files after it still run.

# setup — one sandbox per case, with a `bats` stand-in at the front of PATH so no case can
# start a real suite. The stand-in's behaviour is chosen by the FILE NAME it is given, so
# one invocation can mix a wedging file, a failing file and clean ones.
setup() {
    REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
    SANDBOX="$BATS_TEST_TMPDIR"
    mkdir -p "$SANDBOX/bin" "$SANDBOX/files"
    cat > "$SANDBOX/bin/bats" <<'STUB_BATS'
#!/usr/bin/env bash
f="${*: -1}"
case "$(basename "$f")" in
    *hang*) sleep 30 ;;
    *fail*) printf 'not ok 1 a case\n'; exit 1 ;;
    *)      printf 'ok 1 a case\n' ;;
esac
STUB_BATS
    chmod +x "$SANDBOX/bin/bats"
}

# make_files <name...> — empty .bats files the runner accepts (it skips a non-file path).
make_files() {
    local _name
    for _name in "$@"
    do
        : > "$SANDBOX/files/$_name"
    done
}

# bounded <per-file-seconds> <file...> — run the real runner against the stand-in bats.
bounded() {
    local _bound="$1"; shift
    local -a _paths=()
    local _name
    for _name in "$@"
    do
        _paths+=("$SANDBOX/files/$_name")
    done
    PATH="$SANDBOX/bin:$PATH" run "$REPO_ROOT/tools/run-bats-bounded.sh" \
        --per-file-seconds "$_bound" "${_paths[@]}"
}

@test "bounded: a wedged file is killed at the bound, named, and costs only itself" {
    # The whole point of the runner, and the card's repair 2. Catches BOTH failure modes:
    # a bound that never fires (the 57-minute freeze, which this case would sit in for 30s
    # and then fail on the elapsed check) and a kill that does not say which file wedged
    # (the red is then unattributable, which is what the job cap already did).
    make_files a-hang.bats b-pass.bats
    local _started=$SECONDS
    bounded 1 a-hang.bats b-pass.bats

    [ "$status" -eq 2 ] || { echo "expected rc 2 (a wedge): $output"; return 1; }
    local _elapsed=$(( SECONDS - _started ))
    [ "$_elapsed" -lt 15 ] || { echo "the bound did not fire: ${_elapsed}s against a 30s hang"; return 1; }
    [[ "$output" == *"WEDGED"*"a-hang.bats"* ]] || { echo "the wedged file was not named: $output"; return 1; }
    [[ "$output" == *"hit the 1s per-file bound"* ]] || { echo "the bound was not stated: $output"; return 1; }
    # The rest of the suite still runs — the property that makes a wedge survivable.
    [[ "$output" == *"# file ok"*"b-pass.bats"* ]] || { echo "the file after the wedge did not run: $output"; return 1; }
    [[ "$output" == *"0 failed, 1 wedged"* ]] || { echo "the summary miscounted: $output"; return 1; }
}

@test "bounded: a failing file is rc 1 and named, and is NOT reported as a wedge" {
    # Catches a runner that treats every non-zero file as a wedge, so a genuine test red
    # arrives labelled "WEDGED" and gets retried instead of fixed.
    make_files a-fail.bats
    bounded 5 a-fail.bats
    [ "$status" -eq 1 ] || { echo "expected rc 1 (a failure): $output"; return 1; }
    [[ "$output" == *"file FAILED"*"a-fail.bats"* ]] || { echo "the failing file was not named: $output"; return 1; }
    [[ "$output" != *"WEDGED"* ]] || { echo "a failure was reported as a wedge: $output"; return 1; }
    [[ "$output" == *"1 failed, 0 wedged"* ]] || { echo "the summary miscounted: $output"; return 1; }
}

@test "bounded: a clean run is rc 0 and names every file" {
    # Catches a runner that reports success without saying what it ran.
    make_files a-pass.bats b-pass.bats
    bounded 5 a-pass.bats b-pass.bats
    [ "$status" -eq 0 ] || { echo "expected rc 0: $output"; return 1; }
    [[ "$output" == *"a-pass.bats"* && "$output" == *"b-pass.bats"* ]] \
        || { echo "a file was not named: $output"; return 1; }
    [[ "$output" == *"0 failed, 0 wedged"* ]] || { echo "the summary miscounted: $output"; return 1; }
}

@test "bounded: no files is a usage error, not a silent pass" {
    # Catches an empty invocation reporting success — a suite that "passed" having run
    # nothing is the success-without-a-run shape this repo bans.
    PATH="$SANDBOX/bin:$PATH" run "$REPO_ROOT/tools/run-bats-bounded.sh" --per-file-seconds 1
    [ "$status" -eq 64 ] || { echo "expected rc 64 (EX_USAGE): $output"; return 1; }
    [[ "$output" == *"no test files given"* ]] || { echo "the reason was not stated: $output"; return 1; }
}

@test "bounded: a path that is not a file is skipped, never run" {
    # Catches a runner that hands a directory or a stale path to bats, where the failure
    # would be reported against the wrong subject.
    make_files a-pass.bats
    PATH="$SANDBOX/bin:$PATH" run "$REPO_ROOT/tools/run-bats-bounded.sh" \
        --per-file-seconds 5 "$SANDBOX/files/a-pass.bats" "$SANDBOX/files/absent.bats"
    [ "$status" -eq 0 ] || { echo "a missing path failed the run: $output"; return 1; }
    [[ "$output" != *"absent.bats"* ]] || { echo "a non-file path was run: $output"; return 1; }
}

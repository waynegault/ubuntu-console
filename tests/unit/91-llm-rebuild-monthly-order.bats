#!/usr/bin/env bats
# ==============================================================================
# Unit — the monthly llama.cpp rebuild: STEP ORDER, not just outcomes
# ==============================================================================
# WHY THIS FILE EXISTS.  The 2026-11-14 rebuild built fine and then lost both lanes.  Nothing was
# wrong with any single step: every step did its own job.  The defect was in the ORDER - the tree
# was moved aside while the lanes were still executing from it, so
#
#   * their /proc/PID/exe read .../build-cuda.prev-<commit>/bin/llama-server, which gpu-busy.sh
#     called foreign, and the watchdog stopped both lanes 22 s into the compile; and
#   * the unit's ExecStart names build-cuda/, which does not exist during a compile, so every
#     restart in that window failed with "CUDA build not executable" until the unit latched.
#
# A test that asserts each step RAN cannot see any of that.  These cases assert what each step was
# handed at the moment it ran, which is the only surface on which ordering is observable.
#
# The subject is the script ITSELF (jarvis's llm-rebuild-monthly.sh), driven through the seams
# added for it - LLAMA_ROOT, CONSOLE, STATE, LANES, SYSTEMCTL - with a fake systemctl and a fake
# llm-build.  Nothing here touches a real lane, a real card or the real checkout.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
# The subject is VENDORED into this repo (bin/llm-rebuild-monthly.sh) and jarvis's copy is a
# symlink to it, so this suite guards the script that actually runs.  While it lived only under
# ~/.openclaw the file skipped on every CI run, and a skip reads green in a CI log - the wrong
# guard for the defect it exists to catch.  LLM_REBUILD_SCRIPT overrides the path for a probe.
SUBJECT="${LLM_REBUILD_SCRIPT:-$REPO_ROOT/bin/llm-rebuild-monthly.sh}"

setup() {
    # llm-build ends by building the Xe tree, switched by the profile; on an Xe box that
    # would move the LIVE build-opencl aside for a case that is testing the rebuild order.
    export LLAMA_OPENCL_ENABLE=0
    export LLAMA_OPENCL_DIR="$BATS_TEST_TMPDIR/opencl-tree-not-real"
    # The serving tree is derived from LLAMA_BUILD_DIR (host profile, exported by
    # an interactive shell on the ASUS as ~/llama.cpp/build-cuda).  Inherited, it
    # points every sandbox run at the REAL tree while LLAMA_ROOT points at the
    # fixture — measured 2026-12-19 on the ASUS: 4 cases failed (move never
    # observed, latched/kept/profile runs nonzero) and the fixture tree was
    # never the one moved.  Clear both seams; the BUILD_DIR case sets its own.
    unset BUILD_DIR LLAMA_BUILD_DIR
    # NOT a skip: a missing subject in CI would mean the vendored copy is gone, which is a defect
    # in this repo, not an environment fact to wave through.
    [[ -r "$SUBJECT" ]] || { echo "the monthly rebuild subject is missing: $SUBJECT" >&2; return 1; }

    SANDBOX="$BATS_TEST_TMPDIR/sb"
    mkdir -p "$SANDBOX/bin" "$SANDBOX/llama/build-cuda/bin" "$SANDBOX/state"
    # A tree that looks like a serving tree: the script refuses to run without a binary to move.
    printf '#!/usr/bin/env bash\nprintf "version: test (build 1, commit %s)\\n" "$STUB_COMMIT"\n' \
        > "$SANDBOX/llama/build-cuda/bin/llama-server"
    chmod +x "$SANDBOX/llama/build-cuda/bin/llama-server"
    # A git checkout the script can date: no remote work needed, everything is "already current".
    git -C "$SANDBOX/llama" init -q
    git -C "$SANDBOX/llama" -c user.email=t@example.com -c user.name=t \
        commit -q --allow-empty -m fixture
    STUB_COMMIT="$(git -C "$SANDBOX/llama" rev-parse --short HEAD)"
    export STUB_COMMIT

    # The ORDER LOG.  Every fake appends one line as it is called, so the test reads the sequence
    # the script actually drove rather than what it reported afterwards.
    ORDER="$BATS_TEST_TMPDIR/order.log"
    : > "$ORDER"
    export ORDER

    # A fake systemctl.  Records the verb and the units, and answers the queries the script makes.
    cat > "$SANDBOX/bin/systemctl" <<'SC'
#!/usr/bin/env bash
verb=""; args=()
for a in "$@"; do
    case "$a" in
        --user|-p|--value) ;;
        *)
            if [ -z "$verb" ]; then verb="$a"; else args+=("$a"); fi
            ;;
    esac
done
printf 'systemctl %s %s\n' "$verb" "${args[*]}" >> "$ORDER"
case "$verb" in
    cat) exit "${STUB_UNIT_MISSING:-0}" ;;
    show) printf '%s\n' "${STUB_MAINPID:-4242}"; exit 0 ;;
    *) exit 0 ;;
esac
SC
    chmod +x "$SANDBOX/bin/systemctl"

    # A fake heavy-job: this suite is about ordering, and a real lock would couple it to the box.
    cat > "$SANDBOX/bin/heavy-job" <<'HJ'
#!/usr/bin/env bash
printf 'heavy-job %s\n' "$*" >> "$ORDER"
case "${1:-}" in
    --status) printf 'heavy-job: free\n' ;;
esac
exit 0
HJ
    chmod +x "$SANDBOX/bin/heavy-job"

    # The subject's quiet gate refuses when a CI runner worker is active, and under CI the worker
    # running THIS JOB is that process - so every case SKIPped with "1 CI runner worker(s) active"
    # and the suite could never pass on a runner (measured 2026-11-14, CI cases 1222-1225, 1228).
    #
    # A PATH stub cannot fix it: the subject SETS its own PATH (line 50, "PATH is SET, not
    # inherited"), so nothing in $SANDBOX/bin is ever consulted for `pgrep`.  An EXPORTED BASH
    # FUNCTION is inherited by the child `bash "$SUBJECT"` and takes precedence over any PATH
    # lookup, which is the only seam available without editing another lane's script.
    # `-c` prints 0 and exits 1 when nothing matches, which is the shape the subject reads.
    pgrep() { printf '0\n'; return 1; }
    export -f pgrep

    # A CONSOLE whose env.sh defines llm-build as a fake that records WHEN it ran and what the
    # tree looked like at that moment - that pairing is what the ordering cases assert.
    # heavy-job is copied from $SANDBOX/bin: the script resolves it through "$CONSOLE/bin", so a
    # fake on PATH is never consulted (a mistake this harness made once and the first case caught).
    mkdir -p "$SANDBOX/console/bin"
    cp "$SANDBOX/bin/heavy-job" "$SANDBOX/console/bin/heavy-job"
    chmod +x "$SANDBOX/console/bin/heavy-job"
    # The built binary as its own FILE: a stub that reads the commit when it RUNS.  Generating it
    # inline in the env.sh heredoc baked the commit in at fixture-creation time, which made the
    # script's own "binary does not report" check fail for a reason unrelated to the property
    # under test (measured while adding the latched-unit case).
    cat > "$SANDBOX/bin/built-llama-server" <<'BIN'
#!/usr/bin/env bash
printf 'version: test (build 2, commit %s)\n' "$(git -C "$STUB_ROOT" rev-parse --short HEAD)"
BIN
    chmod +x "$SANDBOX/bin/built-llama-server"
    export STUB_ROOT="$SANDBOX/llama"
    cat > "$SANDBOX/console/env.sh" <<ENVS
llm-build() {
    printf 'llm-build tree-exists=%s\n' "\$([ -d $SANDBOX/llama/build-cuda ] && echo yes || echo no)" >> "$ORDER"
    mkdir -p "$SANDBOX/llama/build-cuda/bin"
    cp "$SANDBOX/bin/built-llama-server" "$SANDBOX/llama/build-cuda/bin/llama-server"
    return "\${STUB_BUILD_RC:-0}"
}
ENVS

    # A curl that answers health without a network: 200 only when the lane's tree has a binary,
    # which is how the suite models "the tree was there when the lane answered".
    #
    # EXPORTED, not a file in $SANDBOX/bin: the subject sets its own PATH, so a PATH stub is never
    # reached - the file stub that used to sit here was dead code.  Measured 2026-11-14: none of
    # the seven cases reaches health_ok at all (0 calls with a probe in this function), because
    # each exits before the post-restart wait.  Kept as a guard rather than deleted: that wait is
    # a 240 x 5 s loop, so a future case that does reach it must not be able to poll the REAL
    # lanes on 18087/18080 for twenty minutes.
    curl() {
        local a
        for a in "$@"; do
            case "$a" in
                http*) printf 'curl %s\n' "$a" >> "$ORDER"; printf '%s' "${STUB_HEALTH:-200}"; return 0 ;;
            esac
        done
        printf '000'
        return 0
    }
    export -f curl
    export STUB_HEALTH="${STUB_HEALTH:-200}"

    export PATH="$SANDBOX/bin:$PATH"
    export SYSTEMCTL="$SANDBOX/bin/systemctl"
}

teardown() {
    [[ -n "${SANDBOX:-}" ]] && rm -rf "$SANDBOX"
}

# _run — drive the real script against the sandbox.  Every path is a seam the script honours.
_run() {
    run env \
        LLAMA_ROOT="$SANDBOX/llama" \
        CONSOLE="$SANDBOX/console" \
        STATE="$SANDBOX/state" \
        LANES="lane-a.service lane-b.service" \
        SYSTEMCTL="$SANDBOX/bin/systemctl" \
        CHAT_PORT=18087 EMBED_PORT=18080 \
        STUB_BUILD_RC="${STUB_BUILD_RC:-0}" \
        bash "$SUBJECT" "$@"
}

# _order_grep — positive assertion helper.  Never `! grep`: errexit is suppressed for negated
# commands, so a `!` assertion can never fail the case (a defect this repo has hit before).
_order_grep() {
    grep -c -- "$1" "$ORDER" | grep -qv '^0$'
}

@test "the lanes are STOPPED before the tree is moved aside (the 2026-11-14 defect)" {
    # Catches: moving build-cuda -> build-cuda.prev-<commit> while both lanes still execute from it.
    # The proof is positional: the stop must appear before the move, and the move is observable as
    # the moment the serving tree path no longer exists.
    _run
    local stop_line move_line
    stop_line=$(grep -n 'systemctl stop' "$ORDER" | head -1 | cut -d: -f1)
    move_line=$(grep -n 'llm-build tree-exists=no' "$ORDER" | head -1 | cut -d: -f1)
    [[ -n "$stop_line" ]]
    [[ -n "$move_line" ]]
    [[ "$stop_line" -lt "$move_line" ]]
}

@test "the lanes are stopped, and the units named, before llm-build is invoked" {
    # The unit names are what a typo would break, and a typo here silently restarts nothing while
    # /health still answers from the process that was already up.  Both names must be in the stop.
    _run
    local stop
    stop=$(grep -m1 'systemctl stop' "$ORDER")
    [[ "$stop" == *lane-a.service* ]]
    [[ "$stop" == *lane-b.service* ]]
}

@test "a FAILED stop refuses the build rather than moving the tree (fail closed)" {
    # Catches: ignoring the stop's status and moving the tree anyway - which is the original bug
    # with an extra step.  The fake must answer cat/show like a healthy unit and fail ONLY stop,
    # or the script exits at its earlier lane-resolution check and this case passes for the wrong
    # reason (it did, until the message assertion below forced the paths apart).
    cat > "$SANDBOX/bin/systemctl-stop-fails" <<'SF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$ORDER"
case "$*" in
    *" stop"*) exit 1 ;;
    *" cat "*|*" show "*) exit 0 ;;
    *) exit 0 ;;
esac
SF
    chmod +x "$SANDBOX/bin/systemctl-stop-fails"
    run env LLAMA_ROOT="$SANDBOX/llama" CONSOLE="$SANDBOX/console" STATE="$SANDBOX/state" \
        LANES="lane-a.service" SYSTEMCTL="$SANDBOX/bin/systemctl-stop-fails" \
        bash "$SUBJECT"
    [[ "$status" -ne 0 ]]
    # The stop was actually attempted, the tree is still the serving tree, and the build never ran.
    _order_grep "stop lane-a.service"
    [[ -d "$SANDBOX/llama/build-cuda" ]]
    [[ "$(grep -c 'llm-build' "$ORDER")" -eq 0 ]]
    grep -q 'refusing to move the tree' "$SANDBOX/state/rebuild.log"
}

@test "a LATCHED unit is reset before the SUCCESS restart, so a good build is not rolled back" {
    # Catches the 2026-11-14 21:16:27 shape exactly: the build produced 384 at a956a852c, then
    # `restart` returned 1 with "Start request repeated too quickly" - a latch restart does not
    # clear - and the script restored the OLD binary, discarding a good build over unit
    # bookkeeping.  The fake systemctl here REFUSES restart while it holds a latch, and only
    # reset-failed clears that latch, so the case passes only if reset comes first.
    cat > "$SANDBOX/bin/systemctl-latched" <<'SL'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$ORDER"
latch="${ORDER}.latch"
case "$*" in
    *" reset-failed "*) rm -f "$latch"; exit 0 ;;
    *" restart "*)
        if [ -f "$latch" ]; then
            printf 'Start request repeated too quickly.\n' >&2
            exit 1
        fi
        exit 0
        ;;
    *" show "*)
        # A restarted lane is a NEW process: hand back a different MainPID from here on, so the
        # script's own "did this lane actually restart" check is satisfied by the restart rather
        # than failing the case for a reason unrelated to the latch.
        n=$(( $(cat "${ORDER}.pid" 2>/dev/null || echo 1000) + 1 ))
        printf '%s\n' "$n" > "${ORDER}.pid"
        printf '%s\n' "$n"
        exit 0
        ;;
    *" stop "*|*" cat "*) exit 0 ;;
    *) exit 0 ;;
esac
SL
    chmod +x "$SANDBOX/bin/systemctl-latched"
    # Seed the latch as a pre-run state: the lane was already latched before the rebuild began.
    : > "$ORDER.latch"
    run env LLAMA_ROOT="$SANDBOX/llama" CONSOLE="$SANDBOX/console" STATE="$SANDBOX/state" \
        LANES="lane-a.service" SYSTEMCTL="$SANDBOX/bin/systemctl-latched" \
        bash "$SUBJECT"
    [[ "$status" -eq 0 ]]
    # The build must still be the one serving: no rollback was taken.  A positive count, not
    # `! grep` - errexit is suppressed for a negated command, so the negated form cannot fail here.
    [[ "$(grep -c 'RESTORING' "$SANDBOX/state/rebuild.log")" -eq 0 ]]
    _order_grep 'reset-failed'
    [[ ! -f "$ORDER.latch" ]]
}

@test "a failed deploy KEEPS the built tree instead of deleting it (2026-11-14)" {
    # Catches: restore() removing the tree it is replacing.  Measured 21:16:27 - a good build of
    # a956a852c was destroyed because a latched unit would not restart, so the next run recompiled
    # from nothing and the binary could not be inspected.
    STUB_BUILD_RC=1 _run
    [[ "$status" -ne 0 ]]
    local kept
    kept=$(ls -d "$SANDBOX"/llama/build-cuda.failed-* 2>/dev/null | head -1)
    [[ -n "$kept" ]]
    [[ -x "$kept/bin/llama-server" ]]
    [[ -x "$SANDBOX/llama/build-cuda/bin/llama-server" ]]
}

@test "a FAILED build restores the tree and clears a latched unit before restarting" {
    # Catches: restore() calling `restart` on a unit that latched "start request repeated too
    # quickly" - which is not cleared by restart, so the rollback reports done over a dead lane
    # (measured 2026-11-14: the rollback's own restart failed for exactly this reason).
    STUB_BUILD_RC=1 _run
    [[ "$status" -ne 0 ]]
    local reset_line restart_line
    reset_line=$(grep -n 'systemctl reset-failed' "$ORDER" | head -1 | cut -d: -f1)
    restart_line=$(grep -n 'systemctl restart' "$ORDER" | tail -1 | cut -d: -f1)
    [[ -n "$reset_line" ]]
    [[ -n "$restart_line" ]]
    [[ "$reset_line" -lt "$restart_line" ]]
    [[ -d "$SANDBOX/llama/build-cuda" ]]
}

@test "a lane unit that does not resolve refuses BEFORE the tree is touched" {
    # Catches: a bad LANES name failing after the move, with the tree already gone.
    run env LLAMA_ROOT="$SANDBOX/llama" CONSOLE="$SANDBOX/console" STATE="$SANDBOX/state" \
        LANES="typo.service" SYSTEMCTL="$SANDBOX/bin/systemctl" STUB_UNIT_MISSING=1 \
        bash "$SUBJECT"
    [[ "$status" -ne 0 ]]
    [[ -d "$SANDBOX/llama/build-cuda" ]]
    grep -q 'lane unit does not exist' "$SANDBOX/state/rebuild.log"
}

@test "a BUSY box SKIPs without moving anything (the quiet gate)" {
    # The monthly timer must not fight a bench: a busy SKIP is a logged no-op, and the tree must be
    # exactly where it was.
    printf '#!/usr/bin/env bash\nprintf "heavy-job BUSY\\n" >> "$ORDER"\nprintf "heavy-job: BUSY — pid=1 bench\\n"\nexit 0\n' \
        > "$SANDBOX/bin/heavy-job-busy"
    chmod +x "$SANDBOX/bin/heavy-job-busy"
    cp "$SANDBOX/bin/heavy-job-busy" "$SANDBOX/console/bin/heavy-job"
    _run
    [[ "$status" -eq 0 ]]
    [[ -d "$SANDBOX/llama/build-cuda" ]]
    grep -q 'SKIP: box busy' "$SANDBOX/state/rebuild.log"
}

@test "a DRY RUN plans and moves nothing (the timer's rehearsal)" {
    _run --dry-run
    [[ "$status" -eq 0 ]]
    [[ -d "$SANDBOX/llama/build-cuda" ]]
    # Positive counts, not `! grep`: errexit is suppressed for a negated command, so the negated
    # form of either assertion below could never fail this case.
    [[ "$(grep -c 'llm-build' "$ORDER")" -eq 0 ]]
    grep -q 'PLAN: rebuild from' "$SANDBOX/state/rebuild.log"
}

@test "LANES and the health ports come from the host profile, not literals" {
    # Catches the 2026-12-09 shape: the constants named llama-cuda-qwen3coder-30b-chat.service
    # and :18087 after the ASUS primary lane had moved to Qwen4-35B on :18091 (12de1ef3).  The
    # run then restarted a lane that no longer serves and health-checked a port nothing listens
    # on — and reported OK, because the lane it did restart answered.
    #
    # The stub is a PROFILE, not an expectation: the assertions below are the conf vocabulary
    # (TAC_HOST_PRIMARY_LANE, LLM_SERVICE_PORT, the `unit|port` table), so a change to how the
    # script DERIVES them fails here rather than in the monthly unit on a live box.
    mkdir -p "$SANDBOX/console/tools"
    cat > "$SANDBOX/console/tools/host-profile.sh" <<'PROFILE'
tac_host_profile_apply() {
    TAC_HOST_PRIMARY_LANE="fixture-chat.service"
    LLM_SERVICE_PORT="19999"
    LLAMA_LANE_SPECS="fixture-chat.service|19999
fixture-embed.service|19998
fixture-measure.service|19997"
}
PROFILE
    # A success restart is one whose MainPID MOVES.  The shared fake answers 4242 both times, so
    # the script (rightly) calls that a dead lane and rolls back; this fake bumps the pid on
    # restart, which is what lets the case reach the health wait at all.
    cat > "$SANDBOX/bin/systemctl-pid-moves" <<'SP'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$ORDER"
pidf="${ORDER}.pid"
case "$*" in
    *" restart "*) printf '2000\n' > "$pidf"; exit 0 ;;
    *" show "*) cat "$pidf" 2>/dev/null || printf '1000\n'; exit 0 ;;
    *) exit 0 ;;
esac
SP
    chmod +x "$SANDBOX/bin/systemctl-pid-moves"
    run env LLAMA_ROOT="$SANDBOX/llama" CONSOLE="$SANDBOX/console" STATE="$SANDBOX/state" \
        TAC_HOST_PROFILE_LIB="$SANDBOX/console/tools/host-profile.sh" \
        TAC_HOST_PRIMARY_LANE= LLM_SERVICE_PORT= LLAMA_LANE_SPECS= \
        SYSTEMCTL="$SANDBOX/bin/systemctl-pid-moves" \
        bash "$SUBJECT"
    [[ "$status" -eq 0 ]]
    local stop
    # This fake logs `systemctl --user stop …`, so match the units, not the verb's position.
    stop=$(grep -m1 'stop .*fixture-chat.service' "$ORDER")
    [[ -n "$stop" ]]
    [[ "$stop" == *fixture-embed.service* ]]
    # The measure lane is in the same table and is NOT one this script may reload.
    [[ "$stop" != *fixture-measure.service* ]]
    [[ "$(grep -c 'qwen3coder' "$ORDER")" -eq 0 ]]
    # ...and the health checks ask the profile's ports, not 18087/18080.
    grep -q 'curl http://127.0.0.1:19999/health' "$ORDER"
    grep -q 'curl http://127.0.0.1:19998/health' "$ORDER"
}

@test "no profile and no LANES refuses by name instead of running over an empty list" {
    # An empty lane list still reaches the SUCCESS restart (nothing to restart) and the health
    # wait answers from whatever was already up, which is the green-over-a-dead-lane shape this
    # suite exists to prevent.  A missing profile file is the bare-checkout case.
    #
    # The three profile facts are CLEARED: an interactive shell exports them, so a case that
    # inherits them tests this machine's lanes, not the derivation (measured 2026-11-18 on the
    # port resolver, same shape).
    run env LLAMA_ROOT="$SANDBOX/llama" CONSOLE="$SANDBOX/console" STATE="$SANDBOX/state" \
        TAC_HOST_PROFILE_LIB="$SANDBOX/console/tools/nonexistent.sh" \
        TAC_HOST_PRIMARY_LANE= LLM_SERVICE_PORT= LLAMA_LANE_SPECS= \
        SYSTEMCTL="$SANDBOX/bin/systemctl" \
        bash "$SUBJECT"
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"no serving lane"* ]]
    [[ "$output" == *"LANES is unset"* ]]
    # It refused BEFORE touching anything: no systemctl call and no log line written.
    [[ ! -s "$ORDER" ]]
    [[ ! -f "$SANDBOX/state/rebuild.log" ]]
}

@test "rebuild: the serving tree comes from BUILD_DIR, not a build-cuda literal" {
    # Catches: a Dell run (tree build/) moving/checking build-cuda, which that
    # box does not serve from.  Dry-run proves the binary check reads BUILD_DIR.
    mkdir -p "$SANDBOX/llama/build/bin"
    cp "$SANDBOX/llama/build-cuda/bin/llama-server" "$SANDBOX/llama/build/bin/llama-server"
    rm -rf "$SANDBOX/llama/build-cuda"
    BUILD_DIR="$SANDBOX/llama/build" _run --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"PLAN:"* ]]
}

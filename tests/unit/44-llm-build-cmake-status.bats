#!/usr/bin/env bats
# ==============================================================================
# Unit — llm-build reads CMake's status, not `tail`'s (card 50ab5c38)
# ==============================================================================
# `llm-build` (scripts/11e-llm-model.sh) runs both CMake steps through
# `... 2>&1 | tail -5`.  With no pipefail set (the profile deliberately does not
# set it — scripts/04-aliases.sh's openclaw wrapper relies on that), a pipeline's
# status is its LAST command's, i.e. tail's 0.  So:
#
#   * the configure step's `|| { error; return 1; }` never fired, and
#   * the build step's `local rc=$?` read 0,
#
# and a failed cmake fell through to the "Done" report.  Worse, with a binary
# already on disk from a previous build, the function then returned SUCCESS having
# produced nothing new — a stale binary presented as a fresh build.
#
# These cases stub `cmake` and give the function a stale executable at
# $LLAMA_ROOT/build/bin/llama-server.  The fix reads `${PIPESTATUS[0]}` (the repo
# idiom, scripts/04-aliases.sh); pre-fix, both "must fail" cases below report rc 0
# and "Done" — falsified 2026-10-02 against the pre-fix module.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

# Source the module set llm-build's output helpers come from.  Nothing here runs
# at source time (13-init, the one module with side effects, is deliberately not
# loaded).
_load_modules() {
    source "$REPO_ROOT/scripts/01-constants.sh"
    source "$REPO_ROOT/scripts/03-design-tokens.sh"
    source "$REPO_ROOT/scripts/05-ui-engine.sh"
    source "$REPO_ROOT/scripts/11e-llm-model.sh"
}

setup() {
    _load_modules
    # 01-constants sources this box's host profile, which exports an ABSOLUTE
    # LLAMA_BUILD_DIR/LLAMA_CUDA_ARCH.  The fixture must drive those instead, or every
    # case targets the real serving tree (measured: build-cuda/ was configured into a case
    # whose LLAMA_ROOT was a temp dir; llm-build now refuses that mismatch outright).
    # LLAMA_SRC is the same hazard from the source side: the arm64 profile names the real
    # checkout, so leaving it set would have every case pull and compile THAT.
    unset LLAMA_BUILD_DIR LLAMA_CUDA_ARCH LLAMA_SRC
    # The OpenCL lane is the same hazard, newly wired (2026-11-18): llm-build now ends by
    # building the Xe tree, switched by the host profile.  On the XPS that switch is ON and
    # points at the REAL build-opencl, so a build case that did not override it moved the
    # served tree aside and left its cmake double's 12K tree at the path - measured twice,
    # ~9 minutes after two pushes, when this box's CI ran the suite.  Off here, and pointed
    # at a path no case can serve from.
    export LLAMA_OPENCL_ENABLE=0
    export LLAMA_OPENCL_DIR="$BATS_TEST_TMPDIR/opencl-tree-not-real"
    # The quiet gate (v85) counts Runner.Worker processes.  These cases run ON a CI runner or
    # beside one, so without this every build case would refuse for a reason it is not testing;
    # the two CI cases below unset/set it explicitly.
    export LLAMA_BUILD_ALLOW_CI=1
    LLAMA_ROOT="$(mktemp -d)"
    mkdir -p "$LLAMA_ROOT/build/bin"
    # A STALE binary: this is what the pre-fix path reports as "built".  It also DATES the tree -
    # the fresh-tree rule reads the commit a tree's binary reports - so a case that wants a current
    # tree writes that commit to $LLAMA_ROOT/.stub-commit.  No file means "cannot date this tree",
    # which the rule must treat as stale.
    cat > "$LLAMA_ROOT/build/bin/llama-server" <<BIN
#!/usr/bin/env bash
if [ -r "$LLAMA_ROOT/.stub-commit" ]; then
    printf 'version: 0.0.0-dev (build 1, commit %s)\n' "\$(cat "$LLAMA_ROOT/.stub-commit")"
fi
exit 0
BIN
    chmod +x "$LLAMA_ROOT/build/bin/llama-server"
    export LLAMA_ROOT
    # llm-build now runs every cmake step under bin/heavy-job, which EXECs the command:
    # a shell function would not be inherited by that child, so cmake is a script on PATH.
    # It records its arguments (CMAKE_LOG) and whether the heavy-job lock was held at that
    # moment (CMAKE_LOCK_LOG) - "stays quiet" is the property, not "started".
    MOCK_BIN_DIR="$BATS_TEST_TMPDIR/mockbin"
    mkdir -p "$MOCK_BIN_DIR"
    # The card probe (v110) is a stub script so a case can present any verdict shape; the default
    # is FREE because these cases are about the build flow, not the card.  A case that wants BUSY
    # writes the JSON it would answer to $BATS_TEST_TMPDIR/gpu-busy.json.
    # TACTICAL_REPO_ROOT is a HARD-ASSIGNED constant that other tools resolve through
    # (`$TACTICAL_REPO_ROOT/bin/heavy-job`), so it cannot simply point at the mock dir: that
    # would repoint heavy-job too and the first build step would fail.  The stub is therefore
    # staged in a MIRROR of the root - bin/gpu-busy.sh is the stub, bin/heavy-job is linked.
    MOCK_ROOT="$BATS_TEST_TMPDIR/mockroot"
    mkdir -p "$MOCK_ROOT/bin" "$MOCK_ROOT/tools"
    ln -sf "$REPO_ROOT/bin/heavy-job" "$MOCK_ROOT/bin/heavy-job"
    # 01-constants.sh sources "$TACTICAL_REPO_ROOT/tools/host-profile.sh", so the mirror needs it
    # or the loader aborts and every case in the file fails.
    ln -sf "$REPO_ROOT/tools/host-profile.sh" "$MOCK_ROOT/tools/host-profile.sh"
    cat > "$MOCK_ROOT/bin/gpu-busy.sh" <<'GPU_STUB'
#!/usr/bin/env bash
# The probe as a double, written whole rather than sourcing the real one: bin/gpu-busy.sh runs its
# verdict at the BOTTOM of the file with `exit`, so sourcing it exits the caller before any
# override can apply (measured while building this case).  The double keeps the real probe's
# `--json` shape - busy/reasons/arm/checked - so the interface under test is unchanged.
if [[ -r "${GPU_BUSY_JSON:-}" ]]; then
    cat "$GPU_BUSY_JSON"
    case "$(cat "$GPU_BUSY_JSON")" in
        *'"busy":true'*) exit 1 ;;
        *) exit 0 ;;
    esac
fi
printf '%s\n' '{"busy":false,"reasons":[],"arm":"none","checked":[]}'
exit 0
GPU_STUB
    chmod +x "$MOCK_ROOT/bin/gpu-busy.sh"
    export GPU_BUSY_REAL="$REPO_ROOT/bin/gpu-busy.sh"
    export TACTICAL_REPO_ROOT="$MOCK_ROOT"
    cat > "$MOCK_BIN_DIR/cmake" <<'CMAKE_STUB'
#!/usr/bin/env bash
[[ -z "${CMAKE_LOG:-}" ]] || printf '%s\n' "$*" >> "$CMAKE_LOG"
if [[ -n "${CMAKE_LOCK_LOG:-}" && -n "${HEAVY_JOB_LOCK:-}" ]]; then
    if flock -n "$HEAVY_JOB_LOCK" -c true 2>/dev/null; then
        echo "no-lock" >> "$CMAKE_LOCK_LOG"
    else
        echo "locked" >> "$CMAKE_LOCK_LOG"
    fi
fi
case "${1:-}" in
    -B) exit "${STUB_CONFIGURE_RC:-0}" ;;
    --build)
        # A real build PRODUCES the target, and llm-build verifies the binary afterwards.  The
        # fresh-tree cases move the old tree away, so a stub that only logs would leave nothing
        # for the verification step and fail a correct build.
        dir="${2:-}"
        shift 2
        target=""
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --target) target="${2:-}"; shift 2 ;;
                *) shift ;;
            esac
        done
        rc="${STUB_BUILD_RC:-0}"
        if [[ "$rc" -eq 0 && -n "$dir" && -n "$target" ]]; then
            mkdir -p "$dir/bin"
            printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/bin/$target"
            chmod +x "$dir/bin/$target"
        fi
        exit "$rc"
        ;;
    *) exit 0 ;;
esac
CMAKE_STUB
    chmod +x "$MOCK_BIN_DIR/cmake"
    # nvidia-smi IS STUBBED, and this is the fix for a real CI red (2026-11-16).
    #
    # llm-build reads the card's compute capability from `nvidia-smi --query-gpu=compute_cap`
    # and REFUSES to guess when that is unreadable (scripts/11e-llm-model.sh:6403-6421).  The
    # fixture unset LLAMA_CUDA_ARCH and left nvidia-smi to the host, so every case in this file
    # depended on the LIVE DRIVER.  Measured 2026-11-16: the driver on this box was wedged
    # (NVML init rc=9, 54 /dev/dxg failures in 30 min, gpu-passthrough-check state=unavailable),
    # so all 10 cases failed with "compute capability unreadable and LLAMA_CUDA_ARCH unset" —
    # a red about the GPU, reported as a red about CMake status handling.  The suite is about
    # the build FLOW, so the card is now a fixture input like cmake is.
    #
    # 12.1 is the real card's capability (Blackwell GB10), so the arch path exercised is the
    # one production takes; a case that wants the unreadable-card refusal overrides the stub.
    cat > "$MOCK_BIN_DIR/nvidia-smi" <<'SMI_STUB'
#!/usr/bin/env bash
case "$*" in
    *--query-gpu=compute_cap*) printf '%s\n' "${STUB_COMPUTE_CAP:-12.1}" ;;
    *--query-compute-apps=pid*) exit 0 ;;
    *--query-gpu=utilization.gpu*) printf '0\n' ;;
    *--query-gpu=memory.used*)   printf '0\n' ;;
    *) exit 0 ;;
esac
exit 0
SMI_STUB
    chmod +x "$MOCK_BIN_DIR/nvidia-smi"
    export PATH="$MOCK_BIN_DIR:$PATH"
    # Exported, because the cmake stub is a child process now (it used to be a shell
    # function).  A case may reassign it; an exported name stays exported.
    export CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    # The box's real lock is /tmp/heavy-job.lock; these cases must never touch it, so the
    # suite points heavy-job at its own file and starts from "not already inside a job".
    export HEAVY_JOB_LOCK="$BATS_TEST_TMPDIR/heavy-job.lock"
    : > "$HEAVY_JOB_LOCK"
    unset HEAVY_JOB_HELD
}

teardown() {
    rm -rf "$LLAMA_ROOT"
}

# _run_build — run llm-build and print "<rc>\n<combined output>".  The command
# substitution confines llm-build's own `cd "$LLAMA_ROOT"` to a subshell so the
# test's cwd is untouched; `|| rc=$?` keeps it errexit-safe.
_run_build() {
    local out rc=0
    out="$(llm-build "$@" 2>&1)" || rc=$?
    printf '%s\n%s\n' "$rc" "$out"
}

# ── __llm_build_opencl: the Xe lane is a SECOND build, switched by the profile ──
# The function is called at the end of a CUDA build, so these cases drive it directly
# with a stub cmake that records argv and a stub heavy_job that just runs the command.

# _ocl_harness — a stub cmake + heavy_job in a temp bin, and a root/dir for the call.
_ocl_harness() {
    OCL_BIN="$BATS_TEST_TMPDIR/ocl-bin"
    OCL_ROOT="$BATS_TEST_TMPDIR/ocl-root"
    OCL_DIR="$BATS_TEST_TMPDIR/ocl-root/build-opencl"
    OCL_ARGV="$BATS_TEST_TMPDIR/ocl-argv.log"
    mkdir -p "$OCL_BIN" "$OCL_ROOT"
    : > "$OCL_ARGV"
    # Hermetic libOpenCL: __llm_build_opencl refuses before cmake when no
    # libOpenCL.so.1 is found via ldconfig, which is host-dependent (absent on
    # the aarch64 CI box, present on x86_64) — these cases test the build
    # flow, not the host loader cache, so pin a stub library that exists.
    : > "$OCL_BIN/libOpenCL.so.1"
    export LLAMA_OPENCL_LIBRARY="$OCL_BIN/libOpenCL.so.1"
    # cmake: record every call; materialise the binary when asked to build it.
    cat > "$OCL_BIN/cmake" <<EOF
#!/bin/sh
printf '%s\\n' "\$*" >> "$OCL_ARGV"
for a in "\$@"; do
    if [ "\$a" = "--build" ]; then
        mkdir -p "\$2/bin" && : > "\$2/bin/llama-server" && chmod +x "\$2/bin/llama-server"
    fi
done
exit "\${OCL_CMAKE_RC:-0}"
EOF
    # heavy_job: swallow `--timeout N` and run the rest.
    cat > "$OCL_BIN/heavy_job" <<'EOF'
#!/bin/sh
[ "$1" = "--timeout" ] && shift 2
exec "$@"
EOF
    chmod +x "$OCL_BIN/cmake" "$OCL_BIN/heavy_job"
}

@test "llm-build fixture: the OpenCL lane is off and pointed away from the real tree" {
    # Catches the fixture losing control of the lane again: with the switch ON (this box's real
    # profile on the XPS) every plain llm-build case would move the LIVE build-opencl aside.
    [ "${LLAMA_OPENCL_ENABLE}" = "0" ]
    [[ "${LLAMA_OPENCL_DIR}" == "$BATS_TEST_TMPDIR/"* ]]
}

@test "OpenCL: a CUDA-only box issues no cmake call at all" {
    # Catches the switch being decorative: this box's profile declares ENABLE=0, and a
    # build here must not configure or compile an OpenCL tree.
    _ocl_harness
    run env -u LLAMA_OPENCL_ENABLE -u LLAMA_OPENCL_DIR PATH="$OCL_BIN:$PATH" \
        bash -c 'source "$1"; __llm_build_opencl "$2" 2 60 "$3" false' _ \
        "$REPO_ROOT/scripts/11e-llm-model.sh" "$OCL_ROOT" "$OCL_BIN/heavy_job"
    [ "$status" -eq 0 ]
    [ ! -s "$OCL_ARGV" ]
}

@test "OpenCL: an enabled box configures with CUDA off and the profile's target" {
    # Catches a build that carries the CUDA flags over: -DGGML_CUDA=ON in an OpenCL tree
    # means the Xe lanes get a tree built for the wrong backend.
    _ocl_harness
    run env LLAMA_OPENCL_ENABLE=1 LLAMA_OPENCL_DIR="$OCL_DIR" LLAMA_OPENCL_ADRENO=0 \
        LLAMA_OPENCL_TARGET=300 PATH="$OCL_BIN:$PATH" \
        bash -c 'source "$1"; __llm_build_opencl "$2" 2 60 "$3" false; echo "rc=$?"' _ \
        "$REPO_ROOT/scripts/11e-llm-model.sh" "$OCL_ROOT" "$OCL_BIN/heavy_job"
    [ "$status" -eq 0 ]
    [[ "$output" == *"rc=0"* ]]
    local _configure
    _configure="$(head -1 "$OCL_ARGV")"
    [[ "$_configure" == *"-DGGML_OPENCL=ON"* ]]
    [[ "$_configure" == *"-DGGML_CUDA=OFF"* ]]
    [[ "$_configure" == *"-DGGML_OPENCL_TARGET_VERSION=300"* ]]
    [[ "$_configure" == *"-DGGML_OPENCL_USE_ADRENO_KERNELS=OFF"* ]]
    [[ "$_configure" == *"-B $OCL_DIR"* ]]
    # -S: without it cmake takes the CALLER's cwd as the source.  Measured 2026-11-18 on the
    # first real run, called from the console repo: it configured "…/ubuntu-console" and died
    # on a missing CMakeLists.txt.  The stub never checked, so only a real run could find it.
    [[ "$_configure" == *"-S $OCL_ROOT"* ]]
    # and the separate build call happened, for the server target only
    [[ "$(sed -n 2p "$OCL_ARGV")" == *"--target llama-server"* ]]
}

@test "OpenCL: a failed build puts the previous tree back" {
    # Catches the worst shape this lane can produce: the tree a served lane runs is moved
    # aside for a rebuild, the rebuild fails, and the box is left with no binary.  Measured
    # 2026-11-18 — three Xe lanes could not start until the tree was moved back by hand.
    _ocl_harness
    mkdir -p "$OCL_DIR"
    printf 'CMAKE_HOME_DIRECTORY:INTERNAL=/home/wayne/llama-src/b6b003d2cb29647d968302eb2db8da6f66303b3e\n' \
        > "$OCL_DIR/CMakeCache.txt"
    : > "$OCL_DIR/OLD-TREE-MARKER"
    run env OCL_CMAKE_RC=1 LLAMA_OPENCL_ENABLE=1 LLAMA_OPENCL_DIR="$OCL_DIR" PATH="$OCL_BIN:$PATH" \
        bash -c 'source "$1"; __llm_build_opencl "$2" 2 60 "$3" false; echo "rc=$?"' _ \
        "$REPO_ROOT/scripts/11e-llm-model.sh" "$OCL_ROOT" "$OCL_BIN/heavy_job"
    [ "$status" -eq 0 ]
    [[ "$output" == *"rc=1"* ]]
    # the old tree is back at its own name, marker and all, and nothing is left beside it
    [ -f "$OCL_DIR/OLD-TREE-MARKER" ]
    ! compgen -G "$OCL_DIR.foreign-*" >/dev/null
}

@test "OpenCL: a tree configured from ANOTHER source is moved aside, not reused" {
    # Catches the tarball trap this box actually had: build-opencl/ was configured from
    # ~/llama-src/b6b003d2..., and cmake would happily keep compiling THAT source while
    # reporting a successful build of the checkout.
    _ocl_harness
    mkdir -p "$OCL_DIR"
    printf 'CMAKE_HOME_DIRECTORY:INTERNAL=/home/wayne/llama-src/b6b003d2cb29647d968302eb2db8da6f66303b3e\n' \
        > "$OCL_DIR/CMakeCache.txt"
    run env LLAMA_OPENCL_ENABLE=1 LLAMA_OPENCL_DIR="$OCL_DIR" PATH="$OCL_BIN:$PATH" \
        bash -c 'source "$1"; __llm_build_opencl "$2" 2 60 "$3" false; echo "rc=$?"' _ \
        "$REPO_ROOT/scripts/11e-llm-model.sh" "$OCL_ROOT" "$OCL_BIN/heavy_job"
    [ "$status" -eq 0 ]
    # the foreign tree is gone from its name, and a sibling keeps it
    [ ! -f "$OCL_DIR/CMakeCache.txt" ]
    compgen -G "$OCL_DIR.foreign-*" >/dev/null || false
    # and the configure that followed names THIS checkout
    [[ "$(head -1 "$OCL_ARGV")" == *"-B $OCL_DIR"* ]]
}


@test "llm-build: a failed CONFIGURE is named and fails, not reported as done (card 50ab5c38)" {
    # Catches: the configure pipeline reading tail's 0, so a failed cmake is
    # invisible and the stale binary is reported as a fresh build.
    export STUB_CONFIGURE_RC=1
    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -ne 0 ]
    [[ "$out" == *"CMake configuration failed"* ]]
    [[ "$out" != *"Done"* ]]
}

@test "llm-build: a failed BUILD is named and fails, not reported as done (card 50ab5c38)" {
    # Catches: `local rc=$?` reading tail's 0 after `cmake --build ... | tail -5`,
    # so a failed build returns success over the stale binary.
    export STUB_CONFIGURE_RC=0
    export STUB_BUILD_RC=1
    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -ne 0 ]
    [[ "$out" == *"Build failed"* ]]
    [[ "$out" != *"Done"* ]]
}

@test "llm-build: a successful configure+build still reports Done and returns 0 (control)" {
    # The control that keeps the two cases above honest: both stubs succeed, so the
    # function must reach the Done report and return 0.  A "fix" that merely returned
    # non-zero would fail here.
    export STUB_CONFIGURE_RC=0
    export STUB_BUILD_RC=0
    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -eq 0 ]
    [[ "$out" == *"Done"* ]]
}

# ---- v83 (2026-11-05): the tree and the architecture ------------------------
# Both literal defaults this section guards were measured on the arm64 box, where
# each produced a rebuild that served nothing: `cmake -B build` filled a tree no
# launcher reads (the serving tree is build-cuda/), and a card the driver could not
# answer for fell back to a hard-coded sm_86 on a 12.1 GPU.

@test "llm-build: builds the tree LLAMA_BUILD_DIR names, not build/ (v83)" {
    # Catches: the fixed $LLAMA_ROOT/build.  On the arm64 box a rebuild then lands in
    # build/ while both lanes keep serving build-cuda/ - Done is reported and nothing
    # that serves has changed.
    export LLAMA_BUILD_DIR="$LLAMA_ROOT/build-cuda"
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"
    mkdir -p "$LLAMA_BUILD_DIR/bin"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$LLAMA_BUILD_DIR/bin/llama-server"
    chmod +x "$LLAMA_BUILD_DIR/bin/llama-server"

    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -eq 0 ]
    [[ "$out" == *"Done"* ]]
    grep -qF -- "-B $LLAMA_BUILD_DIR" "$CMAKE_LOG"
    grep -qF -- "--build $LLAMA_BUILD_DIR" "$CMAKE_LOG"
}

@test "llm-build: the architecture is the card's, read from the driver (v83)" {
    # Criterion (v110): a Blackwell GB10 (compute 12.1) is configured as the `a-real` variant,
    # because architecture-accelerated sm_121a Tensor Core instructions are only emitted for it.
    # Measured 2026-11-14: the code has emitted `121a-real` since the model-use/arch change, but
    # this case asserted `=121`, which substring-matches `=121a-real` — so it passed while stating
    # a different value than the one under test.  Catches: any fixed default reaching a card it
    # does not fit, and the arch degrading to plain 121 without a test noticing.
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"
    mkdir -p "$BATS_TEST_TMPDIR/driver"
    printf '#!/usr/bin/env bash\nprintf "12.1\\n"\n' > "$BATS_TEST_TMPDIR/driver/nvidia-smi"
    chmod +x "$BATS_TEST_TMPDIR/driver/nvidia-smi"
    PATH="$BATS_TEST_TMPDIR/driver:$PATH"

    local result rc
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    [ "$rc" -eq 0 ]
    grep -qF -- "-DCMAKE_CUDA_ARCHITECTURES=121a-real" "$CMAKE_LOG"
}

@test "llm-build: a card that cannot be read is answered by LLAMA_CUDA_ARCH (v83)" {
    # The host profile's declaration is the only fallback there is: an unreadable driver plus a
    # declared arch must configure for THAT arch.
    # Measured 2026-11-14: this case grep'd for `-DCMAKE_CUDA_ARCHITECTURES=121` with one `M`
    # missing (`DCMAKE_…`), so it could never match and never failed - a gate that cannot fail.
    # The expected value is the profile's own declaration, read from it, so the two cannot drift.
    local declared
    declared=$(grep -oE 'LLAMA_CUDA_ARCH:=[^}"]*' "$REPO_ROOT/config/hosts.d/asus-n1n-rtx-spark.conf" \
        | head -1 | cut -d= -f2)
    [ -n "$declared" ]
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"
    mkdir -p "$BATS_TEST_TMPDIR/nocard"
    printf '#!/usr/bin/env bash\nexit 1\n' > "$BATS_TEST_TMPDIR/nocard/nvidia-smi"
    chmod +x "$BATS_TEST_TMPDIR/nocard/nvidia-smi"
    PATH="$BATS_TEST_TMPDIR/nocard:$PATH"
    LLAMA_CUDA_ARCH="$declared"

    local result rc
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    [ "$rc" -eq 0 ]
    grep -qF -- "-DCMAKE_CUDA_ARCHITECTURES=${declared}" "$CMAKE_LOG"
}

@test "llm-build: an unreadable card with no declared arch refuses instead of guessing (v83)" {
    # Catches: the old `local cuda_arch="86"`, which compiled Ampere kernels on a
    # Blackwell card and printed the guess as a stated fallback.  Nothing is configured.
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"
    mkdir -p "$BATS_TEST_TMPDIR/nocard"
    printf '#!/usr/bin/env bash\nexit 1\n' > "$BATS_TEST_TMPDIR/nocard/nvidia-smi"
    chmod +x "$BATS_TEST_TMPDIR/nocard/nvidia-smi"
    PATH="$BATS_TEST_TMPDIR/nocard:$PATH"
    unset LLAMA_CUDA_ARCH

    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -ne 0 ]
    [[ "$out" == *"LLAMA_CUDA_ARCH"* ]]
    [[ "$out" != *"Done"* ]]
    [ ! -s "$CMAKE_LOG" ]
}

# ---- v84 (2026-11-05): the quiet gate --------------------------------------
# A rebuild saturates the box and rewrites the tree both lanes execute from, so it
# may only run into a QUIET box and must HOLD the lock while it does.  bin/heavy-job
# is the box's one lock; `--status` exits 0 whether free or BUSY, which is why these
# cases drive the lock itself rather than trusting a status code.

@test "llm-build: refuses to build into a BUSY box, before the pull (v84)" {
    # Catches: a build starting behind a bench/autotune/pytest that holds the lock - the
    # two then fight for every core, and (worse) the pull moves the source under a live
    # lane while the build waits.  --no-pull is deliberately NOT passed here, so a build
    # that got past the gate would print "Fetching latest upstream"; refusal must come first.
    git -C "$LLAMA_ROOT" init -q
    git -C "$LLAMA_ROOT" -c user.email=t@example.com -c user.name=t \
        commit -q --allow-empty -m fixture
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"
    # Hold the lock in THIS shell: a background holder leaks its `sleep` child, which
    # inherits the locked descriptor and keeps the lock into the next case (measured - it
    # made the v84 lock case pass against the v83 module).
    exec 9>"$HEAVY_JOB_LOCK"
    flock -x 9
    # Control: the lock really is held, and a fresh open disagrees.  Written as a positive
    # test because errexit is suppressed for `! cmd`, so `! flock ...` as a bare assertion
    # can never fail this case.
    local still_free=0
    flock -n "$HEAVY_JOB_LOCK" -c true 2>/dev/null || still_free=1
    [ "$still_free" -eq 1 ]

    local result rc=0 out=""
    # 9>&- keeps the descriptor out of the child, so the gate sees a BUSY lock the way a
    # real second lane would, not an inherited one.
    out="$( llm-build --yes 9>&- 2>&1 )" || rc=$?
    exec 9>&-

    [ "$rc" -ne 0 ]
    [[ "$out" == *"not quiet"* ]]
    [[ "$out" != *"Fetching latest upstream"* ]]
    [ ! -s "$CMAKE_LOG" ]
}

@test "llm-build: the plan names the tree the lane serves (v84)" {
    # Catches: the old check on the retired ~/.local/bin/cuda-llama-server symlink, which
    # printed "nothing live serves this tree" while both units ran build-cuda/ - the row an
    # operator reads immediately before a rebuild that replaces the serving binary.
    export HOME="$BATS_TEST_TMPDIR/planhome"
    mkdir -p "$HOME"
    export LLAMA_CUDA_SERVER_BIN="$LLAMA_ROOT/build/bin/llama-server"
    export LLAMA_CUDA_LANE_UNIT="llama-test-lane.service"

    local result out
    result="$(_run_build --no-pull --yes)"
    out="${result#*$'\n'}"
    [[ "$out" == *"serves THIS tree"* ]]
    [[ "$out" == *"llama-test-lane.service"* ]]
    [[ "$out" != *"nothing live serves this tree"* ]]
}

@test "llm-build: refuses a build tree outside the checkout (v84)" {
    # Catches: a build landing where the pull never went - the host profile exports an
    # absolute LLAMA_BUILD_DIR, so overriding LLAMA_ROOT alone used to configure (and
    # report Done for) a tree the checkout does not contain.  Measured 2026-11-05.
    export LLAMA_BUILD_DIR="$BATS_TEST_TMPDIR/elsewhere"
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"

    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -ne 0 ]
    [[ "$out" == *"outside the checkout"* ]]
    [ ! -s "$CMAKE_LOG" ]
}

@test "llm-build: holds the heavy-job lock while cmake runs (v84)" {
    # Criterion (v84): "stays quiet".  Catches: a gate that checks the lock and then
    # releases it, leaving the compile unprotected - a bench would start mid-build.
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    CMAKE_LOCK_LOG="$BATS_TEST_TMPDIR/cmake-lock.log"
    : > "$CMAKE_LOG"
    : > "$CMAKE_LOCK_LOG"
    export CMAKE_LOG CMAKE_LOCK_LOG
    # Precondition: nothing else holds the lock, so "locked" below can only be this build.
    flock -n "$HEAVY_JOB_LOCK" -c true

    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -eq 0 ]
    [[ "$out" == *"Done"* ]]
    # EVERY cmake step recorded the lock held: one record per invocation.  The equality,
    # not a literal, so a step added to the flow cannot run unrecorded - the old "2"
    # (configure + build) went stale the moment the companion-tool builds joined the pass,
    # and it failed a correct build.
    [ -s "$CMAKE_LOG" ]
    [ "$(grep -c . "$CMAKE_LOCK_LOG")" -eq "$(grep -c . "$CMAKE_LOG")" ]
    # the two steps that must exist at all, so the equality above cannot be satisfied by a
    # shorter flow (and an unconfigured/unbuilt run cannot pass as quiet)
    grep -qF -- "-B $LLAMA_ROOT/build" "$CMAKE_LOG"
    grep -qF -- "--target llama-server" "$CMAKE_LOG"
    # every recorded step saw the lock held (`! grep` would never fail here: errexit is
    # suppressed for negated commands)
    [ "$(grep -c 'no-lock' "$CMAKE_LOCK_LOG")" -eq 0 ]
    # and heavy-job released it on exit rather than leaking the box's lock
    flock -n "$HEAVY_JOB_LOCK" -c true
}

# ---- v85 (2026-11-05): the quiet gate sees CI ---------------------------------
# A workflow job never takes bin/heavy-job (the workflow calls bats directly), so the
# lock alone reported "free" while a 77-file suite was running.  These cases stand in a
# process whose argv reads Runner.Worker and check both directions of the new gate.

@test "llm-build: refuses when a CI runner job is active (v85)" {
    # Catches: the gate clearing a rebuild into a running CI suite - measured 2026-11-05,
    # when only the heavy-job lock was consulted and it read free.
    unset LLAMA_BUILD_ALLOW_CI
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"
    # argv[0] is what pgrep -f reads, so this stands in for a real Runner.Worker
    bash -c 'exec -a Runner.Worker sleep 10' &
    local stand_in=$!
    sleep 0.4

    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    kill "$stand_in" 2>/dev/null || true
    wait "$stand_in" 2>/dev/null || true

    [ "$rc" -ne 0 ]
    [[ "$out" == *"CI runner worker"* ]]
    [[ "$out" != *"Done"* ]]
    [ ! -s "$CMAKE_LOG" ]
}

@test "llm-build: LLAMA_BUILD_ALLOW_CI=1 builds through an active CI job (v85)" {
    # The control that keeps the case above honest: the override must actually override,
    # or "refuses on CI" could be refusing for any reason at all.
    export LLAMA_BUILD_ALLOW_CI=1
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"
    bash -c 'exec -a Runner.Worker sleep 10' &
    local stand_in=$!
    sleep 0.4

    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    kill "$stand_in" 2>/dev/null || true
    wait "$stand_in" 2>/dev/null || true

    [ "$rc" -eq 0 ]
    [[ "$out" == *"Done"* ]]
    [ -s "$CMAKE_LOG" ]
}

# ---- v107 (2026-11-09): the tree is refused as a link, and restarted on a large jump ----
# Two defects measured in the audit.  build-cuda/ was a SYMLINK into the previous checkout, so
# `cmake -B` followed it and reconciled a 147-commit-old cache while reporting Done.  And a
# reconfigure in place was applied to any jump at all, which is right for a few commits and
# wrong for a large forward: cmake keeps objects built from the old tree.

# _checkout_with_jump <n> - make $LLAMA_ROOT a checkout whose upstream is <n> commits ahead.
# The remote is a local bare repo, so the pull path runs without network.  The jump is read from
# HEAD..@{u}, which exists only for a branch that has an upstream - the shape the real checkout
# has, and the only shape in which the rule can measure anything.
_checkout_with_jump() {
    local n="$1" seed="$BATS_TEST_TMPDIR/seed-$n" remote="$BATS_TEST_TMPDIR/remote-$n.git" i
    git init -q --bare "$remote"
    git init -q "$seed"
    git -C "$seed" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m base
    git -C "$seed" -c user.email=t@example.com -c user.name=t push -q "$remote" HEAD:refs/heads/master
    git -C "$LLAMA_ROOT" init -q
    git -C "$LLAMA_ROOT" remote add origin "$remote"
    git -C "$LLAMA_ROOT" fetch -q origin
    git -C "$LLAMA_ROOT" checkout -q --track -b master origin/master
    for ((i = 1; i <= n; i++)); do
        git -C "$seed" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m "ahead $i"
    done
    git -C "$seed" -c user.email=t@example.com -c user.name=t push -q "$remote" HEAD:refs/heads/master
}

# _prev_trees - the names of the trees a build moved aside, one per line (empty when none).
_prev_trees() {
    find "$LLAMA_ROOT" -maxdepth 1 -name 'build.prev-*' -printf '%f\n'
}

@test "llm-build: a symlinked build tree is refused, not followed (v107)" {
    # Catches: `cmake -B` following the link into the tree it points at, reusing that tree's
    # cache and objects - the 2026-11-05 measurement, which rebuilt 147-commit-old objects and
    # reported Done.  Nothing may be configured, and the link's target must be untouched.
    export LLAMA_BUILD_DIR="$LLAMA_ROOT/build-cuda"
    mkdir -p "$BATS_TEST_TMPDIR/elsewhere"
    ln -s "$BATS_TEST_TMPDIR/elsewhere" "$LLAMA_BUILD_DIR"
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"

    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -ne 0 ]
    [[ "$out" == *"symlink"* ]]
    [[ "$out" == *"$BATS_TEST_TMPDIR/elsewhere"* ]]
    [[ "$out" != *"Done"* ]]
    [ ! -s "$CMAKE_LOG" ]
    [ -L "$LLAMA_BUILD_DIR" ]
    [ -z "$(find "$BATS_TEST_TMPDIR/elsewhere" -mindepth 1 -print -quit)" ]
}

@test "llm-build: --fresh moves the tree aside and builds a new one (v107)" {
    # Catches: a --fresh that only reconfigures in place.  The old tree must SURVIVE under
    # build.prev-<commit> (a lane may still hold its binary) and the built one must be new.
    git -C "$LLAMA_ROOT" init -q
    git -C "$LLAMA_ROOT" -c user.email=t@example.com -c user.name=t \
        commit -q --allow-empty -m fixture
    local head; head="$(git -C "$LLAMA_ROOT" rev-parse --short HEAD)"
    printf 'old\n' > "$LLAMA_ROOT/build/OLD-TREE"
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"

    local result rc out
    result="$(_run_build --no-pull --fresh --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -eq 0 ]
    [[ "$out" == *"moved the build tree aside"* ]]
    [[ "$out" == *"Done"* ]]
    [ -f "$LLAMA_ROOT/build.prev-${head}/OLD-TREE" ]
    [ ! -e "$LLAMA_ROOT/build/OLD-TREE" ]
    [ -x "$LLAMA_ROOT/build/bin/llama-server" ]
    grep -qF -- "-B $LLAMA_ROOT/build" "$CMAKE_LOG"
}

@test "llm-build: a small jump keeps the tree in place (control, v107)" {
    # The control for the two cases below: 2 commits is a reconfigure, not a fresh tree.  Without
    # this, "moves the tree on a large jump" could be a rule that always moves.  The tree declares
    # itself CURRENT, because v108 also moves a tree that cannot date itself.
    _checkout_with_jump 2
    git -C "$LLAMA_ROOT" rev-parse HEAD > "$LLAMA_ROOT/.stub-commit"
    printf 'old\n' > "$LLAMA_ROOT/build/OLD-TREE"
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"

    local result rc out
    result="$(_run_build --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -eq 0 ]
    [[ "$out" == *"Done"* ]]
    [[ "$out" != *"moved the build tree aside"* ]]
    [ -f "$LLAMA_ROOT/build/OLD-TREE" ]
    [ -z "$(_prev_trees)" ]
}

@test "llm-build: a jump at LLAMA_BUILD_FRESH_AT moves the tree (v107)" {
    # Criterion (v107): the move happens when the jump REACHES the threshold, so 20 commits at
    # the default moves and 19 does not.  This case is the reaching one.
    _checkout_with_jump 20
    printf 'old\n' > "$LLAMA_ROOT/build/OLD-TREE"
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"

    local result rc out
    result="$(_run_build --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -eq 0 ]
    [[ "$out" == *"moved the build tree aside (20-commit jump)"* ]]
    [[ "$out" == *"Done"* ]]
    [ -d "$LLAMA_ROOT/build" ]
    [ -z "$(find "$LLAMA_ROOT/build" -name 'OLD-TREE' -print -quit)" ]
}

@test "llm-build: LLAMA_BUILD_FRESH_AT moves the threshold, not just the default (v107)" {
    # Catches: a hard-coded 20.  The knob exists so a box that wants a wipe every rebuild can
    # ask for one; with it at 2 the same 2-commit jump that stayed in place above must now move.
    _checkout_with_jump 2
    printf 'old\n' > "$LLAMA_ROOT/build/OLD-TREE"
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"
    export LLAMA_BUILD_FRESH_AT=2

    local result rc out
    result="$(_run_build --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -eq 0 ]
    [[ "$out" == *"moved the build tree aside (2-commit jump)"* ]]
    [ -n "$(_prev_trees)" ]
}

@test "llm-build: a non-numeric LLAMA_BUILD_FRESH_AT refuses (v107)" {
    # Catches: `[[ "$jump" -ge "$fresh_at" ]]` reading a typo as 0 - bash treats an unset/garbage
    # operand as 0 in arithmetic, so 'lots' would silently mean "never fresh" or abort mid-run
    # after the pull.  The refusal comes before anything is configured.
    git -C "$LLAMA_ROOT" init -q
    git -C "$LLAMA_ROOT" -c user.email=t@example.com -c user.name=t \
        commit -q --allow-empty -m fixture
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"
    export LLAMA_BUILD_FRESH_AT=lots

    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -ne 0 ]
    [[ "$out" == *"LLAMA_BUILD_FRESH_AT"* ]]
    [[ "$out" != *"Done"* ]]
    [ ! -s "$CMAKE_LOG" ]
}

# ---- v108 (2026-11-09): the tree's OWN commit decides, not only the pull's ----
# Measured on this box: HEAD was already at origin's tip (61 commits ahead of the binary), so
# `HEAD..@{u}` read 0 and v107 moved nothing - the rebuild reused objects built from 3ed7284f2.
# The rule now dates the tree from the commit its binary reports.

@test "llm-build: a tree built from an older commit is moved aside with no pull at all (v108)" {
    # Catches: v107's blind spot - a checkout that advanced while the tree stood still.  --no-pull
    # makes the pull jump 0 by construction, so ONLY the tree's own lag can move it here.
    git -C "$LLAMA_ROOT" init -q
    git -C "$LLAMA_ROOT" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m base
    git -C "$LLAMA_ROOT" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m head
    local head; head="$(git -C "$LLAMA_ROOT" rev-parse --short HEAD)"
    git -C "$LLAMA_ROOT" rev-parse HEAD~1 > "$LLAMA_ROOT/.stub-commit"
    printf 'old\n' > "$LLAMA_ROOT/build/OLD-TREE"
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"
    export LLAMA_BUILD_FRESH_AT=1

    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -eq 0 ]
    [[ "$out" == *"moved the build tree aside (1-commit tree lag)"* ]]
    [ -f "$LLAMA_ROOT/build.prev-${head}/OLD-TREE" ]
    [ ! -e "$LLAMA_ROOT/build/OLD-TREE" ]
}

@test "llm-build: a tree ONE commit behind stays in place at the default threshold (control, v108)" {
    # The control: the same one-commit lag with the default 20 must NOT move it, or "moves a stale
    # tree" would really be "moves any tree whose binary names a commit".
    git -C "$LLAMA_ROOT" init -q
    git -C "$LLAMA_ROOT" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m base
    git -C "$LLAMA_ROOT" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m head
    git -C "$LLAMA_ROOT" rev-parse HEAD~1 > "$LLAMA_ROOT/.stub-commit"
    printf 'old\n' > "$LLAMA_ROOT/build/OLD-TREE"
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"

    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -eq 0 ]
    [[ "$out" != *"moved the build tree aside"* ]]
    [ -f "$LLAMA_ROOT/build/OLD-TREE" ]
    [ -z "$(_prev_trees)" ]
}

@test "llm-build: a tree that cannot date its own binary is stale (v108)" {
    # Catches: an empty answer read as "0 commits behind" - the reason a tree with no binary at all
    # would silently keep its objects.  No .stub-commit means the binary names no commit.
    git -C "$LLAMA_ROOT" init -q
    git -C "$LLAMA_ROOT" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m base
    printf 'old\n' > "$LLAMA_ROOT/build/OLD-TREE"
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"
    export LLAMA_BUILD_FRESH_AT=1

    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -eq 0 ]
    [[ "$out" == *"moved the build tree aside (tree has no readable build commit)"* ]]
    [ ! -e "$LLAMA_ROOT/build/OLD-TREE" ]
}

@test "llm-build: a taken rollback name takes the next suffix instead of refusing (v109)" {
    # Catches: the refusal that blocked every retry after ONE interrupted build.  A killed compile
    # leaves the tree undated, so the next run moves it again onto the name the previous run already
    # took - measured 2026-11-09.  Nothing may be overwritten or nested: the existing rollback keeps
    # its own contents and the new move lands beside it.
    git -C "$LLAMA_ROOT" init -q
    git -C "$LLAMA_ROOT" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m fixture
    local head; head="$(git -C "$LLAMA_ROOT" rev-parse --short HEAD)"
    mkdir -p "$LLAMA_ROOT/build.prev-${head}"
    printf 'earlier rollback\n' > "$LLAMA_ROOT/build.prev-${head}/KEEP-ME"
    printf 'old\n' > "$LLAMA_ROOT/build/OLD-TREE"
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"

    local result rc out
    result="$(_run_build --no-pull --fresh --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -eq 0 ]
    [[ "$out" == *"Done"* ]]
    [[ "$out" != *"rollback target exists"* ]]
    [[ "$out" == *"using $LLAMA_ROOT/build.prev-${head}-2"* ]]
    [ -f "$LLAMA_ROOT/build.prev-${head}-2/OLD-TREE" ]
    [ -f "$LLAMA_ROOT/build.prev-${head}/KEEP-ME" ]
    [ ! -e "$LLAMA_ROOT/build.prev-${head}/OLD-TREE" ]
}

# ---- v110 (2026-11-14): the card itself is a quiet-gate input ------------------------------
# Measured 2026-11-14: a pytest GPU suite held 5768 of 8192 MiB while `heavy-job --status` read
# free and no CI worker existed, so a rebuild would have started into it.  The two older inputs
# cannot see a consumer that takes no lock and starts no runner job.

@test "llm-build: a FOREIGN CUDA resident refuses the build before anything is configured (v110)" {
    # Catches: the gate clearing a rebuild into another tenant's GPU work.  The reason names which
    # resident, because "the card is busy" alone cannot tell our own lane from someone else's job.
    printf '%s\n' '{"busy":true,"reasons":["foreign-app pid=42 python3 exe=/Python/x"],"arm":"foreign-app"}' \
        > "$BATS_TEST_TMPDIR/gpu-busy.json"
    export GPU_BUSY_JSON="$BATS_TEST_TMPDIR/gpu-busy.json"
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"

    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -ne 0 ]
    [[ "$out" == *"the CUDA card is held by foreign-app pid=42"* ]]
    [[ "$out" != *"Done"* ]]
    [ ! -s "$CMAKE_LOG" ]
}

@test "llm-build: our OWN lanes using the card do not refuse the build (control, v110)" {
    # The control that keeps the case above honest: a serving lane reads `serving:`/`util:`, which
    # is a normal time to rebuild.  Without this, "refuses when the card is busy" could be a rule
    # that refuses whenever the box is serving - which is most of the time.
    printf '%s\n' '{"busy":true,"reasons":["serving:18087 pid=9","util-suppressed:92%>=15%"],"arm":"utilisation"}' \
        > "$BATS_TEST_TMPDIR/gpu-busy.json"
    export GPU_BUSY_JSON="$BATS_TEST_TMPDIR/gpu-busy.json"
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"

    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -eq 0 ]
    [[ "$out" == *"Done"* ]]
    [ -s "$CMAKE_LOG" ]
}

# ─────────────────────────────────────────────────────────────────────────────
# The fixture must not depend on the LIVE DRIVER (2026-11-16)
# ─────────────────────────────────────────────────────────────────────────────
# Measured: this box's GPU driver was wedged (NVML init rc=9, 54 /dev/dxg failures in
# 30 min) and all 10 cases in this file failed with "compute capability unreadable and
# LLAMA_CUDA_ARCH unset" — a red about the GPU, reported as a red about CMake status
# handling.  The suite is about the build FLOW, so the card is a fixture input.

@test "llm-build fixture: the compute capability comes from the stub, not the host driver" {
    # Would catch: a future edit that drops the nvidia-smi stub and re-couples every case
    # in this file to whatever the box's driver happens to answer.
    command -v nvidia-smi >/dev/null || skip "no nvidia-smi on PATH at all"
    run nvidia-smi --query-gpu=compute_cap --format=csv,noheader
    [ "$status" -eq 0 ]
    [ "$output" = "12.1" ]
}

# ---- v202 (2026-12-12): the source checkout is its own root --------------------------------
# Measured 2026-12-09: this box's checkout is ~/github-wsl/llama.cpp while the served tree is
# ~/llama.cpp/build-cuda, and there is no checkout under ~/llama.cpp at all - so one root could
# not be both.  LLAMA_SRC names the checkout and LLAMA_ROOT stays the tree's parent.

@test "llm-build: LLAMA_SRC builds from that checkout while LLAMA_ROOT stays the tree parent (v202)" {
    # Catches: a regression that ignores LLAMA_SRC and configures LLAMA_ROOT instead, or one
    # that treats LLAMA_SRC as the tree parent and litters the checkout.  The recipe configures
    # from the cwd, so the tree argument is the whole witness - and the source row names the
    # checkout that was cd'd into.
    local src="$BATS_TEST_TMPDIR/src-checkout"
    git init -q "$src"
    git -C "$src" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m fixture
    export LLAMA_SRC="$src"
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"

    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -eq 0 ]
    [[ "$out" == *"source:   $src"* ]]
    grep -qF -- "-B $LLAMA_ROOT/build" "$CMAKE_LOG"
    [ -x "$LLAMA_ROOT/build/bin/llama-server" ]
    [ ! -e "$src/build" ]
}

@test "llm-build: a build tree inside the source checkout is refused (v202)" {
    # Catches: the two roots collapsing into one, which litters the checkout with objects and
    # defeats the reason the pair exists.  Must refuse before cmake runs.
    # The tree sits inside BOTH roots on purpose: outside LLAMA_ROOT the older "outside the
    # checkout" refusal answers first, which would make this case pass for the wrong reason.
    local src="$LLAMA_ROOT/cuda-checkout"
    mkdir -p "$src"
    export LLAMA_SRC="$src"
    export LLAMA_BUILD_DIR="$src/build"
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"

    local result rc out
    result="$(_run_build --no-pull --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -ne 0 ]
    [[ "$out" == *"inside the source checkout"* ]]
    [ ! -s "$CMAKE_LOG" ]
}

@test "llm-build: unset LLAMA_SRC builds in the LLAMA_ROOT checkout (control, v202)" {
    # The control for both cases above: a box that keeps the checkout at LLAMA_ROOT must be
    # unaffected, so unset LLAMA_SRC has to mean "same tree as LLAMA_ROOT", never "refuse".
    unset LLAMA_SRC
    git -C "$LLAMA_ROOT" init -q
    git -C "$LLAMA_ROOT" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m fixture
    CMAKE_LOG="$BATS_TEST_TMPDIR/cmake.log"
    : > "$CMAKE_LOG"

    local result rc out
    result="$(_run_build --no-pull --fresh --yes)"
    rc="${result%%$'\n'*}"
    out="${result#*$'\n'}"
    [ "$rc" -eq 0 ]
    [[ "$out" == *"source:   $LLAMA_ROOT"* ]]
    grep -qF -- "-B $LLAMA_ROOT/build" "$CMAKE_LOG"
}

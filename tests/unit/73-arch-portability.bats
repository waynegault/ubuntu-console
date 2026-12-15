#!/usr/bin/env bats
# ==============================================================================
# Unit — architecture portability: x86_64 and aarch64 hosts
# ==============================================================================
# Criterion (the user's requirement, 2026-10-28): this repo must work on an
# Intel x64 box AND on an arm64 box.  That means every pinned download resolves
# the asset built for the HOST, an unsupported architecture is refused with its
# own name, and the two spellings upstream uses (linux.x86_64 / linux.aarch64,
# linux_x64 / linux_arm64) are mapped from ONE host reading.
#
# `uname` is stubbed through PATH — the same seam the suite uses for curl — so
# each case states which machine it is describing and no test needs the other
# architecture's hardware.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

setup() {
    MOCK_BIN="$BATS_TEST_TMPDIR/mocks"
    mkdir -p "$MOCK_BIN"
    export PATH="$MOCK_BIN:$PATH"
}

# stub_uname MACHINE — make `uname -m` answer MACHINE for this case.
stub_uname() {
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s"\n' "$1" > "$MOCK_BIN/uname"
    chmod +x "$MOCK_BIN/uname"
}

@test "tac_host_arch maps every spelling of x86_64 to one name" {
    local machine
    for machine in x86_64 amd64 x64; do
        stub_uname "$machine"
        run bash -c 'source "$1"; tac_host_arch' _ "$REPO_ROOT/tools/arch.sh"
        [ "$status" -eq 0 ]
        [ "$output" = "x86_64" ]
    done
}

@test "tac_host_arch maps every spelling of aarch64 to one name" {
    local machine
    for machine in aarch64 arm64; do
        stub_uname "$machine"
        run bash -c 'source "$1"; tac_host_arch' _ "$REPO_ROOT/tools/arch.sh"
        [ "$status" -eq 0 ]
        [ "$output" = "aarch64" ]
    done
}

@test "tac_host_arch refuses an unsupported machine by name, not by guessing" {
    # Catches: riscv64/s390x being mapped to x86_64, which installs a binary the
    # CPU cannot execute.
    stub_uname riscv64
    run bash -c 'source "$1"; tac_host_arch' _ "$REPO_ROOT/tools/arch.sh"
    [ "$status" -eq 2 ]
    [[ "$output" == *"unsupported architecture: riscv64"* ]]
}

@test "shellcheck installer resolves the x86_64 pin" {
    stub_uname x86_64
    run "$REPO_ROOT/tools/install-shellcheck.sh" --print-asset
    [ "$status" -eq 0 ]
    [[ "$output" == *"asset=shellcheck-v0.11.0.linux.x86_64.tar.xz"* ]]
    [[ "$output" == *"sha256=8c3be12b05d5c177a04c29e3c78ce89ac86f1595681cab149b65b97c4e227198"* ]]
}

@test "shellcheck installer resolves the aarch64 pin" {
    # Criterion: upstream publishes a different tarball, with different bytes,
    # for aarch64.  Catches: the x86_64 asset (and its sha256) being installed on
    # arm64, which fails at exec time rather than at install time.
    stub_uname aarch64
    run "$REPO_ROOT/tools/install-shellcheck.sh" --print-asset
    [ "$status" -eq 0 ]
    [[ "$output" == *"asset=shellcheck-v0.11.0.linux.aarch64.tar.xz"* ]]
    [[ "$output" == *"sha256=12b331c1d2db6b9eb13cfca64306b1b157a86eb69db83023e261eaa7e7c14588"* ]]
}

@test "gitleaks installer resolves x64 on x86_64 and arm64 on aarch64" {
    stub_uname x86_64
    run "$REPO_ROOT/tools/install-gitleaks.sh" --print-asset
    [ "$status" -eq 0 ]
    [[ "$output" == *"asset=gitleaks_8.30.1_linux_x64.tar.gz"* ]]

    stub_uname aarch64
    run "$REPO_ROOT/tools/install-gitleaks.sh" --print-asset
    [ "$status" -eq 0 ]
    [[ "$output" == *"asset=gitleaks_8.30.1_linux_arm64.tar.gz"* ]]
    [[ "$output" == *"sha256=e4a487ee7ccd7d3a7f7ec08657610aa3606637dab924210b3aee62570fb4b080"* ]]
}

@test "an unsupported host is refused before any download" {
    stub_uname s390x
    # No curl stub exists here: if the installer reached the download it would
    # hang or fail differently.  The refusal must come from the arch resolution.
    run "$REPO_ROOT/tools/install-shellcheck.sh" --print-asset
    [ "$status" -eq 2 ]
    [[ "$output" == *"unsupported architecture: s390x"* ]]
}

@test "the Xe launcher names the architecture limit on a non-x86 host" {
    # Criterion: Intel Xe/oneAPI is x86_64-only, so an arm64 host must be told
    # that rather than shown "Xe build not executable".  HOSTTYPE is set by bash
    # at startup, so the case overrides it in a shell that SOURCES the launcher.
    run bash -c 'HOSTTYPE=aarch64; source "$1" --help' _ "$REPO_ROOT/bin/llama-xe-server"
    [ "$status" -eq 1 ]
    [[ "$output" == *"x86_64-only"* ]]
}

@test "every Xe lane unit is conditioned on x86-64 and owned by this box's profile" {
    # Criterion: Intel Xe/oneAPI is an x86_64 part, so these units have no hardware
    # to serve anywhere else.  A Condition makes systemd SKIP them; without it each
    # start burns restart attempts and the failure reads as a broken build.  Ownership
    # is separate: the lane names a model in this box's store, so install.sh links it
    # only where the profile matches (tools/host-profile.sh).
    local unit count=0
    for unit in "$REPO_ROOT"/systemd/llama-xe-*.service
    do
        count=$((count + 1))
        grep -qx 'ConditionArchitecture=x86-64' "$unit" \
            || { echo "FAIL: $(basename "$unit") lacks ConditionArchitecture=x86-64"; return 1; }
        grep -qx '# install-profile: intel-xe-cuda' "$unit" \
            || { echo "FAIL: $(basename "$unit") is not marked for a host profile"; return 1; }
    done
    [ "$count" -eq 3 ] || { echo "FAIL: expected 3 Xe units, matched $count"; return 1; }
}

@test "a CUDA lane unit is profile-owned, not architecture-gated" {
    # Criterion: CUDA is arch-neutral — an arm64 CUDA box builds and owns its own
    # lane.  This box's CUDA lanes are kept off other hosts by their profile marker,
    # not by ConditionArchitecture, which would also block a legitimate arm64 lane.
    #
    # The COUNT is a floor, not the census: it exists so an empty glob cannot satisfy the
    # per-unit checks vacuously.  A new CUDA lane is a normal event —
    # llama-cuda-qwen25-3b-measure.service arrived on 2026-11-13 — and pinning the exact
    # total turned a correct addition into a red suite (measured 2026-11-14: "expected 4
    # CUDA units, matched 5").  The per-unit assertions are what the criterion is about.
    local unit count=0
    for unit in "$REPO_ROOT"/systemd/llama-cuda-*.service
    do
        count=$((count + 1))
        ! grep -q '^ConditionArchitecture=' "$unit" \
            || { echo "FAIL: $(basename "$unit") is still architecture-gated"; return 1; }
        grep -qx '# install-profile: intel-xe-cuda' "$unit" \
            || grep -qx '# install-profile: asus-n1n-rtx-spark' "$unit" \
            || { echo "FAIL: $(basename "$unit") is not marked for a host profile"; return 1; }
    done
    [ "$count" -ge 1 ] || { echo "FAIL: the CUDA lane glob matched nothing"; return 1; }
    # The lane this box must always have, named so the floor cannot be met by a stray.
    grep -qx '# install-profile: asus-n1n-rtx-spark' \
        "$REPO_ROOT/systemd/llama-cuda-qwen3coder-30b-chat.service"
}

@test "the CPU lane unit stays architecture-neutral" {
    # Control: the filter must not swallow the one lane any architecture CAN serve.
    ! grep -q '^ConditionArchitecture=' "$REPO_ROOT/systemd/llama-cpu-qwen25-3b-chat.service"
}

@test "the lane table for intel-xe-cuda keeps its own three lanes" {
    # Control for the profile below: on intel-xe-cuda the table must be unchanged,
    # because `model lanes` and the cache sampler read it.
    #
    # The PROFILE is named, not implied.  Sourcing the constants on the arm64 box picks
    # up asus-n1n-rtx-spark, whose lane table is empty on purpose ("its own are not
    # named yet"), so the case read 0 lines and called a correct empty table a defect —
    # measured 2026-10-30.  A case about a profile has to say which profile.
    # An inherited LLAMA_LANE_SPECS is dropped for the same reason tests/unit/23 does
    # it: `:=` never overrides an exported variable, so the case would judge the
    # caller's environment instead of the profile.  Measured 2026-11-01 — a shell that
    # had exported the other profile's table made this case read 2 lanes and fail.
    run env -u LLAMA_LANE_SPECS bash -c 'LLM_HOST_PROFILE=intel-xe-cuda source "$1"; printf "%s\n" "$LLAMA_LANE_SPECS"' \
        _ "$REPO_ROOT/scripts/01-constants.sh"
    [ "$status" -eq 0 ]
    # NAMED, NOT COUNTED (2026-12-15).  The duplicate Xe lane retired in 5d9e27ed (the primary
    # moved to the CUDA card, the same model's Xe copy left), and this pin still asserted a
    # four-lane table — a correct retirement reported as a defect.  The sibling arm64 case
    # already names its lanes for this reason; the newline count is kept only as a floor so an
    # empty table cannot satisfy the names below.
    [ "$(printf '%s\n' "$output" | grep -c .)" -ge 3 ]
    [[ "$output" == *"llama-cuda-llama32-3b-chat.service|18081"* ]]
    [[ "$output" == *"llama-xe-embeddinggemma-embed.service|18080"* ]]
    [[ "$output" == *"llama-xe-minicpm5-1b-chat.service|18083"* ]]
    [[ "$output" != *"llama-xe-"*"18085"* ]]
    # The CPU tier was retired on 2026-12-04.  Catches: the dead lane reappearing in the
    # table, which would put it back under the watchdog's 5-minute restart loop.
    [[ "$output" != *"18084"* ]]
}

@test "the arm64 box's profile declares its own lanes, not this box's" {
    # Criterion: each box's lane table is its own.  The arm64 box serves only CUDA lanes
    # (Qwen4-35B-A3B chat, embeddinggemma embeddings, and the 3B measurement lane added
    # 2026-11-13); it must not claim this box's Xe/CPU units, whose model files do not
    # exist there.
    #
    # The lane check NAMES them rather than counting.  It asserted exactly 2, so adding a
    # lane this box really owns reddened it (measured 2026-11-14, CI case 1033).
    # TAC_HOST_CPU_OVERRIDE pins the CPU identity: the arm64 profile declares one, and
    # that key outranks the arch/CUDA/render facts, so without it this case passes only
    # on a box whose CPU string matches the profile (measured 2026-11-11: the CI runner
    # read a generic CPU and detection reported "no profile matches").
    #
    # THE RECORDED OVERRIDE FILE IS BYPASSED, or this case judges the RUNNER instead of the
    # profile (measured 2026-12-02 on the XPS 15).  `tac_host_profile_selected` asks
    # `~/.llm/host-profile` BEFORE detection, and this box records `intel-xe-cuda` there — so
    # the simulated aarch64 facts were never read and the case compared the XPS's five-lane
    # table against the arm64 one.  It passed on the ASUS only because that box's record
    # happens to name the profile under test, which is the definition of a case that passes on
    # one box: the assertion was about the arm64 PROFILE, and the ambient record answered it.
    # 2026-12-02 before this line: "PROFILE=intel-xe-cuda" and five llama-xe-/cuda/cpu lanes;
    # with it: "PROFILE=asus-n1n-rtx-spark" and the three CUDA lanes asserted below.
    run env -u LLAMA_LANE_SPECS -u TAC_HOST_PROFILE -u LLM_HOST_PROFILE \
        TAC_HOST_CPU_OVERRIDE="Cortex-X925" \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        TAC_HOST_PROFILE_FILE="$BATS_TEST_TMPDIR/no-recorded-profile" \
        bash -c 'source "$1"; printf "%s\n" "$LLAMA_LANE_SPECS"' \
        _ "$REPO_ROOT/scripts/01-constants.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"llama-cuda-qwen4-35b-a3b-chat.service|18091"* ]]
    [[ "$output" == *"llama-cuda-qwen3embedding-embed.service|18080"* ]]
    [[ "$output" != *"llama-xe-"* ]]
    [[ "$output" != *"llama-cpu-"* ]]
}

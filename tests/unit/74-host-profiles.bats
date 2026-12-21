#!/usr/bin/env bats
# ==============================================================================
# Unit — host profiles: one repo, two machines, no shared per-box defaults
# ==============================================================================
# Criterion (Wayne's requirement, 2026-10-29): this repo must work on the Intel
# x86_64 WSL box AND on the ASUS arm64 WSL box, and each box has its own GPU, its
# own model store and its own model set.  So a value that is true of one machine —
# its lanes, its card size, its quant ratings, its labels — must never be inherited
# by the other, and the choice of machine must be refused rather than guessed.
#
# What these cases would catch, per case, is in each test's comment.  The facts are
# injected (TAC_HOST_FACTS_OVERRIDE, or HOSTTYPE), so no case needs the other box's
# hardware; the profiles themselves are the shipped ones.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
LIB="$REPO_ROOT/tools/host-profile.sh"
PROFILE_DIR="$REPO_ROOT/config/hosts.d"

setup() {
    FIXTURE="$BATS_TEST_TMPDIR/profiles"
    mkdir -p "$FIXTURE"
}

# selected_with FACTS — resolve a profile with the machine's facts stated.
selected_with() {
    # The CPU identity is pinned too.  The arm64 profile declares TAC_HOST_PROFILE_CPU,
    # and that key outranks the arch/CUDA/render facts — so on a runner whose CPU string
    # is not the box's (measured 2026-11-11: CI read a generic CPU and both arm64 cases
    # reported "no profile matches"), the case tested the runner, not the rule.
    env TAC_HOST_FACTS_OVERRIDE="$1" TAC_HOST_PROFILE_FILE="$BATS_TEST_TMPDIR/no-override" \
        TAC_HOST_CPU_OVERRIDE="Cortex-X925" \
        bash -c 'source "$1"; tac_host_profile_selected' _ "$LIB"
}

@test "the shipped intel profile matches this box's facts and no other arch" {
    # Catches: an arm64 host being handed the x86 box's lanes because arch was not
    # part of the match.
    run env TAC_HOST_PROFILE_DIR="$PROFILE_DIR" bash -c '
        source "$1"
        tac_host_profile_match intel-xe-cuda x86_64 1 1 &&
        ! tac_host_profile_match intel-xe-cuda aarch64 1 0' _ "$LIB"
    [ "$status" -eq 0 ]
}

@test "the shipped arm64 profile matches with or without a render node" {
    # Catches: requiring a render node on a box whose SoC may not expose one,
    # which would leave the ASUS box with no profile at all.
    # The profile declares a CPU identity, and that key outranks the arch/CUDA/render
    # facts, so the CPU is pinned: otherwise this case passes only on a box whose CPU
    # string contains the profile's pattern, and reports "no profile matches" elsewhere.
    run env TAC_HOST_PROFILE_DIR="$PROFILE_DIR" TAC_HOST_CPU_OVERRIDE="Cortex-X925" \
        bash -c '
        source "$1"
        tac_host_profile_match asus-n1n-rtx-spark aarch64 1 0 &&
        tac_host_profile_match asus-n1n-rtx-spark aarch64 1 1 &&
        ! tac_host_profile_match asus-n1n-rtx-spark x86_64 1 1' _ "$LIB"
    [ "$status" -eq 0 ]
}

@test "the arm64 profile identifies this box under EITHER core name its SoC is masked as" {
    # Criterion: the GB10 superchip holds 10x Cortex-X925 + 10x Cortex-A725 and the
    # hypervisor presents all 20 vCPUs as one of them, so either name IS this box.
    # Catches: a single-name pin.  Measured 2026-12-15 — a WSL restart moved the
    # reported part from 0xd85 (lscpu "Cortex-X925") to 0xd87 ("Cortex-A725"), the pin
    # matched nothing, the box fell back to generic defaults and every model lookup
    # pointed at a registry file that does not exist ("no models available").
    # Each name must also still refuse a box that is neither.
    run env TAC_HOST_PROFILE_DIR="$PROFILE_DIR" TAC_HOST_CPU_OVERRIDE="Cortex-A725" \
        bash -c 'source "$1"; tac_host_profile_match asus-n1n-rtx-spark aarch64 1 1' _ "$LIB"
    [ "$status" -eq 0 ]

    run env TAC_HOST_PROFILE_DIR="$PROFILE_DIR" TAC_HOST_CPU_OVERRIDE="Cortex-X925" \
        bash -c 'source "$1"; tac_host_profile_match asus-n1n-rtx-spark aarch64 1 1' _ "$LIB"
    [ "$status" -eq 0 ]

    run env TAC_HOST_PROFILE_DIR="$PROFILE_DIR" \
        TAC_HOST_CPU_OVERRIDE="Intel(R) Core(TM) i9-12900HK" \
        bash -c 'source "$1"; tac_host_profile_match asus-n1n-rtx-spark aarch64 1 1' _ "$LIB"
    [ "$status" -ne 0 ]
}

@test "detection selects exactly one profile per box and refuses an unknown machine" {
    # Catches: a silent fall-through that picks a neighbour profile (or none) where
    # the caller expects a decision.
    run selected_with "x86_64 1 1"
    [ "$status" -eq 0 ]
    [ "$output" = "intel-xe-cuda" ]

    run selected_with "aarch64 1 0"
    [ "$status" -eq 0 ]
    [ "$output" = "asus-n1n-rtx-spark" ]

    run selected_with "x86_64 0 0"
    [ "$status" -eq 2 ]
    [[ "$output" == *"no profile matches"* ]]
    [[ "$output" == *"arch=x86_64 cuda=0 render=0"* ]]
}

@test "two matching profiles are refused, naming both" {
    # Catches: first-match-wins, which silently runs one box's tuning on another.
    cp "$PROFILE_DIR/intel-xe-cuda.conf" "$FIXTURE/one.conf"
    cp "$PROFILE_DIR/intel-xe-cuda.conf" "$FIXTURE/two.conf"
    run env TAC_HOST_PROFILE_DIR="$FIXTURE" TAC_HOST_FACTS_OVERRIDE="x86_64 1 1" \
        TAC_HOST_PROFILE_FILE="$BATS_TEST_TMPDIR/no-override" \
        bash -c 'source "$1"; tac_host_profile_selected' _ "$LIB"
    [ "$status" -eq 3 ]
    [[ "$output" == *"2 profiles match"* ]]
    [[ "$output" == *"one"* && "$output" == *"two"* ]]
}

@test "an explicit override wins over detection and is honoured off its own arch" {
    # Catches: detection quietly overriding the operator's stated choice, which is
    # how a box gets the other machine's lanes against a written decision.
    run env LLM_HOST_PROFILE="asus-n1n-rtx-spark" TAC_HOST_FACTS_OVERRIDE="x86_64 1 1" \
        bash -c 'source "$1"; tac_host_profile_selected' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "asus-n1n-rtx-spark" ]
}

@test "the recorded override file is read, comments and blank lines ignored, env wins" {
    # Catches: the box's recorded id being ignored (detection then decides), or the
    # env var losing to the file.
    printf '# this box is the arm one\n\n  asus-n1n-rtx-spark  \n' > "$BATS_TEST_TMPDIR/host-profile"
    run env TAC_HOST_PROFILE_FILE="$BATS_TEST_TMPDIR/host-profile" \
        TAC_HOST_FACTS_OVERRIDE="x86_64 1 1" \
        bash -c 'source "$1"; tac_host_profile_selected' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "asus-n1n-rtx-spark" ]

    run env TAC_HOST_PROFILE_FILE="$BATS_TEST_TMPDIR/host-profile" \
        LLM_HOST_PROFILE="intel-xe-cuda" TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        bash -c 'source "$1"; tac_host_profile_selected' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "intel-xe-cuda" ]
}

@test "an unknown override is refused by name, listing the profiles" {
    # Catches: a typo silently falling back to detection and running the wrong box.
    run env LLM_HOST_PROFILE="intel-xe-cudda" TAC_HOST_FACTS_OVERRIDE="x86_64 1 1" \
        bash -c 'source "$1"; tac_host_profile_selected' _ "$LIB"
    [ "$status" -eq 2 ]
    [[ "$output" == *'unknown profile "intel-xe-cudda"'* ]]
    [[ "$output" == *"intel-xe-cuda"* ]]
}

@test "every shipped profile is well-formed: id matches its file name, arch declared" {
    # Catches: a profile that sources but never matches (missing ARCH) or answers to
    # a name other than the one the override file would carry.
    local f id arch
    for f in "$PROFILE_DIR"/*.conf
    do
        [[ "${f##*/}" == *-quant-guide.conf ]] && continue
        id="$(bash -c 'source "$1"; printf "%s" "${TAC_HOST_PROFILE_ID:-}"' _ "$f")"
        arch="$(bash -c 'source "$1"; printf "%s" "${TAC_HOST_PROFILE_ARCH:-}"' _ "$f")"
        [ "$id.conf" = "${f##*/}" ] \
            || { echo "FAIL: ${f##*/} calls itself '$id'"; return 1; }
        [[ -n "$arch" ]] || { echo "FAIL: ${f##*/} declares no TAC_HOST_PROFILE_ARCH"; return 1; }
    done
}

@test "every port-serving unit is owned by a profile; shared units may opt out" {
    # Catches: a new lane added without ownership (so it links everywhere).  A unit
    # WITHOUT a port may still be owned — the watchdog supervises this box's lanes by
    # name and must travel with them — but a named owner must be a real profile.
    local unit owner
    for unit in "$REPO_ROOT"/systemd/*.service
    do
        owner="$(bash -c 'source "$1"; tac_host_unit_profile "$2"' _ "$LIB" "$unit")"
        if grep -q -- '--port' "$unit"
        then
            [ "$owner" != "any" ] \
                || { echo "FAIL: ${unit##*/} serves a port but is owned by no profile"; return 1; }
        fi
        if [ "$owner" != "any" ]
        then
            [ -f "$PROFILE_DIR/$owner.conf" ] \
                || { echo "FAIL: ${unit##*/} names unknown profile '$owner'"; return 1; }
        fi
    done
}

@test "applying this box's profile exports its lanes, card size and quant guide" {
    # Catches: the applier sourcing a profile but not exporting what modules read —
    # the failure mode where `model lanes` and sizing fall back to generic silently.
    run env LLM_HOST_PROFILE="intel-xe-cuda" TAC_HOST_FACTS_OVERRIDE="x86_64 1 1" \
        bash -c 'source "$1"; tac_host_profile_apply; printf "%s|%s|%s|%s\n" \
            "$TAC_HOST_PROFILE" "$(printf "%s\n" "$LLAMA_LANE_SPECS" | grep -c .)" \
            "$VRAM_TOTAL_BYTES_FALLBACK" "${QUANT_GUIDE##*/}"' _ "$LIB"
    [ "$status" -eq 0 ]
    # THREE lanes since 2026-12-15, not four: the duplicate Xe lane retired in 5d9e27ed.  The
    # figure is the profile's own census, so it follows the table rather than pinning it.
    [ "$output" = "intel-xe-cuda|3|4294967296|quant-guide.conf" ]
}

@test "applying the arm64 profile claims its own CUDA lanes and its OWN quant guide" {
    # Catches: the 4 GB quant guide (which auto-archives quants that fit here) being
    # applied on this box, or this box's lanes arriving on a machine they do not describe.
    #
    # The guide assertion CHANGED on 2026-11-18.  It used to require an EMPTY guide
    # ("and no quant ratings"), which was right while this box had none: the shared
    # config/quant-guide.conf describes a 4 GB card.  The box's own guide now exists
    # (config/hosts.d/asus-rtx-spark-quant-guide.conf), so the criterion is WHICH guide
    # arrives — its own, never the shared one.
    #
    # The lane check NAMES the lanes instead of counting them.  It asserted exactly 2,
    # which is a census: llama-cuda-qwen25-3b-measure.service (2026-11-13) is this box's
    # own lane and made a correct profile addition look like a leak (measured 2026-11-14).
    # What the criterion is about is WHICH lanes arrive — no Xe lane, no CPU lane.
    run env LLM_HOST_PROFILE="asus-n1n-rtx-spark" TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        bash -c 'source "$1"; tac_host_profile_apply; printf "%s|%s|%s|%s\n" \
            "$TAC_HOST_PROFILE" "$LLAMA_LANE_SPECS" \
            "${QUANT_GUIDE##*/}" "$VRAM_TOTAL_BYTES_FALLBACK"' _ "$LIB"
    [ "$status" -eq 0 ]
    [[ "$output" == "asus-n1n-rtx-spark|"*"|asus-rtx-spark-quant-guide.conf|0" ]]
    [[ "$output" != *"|quant-guide.conf|"* ]]
    [[ "$output" == *"llama-cuda-qwen4-35b-a3b-chat.service|18091"* ]]
    [[ "$output" == *"llama-cuda-qwen25-3b-measure.service|18089"* ]]
    # The Coder lane is NOT expected here since 2026-12-09: it cannot be resident beside
    # Qwen4 (77,064 MiB needed vs a 77,264 MiB fresh pool), so the watchdog must not revive it.
    [[ "$output" != *"llama-cuda-qwen3coder-30b-chat.service"* ]]
    [[ "$output" == *"llama-cuda-qwen3embedding-embed.service|18080"* ]]
    [[ "$output" != *"llama-xe-"* ]]
    [[ "$output" != *"llama-cpu-"* ]]
}

@test "the arm64 profile exports its production lane and service port" {
    # Catches: LLM_SERVICE_PORT / TAC_HOST_PRIMARY_LANE falling back to the generic
    # 18081 (the OLD Xe MiniCPM lane) on a box whose production lane is the CUDA
    # Qwen3-Coder-30B — the drift where `oc health` warned "LLM port 18081 not
    # listening" on a healthy box, and nothing in the suite caught it.
    run env LLM_HOST_PROFILE="asus-n1n-rtx-spark" TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        bash -c 'source "$1"; tac_host_profile_apply; printf "%s|%s\n" \
            "$LLM_SERVICE_PORT" "$TAC_HOST_PRIMARY_LANE"' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "18091|llama-cuda-qwen4-35b-a3b-chat.service" ]
}

@test "each profile declares the thread ceiling its CPU needs and exports it" {
    # Criterion: the compute-thread ceiling is a HOST fact.  Catches: the repo-wide
    # hard-coded 6 (the i9's P-core count) clamping a homogeneous 20-core box — it
    # measured all 30 autotune rows at threads=6 while the profile asked for 10
    # (2026-11-05) — and the arm64 census not reaching a child shell.
    run env LLM_HOST_PROFILE="intel-xe-cuda" TAC_HOST_FACTS_OVERRIDE="x86_64 1 1" \
        bash -c 'source "$1"; source "$2"; tac_host_profile_apply; \
                 printf "%s|%s|%s\n" "$LLAMA_THREAD_CAP" "${LLM_AUTOTUNE_CENSUS:-}" \
                 "$(__llm_thread_cap 16)"' _ "$LIB" "$REPO_ROOT/scripts/11d-llm-gpu.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "6||6" ]

    run env LLM_HOST_PROFILE="asus-n1n-rtx-spark" TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        bash -c 'source "$1"; source "$2"; tac_host_profile_apply; \
                 printf "%s|%s|%s|%s\n" "$LLAMA_THREAD_CAP" "$LLM_AUTOTUNE_CENSUS" \
                 "$LLM_AUTOTUNE_CENSUS_MAX_MIB" "$(__llm_thread_cap 16)"' \
        _ "$LIB" "$REPO_ROOT/scripts/11d-llm-gpu.sh"
    [ "$status" -eq 0 ]
    # The census names BOTH non-kept lanes: chat and measure.  The embed lane is in
    # LLAMA_LANE_KEEP_UNITS, so it must NOT be a census tenant -- the clean-room stops every
    # census tenant, and naming a kept lane would stand down the always-on embedding lane
    # that backs memory search.  Corrected 2026-11-15: the census named {embed, measure} and
    # this assertion pinned that string, which is why the fault survived two fixes -- the
    # test was holding the wrong answer in place.  The comment above it said "both non-kept
    # lanes" while listing a kept one, so the prose agreed with the bug.
    [ "$output" = "0|llama-cuda-qwen4-35b-a3b-chat.service llama-cuda-qwen25-3b-measure.service|6144|16" ]
}

@test "an unmatched host keeps generic defaults and says so once" {
    # Catches: an unrecognised box aborting the shell (no console at all) or
    # inheriting a profile in silence, and a notice repeated on every source.
    run env TAC_HOST_FACTS_OVERRIDE="x86_64 0 0" TAC_HOST_PROFILE_FILE="$BATS_TEST_TMPDIR/none" \
        bash -c 'source "$1" 2>&1; tac_host_profile_apply; tac_host_profile_apply; \
                 printf "%s|%s\n" "$TAC_HOST_PROFILE" "$TAC_HOST_PROFILE_MATCHED"' _ "$LIB"
    [ "$status" -eq 0 ]
    [[ "$output" == *"generic|0"* ]]
    [ "$(printf '%s\n' "$output" | grep -c 'none selected')" -eq 1 ]
}

# install_stub_env — a temp HOME plus systemctl/sudo stubs, the shape
# tests/unit/71 uses: `sudo -n true` SUCCEEDS on this box, so an unstubbed run would
# really copy units into /etc.
install_stub_env() {
    INSTALL_HOME="$BATS_TEST_TMPDIR/install-home"
    STUB_DIR="$BATS_TEST_TMPDIR/install-stubs"
    mkdir -p "$INSTALL_HOME" "$STUB_DIR"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$STUB_DIR/systemctl"
    printf '#!/usr/bin/env bash\nexit 1\n' > "$STUB_DIR/sudo"
    chmod +x "$STUB_DIR/systemctl" "$STUB_DIR/sudo"
}

@test "the installer links this box's lane units and none of another profile's" {
    # The load-bearing install case: a lane unit names a GGUF file in ONE box's
    # model store, so linking it elsewhere starts a service against a model that is
    # not there.  Catches: the marker being read but not acted on.
    install_stub_env
    run env HOME="$INSTALL_HOME" PATH="$STUB_DIR:$PATH" LLM_HOST_PROFILE="asus-n1n-rtx-spark" \
        bash "$REPO_ROOT/install.sh"
    [ "$status" -eq 0 ]
    local unit_dir="$INSTALL_HOME/.config/systemd/user"
    [ ! -e "$unit_dir/llama-xe-minicpm5-1b-chat.service" ]
    [ ! -e "$unit_dir/llama-cuda-llama32-3b-chat.service" ]
    [ ! -e "$unit_dir/llama-cpu-qwen25-3b-chat.service" ]
    # This box's OWN CUDA lanes ARE linked — they name GGUFs in ~/models/active.
    [ -e "$unit_dir/llama-cuda-qwen3coder-30b-chat.service" ]
    [ -e "$unit_dir/llama-cuda-qwen3embedding-embed.service" ]
    # ...while a shared unit that must exist on every box is still installed.  The
    # watchdog is now profile-agnostic — it reads LLAMA_LANE_SPECS at run time — so it
    # installs on every box rather than travelling with one box's hardcoded lanes.
    [ -e "$unit_dir/llm-lane-cache-sample.service" ]
    [ -e "$unit_dir/llama-watchdog.service" ]
}

@test "the installer removes a stale lane link that belongs to another profile" {
    # Catches the state a box installed BEFORE this layer is left in: the symlink
    # survives a re-install that merely skips it, so systemd keeps starting a lane
    # that names another machine's model file.  Measured 2026-10-30 — the ASUS box
    # carried this repo's CPU lane as a live, enabled and failing unit that way.
    install_stub_env
    local unit_dir="$INSTALL_HOME/.config/systemd/user"
    mkdir -p "$unit_dir"
    ln -s "$REPO_ROOT/systemd/llama-xe-minicpm5-1b-chat.service" \
        "$unit_dir/llama-xe-minicpm5-1b-chat.service"
    # The legacy alias the installer itself creates, pointing at that unit by name.
    ln -s "llama-xe-minicpm5-1b-chat.service" "$unit_dir/llama-server.service"
    printf '[Unit]\nDescription=the operator own unit\n' > "$unit_dir/operator-own.service"

    run env HOME="$INSTALL_HOME" PATH="$STUB_DIR:$PATH" LLM_HOST_PROFILE="asus-n1n-rtx-spark" \
        bash "$REPO_ROOT/install.sh"
    [ "$status" -eq 0 ]
    [ ! -e "$unit_dir/llama-xe-minicpm5-1b-chat.service" ]
    [ ! -L "$unit_dir/llama-xe-minicpm5-1b-chat.service" ]
    [[ "$output" == *"removed llama-xe-minicpm5-1b-chat.service (belongs to profile: intel-xe-cuda)"* ]]
    # The installer's own alias goes with its target rather than dangling.
    [ ! -e "$unit_dir/llama-server.service" ]
    [ ! -L "$unit_dir/llama-server.service" ]
    # Control: a unit the operator owns is never touched.
    [ -e "$unit_dir/operator-own.service" ]
}

@test "the stale sweep fires when the repo is reached through a symlink" {
    # Catches the shape that shipped broken and passed every test: the box's canonical
    # path to this repo is a symlink (~/ubuntu-console -> the clone root), so $REPO is
    # logical while `readlink -f` is physical.  The sweep compared the two,
    # matched nothing and removed nothing — measured 2026-10-30 on the ASUS box, whose
    # stale lanes survived a v1.14 re-install that was written to delete them.  A test
    # fixture's repo root is a real directory, which is why the other cases stay green.
    install_stub_env
    local unit_dir="$INSTALL_HOME/.config/systemd/user"
    local link_root="$BATS_TEST_TMPDIR/repo-link"
    mkdir -p "$unit_dir"
    ln -s "$REPO_ROOT" "$link_root"
    ln -s "$link_root/systemd/llama-xe-minicpm5-1b-chat.service" \
        "$unit_dir/llama-xe-minicpm5-1b-chat.service"

    run env HOME="$INSTALL_HOME" PATH="$STUB_DIR:$PATH" LLM_HOST_PROFILE="asus-n1n-rtx-spark" \
        bash "$link_root/install.sh"
    [ "$status" -eq 0 ]
    [ ! -e "$unit_dir/llama-xe-minicpm5-1b-chat.service" ]
    [ ! -L "$unit_dir/llama-xe-minicpm5-1b-chat.service" ]
    [[ "$output" == *"removed llama-xe-minicpm5-1b-chat.service (belongs to profile: intel-xe-cuda)"* ]]
}

@test "the installer keeps a link for the box's OWN profile" {
    # Control for the removal above: the same link must survive where it belongs,
    # or the next re-install on this box deletes its own lanes.
    install_stub_env
    local unit_dir="$INSTALL_HOME/.config/systemd/user"
    mkdir -p "$unit_dir"
    ln -s "$REPO_ROOT/systemd/llama-xe-minicpm5-1b-chat.service" \
        "$unit_dir/llama-xe-minicpm5-1b-chat.service"

    run env HOME="$INSTALL_HOME" PATH="$STUB_DIR:$PATH" LLM_HOST_PROFILE="intel-xe-cuda" \
        bash "$REPO_ROOT/install.sh"
    [ "$status" -eq 0 ]
    [ -L "$unit_dir/llama-xe-minicpm5-1b-chat.service" ]
    [[ "$output" != *"removed llama-xe-minicpm5-1b-chat.service"* ]]
}

@test "the arm64 profile names the active/archived store on a plain directory, sized to RAM" {
    # The store is a plain directory with the repo's active/ + archived/ shape
    # (reversed 2026-11-01: the files sit in active/ and archived/, not a flat
    # ~/models), and its GPU memory is the system pool, so sizing is RAM-clamped.
    run env -i HOME=/home/wayne PATH=/usr/bin:/bin LLM_HOST_PROFILE="asus-n1n-rtx-spark" \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        bash -c 'source "$1"; tac_host_profile_apply; printf "%s|%s|%s|%s\n" \
            "$LLAMA_MODEL_DIR" "$TAC_HOST_PROFILE_MODEL_STORE_IS_MOUNT" \
            "$TAC_HOST_PROFILE_SHARED_MEMORY" "$LLAMA_ARCHIVE_DIR"' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "/home/wayne/models/active|0|1|/home/wayne/models/archived" ]
}

@test "the arm64 profile points the registry at the active models and the state dir beside them" {
    # 2026-11-01: the registry lists the ACTIVE models, so it lives in active/ with
    # them; the rest of the tool state lives in the store's .llm/ dir.  Catches: the
    # registry or state dir defaulting to ~/.llm on a box whose store moved to ~/models.
    run env -i HOME=/home/wayne PATH=/usr/bin:/bin LLM_HOST_PROFILE="asus-n1n-rtx-spark" \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        bash -c 'source "$1"; tac_host_profile_apply; printf "%s|%s\n" \
            "$LLM_REGISTRY" "$LLM_STATE_DIR"' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "/home/wayne/models/active/models.conf|/home/wayne/models/.llm" ]
}

@test "with no profile the registry and default pointer derive from a ~/.llm state dir" {
    # The generic default: LLM_STATE_DIR=~/.llm, and LLM_REGISTRY / LLM_DEFAULT_FILE
    # derive from it when no profile names its own.  Catches: a hardcoded ~/.llm that
    # ignores the moved state dir, or the derived paths not following LLM_STATE_DIR.
    run env -i HOME=/home/wayne PATH=/usr/bin:/bin TAC_HOST_FACTS_OVERRIDE="x86_64 0 0" \
        TAC_HOST_PROFILE_FILE="$BATS_TEST_TMPDIR/none" \
        bash -c 'source "$1" >/dev/null 2>&1; printf "%s|%s|%s\n" \
            "$LLM_REGISTRY" "$LLM_DEFAULT_FILE" "$LLM_STATE_DIR"' \
        _ "$REPO_ROOT/scripts/01-constants.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "/home/wayne/.llm/models.conf|/home/wayne/.llm/default_model.conf|/home/wayne/.llm" ]
}

@test "an exported LLM_REGISTRY and LLM_STATE_DIR survive the profile apply" {
    # Catches: the apply CLEARING the paths before 01-constants:407-409 can honour them.
    # Measured 2026-11-18 — every hermetic case that exported LLM_REGISTRY to sandbox the
    # registry wrote the live store instead (fixture backups accumulated in
    # ~/models/.llm/backups), and a one-row probe overwrote ~/models/active/models.conf.
    # A fixture that cannot redirect the registry cannot be hermetic (AGENTS.md §4).
    run env -i HOME=/home/wayne PATH=/usr/bin:/bin LLM_HOST_PROFILE="asus-n1n-rtx-spark" \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        LLM_REGISTRY="$BATS_TEST_TMPDIR/sandbox.conf" \
        LLM_STATE_DIR="$BATS_TEST_TMPDIR/state" \
        bash -c 'source "$1"; tac_host_profile_apply; printf "%s|%s\n" \
            "$LLM_REGISTRY" "$LLM_STATE_DIR"' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "$BATS_TEST_TMPDIR/sandbox.conf|$BATS_TEST_TMPDIR/state" ]
}

@test "a sandboxed LLM_STATE_DIR carries the derived registry and default pointer" {
    # Catches: the derivation ignoring the caller's state dir, so a test that redirects
    # the state dir still writes the box's own registry and default pointer.
    run env -i HOME=/home/wayne PATH=/usr/bin:/bin TAC_HOST_FACTS_OVERRIDE="x86_64 0 0" \
        TAC_HOST_PROFILE_FILE="$BATS_TEST_TMPDIR/none" \
        LLM_STATE_DIR="$BATS_TEST_TMPDIR/state" \
        bash -c 'source "$1" >/dev/null 2>&1; printf "%s|%s\n" \
            "$LLM_REGISTRY" "$LLM_DEFAULT_FILE"' _ "$REPO_ROOT/scripts/01-constants.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "$BATS_TEST_TMPDIR/state/models.conf|$BATS_TEST_TMPDIR/state/default_model.conf" ]
}

@test "the intel profile keeps the derived dirs, the mount test and private VRAM" {
    # Control: nothing about this box's store or memory model changes.  The dirs stay
    # unset here so 01-constants derives <root>/active; the mount test stays on.
    run env -i HOME=/home/wayne PATH=/usr/bin:/bin LLM_HOST_PROFILE="intel-xe-cuda" \
        TAC_HOST_FACTS_OVERRIDE="x86_64 1 1" \
        bash -c 'source "$1"; tac_host_profile_apply; printf "[%s]|%s|%s\n" \
            "${LLAMA_MODEL_DIR:-}" "$TAC_HOST_PROFILE_MODEL_STORE_IS_MOUNT" \
            "$TAC_HOST_PROFILE_SHARED_MEMORY"' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "[]|1|0" ]
}

@test "store readiness asks the question the store's shape answers" {
    # A plain directory is ready when it exists; a mount is only ready when it IS a
    # mountpoint.  Catches: the old unconditional mountpoint test refusing a store
    # that is simply a directory (measured on the arm64 box).
    run bash -c 'source "$1" >/dev/null 2>&1
        d="$(mktemp -d)"
        __tac_model_store_ready "$d" 0; a=$?
        __tac_model_store_ready "$d/nope" 0; b=$?
        __tac_model_store_ready "$d" 1; c=$?
        rmdir "$d"
        printf "%s%s%s\n" "$a" "$b" "$c"' _ "$REPO_ROOT/scripts/01-constants.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "011" ]   # a plain dir is NOT a mountpoint: the mount test must say so
}

@test "GPU pool: the card's figure stands even on a unified host, and TAC_HOST_GPU_POOL_BYTES wins" {
    # Criterion (2026-11-03): the pool is a MEASURED, per-boot fact, never RAM and never
    # a constant. Two boots hours apart on this box measured 81920 MiB against 46.5 GB of
    # Windows RAM, then 98304 MiB against 30.5 GB — the OS/GPU split MOVES — and torch
    # reported 110.5 GiB, above the card, so the card is the conservative bound.
    # This REPLACES the old "clamps the card's figure to physical RAM" case: that clamp
    # capped sizing at guest MemTotal (29.8 GiB on the second boot) and hid ~66 GiB.
    # Fails if: the RAM clamp returns, the card is ignored, or the exported pool loses to
    # the nvidia-smi read (which would make the per-boot cache pointless).
    local fn="$BATS_TEST_TMPDIR/sizing.sh"
    awk '/^function __tac_ram_total_bytes\(\)/,/^}/' "$REPO_ROOT/scripts/11d-llm-gpu.sh" > "$fn"
    awk '/^function __tac_vram_total_bytes\(\)/,/^}/' "$REPO_ROOT/scripts/11d-llm-gpu.sh" >> "$fn"
    grep -q 'TAC_HOST_GPU_POOL_BYTES' "$fn" || { echo "FAIL: function not extracted"; return 1; }

    local stub="$BATS_TEST_TMPDIR/cardbin"
    mkdir -p "$stub"
    printf '#!/bin/sh\nprintf "98304\\n"\n' > "$stub/nvidia-smi"
    chmod +x "$stub/nvidia-smi"

    # A unified host with 4 GiB of RAM must still size against the card's 98304 MiB.
    # The profile's pool is UNSET here: this assertion is the card arm of the precedence,
    # and tools/host-profile.sh exports the measured pool into any shell it is sourced in
    # (72 GiB on the 2026-11-04 boot), which would otherwise answer instead of the stub
    # and make this pass or fail on the box's current carve rather than on the rule.
    run env -u TAC_HOST_GPU_POOL_BYTES PATH="$stub:$PATH" \
        TAC_HOST_RAM_TOTAL_BYTES=$((4 * 1024 * 1024 * 1024)) \
        TAC_HOST_PROFILE_SHARED_MEMORY=1 bash -c 'source "$1"; __tac_vram_total_bytes' _ "$fn"
    [ "$status" -eq 0 ]
    [ "$output" = "$((98304 * 1048576))" ]

    # The profile's per-boot measurement wins over the card, with the card nowhere near.
    run env PATH="$stub:$PATH" TAC_HOST_GPU_POOL_BYTES="$((96 * 1024 * 1024 * 1024))" \
        bash -c 'source "$1"; __tac_vram_total_bytes' _ "$fn"
    [ "$status" -eq 0 ]
    [ "$output" = "$((96 * 1024 * 1024 * 1024))" ]
}

@test "GPU inventory: every profile's declared count matches its iGPU flag" {
    # Catches: a profile that grows an iGPU, or a second card, without stating how many
    # devices that means.  The XPS carried TAC_HOST_PROFILE_XE=1 with nothing saying "two
    # GPUs", so a reader had to infer the count from the presence of a label, and shared
    # code that assumed one card had no fact to contradict it.
    #
    # The invariant, for the boxes this repo serves: an iGPU is one more device.  A third
    # box that breaks it should fail here and be a decision, not a silent pass.
    local _conf _out _id _count _xe
    for _conf in "$REPO_ROOT"/config/hosts.d/*.conf; do
        # The ASUS quant guide lives in hosts.d and is not a profile (it has no ID).
        grep -q 'TAC_HOST_PROFILE_ID=' "$_conf" || continue
        # Sourced under env -i: an inherited export would answer for the conf.
        _out="$(env -i HOME="$HOME" PATH=/usr/bin:/bin bash -c \
            '. "$1"; printf "%s|%s|%s\n" "${TAC_HOST_PROFILE_ID:-}" \
                                   "${TAC_HOST_GPU_COUNT:-}" "${TAC_HOST_PROFILE_XE:-0}"' \
            _ "$_conf")" || { echo "FAIL: $_conf did not source cleanly"; return 1; }
        IFS='|' read -r _id _count _xe <<< "$_out"
        [[ "$_count" =~ ^[0-9]+$ ]] \
            || { echo "FAIL: $_id declares no numeric TAC_HOST_GPU_COUNT"; return 1; }
        [ "$_count" -eq $(( 1 + _xe )) ] \
            || { echo "FAIL: $_id says GPU_COUNT=$_count with XE=$_xe (an iGPU is one more device)"; return 1; }
        # `:=` is how the confs declare it, so match the separator rather than the name
        grep -qE 'TAC_HOST_CUDA_GPU_INDEX(:|=)' "$_conf" \
            || { echo "FAIL: $_id declares no TAC_HOST_CUDA_GPU_INDEX"; return 1; }
    done
}

@test "OpenCL lane: every profile states the switch, and only an Xe box turns it on" {
    # Catches: a profile that serves an iGPU but leaves llm-build no way to build its tree,
    # or a CUDA-only box silently growing an OpenCL step.  The XPS declares enable=1 with
    # dir/target/adreno; the ASUS declares 0 and no dir at all.
    local _conf _out _id _xe _en _dir _adreno _target
    for _conf in "$REPO_ROOT"/config/hosts.d/*.conf; do
        grep -q 'TAC_HOST_PROFILE_ID=' "$_conf" || continue
        _out="$(env -i HOME="$HOME" PATH=/usr/bin:/bin bash -c \
            '. "$1"; printf "%s|%s|%s|%s|%s|%s\n" "${TAC_HOST_PROFILE_ID:-}" "${TAC_HOST_PROFILE_XE:-0}" \
                 "${LLAMA_OPENCL_ENABLE:-}" "${LLAMA_OPENCL_DIR:-}" "${LLAMA_OPENCL_ADRENO:-}" \
                 "${LLAMA_OPENCL_TARGET:-}"' \
            _ "$_conf")" || { echo "FAIL: $_conf did not source cleanly"; return 1; }
        IFS='|' read -r _id _xe _en _dir _adreno _target <<< "$_out"

        [ "$_en" = "0" ] || [ "$_en" = "1" ] \
            || { echo "FAIL: $_id declares no LLAMA_OPENCL_ENABLE (found '${_en}')"; return 1; }
        # The switch must agree with the hardware the profile declares.
        [ "$_en" = "$_xe" ] \
            || { echo "FAIL: $_id says XE=$_xe but LLAMA_OPENCL_ENABLE=$_en"; return 1; }
        if [ "$_en" = "1" ]; then
            [ -n "$_dir" ] || { echo "FAIL: $_id enables OpenCL with no LLAMA_OPENCL_DIR"; return 1; }
            [ "$_adreno" = "0" ] || [ "$_adreno" = "1" ] \
                || { echo "FAIL: $_id has no valid LLAMA_OPENCL_ADRENO ('${_adreno}')"; return 1; }
            [[ "$_target" =~ ^[0-9]+$ ]] \
                || { echo "FAIL: $_id has no numeric LLAMA_OPENCL_TARGET ('${_target}')"; return 1; }
            # The RPATH pins the configure path, so the tree name must be stable, not a
            # scratch name the next build would have to guess.
            [[ "$_dir" == */build-opencl ]] \
                || { echo "FAIL: $_id's OpenCL dir '${_dir}' is not a build-opencl tree"; return 1; }
        fi
    done
}

@test "GPU pool: two NVIDIA devices with no declared index REFUSES instead of taking the first" {
    # Catches the `head -1` this replaced: on a two-card box the pool sized against
    # whichever nvidia-smi happened to list first, and nothing said so.  TAC_STATE_DIR is
    # redirected because the real function caches its answer per boot and a warm cache
    # would answer instead of the stub.
    local stub="$BATS_TEST_TMPDIR/twocard" st="$BATS_TEST_TMPDIR/state-two"
    mkdir -p "$stub" "$st"
    printf '#!/bin/sh\nprintf "4096\\n24576\\n"\n' > "$stub/nvidia-smi"
    chmod +x "$stub/nvidia-smi"
    run env -u TAC_HOST_CUDA_GPU_INDEX TAC_STATE_DIR="$st" PATH="$stub:$PATH" \
        bash -c 'source "$1"; tac_host_gpu_pool_bytes' _ "$REPO_ROOT/tools/host-profile.sh"
    [ "$status" -ne 0 ]
    [[ "$output" == *"TAC_HOST_CUDA_GPU_INDEX"* ]]
}

@test "GPU pool: the declared index selects the device" {
    # Catches an index that is accepted but ignored — the guess would come back, just
    # with a declaration printed beside it.
    local stub="$BATS_TEST_TMPDIR/twocard2" st="$BATS_TEST_TMPDIR/state-two-b"
    mkdir -p "$stub" "$st"
    printf '#!/bin/sh\nprintf "4096\\n24576\\n"\n' > "$stub/nvidia-smi"
    chmod +x "$stub/nvidia-smi"
    run env TAC_HOST_CUDA_GPU_INDEX=1 TAC_STATE_DIR="$st" PATH="$stub:$PATH" \
        bash -c 'source "$1"; tac_host_gpu_pool_bytes' _ "$REPO_ROOT/tools/host-profile.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "$(( 24576 * 1048576 ))" ]
}

# NOTE ON THE UNREADABLE-CARD STUB (2026-10-30).  The stub is re-prepended AFTER
# env.sh is sourced, not only passed in the environment.  env.sh puts WSL's
# /usr/lib/wsl/lib on the front of PATH so CUDA works, and on the arm64 box that
# directory contains the REAL nvidia-smi — so a stub placed before $PATH was silently
# shadowed, the card answered 81920 MiB, and the case reported an invented 80 GB
# budget as the recommender's fault.  On the x86 box there is no such directory and
# the case passed, which is exactly how a cross-box test lies.  Prepending after the
# source makes "the card cannot answer" true on both boxes.
@test "the recommender refuses to rank when the card cannot answer and no fallback exists" {
    # Catches: an invented card size on a box this repo has never measured — a 4 GB
    # ranking hides models the card can hold and recommends ones it cannot, and
    # nothing in the output would say the size was guessed.  The fixture is a profile
    # with NEITHER a fallback NOR shared memory, which is the only shape that has no
    # honest ceiling at all.
    local prof="$BATS_TEST_TMPDIR/profiles"
    mkdir -p "$prof"
    cat > "$prof/bare.conf" <<'PROFILE'
TAC_HOST_PROFILE_ID="bare"
TAC_HOST_PROFILE_ARCH="x86_64"
TAC_HOST_PROFILE_CUDA=0
: "${VRAM_TOTAL_BYTES_FALLBACK:=0}"
PROFILE
    local stub="$BATS_TEST_TMPDIR/nosmi"
    mkdir -p "$stub"
    printf '#!/bin/sh\nexit 1\n' > "$stub/nvidia-smi"
    chmod +x "$stub/nvidia-smi"
    printf '#|name|file\n' > "$BATS_TEST_TMPDIR/registry.conf"
    run env -u TAC_HOST_GPU_POOL_BYTES LLM_HOST_PROFILE="bare" TAC_HOST_PROFILE_DIR="$prof" \
        TAC_HOST_FACTS_OVERRIDE="x86_64 0 0" PATH="$stub:$PATH" \
        TAC_CACHE_DIR="$BATS_TEST_TMPDIR/cache" TAC_STATE_DIR="$BATS_TEST_TMPDIR/state-bare" \
        bash -c 'source "$1" >/dev/null 2>&1; PATH="$2:$PATH"; \
                 export LLM_REGISTRY="$3"; model-recommend general' \
        _ "$REPO_ROOT/env.sh" "$stub" "$BATS_TEST_TMPDIR/registry.conf"
    [ "$status" -eq 1 ]
    [[ "$output" == *"UNKNOWN"* ]]
}

@test "an inherited keep-list is cleared, so a renamed lane cannot leave it inert" {
    # Measured 2026-11-05 17:20 — a shell still exported the PRE-RENAME embedding unit,
    # host-profile did not clear LLAMA_LANE_KEEP_UNITS, the lane table refreshed around
    # it, and `model use 1` therefore stopped the embedding lane: the always-on guard
    # matched nothing and said nothing.  Catches: the keep list staying out of the clear
    # set while LLAMA_LANE_SPECS is refreshed — the two must move together.
    run env LLM_HOST_PROFILE="asus-n1n-rtx-spark" TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        LLAMA_LANE_KEEP_UNITS="llama-cuda-embeddinggemma-embed.service" \
        bash -c 'source "$1"; tac_host_profile_apply; printf "%s" "${LLAMA_LANE_KEEP_UNITS:-}"' \
        _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "llama-cuda-qwen3embedding-embed.service" ] \
        || { echo "a parent's keep list survived the profile apply: '$output'"; return 1; }
}

@test "a unified host with an unreadable card sizes to its per-boot pool, never to RAM" {
    # Criterion (2026-11-03, replaces "sizes to RAM"): RAM is NOT the pool. The pool is
    # the card's figure, measured once per boot and exported as TAC_HOST_GPU_POOL_BYTES
    # — so an unreadable card in a LATER shell still has an honest ceiling, and a box
    # with neither reading reports UNKNOWN rather than inventing one from MemTotal
    # (which is only a .wslconfig value: 29.8 GiB on the 2026-11-03 boot).
    # Fails if: the RAM clamp returns, or a missing pool silently becomes a number.
    local stub="$BATS_TEST_TMPDIR/nosmi2"
    mkdir -p "$stub"
    printf '#!/bin/sh\nexit 1\n' > "$stub/nvidia-smi"
    chmod +x "$stub/nvidia-smi"
    printf '#|name|file\n' > "$BATS_TEST_TMPDIR/registry2.conf"

    run env LLM_HOST_PROFILE="asus-n1n-rtx-spark" TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        TAC_HOST_RAM_TOTAL_BYTES=$((4 * 1024 * 1024 * 1024)) \
        TAC_HOST_GPU_POOL_BYTES=$((76800 * 1048576)) PATH="$stub:$PATH" \
        TAC_CACHE_DIR="$BATS_TEST_TMPDIR/cache2" TAC_STATE_DIR="$BATS_TEST_TMPDIR/state-uni" \
        bash -c 'source "$1" >/dev/null 2>&1; PATH="$2:$PATH"; \
                 export LLM_REGISTRY="$3"; model-recommend general' \
        _ "$REPO_ROOT/env.sh" "$stub" "$BATS_TEST_TMPDIR/registry2.conf"
    [ "$status" -eq 0 ]
    # 75 GiB of pool, NOT the 4 GiB of RAM the old clamp would have used.
    [[ "$output" == *"75GB"* ]]
    [[ "$output" != *"4GB"* ]]
}

@test "the installer links all four lanes on this box's own profile" {
    # Control for the case above: the filter must not drop this box's lanes, or the
    # next fresh install here comes up with no resident model at all.
    install_stub_env
    run env HOME="$INSTALL_HOME" PATH="$STUB_DIR:$PATH" LLM_HOST_PROFILE="intel-xe-cuda" \
        bash "$REPO_ROOT/install.sh"
    [ "$status" -eq 0 ]
    local unit_dir="$INSTALL_HOME/.config/systemd/user"
    [ -e "$unit_dir/llama-xe-minicpm5-1b-chat.service" ]
    [ -e "$unit_dir/llama-xe-embeddinggemma-embed.service" ]
    [ -e "$unit_dir/llama-xe-llama32-3b-chat.service" ]
    [ -e "$unit_dir/llama-cuda-llama32-3b-chat.service" ]
    # The CPU tier was retired on 2026-12-04 (weights gone, and no CPU serving on this
    # box).  Catches: a reinstated template being linked back without the decision.
    [ ! -e "$unit_dir/llama-cpu-qwen25-3b-chat.service" ]
}

@test "the autotune census names exactly LLAMA_LANE_SPECS minus LLAMA_LANE_KEEP_UNITS" {
    # Catches: the census drifting from the rule its own config comment states --
    #   "the two lists must name the same lanes minus LLAMA_LANE_KEEP_UNITS".
    #
    # WHY THIS CASE EXISTS.  That rule was prose and nothing asserted it, so it was
    # missed TWICE in consecutive fixes, in opposite directions:
    #   3639f014 (2026-11-14) added the measure lane to LLAMA_LANE_SPECS and forgot the
    #     census -> measure was a permanent `unlisted-holder` on every boot.
    #   dcd9a025 (2026-11-15) added measure to the census but KEPT embed -> the census
    #     then named a KEEP unit.  The clean-room at bin/_tac-bin-lib.sh:1298 stops every
    #     census tenant, so that fix would have stood down the always-on embedding lane
    #     that backs memory search, to free VRAM the drain was told to keep.
    # A comment cannot fail.  This can.
    #
    # It reads the profile the way the code reads it -- source it, apply it -- rather than
    # grepping the conf, so a value arriving from a different assignment still counts.
    run env LLM_HOST_PROFILE="asus-n1n-rtx-spark" TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        bash -c 'source "$1"; tac_host_profile_apply
            # LLAMA_LANE_SPECS is pipe-delimited (unit|port); the census and KEEP are
            # space-delimited unit lists.  Normalise all three to one unit per line,
            # sorted, so the comparison is on the SET and not on ordering or syntax.
            specs=$(printf "%s\n" "$LLAMA_LANE_SPECS" | awk -F"|" "NF{print \$1}")
            keep=$(printf "%s\n" "${LLAMA_LANE_KEEP_UNITS:-}" | tr " " "\n" | grep -c . || true)
            census=$(printf "%s\n" "${LLM_AUTOTUNE_CENSUS:-}" | tr " " "\n" | grep -c . || true)
            expected=$(printf "%s\n" "$specs" | grep . | while read -r u; do
                in_keep=0
                for k in ${LLAMA_LANE_KEEP_UNITS:-}; do
                    [ "$u" = "$k" ] && in_keep=1
                done
                [ "$in_keep" -eq 0 ] && printf "%s\n" "$u"
            done | sort)
            actual=$(printf "%s\n" "${LLM_AUTOTUNE_CENSUS:-}" | tr " " "\n" | grep . | sort)
            if [ "$expected" != "$actual" ]; then
                printf "CENSUS DRIFT\n"
                printf "  expected (SPECS - KEEP):\n%s\n" "$expected" | sed "s/^/    /"
                printf "  actual   (LLM_AUTOTUNE_CENSUS):\n%s\n" "$actual" | sed "s/^/    /"
                printf "  keep (%s unit(s)): %s\n" "$keep" "${LLAMA_LANE_KEEP_UNITS:-}"
                printf "  census (%s unit(s)): %s\n" "$census" "${LLM_AUTOTUNE_CENSUS:-}"
                exit 1
            fi
            printf "ok\n"' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "ok" ]
}

@test "no host profile names a LLAMA_LANE_KEEP_UNITS unit in its autotune census" {
    # The subset of the rule above that is dangerous rather than merely untidy, applied to
    # EVERY shipped profile so a second box cannot acquire the same fault unobserved.
    #
    # Naming a KEEP unit in the census is not a drift, it is an eviction order: the
    # clean-room stops every census tenant, and LLAMA_LANE_KEEP_UNITS exists precisely to
    # say which lanes a VRAM drain must NOT stand down.
    for conf in "$PROFILE_DIR"/*.conf; do
        # Values are read by sourcing in a subshell with the file's own indirection
        # (': "${VAR:=...}"') honoured, so a default is the value tested.
        run bash -c '
            LLAMA_LANE_SPECS=""; LLAMA_LANE_KEEP_UNITS=""; LLM_AUTOTUNE_CENSUS=""
            # shellcheck source=/dev/null
            . "$1" >/dev/null 2>&1 || true
            for k in ${LLAMA_LANE_KEEP_UNITS:-}; do
                for c in ${LLM_AUTOTUNE_CENSUS:-}; do
                    [ "$k" = "$c" ] && printf "%s\n" "$k"
                done
            done' _ "$conf"
        if [ -n "$output" ]; then
            echo "FAIL: ${conf##*/} names KEEP unit(s) in its census: $output"
            echo "  A census tenant is STOPPED by the clean-room; a KEEP unit must survive."
            return 1
        fi
    done
}

@test "each profile exports its own LLAMA_MAX_PROBE_CTX and lets an explicit ceiling win" {
    # Criterion (tools/host-profile.sh v24, 2026-12-20): the confs declare the ceiling
    # with `:=`, so an explicit caller value is honoured and the profile's own default
    # applies only when none was given.  v19 cleared the inherited value instead, which
    # made a selftest fixture unable to pin the ceiling once the ASUS profile raised it
    # to 1,048,576 -- so this case used to assert the clearing and now asserts v24's
    # contract both ways.
    run env -u LLAMA_MAX_PROBE_CTX LLM_HOST_PROFILE="asus-n1n-rtx-spark" \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        bash -c 'source "$1"; tac_host_profile_apply; bash -c "printf \"%s\" \"\${LLAMA_MAX_PROBE_CTX:-}\""' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "1048576" ]

    run env LLAMA_MAX_PROBE_CTX="123456" LLM_HOST_PROFILE="asus-n1n-rtx-spark" \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        bash -c 'source "$1"; tac_host_profile_apply; bash -c "printf \"%s\" \"\${LLAMA_MAX_PROBE_CTX:-}\""' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "123456" ]

    run env -u LLAMA_MAX_PROBE_CTX LLM_HOST_PROFILE="intel-xe-cuda" \
        TAC_HOST_FACTS_OVERRIDE="x86_64 1 1" \
        bash -c 'source "$1"; tac_host_profile_apply; bash -c "printf \"%s\" \"\${LLAMA_MAX_PROBE_CTX:-}\""' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "65536" ]

    run env LLAMA_MAX_PROBE_CTX="123456" LLM_HOST_PROFILE="intel-xe-cuda" \
        TAC_HOST_FACTS_OVERRIDE="x86_64 1 1" \
        bash -c 'source "$1"; tac_host_profile_apply; bash -c "printf \"%s\" \"\${LLAMA_MAX_PROBE_CTX:-}\""' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "123456" ]
}

@test "each profile exports its own LLAMA_CTX_WINDOW and LLAMA_MAX_CTX_SIZE and clears inherited values" {
    # Catches: a serving-window fact left out of the cleared/exported set, so a parent
    # shell's window (or the other box's) silently wins over the profile's own.
    run env LLM_HOST_PROFILE="asus-n1n-rtx-spark" \
        LLAMA_CTX_WINDOW="4096" LLAMA_MAX_CTX_SIZE="8192" \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        bash -c 'source "$1"; tac_host_profile_apply; bash -c "printf \"%s|%s\" \"\${LLAMA_CTX_WINDOW:-}\" \"\${LLAMA_MAX_CTX_SIZE:-}\""' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "131072|1048576" ]

    run env LLM_HOST_PROFILE="intel-xe-cuda" \
        LLAMA_CTX_WINDOW="131072" LLAMA_MAX_CTX_SIZE="262144" \
        TAC_HOST_FACTS_OVERRIDE="x86_64 1 1" \
        bash -c 'source "$1"; tac_host_profile_apply; bash -c "printf \"%s|%s\" \"\${LLAMA_CTX_WINDOW:-}\" \"\${LLAMA_MAX_CTX_SIZE:-}\""' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "20480|65536" ]
}

@test "applying a profile clears stale Basalt, baseline and CUDA-arch facts" {
    # Dell audit: the clear/export lists omitted BASALT_*, the baseline model
    # and the CUDA arch facts, so a parent shell's ASUS values survived the
    # Dell profile's := and described the wrong box.
    run env LLM_HOST_PROFILE="intel-xe-cuda" TAC_HOST_FACTS_OVERRIDE="x86_64 1 1" \
        BASALT_ENABLE=1 BASALT_BIN=/stale/basalt BASALT_PACK=/stale/pack \
        TAC_HOST_BASELINE_MODEL=cuda-qwen4-35b-a3b/qwen4-35b-a3b \
        LLAMA_CUDA_ARCH=121a-real LLAMA_CUDA_FA_QUANTS=all \
        bash -c 'source "$1"; tac_host_profile_apply; printf "%s|%s|%s|%s|%s|%s\n" \
            "$BASALT_ENABLE" "${BASALT_BIN:-}" "${BASALT_PACK:-}" \
            "$TAC_HOST_BASELINE_MODEL" "$LLAMA_CUDA_ARCH" "${LLAMA_CUDA_FA_QUANTS:-}"' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "0|||cuda-llama32-3b/llama32|86|" ]
}

@test "explicit BASALT_BIN/BASALT_PACK survive the ASUS profile; defaults otherwise" {
    # Catches: clearing the caller PATH overrides (v25) so the profile's
    # real engine/pack silently replaced an explicit value — a missing-
    # binary refusal case then proceeded toward the window on the ASUS.
    # The Dell case above still drops them (BASALT_ENABLE=0).
    run env LLM_HOST_PROFILE="asus-n1n-rtx-spark" TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        BASALT_BIN=/explicit/basalt BASALT_PACK=/explicit/pack.basalt \
        bash -c 'source "$1"; tac_host_profile_apply; printf "%s|%s|%s\n" \
            "$BASALT_ENABLE" "$BASALT_BIN" "$BASALT_PACK"' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "1|/explicit/basalt|/explicit/pack.basalt" ]

    run env -u BASALT_BIN -u BASALT_PACK \
        LLM_HOST_PROFILE="asus-n1n-rtx-spark" TAC_HOST_FACTS_OVERRIDE="aarch64 1 0" \
        bash -c 'source "$1"; tac_host_profile_apply; printf "%s|%s\n" \
            "${BASALT_BIN##*/}" "${BASALT_PACK##*/}"' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "basalt|Qwen4-35B-A3B-NVFP4.basalt" ]
}

#!/usr/bin/env bats
# ==============================================================================
# Unit — a systemd/*.conf source declares its own drop-in destinations, and
# install.sh installs THOSE instead of linking the .conf as a unit
# ==============================================================================
# WHY (card SYSTEMD-DROPIN-INSTALL-001, 2026-10-24): install.sh's user-unit loop skipped
# only directories, so every `systemd/*.conf` was symlinked into ~/.config/systemd/user/
# as a non-unit stray — which systemd ignores in silence, so nothing ever complained —
# while the drop-in destination each file documents was never created. A fresh box
# therefore got the strays and NONE of the settings the four .conf files carry (CPU
# isolation during autotune, the quiet-fleet gate, the node stop budget, CI isolation),
# and the installer still exited 0 printing a success line per file.
#
# The rule these cases pin: a .conf declares its own destinations on
# `# install-dropin: <unit> <name>` lines (`system/<unit> <name>` = root-owned), the
# installer reads them, and a .conf that declares nothing is reported rather than passed
# over. The end-to-end cases are the load-bearing ones — a grep for the parser would
# still pass if the parser were never called.
#
# Hermetic: every case runs against a temp HOME with `systemctl` and `sudo` stubbed.
# The sudo stub matters: `sudo -n true` SUCCEEDS on this box (measured 2026-10-24), so an
# unstubbed run would really copy units into /etc and enable them.
setup() {
    # -P: the case compares readlink -f output with $REPO_ROOT, and install.sh
    # writes canonical targets (its own REPO is `pwd -P`), so a symlinked root
    # would never compare equal.
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd -P)"
    FAKE_HOME="$BATS_TEST_TMPDIR/home"
    STUB_DIR="$BATS_TEST_TMPDIR/stubs"
    mkdir -p "$FAKE_HOME" "$STUB_DIR"
    # A runner drop-in is installed only where its unit is (install.sh v1.23), so the search
    # path is pinned to an EMPTY directory here: without that the answer would be this box's
    # own /etc/systemd/system, and the cases below would assert the machine they run on.
    UNIT_DIR="$BATS_TEST_TMPDIR/units"
    mkdir -p "$UNIT_DIR"
    export TAC_UNIT_DIRS="$UNIT_DIR"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$STUB_DIR/systemctl"
    printf '#!/usr/bin/env bash\nexit 1\n' > "$STUB_DIR/sudo"
    chmod +x "$STUB_DIR/systemctl" "$STUB_DIR/sudo"
}

# run_installer — runs install.sh against the temp HOME with the stubs first on PATH.
# LLM_HOST_PROFILE pins the box: the temp HOME has no ~/.llm/host-profile, so the
# installer would fall back to DETECTION, and detection only finds a profile whose
# facts match. On the arm64 CI runner (arch=aarch64 cuda=0 render=1) nothing matches
# and install.sh correctly refuses — which made the three cases below assert the
# runner's hardware rather than the drop-in logic. All but one drop-in are `any`-owned, so a
# pinned profile exercises the same code (the one profile-owned drop-in,
# llama-lane-retry-basalt-primary.conf, is asserted separately below); the other installer cases in
# 74-host-profiles.bats pin theirs the same way.
run_installer() {
    run env HOME="$FAKE_HOME" PATH="$STUB_DIR:$PATH" LLM_HOST_PROFILE="intel-xe-cuda" \
        bash "$REPO_ROOT/install.sh"
}

@test "drop-in sources: every systemd/*.conf declares a well-formed destination" {
    local f line name declared=0
    for f in "$REPO_ROOT"/systemd/*.conf
    do
        [ -f "$f" ] || continue
        declared=0
        while IFS= read -r line
        do
            declared=$((declared + 1))
            # Exactly two fields: the target unit (or `system/<unit>`) and the drop-in
            # file name. A third field means a malformed line the parser would skip, and
            # the setting it names would silently not be installed.
            if [[ ! "$line" =~ ^#\ install-dropin:\ [^[:space:]]+\ [^[:space:]]+$ ]]
            then
                echo "malformed directive in ${f##*/}: $line"
                return 1
            fi
            name="${line##* }"
            if [[ "$name" != *.conf ]]
            then
                echo "destination is not a .conf name in ${f##*/}: $name"
                return 1
            fi
        done < <(grep '^# install-dropin:' "$f")
        if [ "$declared" -eq 0 ]
        then
            echo "${f##*/} declares no '# install-dropin:' line, so install.sh installs it nowhere"
            return 1
        fi
    done
    # The four sources that exist today, named so a deletion is not a silent drop in
    # coverage. A NEW .conf needs no edit here: the loop above already demands its
    # declaration.
    for name in cpu-affinity-0-7.conf openclaw-node-stop-budget.conf \
                autotune-resume-quiet-fleet.conf runner-cpu-isolation.conf
    do
        [ -f "$REPO_ROOT/systemd/$name" ]
    done
}

@test "drop-in install: no .conf lands in the unit dir, and each declared target is created" {
    run_installer
    [ "$status" -eq 0 ]

    # The wart this card closes: a .conf is a drop-in SOURCE, never a unit.
    local stray found=0
    for stray in "$FAKE_HOME"/.config/systemd/user/*.conf
    do
        if [ -e "$stray" ] || [ -L "$stray" ]; then
            found=1
            echo "stray in the unit dir: $stray"
        fi
    done
    [ "$found" -eq 0 ]

    # The fix: the declared destinations exist, as REAL COPIES of the source.
    # Not links — OpenClaw's service installer refuses to rewrite a service
    # definition it finds behind one (SERVICE_DEFINITION_UNKNOWN: [symlink],
    # measured 2026-11-22 on openclaw-gateway.service.d/50-oom-score.conf), so
    # `openclaw gateway install --force` cannot proceed while a drop-in is a link.
    [ -f "$FAKE_HOME/.config/systemd/user/openclaw-node.service.d/10-stop-budget.conf" ]
    [ ! -L "$FAKE_HOME/.config/systemd/user/openclaw-node.service.d/10-stop-budget.conf" ]
    cmp -s "$REPO_ROOT/systemd/openclaw-node-stop-budget.conf" \
        "$FAKE_HOME/.config/systemd/user/openclaw-node.service.d/10-stop-budget.conf"
    [ -f "$FAKE_HOME/.config/systemd/user/autotune-resume.service.d/quiet-fleet.conf" ]
    [ ! -L "$FAKE_HOME/.config/systemd/user/autotune-resume.service.d/quiet-fleet.conf" ]

    # Units are still linked — the skip must not have swallowed the unit loop.
    [ -L "$FAKE_HOME/.config/systemd/user/openclaw-refresh-keys.service" ]

    # Root-owned destinations are NOT written when sudo cannot be had.  The main output no
    # longer dumps the commands — they moved behind `--print-sudo` on 2026-12-07, because a
    # wall of `sudo install` lines is paste-hostile in an interactive run — so the omission
    # is named here and the exact command is asserted on THAT output.
    #
    # The runner drop-ins are NOT in that output any more (v1.23): no runner unit exists in
    # the pinned search path, and a drop-in is only installed where its unit is. The skip is
    # named in the main output, with the unit, so a box that loses its runner drop-in can see
    # why. `user@1000.service` is not a runner declaration, so it stays listed unconditionally.
    [ ! -e "$FAKE_HOME/.config/systemd/user/actions.runner.waynegault-ubuntu-console.wsl-console-x64.service.d" ]
    [[ "$output" == *"system drop-ins NOT installed"* ]]
    [[ "$output" == *"actions.runner.waynegault-ubuntu-console.wsl-console-x64.service - unit not on this box"* ]]
    run env HOME="$FAKE_HOME" PATH="$STUB_DIR:$PATH" LLM_HOST_PROFILE="intel-xe-cuda" \
        bash "$REPO_ROOT/install.sh" --print-sudo
    [ "$status" -eq 0 ]
    [[ "$output" != *"/etc/systemd/system/actions.runner."* ]]
    [[ "$output" == *"/etc/systemd/system/user@1000.service.d/zz-openclaw-stop-timeout.conf"* ]]
}

@test "a runner drop-in is installed on the box that has the unit, and only for that unit" {
    # The Dell carries the X64 runners; this box has none. Point the search path at a
    # directory holding exactly one of the three declared runner units: that drop-in is
    # announced, the other two are not, and the skip names them.
    touch "$UNIT_DIR/actions.runner.waynegault-investigator.wsl-nightly.service"
    run env HOME="$FAKE_HOME" PATH="$STUB_DIR:$PATH" LLM_HOST_PROFILE="intel-xe-cuda" \
        bash "$REPO_ROOT/install.sh" --print-sudo
    [ "$status" -eq 0 ]
    [[ "$output" == *"/etc/systemd/system/actions.runner.waynegault-investigator.wsl-nightly.service.d/90-cpu-isolation.conf"* ]]
    [[ "$output" != *"wsl-console-x64.service.d"* ]]
    [[ "$output" != *"wsl-investigator.service.d"* ]]
}

# Measured 2026-12-11 on asus-n1n-rtx-spark: llama-cuda-qwen3coder-30b-chat was
# still ENABLED and took the card at login beside Qwen4, though the host conf has
# kept it out of LLAMA_LANE_SPECS since 2026-12-09 ("start it by hand only after
# stopping Qwen4").  Linking a unit is not a start decision; the enabled set has
# to follow the box profile.  What this case would catch: an installer that arms
# the primary lane but leaves a stale lane armed beside it.
@test "lane autostart: a profile lane outside the table is disabled, table lanes are not" {
    local _log="$BATS_TEST_TMPDIR/systemctl.log"
    : > "$_log"
    cat > "$STUB_DIR/systemctl" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$_log"
exit 0
STUB
    chmod +x "$STUB_DIR/systemctl"

    run env HOME="$FAKE_HOME" PATH="$STUB_DIR:$PATH" LLM_HOST_PROFILE="asus-n1n-rtx-spark" \
        bash "$REPO_ROOT/install.sh"
    [ "$status" -eq 0 ] || { echo "out: $output"; return 1; }

    grep -q 'disable llama-cuda-qwen3coder-30b-chat.service' "$_log" \
        || { echo "the unlisted lane was not disabled"; return 1; }
    [[ "$output" == *"llama-cuda-qwen3coder-30b-chat.service - disabled"* ]] \
        || { echo "out: $output"; return 1; }
    # A lane the profile DOES name keeps its boot state: the primary and the
    # always-on embedding lane are never disabled by this pass.
    ! grep -q 'disable llama-cuda-qwen4-35b-a3b-chat.service' "$_log" \
        || { echo "the primary lane was disabled"; return 1; }
    ! grep -q 'disable llama-cuda-qwen3embedding-embed.service' "$_log" \
        || { echo "the always-on embedding lane was disabled"; return 1; }
}

@test "drop-in install: a stray an older install created is removed, an operator's file is not" {
    mkdir -p "$FAKE_HOME/.config/systemd/user"
    ln -sfn "$REPO_ROOT/systemd/cpu-affinity-0-7.conf" \
        "$FAKE_HOME/.config/systemd/user/cpu-affinity-0-7.conf"
    # Control: this one does NOT point into the repo, so it belongs to the operator.
    printf '[Service]\nNice=5\n' > "$FAKE_HOME/.config/systemd/user/mine.conf"

    run_installer
    [ "$status" -eq 0 ]

    [ ! -L "$FAKE_HOME/.config/systemd/user/cpu-affinity-0-7.conf" ]
    [[ "$output" == *"removed stray"* ]]
    [ -f "$FAKE_HOME/.config/systemd/user/mine.conf" ]
}

# The defect this case names (measured 2026-11-22): every earlier install left the
# gateway's drop-ins as links, and OpenClaw's own installer then refused to proceed
# at all — so the box could not be re-installed while that link stood. A re-run has
# to REPLACE a link at the destination with a real file, and must not write through
# the link into the repo source on the way.
@test "drop-in install: an existing link at the destination is replaced, not written through" {
    local dest="$FAKE_HOME/.config/systemd/user/openclaw-node.service.d/10-stop-budget.conf"
    mkdir -p "$(dirname "$dest")"
    ln -sfn "$REPO_ROOT/systemd/openclaw-node-stop-budget.conf" "$dest"

    run_installer
    [ "$status" -eq 0 ]

    # Still a link means the installer wrote THROUGH it: openclaw would refuse the
    # service definition, and the "copy" would in fact be the repo source.
    [ ! -L "$dest" ]
    [ -f "$dest" ]
    cmp -s "$REPO_ROOT/systemd/openclaw-node-stop-budget.conf" "$dest"
}

@test "keeper: service+timer units are installed, the timer is NOT enabled" {
    # Wayne's decision (2026-12-26): install.sh installs both keeper
    # units so the keeper CAN be armed by name, and deliberately does
    # not enable the timer.  Checked on the ASUS that day the service
    # was linked but the timer was not (is-enabled: not-found).
    local _log="$BATS_TEST_TMPDIR/systemctl.log"
    : > "$_log"
    cat > "$STUB_DIR/systemctl" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$_log"
exit 0
STUB
    chmod +x "$STUB_DIR/systemctl"

    run_installer
    [ "$status" -eq 0 ] || { echo "out: $output"; return 1; }
    [ -L "$FAKE_HOME/.config/systemd/user/autotune-resume-keeper.service" ] \
        || { echo "keeper service not installed"; return 1; }
    [ -L "$FAKE_HOME/.config/systemd/user/autotune-resume-keeper.timer" ] \
        || { echo "keeper timer not installed"; return 1; }
    [[ "$output" == *"autotune-resume-keeper.timer - installed, deliberately NOT enabled"* ]] \
        || { echo "the not-enabled decision is not stated: $output"; return 1; }
    ! grep -q 'enable.*autotune-resume-keeper' "$_log" \
        || { echo "installer enabled the keeper: $(grep keeper "$_log")"; return 1; }
}

@test "drop-in install: an install-profile drop-in lands only on its own box" {
    # llama-lane-retry-basalt-primary.conf points the retry timer at the ASUS
    # Basalt boot lane.  On the Dell (intel-xe-cuda, run_installer's pin) that
    # unit does not exist, so installing it there would break the Dell's retry;
    # on the ASUS it must land.  Both directions are asserted: a gate that
    # skipped everywhere would pass the first half alone.
    run_installer
    [ "$status" -eq 0 ]
    [ ! -e "$FAKE_HOME/.config/systemd/user/llama-lane-retry.service.d/10-primary-lane.conf" ]
    [[ "$output" == *"skipped systemd/llama-lane-retry-basalt-primary.conf (belongs to profile: asus-n1n-rtx-spark)"* ]]

    run env HOME="$FAKE_HOME" PATH="$STUB_DIR:$PATH" LLM_HOST_PROFILE="asus-n1n-rtx-spark" \
        bash "$REPO_ROOT/install.sh"
    [ "$status" -eq 0 ]
    [ -f "$FAKE_HOME/.config/systemd/user/llama-lane-retry.service.d/10-primary-lane.conf" ]
    cmp -s "$REPO_ROOT/systemd/llama-lane-retry-basalt-primary.conf" \
        "$FAKE_HOME/.config/systemd/user/llama-lane-retry.service.d/10-primary-lane.conf"
    # And the Basalt boot lane unit itself is linked on its own box.
    [ -L "$FAKE_HOME/.config/systemd/user/llama-basalt-abliterated-chat.service" ]
}

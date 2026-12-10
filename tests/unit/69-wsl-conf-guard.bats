#!/usr/bin/env bats
# ==============================================================================
# Unit — scripts/14-wsl-extras.sh: __tac_ensure_wsl_conf
# ==============================================================================
# WHY THIS EXISTS.  /etc/wsl.conf is the only carrier of `[boot] systemd=true`, so a
# truncation there boots the box with WSL's own init and NOTHING supervised (measured
# 2026-10-08: Gateway, 36 user units and three CI listeners all down, and no systemd
# meant no loopback0 either).  The guard added for it (commit 6e0b4503) was proved once
# by hand and never committed as a test, and on 2026-10-22 it failed twice over, in
# every interactive shell on this distro:
#
#   1. It required one FIXED value (`generateResolvConf = false`) while the live file
#      held `true` — set deliberately at 03:00 the same day with `dnsTunneling=true`,
#      where WSL MUST keep writing /etc/resolv.conf or DNS and the tailnet search
#      domain go stale.  So a correct file looked broken at every shell start.
#   2. Its before-copy was written as "$_conf.bak-<ts>", i.e. into root-owned /etc,
#      so a non-root shell could never create it.  The guard then aborted before
#      repairing anything, which is why the warning repeated instead of clearing.
#
# The expectations below come from that requirement — the three keys must survive, the
# before-copy must be readable by this user, and a correct file must be LEFT ALONE —
# not from the function's output.
#
# 2026-12-04: the contract grew the [automount] pair, `enabled = true` (what mounts /mnt/c)
# and `mountFsTab = false` (what stops WSL re-running mount -a over /etc/fstab before the
# network exists, which printed a CIFS failure at every boot on XPS15-9520).  Cases 6-9
# hold that pair: a file with the fleet keys but no [automount] must be repaired, `true`,
# `enabled = false` and keys under the wrong section must all be rejected, and a valid
# section spelled without the spaces around `=` must be left alone.
#
# FALSIFICATION.  Case 1 fails against the pre-fix guard (it warned on the live value
# and tried to repair it).  Case 2 fails against a guard pinned to either single value.
# Case 3 fails against a guard that silently does nothing, backs up into /etc, or drops
# the fleet-supervision keys.  Case 4 fails against one that writes an unparseable value
# straight back.  Case 5 fails against one that reports success for a file it never
# wrote.  Case 6 fails against the pre-2026-12-04 guard, which returns 0 silently and
# leaves the boot-time failure in place.  Case 7 fails against a check that only looks
# for the KEY.  Case 8 fails against a grep that matches anywhere in the file.  Case 9
# fails against a check that demands the canonical spacing and rewrites a file WSL
# already honours — the 2026-10-22 defect shape, a correct file read as broken.
#
# No /etc/wsl.conf is ever touched: TAC_WSL_CONF redirects the whole function.
# ==============================================================================

setup_file() {
    export REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
}

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export REPO_ROOT
    export HOME="$BATS_TEST_TMPDIR/home"
    export TAC_STATE_DIR="$BATS_TEST_TMPDIR/state"
    export TAC_WSL_CONF="$BATS_TEST_TMPDIR/wsl.conf"
    mkdir -p "$HOME" "$TAC_STATE_DIR"

    # shellcheck source=scripts/01-constants.sh
    source "$REPO_ROOT/scripts/01-constants.sh"

    # 01-constants.sh re-exports the REAL paths at source time, so a sandbox set only
    # above is a no-op — it must be re-asserted here or the guard writes live state.
    export HOME="$BATS_TEST_TMPDIR/home"
    export TAC_STATE_DIR="$BATS_TEST_TMPDIR/state"
    export TAC_WSL_CONF="$BATS_TEST_TMPDIR/wsl.conf"

    # Non-interactive, so 14-wsl-extras.sh's interactive guard returns immediately:
    # this defines the helpers and runs no side effects.
    # shellcheck source=scripts/14-wsl-extras.sh
    source "$REPO_ROOT/scripts/14-wsl-extras.sh"
}

# __no_passwordless_sudo — make `sudo -n` refuse, the shape of a box without passwordless
# sudo.  The guard asks `sudo -n true`; a stub that exits non-zero is that answer, and it
# keeps the suite hermetic on a box that really does have passwordless sudo (this one does).
__no_passwordless_sudo() {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    printf '#!/bin/sh\nexit 1\n' > "$BATS_TEST_TMPDIR/bin/sudo"
    chmod +x "$BATS_TEST_TMPDIR/bin/sudo"
    export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

# __passwordless_sudo — a `sudo -n` that accepts and can do the one privileged thing the
# repair needs: overwrite a mode-0444 file.  A test cannot really be root, so the stub
# lifts the owner write bit for the duration of the write and restores it after, which is
# the observable shape of "root wrote it, the file stays 0444 root:root".
__passwordless_sudo() {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/sudo" <<'STUB'
#!/bin/sh
[ "$1" = "-n" ] || exit 2
shift
_cmd=$1; shift
case $_cmd in
    true) exit 0 ;;
    cat)  exec cat "$@" ;;
    tee)
        _f=$1
        chmod u+w "$_f" || exit 1
        cat > "$_f"
        _rc=$?
        chmod u-w "$_f"
        exit $_rc
        ;;
    *) exit 127 ;;
esac
STUB
    chmod +x "$BATS_TEST_TMPDIR/bin/sudo"
    export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "wsl.conf guard: a correct file with generateResolvConf = true is silent and untouched" {
    # 2026-10-22: this exact file is what the box runs (dnsTunneling=true needs WSL to
    # own /etc/resolv.conf).  Silence and an unchanged mtime/content are the fix.
    cat > "$TAC_WSL_CONF" <<'EOF'
[network]
generateResolvConf = true
[boot]
systemd=true
[interop]
appendWindowsPath = false
[automount]
enabled = true
mountFsTab = false
EOF
    local before
    before=$(sha256sum "$TAC_WSL_CONF")

    run __tac_ensure_wsl_conf

    [ "$status" -eq 0 ]
    [ "$output" = "" ]
    [ "$(sha256sum "$TAC_WSL_CONF")" = "$before" ]
    [ ! -d "$TAC_STATE_DIR/backups" ]
}

@test "wsl.conf guard: generateResolvConf = false is also accepted (either value)" {
    # The value is a DNS policy choice, not an invariant: `false` is legitimate for an
    # operator-maintained /etc/resolv.conf.  Only the key's PRESENCE is required.
    cat > "$TAC_WSL_CONF" <<'EOF'
[network]
generateResolvConf = false
[boot]
systemd=true
[interop]
appendWindowsPath = false
[automount]
enabled = true
mountFsTab = false
EOF
    local before
    before=$(sha256sum "$TAC_WSL_CONF")

    run __tac_ensure_wsl_conf

    [ "$status" -eq 0 ]
    [ "$output" = "" ]
    [ "$(sha256sum "$TAC_WSL_CONF")" = "$before" ]
}

@test "wsl.conf guard: the truncated file is repaired, backed up where this user can write, and reported" {
    # The 2026-10-08 shape: a bare [network] block, both fleet keys gone.
    printf '[network]\n' > "$TAC_WSL_CONF"

    run __tac_ensure_wsl_conf

    [ "$status" -eq 0 ]
    grep -qx 'systemd=true' "$TAC_WSL_CONF"
    grep -qx 'appendWindowsPath = false' "$TAC_WSL_CONF"
    grep -qE '^generateResolvConf = (true|false)$' "$TAC_WSL_CONF"
    # The repair is a whole-file write, so it must carry the [automount] pair too —
    # otherwise repairing one truncation re-introduces the boot-time CIFS failure.
    grep -qx 'enabled = true' "$TAC_WSL_CONF"
    grep -qx 'mountFsTab = false' "$TAC_WSL_CONF"
    # [network] is regenerated, so the mirrored-mode loopback key must be written back
    # with it.  It moved out of .wslconfig's [wsl2] block on 2026-12-10 because WSL 3.0.5
    # does not read it there — every start logged Windows Event ID 0 "Unknown key
    # 'wsl2.hostAddressLoopback' in C:\Users\wayne\.wslconfig:7", so the setting was inert
    # while looking present.  A repair that omitted it would lose it the same silent way.
    grep -qx 'hostAddressLoopback = true' "$TAC_WSL_CONF"

    # The before-copy must exist somewhere this user owns.  Writing it beside the
    # target (root-owned /etc) is the defect that made the guard abort forever.
    local bak
    bak=$(find "$TAC_STATE_DIR/backups" -type f -name 'wsl.conf.bak-*')
    [ -n "$bak" ]
    [ "$(wc -l < "$bak")" -eq 1 ]
    grep -qx '\[network\]' "$bak"

    [[ "$output" == *"RESTORED"* ]]
    [[ "$output" == *"systemd=true"* ]]
    [[ "$output" == *"appendWindowsPath = false"* ]]
    [[ "$output" == *"$bak"* ]]
}

@test "wsl.conf guard: a bare key with no [boot]/[interop] beyond it is repaired to WSL's default" {
    # The key is present but the sections around it are gone: still a truncation, and
    # the repair has to choose a value.  It writes `true`, WSL's own default and what
    # the current dnsTunneling setup needs — never the broken file's absence.
    cat > "$TAC_WSL_CONF" <<'EOF'
[network]
generateResolvConf = yes
EOF

    run __tac_ensure_wsl_conf

    [ "$status" -eq 0 ]
    grep -qx 'generateResolvConf = true' "$TAC_WSL_CONF"
    grep -qx 'systemd=true' "$TAC_WSL_CONF"
    grep -qx 'appendWindowsPath = false' "$TAC_WSL_CONF"
    grep -qx 'enabled = true' "$TAC_WSL_CONF"
    grep -qx 'mountFsTab = false' "$TAC_WSL_CONF"
    [[ "$output" == *"unparseable generateResolvConf value"* ]]
}

@test "wsl.conf guard: an unwritable file with no passwordless sudo is noted as needing root, and left alone" {
    # A file this user cannot write AND cannot sudo to can never be repaired from a normal
    # shell: the before-copy and the rewrite both fail.  The contract is "say once what
    # needs root, leave it exactly as it was, return 0 so it does not repeat every shell" —
    # NOT the 2026-10-22 shape where the guard aborted with rc 1 and warned forever.
    printf '[network]\n' > "$TAC_WSL_CONF"
    chmod 0444 "$TAC_WSL_CONF"
    __no_passwordless_sudo
    local before
    before=$(sha256sum "$TAC_WSL_CONF")

    run __tac_ensure_wsl_conf

    [ "$status" -eq 0 ]
    [[ "$output" == *"needs root"* ]]
    [[ "$output" != *"RESTORED"* ]]
    [ "$(sha256sum "$TAC_WSL_CONF")" = "$before" ]
}

@test "wsl.conf guard: the fleet keys without [automount] are repaired, and carry mountFsTab = false" {
    # The live shape on 2026-12-04 before the pair was added: the three fleet keys present,
    # no [automount] at all, so WSL's own mount -a re-ran over /etc/fstab before the tailnet
    # existed and failed on the NAS's CIFS entries at every boot.
    cat > "$TAC_WSL_CONF" <<'EOF'
[network]
generateResolvConf = true
[boot]
systemd=true
[interop]
appendWindowsPath = false
EOF

    run __tac_ensure_wsl_conf

    [ "$status" -eq 0 ]
    grep -qx 'enabled = true' "$TAC_WSL_CONF"
    grep -qx 'mountFsTab = false' "$TAC_WSL_CONF"
    [[ "$output" == *"RESTORED"* ]]
    [[ "$output" == *"mountFsTab = false"* ]]
}

@test "wsl.conf guard: [automount] with enabled = false and mountFsTab = true is repaired on both" {
    # Both values are required, not choices: `enabled = false` unmounts /mnt/c and the rest
    # (the pwsh shims and every interop path need it), and `mountFsTab = true` re-arms the
    # pre-network fstab pass.  A check that only looks for the KEY accepts both.
    cat > "$TAC_WSL_CONF" <<'EOF'
[network]
generateResolvConf = true
[boot]
systemd=true
[interop]
appendWindowsPath = false
[automount]
enabled = false
mountFsTab = true
EOF

    run __tac_ensure_wsl_conf

    [ "$status" -eq 0 ]
    grep -qx 'enabled = true' "$TAC_WSL_CONF"
    grep -qx 'mountFsTab = false' "$TAC_WSL_CONF"
    [[ "$output" == *"RESTORED"* ]]
}

@test "wsl.conf guard: the automount keys under the wrong section are not accepted" {
    # A bare grep -qF matches anywhere in the file, so keys sitting under [boot]/[interop] —
    # where WSL never reads them — would pass and leave the boot failure in place.
    cat > "$TAC_WSL_CONF" <<'EOF'
[network]
generateResolvConf = true
[boot]
systemd=true
enabled = true
[interop]
appendWindowsPath = false
mountFsTab = false
EOF

    run __tac_ensure_wsl_conf

    [ "$status" -eq 0 ]
    [[ "$output" == *"RESTORED"* ]]
    # Re-derive the requirement from the written file: both keys must sit under the
    # [automount] header, not merely appear somewhere.
    awk '
        /^\[/ { sec = $0 }
        sec == "[automount]" && $0 == "enabled = true" { e = 1 }
        sec == "[automount]" && $0 == "mountFsTab = false" { m = 1 }
        END { exit !(e && m) }
    ' "$TAC_WSL_CONF"
}

@test "wsl.conf guard: an [automount] section spelled without spaces is accepted and left alone" {
    # The same parser reads `systemd=true` (no spaces) and `appendWindowsPath = false` (one
    # space) in the sections above, so either spelling is honoured.  A guard demanding the
    # canonical spacing would rewrite a correct file at every shell start — the 2026-10-22
    # defect shape, a correct file read as broken.
    cat > "$TAC_WSL_CONF" <<'EOF'
[network]
generateResolvConf = true
[boot]
systemd=true
[interop]
appendWindowsPath = false
[automount]
enabled=true
mountFsTab=false
EOF
    local before
    before=$(sha256sum "$TAC_WSL_CONF")

    run __tac_ensure_wsl_conf

    [ "$status" -eq 0 ]
    [ "$output" = "" ]
    [ "$(sha256sum "$TAC_WSL_CONF")" = "$before" ]
}

@test "wsl.conf guard: a file this user cannot write is noted ONCE, actionably, and not repaired" {
    # The live 2026-12-07 shape: /etc/wsl.conf is root:root and /etc is root-owned, with no
    # passwordless sudo available to the shell, so neither the backup nor the rewrite could
    # succeed.  The guard warned on EVERY shell start about a file it had no power to
    # change — noise, not a guard.  Correct behaviour: say once what needs root, leave the
    # file alone, return 0 so the repetition stops.
    cat > "$TAC_WSL_CONF" <<'EOF'
[boot]
systemd=true

[user]
default=wayne
EOF
    chmod 0444 "$TAC_WSL_CONF"
    __no_passwordless_sudo
    local before
    before=$(sha256sum "$TAC_WSL_CONF")

    run __tac_ensure_wsl_conf

    [ "$status" -eq 0 ]
    # The action is named (root), and it is NOT reported as repaired.
    [[ "$output" == *"needs root"* ]]
    [[ "$output" != *"RESTORED"* ]]
    # Left exactly as it was.
    [ "$(sha256sum "$TAC_WSL_CONF")" = "$before" ]
}

@test "wsl.conf guard: with passwordless sudo an unwritable file IS repaired, and [user] survives" {
    # The other side of the same branch: this box has passwordless sudo, so "needs root" is
    # a note about a power the shell had all along.  `sudo -n` cannot prompt, so repairing
    # here cannot hang a shell start.  [user] default=... is the operator's section and must
    # come through the repair intact — dropping it changes the default user at next boot.
    cat > "$TAC_WSL_CONF" <<'EOF'
[boot]
systemd=true

[user]
default=wayne
EOF
    chmod 0444 "$TAC_WSL_CONF"
    __passwordless_sudo

    run __tac_ensure_wsl_conf

    [ "$status" -eq 0 ]
    [[ "$output" == *"RESTORED"* ]]
    [[ "$output" != *"needs root"* ]]
    grep -qx 'systemd=true' "$TAC_WSL_CONF"
    grep -qx 'appendWindowsPath = false' "$TAC_WSL_CONF"
    grep -qx '\[user\]' "$TAC_WSL_CONF"
    grep -qx 'default=wayne' "$TAC_WSL_CONF"
    # The rewrite keeps the destination's mode; it must not leave the file writable.
    [ "$(stat -c '%a' "$TAC_WSL_CONF")" = "444" ]
}

@test "wsl.conf guard: a repair carries over every section the guard does not own" {
    # The 2026-12-07 defect: the repair template wrote only the four owned sections, so
    # repairing this file would have deleted [user] default=wayne.  The carry-over is by
    # rule, not by naming [user], so an unrelated section survives too.
    cat > "$TAC_WSL_CONF" <<'EOF'
[network]
generateResolvConf = true
[boot]
systemd=true
[user]
default=wayne
[experimental]
autoMemoryReclaim = gradual
EOF

    run __tac_ensure_wsl_conf

    [ "$status" -eq 0 ]
    [[ "$output" == *"RESTORED"* ]]
    grep -qx '\[user\]' "$TAC_WSL_CONF"
    grep -qx 'default=wayne' "$TAC_WSL_CONF"
    grep -qx '\[experimental\]' "$TAC_WSL_CONF"
    grep -qx 'autoMemoryReclaim = gradual' "$TAC_WSL_CONF"
    # ...and the owned sections are still repaired onto it.
    grep -qx 'enabled = true' "$TAC_WSL_CONF"
    grep -qx 'mountFsTab = false' "$TAC_WSL_CONF"
}

# end of file

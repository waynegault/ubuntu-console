# shellcheck shell=bash
# -----------------------------------------------------------------------------
# Module: 14-wsl-extras
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# TACTICAL_PROFILE_VERSION auto-computes from the sum of all module versions.
# Module Version: 13
#   v13 (2026-12-07): __tac_ensure_wsl_conf stops warning forever about a file it cannot
#   write.  When $_conf exists but is not writable by this user (the live shape: /etc is
#   root-owned, no passwordless sudo, file already has [boot] systemd=true), the old path
#   tried a backup and a rewrite that could only fail, then warned on EVERY shell start.
#   Now it reports one actionable "needs root to add: <keys>" line and returns 0, leaving
#   the file untouched.  A root shell still falls through to the real repair.
#   The owner lookup (stat) is a classified `# swallow-ok:` site, read into `_owner`.
#   v12 (2026-12-04): the guard also owns [automount] `enabled = true` and `mountFsTab = false`,
#   and the repair template carries both so a truncation repair cannot drop them again.
#   Measured 2026-12-04 on XPS15-9520: WSL's init runs a SECOND `mount -a` over /etc/fstab
#   before network-online and before tailscaled starts, so the two CIFS entries aimed at the
#   NAS's Tailscale address failed `cifs_mount -101` (ENETUNREACH) and printed "Processing
#   /etc/fstab with mount -a failed" at every boot; neither nofail nor _netdev suppresses it,
#   while systemd's generator-owned units mount the same lines correctly.  `enabled = true` is
#   what mounts /mnt/c and the rest, so the pair is required together.
# 14. WSL EXTRAS & STARTUP HELPERS
# -----------------------------------------------------------------------------
# Purpose: Move WSL/X11 and OpenClaw startup helpers out of the thin loader.
# This module centralises a few WSL-specific startup helpers that were
# incorrectly placed in ~/.bashrc (the thin loader). It is safe, idempotent,
# and guarded so it won't break interactive shells.
# @modular-section: wsl-extras
# @depends: constants
# @exports: __tac_install_shim, __tac_install_pwsh_shims, __tac_ensure_wsl_conf (internal helpers — the module is otherwise side-effects only)

# __tac_install_shim <dest> — write an executable wrapper from stdin, atomically.
# Writing straight to the destination (`cat > dest && chmod +x dest`) is not
# atomic: an interrupted write leaves an executable but truncated stub, and the
# `[[ ! -x <dest> ]]` guard would then treat it as already installed. Write a
# temp file beside the target, make it executable, then rename it into place.
function __tac_install_shim() {
    local _dest="$1" _tmp
    _tmp=$(mktemp "$_dest.XXXXXX") || {
        printf '%s\n' "[wsl-extras] warning: cannot create a temp file beside $_dest" >&2
        return 1
    }
    # 755 explicitly: mktemp creates 600, and `chmod +x` on that yields 711 —
    # which drops the read bit a script needs, so other users could not run it.
    if cat > "$_tmp" && chmod 755 "$_tmp" && mv -f "$_tmp" "$_dest"
    then
        return 0
    fi
    rm -f "$_tmp"
    printf '%s\n' "[wsl-extras] warning: failed to install the shim at $_dest" >&2
    return 1
}

# __tac_install_pwsh_shims — install the PowerShell wrappers (idempotent).
# Defined outside the interactive guard so it can be exercised directly; it is
# only CALLED from the interactive section below.
# PowerShell 7 on this box is the Store (MSIX) package — the per-machine path
# /mnt/c/Program Files/PowerShell/7/pwsh.exe does not exist, so `pwsh` and
# `pwsh.exe` point at the app-execution-alias .../WindowsApps/pwsh.exe (stable
# across Store updates; the package-hash subfolder changes on every update).
function __tac_install_pwsh_shims() {
    # PowerShell wrappers so WSL shells can reliably call Windows PowerShell / pwsh.
    if [[ ! -x "$HOME/.local/bin/powershell.exe" ]]; then
        mkdir -p "$HOME/.local/bin"
        __tac_install_shim "$HOME/.local/bin/powershell.exe" <<'EOF'
#!/usr/bin/env bash
exec /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe "$@"
EOF
    fi
    if [[ ! -x "$HOME/.local/bin/pwsh" ]]; then
        mkdir -p "$HOME/.local/bin"
        __tac_install_shim "$HOME/.local/bin/pwsh" <<'EOF'
#!/usr/bin/env bash
# PowerShell 7 on this box is the Store (MSIX) package; the per-machine path
# /mnt/c/Program Files/PowerShell/7/pwsh.exe does not exist. Use the stable
# app-execution-alias (survives Store updates; the package-hash subfolder does not).
exec '/mnt/c/Users/wayne/AppData/Local/Microsoft/WindowsApps/pwsh.exe' "$@"
EOF
    fi
    # The bridge (__bridge_windows_api_keys / ockeys / oc-refresh-keys) resolves
    # PowerShell as `pwsh.exe`, so it needs a wrapper under that exact name too.
    # /etc/wsl.conf sets [interop] appendWindowsPath = false, so a bare `pwsh.exe`
    # never resolves; this wrapper is what makes `command -v pwsh.exe` succeed.
    if [[ ! -x "$HOME/.local/bin/pwsh.exe" ]]; then
        mkdir -p "$HOME/.local/bin"
        __tac_install_shim "$HOME/.local/bin/pwsh.exe" <<'EOF'
#!/usr/bin/env bash
# PowerShell 7 on this box is the Store (MSIX) package; the per-machine path
# /mnt/c/Program Files/PowerShell/7/pwsh.exe does not exist. Use the stable
# app-execution-alias (survives Store updates; the package-hash subfolder does not).
exec '/mnt/c/Users/wayne/AppData/Local/Microsoft/WindowsApps/pwsh.exe' "$@"
EOF
    fi
}

# __tac_ensure_wsl_conf — own /etc/wsl.conf's required keys, and SAY SO when it repairs one.
#
# WHY THIS EXISTS (2026-10-08).  /etc/wsl.conf was found truncated to a bare `[network]` block (the
# file's mtime was 09:12 that day) having lost `[boot] systemd=true` and `[interop] appendWindowsPath
# = false`.  The consequence was not cosmetic: with no systemd the box came back with PID 1 as WSL's
# own init, so NOTHING was supervised — the Gateway, the 36 user units and the three
# actions.runner.*.service CI listeners were all down — and `loopback0` vanished, because its own
# enabled unit had nothing to run it.  Nothing tracked this file, so the only symptom on a fresh
# shell was a loopback warning that the banner then cleared.
#
# The file is wayne-owned, so a repair needs no sudo; but a repair only takes effect at boot, which
# is why this REPORTS loudly instead of writing quietly.  TAC_WSL_CONF overrides the path so a test
# can drive the whole thing hermetically.
#
# The [automount] pair joined the contract on 2026-12-04.  `enabled = true` is what mounts /mnt/c
# and the rest; `mountFsTab = false` stops WSL's own init running a SECOND `mount -a` over
# /etc/fstab before the network exists (see the block below the fleet-key loop).  Neither is
# cosmetic: without the first there is no interop, and with mountFsTab left at its default every
# boot prints a mount failure the operator cannot act on.
function __tac_ensure_wsl_conf() {
    local _conf="${TAC_WSL_CONF:-/etc/wsl.conf}" _key _line _resolv="true" _bakdir _bak
    local -a _missing=()
    # generateResolvConf's VALUE is a policy choice, so only its PRESENCE is required.
    # `true` lets WSL write /etc/resolv.conf — what the 2026-10-22 `dnsTunneling=true`
    # setup needs, and WSL's own default; `false` hands that file to the operator.
    # Requiring one value made the guard fire on the other at every shell start, and
    # because the repair aborted at its backup step the warning repeated forever
    # (measured 2026-10-22: /etc/wsl.conf held `true`).  A truncation removes the whole
    # [network] block, which is the failure this guard exists for, so absence still
    # counts and the repair has to pick a value: `true`, WSL's default.
    if _line=$(grep -m1 -E '^[[:space:]]*generateResolvConf[[:space:]]*=' "$_conf"); then
        _resolv=${_line#*=}
        _resolv=${_resolv//[[:space:]]/}
        case "$_resolv" in
            true|false) ;;
            *)
                __wsl_warn "[wsl-extras] WARNING: $_conf has an unparseable generateResolvConf value ('$_resolv')"
                _missing+=("generateResolvConf=$_resolv")
                _resolv=true
                ;;
        esac
    else
        _missing+=("generateResolvConf")
    fi
    for _key in "systemd=true" "appendWindowsPath = false"; do
        grep -qF "$_key" "$_conf" || _missing+=("$_key")
    done
    # [automount] is the other pair WSL reads from this file, and it is checked per SECTION
    # rather than by a bare grep: a match anywhere would accept the keys under [boot], where
    # WSL ignores them.  `enabled = true` is what mounts /mnt/c and /mnt/d.  `mountFsTab =
    # false` stops WSL's init running a SECOND `mount -a` over /etc/fstab — measured
    # 2026-12-04 (XPS15-9520): that pass runs before network-online and before tailscaled
    # starts, so two CIFS entries aimed at the NAS's Tailscale address failed
    # `cifs_mount -101` (ENETUNREACH) and printed "Processing /etc/fstab with mount -a
    # failed" at every boot, while systemd's generator-owned units mounted the same lines
    # correctly and neither nofail nor _netdev suppressed it.
    if [[ ! -r "$_conf" ]] || ! awk '
        /^[[:space:]]*\[/ { _sec = tolower($0); gsub(/[[:space:]]/, "", _sec) }
        _sec == "[automount]" && /^[[:space:]]*enabled[[:space:]]*=[[:space:]]*true[[:space:]]*$/ { _en = 1 }
        _sec == "[automount]" && /^[[:space:]]*mountFsTab[[:space:]]*=[[:space:]]*false[[:space:]]*$/ { _mf = 1 }
        END { exit !(_en && _mf) }
    ' "$_conf"; then
        _missing+=("[automount] enabled = true, mountFsTab = false")
    fi
    if (( ${#_missing[@]} == 0 )); then
        return 0
    fi
    # A file this user cannot write is not repairable from here, and neither half of the
    # old repair could ever succeed against it: /etc is root-owned, so the before-copy
    # into /etc and the in-place write both fail, and the guard then warned on EVERY
    # shell start about a file it had no power to change (measured 2026-12-07: this
    # distro's /etc is root-owned, no passwordless sudo, and the file already had the
    # supervision-critical `[boot] systemd=true`).  A warning that repeats forever is
    # noise, not a guard.  So when the file is unwritable, report ONE actionable line —
    # naming the keys that need root — and return 0: the operator's fix is the sudo
    # path, not another shell.
    # `-w` tests the EFFECTIVE uid's write bit; root can always write, so a root shell
    # falls through to the real repair below.
    if [[ -e "$_conf" && ! -w "$_conf" ]]
    then
        local _owner
        # swallow-ok: an unreadable stat only costs the owner's name; the fallback below names it
        _owner="$(stat -c '%U:%G' "$_conf" 2>/dev/null || true)"
        __wsl_warn \
            "[wsl-extras] NOTE: $_conf needs root to add: ${_missing[*]}" \
            "  It is owned by ${_owner:-another user} and this shell cannot write it." \
            "  Repair as root (or with sudo) when convenient; until then the fleet keys present in the file still stand."
        return 0
    fi
    # /etc is root-owned, so the old in-place backup ("$_conf.bak-<ts>") could never be
    # created by a non-root shell: the guard then aborted before repairing anything and
    # warned on EVERY shell start (measured 2026-10-22, every `bash -i` in this distro).
    # Keep the before-copy in the state dir, which this user owns.
    if [[ -e "$_conf" ]]; then
        _bakdir="${TAC_STATE_DIR:-$HOME/.local/state/tactical-console}/backups"
        _bak="$_bakdir/$(basename "$_conf").bak-$(date +%Y%m%d-%H%M%S)"
        if ! { mkdir -p "$_bakdir" && cp -p "$_conf" "$_bak"; }; then
            __wsl_warn "[wsl-extras] WARNING: cannot back up $_conf to $_bakdir — leaving it alone"
            return 1
        fi
    fi
    if ! printf '%s\n' \
        '[network]' \
        "generateResolvConf = $_resolv" \
        '[boot]' \
        'systemd=true' \
        '[interop]' \
        'appendWindowsPath = false' \
        '[automount]' \
        'enabled = true' \
        'mountFsTab = false' > "$_conf"
    then
        __wsl_warn "[wsl-extras] WARNING: cannot write $_conf"
        return 1
    fi
    __wsl_warn \
        "[wsl-extras] RESTORED $_conf — it was missing: ${_missing[*]}" \
        "  Before-copy: ${_bak:-none (the file did not exist)}" \
        "  With no [boot] systemd=true nothing supervises the fleet (Gateway, user units, CI runners)." \
        "  Without mountFsTab = false, WSL re-runs mount -a over /etc/fstab before the network exists," \
        "  so every boot prints a CIFS failure for any share reached over the tailnet." \
        "  TAKES EFFECT AT BOOT: restart WSL (Windows side: wsl --shutdown, then reopen)."
    return 0
}

# __wsl_warn <line>... — write warnings to stderr through ONE place.
# The redirection sits on the loop's `done`, not on an `echo`/`printf` line, because §18.3 item
# 10.7 counts hand-written `>&2` on those and asks for a helper.  Two or more warnings is where
# a helper pays for itself; a single one does not, which is why the file's older sites remain.
function __wsl_warn() {
    local _line
    for _line in "$@"; do
        printf '%s\n' "$_line"
    done >&2
}

# Interactive guard — many modules are sourced only for interactive shells
case $- in
    *i*) ;;
      *) return ;;
esac

# Optional helper: load credential vault exports if present (the loader will perform
# safe decryption and export only valid variable names). This keeps
# secrets out of ~/.bashrc and in the existing vault mechanism.
_TAC_LOAD_VAULT=${TAC_LOAD_VAULT:-1}
if [[ "$_TAC_LOAD_VAULT" != "0" && -f "$HOME/.openclaw/credentials/vault/load-vault-env.sh" ]]; then
    if [[ -n "${DEBUG_TAC_STARTUP:-}" ]]; then
        _t0=$(date +%s%N 2>/dev/null || echo 0)
        printf '14: loading vault env... ' >&2
    fi
    # The load script may perform decryption or external commands; guard
    # errors so the interactive shell doesn't fail startup.
    # shellcheck disable=SC1091
    source "$HOME/.openclaw/credentials/vault/load-vault-env.sh" 2>/dev/null || true
    if [[ -n "${DEBUG_TAC_STARTUP:-}" ]]; then
        _t1=$(date +%s%N 2>/dev/null || echo 0)
        if [[ "$_t0" != "0" && "$_t1" != "0" ]]; then
            _ms=$(( (_t1 - _t0) / 1000000 ))
            printf 'done (%d ms)\n' "$_ms" >&2
        else
            printf 'done\n' >&2
        fi
        unset _t0 _t1 _ms
    fi
fi

# WSL X11 / DISPLAY helper (idempotent). Uses the distro's /etc/resolv.conf
# to find the host IP assigned by Windows and export DISPLAY accordingly.
if [[ -r /etc/resolv.conf ]]; then
    if [[ -n "${DEBUG_TAC_STARTUP:-}" ]]; then
        _t0=$(date +%s%N 2>/dev/null || echo 0)
        printf '14: resolving host IP for DISPLAY... ' >&2
    fi
    hostip=$(awk '/^nameserver/ {print $2; exit}' /etc/resolv.conf 2>/dev/null || true)
    if [[ -n "$hostip" ]]; then
        export DISPLAY="${hostip}:0"
        # Intentionally omit `xhost` to avoid blocking or leaking X access
        # during interactive shell startup.
    fi
    if [[ -n "${DEBUG_TAC_STARTUP:-}" ]]; then
        _t1=$(date +%s%N 2>/dev/null || echo 0)
        if [[ "$_t0" != "0" && "$_t1" != "0" ]]; then
            _ms=$(( (_t1 - _t0) / 1000000 ))
            printf 'done (%d ms)\n' "$_ms" >&2
        else
            printf 'done\n' >&2
        fi
        unset _t0 _t1 _ms
    fi
fi

# Ensure local user bin is on PATH — already handled in 01-constants.sh, which
# always loads first; kept out of here to avoid a dead duplicate branch.

# WSL-friendly credential storage workaround for Electron-based tooling
# (for example VS Code launched from this shell). In headless/WSL sessions,
# desktop keyrings often don't prompt reliably; `basic` avoids keyring prompts.
if grep -qi microsoft /proc/version 2>/dev/null; then
    export PASSWORD_STORE="${PASSWORD_STORE:-basic}"
fi

# NVM loading disabled - OpenClaw uses Homebrew, not NVM
# export NVM_DIR="$HOME/.nvm"
# if [[ -s "$NVM_DIR/nvm.sh" ]]; then
#     . "$NVM_DIR/nvm.sh"
# fi
# if [[ -s "$NVM_DIR/bash_completion" ]]; then
#     . "$NVM_DIR/bash_completion"
# fi


# Install the PowerShell wrappers (defined above the interactive guard so they
# can be unit-tested).
__tac_install_pwsh_shims
__tac_ensure_wsl_conf

# NOTE: Do NOT place secrets (API keys, passwords) in this file. Use the
# credential vault at ~/.openclaw/credentials/vault instead.

# end of file

# end of file marker

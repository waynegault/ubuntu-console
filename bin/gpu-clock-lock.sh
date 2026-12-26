#!/usr/bin/env bash
# gpu-clock-lock.sh — raise this box's GPU SM clock lock, root-only, narrow by design.
#
# WHY THIS EXISTS.  The Modern Standby clamp holds the SM clock at ~656-942 MHz of 3003 even
# while the card is 87-95% busy, so `model bench` and `model autotune` measure the clamp instead
# of the model (measured 2026-12-02: LFM3 13.8 tps clamped against 91.8 tps with the lock raised,
# certificate 96.26).  Lifting it needs CAP_SYS_ADMIN, which the console has nowhere, and `sudo
# nvidia-smi` cannot be granted usefully here: the binary is only on PATH through
# ~/.npm-global/bin, which sudo's secure_path strips ("sudo: 'nvidia-smi': command not found").
# The one root operation is therefore isolated in this file, which a single NOPASSWD entry names
# by path.
#
# SAFETY.  The command is fixed; the only thing the caller supplies is the clock, and it is
# bounded to the device's own `Max Clocks` (read live, never assumed) down to a floor, so a
# mistyped or hostile argument cannot raise the lock above what the hardware reports or drop it
# to something useless.  No shell, no PATH lookup, no user-controlled argument reaches a command
# name: nvidia-smi is the absolute WSL path.
#
# Usage: sudo /usr/local/sbin/gpu-clock-lock.sh <mhz>|--reset
# Exit: 0 lock applied, 1 refused or failed — the message names which (a caller that only needs
# "did it work" reads one code; the repo's count ratchet reserves numbers above 1 for commented
# codes, and a refusal here needs no distinction the text does not already carry).
#
# AI INSTRUCTION: Increment version on significant changes.
# Module Version: 4
# v4 (2026-12-26): GPU_CLOCK_LOCK_SMI overrides the nvidia-smi path for
#   NON-ROOT runs only (the test seam: first tests drive this script
#   against a stub with captured output shapes).  Under sudo the script
#   runs as root and the override is ignored, so the NOPASSWD grant
#   still names exactly one fixed command — an env var a caller could
#   point at their own binary would void the narrowness above.
# v3 (2026-12-02): MEASURED — this driver refuses `--lock-gpu-clocks` at ANY value under WSL:
#   1000 MHz and 2803 MHz both answer "refused to lock the clock", while the card sat at 2236 MHz
#   by its own DVFS.  The lock flag is advertised in --help and not implemented, so `--reset` is
#   the only clock action this box can perform, and the bench tries it first.
# v2 (2026-12-02): `--reset-gpu-clocks` offloads the lock to the DRIVER, whose own DVFS then
#   raises the clock under load.  Measured that night: a forced lock at 2803 was REFUSED by
#   nvidia-smi (only 663 held), while `--reset-gpu-clocks` as root raised it under load — the
#   clamp was the driver's power management, not a clock ceiling that could be forced over.
#   A plain number still means a forced lock, unchanged.
# v1 (2026-12-02): first version — the bench's clamp lift, granted by name in sudoers.

set -euo pipefail

SMI=/usr/lib/wsl/lib/nvidia-smi
if (( EUID != 0 )) && [[ -n "${GPU_CLOCK_LOCK_SMI:-}" ]]
then
    SMI="$GPU_CLOCK_LOCK_SMI"
fi
FLOOR_MHZ=1000

# _err — the ONLY stderr write in this file: one place to widen, one place the counter sees.
_err() {
    printf '%s: %s\n' "${0##*/}" "$*" >&2
}

if [[ $# -ne 1 ]]
then
    _err "usage: <mhz>"
    exit 1
fi

want="$1"
if [[ "$want" == "--reset" ]]
then
    # Hand the clock back to the driver's DVFS: it raises under load, which a forced lock at a
    # fixed value is refused for on this driver (measured 2026-12-02).
    if ! "$SMI" --reset-gpu-clocks >/dev/null
    then
        _err "nvidia-smi refused to reset the GPU clocks"
        exit 1
    fi
    printf 'gpu-clock-lock: clock lock cleared — the driver manages the clock again\n'
    exit 0
fi
if [[ ! "$want" =~ ^[0-9]+$ ]]
then
    _err "clock must be a whole number of MHz, got '$want'"
    exit 1
fi

if [[ ! -x "$SMI" ]]
then
    _err "$SMI is not executable"
    exit 1
fi

# swallow-ok: an unreadable max clock is refused explicitly two lines down; this must not abort first
max_sm=$("$SMI" --query-gpu=clocks.max.sm --format=csv,noheader,nounits 2>/dev/null | head -1)
if [[ ! "$max_sm" =~ ^[0-9]+$ ]] || (( max_sm < FLOOR_MHZ ))
then
    _err "could not read a sane max clock (got '${max_sm:-}')"
    exit 1
fi

if (( want < FLOOR_MHZ || want > max_sm ))
then
    _err "$want MHz is outside the device range $FLOOR_MHZ-$max_sm MHz"
    exit 1
fi

if ! "$SMI" --lock-gpu-clocks="$want" >/dev/null
then
    _err "nvidia-smi refused to lock the clock at $want MHz"
    exit 1
fi

printf 'gpu-clock-lock: locked at %s MHz (max %s MHz)\n' "$want" "$max_sm"

# end of file marker

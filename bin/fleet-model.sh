#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 16
#   v16 (2026-12-22): --help/-h prints usage, exit 0 (was EX_USAGE 64).
#   v15 (2026-12-10): resolve SWEEP_PRIMARY AFTER tac_host_profile_apply (preserving any
#     caller-supplied TAC_SWEEP_PRIMARY).  Previously SWEEP_PRIMARY bound before the profile
#     loaded, so boot-time `fleet-model-reconcile.service` (which has no env.sh) saw the repo
#     default `cheaper-inference/...` instead of the host profile's `TAC_SWEEP_PRIMARY` and
#     missed a RED state on asus-n1n-rtx-spark.
#   v14 (2026-12-10): `reconcile` DEFERS while a heavy job holds the card.  A live sweep
#     holds a slot and sits on the sweep model by design, so reconciling it would restore
#     the fleet underneath the measurement.  bin/heavy-job is the same question
#     bin/llama-lane-retry.sh asks, in the same order.  Measured the same day: a finished
#     `autotune-rows.sh` left that slot behind with the primary still on the sweep model,
#     and `reconcile` restored it — so both sides of the boundary are real, and only the
#     heavy-job flag separates them.
#   v13 (2026-12-10): `reconcile` — the RED state, recovered at boot.  A reboot was found
#     THREE times in one day with the fleet on the sweep model and the slot EMPTY (05:45,
#     06:10, 15:51): the slot is written before the switch, so a restore that never
#     completed leaves nothing to restore, `restore` refuses it, and only `status` named the
#     recovery line for a human.  `reconcile` runs that line — the slot when there is one,
#     the ruled baseline otherwise — and systemd/fleet-model-reconcile.service runs it at
#     boot, enabled by install.sh beside this box's primary lane.
#   v12 (2026-12-09): the fallback baseline moves to this box's new CUDA row,
#     cuda-qwen4-35b-a3b/qwen4-35b-a3b.  The host profile declares it and this literal
#     answers only when that profile cannot be read, so the two must not disagree; the
#     serving lane moved to the Qwen4 unit in the same change-set.
#   v11 (2026-12-08): a failed switch says WHY.  _set_primary discarded the writer's stderr
#     (`>/dev/null 2>&1`), so on this box every sweep printed only "FAILED to set
#     cheaper-inference/deepseek-v4.1-flash-1017 — the fleet will keep being denied the lane"
#     while `openclaw` was answering "Unknown model provider cheaper-inference … Config was not
#     changed": the provider id here is `cheaperinference-deepseek-flash`, and the fleet was
#     already on that hosted lane, so the warning was a false alarm over a stale constant.  The
#     id is now per box through the existing TAC_SWEEP_PRIMARY override (config/hosts.d), and
#     the writer's own message reaches stderr.  No change to which lane is chosen.
#   v10 (2026-12-07): _current_primary reads BOTH shapes of agents.defaults.model.
#     The config may hold the compact string form ("provider/model@profile") or the
#     object form ({primary: ..., fallbacks: [...]}).  The dict-only read crashed with
#     AttributeError: 'str' object has no attribute 'get' on the string form, so
#     `fleet-model sweep` refused blind and the clean-room warned "fleet model NOT
#     switched".  A string value is itself the primary reference; it is returned
#     verbatim (models set accepts and normalises it).
#   v9 (2026-12-03): the empty restore slot no longer says "no saved primary — nothing to
#     restore".  Read beneath this batch's own "nothing to save" it claimed the fleet had no
#     primary, when all it means is that no switch is left un-restored.  Behaviour unchanged;
#     the sentence now states that the fleet is unchanged.
#   v8 (2026-11-16): the baseline the recovery message names is PER HOST, not one literal.
#       BASELINE_PRIMARY was `cuda-qwen3coder-30b/qwen3-coder-30b-gpu`, the arm64 box's CUDA
#       row.  Measured 2026-11-16 on the x64 box: `status` read RED and told the operator to
#       `openclaw models set cuda-qwen3coder-30b/...` — a provider that does not exist
#       there, where the CUDA row is cuda-llama32-3b/llama32.  The fact now lives in the
#       host profile as TAC_HOST_BASELINE_MODEL, declared by every profile and resolved
#       through tac_host_profile_apply.  The v7 literal stays as the fallback used only when
#       the profile cannot be read, so the message never prints an empty model name.
#   v7 (2026-11-10, card FLEET-MODEL-SAVED-SLOT-EMPTY-001): the saved slot is written with
#       tools.fsutil.atomic_write_text (fsync + os.replace) and READ BACK before the
#       switch, so a lost write can no longer leave a 0-byte slot that makes the return
#       impossible.  Measured 2026-11-10T00:53Z: the slot was 0 bytes after a sweep,
#       `restore` correctly refused, and the fleet stayed on the paid lane.  A save that
#       cannot be verified now refuses the switch and leaves the primary UNCHANGED.
#       `restore` on an empty slot still refuses (exit 2) and now names the ruled
#       baseline as the recovery command; `status` reports that state as RED with exit 1.
#   v6 (2026-11-09): inline JSON parsing uses the repository-venv resolver
#       (tools/python-runtime.sh), not bare `python3`.  AUD-008 routed five callers
#       through it; this script regressed the rule when it was added.
#   v5 (2026-11-08): Wayne's ruling — the sweep model is cheaper-inference's
#       deepseek-v4.1-flash-1017, not the direct deepseek/deepseek-flash lane.
#       Only the default moved; TAC_SWEEP_PRIMARY still overrides.
#   v4 (2026-11-07): §18.3 debt — a purpose comment above each function (9.5), one
#       `warn`/`die` pair instead of five hand-written `>&2` (10.7), and the usage code
#       annotated (9.7).  No behaviour change: the same text reaches stderr, and a refusal
#       still exits 2 while usage still exits 64.
# fleet-model.sh — keep the FLEET off a lane that a measurement run is about to deny.
#
# WHY. A clean-room sweep stops the CUDA chat lane to free ~20 GB, and that service is the
# fleet's PRIMARY model (agents.defaults.model.primary).  Measured 2026-11-06
# 23:41-23:42: the gateway then logged ECONNREFUSED for cuda-qwen3coder-30b on every subagent
# run and failover fired each time - a denied lane tried, failed, and only then fell back to
# the hosted API.  Wayne's ruling 2026-11-07: during a sweep the fleet USES a hosted
# deepseek lane, because the GPU lane will be denied to them.  Refined 2026-11-08: that
# lane is cheaper-inference/deepseek-v4.1-flash-1017.
#
# The switch is a PLATFORM change, not a config poke: it goes through `openclaw models set`
# (docs/cli/models.md), the documented writer for the global default.  The previous primary is
# saved to a state file first, so restore puts back exactly what was there - never a guess, and
# never "the default I remember".
#
# IDEMPOTENT BY DESIGN. `sweep` with the sweep model already primary saves nothing and says so;
# `restore` with no state file is a no-op.  Both properties matter because the EXIT trap of a
# wrapper and the resume supervisor may both call restore, and either may run after a SIGKILL.
set -uo pipefail

_FLEET_REPO_ROOT="$(cd "$(dirname "$(readlink -f -- "${BASH_SOURCE[0]}")")/.." && pwd)"
# shellcheck source=tools/python-runtime.sh
source "$_FLEET_REPO_ROOT/tools/python-runtime.sh"
FLEET_PYTHON="$(_tac_python_path "$_FLEET_REPO_ROOT")"

STATE_DIR="${TAC_STATE_DIR:-$HOME/.local/state/tactical-console}"
STATE="$STATE_DIR/fleet-model.saved"
_caller_sweep_primary="${TAC_SWEEP_PRIMARY:-}"
# The baseline the fleet must RETURN to (Wayne's policy, heartbeat-policy.md:32): the model
# a human is told to set when a sweep's slot cannot answer.
#
# PER HOST, not one literal (v8, measured 2026-11-16).  This was
# `cuda-qwen3coder-30b/qwen3-coder-30b-gpu`, the arm64 box's CUDA row, and on the x64 box
# (which has no such provider) `status` told the operator to set a model it had never
# served.  The fact is now owned by the host profile — `TAC_HOST_BASELINE_MODEL`, declared
# by every profile — and resolved below through the same applier the rest of the console
# uses.
#
# NOT pre-set with `:=` before the applier runs: tac_host_profile_apply deliberately keeps
# a caller's explicit value, so seeding it here would win over the profile every time and
# the literal would silently become the answer on BOTH boxes.  Measured while wiring this:
# with the `:=` in place the traced value stayed at the arm64 name.
# shellcheck source=tools/host-profile.sh
if source "$_FLEET_REPO_ROOT/tools/host-profile.sh" >/dev/null 2>&1; then
    tac_host_profile_apply >/dev/null 2>&1
fi
# The arm64 value answers only when the profile could not: the message this feeds must
# print something actionable rather than an empty name.
BASELINE_PRIMARY="${TAC_HOST_BASELINE_MODEL:-cuda-qwen4-35b-a3b/qwen4-35b-a3b}"
# Resolved AFTER tac_host_profile_apply so systemd/fleet-model-reconcile.service (no env.sh)
# sees the host profile's TAC_SWEEP_PRIMARY, while an explicit caller override still wins.
SWEEP_PRIMARY="${_caller_sweep_primary:-${TAC_SWEEP_PRIMARY:-cheaper-inference/deepseek-v4.1-flash-1017}}"
CONFIG="${OPENCLAW_CONFIG:-$HOME/.openclaw/openclaw.json}"

# warn - the tool's ONE stderr path, so every refusal has the same shape (10.7).
warn() { printf '%s\n' "$*" >&2; }
# die - a refusal: the message through warn, then exit 2 (2 = refused, nothing changed).
die() { warn "fleet-model: $*"; exit 2; }

# _current_primary - the fleet's primary model id as the config holds it, or empty when
# the config cannot be read (the caller refuses rather than switching blind).
_current_primary() {
    "$FLEET_PYTHON" - "$CONFIG" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    print("")
    raise SystemExit(0)
m = (d.get("agents", {}).get("defaults", {}) or {}).get("model") or {}
if isinstance(m, dict):
    print(m.get("primary") or "")
elif isinstance(m, str):
    print(m)
else:
    print("")
PY
}

# _set_primary <model-id> - write the global default through the documented writer; the
# caller reports the failure, so this stays quiet on success and returns the writer's status.
# The writer's OWN message is KEPT (v11): `openclaw` answers "Unknown model provider x" when a
# box's provider id has moved, and discarding that turned an exact diagnosis into a sweep that
# said only "FAILED to set ... the fleet will keep being denied the lane" (2026-12-08).
_set_primary() {
    local _err=""
    # 2>&1 >/dev/null: capture STDERR only; stdout is the writer's own chatter.
    if _err=$(openclaw models set "$1" 2>&1 >/dev/null); then
        return 0
    fi
    warn "${_err:-openclaw models set $1 failed with no message}"
    return 1
}

# _save_primary <model-id> - persist the previous primary atomically, then READ IT BACK.
# Non-zero means "not saved", and the caller must then refuse the switch: the slot is the
# only record of what to restore, so a slot that cannot be written AND verified is worse
# than no switch at all (measured 2026-11-10T00:53Z, a 0-byte slot left the fleet on the
# paid lane).  The write goes through tools/fsutil.py - fsync, then os.replace - so a
# crash mid-write leaves the OLD bytes rather than a truncated file.
_save_primary() {
    local value="$1" readback=""
    if ! PYTHONPATH="$_FLEET_REPO_ROOT" "$FLEET_PYTHON" - "$STATE" "$value" <<'PY'
import sys
from tools.fsutil import atomic_write_text

try:
    atomic_write_text(sys.argv[1], sys.argv[2] + "\n")
except OSError as exc:
    sys.stderr.write(f"cannot write {sys.argv[1]}: {exc}\n")
    raise SystemExit(1)
PY
    then
        return 1
    fi
    # swallow-ok: an unreadable slot IS the answer - the comparison below fails on it
    readback="$(cat -- "$STATE" 2>/dev/null)"
    [[ -n "$readback" && "$readback" == "$value" ]]
}

case "${1:-status}" in
    -h|--help)
        echo "usage: fleet-model.sh sweep|restore|status|reconcile"
        ;;
    sweep)
        _cur="$(_current_primary)"
        if [[ -z "$_cur" ]]; then
            die "cannot read the current primary from $CONFIG — refusing to switch blind"
        fi
        if [[ "$_cur" == "$SWEEP_PRIMARY" ]]; then
            echo "fleet-model: primary is already $SWEEP_PRIMARY — nothing to save"
            exit 0
        fi
        # SAVE BEFORE SWITCHING, and only switch on a slot that was read back.  A switch
        # whose return cannot be reconstructed strands the fleet on the paid lane, which
        # is the defect this ordering exists to prevent.
        if ! _save_primary "$_cur"; then
            die "could not save $_cur to $STATE — refusing to switch; the fleet stays on $_cur"
        fi
        if ! _set_primary "$SWEEP_PRIMARY"; then
            rm -f "$STATE"
            die "FAILED to set $SWEEP_PRIMARY — the fleet will keep being denied the lane"
        fi
        echo "fleet-model: fleet primary $_cur -> $SWEEP_PRIMARY (previous saved)"
        ;;
    restore)
        if [[ ! -f "$STATE" ]]; then
            # "no saved primary" read as "the fleet has no primary" — the state file is only
            echo 'fleet-model: nothing to restore — the fleet is unchanged (no switch is left un-restored)'
            exit 0
        fi
        _saved="$(cat -- "$STATE")"
        if [[ -z "$_saved" ]]; then
            warn "fleet-model: $STATE holds no previous primary — leaving the fleet on the sweep model"
            warn "fleet-model: recover with: openclaw models set $BASELINE_PRIMARY"
            # 2 = refused, nothing changed (the same status every other refusal returns).
            exit 2
        fi
        if ! _set_primary "$_saved"; then
            die "FAILED to restore $_saved — set it by hand: openclaw models set $_saved"
        fi
        rm -f "$STATE"
        echo "fleet-model: fleet primary restored to $_saved"
        ;;
    reconcile)
        # THE RED STATE, RECOVERED (v13).  `status` names the recovery line for a human; this
        # runs it, so a boot leaves the fleet on a lane that answers rather than waiting for
        # someone to notice.  Two shapes, and the slot decides which:
        #   * a slot holds the previous primary -> restore it (the ordinary return);
        #   * no slot, and the fleet is ON the sweep model -> the RED state, whose only
        #     recovery is the ruled baseline.  Every other primary is left alone: the fleet
        #     may be on a different deliberate row (an autotuned lane, say), and overwriting
        #     that would be this tool inventing an opinion it was never given.
        _cur="$(_current_primary)"
        if [[ -z "$_cur" ]]; then
            die "cannot read the current primary from $CONFIG — refusing to reconcile blind"
        fi
        # A MEASUREMENT IN PROGRESS IS NOT A LOST SWITCH (v14).  A live sweep holds a slot
        # and sits on the sweep model BY DESIGN, so reconciling it would restore the fleet
        # underneath the run and corrupt what it is measuring.  bin/heavy-job names the
        # holder for a bench or a clean-room, so a busy card defers — the same question, asked
        # in the same order, as bin/llama-lane-retry.sh.  Measured 2026-12-10: a finished
        # autotune left this exact slot behind with the primary still on the sweep model, so
        # the case is real on both sides of the boundary.
        _heavy="${TAC_HEAVY_JOB_BIN:-$_FLEET_REPO_ROOT/bin/heavy-job}"
        if _status="$("$_heavy" --status 2>&1)" && [[ "$_status" == *BUSY* ]]
        then
            warn "fleet-model: DEFERRED — a heavy job holds the card (${_status#heavy-job: })"
            warn "fleet-model: a switch it is measuring is not a lost one; the run's own restore returns the fleet"
            exit 2   # 2 = refused/deferred, nothing changed
        fi
        _saved=""
        # swallow-ok: an absent slot IS the answer here - reconciliation falls to the baseline arm
        _saved="$(cat -- "$STATE" 2>/dev/null)"
        if [[ -n "$_saved" ]]; then
            if ! _set_primary "$_saved"; then
                die "FAILED to restore $_saved — set it by hand: openclaw models set $_saved"
            fi
            rm -f "$STATE"
            echo "fleet-model: reconciled — fleet primary $_cur -> $_saved (the saved slot)"
            exit 0
        fi
        if [[ "$_cur" != "$SWEEP_PRIMARY" ]]; then
            echo "fleet-model: nothing to reconcile — the fleet is on $_cur, and no switch is pending"
            exit 0
        fi
        if ! _set_primary "$BASELINE_PRIMARY"; then
            die "FAILED to set the baseline $BASELINE_PRIMARY — set it by hand"
        fi
        echo "fleet-model: reconciled — RED state cleared, fleet primary $_cur -> $BASELINE_PRIMARY"
        ;;
    status)
        _cur="$(_current_primary)"
        _saved=""
        _slot=0
        # swallow-ok: an absent slot IS the answer here - it prints as "none", i.e. no switch is pending
        if _saved="$(cat -- "$STATE" 2>/dev/null)"; then
            _slot=1
        fi
        echo "primary=$_cur"
        if (( _slot == 1 )); then
            echo "saved=$_saved"
        else
            echo "saved=none"
        fi
        # RED when the fleet is ON the sweep model and the slot holds nothing to restore:
        # the return is unrecoverable from state, so it needs a human and the ruled baseline.
        if [[ "$_cur" == "$SWEEP_PRIMARY" ]] \
            && { (( _slot == 0 )) || [[ -z "$_saved" ]]; }
        then
            warn "fleet-model: RED — the fleet is on the sweep model $SWEEP_PRIMARY"
            warn "fleet-model: $STATE holds no previous primary, so nothing can be restored"
            warn "fleet-model: recover with: openclaw models set $BASELINE_PRIMARY"
            # 1 = the fleet is on the wrong lane with no way back, distinct from a refusal (2)
            # and from usage (64).
            exit 1
        fi
        ;;
    *)
        warn "usage: fleet-model.sh sweep|restore|status|reconcile"
        # 64 = usage (sysexits EX_USAGE), distinct from a refusal's 2.
        exit 64
        ;;
esac
# end of file

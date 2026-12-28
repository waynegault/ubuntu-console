#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 17
#   v17 (2026-12-28): document usage exit 2 code (§18.3 9.7).
#   v16 (2026-12-26): release_suspend goes through the locked,
#     owner-checked _tac_suspend_clear_own instead of an unlocked
#     pid-check-then-rm, and a failed clear is named rather than
#     reported as released (audit batch C).  The state contract's
#     invalidator edge recognises the helper as the delete.
#   v13 (2026-12-19): heavy-job entry is class-aware — pass through only
#     inside a measure session (legacy HEAVY_JOB_HELD=1 reads as measure);
#     inside batch/serve it re-execs through `heavy-job --class measure`,
#     which takes the missing lock or refuses measure-inside-serve (exit 4).
#   v12 (2026-12-04): the documented example read follows gguf_ctx (8) — tps 18, p2_tps 26.
#   v11 (2026-11-20): the empty-lane refusal now comes AFTER the usage exit.  v9 put it above the
#   usage block, so a no-argument call — what tests/unit/38-heavy-job.bats uses to prove the
#   heavy-job wiring, and the usage exit's own documented contract — answered a question it was
#   not asked, and exited 1 instead of 2.  A usage error with nothing to act on stays a usage error.
#   v10 (2026-11-18): classify all remaining swallow sites so retune-band-chunk.sh has zero
#   unclassified swallows in tools/contracts-swallows-baseline.tsv.
#   v9 (2026-11-18): the lane this chunk needs down is resolved from THIS box's profile
#   (_tac_cuda_lane_unit), and an empty answer REFUSES the chunk — the old fallback named the
#   XPS's unit in code shared with the ASUS box, so a profile-less shell would have retuned
#   against the wrong machine's lane and reported success.
#   v8 (2026-10-11): the release removes only the marker (the "<file>.owner"
#   companion is gone — bin/_tac-bin-lib.sh v5 records the pid IN the marker) and
#   uses the renamed _tac_suspend_pid.
#   v7 (2026-10-03): the release keeps a literal `rm -f "$SUSPEND"` in this file
#   (owner-guarded) so state-contracts.yaml's invalidator check still sees it;
#   the swallow sites in the shared lib are classified.
#   v6 (2026-10-03): the CUDA-suspend hold is ownership-tracked (bin/_tac-bin-lib.sh):
#   acquire records this run's pid and refuses when a live owner holds it, and an
#   EXIT trap now releases it on any exit (an abort used to leave the lane down).
#   v5 (2026-10-01): routes through bin/heavy-job so at most one saturating job runs on
#   the box at a time — see the serialisation prologue after `set -uo pipefail`.
# ==============================================================================
# retune-band-chunk.sh — run ONE chunk of the threshold-band re-tune.
#
# The row set is whatever the registry's band criterion selects NOW.  Derive it,
# never reuse a written-down list: the registry has been renumbered twice in a
# day (35 rows -> 27, rows deleted from the middle), so a hardcoded table is
# stale by the time it is read.  The criterion is field 17 — the certified decode
# `tps` — inside [2.5, 9.0]: rows near the TPS floor, where the ~10% measurement
# error the bench carries is enough to flip role admission.  (Corrected
# 2026-09-15: this header called field 17 "the p2_tps/tps ratio", which it never
# was.)
#
#   awk -F'|' '$1 ~ /^[0-9]+$/ && $18+0>=2.5 && $18+0<=9.0 {print $1, $2, $18, $26}' \
#       ~/.llm/models.conf
#
# Why a wrapper rather than run-autotune-batch.sh directly:
#   * the batch needs the CUDA lane kept DOWN for the whole chunk.  Between
#     benches the GPU is briefly free, and the watchdog's policy is to start the
#     CUDA lane whenever the GPU is free — which would steal VRAM mid-sweep.
#     That is exactly what the CUDA suspension file is for.
#   * /dev/shm is wiped by a WSL restart, so the suspension file must be re-set
#     after every reboot.  That is the step that is easy to forget, so it lives
#     here next to the run.
#   * the suspension is scoped to a CHUNK and released on the way out.  It used
#     to be left behind, which held the CUDA lane down for as long as nobody
#     remembered to delete the file — the same "silently down" failure the flag
#     exists to prevent.  If a bench lock survived a failed batch, the watchdog
#     still holds the lane down on its own.
#
# The chunk size is small (2 rows) on purpose: the WSL2 dxgkrnl context-cycle
# budget (CUDA_CYCLE_BUDGET=60, boot-scoped) is consumed by every bench spawn,
# and a 7/8B row burns most of a boot's worth.  Halting deliberately at 2 rows
# keeps the run on the safe side of the documented degradation knee.  Set
# MAX_MODELS_PER_CHUNK=0 to let the cycle budget be the only cap.
#
# Usage: retune-band-chunk.sh <row> [row ...]
#   (the batch prints the resume command for the remaining rows when it halts)
# ==============================================================================
set -uo pipefail

# ── Box-wide heavy-job serialisation (bin/heavy-job) ─────────────────────────
# At most ONE heavy job runs on this box at a time: two of them oversubscribe all
# 16 cores and starve every interactive turn (bin/heavy-job records the
# measurement).  Class-aware re-entrancy: only a measure session passes through; a
# batch/serve ancestor re-execs through heavy-job --class measure (below).  The path is resolved from this
# script's own location so the guard does not depend on ~/.local/bin being on PATH
# (a CI runner's PATH is not the box's).
if [[ "${HEAVY_JOB_HELD:-}" != "measure" && "${HEAVY_JOB_HELD:-}" != "1" ]]; then
    exec "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/heavy-job" --class measure \
        "${BASH:-bash}" "${BASH_SOURCE[0]}" "$@"
fi

_SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Shared suspend-ownership helpers — see bin/_tac-bin-lib.sh.  Sourced by
# realpath so the repo path and any installed copy both resolve.
# shellcheck source=../bin/_tac-bin-lib.sh
source "$_SELF_DIR/../bin/_tac-bin-lib.sh"

# Same env override and default as bin/llama-watchdog.sh — keep the two in step.
SUSPEND="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"

if [[ $# -eq 0 ]]
then
    echo "usage: $0 <row> [row ...]" >&2
    exit 2  # 2 = missing row argument
fi

# The CUDA lane this chunk needs down.  The same unit bin/llama-watchdog.sh owns
# as CUDA_UNIT — a test asserts the two agree, so the name cannot drift apart.
# THIS box's lane, from its profile — never the Dell's unit name (2026-11-18).  The
# fallback was llama-cuda-llama32-3b-chat.service (the XPS box's lane, intel-xe-cuda.conf:80);
# the profile always wins, so it never fired here, but a shell without the profile would have
# retuned against the wrong machine's lane and reported success.
#
# Resolved AFTER the usage exit on purpose (v11): a no-argument call asks what the rows are,
# not what the lane is, and answering that question with a refusal about the GPU profile is
# both the wrong answer and the wrong exit status.
CUDA_LANE_UNIT="$(_tac_cuda_lane_unit)"
if [[ -z "$CUDA_LANE_UNIT" ]]; then
    # Builtin printf, not a helper: `warn` exists in most scripts/ and bin/ files but never in
    # this one, so v9's `warn` here EXITED 127 (`warn: command not found`) and never printed
    # the refusal at all — a lost diagnosis, not only a wrong status.
    printf 'retune-band-chunk: %s\n' \
        "RETUNE REFUSING: no CUDA lane resolved (profile not loaded) — nothing was measured" >&2
    exit 1
fi

# Cycle ledger, boot-scoped exactly as run-autotune-batch.sh names it (a WSL
# restart is the only leak reset and it changes the boot ID), so this reports the
# same counter the batch enforces.
# swallow-ok: an unreadable boot_id falls back to the 'unknown' suffix on the next line
_autotune_boot_id="$(tr -d '-' < /proc/sys/kernel/random/boot_id 2>/dev/null | cut -c1-12)"
_cycle_file="/dev/shm/autotune-cuda-cycles-${_autotune_boot_id:-unknown}"
# swallow-ok: an unreadable or absent cycle ledger defaults to 0 cycles
cycle_now() { [[ -f "$_cycle_file" ]] && cat "$_cycle_file" 2>/dev/null || echo 0; }

if ! _tac_suspend_acquire "$SUSPEND"; then
    _owner_pid="$(_tac_suspend_pid "$SUSPEND")"
    echo "[retune] REFUSING: $SUSPEND is held by a live run (owner pid ${_owner_pid:-unknown}) - another bench may own the card." >&2
    exit 1
fi
# warn — the one stderr writer for the release paths below (the redirect
# sits on the closing brace, so this definition is not itself a site).
warn() {
    {
        printf '%s\n' "$*"
    } >&2
}

# release_suspend — remove the hold ONLY when THIS run owns it (card 7d3e7b95),
# through the locked owner-checked clear: the unlocked pid-check-then-rm
# could delete a marker a takeover acquirer stamped between check and rm.
# Silent on success/not-ours, so it is safe as the EXIT trap; a clear that
# fails is named.  state-contracts.yaml's invalidator check recognises
# _tac_suspend_clear_own as the reviewed delete for this path.
release_suspend() {
    [[ "$(_tac_suspend_pid "$SUSPEND")" == "$$" ]] || return 0
    if _tac_suspend_clear_own "$SUSPEND"; then
        return 0
    fi
    warn "[retune] WARNING: could not clear own suspend marker $SUSPEND - marker left"
    return 1
}
# Release on ANY exit, SIGINT/SIGTERM included: a hold left behind keeps the CUDA
# lane down until someone notices, which is the failure this guards (card 7d3e7b95).
trap release_suspend EXIT
echo "[retune] CUDA lane suspended for this chunk ($SUSPEND, owner $$)"

# The suspension file only tells the WATCHDOG to stand the lane down, and the
# watchdog runs on a 300s timer — so for up to five minutes the lane still holds
# ~3.5 GB of the 4 GB card.  The batch's own drain will not evict it either: a
# systemd unit's server is PROTECTED there by design, so it is never reaped.  The
# result is rows that burn on "VRAM baseline not cleared" and measure nothing, which
# is exactly what chunk 2 did (2026-09-15: rows 5 and 7, 3506 MiB still held,
# ledger 0/60).  So stand the lane down HERE, and refuse to start a chunk if the
# card cannot be freed.
release_lane() {
    if [[ "$(_tac_suspend_pid "$SUSPEND")" == "$$" ]]; then
        if release_suspend; then
            echo "[retune] CUDA lane released ($SUSPEND removed) - the watchdog may start it again"
        else
            warn "[retune] CUDA lane NOT released ($SUSPEND still stands) - see the warning above"
        fi
    else
        # Not ours (or already released): leave another run's hold in place.
        echo "[retune] $SUSPEND is held by another run - leaving it in place" >&2
    fi
}

# swallow-ok: systemctl is-active exit status is the condition being tested
if systemctl --user is-active --quiet "$CUDA_LANE_UNIT" 2>/dev/null; then
    echo "[retune] stopping $CUDA_LANE_UNIT (the suspension file alone leaves it up until the watchdog's next tick)"
    # swallow-ok: stop is verified by the polling loop and active check immediately below
    systemctl --user stop "$CUDA_LANE_UNIT" 2>/dev/null || true
fi

# Wait for the lane to actually be down (systemd stop is not instant: the server
# unwinds its CUDA context first, which is the whole reason the card is not free
# the moment the unit is stopped).
_waited=0
while (( _waited < 60 ))
do
    # swallow-ok: non-zero exit from is-active means the unit is down, which exits the wait loop
    systemctl --user is-active --quiet "$CUDA_LANE_UNIT" 2>/dev/null || break
    sleep 5
    _waited=$((_waited + 5))
done

# swallow-ok: post-stop verification check; if still active, the block below refuses and exits 1
if systemctl --user is-active --quiet "$CUDA_LANE_UNIT" 2>/dev/null; then
    echo "[retune] REFUSING: $CUDA_LANE_UNIT is still active after ${_waited}s, so the bench would refuse its VRAM baseline and measure nothing." >&2
    release_lane
    exit 1
fi

# swallow-ok: diagnostic free-VRAM readout for the log; the batch runs its own strict baseline gate
_free_mib="$(nvidia-smi --query-gpu=memory.free --format=csv,noheader,nounits 2>/dev/null | tr -dc '0-9' || true)"
echo "[retune] CUDA lane down (${_waited}s); card free: ${_free_mib:-unknown} MiB"
echo "[retune] cycle budget before: $(cycle_now)/60"
echo

MAX_MODELS_PER_CHUNK="${MAX_MODELS_PER_CHUNK:-2}" \
    bash "$_SELF_DIR/run-autotune-batch.sh" "$@"
rc=$?

echo
echo "[retune] batch exit=${rc} ; cycle budget after: $(cycle_now)/60"
release_lane
exit "$rc"

# end of file

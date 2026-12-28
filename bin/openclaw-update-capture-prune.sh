#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 10
#   v10 (2026-12-28): convert 41 single-bracket [ ... ] tests to [[ ... ]] (§18.3 6.7).
#   v9 (2026-12-28): document 5 helper functions directly above definitions (§18.3 9.5).
#   v8 (2026-12-28): add explicit *) default arm to tag parser case (§18.3 4.2.4).
#   v7 (2026-12-21): name what the Trash-reclaim branch destroyed. It counted the removal and
#   logged nothing about the subject, so the permanent deletion of a 1.1 GB credential-bearing
#   Doctor capture at 2026-12-17T05:10:26Z left one anonymous line and had to be reconstructed
#   from directory mtimes. A retention tool that cannot say what it deleted cannot be audited
#   after the fact. Retention policy and the set of what is deleted are unchanged.
#   v6 (2026-10-17): add pass C, the update-STAGING sweep. An interrupted package update
#   leaves its staging area behind and nothing on this host owned it:
#     <node_modules>/.openclaw.package-activation-<hash>.superseded-<uuid>/   (16 KB, 2026-10-16)
#     /tmp/.openclaw.update-stage-*
#   The capture store and the staging area are two halves of the same retention gap, so one
#   unit bounds both. Same discipline (stage to Trash, reclaim after STAGING_D) and the same
#   refusal to guess: only the `.superseded-` form matches, so an update IN FLIGHT — whose
#   activation dir carries no such suffix — can never be swept. Runs independently of the
#   capture store and of the status fail-safe; it changes nothing when there is nothing to do.
#   v5 (2026-10-14): rename this file's logging helper to `_cap_log` so `log` is defined ONCE
#   in the tree, in bin/_tac-bin-lib.sh (tests/tactical-console-fast.bats pins it, card
#   a1076d6f).  It cannot adopt the shared `log`: that one either prints OR appends, never
#   both, while this helper `tee`s to LOGF and stdout together.  No behaviour change.
#   v4 (2026-10-14): add the trailing `# end of file` marker the CI hygiene test requires
#   (bin/*.sh is in its corpus); its absence left CI red for every pusher.
#   v3 (2026-10-14): remove the 13 unclassified swallow sites so the shared contracts gate
#   stops refusing every pusher.  Nine are classified with a `# swallow-ok:` reason (the
#   status/stat/trash redirects are fail-safe by design and the outcome is logged below
#   each).  Four were genuinely silent and are now audible: node's parse error, a failed
#   `du` that quietly disabled the size cap, an unparseable Trash DeletionDate, and a
#   failed Trash reclaim.  The retention policy and what is deleted are unchanged.
#
# openclaw-update-capture-prune.sh — bound the OpenClaw update-capture store.
#
# WHY THIS EXISTS (2026-10-13)
#
# `~/.openclaw.update-captures/` holds one recovery set per update/Doctor run, each
# ~1 GB (roots = every agent's openclaw-agent.sqlite). The updater documents these as
# MANUAL-removal only — "recovery bundles are not automatically pruned. Keep it until
# you have checked the updated installation; removal is manual"
# (docs/cli/update/how-updates-run.md) — and nothing here pruned them, so the store
# reached 9.1 GB across 9 sets by 2026-10-13, five of them standalone Doctor baselines
# created within a single day. This unit is that missing retention policy.
#
# POLICY (conservative — these are forensic bundles, so err on keeping):
#   * NEVER remove the current `lastRun` set (the updater may still reference it).
#   * NEVER remove the newest set of ANY kind, nor the newest SEALED set
#     (one with manifest.json) — belt-and-braces so the most recent forensic
#     baseline always survives even if the status read is unavailable.
#   * Remove UNSEALED/incomplete sets older than MIN_UNSEALED_H (default 24 h):
#     no manifest = no blob->path map = nothing restorable, pure superseded evidence.
#   * Remove SEALED sets older than SEALED_RETENTION_D (default 7 d), except the
#     newest sealed (above).
#   * Removal is STAGED: the set is moved to Trash (recoverable) and the Trash entries
#     this store created are permanently reclaimed only once older than STAGING_D
#     (default 7 d). Recoverable first, reclaimed later.
#
# SAFETY:
#   * The authoritative set list comes from `openclaw update status --json`
#     (runId + status). Deleting a directory clears its entry — verified 2026-10-13.
#   * FAIL-SAFE: if that status cannot be read, or yields no `lastRun` id, the script
#     REFUSES to prune (a no-op with a warning) — an active lastRun can be an unsealed
#     set indistinguishable from the rest, so pruning blind could destroy it.
#   * Age comes from `stat -c %W` (birth time, which userspace cannot set), falling
#     back to %Y only when birth is 0/unavailable. NEGATIVE ages are REJECTED
#     (clock-step guard: a future mtime would otherwise pass an upper-bound test).
#   * `--dry-run` prints the plan and changes nothing.
#   * A no-op exits 0 (a green unit means the job RAN, not that it found something).
#
# Verify:
#   openclaw-update-capture-prune.sh --dry-run
#   journalctl --user -u openclaw-update-capture-prune.service -n50

set -uo pipefail

STORE="${OPENCLAW_UPDATE_CAPTURES:-$HOME/.openclaw.update-captures}"
MIN_UNSEALED_H="${MIN_UNSEALED_H:-24}"
SEALED_RETENTION_D="${SEALED_RETENTION_D:-7}"
STAGING_D="${STAGING_D:-7}"
CAP_GB="${CAP_GB:-8}"
LOGF="${LOGF:-$HOME/.local/state/openclaw-update-capture-prune.log}"
# Test seam: point at a status JSON file instead of invoking the CLI.
STATUS_JSON_FILE="${OPENCLAW_UPDATE_STATUS_JSON:-}"
TRASH_FILES="$HOME/.local/share/Trash/files"
TRASH_INFO="$HOME/.local/share/Trash/info"

DRY=0
[[ "${1:-}" == "--dry-run" ]] && DRY=1

export PATH="$HOME/.local/bin:/home/linuxbrew/.linuxbrew/bin:/usr/local/bin:/usr/bin:/bin"

mkdir -p "$(dirname "$LOGF")"
# Log a timestamped message to stdout and the capture-prune log file.
_cap_log() { printf '%s %s\n' "$(date '+%F %T')" "$*" | tee -a "$LOGF"; }
# Append a timestamped message to the capture-prune log file silently.
quiet() { printf '%s %s\n' "$(date '+%F %T')" "$*" >>"$LOGF"; }

# ── pass C: update-staging leftovers (added v6, 2026-10-17) ───────────────────
# Independent of the capture store and of the status fail-safe below: those guard the
# recovery BUNDLES, this bounds the staging WEEDS the updater leaves when a run is
# interrupted. Self-contained on purpose — it must still run when the store is absent,
# so it cannot depend on `age_seconds` (defined further down, past an early exit).
STAGE_NM_ROOT="${OPENCLAW_NODE_MODULES_ROOT:-/home/linuxbrew/.linuxbrew/lib/node_modules}"
STAGE_TMP_DIR="${OPENCLAW_UPDATE_STAGE_TMP_DIR:-/tmp}"

# Echo the age in seconds of a staged capture directory (negative = suspicious).
stage_age_seconds() {  # $1 = dir; echoes age in seconds; negative = suspicious
  local d="$1" now birth mtime ts
  now=$(date +%s)
  # swallow-ok: a stat failure maps to 0 — the documented "no birth time" value; the %Y fallback is the next line
  birth=$(stat -c %W "$d" 2>/dev/null || echo 0); [[ -n "$birth" ]] || birth=0
  # swallow-ok: guards the arithmetic from a non-numeric %W on a filesystem without birth time; the else is the mtime fallback
  if [[ "$birth" -gt 0 ]] 2>/dev/null; then ts=$birth; else
    # swallow-ok: as above — a %Y failure maps to 0, and a vanished dir then fails at the staging step, which reports it
    mtime=$(stat -c %Y "$d" 2>/dev/null || echo 0); [[ -n "$mtime" ]] || mtime=0; ts=$mtime
  fi
  echo $(( now - ts ))
}

# Sweep expired staged directories and delete them safely.
stage_sweep() {
  local d base age
  local -a matches=()
  shopt -s nullglob
  matches=( "$STAGE_NM_ROOT"/.openclaw.package-activation-*.superseded-* )
  local -a tmp_matches=( "$STAGE_TMP_DIR"/.openclaw.update-stage-* )
  matches+=( "${tmp_matches[@]}" )
  shopt -u nullglob
  [[ "${#matches[@]}" -gt 0 ]] || return 0
  for d in "${matches[@]}"; do
    [[ -d "$d" ]] || continue
    base="$(basename "$d")"
    age="$(stage_age_seconds "$d")"
    # swallow-ok: the clock-step guard; age is always an integer and the negative case is logged on the next line
    if [[ "$age" -lt 0 ]] 2>/dev/null; then
      _cap_log "WARN   $base  age=${age}s (negative — clock step?); keeping, not deleting"; continue; fi
    if [[ "$age" -gt $(( STAGING_D * 86400 )) ]]; then
      if [[ "$DRY" -eq 1 ]]; then
        _cap_log "DRY    would trash $base  (stale update staging, age $(( age/86400 ))d)"
      # swallow-ok: handled — the else branch logs "ERROR failed to trash … — keeping"; the redirect hides only trash's message
      elif trash "$d" 2>/dev/null; then
        _cap_log "trash  $base  (stale update staging, age $(( age/86400 ))d)"
      else
        _cap_log "ERROR  failed to trash $base — keeping"
      fi
    else
      quiet "keep   $base  (update staging, age $(( age/3600 ))h <= ${STAGING_D}d)"
    fi
  done
  return 0
}

stage_sweep

[[ -d "$STORE" ]] || { _cap_log "store absent: $STORE — nothing to do"; exit 0; }

# ── authoritative status (FAIL-SAFE: no status ⇒ no prune) ───────────────────
tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
if [[ -n "$STATUS_JSON_FILE" && -r "$STATUS_JSON_FILE" ]]; then
  cp "$STATUS_JSON_FILE" "$tmp"
else
  # An unreadable status is FAIL-SAFE by design: the node parse below then yields no
  # lastRun id and the script logs an explicit WARN and REFUSES to prune — so these
  # redirects hide only the CLI's own error text, never the failure.
  # swallow-ok: a failed status read leaves no lastRun id; the WARN-and-refuse path below reports it
  openclaw update status --json >"$tmp" 2>/dev/null
fi

LAST_ID=""
declare -A STATUS_OF=()
while IFS=$'\t' read -r tag a b _c; do
  case "$tag" in
    LASTID=*) LAST_ID="${tag#LASTID=}" ;;
    SET)      [[ -n "${a:-}" ]] && STATUS_OF["$a"]="${b:-?}" ;;
    *) : ;;
  esac
done < <(node -e '
  const fs=require("fs"), path=require("path");
  let j={}; try { j=JSON.parse(fs.readFileSync(process.argv[1],"utf8")); } catch(e){ process.exit(0); }
  const lr=j.lastRun||{};
  console.log("LASTID="+((lr.id||lr.runId)||""));
  for (const r of (j.recoverySets||[])) {
    const id = r.runId || (r.directory ? path.basename(r.directory) : "");
    if (id) console.log(["SET", id, (r.status||"?")].join("\t"));
  }
' "$tmp")

if [[ -z "$LAST_ID" ]]; then
  _cap_log "WARN   cannot resolve current lastRun from 'openclaw update status --json' — refusing to prune (an active set may be unsealed); nothing changed"
  exit 0
fi

# Echo the age in seconds of a capture directory (negative = suspicious).
age_seconds() {  # $1 = dir; echoes age in seconds; negative = suspicious
  local d="$1" now birth mtime ts
  now=$(date +%s)
  # swallow-ok: a stat failure maps to 0 — the documented "no birth time" value; the %Y fallback is the next line
  birth=$(stat -c %W "$d" 2>/dev/null || echo 0); [[ -n "$birth" ]] || birth=0
  # swallow-ok: guards the arithmetic from a non-numeric %W on a filesystem without birth time; the else is the mtime fallback
  if [[ "$birth" -gt 0 ]] 2>/dev/null; then ts=$birth; else
    # swallow-ok: as above — a %Y failure maps to 0, and a vanished dir then fails at the staging step, which reports it
    mtime=$(stat -c %Y "$d" 2>/dev/null || echo 0); [[ -n "$mtime" ]] || mtime=0; ts=$mtime
  fi
  echo $(( now - ts ))
}

# ── pass 1: protections (lastRun id + newest sealed + newest overall) ────────
names=(); ages=(); seals=()
newest_sealed=""; newest_sealed_ts=-1
newest_any=""; newest_any_ts=-1
shopt -s nullglob
for d in "$STORE"/*/; do
  name="$(basename "$d")"
  case "$name" in .*) continue ;; esac
  [[ -d "$d" ]] || continue
  age="$(age_seconds "$d")"
  sealed=0; [[ -f "$d/manifest.json" ]] && sealed=1
  names+=("$name"); ages+=("$age"); seals+=("$sealed")
  # swallow-ok: age is always an integer; a negative age is excluded from newest-set tracking by design
  if [[ "$age" -ge 0 ]] 2>/dev/null; then
    ts=$(( $(date +%s) - age ))
    [[ "$ts" -gt "$newest_any_ts" ]] && { newest_any_ts=$ts; newest_any="$name"; }
    if [[ "$sealed" -eq 1 && "$ts" -gt "$newest_sealed_ts" ]]; then
      newest_sealed_ts=$ts; newest_sealed="$name"
    fi
  fi
done
shopt -u nullglob

[[ "${#names[@]}" -eq 0 ]] && { _cap_log "store empty: $STORE — nothing to do"; exit 0; }

# ── pass 2: decide ───────────────────────────────────────────────────────────
targets=(); reasons=()
for i in "${!names[@]}"; do
  name="${names[$i]}"; age="${ages[$i]}"; sealed="${seals[$i]}"
  st="${STATUS_OF[$name]:-}"
  if [[ "$name" == "$LAST_ID" ]]; then quiet "keep   $name  (lastRun)"; continue; fi
  # swallow-ok: the clock-step guard; age is always an integer and the negative case is logged on the next line
  if [[ "$age" -lt 0 ]] 2>/dev/null; then
    _cap_log "WARN   $name  age=${age}s (negative — clock step?); keeping, not deleting"; continue; fi
  if [[ "$name" == "$newest_any" ]]; then quiet "keep   $name  (newest set)"; continue; fi
  if [[ "$sealed" -eq 1 && "$name" == "$newest_sealed" ]]; then
    quiet "keep   $name  (newest sealed)"; continue; fi
  if [[ "$sealed" -eq 0 ]]; then
    if [[ "$age" -gt $(( MIN_UNSEALED_H * 3600 )) ]]; then
      targets+=("$name"); reasons+=("unsealed/incomplete, age $(( age/3600 ))h > ${MIN_UNSEALED_H}h${st:+, status=$st}")
    else
      quiet "keep   $name  (unsealed but age $(( age/3600 ))h <= ${MIN_UNSEALED_H}h)"
    fi
  else
    if [[ "$age" -gt $(( SEALED_RETENTION_D * 86400 )) ]]; then
      targets+=("$name"); reasons+=("sealed, age $(( age/86400 ))d > ${SEALED_RETENTION_D}d")
    else
      quiet "keep   $name  (sealed, age $(( age/86400 ))d <= ${SEALED_RETENTION_D}d)"
    fi
  fi
done

# ── backstop: size cap (oldest retireable first) ─────────────────────────────
# A failed `du` used to read as 0 KB and silently skip the size cap; say so instead.
if ! store_kb=$(du -sk "$STORE" | cut -f1) || [[ -z "$store_kb" ]]; then
  _cap_log "WARN   could not measure ${STORE} — size-cap backstop skipped for this run"; store_kb=0
fi
cap_kb=$(( CAP_GB * 1024 * 1024 ))
if [[ "$store_kb" -gt "$cap_kb" ]]; then
  _cap_log "WARN   store ${store_kb}KB exceeds cap ${cap_kb}KB — considering oldest retireable sets"
  for i in "${!names[@]}"; do
    name="${names[$i]}"
    [[ "$name" == "$LAST_ID" ]] && continue
    [[ "$name" == "$newest_any" ]] && continue
    [[ "$name" == "$newest_sealed" ]] && continue
    case " ${targets[*]} " in *" $name "*) continue ;; esac
    targets+=("$name"); reasons+=("size-cap backstop")
  done
fi

# ── act: stage to Trash ──────────────────────────────────────────────────────
if [[ "${#targets[@]}" -eq 0 ]]; then
  _cap_log "no-op: ${#names[@]} set(s) present, all within retention"
else
  for i in "${!targets[@]}"; do
    name="${targets[$i]}"; why="${reasons[$i]}"
    if [[ "$DRY" -eq 1 ]]; then
      _cap_log "DRY    would trash $name  ($why)"
    # swallow-ok: handled — the else branch logs "ERROR failed to trash … — keeping"; the redirect hides only trash's message
    elif trash "$STORE/$name" 2>/dev/null; then
      _cap_log "trash  $name  ($why)"
    else
      _cap_log "ERROR  failed to trash $name — keeping"
    fi
  done
  # swallow-ok: this size is only text for the summary line; a failed du leaves the field blank and changes no action
  [[ "$DRY" -eq 0 ]] && _cap_log "staged ${#targets[@]} set(s) to Trash; store $(du -sh "$STORE" 2>/dev/null | cut -f1)"
fi

# ── stage B: reclaim Trash entries this store created, past STAGING_D ─────────
[[ "$DRY" -eq 1 ]] && exit 0
reclaimed=0
shopt -s nullglob
for info in "$TRASH_INFO"/*.trashinfo; do
  p="$(sed -n 's/^Path=//p' "$info" | head -1)"
  case "$p" in "$STORE"/*) ;; *) continue ;; esac
  dd="$(sed -n 's/^DeletionDate=//p' "$info" | head -1)"
  [[ -n "$dd" ]] || continue
  # A malformed DeletionDate used to skip the entry silently; say so.
  if ! dts="$(date -d "$dd" +%s)"; then
    _cap_log "WARN   unparseable DeletionDate '$dd' in $(basename "$info") — not reclaiming it"; continue
  fi
  [[ "$dts" -gt 0 ]] || continue
  [[ $(( $(date +%s) - dts )) -gt $(( STAGING_D * 86400 )) ]] || continue
  base="$(basename "$info" .trashinfo)"
  if rm -rf -- "${TRASH_FILES:?}/${base:?}" "$info"; then
    # Name what was destroyed. Until 2026-12-17 this branch counted only, so the permanent
    # removal of a 1.1 GB credential-bearing Doctor capture at 05:10:26Z left one anonymous
    # line and had to be reconstructed from directory mtimes. A retention tool that cannot
    # say what it deleted cannot be audited after the fact.
    _cap_log "reclaim ${base}  (staged ${dd}, past ${STAGING_D}d)"
    reclaimed=$(( reclaimed + 1 ))
  else
    _cap_log "WARN   could not reclaim ${base} from Trash — leaving it staged"
  fi
done
shopt -u nullglob
[[ "$reclaimed" -gt 0 ]] && _cap_log "reclaimed $reclaimed staged Trash entr(y/ies) older than ${STAGING_D}d"

exit 0

# end of file

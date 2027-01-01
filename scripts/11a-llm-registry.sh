# shellcheck shell=bash
# --- Module: 11a-llm-registry ---
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 41
#   v41 (2027-01-01): default FERMION_PORT to 18096 in __llm_fermion_lane_loaded
#     so shells without FERMION_PORT exported never probe http://127.0.0.1:/health.
#   v40 (2026-12-29): __llm_loaded_file recognizes an active Fermion (.weights)
#     lane via __llm_fermion_lane_loaded on FERMION_PORT (18096).
#   v39 (2026-12-29): sync_state is a no-op when normalised output is
#     byte-identical (cmp guard + mode preserve): model list/status no
#     longer replace models.conf (new inode/mtime) on every read.
#   v38 (2026-12-28): renumber clears ACTIVE_LLM_FILE only when the removed row
#     IS the pointed-at model; deleting any other row deleted the resident
#     lane's loaded marker while it kept serving (pointer-loss audit).
#   v37 (2026-12-28): document 5 registry-lock refusal return 3 codes (§18.3 9.7).
#   v36 (2026-12-28): document __llm_registry_row_for_file() directly above definition (§18.3 9.5).
#   v35 (2026-12-27): fix orphan and short swallow-ok markers on serving identity lookup.
#   v34 (2026-12-26): __renumber_registry_locked checks its final mv
#     and keeps stdout for the remaining count alone (audit batch B).
#     The mv was unchecked, so a failed replace still remapped, synced
#     and echoed a remaining count behind rc 0.  And its warnings went
#     through __tac_info to STDOUT, which callers capture as
#     remaining=$(__renumber_registry) — a remap warning landed inside
#     the count ("Registry ... 2 models remain").  Warnings now go to
#     stderr; stdout is the number and nothing else.
#   v33 (2026-12-23): registry writers take a shared bounded flock
#     (__llm_registry_lock_acquire/_release, __llm_registry_with_lock) across
#     the whole read->rewrite->mv, so two writers cannot lose each other's
#     update.  The lock is re-entrant per shell (depth counter) because
#     __renumber_registry and __model_scan call sync_state/remap nested;
#     a nested lock on a DIFFERENT registry is refused by name rather than
#     risking a lock-ordering deadlock.  Writers in 11b/11e/09f and
#     bin/autotune-resume.sh take the same "<registry>.lock" file.
#   v32 (2026-12-22): classified 6 silent swallows.
#   v31 (2026-12-22): loaded-now witness covers every lane. sync_state
#     counted only Basalt-loaded and the model-use port, so production
#     serving on LLM_SERVICE_PORT showed no '>' row in model list while
#     the legend promised one (row 6 '* default', production row 5 loaded
#     and unmarked). __llm_loaded_file resolves Basalt > model-use >
#     production, by serving identity (/props model_path) where the lane
#     reports one; an orphan Basalt pointer with loaded:false marks the
#     production row, not the pack. __require_llm OFFLINE now names the
#     lanes it probed. Falsifiers in tests/unit/111-basalt-model.bats.
#   v30 (2026-12-22): chat falls back to the production service lane
#     (LLM_SERVICE_PORT) when neither a loaded Basalt pack nor the
#     model-use llama port serves; Basalt unloaded + production restored
#     on the service port still read OFFLINE in chat:.
#   v29 (2026-12-22): __require_llm accepts a loaded Basalt lane and
#     __llm_chat_url routes chat to BASALT_PORT; chat: probed only LLM_PORT
#     (8081, stood down for Basalt) and read a serving pack as OFFLINE.
#   v28 (2026-12-21): sync_state's width list accepts EVERY post-gguf_ctx width
#     (50..ncols), not only ncols-1/ncols.  Columns since gguf_ctx arrived one
#     trailing field at a time (50 moe_placement, 51 engram, 52 pack_sha256,
#     53 spec_draft_sampling), so each of those widths is a real schema a live
#     row may carry; keyed on ncols-1, the 52-wide header already passed
#     50-field rows through verbatim and the 53-wide header added 51-field
#     rows — never padded, never is_default/in_vram-synced, silently.
#   v26 (2026-12-18): sync_state flags a .basalt active row in_vram=yes from the
#     Basalt lane's own /health (BASALT_PORT, loaded:true), not from the llama
#     server probe — a Basalt pack serves through bin/basalt-lane.sh and never
#     binds LLM_PORT, so the old probe read a serving pack as idle in `model list`.
#   v25 (2026-12-08): the gguf_ctx insert-at-8 now fires only on PRE-gguf_ctx rows
#     (NF <= 49 — the schema was 49 fields wide before the column).  Every writer
#     keyed it on NF < ncols, so the day the engram column made the header 51 wide,
#     each live 50-field row — post-gguf_ctx, missing only a TRAILING column —
#     would have had fields 8..50 shifted right and gguf_ctx blanked by the next
#     sync_state / set_field.  Post-gguf_ctx short rows now pad at the end, and
#     sync_state's width list names 49 again so pre-gguf_ctx rows are not skipped
#     as "unexpected width".
#   v24 (2026-12-04): sync_state follows gguf_ctx (8), inserted left of ctx.  is_default/
#     in_vram move 19/20 -> 20/21 and mmap/flash_attn 15/16 -> 16/17; a pre-gguf_ctx row
#     (ncols-1) gets the blank inserted AT 8 rather than padded at the end, so ctx keeps
#     its position instead of shifting under the reader.  __llm_registry_set_field does
#     the same insert for the MATCHED row before applying the caller's field index, and
#     __save_model_ctx now writes ctx at 9.
#   v23 (2026-11-10): every registry rewrite uses a per-writer mktemp file, not
#     a shared "${LLM_REGISTRY}.tmp".  Two writers could interleave or replace
#     each other's half-written file.
#   v22 (2026-11-10): __save_model_ctx no longer swallows both writes.  An
#     autotuned ctx that never reached the registry was indistinguishable from
#     one that did; each failure now names itself and returns non-zero.
#   v21 (2026-11-10): the doc block above __llm_json_escape described the lock
#     cleaner that lives in 11d; it now describes the function beneath it.
#   v20 (2026-10-02): the registry header and column count come from ONE source,
#   LLM_REGISTRY_HEADER (01-constants): __llm_registry_sync_state emits it and
#   derives ncols from it (no literal 1..39 field list), and __renumber_registry
#   echoes it.  The remap call is no longer `|| true` — a failure is retried once
#   and then NAMED (card e0579318).
#   v16 (2026-09-27): provenance helpers for a trained artifact (card UBC-GRPO-004) —
#   __llm_provenance_dir/_path/_write/_read. A trained model still lands as an ordinary
#   registry row; the benchmark, held-out set and prompt-contract revision it was made
#   under live in a sidecar beside the registry, keyed by the model FILE name so a
#   rescan cannot move provenance onto a different model.
# ==============================================================================
# 11a-llm-registry — Registry CRUD, sync, renumber
# ==============================================================================
# @modular-section: llm-manager
# @depends: constants, design-tokens, ui-engine, hooks
# @uses: llm-server, llm-autotune
# @exports: __save_model_ctx, __llm_registry_set_field, __require_llm,
#   __llm_json_escape,
#   __llm_registry_entry_by_num, __llm_registry_entry_by_file,
#   __llm_default_file, __llm_default_entry, __llm_default_number,
#   __llm_registry_sync_state, __renumber_registry,
#   __llm_provenance_dir, __llm_provenance_path, __llm_provenance_write,
#   __llm_provenance_read

# Idempotent include guard: sub-modules are sourced both by their thin
# loader and directly by the profile/env loaders, so run the body once.
[[ -n "${__TAC_MOD_11A_LLM_REGISTRY_LOADED:-}" ]] && return 0
__TAC_MOD_11A_LLM_REGISTRY_LOADED=1


# ---------------------------------------------------------------------------
# Registry write lock — ONE bounded flock for every registry read-modify-write.
#
# The per-writer mktemp files (v23) stopped writers interleaving each other's
# TEMP file, but nothing serialised the read->rewrite->mv itself: two writers
# could both read the same registry, rewrite different rows, and the second
# mv silently discarded the first writer's update.  Every writer now runs
# under this lock: __llm_registry_set_field, __llm_registry_sync_state and
# __renumber_registry here; the profile save / mark-state / remap in
# 11b-llm-autotune.sh; __model_scan in 11e-llm-model.sh; the restore mv in
# 09f-oc-misc.sh; and the indicative-cap rewrite in bin/autotune-resume.sh
# (a standalone script, so it opens the same "<registry>.lock" file itself —
# the FILE is the protocol, this helper is only its sourced-shell form).
#
# The lock file is a never-unlinked sibling ("<registry>.lock"), the same
# mutex idiom as the bench lock: unlinking the flocked file on release would
# let a waiter hold the old inode while a third writer locks a fresh one.
#
# RE-ENTRANCY: writers nest in one shell (__renumber_registry and
# __model_scan call sync_state/remap while already holding the lock), and a
# second flock on a new fd in the same process would deadlock against
# itself, so the hold is depth-counted per shell.  A nested acquire for a
# DIFFERENT registry is refused by name: two processes nesting in opposite
# orders is the classic deadlock, and no caller needs it.  A subshell
# inherits the fd and the depth; its release only decrements its own copy,
# and closing its inherited fd does not drop the parent's lock (verified:
# flock is held per open-file-description, released when the last duplicate
# closes or on explicit unlock by the holder).
#
# BOUNDED: flock -w $LLM_REGISTRY_LOCK_WAIT_SECONDS (default 30).  A writer
# that cannot get the lock in that bound REFUSES by name and returns 3
# (lock busy, as bin/heavy-job) instead of queueing unboundedly behind a
# scan or overwriting anyway.  No flock binary is also a named refusal:
# silently degrading to the unlocked race is the failure this closes.
# @returns 0 when the lock is held (or the depth was raised), 3 on refusal.
# ---------------------------------------------------------------------------
# Conditional init, as in bin/_tac-bin-lib.sh: never reset a held lock.
: "${__LLM_REGISTRY_LOCK_FD:=}"
: "${__LLM_REGISTRY_LOCK_PATH:=}"
: "${__LLM_REGISTRY_LOCK_DEPTH:=0}"

# __llm_registry_lock_refuse <message> — name a lock refusal on the console
# when the UI helpers are loaded, on stderr when they are not (a test or a
# standalone consumer sourcing 11a alone must still hear the refusal).
function __llm_registry_lock_refuse() {
    if declare -F __tac_info >/dev/null 2>&1; then
        __tac_info "Registry" "[$1]" "${C_Error:-}"
    else
        printf 'registry lock: %s\n' "$1" >&2
    fi
}

# __llm_registry_lock_acquire [registry] — take (or nest) the registry lock.
function __llm_registry_lock_acquire() {
    local _reg="${1:-${LLM_REGISTRY:-}}"
    local _wait="${LLM_REGISTRY_LOCK_WAIT_SECONDS:-30}"
    if [[ -z "$_reg" ]]; then
        __llm_registry_lock_refuse "REFUSING registry write — no registry path is set"
        # 3 = registry lock refused (missing path, nested lock, missing flock, or busy)
        return 3
    fi
    if (( __LLM_REGISTRY_LOCK_DEPTH > 0 )); then
        if [[ "$__LLM_REGISTRY_LOCK_PATH" == "$_reg" ]]; then
            __LLM_REGISTRY_LOCK_DEPTH=$(( __LLM_REGISTRY_LOCK_DEPTH + 1 ))
            return 0
        fi
        __llm_registry_lock_refuse \
            "REFUSING nested registry lock on $_reg — this shell already holds ${__LLM_REGISTRY_LOCK_PATH}"
        # 3 = registry lock refused (missing path, nested lock, missing flock, or busy)
        return 3
    fi
    [[ "$_wait" =~ ^[0-9]+$ ]] || _wait=30
    if ! command -v flock >/dev/null 2>&1; then
        __llm_registry_lock_refuse \
            "REFUSING registry write to $_reg — flock is not available to serialise writers"
        # 3 = registry lock refused (missing path, nested lock, missing flock, or busy)
        return 3
    fi
    local _fd=""
    if ! exec {_fd}>>"${_reg}.lock"; then
        __llm_registry_lock_refuse "REFUSING registry write to $_reg — cannot open lock file ${_reg}.lock"
        # 3 = registry lock refused (missing path, nested lock, missing flock, or busy)
        return 3
    fi
    if ! flock -x -w "$_wait" "$_fd"; then
        # swallow-ok: closing the fd of a lock we never took; nothing else can release it
        { exec {_fd}>&-; } 2>/dev/null || true
        __llm_registry_lock_refuse \
            "REFUSING registry write to $_reg — another writer held ${_reg}.lock for over ${_wait}s"
        # 3 = registry lock refused (missing path, nested lock, missing flock, or busy)
        return 3
    fi
    __LLM_REGISTRY_LOCK_FD="$_fd"
    __LLM_REGISTRY_LOCK_PATH="$_reg"
    __LLM_REGISTRY_LOCK_DEPTH=1
    return 0
}

# __llm_registry_lock_release — drop one nesting level; unlock at depth zero.
function __llm_registry_lock_release() {
    (( __LLM_REGISTRY_LOCK_DEPTH > 0 )) || return 0
    __LLM_REGISTRY_LOCK_DEPTH=$(( __LLM_REGISTRY_LOCK_DEPTH - 1 ))
    (( __LLM_REGISTRY_LOCK_DEPTH > 0 )) && return 0
    local _fd="$__LLM_REGISTRY_LOCK_FD"
    __LLM_REGISTRY_LOCK_FD=""
    __LLM_REGISTRY_LOCK_PATH=""
    if [[ "$_fd" =~ ^[0-9]+$ ]]; then
        # swallow-ok: releasing a lock this shell holds; a second release is harmless
        flock -u "$_fd" 2>/dev/null || true
        # swallow-ok: closing the lock fd after unlock; closing twice is harmless
        { exec {_fd}>&-; } 2>/dev/null || true
    fi
    return 0
}

# __llm_registry_with_lock <registry> <command> [args...] — run a registry
# writer body under the lock, releasing on every exit path the body takes.
# The body's exit code is the result; a lock refusal is 3 and the body
# never runs.  This wrapper is why the writer bodies below keep their
# original multi-return shape: the lock is taken around them, not threaded
# through every return.
function __llm_registry_with_lock() {
    local _reg="$1"
    shift
    __llm_registry_lock_acquire "$_reg" || return $?
    local _rc=0
    "$@" || _rc=$?
    __llm_registry_lock_release
    return "$_rc"
}

# ---------------------------------------------------------------------------
# __llm_registry_set_field <row_num|model_file> <field_index> <value> — Rewrite one
# field of one registry row, atomically.  Used by __save_model_ctx (field 8).  Its
# field-17 twin (__save_tps) was deleted on 2026-09-16: the runtime's burn path called
# it after EVERY request, so it overwrote the autotune's certification with whatever
# the last chat or bench had just measured — which is how a validation came to
# compare a measured number against itself.
#
# The model FILE name is the row's identity, so it is the preferred key; a row NUMBER is
# accepted and resolved, but the rewrite is matched on the FILE — a `model scan` between
# the call and the write then cannot land the value on a different model.
#
# A failed or empty awk run must never truncate the registry, so the rewrite
# lands in <registry>.tmp and is moved into place only when it is non-empty AND
# still carries the header plus at least one data row (>= 2 lines).
# @returns 0 on commit, 1 when the row/field were unusable or the rewrite was
#   refused.  Callers keep their historical best-effort contract and do not
#   distinguish the two.
# ---------------------------------------------------------------------------
function __llm_registry_set_field() {
    # Cheap guards first, mirroring the body: an unusable call must fail as
    # it always did, not queue behind another writer for the lock.
    [[ -n "${1:-}" && "${2:-}" =~ ^[0-9]+$ && -f "$LLM_REGISTRY" ]] || return 1
    __llm_registry_with_lock "$LLM_REGISTRY" __llm_registry_set_field_locked "$@"
}

# __llm_registry_set_field_locked — the set_field body; caller holds the lock.
function __llm_registry_set_field_locked() {
    local row_ref="$1" field_index="$2" value="$3"
    [[ -n "$row_ref" && "$field_index" =~ ^[0-9]+$ && -f "$LLM_REGISTRY" ]] || return 1

    local row_file="" _row=""
    if [[ "$row_ref" =~ ^[0-9]+$ ]]; then
        _row="$row_ref"
        row_file="$(__llm_registry_file_for_row "$row_ref")"
    else
        row_file="$row_ref"
        _row="$(__llm_registry_row_for_file "$row_ref")"
    fi
    [[ -n "$row_file" && -n "$_row" ]] || return 1

    # Per-writer temp file: a shared "${LLM_REGISTRY}.tmp" let two writers
    # (model scan, an autotune state mark) interleave or replace each other's
    # half-written file.
    local _reg_tmp
    _reg_tmp=$(mktemp "${LLM_REGISTRY}.tmp.XXXXXX") || return 1
    # A row written before gguf_ctx (col 8) existed is one field SHORT: its ctx still
    # sits AT 8, so a field-indexed write would land on the wrong column.  Normalise it
    # to the CURRENT header width first (insert the blank at 8, then pad the tail), so
    # the caller's field index means the same column in every row.
    local _set_ncols
    _set_ncols=$(awk -F'|' '{print NF; exit}' <<< "$LLM_REGISTRY_HEADER")
    awk -F'|' -v f="$row_file" -v i="$field_index" -v v="$value" -v n="$_set_ncols" \
        'BEGIN{OFS="|"}
         $3 == f {
             # Only a PRE-gguf_ctx row (at most 49 fields — the schema width before
             # the column existed) still has ctx AT 8 and needs the insert.  A
             # post-gguf_ctx row short of the header is missing TRAILING columns only:
             # an insert at 8 would shift every field right and blank gguf_ctx.
             if (NF <= 49) {
                 for (j = n; j > 8; j--) $j = $(j - 1)
                 $8 = ""
             }
             for (j = NF + 1; j <= n; j++) $j = ""
             $i = v
         }
         {print}' \
        "$LLM_REGISTRY" > "$_reg_tmp"
    if [[ -s "$_reg_tmp" ]] && [[ "$(wc -l < "$_reg_tmp")" -ge 2 ]]
    then
        mv "$_reg_tmp" "$LLM_REGISTRY"
    else
        rm -f "$_reg_tmp"
        return 1
    fi
}

# ---------------------------------------------------------------------------
# __save_model_ctx — Persist autotune winner ctx to registry.
# Writes the value verbatim: there is no floor clamp here (autotune's own
# search decides the winner, and a small ctx is a legitimate outcome on a
# VRAM-limited card).
# ---------------------------------------------------------------------------
function __save_model_ctx() {
    local model_ref="$1"
    local ctx_val="$2"
    # The model may be named by row NUMBER or by FILE name; __llm_registry_set_field
    # resolves either and matches the row by file (the row's identity).
    [[ -n "$model_ref" && "$ctx_val" =~ ^[0-9]+$ && -f "$LLM_REGISTRY" ]] || return
    if ! __llm_registry_sync_state >/dev/null 2>&1
    then
        __tac_info "Registry" "[FAILED to sync the registry before saving ctx]" "$C_Error"
        return 1
    fi
    if ! __llm_registry_set_field "$model_ref" 9 "$ctx_val"
    then
        __tac_info "Registry" "[FAILED to record ctx $ctx_val for $model_ref]" "$C_Error"
        return 1
    fi
}

# ---------------------------------------------------------------------------
# __require_llm — Verify jq is installed and the local LLM is listening.
# Deduplicates the repeated jq + port checks across LLM functions.
# ---------------------------------------------------------------------------
function __require_llm() {
    if ! command -v jq >/dev/null 2>&1
    then
        printf '%s\n' "${C_Error}[jq missing]${C_Reset} Install: sudo apt install -y jq"
        return 1
    fi
    # A loaded Basalt pack is a serving local LLM on BASALT_PORT; it never
    # binds LLM_PORT, so the llama probe alone reads it as OFFLINE.
    if __llm_basalt_lane_loaded
    then
        return 0
    fi
    if __test_port "$LLM_PORT" >/dev/null 2>&1
    then
        return 0
    fi
    # Production service lane (host profile port): after a Basalt lane is
    # stood down/restored, this is the serving chat server even though the
    # model-use port is closed.
    if [[ -n "${LLM_SERVICE_PORT:-}" && "$LLM_SERVICE_PORT" != "$LLM_PORT" ]] \
        && __test_port "$LLM_SERVICE_PORT" >/dev/null 2>&1
    then
        return 0
    fi
    local _svc_note="no production service port on this box"
    if [[ -n "${LLM_SERVICE_PORT:-}" ]]; then
        _svc_note="nothing on production port $LLM_SERVICE_PORT"
    fi
    local _offline="[OFFLINE — no Basalt pack loaded, "
    _offline+="nothing on model-use port $LLM_PORT, $_svc_note]"
    __tac_info "Llama Server" "$_offline" "$C_Error"
    return 1
}

# ---------------------------------------------------------------------------
# __llm_chat_url — chat-completions URL for the ACTIVE lane: Basalt pack
# loaded -> BASALT_PORT, otherwise the llama lane (LOCAL_LLM_URL).
# ---------------------------------------------------------------------------
function __llm_chat_url() {
    if __llm_basalt_lane_loaded
    then
        printf 'http://127.0.0.1:%s/v1/chat/completions\n' "${BASALT_PORT:-18095}"
    elif __test_port "$LLM_PORT" >/dev/null 2>&1
    then
        printf '%s\n' "$LOCAL_LLM_URL"
    elif [[ -n "${LLM_SERVICE_PORT:-}" && "$LLM_SERVICE_PORT" != "$LLM_PORT" ]] \
        && __test_port "$LLM_SERVICE_PORT" >/dev/null 2>&1
    then
        printf 'http://127.0.0.1:%s/v1/chat/completions\n' "$LLM_SERVICE_PORT"
    else
        printf '%s\n' "$LOCAL_LLM_URL"
    fi
}

# ---------------------------------------------------------------------------
# __llm_json_escape — escape one string for the registry's JSON fields.
# @returns 0 always; prints the escaped value.
# ---------------------------------------------------------------------------
function __llm_json_escape() {
    local raw="${1:-}"
    raw="${raw//\\/\\\\}"
    raw="${raw//\"/\\\"}"
    raw="${raw//$'\n'/\\n}"
    raw="${raw//$'\r'/\\r}"
    raw="${raw//$'\t'/\\t}"
    printf '%s' "$raw"
}

# ---------------------------------------------------------------------------
# __llm_registry_entry_by_num — Resolve a registry entry by model number.
# Validates that target is numeric before querying.
# @returns 0 on success, 1 if the registry or requested entry is unavailable.
# ---------------------------------------------------------------------------
function __llm_registry_entry_by_num() {
    local target="${1:-}"
    # Validate target is numeric
    [[ ! "$target" =~ ^[0-9]+$ ]] && return 1
    [[ -n "$target" && -f "$LLM_REGISTRY" ]] || return 1
    # swallow-ok: no matching row is the ordinary "unknown number" answer; awk's exit status is not consulted
    awk -F'|' -v n="$target" '$1 == n {print; exit}' "$LLM_REGISTRY" 2>/dev/null
}

# ---------------------------------------------------------------------------
# __llm_registry_entry_by_file — Resolve a registry entry by GGUF filename.
# @returns 0 on success, 1 if the registry or requested entry is unavailable.
# ---------------------------------------------------------------------------
function __llm_registry_entry_by_file() {
    local target_file="${1:-}"
    [[ -n "$target_file" && -f "$LLM_REGISTRY" ]] || return 1
    # swallow-ok: no matching row is the ordinary "unknown file" answer; awk's exit status is not consulted
    awk -F'|' -v f="$target_file" '$3 == f {print; exit}' "$LLM_REGISTRY" 2>/dev/null
}

# ---------------------------------------------------------------------------
# __llm_registry_field <model_file> <column> — the value of a NAMED registry column
# for the row whose `file` column is <model_file>, or empty.
#
# WHY A NAME LOOKUP EXISTS AT ALL (2026-09-28): the launch paths read this file
# POSITIONALLY, and a positional reader cannot see a column the header has grown.  A
# setting that the serve path and the bench/autotune path must AGREE on is therefore
# asked for by name here, so neither side can be silently off by one field.
#
# CONTRACT — empty means "the registry says nothing about this", which every caller
# turns into "emit no flag" (llama.cpp's own default).  An absent column, an absent
# row and a blank cell are deliberately the same answer; no value is invented here.
# An unreadable registry is warned about rather than reported as "not configured",
# because those are different facts and only one of them is silent.
# ---------------------------------------------------------------------------
function __llm_registry_field() {
    local _file="${1:-}" _col="${2:-}" _val=""
    [[ -n "$_file" && -n "$_col" && -f "$LLM_REGISTRY" ]] || return 0
    if ! _val=$(awk -F'|' -v col="$_col" -v want="$_file" '
        NR == 1 { for (i = 1; i <= NF; i++) if ($i == col) idx = i; next }
        idx == 0 { next }
        $3 == want { print $idx; exit }
    ' "$LLM_REGISTRY")
    then
        __tac_info "Warning" "[could not read $LLM_REGISTRY for column \'$_col\' - emitting no flag]" "$C_Warning"
        return 0
    fi
    printf '%s\n' "$_val"
}

# ---------------------------------------------------------------------------
# __llm_registry_file_for_row / __llm_registry_row_for_file — the two DIRECTIONS
# between a row NUMBER and a model FILE name, built on the entry lookups above.
#
# The FILE name (field 3) is the row's definitive identity.  Row numbers are assigned by
# `model scan` and shift whenever a model is added or removed — on 2026-09-16
# registering one new model moved every model after it down a row (26 became 27), which
# silently invalidated a queued list of row numbers, and a number captured before a scan
# points at a different model afterwards.  So anything that must survive a rescan — a
# save target, a queued row, a stored selection — keys on the file name and resolves to
# a number only for display.  These wrappers exist so callers do not each re-invent the
# awk (and cannot pick the wrong field).
#   stdout: the value, or empty when the row/file is not in the registry.
# ---------------------------------------------------------------------------
function __llm_registry_file_for_row() {
    local entry
    entry=$(__llm_registry_entry_by_num "${1:-}") || return 0
    printf '%s\n' "$(printf '%s' "$entry" | cut -d'|' -f3)"
}

# Print the models.conf registry row matching a given relative model file path.
function __llm_registry_row_for_file() {
    local entry
    entry=$(__llm_registry_entry_by_file "${1:-}") || return 0
    printf '%s\n' "$(printf '%s' "$entry" | cut -d'|' -f1)"
}

# ---------------------------------------------------------------------------
# Provenance for a TRAINED artifact (card UBC-GRPO-004).
#
# A trained model has to be droppable as an ordinary registry ROW — the launchers, the
# autotuner and the units all read the same 37 fields and must keep doing so — but a row
# cannot say WHY the artifact exists: which benchmark scored it, which held-out set it
# was measured on, and which revision of the served prompt contract it was trained
# under. Those live in a sidecar beside the registry. The row stays the record every
# other tool reads; the sidecar is the artifact's provenance.
#
# Keyed by the model FILE name, this file's own identity rule (see the resolvers above):
# a `model scan` that renumbers rows then cannot move provenance onto another model.
#
# The directory sits BESIDE the registry, so a test that sandboxes LLM_REGISTRY
# sandboxes its provenance too — and so the two travel together in a backup.
#
# REF: "How GRPO Trains Small Language Models with Verifiable Rewards"
#      (Benjamin Nweke, TDS, 2026-09-23) — §4, the prompt-template rule.
#      https://towardsdatascience.com/how-grpo-trains-small-language-models-with-verifiable-rewards/
# ---------------------------------------------------------------------------
function __llm_provenance_dir() {
    printf '%s/provenance\n' "$(dirname "${LLM_REGISTRY:-$HOME/.llm/models.conf}")"
}

# __llm_provenance_path <model_file> — the sidecar's path. Prints nothing useful for an
# empty name, and refuses it, so a caller cannot write provenance keyed on nothing.
function __llm_provenance_path() {
    local model_file="${1:-}"
    [[ -n "$model_file" ]] || return 1
    printf '%s/%s.json\n' "$(__llm_provenance_dir)" "${model_file##*/}"
}

# __llm_provenance_write <model_file> <benchmark> <held_out> <prompt_set_rev> <sha256> [notes]
# Atomic in the same way __llm_registry_set_field is: built in a temp file and moved in,
# so an interrupted write cannot leave a half-record behind.
function __llm_provenance_write() {
    local model_file="${1:-}" benchmark="${2:-}" held_out="${3:-}" prompt_set="${4:-}"
    local digest="${5:-}" notes="${6:-}"
    local path tmp
    path="$(__llm_provenance_path "$model_file")" || return 1
    mkdir -p "$(__llm_provenance_dir)" || return 1
    tmp="${path}.tmp.$$"
    {
        printf '{\n'
        printf '  "model_file": "%s",\n' "$(__llm_json_escape "$model_file")"
        printf '  "sha256": "%s",\n' "$(__llm_json_escape "$digest")"
        printf '  "benchmark": "%s",\n' "$(__llm_json_escape "$benchmark")"
        printf '  "held_out": "%s",\n' "$(__llm_json_escape "$held_out")"
        printf '  "prompt_set": "%s",\n' "$(__llm_json_escape "$prompt_set")"
        printf '  "registered_at": "%s",\n' "$(date -Iseconds)"
        printf '  "notes": "%s"\n' "$(__llm_json_escape "$notes")"
        printf '}\n'
    } > "$tmp" || { rm -f "$tmp"; return 1; }
    mv "$tmp" "$path" || { rm -f "$tmp"; return 1; }
    printf '%s\n' "$path"
}

# __llm_provenance_read <model_file> — the sidecar, verbatim; rc 1 when absent.
function __llm_provenance_read() {
    local path
    path="$(__llm_provenance_path "${1:-}")" || return 1
    [[ -f "$path" ]] || return 1
    cat "$path"
}

# ---------------------------------------------------------------------------
# __llm_default_file — Read the configured default GGUF filename.
# @returns 0 on success, 1 if no default model is configured.
# ---------------------------------------------------------------------------
function __llm_default_file() {
    [[ -f "$LLM_DEFAULT_FILE" ]] || return 1
    local default_file
    default_file=$(< "$LLM_DEFAULT_FILE")
    [[ -n "$default_file" ]] || return 1
    printf '%s\n' "$default_file"
}

# ---------------------------------------------------------------------------
# __llm_default_entry — Resolve the configured default model to a registry row.
# @returns 0 on success, 1 if no default is configured or it is missing from the registry.
# ---------------------------------------------------------------------------
function __llm_default_entry() {
    local default_file
    default_file=$(__llm_default_file) || return 1
    __llm_registry_entry_by_file "$default_file"
}

# ---------------------------------------------------------------------------
# __llm_default_number — Resolve the configured default model number.
# @returns 0 on success, 1 if no default is configured or it is missing from the registry.
# ---------------------------------------------------------------------------
function __llm_default_number() {
    local entry
    entry=$(__llm_default_entry) || return 1
    printf '%s\n' "${entry%%|*}"
}

# __llm_basalt_lane_loaded — true when the active row is a .basalt pack and
# its lane reports loaded on BASALT_PORT (it never binds LLM_PORT).
function __llm_basalt_lane_loaded() {
    [[ -f "$ACTIVE_LLM_FILE" ]] || return 1
    local _active=""
    _active=$(< "$ACTIVE_LLM_FILE")
    [[ "${_active,,}" == *.basalt ]] || return 1
    local _health=""
    # swallow-ok: no answer within a second is the not-serving answer
    _health=$(curl -s --max-time 1 "http://127.0.0.1:${BASALT_PORT:-18095}/health" 2>/dev/null)
    # json.dumps shape: '"loaded": true' (space after colon), not compact.
    [[ "$_health" =~ \"loaded\"[[:space:]]*:[[:space:]]*true ]] \
        && ! [[ "$_health" =~ \"loading\"[[:space:]]*:[[:space:]]*true ]]
}

# __llm_fermion_lane_loaded — true when the active row is a .weights pack and
# its lane answers HTTP 200 on FERMION_PORT (it never binds LLM_PORT).
function __llm_fermion_lane_loaded() {
    [[ -f "$ACTIVE_LLM_FILE" ]] || return 1
    local _active=""
    _active=$(< "$ACTIVE_LLM_FILE")
    [[ "${_active,,}" == *.weights ]] || return 1
    local _fport="${FERMION_PORT:-18096}" # box-literal-ok: lane default
    local _code="" _furl="http://127.0.0.1:${_fport}/health"
    # swallow-ok: unreachable FERMION_PORT within a second means not serving
    _code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 1 "$_furl" 2>/dev/null || true)
    [[ "$_code" == "200" ]]
}

# __llm_registry_file_for_identity <identity> — registry file an endpoint
# identity (full path, path suffix, or unique basename) names, or empty.
function __llm_registry_file_for_identity() {
    local _id="${1:-}"
    [[ -n "$_id" && -f "$LLM_REGISTRY" ]] || return 0
    local _hit=""
    _hit=$(awk -F'|' -v id="$_id" '
        $1 != "#" && $3 != "" {
            if ($3 == id || substr(id, length(id) - length($3)) == "/" $3) {
                print $3; exit
            }
        }' "$LLM_REGISTRY")
    if [[ -n "$_hit" ]]; then printf '%s\n' "$_hit"; return 0; fi
    # Basename only when it names exactly one row: two quants of one model
    # share a basename shape often enough that guessing would mark the
    # wrong row loaded.
    awk -F'|' -v base="${_id##*/}" '
        $1 != "#" && $3 != "" {
            n = split($3, parts, "/")
            if (parts[n] == base) { hit = $3; count++ }
        }
        END { if (count == 1) print hit }' "$LLM_REGISTRY"
}

# __llm_loaded_file <active-file> — the registry file loaded NOW, witnessed
# per lane in chat-routing order: Basalt pack loaded, model-use port,
# production service port. Empty when nothing serves (or production serves
# a file no registry row names — no '>' is the honest mark then).
function __llm_loaded_file() {
    local _active="${1:-}"
    if __llm_basalt_lane_loaded || __llm_fermion_lane_loaded; then
        printf '%s\n' "$_active"
        return 0
    fi
    local _port="" _identity="" _mapped=""
    if __llm_server_running && __test_port "$LLM_PORT"; then
        _port="$LLM_PORT"
    elif [[ -n "${LLM_SERVICE_PORT:-}" && "$LLM_SERVICE_PORT" != "$LLM_PORT" ]] \
        && __test_port "$LLM_SERVICE_PORT"; then
        _port="$LLM_SERVICE_PORT"
    else
        return 0
    fi
    # swallow-ok: declare probe; absent helper means no identity witness
    if declare -F __llm_serving_identity >/dev/null 2>&1; then
        local _expected="${_active:-identity-probe}"
        # swallow-ok: identity rc is match/mismatch/unknown; printed identity is mapped against registry
        _identity=$(__llm_serving_identity "$_port" "$_expected" 2>/dev/null) || true
        _mapped=$(__llm_registry_file_for_identity "$_identity")
    fi
    if [[ -n "$_mapped" ]]; then
        printf '%s\n' "$_mapped"
    elif [[ "$_port" == "$LLM_PORT" ]]; then
        # Model-use serving with no mappable identity: the active pointer
        # is the record model use wrote when it loaded that row.
        printf '%s\n' "$_active"
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __llm_registry_sync_state — Persist default and active flags into registry.
# Keeps models.conf as canonical state for default selection and in-VRAM model.
# @returns 0 on success or when registry is unavailable.
# ---------------------------------------------------------------------------
function __llm_registry_sync_state() {
    # Absent registry stays the documented no-op (rc 0) without taking a lock
    # beside a file that does not exist.
    [[ -f "$LLM_REGISTRY" ]] || return 0
    __llm_registry_with_lock "$LLM_REGISTRY" __llm_registry_sync_state_locked
}

# __llm_registry_sync_state_locked — the sync_state body; caller holds the lock.
function __llm_registry_sync_state_locked() {
    [[ -f "$LLM_REGISTRY" ]] || return 0

    local _reg_tmp
    _reg_tmp=$(mktemp "${LLM_REGISTRY}.tmp.XXXXXX") || return 1

    local default_file=""
    local active_file=""
    local loaded_file=""

    # swallow-ok: no default pointer set means no default row to flag — the empty value is the documented answer; one marker covers both suppressions on the line below
    default_file=$(__llm_default_file 2>/dev/null || true)

    # The pointer holds the model FILE name — the row's identity — so the default/in-VRAM
    # flags below land on the right row whatever the numbering does.  It used to hold a row
    # NUMBER, which `model scan` reassigns: a value captured before a rescan silently
    # flagged a DIFFERENT filename as the default/in-VRAM.
    if [[ -f "$ACTIVE_LLM_FILE" ]]
    then
        active_file=$(< "$ACTIVE_LLM_FILE")
    fi
    # Loaded-now is witnessed per lane (Basalt / model-use / production),
    # not read off the pointer alone: production serves with no pointer
    # written, and an orphan pack pointer outlives its unloaded server.
    loaded_file=$(__llm_loaded_file "$active_file")

    awk -F'|' -v def="$default_file" -v af="$loaded_file" \
        -v header="$LLM_REGISTRY_HEADER" 'BEGIN {
            OFS="|"
            # Always emit the canonical header first, even if the input
            # registry has lost its header line (e.g. after an interrupted
            # model-scan renumbering pass).  This prevents a headerless
            # registry from self-perpetuating across every sync_state call.
            # The header AND the column count come from the ONE definition in
            # 01-constants (LLM_REGISTRY_HEADER), never a literal here, so this
            # writer cannot drift from the schema the way the remap did.
            print header
            ncols = split(header, _hdr, "|")
        }
        $1 == "#" { next }
        # Preserve rows of unexpected width verbatim rather than dropping
        # them: a stray pipe character in a value (or a partially-written
        # row) must not make a model silently vanish from the registry.
        # The post-gguf_ctx widths are a RANGE, not ncols-1: every column since
        # gguf_ctx arrived one trailing field at a time, so 50, 51, 52 and each
        # later width up to ncols is a real schema a live row may carry.  Keyed
        # on ncols-1 alone, each new column silently un-synced every row more
        # than one schema behind.  Wider than ncols stays verbatim (a future
        # schema this build does not know), as do the gaps between the legacy
        # pre-gguf_ctx milestones.
        (NF != 20 && NF != 26 && NF != 32 && NF != 37 && NF != 49 && !(NF >= 50 && NF <= ncols)) { print; next }
        {
            # A row written before gguf_ctx (col 8) existed has ctx AT 8.  Insert the
            # blank window there — shifting every old field from 8 up by one — instead
            # of appending at the end, which would leave ctx at 8 and blank the last
            # column.  This holds for every pre-gguf_ctx width (20/26/32/37/49), which
            # is exactly NF <= 49: the post-gguf_ctx schema has never been narrower
            # than 50 fields, so a 50+-field row short of the header is missing only
            # TRAILING columns and the pad below is the whole fix — an insert here
            # would shift every field right and blank gguf_ctx (the engram column
            # arrival made every live 50-field row this case).
            if (NF <= 49) { for (i = ncols; i > 8; i--) $i = $(i-1); $8 = "" }
            d = ($3 == def ? "yes" : "no")
            a = (af != "" && $3 == af ? "yes" : "no")
            $20=d; $21=a
            if ($16 == "") $16="auto"
            if ($17 == "") $17="on"
            # Pad legacy 20/26/32/37/49-column rows and post-gguf_ctx rows short of
            # the header to the CURRENT schema so the registry converges on the
            # extended header (AUTOTUNE-001/003/005, then the BENCH-SAMPLER-001
            # sampler columns).  The width list above must name every width this pads
            # FROM and the width it pads TO: a width that is neither is passed
            # through verbatim, which is how 39-column rows silently stopped
            # receiving the $19/$20/$15/$16 normalisation just above once the sampler
            # columns were added.  (No apostrophes in this string: it is inside an awk
            # single-quoted program, where one would close the quote and break the file.)
            if (NF >= 20 && NF < ncols) { for (i = NF + 1; i <= ncols; i++) $i = "" }
            # Emit exactly ncols fields, where ncols came from the header above —
            # a literal 1..39 list here is what would silently truncate a row the
            # day a column is added.
            _row = $1
            for (i = 2; i <= ncols; i++) _row = _row OFS $i
            print _row
        }
    ' "$LLM_REGISTRY" > "$_reg_tmp" || { rm -f "$_reg_tmp"; return 1; }

    # Safety: never replace the registry with an empty or truncated file.
    # A failed awk run can produce 0 lines, wiping all model data.
    # Require header + at least 1 data row (≥ 2 lines) so a header-only
    # output cannot overwrite a populated registry.
    if [[ -s "$_reg_tmp" ]] && [[ "$(wc -l < "$_reg_tmp")" -ge 2 ]]
    then
        # No-op guard: identical normalisation must not replace the file.
        # model list/status call sync on every read; unconditional mv churned
        # inode/mtime and defeated watchers/backups. Preserve mode on rewrite.
        if cmp -s "$_reg_tmp" "$LLM_REGISTRY"
        then
            rm -f "$_reg_tmp"
            return 0
        fi
        # swallow-ok: mode preserve is best-effort; mktemp 600 is safe fallback
        chmod --reference="$LLM_REGISTRY" "$_reg_tmp" 2>/dev/null || true
        mv "$_reg_tmp" "$LLM_REGISTRY" || return 1
    else
        rm -f "$_reg_tmp"
        return 1
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __renumber_registry — Remove a model entry by number and renumber the rest.
# Usage: __renumber_registry <model_number>
# This is the single definition: 11d-llm-gpu.sh carried a verbatim copy of it
# until 2026-09-16 (docs/inspection.md 10.1). The block that used to sit here
# described __llm_autotune_profiles_file, which lives in 11b-llm-autotune.sh.
# ---------------------------------------------------------------------------
function __renumber_registry() {
    [[ -f "$LLM_REGISTRY" ]] || return 1
    __llm_registry_with_lock "$LLM_REGISTRY" __renumber_registry_locked "$@"
}

# __renumber_registry_locked — the renumber body; caller holds the lock.  Its
# nested remap and sync_state calls re-enter the same lock by depth.
function __renumber_registry_locked() {
    local target="$1"
    local _removed_file=""
    _removed_file=$(awk -F'|' -v n="$target" '$1 == n {print $3; exit}' "$LLM_REGISTRY")
    local old_registry_snapshot
    old_registry_snapshot=$(mktemp "${LLM_REGISTRY}.old.XXXXXX") || return 1
    # swallow-ok: a failed snapshot copy aborts the renumber via the || { return 1 } block — stderr would only repeat that
    cp "$LLM_REGISTRY" "$old_registry_snapshot" 2>/dev/null || {
        rm -f "$old_registry_snapshot"
        return 1
    }

    local _reg_tmp _reg_tmp2
    _reg_tmp=$(mktemp "${LLM_REGISTRY}.tmp.XXXXXX") || return 1
    _reg_tmp2=$(mktemp "${LLM_REGISTRY}.tmp.XXXXXX") || { rm -f "$_reg_tmp"; return 1; }
    awk -F'|' -v n="$target" '$1 != n && $1 != "#"' "$LLM_REGISTRY" > "$_reg_tmp" \
        || { rm -f "$_reg_tmp" "$_reg_tmp2"; return 1; }
    local newnum=0
    {
        # The ONE header definition (01-constants), not another literal copy.
        echo "$LLM_REGISTRY_HEADER"
        while IFS='|' read -r _num rest
        do
            ((++newnum))
            echo "${newnum}|${rest}"
        done < "$_reg_tmp"
    } > "$_reg_tmp2"
    rm -f "$_reg_tmp"
    # Safety: refuse to replace registry with header-only output.
    # stdout is the remaining count the caller captures, so every
    # diagnostic in this function goes to stderr.
    if [[ -s "$_reg_tmp2" ]] && [[ "$(wc -l < "$_reg_tmp2")" -ge 2 ]]
    then
        if ! mv "$_reg_tmp2" "$LLM_REGISTRY"
        then
            __tac_info "Registry" "[RENUMBER FAILED: could not replace $LLM_REGISTRY]" "$C_Error" >&2
            rm -f "$_reg_tmp2"
            rm -f "$old_registry_snapshot"
            return 1
        fi
    else
        __tac_info "Registry" "[Refusing to overwrite — would leave $(wc -l < "$_reg_tmp2") lines]" "$C_Error" >&2
        rm -f "$_reg_tmp2"
        rm -f "$old_registry_snapshot"
        return 1
    fi
    # Carry the tuning columns onto the renumbered rows.  `|| true` used to hide a
    # failure here, which is how a stale-schema remap could blank every row's tuning
    # with nobody knowing (card e0579318).  Retry once, then NAME the failure: the
    # registry is already written, so aborting the renumber now would discard it —
    # the honest outcome is a loud, specific warning.  (if/then, not `&& break`:
    # a false test in `A && B` returns non-zero and errexit reads it as a failure.)
    local _remap_rc=0 _remap_try
    for _remap_try in 1 2; do
        _remap_rc=0
        __llm_autotune_profiles_remap_by_registry "$old_registry_snapshot" "$LLM_REGISTRY" >/dev/null 2>&1 || _remap_rc=$?
        if (( _remap_rc == 0 )); then break; fi
    done
    if (( _remap_rc != 0 )); then
        __tac_info "Registry" "[tuning-column remap failed after 2 attempts (rc=${_remap_rc}) — the renumbered rows keep the scan's values, not the previous tuning]" "$C_Warning" >&2
    fi
    rm -f "$old_registry_snapshot"
    # Only the removed row's own marker dies with it. An unconditional rm
    # here erased a still-serving lane's loaded marker (2026-12-28 audit:
    # /dev/shm/active_llm vanished while the Basalt unit ran healthy).
    if [[ -n "$_removed_file" && -f "$ACTIVE_LLM_FILE" && "$(< "$ACTIVE_LLM_FILE")" == "$_removed_file" ]]
    then
        rm -f "$ACTIVE_LLM_FILE"
    fi
    # swallow-ok: sync_state is best-effort state persistence after the renumber already succeeded; its own contract returns 0 when the registry is unavailable
    __llm_registry_sync_state >/dev/null 2>&1 || true
    echo "$newnum"
}

# ---------------------------------------------------------------------------
# __model_scan
# @description Scan GGUF files, regenerate the registry, and archive discouraged quants.
# @returns 0 on success, 1 if the model drive is unavailable or no models are found.
# ---------------------------------------------------------------------------
# end of file

# end of file

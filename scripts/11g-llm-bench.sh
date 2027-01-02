# shellcheck shell=bash
# ─── Module: 11g-llm-bench ────────────────────────────────────────────────────────
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 49
#   v49 (2027-01-02): a SHORT row proves its clock instead of reading "unjudged".
#     Measured 2027-01-02 00:49-06:47 bench on XPS15-9520 (RTX 3050 Ti, 4 GB): rows 1 and 5
#     published 103.3 and 17.6 tps carrying "clock unjudged (n=0 loaded sample(s) < 10)" and
#     "(n=9)" — speed numbers with NO clamp verdict, which is the unlabelled number the clock
#     check exists to prevent.  The cause is this box's shape, not a fault in the sampler: it
#     runs at 1 Hz and `utilization.gpu` is a one-second average, so a 7-13 s burn that decodes
#     at 100 tps yields 0-9 samples at util>=50.  `__bench_clock_level_unambiguous` now decides
#     from the max-clock column when the loaded window is too thin: if EVERY readable sample
#     sits on the same side of the floor the verdict is decidable, and a window that straddles
#     the floor stays unjudged.  No samples are manufactured — it reads the ones the row made.
#     A short row below the floor now VOIDs rather than publishing an unjudged speed.
#   v48 (2027-01-01): raise LLM_BENCH_OUTCOMES_MAX_TOKENS default 1024 -> 4096
#     (matching LLM_BENCH_CONTRACT_MAX_TOKENS in v36).  Measured 2027-01-01
#     17:21 bench: Muse-Glimmer Q6_K_P and Q8_K_P scored 11/13 correct, 0
#     incorrect, 2 invalid — both invalid cases were reasoning-truncated at
#     1024 tokens (finish_reason=length) before printing ANSWER.
#   v47 (2027-01-01): three bench reliability fixes from 2027-01-01 15:26 run:
#     (1) skip duplicate __model_use restore for *.basalt / *.weights when
#         _tac_cleanroom_restore is already restarting the systemd unit;
#     (2) print an immediate Bench [row N FAILED: ...] line when a row fails
#         instead of moving to the next row silently;
#     (3) check __bench_eval_server_alive between eval phases so a server crash
#         mid-eval skips remaining phases with 'server died mid-eval' instead
#         of recording 13 Connection-refused no-response outcomes.
#   v46 (2027-01-01): propagate singleton rc (3=lock busy, 4=policy); cleanup rm lock+pid together.
#   v45 (2027-01-01): a bench records WHAT it is beside the lock.  The lock held a bare
#     PID, so a live speed-only run and a stale marker were indistinguishable on disk; on
#     2026-12-31 a live bench was killed on exactly that ambiguity.  __model_bench now
#     writes `<lock>.run` (pid, started, mode, rows) after acquiring the lock, prints it on
#     the "already active" refusal, and removes it with the lock; `model bench --status`
#     reads it.  __bench_lock_is_live is the one liveness predicate, shared by --check,
#     --status and the refusal.
#   v44 (2026-12-31): the bench says what it is and what it skipped.  Rows print as
#     `[4/11] row 7: name` (position AND registry id, which had drifted apart and read as a
#     numbering bug); the banner names Capability Eval ON/OFF and a Launch Gate line with
#     the real holder; and every excluded row is listed with its reason instead of the skip
#     being gated on selectors.  Eval columns: `UNSCORED` replaces a 0.000 that was never
#     graded, and a missing ttft reads n/a(no-first-token) rather than a bare '-'.
#   v43 (2026-12-30): review follow-ups to v42 — intermittent boost requires
#     >= 2 loaded samples at/above floor (single spike disqualified, verified
#     on the real 2026-12-30 logs); clock sampler keeps real stderr via a
#     saved fd while the grouped redirect silences only the `[1] <pid>`
#     launch banner; disown dropped.
#   v42 (2026-12-30): three bench fixes from 2026-12-30 01:02 run:
#     (1) wrap LLM_BENCH_SKIP_PERF eval-note block in if..fi — bare `&&`
#         ran lines 2-3 unconditionally on every unclamped row (rows 1-3);
#     (2) silence interactive bash `[1] <pid>` job noise in __bench_clock_start
#         via grouped 2>/dev/null + disown;
#     (3) __bench_clock_intermittent_boost: a CPU-bound/partial-offload row
#         (<10% loaded samples) whose loaded peak demonstrably boosted >= floor
#         (e.g. Nemotron 120B ngl 88: 19/1029=1.8% loaded, peak 2190/3003=73%)
#         is intermittent GPU load ('clock unjudged'), not a VOID host clamp.
#   v41 (2026-12-30): clamp-wait budget starts at first VOID (a long row
#     expired it before the verdict existed); prior serving ctx captured
#     and restored (Basalt 262144 came back 32768); gate-refusal cleanup
#     no longer claims to stop a server it never displaced.
#   v40 (2026-12-29): skip Fermion (.weights, backend=fermion) rows in the
#     llama.cpp GGUF bench with an explicit operator message when named.
#   v39 (2026-12-29): bench-diff treats blank/FAIL/VOID cells as unmeasured
#     (was 0.0 baseline inventing UP trends); bench-latest prints counted
#     coverage against the registry so a partial file cannot read as whole.
#   v38 (2026-12-29): defer __bench_power_acquire and __bench_spark_observer_start
#     until after _tac_ci_gate passes so a CI-gated refusal (rc=7) neither flips
#     the Windows power scheme nor records an idle-wait spark-bench CSV.
#   v37 (2026-12-28): document 8 non-0/1 return codes (2/3/124/130/143) (§18.3 9.7).
#   v36 (2026-12-28): the contract probe budget goes 1024 -> 4096 tokens
#     (LLM_BENCH_CONTRACT_MAX_TOKENS).  Measured the same day: five of nineteen
#     rows in `model list` read CONTRACT 0/6 with every probe coded `empty`,
#     and the raw responses showed `content: ""`, a non-empty
#     `reasoning_content` and `finish_reason: "length"` on all six — the 1024
#     cap ended every one of them mid-thought, so the column was reporting the
#     budget, not the model.  The checker meanwhile now reads
#     `reasoning_content` and codes a spent budget `truncated` (see
#     tools/llm_task_quality.py), so a future starved probe names itself.
#   v35 (2026-12-28): document __bench_restore_traps() and 3 tps_num() awk helpers (§18.3 9.5).
#   v34 (2026-12-28): add explicit *) default arms to 3 case blocks (§18.3 4.2.4).
#   v33 (2026-12-27): fix swallow-ok marker quality (4 orphan, 1 short) in bench helpers.
#   v32 (2026-12-27): give outcomes/contract probes a 1024-token default
#     (LLM_BENCH_OUTCOMES_MAX_TOKENS / LLM_BENCH_CONTRACT_MAX_TOKENS) so
#     reasoning models are not starved into empty content at 256, and promote
#     outcomes artefacts to latest/ on rc 0 or 1 (complete run; >=2 is
#     incomplete/timeout), matching __bench_eval_contract's _checker_rc <= 1.
#   v31 (2026-12-26): image-creator rows (backend=comfyui) are skipped
#     like .basalt packs — the GGUF bench launches llama.cpp, which
#     cannot read diffusion tensors; 'model autotune N' is their lane.
#   v30 (2026-12-26): the suspend release fallback no longer rm's
#     the marker with no owner check when _tac_suspend_release is
#     unloaded — it refuses by name and leaves the marker for the
#     stale-clear, since an unowned rm can delete a new owner's
#     hold (audit batch C).
#   v29 (2026-12-26): bench env save/restore + clock-lock teardown
#     (audit batch B).  The row loop exports safe overrides and the
#     autotune hand-off vars and unsets them afterwards, destroying
#     whatever the operator's shell had (value AND export attribute);
#     a signal mid-row leaked them outright.  __bench_env_snapshot
#     records all eight vars (unset state included) before the traps
#     are armed and __bench_env_restore puts them back on the normal
#     end and in __bench_cleanup (the signal path).  And a forced
#     clock lock __bench_unclamp applied is now recorded, so cleanup
#     --resets exactly the lock this bench applied — never a lock it
#     did not, and never leaves its own standing.
#   v26 (2026-12-26): the eval note var is `_eval_notes`, not `_notes`.  Sharing a name with
#     the global `b_notes` ARRAY made ShellCheck read the family as an array
#     (SC2178/SC2128/SC2179) and at runtime made `${_notes:+$_notes; }` count only the
#     array, so the "perf verdict: clamped/thermal-limited" lead-in vanished from the eval
#     TSV's notes column — measured in eval_20261226_011054.tsv and reddening the suite case
#     "shellcheck: companion scripts".
#   v27 (2026-12-23): honest clock verdicts, quality and perf separate.
#     The 60% floor is NOT lowered.  Below it, pre-registered criteria
#     decide: sustained SW thermal 0x20 (>=50% of loaded samples) with a
#     temp plateau (median >=75 C) and no Kernel-Power 506/507 in the
#     last 6 h is THERMAL-LIMITED — perf recorded with median clock,
#     throttle share, plateau and tps, labelled not comparable to an
#     unclamped figure, no VOID, no clamp-wait retry, sweep continues;
#     506/507 present without sustained 0x20 is the standby clamp and
#     stays VOID (as does an unexplained low clock, and the ambiguous
#     both-present case).  Quality (outcomes/contract) stands or fails
#     on its own evidence either way: a corrupted/invalid eval is a
#     quality fail no clock verdict can rescue, and a thermal/standby
#     perf verdict never discards a quality verdict.  Captured Dell
#     falsifier: median 735/2100 MHz (35%), sustained 0x20, plateau
#     ~82.5 C, no 506/507 => thermal-limited, quality stands.
#   v26 (2026-12-23): MemFree beside the bench VRAM line on shared-
#     memory hosts (mem guard telemetry, docs/rtx-spark-memory.md):
#     MemAvailable is mostly page cache on this box, and a bench
#     figure argued without MemFree cannot distinguish a cache-
#     reclaim clamp from a slow model.
#   v25 (2026-12-23): SparkHelper observer capture for the sweep
#     (bin/_tac-spark-observer.sh): started with the power hold once the
#     measure locks are held, stopped in __bench_heavy_lock_release so
#     every cleanup/signal path files the CSV beside the bench TSV in
#     LLM_STATE_DIR.  Gated asus-n1n-rtx-spark + spark.exe present,
#     silent elsewhere, fail-open; a nested autotune child rides this
#     capture (TAC_SPARK_OBSERVER_HELD) instead of spawning a second
#     monitor.  Observer only: monitor verb, no profiles/power writes.
#   v24 (2026-12-23): SIGINT/SIGTERM actually stops the sweep.  The trap
#     ran cleanup (clean-room restored, lanes back) and `return 143`
#     returned only from the interrupted helper, so the row loop carried
#     on to the NEXT row and re-entered the clean-room — measured live
#     2026-12-23: TERM during row 2, cleanup restored production, then
#     row 3 autotune started and stopped the chat tenant again.
#     __bench_signal_rc was set but never read.  Now checked after the CI
#     gate, at the top of every row, and at row end; the sweep halts and
#     returns 130/143.  Falsifier in tests/unit/116-stop-and-fix.bats.
#   v23 (2026-12-23): P2 fail-closed eval + clock note.  An unanswered
#     /v1/models no longer falls back to the file name (which passed the
#     identity guard by construction): the eval is skipped and named.
#     Outcomes/contract artefacts reach latest/ (and outcomes/) only on a
#     complete rc-0 phase, as perf already required — a timed-out or
#     partial artefact stays in the per-run directory.  A clock window
#     with too few loaded samples records 'clock unjudged (n=...)' in the
#     row note instead of reading as sane; only a VOID note retries.
#   v22 (2026-12-22): __bench_clock_level needs a minimum loaded-sample
#     count before it may call a clamp.  Dell CPU-bound MoE eval: ONE
#     loaded sample (util>=50) at 22% among the first ~100 samples
#     (util ~38-40%) skipped the perf profile, while the full log's
#     median was 71% (n=20).  Same shape as the trend-arm defect: a
#     verdict no evidence could refute.  Below the minimum the level
#     is empty (nothing to judge), so low utilisation on a CPU-bound
#     row is not clamp evidence; sustained loaded samples still VOID.
#   v21 (2026-12-22): the hand-rolled measure lock also takes the
#     power-scheme hold (bin/_tac-power-scheme.sh): AlwaysOn-LLM for the
#     bench's duration, previous scheme restored on release, refcounted
#     against concurrent/nested heavy-job holders.  This bench is the one
#     measure entry that does not exec bin/heavy-job, so without this it
#     would be the one bench Modern Standby could still clamp.  Acquired
#     only when this bench takes (or completes) the measure locks — a
#     pass-through inside a measure session rides the ancestor's hold —
#     and released at the top of __bench_heavy_lock_release, which every
#     cleanup path already calls.  Fail-open and TAC_POWER_SCHEME=off
#     behave as they do under heavy-job.  Also fixes two pre-existing
#     `exec {fd}>&- 2>/dev/null` sites in this file: an exec redirection
#     persists in the calling shell, so each bench left the interactive
#     shell's stderr pointing at /dev/null; the group form restores it.
#   v20 (2026-12-21): the privileged VRAM clear honours the HERMETIC seam.  All four
#     `sudo -n clear_vram.sh` sites ran in a HERMETIC bench, which stubs the server and the smi
#     because there is no VRAM to reclaim.  Measured on the XPS: one call takes 22.1 s and a row
#     makes at least two, so test_model_bench_aggregates_row_failures_into_exit_code spent its
#     whole 90 s cap inside the clear and was killed (rc -9) before row 2.  They now call
#     `__bench_clear_vram`, which returns 0 under TAC_BENCH_HERMETIC/TAC_TEST_HERMETIC — the same
#     seam v5 applied to the CI gate.
#   v19 (2026-12-21): restore executable bit stripped by snapshot push.
#   v18 (2026-12-20): bench exit code aggregates every row: a failed row
#     (attempt rc, autotune rc, FAIL/VOID verdict) is preserved in the
#     final return instead of vanishing into the TSV-save rc — a sweep
#     with failed rows no longer exits 0.  First failure wins; the
#     adapter halt (3) still outranks it.
#   v16 (2026-12-20): measure-lock wait bounded by default (120s) with
#     holder named; unbounded queue behind a serving lane deadlocked (F2).
#   v12 (2026-12-19): bench heavy lock is class-aware measure — serve lock
#     first, then main (bin/heavy-job's order), class=measure holder
#     records, HEAVY_JOB_HELD=measure; inside batch it takes only serve,
#     inside serve it refuses (return 4), release restores the prior mark.
#   v8 (2026-12-18): a .basalt row (backend=basalt) is never selected for
#     bench/eval — the harness launches llama.cpp, which cannot read the
#     container.  Naming one explicitly gets a named refusal, not a burn.
#   v7 (2026-12-12): the CI-gate skip honours the hermetic UMBRELLA (TAC_TEST_HERMETIC) beside
#     TAC_BENCH_HERMETIC.
#   v6 (2026-12-11): the watchdog hold is a FUNCTION, `__bench_watchdog_hold`.  The 2026-12-11
#     split (0dd7ef3b) put the "No on-disk models" exit ahead of the timer block, so F3's
#     "empty registry still addresses the timer" premise became unreachable and the case went
#     red.  A function can be driven directly with a stubbed systemctl — the contract F3
#     exists for (the OVERRIDE name, never the literal, never a start) is then testable
#     without a registry, a model, or a GPU.
#   v5 (2026-12-11): a HERMETIC run (TAC_BENCH_HERMETIC=1) skips the CI gate — a stubbed
#     run never contends, and inside a CI job the gate's answer is always "in flight"
#     because the job itself is the CI.  Two suite cases returned 7 on the runner while
#     passing locally, where no runner was live.
#   v4 (2026-12-11): the exit teardown says what it is doing.  The summary box printed
#     before the EXIT trap, and the trap's silent server-stop/lane-restore/lock-release
#     read as a hang ("bench still seems stuck", measured after the 02:08:47 box).
#   v3 (2026-12-11): the bench journals its clean-room runner hold into
#     $LLM_STATE_DIR/autotune-logs, the directory ci-runner-guard scans.  v2 passed an
#     EMPTY log path, so the "runner-hold-request" line existed only on a quiet stdout;
#     the guard read "down with no hold record" twice and RESTARTED both runner units at
#     02:04 GMT while the bench's third row was still evaluating — then the pushed CI run
#     began beside it.  A failed log dir is now a named warning, never a silent empty path.
#   v2 (2026-12-11): a CI-gate refusal no longer prints a second "Bench [CI is in flight…]"
#     line after the gate's own verdict; the gate names the run and how to stop it.
#   v1 (2026-12-10): extracted benchmark runner, eval harness, history/diff/trend,
#     and timeout helpers from scripts/11e-llm-model.sh v195; classified all 19
#     remaining silent-swallow sites cleanly.
# ==============================================================================
# 11g. LLM BENCHMARK HARNESS & HISTORY
# ==============================================================================
# @modular-section: llm-manager
# @depends: constants, design-tokens, ui-engine, hooks, llm-registry,
#   llm-autotune, llm-server, llm-gpu, llm-model, llm-runtime
# @exports: __model_bench, __model_bench_diff, __model_bench_latest,
#   __model_bench_history, __model_bench_trend

# Idempotent include guard.
[[ -n "${__TAC_MOD_11G_LLM_BENCH_LOADED:-}" ]] && return 0
__TAC_MOD_11G_LLM_BENCH_LOADED=1

: "${C_Text:=}"
: "${C_Reset:=}"
: "${C_Dim:=}"
: "${C_Warning:=}"
: "${C_Error:=}"
: "${C_Success:=}"
: "${C_Highlight:=}"
: "${C_Warn:=}"
: "${C_Info:=}"
: "${UIWidth:=}"

# ---------------------------------------------------------------------------
# __bench_run_with_timeout — Wrap a command with an overall timeout.
# Kills the entire process group if the timeout is exceeded, preventing runaway
# llama-server or sleep processes from accumulating.
#
# SAFETY: Uses SIGTERM-first with a grace period to let EXIT traps fire.
# SIGKILL is only used as a last resort, and ONLY on the child's own
# process group — never on the parent. This prevents parent process
# EXIT traps (lock file cleanup, model stop) from being bypassed.
# @usage  __bench_run_with_timeout <seconds> <command...>
# @returns 0 if command completes, 124 on timeout.
# ---------------------------------------------------------------------------
function __bench_run_with_timeout() {
    local timeout_s="$1"
    shift
    if (( $# == 0 ))
    then
        __tac_info "Bench" "[Timeout wrapper called without a command]" "$C_Error"
        return 2  # 2 = missing command argument
    fi
    if [[ ! "$timeout_s" =~ ^[0-9]+$ ]] || (( timeout_s < 1 ))
    then
        timeout_s=120
    fi
    local _monitor_was_on=0
    [[ "$-" == *m* ]] && _monitor_was_on=1
    local _self_pgid=""
    # swallow-ok: an empty pgid makes the SIGKILL guard below refuse to group-kill, which is its safe direction
    _self_pgid=$(ps -o pgid= -p "$$" 2>/dev/null | tr -d ' ')

    local _is_shell_func=0
    if declare -F "$1" >/dev/null 2>&1
    then
        _is_shell_func=1
    fi

    local _bench_runner_script="${TACTICAL_REPO_ROOT:-}/bin/bench-timeout-runner.sh"

    local _bwt_err_fd=""
    exec {_bwt_err_fd}>&2
    if (( _is_shell_func == 1 ))
    then
        local _bench_profile_path="${TACTICAL_PROFILE_PATH:-}"
        if [[ -z "$_bench_profile_path" || ! -f "$_bench_profile_path" ]]
        then
            _bench_profile_path="${TACTICAL_REPO_ROOT:-}/env.sh"
        fi
        # Shell functions cannot be exec'd by setsid directly.  Run them in a dedicated shell
        # process-group when available.  The launcher is BUILT, not branched, so the launch is
        # ONE statement and its marker can sit on the line directly above it: a comment inside
        # the group's backslash continuation is joined to the launch and strips the prelude's
        # `$1`/`$2` (the defect repaired in v160), and a marker above the `if` is not read for
        # a site two levels down.
        # swallow-ok: exporting a function into a subshell; the call below carries the outcome
        declare -fx "$1" 2>/dev/null || true
        (( _monitor_was_on == 1 )) && set +m
        local -a _bwt_launch=()
        if command -v setsid >/dev/null 2>&1
        then
            _bwt_launch=(setsid)
        fi
        _bwt_launch+=(bash -lc "__BENCH_MODE=${__BENCH_MODE:-1} \"\$1\" \"\$2\" \"\${@:3}\"" _)
        _bwt_launch+=("$_bench_runner_script" "$_bench_profile_path" "$@")
        # swallow-ok: interactive bash job-start noise ([1] pid); child stderr kept on _bwt_err_fd
        { "${_bwt_launch[@]}" 2>&"${_bwt_err_fd}" & } 2>/dev/null
    elif command -v setsid >/dev/null 2>&1; then
        (( _monitor_was_on == 1 )) && set +m
        # swallow-ok: suppress interactive bash job-start noise ([1] pid) while keeping child stderr on _bwt_err_fd
        { setsid "$@" 2>&"${_bwt_err_fd}" & } 2>/dev/null
    else
        (( _monitor_was_on == 1 )) && set +m
        # swallow-ok: suppress interactive bash job-start noise ([1] pid) while keeping child stderr on _bwt_err_fd
        { "$@" 2>&"${_bwt_err_fd}" & } 2>/dev/null
    fi
    local cmd_pid=$!
    exec {_bwt_err_fd}>&-
    # swallow-ok: job-control bookkeeping for a process that is already running
    disown "$cmd_pid" 2>/dev/null || true
    __BENCH_TIMEOUT_LAST_PID="$cmd_pid"
    local cmd_pgid=""
    # swallow-ok: an empty pgid falls back to signalling the PID alone, which the phase comments spell out
    cmd_pgid=$(ps -o pgid= -p "$cmd_pid" 2>/dev/null | tr -d ' ')
    local waited=0
    local interval=1
    while (( waited < timeout_s ))
    do
        # swallow-ok: the probe's failure IS the answer: an exited pid needs no signal
        if ! kill -0 "$cmd_pid" 2>/dev/null
        then
            # swallow-ok: this branch was taken because the child had exited, so there is nothing to wait for — and its status IS returned on the next line
            wait "$cmd_pid" 2>/dev/null
            if (( _monitor_was_on == 1 ))
            then
                # swallow-ok: enabling job control; not every context allows it and the waits below do not need it
                set -m 2>/dev/null || true
            fi
            return $?
        fi
        sleep "$interval"
        waited=$(( waited + interval ))
    done

    # Phase 1 — SIGTERM with grace period (lets EXIT traps fire).
    if [[ -n "$cmd_pgid" ]] && [[ "$cmd_pgid" =~ ^[0-9]+$ ]] && [[ -n "$_self_pgid" ]] && [[ "$cmd_pgid" != "$_self_pgid" ]]
    then
        # swallow-ok: TERM first, then the grace loop re-checks with kill -0; a group already gone is the outcome sought
        kill -TERM -- "-$cmd_pgid" 2>/dev/null || true
    else
        # swallow-ok: the no-pgid fallback for the same TERM, checked by the same grace loop
        kill -TERM -- "$cmd_pid" 2>/dev/null || true
    fi

    # Grace wait: poll for clean exit, giving the child time to run EXIT traps.
    local _grace=10 _g_i
    for (( _g_i=0; _g_i < _grace; _g_i++ ))
    do
        # swallow-ok: the probe's failure IS the answer: an exited pid needs no signal
        if ! kill -0 "$cmd_pid" 2>/dev/null
        then
            # swallow-ok: child exited after SIGTERM; wait reaps status before returning 124
            wait "$cmd_pid" 2>/dev/null
            if (( _monitor_was_on == 1 ))
            then
                # swallow-ok: enabling job control; not every context allows it and the waits below do not need it
                set -m 2>/dev/null || true
            fi
            return 124  # 124 = command timed out
        fi
        sleep 1
    done

    # Phase 2 — SIGKILL only if the child process group is distinct from ours.
    # NEVER send SIGKILL to our own process group — it would kill the parent
    # without triggering EXIT traps, leaving stale lock files.
    if [[ -n "$cmd_pgid" ]] && [[ "$cmd_pgid" =~ ^[0-9]+$ ]] && [[ -n "$_self_pgid" ]] && [[ "$cmd_pgid" != "$_self_pgid" ]]
    then
        # swallow-ok: SIGKILL is uncatchable, so a failure here can only mean the group is already gone
        kill -KILL -- "-$cmd_pgid" 2>/dev/null || true
    elif [[ "$cmd_pgid" =~ ^[0-9]+$ ]] && [[ "$cmd_pgid" == "$_self_pgid" ]]
    then
        # Child shares our PGID — can't safely SIGKILL it without killing
        # ourselves. Just orphan it; our EXIT trap will clean locks anyway.
        :
    else
        # No PGID info — last resort, try killing just the child PID.
        # swallow-ok: the last-resort KILL of the PID alone, on the same uncatchable-signal ground
        kill -KILL -- "$cmd_pid" 2>/dev/null || true
    fi
    # swallow-ok: waiting for a child that may already have been reaped
    wait "$cmd_pid" 2>/dev/null || true
    if (( _monitor_was_on == 1 ))
    then
        # swallow-ok: enabling job control; not every context allows it and the waits below do not need it
        set -m 2>/dev/null || true
    fi
    return 124  # 124 = command timed out
}

# ---------------------------------------------------------------------------
# __bench_build_identity — the build a throughput number came from
# @description Echo four TAB-separated fields: driver, cuda, build, arch.
# @returns 0 always.  An unreadable field is echoed as "unknown", never as empty.
#
# Read once per bench run, not per row: the file is written when the run ends, so this
# costs one nvidia-smi, one --version and one strings over the CUDA backend library.
# Measured on this box 2026-11-04: 621.12 / 13.5 / commit 3c809f4 / sm_121.
# ---------------------------------------------------------------------------
function __bench_build_identity() {
    local _drv="unknown" _cuda="unknown" _build="unknown" _arch="unknown"
    local _out=""

    # swallow-ok: a host without nvidia-smi gets "unknown" fields, not a refused bench.
    if command -v nvidia-smi >/dev/null 2>&1
    then
        # swallow-ok: no NVIDIA driver is a legitimate reading of "unknown", not a refused bench.
        _out=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | head -n1)
        [[ -n "$_out" ]] && _drv="$_out"
        # The banner names it "CUDA Version" on older drivers, "CUDA UMD Version" now.
        # swallow-ok: the banner is informational; its absence yields "unknown", not a refusal.
        _out=$(nvidia-smi 2>/dev/null | grep -oE 'CUDA (UMD )?Version: *[0-9]+(\.[0-9]+)*' | head -n1)
        _out="${_out##*: }"
        [[ -n "$_out" ]] && _cuda="$_out"
    fi

    local _bin="${LLAMA_SERVER_BIN:-}"
    if [[ -n "$_bin" && -x "$_bin" ]]
    then
        # --version writes to STDERR, not stdout: measured 2026-11-04, and the first
        # version of this probe read the wrong stream and recorded "unknown" while the
        # binary answered perfectly.
        _out=$(timeout 10 "$_bin" --version 2>&1 | grep -oE 'commit [0-9a-f]+' | head -n1)
        [[ -n "$_out" ]] && _build="${_out#commit }"
        local _lib
        _lib="$(dirname "$_bin")/libggml-cuda.so"
        # swallow-ok: a missing "strings" is answered by the elif branch below, not hidden.
        if [[ -r "$_lib" ]] && command -v strings >/dev/null 2>&1
        then
            # Arch targets are baked in at build time.  An empty set is the failure this
            # column exists to make visible, so it is named rather than left blank.
            # swallow-ok: an unreadable library is reported as "unreadable" further down.
            _out=$(timeout 20 strings "$_lib" 2>/dev/null | grep -oE 'sm_[0-9]+' | sort -u | paste -sd, -)
            [[ -n "$_out" ]] && _arch="$_out"
        elif [[ -r "$_lib" ]]
        then
            _arch="unreadable"
        else
            _arch="no-cuda-lib"
        fi
    fi

    printf '%s\t%s\t%s\t%s\n' "$_drv" "$_cuda" "$_build" "$_arch"
}

# ---------------------------------------------------------------------------
# __bench_autotune_failure_why <result-file> <rc> — WHY an autotune failed, in the
# autotuner's own words.  DEF-024: the bench used to print "(no working config)" for
# EVERY non-zero return, including the measured case where the autotuner had refused
# before launching anything ("VRAM baseline not cleared — 27626 MiB still held").
# Reads the key=value result file the autotuner writes when LLM_AUTOTUNE_RESULT_FILE
# is set; when it is absent it says so instead of inventing a cause.
# @stdout a single-line reason. @returns 0 when a result file was read, 1 otherwise.
# ---------------------------------------------------------------------------
function __bench_autotune_failure_why() {
    local _f="${1:-}" _rc="${2:-1}" _stage="" _reason="" _detail="" _line=""
    if [[ -z "$_f" || ! -r "$_f" ]]; then
        printf 'rc=%s, no result recorded — see the autotune output above' "$_rc"
        return 1
    fi
    while IFS= read -r _line
    do
        case "$_line" in
            # Three fixed keys and nothing else: this reads the file the autotuner writes,
            # so the arms are exhaustive for that format rather than for any input.
            stage=*) _stage="${_line#stage=}" ;;
            reason=*) _reason="${_line#reason=}" ;;
            detail=*) _detail="${_line#detail=}" ;;
        esac
    done < "$_f"
    [[ -n "$_reason" ]] || _reason="unclassified failure (the autotuner recorded no reason)"
    # The detail is the fact the caller would otherwise have to scroll up for — e.g. the
    # 27626 MiB a foreign lane still held when the measured refusal fired.  Bounded so one
    # failure cannot grow the summary line without limit.
    _detail="${_detail:0:160}"
    local _suffix=""
    [[ -n "$_detail" ]] && _suffix=" — ${_detail}"
    case "$_stage" in
        preflight) printf 'refused BEFORE any launch: %s%s' "$_reason" "$_suffix" ;;
        guarded)   printf 'halted mid-row, after probes that measured: %s%s' "$_reason" "$_suffix" ;;
        launch)    printf '%s — no working configuration%s' "$_reason" "$_suffix" ;;
        collapse)  printf 'tps collapsed mid-row — %s%s' "$_reason" "$_suffix" ;;
        *)         printf '%s%s' "$_reason" "$_suffix" ;;
    esac
    return 0
}

# __bench_heavy_lock_acquire — acquire the measure locks when not already held.
# Hand-rolled rather than exec'ing bin/heavy-job: this is a sourced module and
# the bench runs in the caller's shell (traps, clean-room state), so there is
# no command boundary to wrap.  It therefore mirrors heavy-job --class
# measure exactly: SERVE lock first, then main (the one order, so no cycle
# with batch=main-only / serve=serve-only), class=measure holder records on
# both, HEAVY_JOB_HELD=measure exported.  Class-aware nesting: inside a
# measure session (legacy 1 reads as measure) it passes through; inside
# batch the ancestor holds main, so only serve is taken; inside serve a
# measure would deadlock on the ancestor's serve lock, so it refuses.
# Opens the locks into the caller's `_bench_heavy_fd` (name passed as $1, by
# reference, so the caller can gate its own release on it — see v146); the
# serve fd rides in the global _bench_heavy_serve_fd.  Sets caller-scoped
# _bench_acquired_heavy=1.  Returns 0 on success (or pass-through), 1 on
# open failure, 3 on lock timeout (busy, retryable — bin/heavy-job's code),
# 4 on measure-inside-serve refusal (not retryable in-session).
function __bench_heavy_lock_acquire() {
    # The nameref must NOT be called _bench_heavy_fd: bash warns "circular name
    # reference" when a nameref's own name matches its target, and the warning is
    # the only thing that would tell us the indirection had gone wrong.
    local -n _bench_heavy_fd_ref="$1"
    shift
    local _lock="${HEAVY_JOB_LOCK:-/tmp/heavy-job.lock}"
    local _serve_lock="${HEAVY_JOB_SERVE_LOCK:-$_lock.serve}"
    local _wait="${LLM_BENCH_HEAVY_LOCK_WAIT_SECONDS:-120}"
    local _held="${HEAVY_JOB_HELD:-}"
    [[ "$_held" == "1" ]] && _held="measure"
    if [[ "$_held" == "measure" ]]
    then
        # Pass-through: the ancestor measure session holds the locks and
        # the power-scheme reference; acquiring here would double-count a
        # hold this shell does not own the release of.
        return 0
    fi
    if ! command -v flock >/dev/null 2>&1
    then
        # No flock: the bench runs unlocked (the pre-existing behaviour),
        # but the power-scheme hold does not depend on flock, so take it.
        __bench_power_acquire
        return 0
    fi
    if [[ "$_held" == "serve" ]]
    then
        __tac_info "Bench" "[Refusing measure bench inside a serve session —" \
            "it would deadlock on the serve lock its ancestor holds]" "$C_Error"
        return 4  # 4 = policy refusal, as bin/heavy-job
    fi
    _bench_heavy_prior_held="${HEAVY_JOB_HELD:-}"
    _bench_heavy_serve_fd=""
    local _deadline=""
    [[ "$_wait" =~ ^[0-9]+$ ]] && _deadline=$(( SECONDS + _wait ))
    # Serve first, then main — unless a batch ancestor already holds main.
    local -a _locks=("$_serve_lock")
    [[ "$_held" == "batch" ]] || _locks+=("$_lock")
    local _one _fd _remaining
    for _one in "${_locks[@]}"
    do
        if ! exec {_fd}>>"$_one"
        then
            __tac_info "Bench" "[Unable to open heavy-job lock: $_one]" "$C_Error"
            __bench_heavy_lock_release
            return 1
        fi
        if [[ -n "$_deadline" ]]
        then
            _remaining=$(( _deadline - SECONDS ))
            if (( _remaining <= 0 )) || ! flock -x -w "$_remaining" "$_fd"
            then
                __tac_info "Bench" "[Heavy-job lock still busy after ${_wait}s]" "$C_Error"
                exec {_fd}>&-
                __bench_heavy_lock_release
                return 3  # 3 = lock busy within the wait, as bin/heavy-job
            fi
        elif ! flock -x -n "$_fd"
        then
            __tac_info "Bench" "[Waiting for box-wide heavy-job lock ($_one)...]" "$C_Warning"
            flock -x "$_fd"
        fi
        if [[ "$_one" == "$_serve_lock" ]]
        then
            _bench_heavy_serve_fd="$_fd"
        else
            _bench_heavy_fd_ref="$_fd"
        fi
        local _note
        _note="class=measure pid=$$ started=$(date -Is) cmd=model bench $*"
        # swallow-ok: advisory holder record; flock owns the lock even if the write fails
        printf '%s\n' "$_note" >"$_one" 2>/dev/null || true
    done
    export HEAVY_JOB_HELD=measure
    _bench_acquired_heavy=1
    return 0
}

# __bench_power_acquire — take the AlwaysOn-LLM power-scheme hold for this
# bench, sourcing bin/_tac-power-scheme.sh lazily on first use.  Lazy
# because this module is sourced into interactive shells that may never
# bench, and fail-open because a missing helper must not refuse a bench:
# the helper itself warns and returns 0 on every unavailable path.
function __bench_power_acquire() {
    if ! declare -F _tac_power_scheme_acquire >/dev/null
    then
        local _helper=""
        _helper="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/_tac-power-scheme.sh"
        if [[ -r "$_helper" ]]
        then
            # shellcheck source=/dev/null
            source "$_helper"
        fi
    fi
    if declare -F _tac_power_scheme_acquire >/dev/null
    then
        _tac_power_scheme_acquire
    else
        __tac_info "Bench" "[power-scheme helper missing — benching without AlwaysOn-LLM]" "$C_Warning"
    fi
}

# __bench_spark_observer_start — SparkHelper telemetry beside the sweep
# (v25), sourced lazily like the power helper and fail-open the same way:
# the helper gates itself (asus-n1n-rtx-spark + spark.exe present, silent
# elsewhere) and warns-and-proceeds on any capture failure.
function __bench_spark_observer_start() {
    if ! declare -F _tac_spark_observer_start >/dev/null
    then
        local _helper=""
        _helper="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/_tac-spark-observer.sh"
        if [[ -r "$_helper" ]]
        then
            # shellcheck source=/dev/null
            source "$_helper"
        fi
    fi
    if declare -F _tac_spark_observer_start >/dev/null
    then
        _tac_spark_observer_start bench "${LLM_STATE_DIR:-$HOME/.llm}"
    fi
}

# __bench_heavy_lock_release — release the locks this bench acquired, and
# restore the enclosing session's mark (a batch ancestor is still batch
# after the bench gives serve back; unsetting would invite a descendant to
# queue on the main lock that ancestor holds).
function __bench_heavy_lock_release() {
    # The power-scheme hold first, and unconditionally: it is idempotent
    # and keyed to this shell, and the no-flock acquire path took it
    # without setting _bench_acquired_heavy, so gating it on that flag
    # would leak the hold (and the scheme) on exactly that path.
    if declare -F _tac_spark_observer_stop >/dev/null
    then
        _tac_spark_observer_stop
    fi
    if declare -F _tac_power_scheme_release >/dev/null
    then
        _tac_power_scheme_release
    fi
    if (( ${_bench_acquired_heavy:-0} == 1 )) || [[ -n "${_bench_heavy_serve_fd:-}" ]]
    then
        local _fd
        for _fd in "${_bench_heavy_fd:-}" "${_bench_heavy_serve_fd:-}"
        do
            [[ -n "$_fd" ]] || continue
            # swallow-ok: releasing the heavy-job lock; releasing twice is harmless
            flock -u "$_fd" 2>/dev/null || true
            # swallow-ok: closing the heavy-job lock fd; closing twice is harmless
            { exec {_fd}>&-; } 2>/dev/null || true
        done
        _bench_heavy_serve_fd=""
        if [[ -n "${_bench_heavy_prior_held:-}" ]]
        then
            export HEAVY_JOB_HELD="$_bench_heavy_prior_held"
        else
            unset HEAVY_JOB_HELD
        fi
        _bench_acquired_heavy=0
    fi
}

# __bench_aggregate_rc <current> <new> — the aggregated bench exit code:
# the FIRST failure wins and is never overwritten by a later row (a later
# success must not erase it; a later failure must not replace the code
# that named the first cause).  Non-numeric input is a failure (1), never
# a silent success.
function __bench_aggregate_rc() {
    if [[ "${1:-}" =~ ^[0-9]+$ ]] && (( $1 != 0 ))
    then
        printf '%s\n' "$1"
    elif [[ "${1:-}" == "0" && "${2:-}" =~ ^[0-9]+$ ]]
    then
        printf '%s\n' "$2"
    else
        printf '1\n'
    fi
}

# __bench_eval_enabled — is the capability-eval stage on for this bench run?
# DEFAULT ON (v187): a bench row's rating is the point of the run.  The v179
# opt-in existed because the stage curled whatever answered
# 127.0.0.1:$LLM_PORT; __bench_eval_row's served-model identity guard now names
# a mismatched endpoint and skips instead of scoring it, which is the check the
# opt-in was protecting.  LLM_BENCH_EVAL=0 / `model bench --no-eval` restores
# the speed-only bench, and --eval-only runs the stage without the burn.
# Top-level (not inside __model_bench) because the evals-TSV init calls it before
# the inner __bench_* helper definitions execute.
function __bench_eval_enabled() {
    case "${LLM_BENCH_EVAL:-1}" in
        0|false|no|off) return 1 ;;
        *) return 0 ;;
    esac
}

# __bench_lock_is_live <lock-file> — return 0 when a bench actually holds the lock, 1 when
# a leftover marker is not held.  ONE implementation, because `model bench --check`,
# `model bench --status` and the launch refusal must never disagree about whether a run is
# live: a reader that says "idle" beside a holder that says "busy" is how a live bench got
# killed on 2026-12-31.
function __bench_lock_is_live() {
    local _lock="$1" _mutex="${1}.mutex"
    if [[ -e "$_mutex" ]] && command -v flock >/dev/null 2>&1
    then
        # swallow-ok: a REFUSED non-blocking flock is the positive signal; it writes nothing
        if ! flock -n "$_mutex" -c true >/dev/null 2>&1
        then
            return 0
        fi
        return 1
    fi
    if [[ -f "$_lock" ]] && command -v lsof >/dev/null 2>&1 \
        && lsof "$_lock" >/dev/null 2>&1
    then
        return 0
    fi
    return 1
}

# __bench_write_run_record <path> <mode> [selector ...] — record WHAT is running beside the
# lock.  The lock file carries a PID and nothing else, so a live speed-only run and a stale
# marker were indistinguishable on disk; on 2026-12-31 that ambiguity cost a live bench a
# SIGKILL.  Best-effort by design: a cosmetic /tmp note must never stop a measurement, so a
# failure returns 1 and the caller logs it rather than refusing to bench.
function __bench_write_run_record() {
    local _path="$1" _mode="${2:-unknown}" _wr_rows="all rows" _tmp="${1}.tmp.$$"
    local -a _sel=("${@:3}")
    if (( ${#_sel[@]} > 0 ))
    then
        _wr_rows="${_sel[*]}"
    fi
    local _rec
    _rec="$(printf 'pid=%s\nstarted=%s\nmode=%s\nrows=%s' \
        "$$" "$(date +%s)" "$_mode" "$_wr_rows")"
    # swallow-ok: an unwritable /tmp record is reported by the caller, never fatal
    if ! printf '%s\n' "$_rec" > "$_tmp" 2>/dev/null; then
        rm -f "$_tmp"
        return 1
    fi
    # No redirection here on purpose: a missing atomic helper falls through to mv below,
    # and mv's failure is the one the caller reports.
    if declare -F __llm_atomic_replace_file >/dev/null
    then
        __llm_atomic_replace_file "$_tmp" "$_path" && return 0
        rm -f "$_tmp"
        return 1
    fi
    if ! mv -f "$_tmp" "$_path"
    then
        rm -f "$_tmp"
        return 1
    fi
    return 0
}

# __bench_run_record_field <path> <key> — print one field (pid, started, mode, rows) of a
# run record.  Returns 1 when the record or the key is absent, so a caller can say "not
# recorded" instead of inventing a mode for a holder it cannot describe.
function __bench_run_record_field() {
    local _path="$1" _want="$2" _line=""
    [[ -r "$_path" ]] || return 1
    while IFS= read -r _line
    do
        if [[ "$_line" == "${_want}="* ]]
        then
            printf '%s\n' "${_line#*=}"
            return 0
        fi
    done < "$_path"
    return 1
}

# __bench_run_record_report <path> — print a run record as the operator-facing lines that
# `model bench --status` and the "already active" refusal both show: owner PID, age and
# start, mode, rows.  Silence with rc 1 when there is no record: the caller then states
# only what it can prove (that the lock is held) and claims nothing more.
function __bench_run_record_report() {
    local _path="$1" _pid="" _started="" _mode="" _rep_rows="" _age=""
    _pid=$(__bench_run_record_field "$_path" pid) || _pid=""
    (( ${#_pid} > 0 )) || return 1
    _started=$(__bench_run_record_field "$_path" started) || _started=""
    _mode=$(__bench_run_record_field "$_path" mode) || _mode=""
    _rep_rows=$(__bench_run_record_field "$_path" rows) || _rep_rows=""
    if [[ "$_started" =~ ^[0-9]+$ ]]
    then
        local _elapsed=$(( $(date +%s) - _started ))
        (( _elapsed < 0 )) && _elapsed=0
        _age="$(printf '%dm%02ds' $(( _elapsed / 60 )) $(( _elapsed % 60 )))"
        _started="$(date -d "@${_started}" '+%H:%M %Z')"
    else
        _started=""
    fi
    __tac_info "Bench" "owner PID ${_pid}${_started:+ started ${_started}}${_age:+ ${_age} ago}" \
        "$C_Text"
    __tac_info "Bench" "mode ${_mode:-unknown} · rows ${_rep_rows:-unknown}" "$C_Text"
    return 0
}

# __bench_eval_python — the .venv interpreter the eval tools run under (AGENTS §2).
function __bench_eval_python() {
    if [[ -n "${TAC_PYTHON:-}" && -x "${TAC_PYTHON}" ]]
    then
        printf '%s\n' "$TAC_PYTHON"
        return 0
    fi
    if declare -f _tac_python_path >/dev/null 2>&1
    then
        _tac_python_path "${TACTICAL_REPO_ROOT:-.}"
        return 0
    fi
    printf 'python3\n'
}

# __bench_acquire_singleton <lock-file> <pid-file> <lock-fd-name> <heavy-fd-name> — the bench's
# singleton guard: flock the never-unlinked mutex, write the PID marker and the run
# record, and leave the acquired fd in the caller's named local.  Lifted out of
# __model_bench on 2027-01-01 (the run record pushed that function past the 100-line
# ratchet, §18.3 10.4); the guard is a self-contained step and reads better as one.
# Returns 1 when another bench holds the lock — after printing who holds it.
function __bench_acquire_singleton() {
    local bench_lock_file="$1" bench_pid_file="$2"
    local -n _bsg_fd="$3"
    local -n _bsg_heavy_fd="$4"
    local -a bench_selectors=("${@:5}")
    local bench_mutex="${bench_lock_file}.mutex"
    local bench_lock_wait_seconds="${LLM_BENCH_LOCK_WAIT_SECONDS:-5}"
    local _bench_eval_only=0
    case "${LLM_BENCH_EVAL_ONLY:-0}" in
        1|true|yes|on) _bench_eval_only=1 ;;
        *) : ;;
    esac
    # ---------------------------------------------------------------------------
    # Singleton guard: PID file + flock with stale-process detection.
    # Prevents duplicate bench runs and cleans up after killed processes.
    # ---------------------------------------------------------------------------
    # The MUTEX is a separate, never-unlinked file: flock's guarantee is attached
    # to the inode, so removing the file on release lets a waiter keep the old
    # inode while a third process locks a fresh one — two benches at once.  The
    # $bench_lock_file stays what every existing probe reads: a PID MARKER that
    # exists only while the mutex is held.

    # Clean up any orphaned locks, keepers, and processes from prior runs
    # before attempting to acquire the bench lock.
    __tac_cleanup_stale_locks

    # Box-wide heavy-job serialisation: class measure, serve-then-main,
    # the same locks and order as bin/heavy-job --class measure.
    _bsg_heavy_fd=""
    local _bench_acquired_heavy=0 _bench_heavy_rc=0
    __bench_heavy_lock_acquire _bsg_heavy_fd "${bench_selectors[@]}" || _bench_heavy_rc=$?
    if (( _bench_heavy_rc != 0 ))
    then
        return "$_bench_heavy_rc"
    fi

    # THE FD GOES TO THE CALLER (2027-01-01).  The lock lives as long as the open fd, so
    # a helper-local fd would drop the flock the moment this function returned — measured:
    # the first run left the mutex unlocked and the second run's flock succeeded instead
    # of refusing.  _bsg_fd is a nameref, so the exec below opens the CALLER's variable.
    _bsg_fd=""
    if command -v flock >/dev/null 2>&1
    then
        if ! exec {_bsg_fd}>"$bench_mutex"
        then
            __tac_info "Bench" "[Unable to open lock file: $bench_mutex]" "$C_Error"
            __bench_heavy_lock_release
            return 1
        fi
        if ! flock -w "$bench_lock_wait_seconds" "$_bsg_fd"
        then
            __tac_info "Bench" "[Another bench run is already active (lock: $bench_lock_file)]" "$C_Error"
            # Name the holder, not just the lock path: the operator's next decision is
            # whether to wait or to kill, and killing a benchmark of unknown mode is how
            # a live speed-only run was destroyed on 2026-12-31.
            if ! __bench_run_record_report "${bench_lock_file}.run"
            then
                __tac_info "Bench" "[No run record — an older holder, or one killed mid-write]" "$C_Dim"
            fi
            exec {_bsg_fd}>&-
            __bench_heavy_lock_release
            return 1
        fi
        # Write our PID to the lock (cooperative PID tracking)
        echo "$$" > "$bench_lock_file"
    fi

    # Write PID file for stale detection
    echo "$$" > "$bench_pid_file"

    # Record WHAT this run is (mode + selectors), not just its PID, so `model bench
    # --status` can answer "whose run, doing what" before anyone reaches for a signal.
    local _bench_run_mode="speed-only"
    if (( _bench_eval_only == 1 ))
    then
        _bench_run_mode="eval-only"
    elif __bench_eval_enabled
    then
        _bench_run_mode="speed+eval"
    fi
    if ! __bench_write_run_record "${bench_lock_file}.run" "$_bench_run_mode" \
        "${bench_selectors[@]}"
    then
        __tac_info "Bench" \
            "[Run record not written: ${bench_lock_file}.run — --status will show PID only]" \
            "$C_Warning"
    fi
    return 0
}

# __model_bench — bench the selected registry rows one at a time, restoring traps after each.
# __bench_watchdog_hold <flag-nameref> <timer-name> — stop the named watchdog timer and
# record in the caller's flag whether it was ACTIVE.  STOP ONLY: a start or restart would
# revive a tenant mid-measurement, which is the 2026-09-18 hazard.  The name is the
# caller's resolved override (LLM_BENCH_WATCHDOG_TIMER), never a literal — and because it
# is a function, tests/unit can drive the contract with a stubbed systemctl instead of
# needing a registry, a model and a GPU.
function __bench_watchdog_hold() {
    local -n _bench_wd_flag_ref="$1"
    local _bench_wd_timer="$2"
    # swallow-ok: the probe's failure IS the answer — an inactive timer has nothing to stop
    if systemctl --user is-active --quiet "$_bench_wd_timer" 2>/dev/null
    then
        _bench_wd_flag_ref=1
        # swallow-ok: the active check just passed; a stop failure only warns implicitly
        systemctl --user stop "$_bench_wd_timer" 2>/dev/null
    fi
}

# The env vars the bench loop mutates: safe overrides, the autotune
# hand-off, and the bench marker itself.  Snapshot state lives in globals
# because __bench_cleanup runs from traps, outside any one frame's locals.
__BENCH_ENV_VARS=(LLAMA_GPU_LAYERS TAC_CTX_SIZE LLAMA_BATCH_SIZE
    LLAMA_UBATCH_SIZE LLAMA_PARALLEL_SLOTS __BENCH_MODE
    LLM_AUTOTUNE_RESTORE_PREV LLM_AUTOTUNE_SKIP_LOCK)
declare -gA __BENCH_ENV_SAVED_SET=() __BENCH_ENV_SAVED_VALUE=()
declare -gA __BENCH_ENV_SAVED_EXPORTED=()
__BENCH_ENV_SNAPSHOT_TAKEN=0

# __bench_env_snapshot — record value, set-state and export attribute of
# every bench-mutated env var, once.  A nested bench keeps the OUTER
# snapshot: the operator's shell is the state to restore, not the
# enclosing bench's overrides.
function __bench_env_snapshot() {
    (( __BENCH_ENV_SNAPSHOT_TAKEN == 1 )) && return 0
    local _v _decl
    for _v in "${__BENCH_ENV_VARS[@]}"
    do
        if [[ -v $_v ]]
        then
            __BENCH_ENV_SAVED_SET["$_v"]=1
            __BENCH_ENV_SAVED_VALUE["$_v"]="${!_v}"
            # A var that vanished since the -v test reads unexported;
            # the restore still puts its value back.
            # swallow-ok: declare -p failure here means not exported
            _decl=$(declare -p "$_v" 2>/dev/null) || _decl=""
            if [[ "$_decl" =~ ^declare\ -[a-zA-Z]*x ]]
            then
                __BENCH_ENV_SAVED_EXPORTED["$_v"]=1
            else
                __BENCH_ENV_SAVED_EXPORTED["$_v"]=0
            fi
        else
            __BENCH_ENV_SAVED_SET["$_v"]=0
            __BENCH_ENV_SAVED_VALUE["$_v"]=""
            __BENCH_ENV_SAVED_EXPORTED["$_v"]=0
        fi
    done
    __BENCH_ENV_SNAPSHOT_TAKEN=1
}

# __bench_env_restore — put every snapshotted var back exactly as found:
# unset stays unset, a set-but-unexported var loses the export attribute
# the bench's `export` gave it, an exported var keeps it.  Idempotent:
# the normal end and __bench_cleanup both call it, the second is a no-op.
function __bench_env_restore() {
    (( __BENCH_ENV_SNAPSHOT_TAKEN == 1 )) || return 0
    local _v
    for _v in "${__BENCH_ENV_VARS[@]}"
    do
        if [[ "${__BENCH_ENV_SAVED_SET[$_v]:-0}" == "1" ]]
        then
            printf -v "$_v" '%s' "${__BENCH_ENV_SAVED_VALUE[$_v]}"
            if [[ "${__BENCH_ENV_SAVED_EXPORTED[$_v]:-0}" == "1" ]]
            then
                export "${_v?}"
            else
                export -n "${_v?}"
            fi
        else
            unset "$_v"
        fi
    done
    __BENCH_ENV_SAVED_SET=()
    __BENCH_ENV_SAVED_VALUE=()
    __BENCH_ENV_SAVED_EXPORTED=()
    __BENCH_ENV_SNAPSHOT_TAKEN=0
}

# __model_bench — bench the selected registry rows one at a time, restoring traps after each.
function __model_bench() {
    local -a bench_selectors=("$@")
    # --eval-only / LLM_BENCH_EVAL_ONLY (v187): rate capability at each row's
    # RECORDED config — no auto-autotune, no burn, no speed TSV.  The eval
    # stage is forced on: an eval-only run that measured nothing would be a
    # no-op, and correctness barely depends on the serving config, so an
    # uncertified row can be rated where a speed figure could not.
    local _bench_eval_only=0
    case "${LLM_BENCH_EVAL_ONLY:-0}" in
        1|true|yes|on) _bench_eval_only=1; export LLM_BENCH_EVAL=1 ;;
        *) : ;;
    esac
    if [[ ! -f "$LLM_REGISTRY" ]]
    then
        __tac_info "Registry" "[Not found - run 'model scan']" "$C_Error"
        return 1
    fi

    # Upfront first check: refuse immediately if WSL2 GPU adapter is degraded or cycle budget exhausted.
    local _bench_adapter_err=""
    if declare -f _tac_adapter_health_check &>/dev/null
    then
        if ! _bench_adapter_err=$(_tac_adapter_health_check)
        then
            __tac_info "Error" "[WSL2 GPU adapter degraded: ${_bench_adapter_err}]" "$C_Error"
            local _wsl_restart=""
            _wsl_restart="${TAC_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/bin/wsl-restart.sh"
            if [[ -x "$_wsl_restart" && -t 0 ]]
            then
                local _ans=""
                read -r -p "Do you want to restart WSL now? [y/N]: " _ans
                if [[ "$_ans" =~ ^[Yy] ]]
                then
                    __tac_info "Restart" "Arming immediate WSL restart via wsl-restart.sh..." "$C_Highlight"
                    bash "$_wsl_restart" --restart --now --force \
                        --reason "adapter degraded / CUDA cycle budget reached"
                    return 1
                fi
            fi
            __tac_info "Tip" \
                "Run 'bin/wsl-restart.sh --restart --now' or Windows 'wsl --shutdown' to clear adapter state" "$C_Dim"
            return 1
        fi
    fi

    local bench_lock_file="${LLM_BENCH_LOCK_FILE:-/tmp/llm-bench.lock}"
    local bench_pid_file="${LLM_BENCH_PID_FILE:-/tmp/llm-bench.pid}"
    # The timer suspended for the duration of a bench.  Overridable so a test CAN point it
    # at a name that cannot exist: this bench used to stop and start the REAL user service,
    # and a test run (measured 2026-09-18 14:17:53, journalctl -u llama-watchdog.timer) that
    # starts the scheduler mid-run can disturb a foreign GPU owner's run.  Declared HERE,
    # not in the guard helper: __bench_watchdog_hold, __bench_cleanup and the tail restore
    # all read it, and a helper-local copy left them with an empty unit name (measured
    # 2027-01-01, `systemctl --user stop` with no argument).
    local bench_watchdog_timer="${LLM_BENCH_WATCHDOG_TIMER:-llama-watchdog.timer}"
    local bench_lock_fd=""
    local _bench_heavy_fd=""
    local _bench_singleton_rc=0
    __bench_acquire_singleton "$bench_lock_file" "$bench_pid_file" bench_lock_fd \
        _bench_heavy_fd "${bench_selectors[@]}" || _bench_singleton_rc=$?
    if (( _bench_singleton_rc != 0 )); then return "$_bench_singleton_rc"; fi


    # ---------------------------------------------------------------------------
    # Cleanup trap: kill orphan processes and remove guard files on exit.
    # Handles normal completion, SIGINT (Ctrl+C), and abrupt termination.
    # The EXIT trap fires even under set -e or normal return, so lock files
    # are always cleaned unless the process receives SIGKILL.
    # ---------------------------------------------------------------------------
    local bench_cleanup_spawned_pids=()
    local _bench_cuda_suspend="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"
    local _bench_acquired_suspend=0
    local _bench_cleanroom_entered=0
    local _bench_watchdog_was_active=0
    local _bench_halt_rc=1
    local __bench_signal_rc=0
    local __bench_cleaned=0
    # Set by __bench_unclamp only when its FORCED lock was accepted;
    # __bench_cleanup --resets the clock only while this stands.
    local __bench_clock_lock_applied=0
    # Record the operator's env before any row mutates it; cleanup (the
    # signal path) and the normal end both restore from this snapshot.
    __bench_env_snapshot
    local __bench_prev_int_trap=""
    local __bench_prev_term_trap=""
    local __bench_prev_exit_trap=""
    # swallow-ok: an empty result means no INT trap was set, and the restore below takes its `trap -` branch for exactly that case
    __bench_prev_int_trap=$(trap -p INT || true)
    # swallow-ok: the same for TERM: the restore below takes the `trap -` branch when there was none
    __bench_prev_term_trap=$(trap -p TERM || true)
    # swallow-ok: the same for EXIT: the restore below takes the `trap -` branch when there was none
    __bench_prev_exit_trap=$(trap -p EXIT 2>/dev/null || true)
    # Restore saved EXIT/INT/TERM traps after a benchmark run completes.
    __bench_restore_traps() {
        if [[ -n "$__bench_prev_int_trap" ]]
        then
            eval "$__bench_prev_int_trap"
        else
            trap - INT
        fi
        if [[ -n "$__bench_prev_term_trap" ]]
        then
            eval "$__bench_prev_term_trap"
        else
            trap - TERM
        fi
        if [[ -n "$__bench_prev_exit_trap" ]]
        then
            eval "$__bench_prev_exit_trap"
        else
            trap - EXIT
        fi
    }
    # __bench_clock_lock_reset_if_applied — hand the clock back to the
    # driver ONLY if this bench forced a lock (__bench_unclamp records
    # it): a reset-first success left nothing of ours standing, and
    # resetting a lock someone else applied would be its own
    # interference.  Called from __bench_cleanup (signal/early paths)
    # AND the normal end, which duplicates teardown without cleanup —
    # a forced lock must not outlive either.
    __bench_clock_lock_reset_if_applied() {
        (( __bench_clock_lock_applied == 1 )) || return 0
        __bench_clock_lock_applied=0
        local _bench_clock_helper="${LLM_GPU_CLOCK_LOCK:-/usr/local/sbin/gpu-clock-lock.sh}"
        # swallow-ok: the failure branch names the lock left standing
        if sudo -n "$_bench_clock_helper" --reset >/dev/null 2>&1
        then
            __tac_info "Cleanup" "[clock lock this bench applied cleared]" "$C_Dim"
        else
            __tac_info "Cleanup" \
                "[WARNING: could not clear the clock lock this bench applied - it may still stand]" \
                "$C_Warning"
        fi
    }
    # __bench_suspend_release_own — release this bench's suspend hold
    # through the owner-checked helper ONLY.  The old fallback rm'd
    # the marker when the helper was unloaded, with no owner check:
    # a takeover acquirer's live marker could be deleted by a bench
    # that no longer owned it.  Refuse by name and leave it — the
    # stale-clear removes it once this pid is gone.
    __bench_suspend_release_own() {
        (( _bench_acquired_suspend == 1 )) || return 0
        _bench_acquired_suspend=0
        if declare -f _tac_suspend_release &>/dev/null
        then
            # swallow-ok: release of our own hold; the helper names any refusal itself
            _tac_suspend_release "$_bench_cuda_suspend" >/dev/null 2>&1 || true
        else
            __tac_info "Cleanup" \
                "[WARNING: _tac_suspend_release is not loaded - REFUSING to remove" \
                "$_bench_cuda_suspend without an owner check; marker left]" \
                "$C_Warning"
        fi
    }
    # shellcheck disable=SC2329  # false positive: only referenced from the
    # quoted EXIT/INT/TERM traps below, never called directly. Shellcheck 0.9.0
    # raised the same false positive as SC2317.
    __bench_cleanup() {
        local _exit_code=$?
        if (( __bench_cleaned == 1 ))
        then
            # Preserve original exit code from first call.
            return "$_exit_code"
        fi
        __bench_cleaned=1
        # The summary box prints BEFORE this EXIT trap runs, so the teardown (stop the
        # server, restore the lanes, release the lock) read exactly like a hang —
        # measured 2026-12-11, "bench still seems stuck" asked after the box appeared.
        # Say what the silence is doing.
        if (( __bench_signal_rc != 0 || _bench_cleanroom_entered == 1 ))
        then
            __tac_info "Cleanup" "[stopping the model server and restoring lanes...]" "$C_Dim"
        else
            __tac_info "Cleanup" "[nothing displaced — releasing bench holds only]" "$C_Dim"
        fi
        # Kill any subprocesses we spawned
        if (( ${#bench_cleanup_spawned_pids[@]} > 0 ))
        then
            # swallow-ok: cleanup of spawned pids at exit; any of them may be gone already
            kill "${bench_cleanup_spawned_pids[@]}" 2>/dev/null || true
        fi
        # On interrupt/termination, explicitly stop any active model server.
        if (( __bench_signal_rc != 0 ))
        then
            # swallow-ok: a stop performed as part of cleanup must not fail the cleanup
            __model_stop >/dev/null 2>&1 || true
        fi
        # Before the clean-room restore, so the returning lane starts
        # under driver DVFS, not under a lock this bench forced.
        __bench_clock_lock_reset_if_applied
        # Release the CUDA suspend hold only when this bench run acquired it.
        __bench_suspend_release_own
        # Restore clean-room (watchdogs, tenants, CI runners, fleet model) if we entered it.
        if (( _bench_cleanroom_entered == 1 )) && declare -f _tac_cleanroom_restore &>/dev/null
        then
            # swallow-ok: cleanup restore at exit; failures are already reported to stderr
            _tac_cleanroom_restore || true
            _bench_cleanroom_entered=0
        fi
        if (( _bench_watchdog_was_active ))
        then
            # swallow-ok: best-effort watchdog restore during cleanup; timer absence is non-fatal
        systemctl --user start "$bench_watchdog_timer" 2>/dev/null || true
            _bench_watchdog_was_active=0
        fi
        # Remove guard files (unconditionally — these are /tmp files, safe to rm)
        if [[ -n "$bench_lock_fd" ]]
        then
            # swallow-ok: releasing the bench lock; releasing it twice is harmless
            flock -u "$bench_lock_fd" 2>/dev/null || true
            # swallow-ok: closing the bench lock fd; closing it twice is harmless
            { exec {bench_lock_fd}>&-; } 2>/dev/null || true
        fi
        rm -f "$bench_lock_file" "$bench_pid_file" "${bench_lock_file}.run"
        __bench_heavy_lock_release
        # The capability-eval hand-off to the row runner is per-attempt state;
        # do not leave it exported for whatever runs in this shell next.  The
        # eval functions themselves stay defined like every other __bench_*
        # helper — only the export attribute and the env vars are per-run.
        unset __BENCH_EVAL_RUN_ID __BENCH_EVAL_LOG_DIR __BENCH_EVAL_TSV
        # The signal path lands here mid-row, with safe overrides and
        # autotune hand-off vars exported: restore the operator's env
        # (value, unset state, export attribute) before returning.
        __bench_env_restore
        __bench_restore_traps
        return "$_exit_code"
    }
    trap '__bench_cleanup' EXIT
    trap '__bench_signal_rc=130; __bench_cleanup; return 130' INT  # 130 = 128+SIGINT
    trap '__bench_signal_rc=143; __bench_cleanup; return 143' TERM  # 143 = 128+SIGTERM

    local bench_run_id
    bench_run_id=$(date +%Y%m%d_%H%M%S)
    local bench_log_dir="${TAC_CACHE_DIR:-/dev/shm}/llm-bench-logs/${bench_run_id}"
    # swallow-ok: per-run log archival dir is best-effort; bench still runs without saved logs
    mkdir -p "$bench_log_dir" 2>/dev/null

    # The capability-eval stage's per-run summary.  Lives under LLM_STATE_DIR
    # (~/.llm), NOT /dev/shm like bench_log_dir: ratings must survive a reboot.
    local _bench_eval_tsv=""
    if __bench_eval_enabled
    then
        _bench_eval_tsv="${LLM_STATE_DIR}/evals/eval_${bench_run_id}.tsv"
        # swallow-ok: an unwritable evals dir downgrades to per-run artefacts only; the bench still runs
        if ! mkdir -p "${LLM_STATE_DIR}/evals" 2>/dev/null
        then
            _bench_eval_tsv=""
        fi
    fi
    if [[ -n "$_bench_eval_tsv" ]]
    then
        local _eval_hdr=$'#\tmodel\tfile\tacc\tcorrect\tincorrect\tabstain\tinvalid'
        _eval_hdr+=$'\tcontract_legal\tcontract_agentic\tperf_decode_med\tttft_p90_ms'
        _eval_hdr+=$'\tnotes'
        # swallow-ok: an unwritable evals file downgrades to per-run artefacts only; the bench still runs
        printf '%s\n' "$_eval_hdr" > "$_bench_eval_tsv" 2>/dev/null || _bench_eval_tsv=""
    fi

    local -a b_num=() b_name=() b_file=() b_size=() b_arch=() b_gpu=() b_tps=() b_notes=()
    # Rows a bench cannot measure are NAMEED with the reason, always — the selector-gated
    # messages alone left an unspecific run claiming "11 queued" over a registry of 12 and
    # jumping 5 -> 7 in every table, which reads as a numbering bug rather than a decision
    # (measured 2026-12-31: row 6 Qwen-Image-2.1-Turbo excluded silently).
    local -a b_excluded=()
    local -a b_quant=() b_ctx=()
    local num name file size _quant_cache _arch gpu_layers _gguf_ctx _ctx _threads _batch _ubatch _parallel _fit _backend _mmap _flash_attn _tps _autotuned _is_default _in_vram
    while IFS='|' read -r num name file size _quant_cache _arch gpu_layers _gguf_ctx _ctx _threads _batch _ubatch _parallel _fit _backend _mmap _flash_attn _tps _autotuned _is_default _in_vram _prefill _p2_ctx _p2_batch _p2_ubatch _p2_tps _p2_prefill
    do
        [[ "$num" == "#" || -z "$num" ]] && continue
        [[ ! -f "$LLAMA_MODEL_DIR/$file" ]] && continue
        if [[ "${_backend:-}" == "comfyui" ]]
        then
            b_excluded+=("#${num} ${name}: image creator — no llama-server to bench (use 'model autotune ${num}')")
            if (( ${#bench_selectors[@]} > 0 ))
            then
                local _bench_img_msg="[#${num} ${name} is an image creator —"
                _bench_img_msg+=" llama bench cannot read it;"
                _bench_img_msg+=" use 'model autotune ${num}' (ComfyUI lane)]"
                __tac_info "Bench" "$_bench_img_msg" "$C_Warning"
            fi
            continue
        fi
        if [[ "${_backend:-}" == "basalt" || "${file,,}" == *.basalt ]]
        then
            b_excluded+=("#${num} ${name}: basalt pack — no llama-server to bench (Basalt lane)")
            if (( ${#bench_selectors[@]} > 0 ))
            then
                local _bench_basalt_msg="[#${num} ${name} is a .basalt pack — the GGUF bench"
                _bench_basalt_msg+=" launches llama.cpp and cannot read it;"
                _bench_basalt_msg+=" use 'model eval ${num}' or 'model autotune ${num}']"
                __tac_info "Bench" "$_bench_basalt_msg" "$C_Warning"
            fi
            continue
        fi
        if [[ "${_backend:-}" == "fermion" || "${file,,}" == *.weights ]]
        then
            b_excluded+=("#${num} ${name}: fermion weights — no llama-server to bench (Fermion lane)")
            if (( ${#bench_selectors[@]} > 0 ))
            then
                local _bench_fermion_msg="[#${num} ${name} is a Fermion .weights pack —"
                _bench_fermion_msg+=" llama.cpp bench cannot read it;"
                _bench_fermion_msg+=" use 'bin/fermion-lane.sh --smoke' or 'model use ${num}']"
                __tac_info "Bench" "$_bench_fermion_msg" "$C_Warning"
            fi
            continue
        fi
        if (( ${#bench_selectors[@]} > 0 ))
        then
            local _bench_match=0
            local _selector _selector_lc
            for _selector in "${bench_selectors[@]}"
            do
                [[ -z "$_selector" ]] && continue
                _selector_lc="${_selector,,}"
                if [[ "$_selector" =~ ^[0-9]+$ ]]; then
                    [[ "$num" == "$_selector" ]] || continue
                elif [[ "${name,,}" != *"$_selector_lc"* && "${file,,}" != *"$_selector_lc"* ]]; then
                    continue
                fi
                if [[ "${num,,}" == "$_selector_lc" || "${name,,}" == *"$_selector_lc"* || "${file,,}" == *"$_selector_lc"* ]]
                then
                    _bench_match=1
                    break
                fi
            done
            (( _bench_match == 1 )) || continue
        fi
        b_num+=("$num")
        b_name+=("$name")
        b_file+=("$file")
        b_size+=("$size")
        b_arch+=("${_arch:-}")
        b_gpu+=("${gpu_layers:-0}")
        b_quant+=("${_quant_cache%%/*}")
        b_ctx+=("${_ctx:-0}")
    done < "$LLM_REGISTRY"

    if (( ${#b_num[@]} == 0 ))
    then
        if (( ${#bench_selectors[@]} > 0 ))
        then
            __tac_info "Bench" "[No models matched selectors: ${bench_selectors[*]}]" "$C_Error"
        fi
        __tac_info "Bench" "[No on-disk models]" "$C_Warning"
        __bench_cleanup
        return 1
    fi

    # The gate's own refusal is the verdict, and it now names the run and how to stop it.
    # A second "Bench [CI is in flight...]" line after "nothing was measured and nothing
    # was changed" read as the command carrying on (asked 2026-12-11).
    # A HERMETIC RUN (v5) IS NOT A MEASUREMENT: TAC_BENCH_HERMETIC=1 is the suite's own
    # claim that every probe is stubbed and LLM_STATE_DIR is a sandbox, so this run never
    # contends.  The gate asks about THIS BOX, and inside a CI job the answer is always
    # yes — the job itself is the CI.  Measured 2026-12-11: two suite cases returned 7 on
    # the runner while passing locally, where no runner was live.
    if [[ "${TAC_TEST_HERMETIC:-0}" != "1" && "${TAC_BENCH_HERMETIC:-0}" != "1" ]] \
        && declare -f _tac_ci_gate &>/dev/null && ! _tac_ci_gate
    then
        __bench_cleanup
        return 7   # 7 = CI in flight; nothing was measured
    fi
    if (( __bench_signal_rc != 0 ))
    then
        __bench_cleanup
        return "$__bench_signal_rc"   # signalled during the gate wait: stop, do not enter clean-room
    fi

    # Past the CI gate: switch to AlwaysOn-LLM and start Spark telemetry now
    # so a CI-gated refusal (rc=7) neither flips the power scheme nor files an
    # idle-wait CSV; release rides __bench_heavy_lock_release via __bench_cleanup.
    __bench_power_acquire
    __bench_spark_observer_start

    # The probe's failure IS the answer: an inactive timer has nothing to stop.
    __bench_watchdog_hold _bench_watchdog_was_active "$bench_watchdog_timer"

    # Hold the CUDA suspend marker under this parent bench PID for the whole sweep so
    # child subshells do not stamp short-lived PIDs that read as dead between models.
    if declare -f _tac_suspend_acquire &>/dev/null
    then
        local _bench_acquire_out=""
        # swallow-ok: acquire stdout is debug log; if refused, refusal reason is retrieved via _tac_suspend_pid below
        if _bench_acquire_out=$(_tac_suspend_acquire "$_bench_cuda_suspend" 2>&1)
        then
            _bench_acquired_suspend=1
        # swallow-ok: ancestor check output is debug info; exit code is the verdict
        elif declare -f _tac_suspend_owner_is_ancestor &>/dev/null \
             && _tac_suspend_owner_is_ancestor "$_bench_cuda_suspend" >/dev/null 2>&1
        then
            _bench_acquired_suspend=0
        else
            local _bench_holder=""
            # swallow-ok: pid display only; the live hold refusal below does not depend on it
            _bench_holder=$(_tac_suspend_pid "$_bench_cuda_suspend" 2>/dev/null)
            __tac_info "Error" \
                "[CUDA card is held by a live sweep/bench (owner pid ${_bench_holder:-unknown})]" "$C_Error"
            __bench_cleanup
            return 1
        fi
    fi

    # Enter clean-room when this bench owns the card so declared tenants (e.g. embedding
    # lane), watchdogs, CI runners, unsupervised CUDA servers, and the primary lane are
    # stopped before any autotune or benchmark probe runs.  A REFUSAL (5 = the GPU is
    # another tenant's) must stop the bench HERE: the enter records no stop, but continuing
    # would measure beside a live foreign run and fail its baseline after the spawn.
    local _bench_cleanroom_rc=0
    if (( _bench_acquired_suspend == 1 )) && declare -f _tac_cleanroom_enter &>/dev/null
    then
        # JOURNAL THE RUNNER HOLD WHERE ci-runner-guard READS IT.  The clean-room writes
        # "runner-hold-request <unit> pid=… ts=…" into its log, and the guard scans
        # $HOME/models/.llm/autotune-logs (and ~/.llm/autotune-logs) for those lines to
        # keep a live sweep's hold.  An EMPTY path here (v2's call) put the line only on a
        # quiet stdout, so a long bench's hold was invisible: measured 2026-12-11 02:04
        # GMT, the guard read "down with no hold record" twice and RESTARTED both runners
        # mid-run while row 3's eval was still on the card — then CI began beside it.
        local _bench_cleanroom_log
        _bench_cleanroom_log="${LLM_STATE_DIR:-$HOME/models/.llm}/autotune-logs/bench-$(date +%Y%m%d-%H%M%S)-$$.log"
        if ! mkdir -p "$(dirname "$_bench_cleanroom_log")"
        then
            _bench_cleanroom_log=""
            __tac_info "Bench" \
                "[could not journal runner holds — ci-runner-guard may restart them mid-run]" \
                "$C_Warning"
        fi
        _tac_cleanroom_enter "${TAC_ROOT:-}" "${LLAMA_CUDA_LANE_UNIT:-}" "$_bench_cleanroom_log" --quiet \
            || _bench_cleanroom_rc=$?
        if (( _bench_cleanroom_rc != 0 ))
        then
            # rc 7 is its own sentence (v186): a CI job IN FLIGHT was left running and nothing
            # was measured, which is not "the clean-room refused" and is not the operator's
            # fault to fix — it clears when the job finishes.
            if (( _bench_cleanroom_rc == 7 ))
            then
                __tac_info "Error" \
                    "[a CI job is IN FLIGHT on this box — NOT benchmarking: a measured row" \
                    "beside it would be CONTENDED; re-run when CI is idle]" "$C_Error"
            else
                __tac_info "Error" \
                    "[the clean-room refused (rc=${_bench_cleanroom_rc}) — NOT benchmarking]" "$C_Error"
            fi
            __bench_cleanup
            return "$_bench_cleanroom_rc"
        fi
        _bench_cleanroom_entered=1
    fi

    # Capture the model to restore afterwards as its FILE name (the stable identity): a
    # bench is exactly the window in which a rescan is plausible, and "restore whatever
    # sits at row 26 now" is how the wrong model gets started afterwards.
    local _bench_prev_file="" _bench_prev_ctx=""
    [[ -f "$ACTIVE_LLM_FILE" ]] && _bench_prev_file=$(< "$ACTIVE_LLM_FILE")
    # Capture the SERVING ctx, not the registry ctx: the Basalt boot lane
    # serves 262144 while its row tunes at 32768, and a restore through
    # __model_use alone silently shrank the window (2026-12-30).  Basalt is
    # the only engine with a health-reported serving ctx today; if another
    # lane ever serves at a ctx its registry row does not carry, it needs
    # the same capture here.
    if [[ "$_bench_prev_file" == *.basalt ]] && declare -f __model_basalt_health_ctx &>/dev/null
    then
        # swallow-ok: unreachable Basalt health falls back to registry ctx on restore
        _bench_prev_ctx=$(__model_basalt_health_ctx 2>/dev/null || true)
        [[ "$_bench_prev_ctx" =~ ^[0-9]+$ ]] || _bench_prev_ctx=""
    fi
    local _bench_clamped=0
    # A QUEUE THAT FAILS THE SAME WAY MUST NOT KEEP GOING (Wayne, 2026-09-10: "after 2
    # consecutive failures, stop and try to fix").  Measured 2026-12-10 12:33-12:47: an
    # 18-row bench measured row 1 and then filed the SAME autotune failure for rows 2-18
    # over 15 minutes, because a VRAM-baseline refusal is rc 1 (skip this row) and never
    # reached the rc-3 halt above.  The counter is CONSECUTIVE, so two unrelated bad rows
    # still let the queue continue; 0 disables the guard.
    local _bench_fail_streak=0 _bench_max_streak="${LLM_BENCH_MAX_CONSECUTIVE_FAILURES:-2}"
    # Aggregated row verdict: every failed row folds into _bench_row_rc
    # (first failure wins) so the final return cannot read as success
    # over a sweep whose rows failed.
    local _bench_row_rc=0 _bench_row_failures=0
    local _bench_halted=0
    [[ "$_bench_max_streak" =~ ^[0-9]+$ ]] || _bench_max_streak=2
    local bench_backend=""
    bench_backend=$(__llm_backend_normalize "${LLM_SERVER_BACKEND:-native}")
    local bench_autotune_mode="unified"
    if [[ -n "${LLM_BENCH_AUTOTUNE_ENGINE:-}" && "${LLM_BENCH_AUTOTUNE_ENGINE}" != "shell" ]]
    then
        __tac_info "Bench" "[Ignoring LLM_BENCH_AUTOTUNE_ENGINE=${LLM_BENCH_AUTOTUNE_ENGINE}; single autotuner mode uses shell]" "$C_Dim"
    fi

# __bench_clear_vram — the privileged VRAM clear, skipped by a HERMETIC run.
#
# WHY (v20, measured 2026-12-21).  A HERMETIC bench (TAC_BENCH_HERMETIC=1) drives a stub
# llama-server and a stub smi, so there is no VRAM to reclaim — yet all four call sites ran
# `sudo -n /usr/local/bin/clear_vram.sh` anyway.  Measured on the XPS: one call takes 22.1 s and
# a row makes at least two, so tests/test_bench_autotune_safety.py's
# test_model_bench_aggregates_row_failures_into_exit_code spent its whole 90 s cap inside the
# clear, never finished row 1, and the run was killed (rc -9).  The seam's own doctrine is that
# a hermetic run is NOT a measurement and must not touch the box — v5 skipped the CI gate for the
# same reason — so this is that seam applied to the host, not a new one.
function __bench_clear_vram() {
    if [[ "${TAC_BENCH_HERMETIC:-0}" == "1" || "${TAC_TEST_HERMETIC:-0}" == "1" ]]
    then
        return 0
    fi
    # swallow-ok: clear_vram is an optional privileged cleanup helper; a refusal is not a row failure
    sudo -n /usr/local/bin/clear_vram.sh >/dev/null 2>&1 || true
}

# __bench_clock_start <log> — sample the SM clock and GPU utilisation while a row runs.
#
# WHY (v154).  Measured 2026-12-02: the Modern Standby clamp holds 663-871 MHz of 3003 while the
# GPU is 87-95% busy and drawing 2 W, and `model bench` recorded those rows as if they were
# measurements (Calme 6.6 vs certified 27.2, LFM3 13.8 vs 96.3).  Autotune has a clock-LEVEL term
# for exactly this; the bench had none.  The probe runs alongside the row and the level is read
# after it, so the row can say "clamped" instead of a tps nobody should compare.
function __bench_clock_start() {
    __BENCH_CLK_LOG="${1:?__bench_clock_start needs a log path}"
    : > "$__BENCH_CLK_LOG"
    # An interactive shell prints a `[1] <pid>` launch line for async jobs.
    # The grouped 2>/dev/null silences that announcement, and the sampler
    # keeps its real stderr through the saved fd — without it the group
    # redirect would swallow nvidia-smi's own diagnostics too (2026-12-30).
    local _clk_err_fd
    exec {_clk_err_fd}>&2
    {
        (
            while :
            do
                # Columns 4-5 (v25) are temperature and throttle reasons: the
                # thermal-limited verdict needs the 0x20 share and plateau
                # from the SAME loaded window as the clock level.
                local _clk_q="clocks.sm,clocks.max.sm,utilization.gpu"
                _clk_q+=",temperature.gpu,clocks_throttle_reasons.active"
                # swallow-ok: a transient smi failure skips one sample; the median needs samples, not every one
                nvidia-smi --query-gpu="$_clk_q" 2>/dev/null \
                    --format=csv,noheader,nounits >> "$__BENCH_CLK_LOG"
                sleep 0.5
            done
        ) 2>&${_clk_err_fd} &
        __BENCH_CLK_PID=$!
    # swallow-ok: silences only the interactive `[1] <pid>` banner; sampler stderr uses saved fd
    } 2>/dev/null
    exec {_clk_err_fd}>&-
}

# __bench_clock_stop — end the sampler started by __bench_clock_start.
function __bench_clock_stop() {
    if [[ -n "${__BENCH_CLK_PID:-}" ]]
    then
        # swallow-ok: the sampler may have exited on its own; stopping a finished sampler is the state sought
        kill "$__BENCH_CLK_PID" 2>/dev/null
        # swallow-ok: `wait` on an already-reaped sampler has nothing to report
        wait "$__BENCH_CLK_PID" 2>/dev/null
        __BENCH_CLK_PID=""
    fi
}

# __bench_clock_level <log> — median SM clock as a percentage of max over LOADED samples.
# Echoes an integer, or nothing when too few loaded samples exist to judge.
# MINIMUM EVIDENCE (v22): the sampler ticks every 0.5 s, so the default
# minimum of 10 loaded samples is ~5 s of genuinely loaded card.  One
# loaded sample at 22% on a CPU-bound MoE row (util ~38-40%, Dell
# 2026-12-22) skipped the eval perf profile while the full log median
# was 71% (n=20) — a median of one is not a clamp verdict, and low
# utilisation is not clamp evidence.  LLM_BENCH_CLOCK_MIN_LOADED_SAMPLES
# overrides; a non-numeric/zero value falls back to the default.
function __bench_clock_level() {
    local _log="$1"
    local -a _pct=()
    local _min="${LLM_BENCH_CLOCK_MIN_LOADED_SAMPLES:-10}"
    [[ "$_min" =~ ^[0-9]+$ ]] && (( _min >= 1 )) || _min=10
    if [[ -f "$_log" ]]
    then
        mapfile -t _pct < <(awk -F', *' '$3 + 0 >= 50 && $2 + 0 > 0 { printf "%d\n", ($1 * 100) / $2 }' \
            "$_log" | sort -n)
    fi
    (( ${#_pct[@]} >= _min )) || return 0
    printf '%s\n' "${_pct[$((${#_pct[@]} / 2))]}"
}

# __bench_clock_level_unambiguous <log> <floor_pct> — the level a SHORT row can still prove.  A
# row that produced too few loaded samples gets no verdict from __bench_clock_level, and on a
# 4 GB laptop card that is the normal shape: the sampler runs at 1 Hz and nvidia-smi's
# utilization is a one-second average, so a 7-13 s burn that decodes at 100 tps yields 0-9
# samples at util>=50 (measured 2027-01-02 on XPS15-9520: rows 1 and 5 read "clock unjudged
# (n=0)" and "(n=9)" while publishing 103.3 and 17.6 tps — numbers no clamp verdict covered).
#
# The verdict this row needs is only "is the window at or above the floor", and that is decidable
# from the max-clock column without the utilization bar: if EVERY readable sample sits on the same
# side of the floor, no clamp can be hiding.  A window that straddles the floor proves nothing and
# still returns empty.  This adds no samples — it reads the ones the row actually produced.
function __bench_clock_level_unambiguous() {
    local _log="$1" _floor="$2"
    local -a _all=()
    [[ -f "$_log" ]] || return 0
    mapfile -t _all < <(awk -F', *' '$2 + 0 > 0 { printf "%d\n", ($1 * 100) / $2 }' "$_log" | sort -n)
    (( ${#_all[@]} >= 3 )) || return 0
    local _lo="${_all[0]}" _hi="${_all[$((${#_all[@]} - 1))]}"
    if (( _lo >= _floor ))
    then
        printf '%s\n' "${_all[$((${#_all[@]} / 2))]}"
        return 0
    fi
    if (( _hi < _floor ))
    then
        printf '%s\n' "${_all[$((${#_all[@]} / 2))]}"
        return 0
    fi
    return 0
}

# __bench_clock_stats <log> — loaded-window clock evidence, one line:
# pct|median_sm|median_max|thermal_share_pct|temp_plateau_c|loaded_n.
# Thermal/temp fields are empty when the log predates columns 4-5 (an
# old log cannot claim a thermal verdict).  Loaded = util>=50, the same
# evidence bar as __bench_clock_level; medians over loaded samples only.
function __bench_clock_stats() {
    local _log="$1"
    [[ -f "$_log" ]] || return 0
    awk -F', *' '
        # hexval — parse a 0x throttle mask to a number, -1 when unreadable
        function hexval(h,   v,i,c) {
            sub(/^0[xX]/, "", h); v = 0
            for (i = 1; i <= length(h); i++) {
                c = index("0123456789abcdef", tolower(substr(h, i, 1))) - 1
                if (c < 0) return -1
                v = v * 16 + c
            }
            return v
        }
        # median — insertion-sort median of a numeric awk array
        function median(arr, n,   i,j,t) {
            for (i = 2; i <= n; i++) { t = arr[i]; j = i - 1
                while (j >= 1 && arr[j] > t) { arr[j+1] = arr[j]; j-- }
                arr[j+1] = t }
            if (n % 2) return arr[int(n/2) + 1]
            return (arr[n/2] + arr[n/2 + 1]) / 2
        }
        $3 + 0 >= 50 && $2 + 0 > 0 {
            n++; sm[n] = $1 + 0; mx[n] = $2 + 0
            if ($4 ~ /^[0-9]+(\.[0-9]+)?$/) { tn++; temp[tn] = $4 + 0 }
            if ($5 ~ /^0[xX][0-9a-fA-F]+$/) {
                hn++; v = hexval($5)
                if (v >= 0 && int(v / 32) % 2 == 1) hot++
            }
        }
        END {
            if (n == 0) exit
            ms = median(sm, n); mm = median(mx, n)
            pct = (mm > 0) ? int(ms * 100 / mm) : 0
            share = (hn > 0) ? int(hot * 100 / hn) : ""
            plateau = (tn > 0) ? median(temp, tn) : ""
            printf "%d|%d|%d|%s|%s|%d\n", pct, ms, mm, share, plateau, n
        }' "$_log"
}

# __bench_standby_evidence — print present|absent|unknown for
# Kernel-Power 506/507 (Modern Standby enter/exit) in the last 6 h,
# the same host window autotune's evidence line reads.  The env seam
# LLM_BENCH_STANDBY_EVIDENCE pins it for tests; an unreadable host log
# is unknown, never absent — absence is a claim that needs evidence.
function __bench_standby_evidence() {
    case "${LLM_BENCH_STANDBY_EVIDENCE:-}" in
        present | absent | unknown) printf '%s\n' "$LLM_BENCH_STANDBY_EVIDENCE"; return 0 ;;
        *) ;;  # unset: read the host log below
    esac
    local _ps="${TAC_POWERSHELL_BIN:-}"
    if [[ -z "$_ps" && -x /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe ]]
    then
        _ps=/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe
    fi
    if [[ -z "$_ps" ]]
    then
        # swallow-ok: no powershell on PATH is the unknown answer
        _ps="$(command -v powershell.exe 2>/dev/null)" || _ps=""
    fi
    if [[ -z "$_ps" ]]
    then
        printf 'unknown\n'
        return 0
    fi
    local _q="\$e=@(Get-WinEvent -FilterHashtable @{LogName='System';"
    _q+=" ProviderName='Microsoft-Windows-Kernel-Power';"
    _q+=" StartTime=(Get-Date).AddHours(-6)} -EA SilentlyContinue"
    _q+=" | Where-Object {\$_.Id -eq 506 -or \$_.Id -eq 507});"
    _q+="Write-Output ('S0=' + \$e.Count)"
    local _out=""
    # swallow-ok: an unreadable host log is unknown, classified below
    _out="$(timeout -k 2 20 "$_ps" -NoProfile -NonInteractive -Command "$_q" 2>/dev/null)" || _out=""
    _out="${_out//[$'\r\n\t ']/}"
    if [[ "$_out" =~ ^S0=([0-9]+)$ ]]
    then
        if (( BASH_REMATCH[1] > 0 ))
        then
            printf 'present\n'
        else
            printf 'absent\n'
        fi
    else
        printf 'unknown\n'
    fi
}

# __bench_verdicts <clock-note> <quality> — the two verdicts, separate.
# Prints quality=<stands|fail|unjudged> perf=<ok|thermal-limited|VOID|unjudged>.
# Quality is judged on its own evidence: invalid/corrupt/fail is a
# quality fail whatever the clock did, and no perf verdict (thermal or
# standby) discards a quality verdict that stands.
function __bench_verdicts() {
    local _note="${1:-}" _quality="${2:-}" _q="" _p=""
    case "${_quality,,}" in
        pass | stands | ok) _q="stands" ;;
        fail | invalid | corrupt | corrupted) _q="fail" ;;
        *) _q="unjudged" ;;
    esac
    case "$_note" in
        VOID:*) _p="VOID" ;;
        thermal-limited:*) _p="thermal-limited" ;;
        "clock unjudged"*) _p="unjudged" ;;
        "") _p="ok" ;;
        *) _p="unjudged" ;;
    esac
    printf 'quality=%s perf=%s\n' "$_q" "$_p"
}

# __bench_clock_intermittent_boost <log> <floor> — echo
# "<loaded>|<total>|<peak_pct>|<boosted>" and return 0 when a row was
# predominantly CPU-bound (<10% of samples at util >= 50%) AND demonstrably
# boosted: at least TWO loaded samples reached >= <floor>% of max clock
# (a single spike is not evidence the card can hold the clock — measured
# 2026-12-30 row 4 Nemotron 120B ngl 88: 19/1029 = 1.8% loaded, 3 samples
# >= 60%, peak loaded 2190/3003 MHz = 72%).
function __bench_clock_intermittent_boost() {
    local _log="$1" _floor="$2" _out=""
    [[ -f "$_log" ]] || return 1
    _out=$(awk -F', *' -v fl="$_floor" '
        $2 + 0 > 0 {
            tot++
            if ($3 + 0 >= 50) {
                ld++
                pct = int(($1 * 100) / $2)
                if (pct > pk) pk = pct
                if (pct >= fl) hi++
            }
        }
        END {
            if (tot > 0 && ld > 0 && (ld * 100 / tot) < 10 && hi >= 2) {
                printf "%d|%d|%d|%d\n", ld, tot, pk, hi
            }
        }' "$_log")
    [[ -n "$_out" ]] || return 1
    printf '%s\n' "$_out"
    return 0
}

# __bench_clock_note <log> — set __BENCH_CLK_NOTE to the row's clock verdict.
# Empty = judged sane; 'thermal-limited: ...' = sustained SW thermal clamp
# (v25, perf labelled not comparable, row stands); 'VOID: ...' = standby or
# unexplained clamp; 'clock unjudged (n=...)' = too few loaded samples.
#
# A CLAMPED CARD IS NOT A MEASUREMENT (Wayne, 2026-12-02: "there is absolutely no point running
# bench when the pc is clamped ... i'd prefer" lifting it).  The level comes from the samples
# taken while THIS row ran, because an idle card reads 2431 of 3003 MHz even while the clamp
# holds 663-871 under load -- an idle probe cannot see the defect.  Below the floor the function
# sets the note the row carries and tries to lift the clamp; the caller stops the run.
#
# OUT-PARAM, NOT STDOUT (v185).  This used to echo the note, so the caller captured it with
# $(...) — and that subshell discarded __bench_row_attempt's __BENCH_ROW_RC with it.
function __bench_clock_note() {
    local _log="$1" _pct _floor _n=0 _min
    __BENCH_CLK_NOTE=""
    _pct=$(__bench_clock_level "$_log")
    _floor="${LLM_BENCH_CLOCK_FLOOR_PCT:-60}"
    [[ "$_floor" =~ ^[0-9]+$ ]] || _floor=60
    if [[ ! "$_pct" =~ ^[0-9]+$ ]]
    then
        _min="${LLM_BENCH_CLOCK_MIN_LOADED_SAMPLES:-10}"
        [[ "$_min" =~ ^[0-9]+$ ]] && (( _min >= 1 )) || _min=10
        if [[ -f "$_log" ]]
        then
            _n=$(awk -F', *' '$3 + 0 >= 50 && $2 + 0 > 0 { n++ } END { print n + 0 }' "$_log")
        fi
        # A SHORT ROW CAN STILL PROVE ITS CLOCK (2027-01-02).  Too few loaded samples used to
        # mean "unjudged", and on this 4 GB card that is the ordinary fast-row shape: the sampler
        # is 1 Hz and utilization is a one-second average, so a 7-13 s burn yields 0-9 samples at
        # util>=50.  Measured on XPS15-9520: rows 1 and 5 published 103.3 and 17.6 tps with
        # "clock unjudged (n=0)" and "(n=9)" — speed numbers no clamp verdict covered.  When every
        # readable sample sits on the SAME side of the floor the verdict is decidable without the
        # utilization bar, so take it; a window straddling the floor still says nothing.
        _pct=$(__bench_clock_level_unambiguous "$_log" "$_floor")
        if [[ ! "$_pct" =~ ^[0-9]+$ ]]
        then
            __BENCH_CLK_NOTE="clock unjudged (n=${_n} loaded sample(s) < ${_min})"
            return 0
        fi
        if (( _pct >= _floor ))
        then
            return 0
        fi
        # Below the floor on the short window: fall through to the same thermal/standby analysis
        # every other clamped row gets, rather than discarding the evidence as unjudged.
    fi
    if (( _pct >= _floor ))
    then
        return 0
    fi
    local _ib="" _ib_ld="" _ib_tot="" _ib_pk="" _ib_hi=""
    if _ib=$(__bench_clock_intermittent_boost "$_log" "$_floor")
    then
        IFS='|' read -r _ib_ld _ib_tot _ib_pk _ib_hi <<< "$_ib"
        __BENCH_CLK_NOTE="clock unjudged (intermittent GPU load: ${_ib_ld}/${_ib_tot}"
        __BENCH_CLK_NOTE+=" loaded, ${_ib_hi} samples >= ${_floor}% floor, peak ${_ib_pk}%)"
        return 0
    fi
    # BELOW THE FLOOR (v25): the floor stands; the LABEL is decided by
    # pre-registered criteria, not by lowering it.  Sustained SW thermal
    # (0x20 in >= LLM_BENCH_THERMAL_SHARE_PCT, default 50, of loaded
    # samples — autotune's thermal bound) with a temperature plateau
    # (median >= LLM_BENCH_THERMAL_PLATEAU_C, default 75) and NO
    # Kernel-Power 506/507 in the last 6 h is the card throttling
    # itself: thermal-limited, perf recorded and labelled not comparable
    # to unclamped, quality judged separately.  506/507 present without
    # sustained 0x20 is the Modern Standby clamp: VOID.  Both present is
    # ambiguous and stays VOID; an unknown standby reading cannot claim
    # absence, so it also stays VOID.  No thermal columns (old log)
    # cannot claim thermal either.
    local _stats="" _s_pct="" _med_sm="" _med_max="" _share="" _plateau="" _loaded=""
    _stats="$(__bench_clock_stats "$_log")"
    IFS='|' read -r _s_pct _med_sm _med_max _share _plateau _loaded <<< "$_stats"
    local _share_bound="${LLM_BENCH_THERMAL_SHARE_PCT:-50}"
    [[ "$_share_bound" =~ ^[0-9]+$ ]] || _share_bound=50
    local _plateau_bound="${LLM_BENCH_THERMAL_PLATEAU_C:-75}"
    [[ "$_plateau_bound" =~ ^[0-9]+(\.[0-9]+)?$ ]] || _plateau_bound=75
    local _standby=""
    _standby="$(__bench_standby_evidence)"
    local _sustained=0
    if [[ "$_share" =~ ^[0-9]+$ ]] && (( _share >= _share_bound )) \
        && [[ "$_plateau" =~ ^[0-9]+(\.[0-9]+)?$ ]] \
        && awk -v p="$_plateau" -v b="$_plateau_bound" 'BEGIN{exit !(p + 0 >= b + 0)}'
    then
        _sustained=1
    fi
    if (( _sustained == 1 )) && [[ "$_standby" == "absent" ]]
    then
        __BENCH_CLK_NOTE="thermal-limited: median clock ${_med_sm}/${_med_max}MHz"
        __BENCH_CLK_NOTE+=" (${_pct}%, floor ${_floor}%), SW thermal 0x20 in ${_share}%"
        __BENCH_CLK_NOTE+=" of loaded samples, temp plateau ${_plateau}C,"
        __BENCH_CLK_NOTE+=" no Kernel-Power 506/507 in last 6h;"
        __BENCH_CLK_NOTE+=" perf not comparable to unclamped, quality verdict stands separately"
        __tac_info "Bench" "[${__BENCH_CLK_NOTE}]" "$C_Warning"
        return 0
    fi
    local _why=""
    if [[ "$_standby" == "present" ]] && (( _sustained == 0 ))
    then
        _why="Kernel-Power 506/507 present in last 6h, no sustained SW thermal"
        _why+=" (share ${_share:-unreadable}%) — standby clamp"
    elif [[ "$_standby" == "present" ]]
    then
        _why="Kernel-Power 506/507 present AND sustained SW thermal — ambiguous, not solely thermal"
    elif [[ "$_standby" == "unknown" ]] && (( _sustained == 1 ))
    then
        _why="sustained SW thermal but Kernel-Power 506/507 unreadable — absence unproven"
    else
        _why="no sustained SW thermal evidence (share ${_share:-unreadable}%,"
        _why+=" plateau ${_plateau:-unreadable}C) — unexplained clamp"
    fi
    __tac_info "Bench" \
        "[card clamped at ${_pct}% of max clock (floor ${_floor}%) - the row is VOID: ${_why}]" "$C_Error"
    if __bench_unclamp
    then
        __tac_info "Bench" "[clock lock accepted - re-run the bench for real numbers]" "$C_Warning"
    else
        __tac_info "Bench" "[no clock control here: this driver refuses --lock AND --reset]" \
            "$C_Warning"
        # NAME THE CAUSE THE SAMPLES SHOW (2027-01-02).  This line used to say the clamp was the
        # host's power state unconditionally, and on XPS15-9520 that read the evidence backwards:
        # rows 2-4, 7-9 carried SW thermal 0x20 in 53-98% of loaded samples at a 76-77 C plateau,
        # and the run's own retry proved it (the re-burn at the same 735/2100 MHz made the
        # thermal bit appear).  Telling the operator to wake Windows while the card is throttling
        # itself sends them after the wrong cause and invites the very re-runs that heat it more.
        if [[ "$_share" =~ ^[0-9]+$ ]] && (( _share > 0 ))
        then
            __tac_info "Bench" "[the card is throttling itself: SW thermal 0x20 in ${_share}% of" \
                "loaded samples at a ${_plateau:-?}C plateau - a re-run heats it further, so fix" \
                "cooling or accept the thermal-limited figure]" "$C_Warning"
        else
            __tac_info "Bench" "[the clamp is the host's power state - it lifts on the Windows side]" \
                "$C_Warning"
        fi
    fi
    __BENCH_CLK_NOTE="VOID: card clamped at ${_pct}% of max clock (${_why});"
    __BENCH_CLK_NOTE+=" perf VOID, quality verdict stands separately"
}

# __bench_row_attempt <i> — one run of row <i> plus that attempt's clock verdict.
# SETS TWO GLOBALS: __BENCH_ROW_RC (the runner's rc; 0 means the row ran) and
# __BENCH_CLK_NOTE (empty = sane, thermal-limited, VOID, or unjudged).
# wait can re-run a row without duplicating the launch, the sampler and the cleanup.
#
# CALL IT AS A PLAIN STATEMENT — never in $(...).  It used to echo the note, so the caller
# captured it with a command substitution; that is a subshell, and __BENCH_ROW_RC was assigned
# inside it and thrown away (see v185: every measured row was filed "run failed (rc=)").
function __bench_row_attempt() {
    local _i="$1"
    local _clk_log="$bench_log_dir/.clock-${b_num[$_i]}.log"
    __BENCH_ROW_RC=0
    __BENCH_CLK_NOTE=""
    __bench_clock_start "$_clk_log"
    # The capability eval runs INSIDE the row runner (see __bench_run_single_model):
    # the runner's exit cleanup stops the server it launched, so an eval after
    # __bench_run_with_timeout returns would find the endpoint already gone —
    # measured 2026-12-09, the server was a reparented orphan the runner TERM'd
    # on exit.  The eval functions cross the process boundary as exported
    # definitions; the frame locals they need cross as env vars, and the b_*
    # row arrays are rebuilt inside the runner from the registry row.
    local _row_timeout="$bench_model_timeout"
    if __bench_eval_enabled
    then
        export __BENCH_EVAL_RUN_ID="${bench_run_id:-}"
        export __BENCH_EVAL_LOG_DIR="${bench_log_dir:-}"
        export __BENCH_EVAL_TSV="${_bench_eval_tsv:-}"
        # Exporting function definitions into the runner shell; a failure leaves the eval stage off.
        declare -fx __bench_eval_row __bench_eval_perf __bench_eval_outcomes \
            __bench_eval_contract __bench_eval_summary __bench_eval_server_alive \
            __bench_clock_level \
            2>/dev/null || true  # swallow-ok: best-effort eval function export
        # The eval phases self-bound, but the row runner must outlive all of
        # them: budget = model timeout + perf + outcomes + contract probes.
        local _evor="${LLM_BENCH_OUTCOMES_REPEAT:-1}"
        [[ "$_evor" =~ ^[0-9]+$ ]] && (( _evor >= 1 )) || _evor=1
        local _evp="${LLM_BENCH_EVAL_PERF_TIMEOUT:-3600}" \
              _evo="${LLM_BENCH_EVAL_OUTCOMES_TIMEOUT:-$(( 2400 * _evor ))}" \
              _evr="${LLM_BENCH_CONTRACT_REPEAT:-3}" \
              _evt="${LLM_BENCH_EVAL_REQUEST_TIMEOUT:-300}"
        [[ "$_evp" =~ ^[0-9]+$ ]] || _evp=3600
        [[ "$_evo" =~ ^[0-9]+$ ]] || _evo=$(( 2400 * _evor ))
        [[ "$_evr" =~ ^[0-9]+$ ]] || _evr=3
        [[ "$_evt" =~ ^[0-9]+$ ]] || _evt=300
        _row_timeout=$(( bench_model_timeout + _evp + _evo + _evr * _evt * 2 + 600 ))
    fi
    __BENCH_ROW_RC=0
    __BENCH_ROW_TIMEOUT="$_row_timeout"
    # >&2 keeps the row transcript OUT of this function's stdout: the caller
    # captures it as the clock note, and any runner output there reads as a
    # clamp — measured 2026-12-09, bench_20261209_001841.tsv filed the whole
    # burn transcript under notes and stamped the row VOID after the wait
    # budget.  stderr keeps the output live for the operator exactly as it
    # was before the capture existed.
    __bench_run_with_timeout "$_row_timeout" __bench_run_single_model "${b_file[$_i]}" >&2 \
        || __BENCH_ROW_RC=$?
    __bench_clock_stop
    if [[ "${__BENCH_TIMEOUT_LAST_PID:-}" =~ ^[0-9]+$ ]]
    then
        bench_cleanup_spawned_pids+=("$__BENCH_TIMEOUT_LAST_PID")
    fi
    __bench_clock_note "$_clk_log"
}

# __bench_rc_reason <rc> <i> — the sentence an attempt earned, printed and echoed.
function __bench_rc_reason() {
    # stdout is the payload (the caller captures it as bench_reason); the
    # operator-facing __tac_info lines go to stderr so they display live
    # instead of landing in the notes column.
    local _rc="$1" _i="$2" _t
    case "$_rc" in
        124) __tac_info "Bench" \
                 "[Timed out after ${__BENCH_ROW_TIMEOUT:-$bench_model_timeout}s for model #${b_num[$_i]}]" \
                 "$C_Error" >&2
             printf 'timed out after %ss\n' "${__BENCH_ROW_TIMEOUT:-$bench_model_timeout}" ;;
        2)   _t=$(__llm_health_timeout "${b_size[$_i]}" "${b_gpu[$_i]}" "${b_name[$_i]}")
             __tac_info "Bench" "[Model did not reach healthy state in ${_t}s]" "$C_Error" >&2
             printf 'never reached healthy in %ss\n' "$_t" ;;
        3)   __tac_info "Bench" "[Burn failed for model #${b_num[$_i]}]" "$C_Error" >&2
             printf 'burn failed\n' ;;
        0)   : ;;
        # An EMPTY rc is not a code that was lost quietly: it names itself, because
        # "(rc=)" in a row note reads as a code that was never set (v185).
        *)   __tac_info "Bench" "[Model run failed for model #${b_num[$_i]} (rc=${_rc:-unknown})]" "$C_Error" >&2
             printf 'run failed (rc=%s)\n' "${_rc:-unknown}" ;;
    esac
}

# __bench_unclamp — try to lift the Modern Standby clock clamp before a row is recorded.
# Setting the clock needs root; the narrow sudoers grant here covers clear_vram.sh only, so this
# attempts the lock, and reports rather than assumes. Returns 0 when the lock was accepted.
function __bench_unclamp() {
    # Absolute by necessity: `nvidia-smi` here is a symlink on ~/.npm-global/bin, which sudo's
    # secure_path does not carry -- `sudo nvidia-smi` answers "command not found" (2026-12-02).
    local _smi="${LLM_NVIDIA_SMI:-/usr/lib/wsl/lib/nvidia-smi}"
    local _helper="${LLM_GPU_CLOCK_LOCK:-/usr/local/sbin/gpu-clock-lock.sh}"
    local _max_sm _want
    # swallow-ok: an unreadable max clock means the clamp cannot be lifted here; the caller reports that
    _max_sm=$("$_smi" --query-gpu=clocks.max.sm --format=csv,noheader,nounits 2>/dev/null | head -1)
    [[ "$_max_sm" =~ ^[0-9]+$ ]] || return 1
    # 200 MHz under the device max: the clamp reads 663-942, and a lock at the exact max is the
    # one the driver is most likely to refuse under thermal load.
    _want=$(( _max_sm - 200 ))
    # A GRANT NAMES A FILE, NOT A COMMAND.  sudoers cannot usefully grant `nvidia-smi -lgc`
    # (PATH aside it needs a password), so the one root operation lives in bin/gpu-clock-lock.sh,
    # which install.sh grants by name and which bounds its own argument to the device's range.
    #
    # RESET FIRST, FORCE SECOND.  Measured 2026-12-02: this driver REFUSES `--lock-gpu-clocks` at
    # any value under WSL (1000 MHz and 2803 MHz both refused, with the card at 2236 by its own
    # DVFS), so a forced lock is the weaker attempt and reset is the one that can work.
    # swallow-ok: a refusal IS the answer when the sudoers entry is absent; the caller prints the grant
    if sudo -n "$_helper" --reset >/dev/null 2>&1
    then
        # Nothing of ours stands now — including a lock an earlier row of
        # this same bench forced, which this reset just cleared.
        __bench_clock_lock_applied=0
        __tac_info "Bench" "[clock lock cleared - the driver's own DVFS raises it under load]" "$C_Dim"
        return 0
    fi
    # swallow-ok: the forced lock is the fallback attempt; a driver that refuses both is reported below
    if sudo -n "$_helper" "$_want" >/dev/null 2>&1
    then
        # Recorded so __bench_cleanup --resets exactly this lock; an
        # unrecorded forced lock outlived the bench and pinned the
        # returning lane's clock.
        __bench_clock_lock_applied=1
        __tac_info "Bench" "[clock locked at ${_want} MHz to leave the standby clamp]" "$C_Dim"
        return 0
    fi
    return 1
}

# __bench_eval_row <i> — capability eval for bench row <i> while its server is up.
#
# The bench proves a row LOADS and how fast it decodes; this proves what it can
# DO.  Three measured axes run against the production server __model_use
# launched, using the repo's own tools (no new harness):
#   perf       tools/llm_benchmark.py       — TTFT/prefill/decode percentiles
#                                            over config/bench/workloads.jsonl
#   outcomes   tools/llm_outcome_cases.py   — the 13 held-out right-answer cases
#   contract   tools/llm_task_quality.py    — the same legal/agentic probes
#                                            autotune certifies against
# Artefacts land in $LLM_STATE_DIR/evals/<run>/ (per-run detail), evals/latest/
# (per-model latest), and $LLM_STATE_DIR/outcomes/ — the directory
# tools/llm_selection_report.py already reads.  A per-run evals TSV summarises
# every row.  Every phase is bounded by its own timeout and non-fatal: a failed
# phase is named in the TSV notes column and never aborts the sweep.
# The phases are separate functions (each well under the §18.3 100-line bar) and
# share this frame's locals through dynamic scope — _eval_root, _run_dir, _safe,
# _log, _py, _base, _url, _req_timeout, _served, _eval_notes and the b_* row arrays —
# the same convention the other __bench_* helpers above use.
function __bench_eval_row() {
    local _i="$1"
    __bench_eval_enabled || return 0
    local _num="${b_num[$_i]:-}" _name="${b_name[$_i]:-}" _file="${b_file[$_i]:-}"
    [[ -n "$_file" ]] || return 0

    local _eval_root="${LLM_STATE_DIR}/evals"
    local _run_dir="$_eval_root/${bench_run_id:-manual}"
    # swallow-ok: an unwritable artefact dir skips the stage; the bench row still stands
    if ! mkdir -p "$_run_dir" "$_eval_root/latest" "${LLM_STATE_DIR}/outcomes" 2>/dev/null
    then
        __tac_info "Bench" "[eval artefact dir unavailable — capability eval skipped]" "$C_Warning"
        return 0
    fi
    local _safe="${_file//[^A-Za-z0-9._-]/_}"
    local _log="${bench_log_dir}/eval-${_num}.log"
    local _py
    _py="$(__bench_eval_python)"
    local _base="http://127.0.0.1:${LLM_PORT}"
    local _url="$_base/v1/chat/completions"
    local _req_timeout="${LLM_BENCH_EVAL_REQUEST_TIMEOUT:-300}"
    [[ "$_req_timeout" =~ ^[0-9]+$ ]] || _req_timeout=300
    # `_eval_notes` must not share a name with the global `b_notes` ARRAY: ShellCheck reads the
    # family as one variable (SC2178/SC2128/SC2179) and at runtime `${_eval_notes:+$_eval_notes; }`
    # then counts only the array — the "perf verdict" lead-in vanished from the eval TSV
    # (" (profile skipped…", measured 2026-12-26 in eval_20261226_011054.tsv).  Distinct
    # name, plain string, shared with the phase helpers through dynamic scope as before.
    local _eval_notes=""
    # v184: __bench_run_single_model sets LLM_BENCH_SKIP_PERF when its own read
    # of the still-running clock sampler saw a clamp — name the skip in the TSV
    # so an absent perf profile is explained rather than looking like a failure.
    if [[ "${LLM_BENCH_SKIP_PERF:-0}" == "1" ]]
    then
        _eval_notes="${_eval_notes:+$_eval_notes; }perf verdict: clamped/thermal-limited"
        _eval_notes+=" (profile skipped, not comparable to unclamped);"
        _eval_notes+=" quality verdict: outcomes/contract judged separately"
    fi

    # The id the served endpoint reports is the identity the outcomes artefact
    # records, and the one llm_selection_report.py joins on (basename-normalised
    # there).  FAIL CLOSED (v23): an unanswered probe used to fall back to the
    # file name, which then passed the identity guard below by construction —
    # the one case the guard exists for (nothing, or something foreign, on the
    # port) was the case it could never catch.  Unverified identity skips the
    # eval and names itself; the bench row still stands.
    local _models=""
    # swallow-ok: an unanswered /v1/models is the named skip directly below
    _models=$(curl -fsS --max-time 10 "$_base/v1/models" 2>/dev/null) || _models=""
    local _served=""
    _served=$(jq -r '.data[0].id // empty' <<< "$_models" 2>>"$_log") || _served=""
    if [[ -z "$_served" ]]
    then
        _eval_notes="${_eval_notes:+$_eval_notes; }eval skipped: /v1/models unanswered"
        _eval_notes+=" (served identity unverified)"
        __tac_info "Bench" "[eval #${_num}: ${_eval_notes}]" "$C_Warning"
        return 0
    fi

    # IDENTITY GUARD (v187): the eval scores whatever answers
    # 127.0.0.1:$LLM_PORT, and the stage is on by default now — so a stale or
    # foreign listener must be NAMED, not scored.  The served id names this
    # row's file when it is the GGUF path/basename the launcher passed.  The
    # skip fires only when the endpoint POSITIVELY reports a different .gguf
    # — an alias-style id ("llama3", a display name) cannot prove a mismatch
    # and must not lock the stage out.
    local _served_base="${_served##*/}" _file_base="${_file##*/}"
    if [[ "$_served_base" == *.gguf && "$_served_base" != "$_file_base" \
        && "$_served" != *"$_file_base"* ]]
    then
        _eval_notes="${_eval_notes:+$_eval_notes; }served-model mismatch"
        _eval_notes+=" ('${_served}' vs '${_file##*/}') — eval skipped"
        __tac_info "Bench" "[eval #${_num}: ${_eval_notes}]" "$C_Warning"
        return 0
    fi

    __bench_eval_perf "$_i"
    if __bench_eval_server_alive "$_base"
    then
        __bench_eval_outcomes "$_i"
        if __bench_eval_server_alive "$_base"
        then
            __bench_eval_contract "$_i"
        else
            _eval_notes="${_eval_notes:+$_eval_notes; }server died mid-eval (contract skipped)"
        fi
    else
        _eval_notes="${_eval_notes:+$_eval_notes; }server died mid-eval (outcomes/contract skipped)"
    fi
    __bench_eval_summary

    (( ${#_eval_notes} > 0 )) && __tac_info "Bench" "[eval #${_num}: ${_eval_notes}]" "$C_Warning"
    return 0
}

# __bench_eval_server_alive <base-url> — true when the bench endpoint still
# answers /models between eval phases (prevents grinding through 13+
# Connection-refused probes after a mid-eval server crash, 2027-01-01 row 2).
function __bench_eval_server_alive() {
    local _u="${1:-}"
    [[ -n "$_u" ]] || return 1
    # swallow-ok: non-zero curl exit is the server-died signal checked by caller
    curl -fsS --max-time 5 "$_u/models" >/dev/null 2>&1
}

# __bench_eval_perf <i> — phase 1: throughput profile through tools/llm_benchmark.py.
# Non-fatal: a failed run is named in the notes and the sweep continues.
function __bench_eval_perf() {
    local _i="$1"
    local _wl_file="${TACTICAL_REPO_ROOT}/config/bench/workloads.jsonl"
    [[ "${LLM_BENCH_SKIP_PERF:-0}" != "1" && -f "$_wl_file" ]] || return 0
    local _ctx="${b_ctx[$_i]:-}"
    [[ "$_ctx" =~ ^[0-9]+$ && "$_ctx" -gt 0 ]] || _ctx=4096
    local _rtv="${LLAMA_BUILD_VERSION:-unknown}"
    [[ -n "$_rtv" && "$_rtv" != "unknown" ]] || _rtv="llama.cpp"
    local _rbuild=""
    # swallow-ok: an unreadable build identity records "unknown", a value the artefact accepts
    _rbuild=$(__bench_build_identity 2>/dev/null | cut -f3) || _rbuild=""
    [[ -n "$_rbuild" ]] || _rbuild="unknown"
    local _perf_timeout="${LLM_BENCH_EVAL_PERF_TIMEOUT:-3600}"
    [[ "$_perf_timeout" =~ ^[0-9]+$ ]] || _perf_timeout=3600
    local _perf_json="$_run_dir/${_safe}.perf.json"
    local _perf_rc=0
    __bench_run_with_timeout "$_perf_timeout" \
        env PYTHONPATH="$TACTICAL_REPO_ROOT" "$_py" \
        "$TACTICAL_REPO_ROOT/tools/llm_benchmark.py" run \
        --endpoint "$_base" \
        --workloads "$_wl_file" \
        --output "$_perf_json" --force \
        --model-id "$_served" \
        --model-file "$LLAMA_MODEL_DIR/${b_file[$_i]}" \
        --quantization "${b_quant[$_i]:-unknown}" \
        --runtime-version "$_rtv" \
        --runtime-build "$_rbuild" \
        --context-size "$_ctx" \
        --gpu-index 0 \
        --max-tokens "${LLM_BENCH_EVAL_MAX_TOKENS:-256}" \
        --repetitions "${LLM_BENCH_EVAL_REPETITIONS:-3}" \
        --warmups "${LLM_BENCH_EVAL_WARMUPS:-1}" \
        --concurrency 1 \
        --timeout "$_req_timeout" >>"$_log" 2>&1 || _perf_rc=$?
    if [[ "$_perf_rc" -eq 0 && -f "$_perf_json" ]]
    then
        # swallow-ok: the per-run copy is the artefact of record; latest/ is a convenience
        cp "$_perf_json" "$_eval_root/latest/${_safe}.perf.json" 2>/dev/null || true
    else
        _eval_notes="${_eval_notes:+$_eval_notes; }perf failed (rc=${_perf_rc})"
    fi
    return 0
}

# __bench_eval_outcomes <i> — phase 2: held-out right-answer cases.
function __bench_eval_outcomes() {
    [[ "${LLM_BENCH_SKIP_OUTCOMES:-0}" != "1" ]] || return 0
    local _out_json="$_run_dir/${_safe}.outcomes.json"
    local _out_repeat="${LLM_BENCH_OUTCOMES_REPEAT:-1}"
    [[ "$_out_repeat" =~ ^[0-9]+$ ]] && (( _out_repeat >= 1 )) || _out_repeat=1
    local _out_timeout="${LLM_BENCH_EVAL_OUTCOMES_TIMEOUT:-$(( 2400 * _out_repeat ))}"
    [[ "$_out_timeout" =~ ^[0-9]+$ ]] || _out_timeout=$(( 2400 * _out_repeat ))
    local _out_max_tokens="${LLM_BENCH_OUTCOMES_MAX_TOKENS:-4096}"
    [[ "$_out_max_tokens" =~ ^[0-9]+$ ]] && (( _out_max_tokens >= 1 )) || _out_max_tokens=4096
    local _out_rc=0
    __bench_run_with_timeout "$_out_timeout" \
        env PYTHONPATH="$TACTICAL_REPO_ROOT" "$_py" \
        "$TACTICAL_REPO_ROOT/tools/llm_outcome_cases.py" --run \
        --base-url "$_base/v1" \
        --model "$_served" \
        --repeat "$_out_repeat" \
        --max-tokens "$_out_max_tokens" \
        --write "$_out_json" \
        --json \
        --timeout "$_req_timeout" >>"$_log" 2>&1 || _out_rc=$?
    # Gate latest/ on rc 0 or 1 (complete run): llm_outcome_cases exits 0
    # only on 100% accuracy and 1 on any complete run below 100%, while >=2
    # or 124 marks a crash, usage error, or timeout.  Matches _checker_rc <= 1
    # in __bench_eval_contract; the per-run file stays either way.
    if (( _out_rc <= 1 )) && [[ -s "$_out_json" ]]
    then
        # swallow-ok: the per-run artefact is the record; latest/ is a convenience copy
        cp "$_out_json" "$_eval_root/latest/${_safe}.outcomes.json" 2>/dev/null || true
        # swallow-ok: the outcomes/ copy feeds llm_selection_report.py; the per-run artefact is already saved
        cp "$_out_json" "${LLM_STATE_DIR}/outcomes/${_safe}.json" 2>/dev/null || true
    else
        _eval_notes="${_eval_notes:+$_eval_notes; }outcomes failed (rc=${_out_rc}); latest/ not updated"
    fi
    return 0
}

# __bench_eval_contract <i> — phase 3: llm_task_quality.py on the autotune probes.
function __bench_eval_contract() {
    [[ "${LLM_BENCH_SKIP_CONTRACT:-0}" != "1" ]] || return 0
    # prompt-sets.sh is a standalone library, not an interactive module — load it
    # on demand through the shared helper, same guard as __model_register_trained.
    if ! type -t __prompt_set_revision >/dev/null
    then
        # swallow-ok: a missing prompt-sets degrades the contract phase to a note, not a failed bench
        __tac_source_submodules "$TACTICAL_REPO_ROOT/scripts" "llm-model" prompt-sets || true
    fi
    local _repeat="${LLM_BENCH_CONTRACT_REPEAT:-3}"
    [[ "$_repeat" =~ ^[0-9]+$ ]] || _repeat=3
    (( _repeat < 1 )) && _repeat=1
    # 4096, not 1024: the legal/agentic probes are long enough that a thinking model
    # spends the whole 1024-token budget inside its reasoning and returns
    # `content: ""` with `finish_reason: "length"` — measured 2026-12-28, five of
    # nineteen rows scored contract 0/6 purely that way.  The checker now codes that
    # `truncated` rather than `empty`, and this budget lets the trace end and an
    # answer still be emitted.
    local _con_mt="${LLM_BENCH_CONTRACT_MAX_TOKENS:-4096}"
    [[ "$_con_mt" =~ ^[0-9]+$ ]] && (( _con_mt >= 1 )) || _con_mt=4096
    local _payload_filter='{messages:[{role:"user",content:$p}],max_tokens:$mt,temperature:0}'
    local _work _probe _payload _resp _resp_file _checker_out _got=0 _checker_rc=0 _con_bad=0
    local -a _con_files=()
    for _work in legal agentic
    do
        case "$_work" in
            legal)   _probe="${PROMPTS_LEGAL[1]:-}" ;;
            agentic) _probe="${PROMPTS_AGENTIC[0]:-}" ;;
            *) : ;;
        esac
        [[ -n "$_probe" ]] || continue
        _resp_file="$_run_dir/${_safe}.contract.${_work}.responses.jsonl"
        # swallow-ok: an unwritable responses file skips this workload; _got stays 0 and the note says so
        : > "$_resp_file" 2>/dev/null || continue
        _got=0
        local _rep
        for (( _rep=0; _rep < _repeat; _rep++ ))
        do
            # swallow-ok: a payload that cannot be built skips this rep; _got reports the real count
            _payload=$(jq -nc --arg p "$_probe" --argjson mt "$_con_mt" "$_payload_filter" 2>/dev/null) || _payload=""
            [[ -n "$_payload" ]] || break
            local -a _curl=(curl -fsS --max-time "$_req_timeout" -H "Content-Type: application/json")
            _curl+=(-d "$_payload" "$_url")
            # swallow-ok: a failed probe request is simply not counted; _got reports the real sample size
            _resp=$("${_curl[@]}" 2>/dev/null) || _resp=""
            [[ -n "$_resp" ]] || continue
            # swallow-ok: an unwritable responses file loses this sample; _got still reports requests made
            printf '%s\n' "$_resp" >> "$_resp_file" 2>/dev/null || true
            _got=$(( _got + 1 ))
        done
        if (( _got > 0 ))
        then
            _checker_out="$_run_dir/${_safe}.contract.${_work}.json"
            local -a _tk=("$_py" "$TACTICAL_REPO_ROOT/tools/llm_task_quality.py"
                --workload "$_work" --repeat "$_got" --json)
            # The checker's rc IS the verdict (0 pass / 1 fail); anything
            # else is a broken checker, and its output is not a verdict.
            _checker_rc=0
            "${_tk[@]}" < "$_resp_file" > "$_checker_out" 2>>"$_log" || _checker_rc=$?
            (( _checker_rc <= 1 )) || _con_bad=1
            _con_files+=("$_checker_out")
        else
            _eval_notes="${_eval_notes:+$_eval_notes; }contract-${_work}: no responses"
        fi
    done
    if (( ${#_con_files[@]} == 0 ))
    then
        _eval_notes="${_eval_notes:+$_eval_notes; }contract produced no verdicts"
        return 0
    fi
    local _con_json="$_run_dir/${_safe}.contract.json" _merge_rc=0
    "$_py" - "$_run_dir" "$_safe" "$_served" "${_con_files[@]}" <<'PYEOF' > "$_con_json" 2>>"$_log"
import json, os, sys
d, safe, model = sys.argv[1], sys.argv[2], sys.argv[3]
out = {"model": model, "policy": "strict"}
bad = False
for path in sys.argv[4:]:
    workload = os.path.basename(path).rsplit(".", 2)[-2]
    try:
        with open(path, encoding="utf-8") as handle:
            out[workload] = json.load(handle)
    except Exception as exc:  # a missing verdict is recorded, and gates latest/
        out[workload] = {"error": str(exc)}
        bad = True
print(json.dumps(out))
sys.exit(1 if bad else 0)
PYEOF
    _merge_rc=$?
    # Gate latest/ on a COMPLETE contract (v23): both workloads judged, no
    # broken checker, merge rc 0.  A partial artefact stays per-run only,
    # instead of overwriting the last complete verdict in latest/.
    if [[ "$_merge_rc" -eq 0 && "$_con_bad" -eq 0 && ${#_con_files[@]} -eq 2 \
        && -s "$_con_json" ]]
    then
        # swallow-ok: latest/ is a convenience copy; the per-run artefact is the record
        cp "$_con_json" "$_eval_root/latest/${_safe}.contract.json" 2>/dev/null || true
    else
        _eval_notes="${_eval_notes:+$_eval_notes; }contract partial"
        _eval_notes+=" (${#_con_files[@]}/2 workloads, merge rc=${_merge_rc}); latest/ not updated"
    fi
    return 0
}

# __bench_eval_summary — append one TSV row for the row just evaluated.
function __bench_eval_summary() {
    [[ -n "${_bench_eval_tsv:-}" ]] || return 0
    local _eval_fields=""
    # swallow-ok: the summariser is best-effort — a missing artefact yields dashes, stderr stays out
    _eval_fields=$("$_py" - "$_run_dir" "$_safe" <<'PYEOF' 2>/dev/null
import json, os, sys
d, safe = sys.argv[1], sys.argv[2]
def load(name):
    try:
        with open(os.path.join(d, name), encoding="utf-8") as handle:
            return json.load(handle)
    except Exception:
        return None
out = load(f"{safe}.outcomes.json") or {}
summ = out.get("summary") or {}
counts = summ.get("counts") or {}
acc = summ.get("accuracy")
acc_s = f"{acc:.3f}" if isinstance(acc, (int, float)) else "-"
# UNSCORED, not 0.000: a row whose every answer failed the CONTRACT was never
# graded, and printing 0.000 read it as a quality verdict — measured 2026-12-31,
# Vicuna 7B v1.5 (acc 0.000, invalid 12 of 12) was reported as a bad model when
# the run had scored nothing.
_inv = counts.get("invalid")
_tot = sum(v for v in (counts.get("correct"), counts.get("incorrect"),
                       counts.get("abstain"), _inv) if isinstance(v, int))
if isinstance(_inv, int) and _tot and _inv >= _tot:
    acc_s = "UNSCORED"
con = load(f"{safe}.contract.json") or {}
def cfield(workload):
    v = con.get(workload) or {}
    p, n = v.get("passed"), v.get("probes")
    return f"{p}/{n}" if isinstance(p, int) and isinstance(n, int) and n else "-"
perf = load(f"{safe}.perf.json") or {}
dec, ttft = [], []
for w in perf.get("workloads") or []:
    s = w.get("summary") or {}
    dv = (s.get("decode_tokens_per_second") or {}).get("median")
    tv = (s.get("ttft_ms") or {}).get("p90")
    if isinstance(dv, (int, float)):
        dec.append(dv)
    if isinstance(tv, (int, float)):
        ttft.append(tv)
dec_s = f"{sorted(dec)[len(dec) // 2]:.2f}" if dec else "n/a(no-decode)"
# A bare "-" hid WHY: every Glimmer row reported no first token while its decode
# figure was present, which is a streamed-response shape, not a missing sample
# (measured 2026-12-31, all three Muse-Glimmer rows).
ttft_s = f"{max(ttft):.0f}" if ttft else ("n/a(no-first-token)" if dec else "-")
print("\t".join([
    acc_s, str(counts.get("correct", "-")), str(counts.get("incorrect", "-")),
    str(counts.get("abstain", "-")), str(counts.get("invalid", "-")),
    cfield("legal"), cfield("agentic"), dec_s, ttft_s,
]))
PYEOF
)
    [[ -n "$_eval_fields" ]] || _eval_fields=$'\t\t\t\t\t\t\t\t'
    local _eval_line
    printf -v _eval_line '%s\t%s\t%s\t%s\t%s' "$_num" "$_name" "$_file" "$_eval_fields" "$_eval_notes"
    # swallow-ok: the TSV is the run's summary; a failed append loses a line, not the artefacts
    printf '%s\n' "$_eval_line" >> "$_bench_eval_tsv" 2>/dev/null || true
    return 0
}

    # NOTE: the __bench_* helpers below are deliberately global.  Bash has no
    # function-local functions, so defining them here registers them for the
    # whole shell; that is required because they are invoked from EXIT/INT/TERM
    # traps and exported into the timeout wrapper's child shell.  They resolve
    # this function's locals through dynamic scope while it is on the stack.
    # shellcheck disable=SC2329  # false positive: passed by name to
    # __bench_run_with_timeout, which runs it in a child shell, so there is no
    # direct call site. Shellcheck 0.9.0 raised the same false positive as SC2317.
    __bench_run_single_model() {
        export __BENCH_MODE=1
        # The bench loop hands over the model FILE name — the identity that survives the
        # wait between selection and this run; __model_use takes a row number, so resolve
        # it HERE rather than carrying a selection-time number across the boundary.
        local bench_ref="$1" bench_num=""
        if [[ "$bench_ref" =~ ^[0-9]+$ ]]
        then
            bench_num="$bench_ref"
        else
            # swallow-ok: missing file leaves bench_num empty, handled cleanly on the next line
            bench_num=$(__llm_registry_row_for_file "$bench_ref" 2>/dev/null || true)
        fi
        if [[ -z "$bench_num" ]]
        then
            __tac_info "Bench" "[Model not in the registry any more: $bench_ref]" "$C_Error"
            return 2  # 2 = model missing from registry
        fi
        if ! __model_use "$bench_num"
        then
            return 2  # 2 = model failed to load/start
        fi
        # --eval-only (v187): __model_use already waited for /health, and the
        # row's result is the capability eval — the burn is a TPS measurement
        # this mode deliberately does not take.
        local _row_eval_only=0
        case "${LLM_BENCH_EVAL_ONLY:-0}" in
            1|true|yes|on) _row_eval_only=1 ;;
            *) : ;;
        esac
        if (( _row_eval_only == 0 )) && ! burn
        then
            return 3  # 3 = burn throughput probe failed
        fi
        # Capability eval while THIS server is up — deliberately inside the row
        # runner: the runner's exit cleanup stops the server it launched, so an
        # eval after __bench_run_with_timeout returns finds the endpoint already
        # gone (measured 2026-12-09).  The b_* arrays and the frame locals the
        # eval phases read are rebuilt here; they resolve through dynamic scope
        # exactly as they did in the parent frame.  A failed eval never changes
        # the row's verdict — every phase bounds itself and lands in notes.
        if __bench_eval_enabled
        then
            local _erow
            # swallow-ok: an unreadable registry row skips the eval; the bench row already stands
            _erow=$(awk -F'|' -v n="$bench_num" '$1==n {print; exit}' "$LLM_REGISTRY" 2>/dev/null) || _erow=""
            if [[ -n "$_erow" ]]
            then
                local _f_num _f_name _f_file _f_size _f_q _f_arch _f_gpu _f_ggufctx _f_ctx _f_rest
                IFS='|' read -r _f_num _f_name _f_file _f_size _f_q _f_arch \
                    _f_gpu _f_ggufctx _f_ctx _f_rest <<< "$_erow"
                local -a b_num=("$_f_num") b_name=("$_f_name") b_file=("$_f_file") \
                    b_ctx=("$_f_ctx") b_quant=("${_f_q%%/*}")
                local bench_run_id="${__BENCH_EVAL_RUN_ID:-manual}"
                local bench_log_dir="${__BENCH_EVAL_LOG_DIR:-${LLM_STATE_DIR:-/tmp}/evals}"
                local _bench_eval_tsv="${__BENCH_EVAL_TSV:-}"
                # The row's VOID verdict only exists AFTER this runner exits, so
                # a clamped card is invisible to the parent-side gate.  The clock
                # sampler is still writing .clock-<num>.log while eval runs —
                # read it here: correctness and contract are clock-independent
                # and still worth recording, but a perf profile taken under a
                # clamp would land depressed TPS in evals/latest/ and could
                # clobber a good prior measurement.  Empty/unreadable reads as
                # sane, mirroring __bench_clock_note.
                local _clk_pct _clk_floor="${LLM_BENCH_CLOCK_FLOOR_PCT:-60}"
                [[ "$_clk_floor" =~ ^[0-9]+$ ]] || _clk_floor=60
                # swallow-ok: an unreadable clock log reads as sane — the same default __bench_clock_note takes
                _clk_pct=$(__bench_clock_level "${bench_log_dir}/.clock-${bench_num}.log" 2>/dev/null) || _clk_pct=""
                if [[ "$_clk_pct" =~ ^[0-9]+$ ]] && (( _clk_pct < _clk_floor ))
                then
                    local LLM_BENCH_SKIP_PERF=1
                    __tac_info "Bench" \
                        "[eval #${bench_num}: card clamped/thermal-limited at ${_clk_pct}% of max clock" \
                        "— perf verdict skipped (not comparable), quality verdict (outcomes/contract) still judged]" \
                        "$C_Warning"
                fi
                # swallow-ok: eval is best-effort by contract; each phase bounds itself
                __bench_eval_row 0 || true
            fi
        fi
        return 0
    }
    __tac_header "MODEL BENCHMARK" "open"
    if (( _bench_watchdog_was_active )) || (( ${#_TAC_CLEANROOM_WATCHDOGS_STOPPED[@]} > 0 ))
    then
        __tac_info "Watchdog" "Suspended for bench (will restore)" "$C_Dim"
    fi
    if (( _bench_cleanroom_entered == 1 ))
    then
        local _runners_total=$(( ${#_TAC_CLEANROOM_RUNNERS_STOPPED[@]} + ${#_TAC_CLEANROOM_RUNNERS_HELD[@]} ))
        local _cr_summary="Isolated"
        _cr_summary+=" (${#_TAC_CLEANROOM_TENANTS_STOPPED[@]} tenant,"
        _cr_summary+=" ${_runners_total} runner,"
        _cr_summary+=" ${#_TAC_CLEANROOM_WATCHDOGS_STOPPED[@]} watchdog held)"
        __tac_info "Clean-Room" "$_cr_summary" "$C_Success"
    fi
    if (( ${#bench_selectors[@]} > 0 ))
    then
        local _sel_str="${bench_selectors[*]}"
        if (( ${#_sel_str} > 28 ))
        then
            _sel_str="${_sel_str:0:25}..."
        fi
        __tac_info "Models" "${#b_num[@]} selected (${_sel_str})" "$C_Text"
    else
        local _queued_msg="${#b_num[@]} queued — [n/N] is a POSITION; the table's # is the REGISTRY row"
        __tac_info "Models" "$_queued_msg" "$C_Text"
    fi
    # The two settings a reader cannot otherwise infer from the numbers (2026-12-31).
    if __bench_eval_enabled
    then
        __tac_info "Capability Eval" "ON (speed AND rating; --no-eval for speed only)" "$C_Text"
    else
        __tac_info "Capability Eval" "OFF (speed only)" "$C_Warning"
    fi
    # The run's own justification: a figure is citable only from a quiet box.
    local _gate_ci=0 _gate_heavy
    # swallow-ok: a failed probe reports the pessimistic reading, which is the safe one to print
    pgrep -f '[R]unner\.Worker' >/dev/null 2>&1 && _gate_ci=1
    # The bench ALREADY holds the measure lock by the time this banner prints, so asking
    # `heavy-job --status` reports OUR OWN hold as `busy` — measured 2026-12-31, the first
    # version printed "heavy=busy" on a box the launcher had just found free.  The holder
    # record names who holds it; the run's own pid is not a competing holder.
    local _gate_holder=""
    # swallow-ok: an unreadable holder record leaves an empty name, which prints as "unknown"
    _gate_holder=$(heavy-job --class measure --status 2>/dev/null \
        | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2) || _gate_holder=""
    if [[ -n "$_gate_holder" && "$_gate_holder" == "$$" ]]
    then
        _gate_heavy="free(claimed by this run)"
    elif [[ -n "$_gate_holder" ]]
    then
        _gate_heavy="held by pid $_gate_holder"
    else
        _gate_heavy="free"
    fi
    local _gate_lane="up"
    # swallow-ok: an unreadable unit list leaves "up", the reading that claims least
    systemctl --user list-units 'llama-*' --no-pager 2>/dev/null | grep -q ' active ' || _gate_lane="stopped"
    __tac_info "Launch Gate" "heavy=$_gate_heavy ci_workers=$_gate_ci lane_tenants=$_gate_lane" "$C_Text"
    local _excl
    for _excl in "${b_excluded[@]}"
    do
        __tac_info "Excluded" "$_excl" "$C_Dim"
    done
    # swallow-ok: a wake signal to a helper that may already have exited
    wake 2>/dev/null || true
    __llm_bench_perf_prep
    printf '\n'

    local __BENCH_MODE=1
    local i
    for i in "${!b_num[@]}"
    do
        if (( __bench_signal_rc != 0 ))
        then
            __tac_info "Bench" \
                "[stopping: signal received (rc=${__bench_signal_rc}) — no further rows]" "$C_Error"
            _bench_halted=1
            _bench_halt_rc="$__bench_signal_rc"
            break
        fi
        local _prog_total="${#b_num[@]}"
        local _prog_num="$(( i+1 ))"
        printf "\n\n%s── [%s/%s] row %s: %s (%s) ──%s\n" "$C_Highlight" "$_prog_num" "$_prog_total" "${b_num[$i]}" "${b_name[$i]}" "${b_size[$i]}" "$C_Reset"

        # Full VRAM cleanup BEFORE checking VRAM state
        # The VRAM clear is best-effort; the free-VRAM reading taken immediately after is what the run reports.
        __bench_clear_vram

        local _bench_safe_overrides=0
        local _bench_min_free_vram_mb="${LLM_BENCH_MIN_FREE_VRAM_MB:-1200}"
        local _bench_free_vram_mb=0
        local _bench_smi
        # swallow-ok: missing smi leaves _bench_smi empty and falls through cleanly to 0
        _bench_smi=$(__resolve_smi 2>/dev/null || true)
        if [[ -n "$_bench_smi" ]]
        then
            # swallow-ok: unreadable memory.free defaults to 0 via numeric check below
            _bench_free_vram_mb=$("$_bench_smi" --query-gpu=memory.free --format=csv,noheader,nounits 2>/dev/null | head -1 | tr -d ' ')
        fi
        [[ "$_bench_min_free_vram_mb" =~ ^[0-9]+$ ]] || _bench_min_free_vram_mb=256
        [[ "$_bench_free_vram_mb" =~ ^[0-9]+$ ]] || _bench_free_vram_mb=0
        if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]]
        then
            local _bench_host_avail_mb _bench_host_free_mb="" _bench_keep_mb="${LLAMA_FIT_KEEP_RESERVE_MB:-12288}"
            # swallow-ok: an unreadable /proc/meminfo leaves _bench_host_avail_mb empty and keeps the card figure
            _bench_host_avail_mb=$(awk '/^MemAvailable:/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || true)
            # swallow-ok: an unreadable /proc/meminfo leaves the MemFree figure empty and the line unadorned
            _bench_host_free_mb=$(awk '/^MemFree:/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || true)
            [[ "$_bench_keep_mb" =~ ^[0-9]+$ ]] || _bench_keep_mb=12288
            if [[ "$_bench_host_avail_mb" =~ ^[0-9]+$ ]] && (( _bench_host_avail_mb > _bench_keep_mb ))
            then
                local _bench_eff_mb=$(( _bench_host_avail_mb - _bench_keep_mb ))
                (( _bench_eff_mb > _bench_free_vram_mb )) && _bench_free_vram_mb=$_bench_eff_mb
            fi
        fi

        # Compact VRAM line
        if [[ "$_bench_free_vram_mb" =~ ^[0-9]+$ ]] && (( _bench_free_vram_mb > 0 )); then
            if [[ "${_bench_host_free_mb:-}" =~ ^[0-9]+$ ]]; then
                printf "VRAM %s MiB VRAM free (MemFree %s MiB)\n" \
                    "$_bench_free_vram_mb" "$_bench_host_free_mb"
            else
                printf "VRAM %s MiB VRAM free\n" "$_bench_free_vram_mb"
            fi
        fi

        if (( _bench_free_vram_mb > 0 && _bench_free_vram_mb < _bench_min_free_vram_mb ))
        then
            export LLAMA_GPU_LAYERS=0
            export LLAMA_BATCH_SIZE=512
            export LLAMA_UBATCH_SIZE=128
            export LLAMA_PARALLEL_SLOTS=1
            _bench_safe_overrides=1
            __tac_info "  VRAM" "low (${_bench_free_vram_mb} MiB) — safe overrides: ngl=0" "$C_Warning"
        fi

        local _bench_quant_rating="unknown"
        _bench_quant_rating=$(__llm_quant_rating "${b_file[$i]}")

        # Auto-autotune only if this model/backend has never been autotuned.  Keyed by FILE
        # (b_file[$i]): the row number is resolved from it inside, so a rescan during a
        # bench run cannot make this read another model's status.
        # --eval-only skips this entirely: capability does not need a certified
        # speed config, and an untuned row launches at its recorded ctx (the
        # AUTOTUNE-002 refusal still applies when the row carries none).
        if (( _bench_eval_only == 0 )) && ! __llm_autotune_done_for_model "${b_file[$i]}" "$bench_backend"
        then
            if [[ "$_bench_quant_rating" == "discouraged" && "${LLM_ALLOW_AUTOTUNE_DISCOURAGED:-0}" != "1" ]]
            then
                __tac_info "Bench" "[Skipping autotune for discouraged quant on model #${b_num[$i]} (set LLM_ALLOW_AUTOTUNE_DISCOURAGED=1 to override)]" "$C_Warning"
            else
                # If safe overrides are active (low VRAM), temporarily lift them for
                # autotune so the binary search finds the GPU-stable values, not
                # CPU-gated ones. Restore safe overrides after autotune for the
                # benchmark run itself.
                if (( _bench_safe_overrides == 1 ))
                then
                    unset LLAMA_GPU_LAYERS TAC_CTX_SIZE LLAMA_BATCH_SIZE LLAMA_UBATCH_SIZE LLAMA_PARALLEL_SLOTS
                fi
                __tac_info "  Autotune" "model #${b_num[$i]} (${bench_autotune_mode})..." "$C_Dim"
                export LLM_AUTOTUNE_RESTORE_PREV=0
                export LLM_AUTOTUNE_SKIP_LOCK=1


                local _autotune_rc=0
                local _autotune_result="${bench_log_dir}/autotune-${b_num[$i]}.result"
                # Single autotuner policy: bench and interactive flows both
                # use the standalone autotune script (no --fit bug, verified).
                # DEF-024: the result file is how the failure gets a REASON — the
                # autotuner writes it on every exit path, including a pre-flight refusal.
                # HARNESS INTEGRITY: bash reads this script incrementally BY BYTE OFFSET,
                # and the bench runs the shared tree's copy, so a peer lane's in-place
                # edit shifts every later line under the running interpreter.  Measured
                # 2026-12-08 16:41-17:00: v190 inserted 9 lines at line 3 while this run
                # was at ~line 4800; bash then re-read valid source at the wrong offsets,
                # executed a fragment ("ho: command not found") and hit an unmatched `fi`
                # — and the failure was filed against the model as "unclassified".
                # Hash before and after: if the file moved, the verdict is about the
                # tree, not the model, and must not reach the row as a model failure.
                local _at_script _at_sha_before _at_sha_after _harness_changed=0
                _at_script=$(__autotune_script_path)
                # swallow-ok: an unreadable script hashes empty, and the check below skips rather than assumes
                _at_sha_before=$(sha256sum "$_at_script" 2>/dev/null | awk '{print $1}')
                LLM_AUTOTUNE_RESULT_FILE="$_autotune_result" \
                    bash "$_at_script" "${b_file[$i]}" 2>&1 || _autotune_rc=$?
                # swallow-ok: as above, an empty after-hash cannot prove a change
                _at_sha_after=$(sha256sum "$_at_script" 2>/dev/null | awk '{print $1}')
                if [[ -n "$_at_sha_before" && "$_at_sha_before" != "$_at_sha_after" ]]
                then
                    _harness_changed=1
                    # 4, not 3: 3 is the batch's "adapter degraded, restart WSL" code.
                    (( _autotune_rc == 0 )) && _autotune_rc=4
                fi
                if (( _autotune_rc != 0 ))
                then
                    # Clear any lifted/safe overrides before skipping this model so
                    # later iterations do not inherit a failed model's bench state.
                    unset LLAMA_GPU_LAYERS TAC_CTX_SIZE LLAMA_BATCH_SIZE LLAMA_UBATCH_SIZE LLAMA_PARALLEL_SLOTS
                    unset LLM_AUTOTUNE_RESTORE_PREV
                    unset LLM_AUTOTUNE_SKIP_LOCK
                    local _autotune_why=""
                    # swallow-ok: the helper's non-zero return means "no result file", which its own stdout already states; the bench line below must still print
                    _autotune_why=$(__bench_autotune_failure_why "$_autotune_result" "$_autotune_rc") || true
                    if (( _harness_changed == 1 ))
                    then
                        local _harness_msg="HARNESS: scripts/autotune-model.sh was REWRITTEN"
                        _harness_msg+=" while the run was reading it — this verdict is about"
                        _harness_msg+=" the tree, not model #${b_num[$i]}. Re-run on a quiet"
                        _harness_msg+=" tree; a row may still have been saved."
                        __tac_info "Bench" "[${_harness_msg}]" "$C_Error"
                        b_tps+=("FAIL_HARNESS")
                        b_notes+=("harness rewritten during autotune")
                    else
                        __tac_info "Bench" \
                            "[Autotune failed for model #${b_num[$i]}: ${_autotune_why} - skipping benchmark]" \
                            "$C_Error"
                        b_tps+=("FAIL_AUTOTUNE")
                        b_notes+=("autotune failed: ${_autotune_why}")
                    fi
                    _bench_row_rc=$(__bench_aggregate_rc "$_bench_row_rc" "$_autotune_rc")
                    _bench_row_failures=$(( _bench_row_failures + 1 ))
                    __bench_clear_vram
                    # swallow-ok: a stop before the next measurement; a model already stopped is the state sought
                    __model_stop 2>/dev/null || true
                    __gpu_clear_stale_processes
                    if (( _autotune_rc == 3 ))
                    then
                        __tac_info "Bench" \
                            "[Halting bench queue (rc=3): adapter degraded / budget exhausted]" \
                            "$C_Error"
                        __tac_info "Tip" \
                            "Run 'bin/wsl-restart.sh --restart --now' or Windows 'wsl --shutdown' before retrying" \
                            "$C_Dim"
                        _bench_halted=1
                        _bench_halt_rc=3
                        break
                    fi
                    _bench_fail_streak=$(( _bench_fail_streak + 1 ))
                    # The lib is sourced at 841 (line 841) for this whole module, so the
                    # predicate is not optional: a guard that silently disappears when a
                    # helper is missing is how a queue grinds a run to nothing.
                    if _tac_streak_reached "$_bench_fail_streak" "$_bench_max_streak"
                    then
                        # The ROW was never measured, so the cause cannot be this model's
                        # numbers: it is the box or the harness.  Repeating it costs a full
                        # row's turnaround and teaches nothing.
                        __tac_info "Bench" \
                            "[Halting the queue: ${_bench_fail_streak} consecutive autotune failures" \
                            "— the cause is the box, not one row (last: ${_autotune_why})]" \
                            "$C_Error"
                        __tac_info "Bench" \
                            "[Fix the cause, then resume; LLM_BENCH_MAX_CONSECUTIVE_FAILURES=0 disables this guard]" \
                            "$C_Dim"
                        _bench_halted=1
                        break
                    fi
                    sleep 2
                    continue
                fi
                unset LLM_AUTOTUNE_RESTORE_PREV
                unset LLM_AUTOTUNE_SKIP_LOCK
                _bench_fail_streak=0
                # Restore safe overrides that were lifted before autotune.
                if (( _bench_safe_overrides == 1 ))
                then
                    export LLAMA_GPU_LAYERS=0
                    export LLAMA_BATCH_SIZE=512
                    export LLAMA_UBATCH_SIZE=128
                    export LLAMA_PARALLEL_SLOTS=1
                fi
                # FIX-C2: Autotune success path must also clear VRAM before bench.
                # Autotune's 6 OOM tests can leave VRAM fragmented or CUDA in a
                # corrupted state. The failure path already calls clear_vram.sh;
                # the success path was missing it, jumping straight to the bench.
                # REF: ubuntu-console card b9ba4596 — Card 2
                __bench_clear_vram
            fi
        fi

        rm -f "$LLM_TPS_CACHE" "$LLM_WINDOW_MISMATCH_CACHE"
        # Timeout guard: force-bound full model run (__model_use + burn).
        # Derive from health + burn timeouts when LLM_BENCH_MODEL_TIMEOUT is unset
        # so large checkpoints (e.g. 70G+ --cpu-moe) are not killed mid-load/burn.
        local bench_model_timeout="${LLM_BENCH_MODEL_TIMEOUT:-}"
        if [[ -z "$bench_model_timeout" ]]
        then
            local _bm_health_t _bm_burn_t=600
            _bm_health_t=$(__llm_health_timeout "${b_size[$i]}" "${b_gpu[$i]}" "${b_name[$i]}")
            if declare -F __llm_burn_request_timeout >/dev/null 2>&1
            then
                _bm_burn_t=$(__llm_burn_request_timeout \
                    "${b_size[$i]}" "${b_gpu[$i]}" "${b_arch[$i]:-}" 1)
            fi
            bench_model_timeout=$(( _bm_health_t + _bm_burn_t ))
            (( bench_model_timeout < 600 )) && bench_model_timeout=600
        fi
        # Cleared per row: a refusal from an earlier model must not be filed against this one.
        __BENCH_LAST_REASON=""
        # A ROW THAT FAILS MUST SAY WHY (2026-12-02).  Rows 5 and 7 of the bench_20261202 run
        # read "FAIL" with an empty notes column: the reason was printed once, in passing, and
        # the file kept no trace of it.  Every exit is captured here and written into the row.
        local bench_reason="" _clk_note="" _attempt_rc=0 _left=0
        local _log_before=-1
        if [[ -f "$LLM_LOG_FILE" ]]
        then
            _log_before=$(stat -c %s "$LLM_LOG_FILE") || _log_before=-1
        fi
        # BOUNDED WAIT FOR THE HOST (v157).  Measured 2026-12-02: the guest cannot set this card's
        # clock (--lock and --reset both refused), and the clamp lifted by itself within minutes
        # (663-871 under load, then 2215-2436).  So the attempt is repeated until the loaded clock
        # recovers or the budget runs out, instead of throwing away a run the host was about to
        # let finish.  LLM_BENCH_CLAMP_WAIT_SECONDS=0 keeps the old abort-immediately behaviour.
        local _wait_budget="${LLM_BENCH_CLAMP_WAIT_SECONDS:-900}"
        [[ "$_wait_budget" =~ ^[0-9]+$ ]] || _wait_budget=900
        local _wait_step="${LLM_BENCH_CLAMP_RETRY_SECONDS:-300}"
        if ! [[ "$_wait_step" =~ ^[0-9]+$ ]] || (( _wait_step < 1 ))
        then
            _wait_step=300
        fi
        # Budget starts when the clamp is KNOWN, not at row start: a row
        # whose eval+burn outlasts the budget expired the wait before its
        # VOID verdict existed, so no retry ever ran (2026-12-30 row 4).
        local _wait_deadline=0
        while :
        do
            # A PLAIN CALL, not $(...): the attempt sets __BENCH_ROW_RC and
            # __BENCH_CLK_NOTE in THIS shell.  A command substitution would run it in a
            # subshell and return neither, which filed every measured row as
            # "run failed (rc=)" (v185).
            __bench_row_attempt "$i"
            _attempt_rc=$__BENCH_ROW_RC
            _clk_note=$__BENCH_CLK_NOTE
            bench_reason=$(__bench_rc_reason "$_attempt_rc" "$i")
            # Only a VOID (standby/unexplained clamp) note waits/retries.
            # 'clock unjudged' and 'thermal-limited' are recorded below,
            # not retried: re-running cannot manufacture loaded samples
            # (v23), and a hot card re-measures hot — the thermal figure
            # stands labelled, not comparable to unclamped (v25).
            [[ "$_clk_note" == VOID:* ]] || break
            if (( _bench_eval_only == 1 ))
            then
                # eval-only: the capability eval already ran inside the attempt
                # and its correctness axes do not need the clock — the runner
                # itself skipped only the perf profile on the same sampler log.
                # Re-running would repeat 15-40 min of probes for a TPS this
                # mode never records, so the clamp is a note, not a retry.
                [[ "$_attempt_rc" == "0" ]] && bench_reason="${_clk_note#VOID: }"
                break
            fi
            (( _wait_deadline == 0 )) && _wait_deadline=$(( SECONDS + _wait_budget ))
            if (( _wait_budget == 0 )) || (( SECONDS >= _wait_deadline ))
            then
                bench_reason="$_clk_note"
                _bench_clamped=1
                break
            fi
            _left=$(( _wait_deadline - SECONDS ))
            (( _left <= _wait_step )) || _left=$_wait_step
            __tac_info "Bench" \
                "[clamped - waiting ${_left}s for the host to lift it, then retrying the row]" "$C_Warning"
            sleep "$_left"
        done
        if [[ "$_clk_note" == "clock unjudged"* || "$_clk_note" == "thermal-limited:"* ]]
        then
            bench_reason="${bench_reason:+$bench_reason; }$_clk_note"
        fi
        # ONLY THIS ROW'S OUTPUT.  A run that never started a server leaves the previous row's
        # log in place; copying it filed row 4's Bolt-74B transcript under row 5's Super-VL name
        # (measured 2026-12-02).
        if [[ -f "$LLM_LOG_FILE" ]]
        then
            local _log_after=$_log_before
            _log_after=$(stat -c %s "$LLM_LOG_FILE") || _log_after=$_log_before
            if [[ "$_log_after" != "$_log_before" ]]
            then
                # Named by FILE, not by selection-time number: the run-id directory bounds the
                # ambiguity either way, but a number in the name is a claim about a row that a
                # rescan can reassign.
                # swallow-ok: archiving per-row server log is best-effort; row verdict stands
                cp "$LLM_LOG_FILE" "$bench_log_dir/${b_file[$i]//[^A-Za-z0-9._-]/_}.log" 2>/dev/null
            fi
        fi
        local tps="FAIL"
        if (( _bench_eval_only == 1 ))
        then
            # eval-only: no burn ran, so there is no rate to read — the row's
            # result IS the eval artefact set, and "EVAL" keeps the speed
            # column honest instead of filing a bogus FAIL.
            [[ "$_attempt_rc" == "0" ]] && tps="EVAL"
        else
            [[ -f "$LLM_TPS_CACHE" ]] && tps=$(< "$LLM_TPS_CACHE")
            # The cache stores "57.5 tps" WITH the unit, so the rate test must accept it or every
            # successful row gains a false "no rate recorded" note (caught 2026-12-02 on row 7,
            # which had just read 57.5 tps).
            if [[ ! "$tps" =~ ^[0-9]+(\.[0-9]+)?(\ tps)?$ ]] && [[ -z "$bench_reason" ]]
            then
                # Prefer the placement refusal when that is what stopped the row: it names the
                # numbers that did not fit, which "exited 0" cannot.
                bench_reason="${__BENCH_LAST_REASON:-no rate recorded (exited 0)}"
            fi
        fi
        if (( _bench_clamped ))
        then
            tps="VOID"
        fi
        if [[ "$tps" == "FAIL" ]]
        then
            __tac_info "Bench" "[row ${b_num[$i]} FAILED: ${bench_reason:-rc=${_attempt_rc}}]" "$C_Error"
        fi
        # Fold this row into the aggregated verdict: its attempt rc when
        # it failed, else 1 for a FAIL/VOID verdict that exited 0 (no
        # rate recorded is a failed row, whatever the runner returned).
        if [[ "$_attempt_rc" =~ ^[0-9]+$ ]] && (( _attempt_rc != 0 ))
        then
            _bench_row_rc=$(__bench_aggregate_rc "$_bench_row_rc" "$_attempt_rc")
            _bench_row_failures=$(( _bench_row_failures + 1 ))
        elif [[ "$tps" == "FAIL" || "$tps" == "VOID" ]]
        then
            _bench_row_rc=$(__bench_aggregate_rc "$_bench_row_rc" 1)
            _bench_row_failures=$(( _bench_row_failures + 1 ))
        fi
        b_tps+=("$tps")
        local win_note=""
        [[ -f "$LLM_WINDOW_MISMATCH_CACHE" ]] && win_note="window mismatch: $(< "$LLM_WINDOW_MISMATCH_CACHE")"
        local _row_note="$bench_reason"
        [[ -n "$win_note" ]] && _row_note="${_row_note:+$_row_note; }$win_note"
        b_notes+=("$_row_note")
        # Capability eval ran INSIDE the row runner (see __bench_run_single_model)
        # while the production server was guaranteed up; the runner's exit
        # cleanup stops that server before control returns here.
        # swallow-ok: a stop before the next measurement; a model already stopped is the state sought
        __model_stop 2>/dev/null
        printf "\nClearing VRAM\n"
        __bench_clear_vram
        # Always clean up any leaked overrides between model iterations.
        # LLAMA_GPU_LAYERS etc. may have been set by a previous model's safe
        # override block and persist into the next model if that model doesn't
        # enter the override block._bench_safe_overrides only tracks whether
        # //WE// set them, but another iteration may have set them earlier.
        unset LLAMA_GPU_LAYERS TAC_CTX_SIZE LLAMA_BATCH_SIZE LLAMA_UBATCH_SIZE LLAMA_PARALLEL_SLOTS
        # Cooldown: flush cached file handles and release any lingering locks
        # on the previous model's GGUF before the next model starts. Without
        # this, rapid model cycling causes curl 52 (empty reply) as
        # llama-server stalls on congested I/O.
        local _cooldown_s="${LLM_BENCH_COOLDOWN_SEC:-4}"
        [[ "$_cooldown_s" =~ ^[0-9]+$ ]] || _cooldown_s=4
        if (( _cooldown_s > 0 )); then
            # swallow-ok: best-effort filesystem flush before cooldown sleep
            sync 2>/dev/null || true
            sleep "$_cooldown_s"
        fi
        if (( __bench_signal_rc != 0 ))
        then
            __tac_info "Bench" \
                "[stopping: signal received (rc=${__bench_signal_rc}) — no further rows]" "$C_Error"
            _bench_halted=1
            _bench_halt_rc="$__bench_signal_rc"
            break
        fi
        if (( _bench_clamped ))
        then
            __tac_info "Bench" \
                "[stopping: the card is clamped, so every further row would be VOID too]" "$C_Error"
            break
        fi
    done
    # The normal end duplicates teardown without __bench_cleanup, so
    # the clock lock this bench forced is cleared here too, before the
    # prior model is restored under it.
    __bench_clock_lock_reset_if_applied
    # Restore the operator's env (the __BENCH_MODE marker included)
    # before the summary and the prior-model restore: that restore is
    # serving, not bench, and must run under the shell's own values.
    __bench_env_restore

    echo ""
    printf "${C_Dim}  %-4s %-30s %-7s %s${C_Reset}\n" "#" "MODEL" "SIZE" "TPS"
    local _bench_rule
    printf -v _bench_rule '%*s' $((UIWidth - 4)) ''
    _bench_rule="${_bench_rule// /${BOX_SL}}"
    printf "%s  %s${C_Reset}\n" "${C_Dim}" "$_bench_rule"
    for i in "${!b_num[@]}"
    do
        printf "  %-4s %-30s %-7s %s\n" "${b_num[$i]}" "${b_name[$i]}" "${b_size[$i]}" "${b_tps[$i]}"
        [[ -n "${b_notes[$i]:-}" ]] && printf "       ${C_Warning}⚠ %s${C_Reset}\n" "${b_notes[$i]}"
    done

    local bench_file _bench_tmp _bench_save_rc=0
    # eval-only writes no speed TSV: "EVAL" is not a rate, and bench-diff /
    # bench-trend parse this file numerically.  The eval_*.tsv below is the
    # record for this mode.
    if (( _bench_eval_only == 0 ))
    then
    bench_file="$LLM_STATE_DIR/bench_$(date +%Y%m%d_%H%M%S).tsv"
    _bench_tmp="${bench_file}.tmp.$$"
    # Build identity is read ONCE for the file, not per row: every row in one run came from
    # the same binary, and a per-row probe would invent a difference that does not exist.
    local _bi_drv _bi_cuda _bi_build _bi_arch
    IFS=$'\t' read -r _bi_drv _bi_cuda _bi_build _bi_arch < <(__bench_build_identity)
    if {
        printf "#\tmodel\tsize\ttps\tnotes\tdriver\tcuda\tbuild\tarch\n"
        for i in "${!b_num[@]}"
        do
            printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" \
                "${b_num[$i]}" "${b_name[$i]}" "${b_size[$i]}" "${b_tps[$i]}" "${b_notes[$i]:-}" \
                "${_bi_drv:-unknown}" "${_bi_cuda:-unknown}" "${_bi_build:-unknown}" "${_bi_arch:-unknown}"
        done
    } > "$_bench_tmp" && mv -f "$_bench_tmp" "$bench_file"
    then
        __tac_info "Saved" "$bench_file" "$C_Dim"
    else
        # swallow-ok: removing partial temp TSV after write/mv failure; absence is fine
        rm -f "$_bench_tmp" 2>/dev/null || true
        __tac_info "Error" "[Failed to save benchmark TSV: $bench_file]" "$C_Error"
        _bench_save_rc=1
    fi
    fi
    if [[ -n "${_TAC_SPARK_OBSERVER_CSV:-}" ]]
    then
        __tac_info "Telemetry" "$_TAC_SPARK_OBSERVER_CSV" "$C_Dim"
    fi
    __tac_info "Bench Logs" "$bench_log_dir" "$C_Dim"
    if [[ -n "${_bench_eval_tsv:-}" && -f "$_bench_eval_tsv" ]]
    then
        __tac_info "Eval" "[$_bench_eval_tsv]" "$C_Dim"
        local _eval_footer="artefacts: ${LLM_STATE_DIR}/evals/latest/"
        _eval_footer+=" — scorecard: model report"
        __tac_info "Eval" "[$_eval_footer]" "$C_Dim"
    fi

    # Rotate old bench log directories — keep only the last 5 runs.
    local _bench_log_base="${TAC_CACHE_DIR:-/dev/shm}/llm-bench-logs"
    if [[ -d "$_bench_log_base" ]]
    then
        local _stale_count
        # swallow-ok: unreadable stale log dirs count as zero before rotation
        _stale_count=$(find "$_bench_log_base" -maxdepth 1 -mindepth 1 -type d 2>/dev/null | wc -l)
        if (( _stale_count > 5 ))
        then
            local _old_dir
            while IFS= read -r _old_dir
            do
                # swallow-ok: non-fatal stale bench log dir cleanup
                rm -rf "$_old_dir" 2>/dev/null || true
            done < <(
                # swallow-ok: rotating old bench log dirs is best-effort exit cleanup
                find "$_bench_log_base" -maxdepth 1 -mindepth 1 -type d -printf '%T@ %p\n' 2>/dev/null \
                    | sort -n | head -n $(( _stale_count - 5 )) | cut -d' ' -f2-
            )
        fi
    fi

    # Release our bench suspend hold before restoring the prior model (now outside __BENCH_MODE).
    __bench_suspend_release_own

    local _bench_restore_via_cleanroom=0 _cr_stopped=" ${_TAC_CLEANROOM_TENANTS_STOPPED[*]-} "
    if [[ "${_bench_prev_file,,}" == *.basalt && "$_cr_stopped" == *" llama-basalt-"* ]] \
        || [[ "${_bench_prev_file,,}" == *.weights && "$_cr_stopped" == *" llama-fermion-"* ]]
    then
        _bench_restore_via_cleanroom=1
    fi
    if [[ -n "$_bench_prev_file" ]] && (( _bench_restore_via_cleanroom == 0 ))
    then
        # Resolve the row number NOW, from the captured file name (__model_use still takes
        # a number; the identity that survives the wait is the file).
        local _bench_prev_num=""
        # swallow-ok: missing prior model row skips restore cleanly via empty guard on next line
        _bench_prev_num=$(__llm_registry_row_for_file "$_bench_prev_file" 2>/dev/null || true)
        __tac_info "Restoring" "Model #${_bench_prev_num:-?} ${_bench_prev_file}" "$C_Dim"
        if [[ -n "$_bench_prev_num" && -n "${_bench_prev_ctx:-}" ]]
        then
            # swallow-ok: best-effort prior model restore with captured ctx during cleanup
            TAC_CTX_SIZE="$_bench_prev_ctx" __model_use "$_bench_prev_num" 2>/dev/null
        elif [[ -n "$_bench_prev_num" ]]
        then
            # swallow-ok: best-effort prior model restore during cleanup
            __model_use "$_bench_prev_num" 2>/dev/null
        fi
    fi

    if (( _bench_cleanroom_entered == 1 )) && declare -f _tac_cleanroom_restore &>/dev/null
    then
        _tac_cleanroom_restore
        _bench_cleanroom_entered=0
    fi

    if (( _bench_watchdog_was_active ))
    then
        # swallow-ok: restoring watchdog timer during bench cleanup
        systemctl --user start "$bench_watchdog_timer" 2>/dev/null
        _bench_watchdog_was_active=0
        __tac_info "Watchdog" "Restored" "$C_Dim"
    fi
    if [[ -n "$bench_lock_fd" ]]
    then
        # swallow-ok: releasing the bench lock; releasing it twice is harmless
        flock -u "$bench_lock_fd" 2>/dev/null || true
        exec {bench_lock_fd}>&-
        rm -f "$bench_lock_file" "${bench_lock_file}.run" "$bench_pid_file"
    fi
    __bench_heavy_lock_release
    __bench_restore_traps
    if (( _bench_halted )) && (( _bench_halt_rc != 3 )) && (( __bench_signal_rc == 0 ))
    then
        # An early halt is a failed run, not a completed one: the exit code must say so
        # (a queue that stops itself and returns 0 is the success-message-without-a-write
        # shape).  Rows after the halt were never attempted.
        __tac_info "Bench" \
            "[HALTED by the consecutive-failure guard after $(( _bench_fail_streak ))" \
            "autotune failures — ${#b_num[@]} rows were planned, ${#b_tps[@]} attempted]" "$C_Error"
    fi
    if (( _bench_row_failures > 0 ))
    then
        __tac_info "Bench" \
            "[${_bench_row_failures} row(s) failed — aggregated exit rc=${_bench_row_rc}; see the row notes above]" \
            "$C_Error"
    fi
    __tac_footer
    if (( __bench_signal_rc != 0 ))
    then
        return "$__bench_signal_rc"   # 130/143: operator stopped the sweep
    fi
    # Precedence: the adapter halt (3) is a queue-level verdict and
    # outranks a row failure; otherwise the first row failure is
    # preserved over the clamp/halt/save codes that follow it.
    if (( _bench_halted )) && (( _bench_halt_rc == 3 ))
    then
        return 3  # 3 = stopped for the adapter / exhausted cycle budget
    fi
    if (( _bench_clamped ))
    then
        local _bench_clamp_rc
        _bench_clamp_rc=$(__bench_aggregate_rc "$_bench_row_rc" 1)
        return "$_bench_clamp_rc"
    fi
    if (( _bench_halted ))
    then
        local _bench_final_rc
        _bench_final_rc=$(__bench_aggregate_rc "$_bench_row_rc" "${_bench_halt_rc:-1}")
        return "$_bench_final_rc"
    fi
    local _bench_final_rc
    _bench_final_rc=$(__bench_aggregate_rc "$_bench_row_rc" "$_bench_save_rc")
    return "$_bench_final_rc"
}

# ---------------------------------------------------------------------------
# __model_bench_diff
# @description Compare two benchmark TSV files and print throughput deltas.
# @returns 0 on success, 1 if the bench files cannot be resolved.
# ---------------------------------------------------------------------------
function __model_bench_diff() {
    local diff_files old_bench new_bench
    diff_files=$(__bench_resolve_files "$@") || {
        __tac_info "Usage" "[model bench-diff [old.tsv new.tsv]]" "$C_Error"
        __tac_info "Hint" "Need two bench TSVs in $LLM_STATE_DIR" "$C_Dim"
        return 1
    }
    IFS='|' read -r old_bench new_bench <<< "$diff_files"

    if [[ ! -f "$old_bench" || ! -f "$new_bench" ]]
    then
        __tac_info "Error" "[Bench file missing]" "$C_Error"
        return 1
    fi

    __tac_header "MODEL BENCH DIFF" "open"
    __tac_info "Old" "$old_bench" "$C_Dim"
    __tac_info "New" "$new_bench" "$C_Dim"
    echo ""
    printf "${C_Dim}  %-30s %-8s %-8s %-8s %s${C_Reset}\n" "MODEL" "OLD" "NEW" "DELTA" "TREND"
    local _diff_rule
    printf -v _diff_rule '%*s' $((UIWidth - 4)) ''
    _diff_rule="${_diff_rule// /${BOX_SL}}"
    printf "${C_Dim}  %s${C_Reset}\n" "$_diff_rule"

    awk -F'\t' '
        # Blank/FAIL/VOID is unmeasured (-1 sentinel, as bench-trend), never 0.
        function tps_num(raw, val) {
            val = raw
            gsub(/ tps/, "", val)
            if (val !~ /^[0-9]+(\.[0-9]+)?$/) return -1
            return val + 0
        }
        FNR == NR {
            if ($1 == "#" || $2 == "model") next
            old[$2] = tps_num($4)
            next
        }
        {
            if ($1 == "#" || $2 == "model") next
            model = $2
            newv = tps_num($4)
            oldv = ((model in old) ? old[model] : -1)
            if (oldv < 0 || newv < 0) {
                printf "  %-30s %-8s %-8s %-8s %s\n", model, \
                    (oldv < 0 ? "-" : sprintf("%.1f", oldv)), \
                    (newv < 0 ? "-" : sprintf("%.1f", newv)), "-", "UNMEASURED"
                next
            }
            delta = newv - oldv
            pct = (oldv > 0 ? (delta * 100.0 / oldv) : 0)
            trend = (delta > 0.05 ? "UP" : (delta < -0.05 ? "DOWN" : "FLAT"))
            printf "  %-30s %-8.1f %-8.1f %+7.1f %s (%+.1f%%)\n", model, oldv, newv, delta, trend, pct
        }
    ' "$old_bench" "$new_bench"
    __tac_footer
}

# ---------------------------------------------------------------------------
# __model_bench_latest
# @description Show the most recent benchmark TSV summary.
# @returns 0 on success, 1 if no benchmark TSV exists.
# ---------------------------------------------------------------------------
function __model_bench_latest() {
    local latest_bench
    latest_bench=$(__bench_latest_file)
    if [[ -z "$latest_bench" || ! -f "$latest_bench" ]]
    then
        __tac_info "Bench" "[No benchmark TSV found]" "$C_Error"
        return 1
    fi
    __tac_header "LATEST BENCH" "open"
    __tac_info "File" "$latest_bench" "$C_Dim"
    echo ""
    awk -F'\t' '
        $1 == "#" || $2 == "model" { next }
        { printf "  %-4s %-30s %-7s %s\n", $1, $2, $3, $4 }
    ' "$latest_bench"
    # Counted coverage: a partial latest file must not read as the whole bench.
    local _cov_measured _cov_rows _cov_eligible _cov_total
    _cov_measured=$(awk -F'\t' '$1 != "#" && $2 != "model" && $4 ~ /^[0-9]/ {n++} END {print n+0}' "$latest_bench")
    _cov_rows=$(awk -F'\t' '$1 != "#" && $2 != "model" {n++} END {print n+0}' "$latest_bench")
    _cov_total=0; _cov_eligible=0
    if [[ -f "$LLM_REGISTRY" ]]
    then
        read -r _cov_total _cov_eligible < <(awk -F'|' \
            '$1 != "#" && $1 != "" {t++; if ($15 != "comfyui" && $15 != "basalt") e++} END {print t+0, e+0}' \
            "$LLM_REGISTRY")
    fi
    __tac_info "Coverage" \
        "[${_cov_measured} measured / ${_cov_rows} in file; registry ${_cov_total}, eligible ${_cov_eligible}]" "$C_Dim"
    __tac_footer
}

# ---------------------------------------------------------------------------
# __model_bench_history
# @description Summarise recent benchmark TSV files so throughput trends are visible at a glance.
# @returns 0 on success, 1 if no benchmark TSV exists.
# ---------------------------------------------------------------------------
function __model_bench_history() {
    local limit="${1:-5}"
    [[ "$limit" =~ ^[0-9]+$ ]] || limit=5

    local -a bench_files=()
    local bench_file
    while IFS= read -r bench_file
    do
        bench_files+=("$bench_file")
    done < <(
        # swallow-ok: missing or unreadable bench TSVs yield empty list handled cleanly below
        find "$LLM_STATE_DIR" -maxdepth 1 -name 'bench_*.tsv' -type f -printf '%T@ %p\n' 2>/dev/null \
            | sort -n -r | head -n "$limit" | cut -d' ' -f2-
    )

    if (( ${#bench_files[@]} == 0 ))
    then
        __tac_info "Bench" "[No benchmark TSV found]" "$C_Error"
        return 1
    fi

    __tac_header "BENCH HISTORY" "open"
    printf "${C_Dim}  %-20s %-6s %-28s %s${C_Reset}\n" "RUN" "MODELS" "BEST MODEL" "AVG TPS"
    local _hist_rule
    printf -v _hist_rule '%*s' $((UIWidth - 4)) ''
    _hist_rule="${_hist_rule// /${BOX_SL}}"
    printf "${C_Dim}  %s${C_Reset}\n" "$_hist_rule"

    local bench_file
    for bench_file in "${bench_files[@]}"
    do
        local bench_label
        bench_label="${bench_file##*/}"
        bench_label="${bench_label#bench_}"
        bench_label="${bench_label%.tsv}"
        local summary
        summary=$(
            awk -F'\t' '
                # Extract the leading numeric TPS value from a formatted TSV cell.
                function tps_num(raw, val) {
                    val = raw
                    gsub(/ tps/, "", val)
                    return (val ~ /^[0-9.]+$/ ? val + 0 : -1)
                }
                $1 == "#" || $2 == "model" { next }
                {
                    t = tps_num($4)
                    total++
                    if (t >= 0) {
                        good++
                        sum += t
                        if (t > best_tps) {
                            best_tps = t
                            best_model = $2
                        }
                    }
                }
                END {
                    avg = (good > 0 ? sum / good : 0)
                    printf "%d|%s|%.1f", total, best_model, avg
                }
            ' "$bench_file"
        )
        local models_count best_model avg_tps
        IFS='|' read -r models_count best_model avg_tps <<< "$summary"
        [[ -z "$best_model" ]] && best_model="No valid TPS data"
        printf "  %-20s %-6s %-28s %s\n" \
            "$bench_label" "$models_count" "${best_model:0:28}" "${avg_tps} tps"
    done
    __tac_footer
}


# ---------------------------------------------------------------------------
# __model_bench_trend
# @description Compare latest two bench TSV files and flag per-model TPS drops >15%.
# Stores a basic benchmark history so regressions are visible without manual
# comparison.  Flags models whose TPS dropped >15% from the previous run.
#
# Reference: G-6 — node-level slowdown detection
# (source: Kaarat, TDS 2026-06-11)
# ---------------------------------------------------------------------------
function __model_bench_trend() {
    local -a bench_files=()
    local bench_file
    while IFS= read -r bench_file
    do
        bench_files+=("$bench_file")
    done < <(
        # swallow-ok: missing or unreadable bench TSVs yield <2 files handled cleanly below
        find "$LLM_STATE_DIR" -maxdepth 1 -name 'bench_*.tsv' -type f -printf '%T@ %p\n' 2>/dev/null \
            | sort -n -r | head -2 | cut -d' ' -f2-
    )

    if (( ${#bench_files[@]} < 2 ))
    then
        __tac_info "Bench Trend" "[Need at least 2 benchmark runs — only ${#bench_files[@]} found]" "$C_Error"
        return 1
    fi

    local old_file="${bench_files[1]}"  # older
    local new_file="${bench_files[0]}"  # newer (latest)

    # Read per-model TPS from both files (TSV format: #  model  file  tps  ...)
    # Using awk to build lookup from old file, then compare with new file
    local trend_output
    trend_output=$(
        awk -F'\t' '
            # Extract the leading numeric TPS value from a formatted TSV cell.
            function tps_num(raw, val) {
                val = raw
                gsub(/ tps/, "", val)
                return (val ~ /^[0-9.]+$/ ? val + 0 : -1)
            }

            # First file (old): build lookup
            NR == FNR {
                if (FNR == 1 || $1 == "#") next
                old_tps[$2] = tps_num($4)
                old_ctx[$2] = $5  # ctx
                next
            }

            # Second file (new): compare
            {
                if (FNR == 1 || $1 == "#") next
                if ($1 == "") next
                new_t = tps_num($4)
                old_t = old_tps[$2]
                if (old_t > 0 && new_t > 0) {
                    pct = (new_t - old_t) / old_t * 100
                    if (pct < -15) {
                        printf "FLAG|%s|%.1f|%.1f|%.0f%%|%s\n", $2, old_t, new_t, pct, $5
                    } else if (pct < -5) {
                        printf "WARN|%s|%.1f|%.1f|%.0f%%|%s\n", $2, old_t, new_t, pct, $5
                    }
                }
            }
        ' "$old_file" "$new_file"
    )

    if [[ -z "$trend_output" ]]
    then
        __tac_info "Bench Trend" "[No significant TPS changes detected between last two runs]" "$C_Success"
        return 0
    fi

    __tac_header "TPS TREND (last 2 runs)" "open"
    printf "${C_Dim}  %-6s %-50s %10s %10s %8s %s${C_Reset}\n" "STATUS" "MODEL" "OLD TPS" "NEW TPS" "CHANGE" "CTX"
    printf -v _trend_rule '%*s' $((UIWidth - 4)) ''
    _trend_rule="${_trend_rule// /${BOX_SL}}"
    printf "${C_Dim}  %s${C_Reset}\n" "$_trend_rule"

    local old_ifs="$IFS"
    while IFS='|' read -r status model old_tps new_tps pct ctx
    do
        local color="$C_Dim"
        local label="ok"
        case "$status" in
            FLAG) color="$C_Error";  label="DROP" ;;
            WARN) color="$C_Warning"; label="warn" ;;
            *) ;;
        esac
        printf "  ${color}%-6s %-50s %8.1f %8.1f %7.0f%% %s${C_Reset}\n" "$label" "${model:0:50}" "$old_tps" "$new_tps" "$pct" "$ctx"
    done <<< "$trend_output"
    IFS="$old_ifs"
    __tac_footer
    __tac_info "Tip" "Run model bench-diff for detailed per-model comparison" "$C_Dim"
}

# ---------------------------------------------------------------------------

# end of file

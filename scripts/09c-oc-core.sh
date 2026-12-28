# shellcheck shell=bash
# --- Module: 09c-oc-core ---
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 83
#   v83 (2026-12-28): document oc-purge() directly above definition (§18.3 9.5).
#   v82 (2026-12-27): fix swallow-ok marker quality (8 orphan, 4 short) so all
#     markers sit directly on or above their swallow with >=25-char reasons.
#   v81 (2026-12-10): two defects from the 02:26 purge run, both measured on this box.
#   (1) A GATEWAY HANDOVER WAS FILED AS AN AGENT REFUSAL.  A clean-room run flipped
#   `agents.defaults.model.primary` at 02:29:26 (`/tmp/llm-harness-snap.nxIAiR`, recorded in the
#   store's config-audit journal), which hot-reloads and then RESTARTS the gateway; hal's and
#   jarvis's in-flight `memory.sessionBackfill.apply.owner` calls answered `STATE_OWNER_CHANGED`
#   ("Gateway state owner or requester changed; rerun against the current owner") 3.7 s and 2.8 s
#   in, while eight earlier chunks returned ok in 3.5-8 s.  `__oc_purge_backfill_chunk` read any
#   non-zero as a plain refusal, so two agents lost their reset and the banner read "4 FAILED".
#   It now returns 5 for that body, and `__oc_purge_backfill_chunk_retrying` waits for the
#   gateway to answer health and asks again for the SAME chunk (OC_PURGE_HANDOVER_RETRIES,
#   default 2; the wait is OC_PURGE_HANDOVER_WAIT_S, default 180), naming the handover instead of
#   "NOTHING durable changed" when the retries are spent.
#   (2) THE MEMORY GATE READ A STALE WORKSPACE.  `workspace-<id>` is the pre-migration layout;
#   every agent's live tree is `~/.openclaw/workspace/<Agent>`, declared per agent in
#   `openclaw.json` (`agents.entries.<id>.workspace`) and holding MEMORY.md/DREAMS.md, while
#   `workspace-<id>` holds neither.  Measured in the same run: kai and sarah were refused as
#   "NO WORKSPACE" although their declared trees exist, the DREAMS.md witness could never fire
#   for anyone, and a promote written to the live tree could only ever count as "nothing
#   qualified".  `__oc_purge_agent_workspace` now answers the declared path (legacy
#   `workspace-<id>` only when the config declares none), and both witnesses read through it.
#   v80 (2026-12-04): make consecutive `oc purge` runs idempotent, split Phase 1 counts, and clear
#   kept cron JOB history offline.  Measured after v79: Purge 1 emptied all 4 mains (364 pending
#   inputs, 7,151 aux rows), yet Purge 2 still flushed, opened an offline window, deleted 8
#   events, and re-reset all 4 mains because (1) Phase 1 counted all `transcript_events` in the
#   DB (mostly 8,118 kept cron JOB events across 15 jobs: finn 9, sarah 634, hal 1,657,
#   jarvis 5,818, plus kai 132), and (2) `sessions.reset` writes 2 structural markers
#   (`session` + `reset`) that Purge 2 deleted and re-wrote in a loop.  `__oc_purge_main_is_clean`
#   now recognizes an already-clean main (only `session`/`reset` markers, 0 pending/aux, not
#   archived/tombstoned) and skips flushing, clearing, stopping the gateway, and resetting when
#   nothing is dirty; `__oc_purge_agent_event_summary` splits Phase 1 counts into `main` vs
#   `cron job` events; and `__oc_purge_clear_cron_transcripts` clears historical cron JOB
#   transcripts, auxiliary leaf rows, `session_transcript_index_state`, and stale
#   `session_windows.row_transcript_json` previews inside the offline window (after Phase 1
#   flush, including cron-only agents like kai) while keeping cron `session_nodes`/`session_windows`.
#   v79 (2026-12-04): emptying a main left `session_pending_inputs` and sibling main-scoped leaf
#   tables intact, so the chat UI kept showing cancelled updates and messages after `oc purge`.
#   OpenClaw's `sessions.reset` reuses the same `session_id` and leaves `session_pending_inputs`
#   in place, and `chat.history` / `chat.startup` render every non-dismissed `cancelled`/`queued`
#   row there directly in the conversation pane.  Measured live right after `oc purge`: 364
#   leftover `session_pending_inputs` rows across all 4 active mains (sarah: 78, hal: 280,
#   jarvis: 5, finn: 1), plus 4,831 `trajectory_runtime_events`, 2,319 `session_input_completions`,
#   and 1 `session_progress_cards` row.  `__oc_purge_clear_main_transcripts` now clears every
#   window and key of each flushed main across `transcript_events`, `session_pending_inputs`,
#   `session_input_completions`, `session_reactions`, `trajectory_runtime_events`,
#   `acp_parent_stream_events`, `session_transcript_fts_rows`, `session_suggestions`, and
#   `session_progress_cards` (skipping tables absent in older fixtures, never skipping when
#   `transcript_events` is already 0 if pending/auxiliary rows remain), verifies 0 remaining
#   before leaving the offline window, and Phase 3 warns if any `session_pending_inputs` remain.
#   v78 (2026-12-04): the promote pass could not tell an OUTSIDE signal from its own budget or
#   from a refusal.  Measured on the 17:58 run: jarvis's `openclaw memory promote` printed
#   "Command interrupted by SIGTERM" and the pass reported "CLI refused (rc 143)".  Nothing
#   refused -- GNU `timeout` answers 124 for its own expiry (verified: a child that traps TERM
#   and exits 143, and one that exits 0, both read 124), so 143 can only be an external SIGTERM.
#   The window was contended in fact: a push CI run (47385475250) was executing this repo's BATS
#   suite on the box, which issued ten `daemon-reload`s inside the window and whose `oc restart`
#   case stops the live gateway.  The pass now retries ONCE inside the same window on 143/137 and
#   names the interruption, apart from a budget, if the retry is killed too; 137 after the cap
#   plus `-k` grace is still the budget arm, told apart by SECONDS.
#   v77 (2026-12-04): two gaps the 2026-12-04 17:27 run left visible.  (1) A MAIN WAS NOT EMPTIED.
#   The clear and the read-back both keyed on `session_nodes.current_session_id`, so a main that
#   had rolled over kept its older `session_windows` events forever: measured `agent:jarvis:main`
#   with 57,566 events on a window created 2026-10-23 (last write 2026-11-04) beside the current
#   id's 2, while the run printed "2547 transcript event(s) cleared" and the reset line "2
#   event(s) written by the reset".  `__oc_purge_main_session_ids` is now the ONE derivation of
#   a main's ids (session_windows for the key, plus the node's current id for a store old enough
#   to lack that row), and both the clear and `__oc_purge_main_event_count` read it.  (2) TEN OF
#   FOURTEEN AGENTS HAD NO MAIN AND THE REPORT DID NOT SAY SO.  The reset loop walks the mains
#   that exist, so aris, chief, del, juno, kai, lyra, marlowe, nexus, rook and vigil produced no
#   line at all under a header claiming "every agent main".  The reset phase -- and its preview --
#   now reads the roster's own `stores[]` and NAMES each agent with no main session, saying a main
#   is created when that lane next runs; an unreadable agent list is named as a reporting gap,
#   never assumed empty.
#   The suite gains a rolled-over-window case and an absent-main case.
#   v76 (2026-12-04): the v75 deferral read only `in_progress`, but a QUEUED push run is the same
#   contender -- measured 2026-12-04, CI 47339029106 and Secret Scan 47339029217 read `queued`
#   for over ten minutes while `wsl-console-arm64` was online but not picking them up.  The
#   guard now reads every non-completed push run (`gh run list`, `.status != "completed"`), and a
#   body without `event`/`status` reads as a holder, never a clean worker.  The test setup pins
#   the guard to "no known holder" so the existing cases stay hermetic; the resolver's own case
#   restores its definition from `declare -f` rather than a second copy.
#   v75 (2026-12-04): the 2026-12-04 run opened the offline window while CI run 47330722245 (the
#   previous tip 400fb016) was in flight.  The gateway stopped, the window claimed "offline
#   window open", and finn's promote then refused with "Cannot admit memory.cli ... requires
#   exclusive offline state ownership" -- the run's integration tests held the state root, and
#   the only runner was busy.  `__oc_purge_ci_in_flight` reads `gh run list --status
#   in_progress` for a push run, and `__oc_purge_memory_promote_all` DEFERS the promote, naming
#   the run, instead of stopping the gateway into a window the run owns; the resets proceed and
#   the staged memory survives.  The pass's own ownership refusal is now named "WINDOW NOT
#   EXCLUSIVE - the state root is still held", apart from a CLI refusal, and the banner's memory
#   clause says "promote DEFERRED - ...", never "below threshold" or "DID NOT RUN".  A gh that
#   is absent or unreadable answers empty (no known holder), never a fabricated one; the pass's
#   admission check inside the window still refuses and is named.
#   v74 (2026-12-04): two changes in one pass.  (1) THE §18.3 COUNT RATCHET REFUSED THE v73
#   COMMIT AT PUSH — the leftover reset report was one 136-column literal, now built in a local
#   variable beside its siblings; comments and line breaks only.  (2) WHATSAPP CHANNELS ARE IN
#   THE PURGE (the owner's scope 2026-12-04: message store only).  The purge never read the
#   channel's store and never cleared it; the `wacli` wrapper's injected
#   ~/.openclaw/store/wacli is absent on this box, while the live store is the CLI's own XDG
#   default, ~/.local/state/wacli/wacli.db (measured 2026-12-04: 424K, 0 messages, 0 chats).
#   `__oc_purge_wacli_store` resolves the same surface the CLI reads (OC_PURGE_WACLI_STORE,
#   WACLI_STORE_DIR, XDG_STATE_HOME, ~/.local/state/wacli, ~/.wacli);
#   `__oc_purge_wacli_counts` reports "<messages> <chats>" or -1, never "0 0";
#   `__oc_purge_wacli_clear` runs the CLI's own `store cleanup --days N --confirm`
#   (OC_PURGE_WACLI_DAYS, default 1), proves the outcome by a store read-back, names "N
#   message(s), M chat(s) cleared; the link is kept", and returns 4 for a budget timeout and 1
#   for a refusal or missing tool.  The census counts the channel store beside the agent stores,
#   so "Stores [N/N readable]" is a claim about it too.  ~/.openclaw/credentials/whatsapp (the
#   linked account) is NEVER touched; unlinking is a different, destructive decision the owner
#   did not make.  A store with 0 messages is "nothing to clean up" and needs no CLI.
#   v73 (2026-12-04): the 2026-12-04 run printed "memory: 4 flushed" while every phase-1 line
#   read "0 candidates (history already processed)" -- 0 distilled, 4 nothing to do.  The flush
#   dispatch kept ONE reset-scope list (`_OC_FLUSH_OK`) for rc 0 and rc 2, and the banner printed
#   its length as "flushed", so the delegate's own already-processed verdict was reported as a
#   distillation.  `_OC_FLUSH_DONE` (rc 0) and `_OC_FLUSH_NONE` (rc 2) are now counted apart and
#   `__oc_purge_memory_clause` says "N distilled, M nothing to do"; the reset gate still reads
#   the one `_OC_FLUSH_OK` list, so a lane with no history is still reset.  The reset report also
#   tells a post-reset count from a leftover: when phase 2's clear proved the session was 0, the
#   events the reset then writes are "written by the reset", and only a clear that did not prove
#   0 prints "still stored" as a warning.
#   v72 (2026-12-04): the flush accepted a DREAMS.md hash as provenance.  Measured the same run:
#   jarvis reported 172 candidate(s) with 0 staged and the gate passed on the diary alone.
#   "0 staged" is the IDEMPOTENT answer only when the store holds backfill provenance;
#   `memory promote` reads memory_entry_origins and cannot carry a candidate that lives only in
#   prose.  `__oc_purge_memory_backfill_origin_rows` reads that table (a missing store, table or
#   count answers -1, never 0; an empty table answers 0), `__oc_purge_memory_staging_note` turns
#   0 staged into the provenance count the store holds, and a candidate set with no provenance
#   REFUSES the reset and is named.  A positive count passes without a promote run, so the
#   deferral is unchanged.  Investigation of the measured store: 376 session-backfill provenance
#   rows, and all 20 promotion markers in the 2026-12-04 DREAMS section resolve there, so the top
#   candidates are durable and a later promote can carry them.
#   v71 (2026-12-04): the 2026-12-04 run measured the promote half of the v69 defect.  Phase 2
#   printed "0 written, 3 nothing qualified, 1 FAILED of 4 - body+sha" with no agent and no
#   reason, and the banner said "PROMOTE DID NOT RUN" although the probe had passed and the pass
#   had evaluated three agents and terminated one.  The promote is now NAMED: `_oc_promote_pass`
#   prefixes every failure with the agent and its reason, captures the `timeout` status instead
#   of folding it into `_bad`, and keeps a budget (rc 124, "BUDGET EXHAUSTED ... NOT a refusal")
#   apart from a CLI refusal.  The cap is OC_PURGE_PROMOTE_S (default 300, per agent).  The
#   banner's memory clause moved into `__oc_purge_memory_clause`, which tells a written count, a
#   named PARTIAL failure ("the staged memory survives; re-run offline promote") and the
#   probe-refused "PROMOTE DID NOT RUN" apart, so a partial pass can never read as one that
#   never ran.  The deferral is unchanged: a failed promote still does not gate the resets.
#   v70 (2026-12-04): the §18.3 count ratchet refused the v69 commit at push — one non-comment
#   line over 120 characters (the DEFERRED message, now built in a variable beside its siblings)
#   and one function definition with no comment directly above (`__oc_purge_memory_flush`, whose
#   rationale block now sits above the helper it describes, so the function carries its own
#   one-line header).  Comments and line breaks only; no behaviour change.
#   v69 (2026-12-04): two defects from the 2026-12-04 purge run, one in each destructive phase.
#   (1) THE ORPHAN REPAIR COULD EMPTY A MAIN OUTSIDE THE FLUSH GATE. `__oc_purge_retire_orphan_rows`
#   deleted every `session_nodes` row with `entry_valid = -1` in ONE statement, so an invalid MAIN
#   (or a cron JOB the owner keeps) lost its `session_windows` and `transcript_events` to the
#   schema's cascade -- a write to a main that phase 1's flush gate, and phase 3's reset proof,
#   exist to prevent. Measured in the 2026-12-04 run: the delete phase counted FIVE mains kept,
#   phase 3 reset THREE and named ONE failed, and the fifth (nexus) was never seen again -- its
#   store now holds 0 nodes, 0 windows, 0 events. The repair now selects the invalid rows,
#   classifies them with `__oc_purge_classify_key` (the one definition of "kept"), deletes only
#   the deletable classes by exact key, and NAMES every row it retires or keeps. That also stops
#   it removing an invalid cron JOB, which the delete arm has kept since v4.
#   (2) A 900 s BACKFILL CAP WAS REPORTED AS A REFUSAL. `jarvis` (90,945 transcript events) spent
#   the whole cap on 2026-12-04; `timeout` SIGTERMed the CLI, which printed "Command interrupted
#   by SIGTERM" and an aborted-RPC body, and the run called that "session-backfill FAILED". The
#   cap is now OC_PURGE_BACKFILL_S (default 900, per call), the day window is
#   OC_PURGE_BACKFILL_DAYS (default 7, `--limit-days`), and the loop is bounded by
#   OC_PURGE_BACKFILL_CHUNKS (default 16): a large history drains in bounded chunks that each
#   get a fresh budget instead of one call that can only ever time out. Exit 124 is named
#   "BUDGET EXHAUSTED ... NOT a refusal", the per-agent block prints the event/session counts and
#   the cap before spending it, and a chunk bound that stops with days left refuses the reset and
#   says so. The serial fallback in `__oc_purge_flush_all` also flushed the LAST queued agent
#   once per queued agent (it looped `_k` and read `_fk`); it now reads its own loop variable.
#   v67 (2026-12-02): "transcript empty" is now measured, and made true. `sessions.reset` is the
#   only reset verb the gateway has, and measured 2026-12-02 it returns ok while keeping the SAME
#   session id and leaving every event in place (hal: 169,768 events before the call, 171,015
#   after; `sessions.compact` only summarises, and the CLI refuses to delete a main). The mains'
#   transcripts are therefore cleared inside the offline window, cascading from transcript_events
#   with foreign_keys ON and verified by foreign_key_check; the reset line reports the count it
#   read back, and says "event(s) still stored" rather than "empty" when any remain.
#   v66 (2026-12-02): the orphan-row retirement now leans on the store's OWN cascades. The first
#   version deleted `session_windows` and then `session_nodes` under stock sqlite3, whose
#   `foreign_keys` default is OFF: no cascade fired, 1190 child rows across transcript_events,
#   session_transcript_index_state, transcript_rewrite_watermarks and trajectory_runtime_events
#   were left pointing at deleted windows, and the CLI quarantined six agent databases -- the
#   fleet could not list sessions until the damage was undone by hand. Now `PRAGMA foreign_keys
#   = ON` and ONE delete on `session_nodes` (the schema cascades from there), verified by
#   `PRAGMA foreign_key_check` before the store is called clean. The suite's fixture carries the
#   real cascade and fails without it.
#   v65 (2026-12-02): the pool's own job-control chatter is gone from the report. Monitor mode is
#   off while the agents run, restoring afterwards; the job-START line survives that (bash
#   announces a job started inside a function regardless), so the spawn carries its stderr away
#   from the report -- that fd holds nothing but the announcement. "Exit 2", the command's own
#   "nothing to do" verdict, no longer appears beside the reports it names.
#   Renumbered from v64 on rebase: the published v64 below had already taken that number.
#   v64 (2026-12-02): ported onto v63, so the four entries that are still missing here land
#       beside the lane's v58..v62 rather than instead of them. (1) THE OFFLINE WINDOW COULD NOT
#       BE HANDLED BY ITS OWN CALLERS. `__oc_purge_owns_cgroup` (v54, D7) had ONE caller, the
#       phase-2 skip; `__oc_purge_offline_window` still stopped `openclaw-gateway.service`
#       unconditionally, so a second caller inside the gateway's cgroup would be killed by the
#       unit it stopped. The window now refuses for itself (rc 3) before touching it, and its
#       "already offline" branch says no window was opened instead of running the command
#       silently. (2) `rm -f "$TAC_CACHE_DIR/..."` under `set -u` is a SHELL ERROR, not a missing
#       file: with errexit it ended the whole command before a single session was deleted
#       (measured in the 09c suite, where every purge case stopped at the first cache line). The
#       four clears share one guarded prefix. (3) THE LANE WAS ASKED FOR AND NOT READ:
#       `QWEN_CODE_AGENT_ID` is exported by the host that runs the turn's tool shell (measured:
#       `cli.js --acp` carries it and QWEN_CODE_SESSION_ID; the `qwen serve` daemon carries
#       neither), so the helper now reads it as a HINT and treats the DECLARATION as a
#       cross-check -- matching id accepted, an EMPTY declaration no longer overrules a hint,
#       a contradictory id is rc 2 (a contradiction refuses; a guess is how the driver gets
#       reset). The dispatcher drops an id that arrives with NO session attached, because a
#       server hands its id to every exec it spawns and a teammate's lease is not this shell's
#       driver. v62's prompt+terminal declaration still covers the human at a prompt; this adds
#       the case it cannot: a shell that has no prompt and does know its lane. (4) The refusal's
#       advice and the dry run's now come from ONE helper (`__oc_purge_self_refusal`) and every
#       line is bracketed both ends -- v54's second line ended ". EMPTY for a terminal/detached
#       run" with no closing bracket, and led with the declaration that resets a driver when
#       typed from an agent turn.
#   v63 (2026-12-02): three changes to what a run says and how long it takes.
#   (1) Phase 1 distils agents in a bounded pool (OC_PURGE_FLUSH_JOBS, default 4) instead of
#   strictly one after another: hal alone took ~4 minutes over 162 sessions on 2026-12-01 while
#   thirteen agents queued. Each agent's report is still printed as one block, at the moment it
#   finishes. (2) The failure list names what failed instead of a source line: the banner read
#   "1 FAILED: ln556", which told nobody anything. (3) The orphan store rows (`session_nodes`
#   entry_valid=-1, all `:run:` keys) are RETIRED inside the offline window -- the one place a
#   store-level write is safe -- because no CLI verb removes them: `sessions delete` answers
#   not_found and `sessions cleanup --fix-missing` left all four of hal's untouched, measured
#   2026-12-02. The window also reports rows it could not clean instead of calling them left.
#   v62 (2026-12-01): a shell that is BOTH interactive and attached to a terminal declares
#   OC_PURGE_SELF_AGENT="" at load, so plain `oc purge` works at a human's prompt instead of
#   needing the prefix on every run. Nothing in the console ever set the variable, so every
#   caller hit the v54 refusal. Non-interactive callers and `bash -i -c` (no terminal on stdin)
#   are untouched and still refuse without a declaration.
#   v61 (2026-12-01): the self-agent refusal names the read-only preview. A run that cannot say
#       which lane drives it can still show its blast radius: `oc purge --dry-run` returns before
#       the guard and deletes nothing (verified rc 0 with the variable unset), so the refusal
#       now says so instead of leaving the operator to guess.
#   v60 (2026-12-01): three report defects from a live purge. (1) Three __tac_info calls passed
#       FOUR arguments — a message split across two literals before the colour — so the second
#       fragment became the colour and printed BEFORE the message: "Memory  of 14 - below
#       threshold, not an error][MEMORY.md promote: 0 written, 14 nothing qualified". Each
#       message is now built as one string. (2) The banner said "14 flushed and promoted" on a
#       run whose phase 2 read "0 written"; the promote counts are published and the banner now
#       says "0 promoted (below threshold)". (3) The run-key arithmetic is checked: when no
#       per-agent failure owns a key and run keys outnumber deleted+invisible, the gap is named
#       (measured 22 sent / 21 invisible / 0 deleted) instead of left to the reader.
#   v59 (2026-12-01): three improvements found in a real purge run. (1) The self-agent guard now
#       runs BEFORE the session phase: measured 22:31, the run deleted sessions and printed
#       REFUSED last, so a refused run had already acted. It now refuses first and says nothing
#       was deleted or flushed. (2) A live re-probe that contradicts the cached "NOT INSTALLED"
#       now REFRESHES the cache (ttl 0 through __tac_probe_ok's atomic write) instead of
#       repeating the warning until the 300 s TTL expires. (3) The invisible-row line says why
#       those rows survive -- the CLI cannot see rows its own store holds -- instead of only
#       that they are still there.
#   v58 (2026-12-01): a MIXED delete batch whose only failures are `not_found` is no longer
#       counted as a refusal. Measured in a real purge: four batches answered ok:false with four
#       `not_found` results and one `ok:true` (the CLI fails a batch when ANY key is absent), and
#       the run reported "at least one agent's delete batch was REFUSED" and exited 1 while every
#       one of those keys was already gone. A `not_found` key is now resolved against the STORE
#       — gone counts deleted, still held counts invisible, unreadable counts a failure — and a
#       result refusing for any other reason, or a non-zero exit, still takes the refusal arm.
#       The self-agent refusal's second line now names both runnable forms.
#   v55 (2026-11-26): classify ten swallow sites v54 left unclassified. The §18.3 gate read
#       10 against a baseline of 8 and refused the push. Four of the ten already carried a
#       `# swallow-ok:` line — but above the FIRST line of a two-line construct, while the
#       redirection sits on the continuation, and a marker attaches only to the line
#       directly below it; those moved inline. The other six are real classifications: two
#       jq reads whose non-numeric result is coerced on the next line, a source whose
#       failure the next arm reports, an rc deliberately ignored because the BODY decides,
#       and two cgroup reads whose `|| return 1` IS the handling. Comments only.
#   v54 (2026-11-26): D6 — the reset phase must not be able to kill its own driver. The 14:47
#       real run reset exactly the five alphabetically-first mains (aris, chief, del, finn,
#       hal) and then stopped: it was launched from hal's main, and resetting that main ended
#       the agent turn that owned the exec running the loop (holderSignalAborted=true on a
#       57.6-minute holder). Phase 2 never opened — nine mains kept pre-run ids, zero
#       `memory.promote` calls, gateway up since 12:17. The reset phase now DERIVES the agent
#       that owns this shell (`__oc_purge_self_agent`, declared by OC_PURGE_SELF_AGENT or from
#       the gateway's own running-session view) and SKIPS that main, naming it in the summary
#       and in the exit code's accounting. The default is refusal-to-self-kill, not
#       completeness: `OC_PURGE_ALLOW_SELF_RESET=1` opts back in for a detached driver that
#       genuinely wants all fourteen. Detection that cannot name exactly one caller is
#       reported as undetermined rather than guessed — a wrong skip is a lane left un-purged,
#       which the summary says out loud, while a wrong reset is the whole run dying.
#       ALSO D7, same class through phase 2: `openclaw-gateway.service` is KillMode=mixed and an
#       agent's tool shell runs INSIDE that service's cgroup (measured /proc/self/cgroup == the
#       unit's ControlGroup), so phase 2's `systemctl --user stop` would SIGKILL the purge that
#       requested it. `__oc_purge_owns_cgroup` detects co-location from /proc and skips phase 2
#       with a reason; MEMORY.md is then left unchanged rather than half-written.
#   v53 (2026-11-26): the SC1090 suppression above the env-file source is now a
#       `source=/dev/null` directive. v51 added it and took the §18.3 11.5 suppression count to
#       17 against a baseline of 16, and the fast suite refuses a rise. A directive names the
#       runtime target so the diagnostic resolves, rather than muting it — the form the
#       ratchet's own comment asks for. Count is back at 16; shellcheck reports no SC1090.
#       (Deliberately not spelled with the `disabl` prefix here: the ratchet greps for that
#       literal, so writing it in prose would count as a suppression of its own.)
#   v52 (2026-11-26): no behaviour change. Two lines v51 added ran past 120 columns and took
#       the §18.3 8.1.8 count over its baseline; wrapped them rather than re-baselining, for
#       the same reason v49 gave -- a re-baseline hides the next one.
#   v51 (2026-11-26): the first REAL purge run since v50, and it still failed. Six defects, each
#       measured; the first two are why it could never have gone green.
#       (1) THE READ-BACK COUNTED THE SAME ROWS TWICE WITH OPPOSITE VERDICTS. 31 delete
#       candidates; 21 were `:run:` rows whose session_nodes entry is `{}` with
#       `entry_valid = -1`. The gateway cannot describe them (`sessions.describe` ->
#       `{"session":null}`), the roster lists none of them, and `sessions delete` answers
#       `not_found` for every one -- so the delete arm counted them INVISIBLE and the read-back
#       then counted them as surviving sessions and reported N FAILED on every run. They are a
#       different population: an OpenClaw repair gap, not something this command can delete.
#       The read-back now asks `sessions.describe` per leftover key and splits the verdict into
#       SURVIVORS (visible, fails) and INVISIBLE (not visible, named, does not fail), with
#       OC_PURGE_INVISIBLE_IS_FAILURE=1 for a sweep that must prove the stores are empty.
#       (2) A SILENT CLI WAS CALLED A REFUSAL. A delete that exited 0 with no body made a
#       correct purge report 1 FAILED for healthy agents. Silence is the `not_found` shape, so
#       a zero-exit silent body is now resolved against the STORE (still stored -> invisible,
#       gone -> deleted); a NON-ZERO exit is still a refusal whatever it printed.
#       (3) `case "$(fn)"` CANNOT SEE THE STATUS. An empty substitution matches `*)`, so a
#       helper returning 0 with no output fell into the failure arm. Measured, and fixed by
#       capturing the code first.
#       (4) THE BANNER DROPPED EVERY MEMORY CLAUSE. `local _extra=""` was declared BELOW the
#       block that appends to it, so the appends hit the global and the `local` then discarded
#       them: a run that flushed and promoted said only "1 main(s) reset".
#       (5) THE ROSTER READ-BACK COULD NOT FAIL. `if ! x=$(openclaw ... | jq ...)` takes jq's
#       status, so a dead CLI was hidden by jq exiting 0 on empty input. The CLI's rc is taken
#       on its own line and an unparseable body is a failure, not a zero.
#       (6) "FAILED to delete store rows" claimed the whole delete failed while one agent's
#       batch had been refused and the rest landed. Reworded to what the exit means.
#   v50 (2026-11-26): THE FLUSH GATE HAD THE SAME DEFECT v48 FIXED IN THE PROMOTE GATE, and a real
#       purge run found it the same night. `memory session-backfill --apply --json` ALSO emits no
#       `ok` field on success (keys: agentId, workspaceDir, applied, rem, days, candidateCount,
#       stagedEntries, ...); `ok` appears only on the ERROR path. So v46's `.ok == true` was false
#       on every HEALTHY lane and the real run refused all 14 resets -- "memory flush not proven"
#       14 times, 16 FAILED, 0 resets, rc 1. The success spelling is now `has("applied") and
#       .error == null`. Verified after the fix: aris and sarah both return 2 (nothing to
#       distil), which phase 3 correctly treats as reset-eligible.
#       LESSON, and it is the third instance: `jq -e '.ok == true'` is not a universal success
#       check in this CLI. RPC methods emit `ok`; these two CLI commands do not. Assert the
#       spelling the command actually uses, and prove it against a real run before shipping.
#   v49 (2026-11-26): no behaviour change. Three v48 lines ran past 120 columns and took the
#       §18.3 8.1.8 count 287 -> 290; wrapped them rather than re-baselining, because a
#       re-baseline would hide the next one.
#   v48 (2026-11-26): TWO GATES IN v46 THAT COULD NEVER PASS, both found by opening a real
#       offline window instead of reasoning about one. (1) `memory promote --json` emits NO `ok`
#       field -- keys are workspaceDir, storePath, lockPath, audit, candidates[, apply] -- so
#       `.ok == true` was false on every SUCCESSFUL run and would have reported 14 of 14 lanes
#       FAILED while MEMORY.md was being written correctly. (2) A working offline promote still
#       prints `gateway secrets.resolve unavailable ...; resolved command secrets locally`, and
#       the probe refused on the first half, so the window never opened. The success spelling
#       is now the second half. The write is proven by MEMORY.md's sha, and "nothing qualified"
#       is reported apart from FAILED because it is a threshold, not a fault: measured this day,
#       every lane's best candidate scores below the 0.75 default.
#   v47 (2026-11-26): three fixes found by running v46's own new suite.
#     (a) __oc_purge_stderr printed a bare newline for an EMPTY body, so a refusal whose
#         CLI said nothing prepended a blank line to the delete report and the report's
#         own regression test failed on noise rather than on a count. An empty body now
#         reports nothing.
#     (b) The v46 swallow markers were written at explanatory length and took the §18.3
#         8.1.8 count 287 -> 294 (markers are code lines for that counter). Shortened to
#         classify the same sites inside 120 columns; 8.1.8 is back at its baseline.
#     (c) tests/unit/09c-purge-scope.bats stubbed `openclaw()` while every call is wrapped
#         in `timeout`, which is an EXTERNAL binary and resolves `openclaw` via PATH, so
#         the stub was never consulted and three cases ran the real CLI. The suite now
#         stubs `timeout` in the cases that need it; 26/26 pass, and through the pytest
#         bridge too (was 3 failed).
#   v45 (2026-11-25): memory-first purge.  The reset used to empty every agent main before
#     any memory had been promoted, so a purge could destroy the only copy of what an agent
#     had learned.  Order is now: (i) online per-agent `session-backfill --apply`, verified
#     durable, which gates whether that agent may be reset at all (the gate skips the agent,
#     not the run, so one bad lane cannot leave the fleet half-purged); (ii) ONE offline
#     window running `memory promote --apply` for the whole fleet, which is the only context
#     in which promote is admitted; (iii) the resets, which need the Gateway back because
#     they are RPC.  The window restores the Gateway on a trap and verifies at the predicate
#     (`openclaw health`), never at systemd's `active` word.
#   v46 (2026-11-26): the 2026-11-25T23:20Z run was measured against its own intent and five
#     defects were found, each with a command behind it (reports/2026-11-26-oc-purge-plan.md).
#     (1) ORDER, and promote cannot run at all on this box: online `memory.cli` refuses
#     "requires exclusive offline state ownership"; offline it cannot resolve its secret
#     ("gateway secrets.resolve unavailable (ECONNREFUSED)", 14/14 lanes).  Promote ran FIRST,
#     before any backfill, and promoted nothing -- MEMORY.md untouched in all 14.  The window
#     now runs AFTER the flush pass and exports the unit EnvironmentFile so the secret can
#     resolve locally; if it still cannot, the run says "promote DID NOT RUN" and counts it.
#     (2) THE GATE COULD NOT FAIL: a parse failure yielded candidateCount 0, and "0 candidates"
#     returned 0 (pass) -- 13 of 14 lanes passed on that arm.  It now asserts `.ok == true`
#     FIRST, reads `stagedEntries`, and treats an unparsed or error body as a FAILURE.
#     (3) RESET AND DELETE POPULATIONS: the reset loop walked roster UNION stores; the delete
#     handed the CLI only roster keys, so 21 `:run:` rows were reset-pending and undeletable.
#     (4) ONE REFUSED KEY FAILED THE FLEET: the delete was a single `sessions delete` over 21
#     keys; the CLI refused one, the batch failed, and every cron-run transcript stayed.  Now
#     per agent, so a refusal is that agent's failure and the rest still land.
#     (5) THE VERIFY ARM READ THE ROSTER, which omits exactly the rows in question -- it read 0
#     while 21 `:run:` rows sat in the stores.  The read-back now counts the STORES too.
#   v44 (2026-11-11): one canonical version line; the historical entries below
#     are changelog only, so the loader sums this file once (inspection 13.4.3).
#   v43 (2026-11-01): the dispatcher's help lines for `ms` and `sync-models` describe what
#   those commands now do — `oc ms` lists provider endpoints (no OpenRouter scan), and
#   `oc sync-models` refreshes the hosted model catalog.
#   v42 (2026-11-01): comment-only.  Every `return N` the `oc token` resolver emits now
#   names its meaning at the line, because the §18.3 9.7 counter counted all seven as
#   unexplained and the committed baseline was seven below the tree.
#   v41 (2026-11-01): new `oc token` — prints the gateway token and copies it to the
#   Windows clipboard.  It RESOLVES `gateway.auth.token` rather than reading it as a
#   string: since 2026-11-01 12:12 the value is a SecretRef ({source:"store", id:
#   OPENCLAW_GATEWAY_TOKEN}), so the old `node -e require(...).gateway.auth.token`
#   one-liner would print an object.  Handles a plaintext string and env/store refs.
#   v40 (2026-11-01): the no-arg `oc` reference now names `export-keys-nas`
#   (the case statement already routed it — the printed reference never did).
#   v39 (2026-10-30): three §18.3 counters rose with v37/v38 and nothing re-baselined them,
#   so the pre-push ratchet refused every push from this checkout — a gate doing its job on a
#   style debt, not on the fix. Fixed the three rather than re-baselining: two __tac_info calls
#   wrapped under 120 columns, a comment directly above `xo` (the definition had a blank line,
#   which the counter reads as unattributed), and `return 4` in the tombstone path named, since
#   a code other than 0/1 with no comment on the line is unreadable to the next editor.
#   v38 (2026-10-29): corrects v37's third point, which claimed a tombstoned main simply
#   cannot be reset.  Measured on a live gateway the same day: `sessions.reset` IS allowed
#   when `allowRestartTombstoneReplacement === true && !entry.providerReview`
#   (session-work-start, 2026.10.10-beta.4), and the reset service passes that flag only
#   when `entry.archivedAt === undefined`.  So the deadlock is exactly the entry that is
#   BOTH archived and tombstoned: it can never satisfy the condition, while the error's own
#   advice ("Use /new or /reset") fails the same way.  `sessions.patch {archived:false}`
#   THEN `sessions.reset`, in that order, cleared four wedged mains (doctor 4 -> 0) — the
#   ordering __oc_purge_reset_main already performs, now pinned by a test.  `sessions.recover`
#   remains the fallback when reset is still refused; it starts a successor and leaves the
#   tombstone set (rc 4, reported as such, never as a repair).
#   v37 (2026-10-29): `oc purge` names three things it used to get wrong.  (1) The dry run
#   read ${OC_PURGE_RESET_MAIN-hal} while the real run read ${OC_PURGE_RESET_MAIN-all}, so
#   with the variable UNSET the preview named one main and the run reset all fourteen; both
#   arms now call `__oc_purge_reset_scope`, and the dry run lists every key it would reset.
#   (2) Nothing counted unreadable stores, so a run that could not read them printed
#   "Purge Complete" over its own errors — measured 2026-10-29 with sqlite3 absent, 14
#   unreadable stores, rc 0.  `__oc_purge_store_census` now refuses BEFORE previewing or
#   deleting, because a key list built on an unreadable store understates the blast radius.
#   (3) A main left TOMBSTONED by a restart had no route out of purge.  The refusal it hits
#   is narrower than first recorded — v38 below supersedes this paragraph.
#   v36 (2026-10-24): `xo` WAITS for the stop instead of sampling it once — measured live,
#   it read the unit as `activating` while its own stop sat queued behind an auto-restart,
#   printed "the stop did not take" and exited 1, and the unit was `inactive` 30 s later.
#   `__oc_wait_gateway_gone` (09a) is bounded by the unit's own TimeoutStopUSec and prints
#   its progress; the [NOT RUNNING] row is now a read-back too, not an echo of the pre-stop
#   probe (a start job can land between the two).
#   v35 (2026-10-24): the purge resets EVERY agent's main, not only the configured one
#   (owner's call: "both"), and it narrates its three slow phases — enumeration+delete,
#   reset, prune — because ~2-3 minutes of silence read as a freeze.  `OC_PURGE_RESET_MAIN`
#   still narrows the reset to one agent when set; unset/`all` means every main.
#   v34 (2026-10-23): `xo` names the fleet lanes still running after it stops the owned LLM.
#   `model stop` protects lanes by design, so "[STOPPED]" was true of one server and read as
#   the whole box; the lanes are now reported, never stopped here.
#   v33 (2026-10-23): `oc purge` NEVER stops or restarts the gateway.  Its sessions/ holds
#   only the archives `sessions delete` wrote, each named by an `archive_name` row, so the
#   blanket clear ORPHANED those rows — measured: hal/finn/juno each held one file matching
#   one row, while `del` held zero files and one row.  The stop/start is gone (the delete
#   and the reset run over RPC), a SERVING gateway is required before anything is deleted
#   and started only when it does not answer, and the clear is an ORPHAN-ONLY prune that
#   keeps cold/ and keeps any file whose store cannot be read.
#   v32 (2026-10-23): the purge WAITS for the restarted gateway to answer RPC instead of
#   sampling it once.  Measured live: a restart took 38.1 s to log `http server listening`,
#   but step 4b probed once with the CLI's 10 s default and refused a gateway that was
#   still starting ("gateway timeout after 10000ms") — after the session dirs had already
#   been cleared.  The wait is bounded (OC_PURGE_HEALTH_S, default 300 s, polled every
#   OC_PURGE_HEALTH_STEP_S) and prints progress; its refusal names the partial state.
#   v32 (2026-10-23): the purge REFUSES before it stops a gateway whose own last shutdown
#   did not complete.  Read from the journal: every one of today's four stops settled its
#   work drain in <=20 s and then sat in `shutdown.gateway-close` past TimeoutStopUSec with
#   close steps still pending, so systemd SIGKILLed it, the state DB stayed in offline
#   maintenance and the next start was refused — a purge would have left the gateway DOWN
#   with the session dirs already cleared (step 2 runs before the start).  The self-kill
#   bound is also derived from the unit's TimeoutStopUSec (+10 s), not a flat 120 s, which
#   fired 210 s INSIDE the budget the unit was given for a drain doing real work.
#   v30 (2026-10-23): a shutdown that overruns is KILLED and held down instead of being
#   fought poll-by-poll: live, the drain hung ~5 min, systemd SIGKILLed it, Restart=always
#   brought it back, and the loop spent the rest of the bound replacing starts.  The
#   replacement line is also throttled — unthrottled it printed every second and buried the
#   progress rows.
#   v29 (2026-10-23): the reset/patch params use `key`, not `sessionKey`.  Measured live:
#   sessions.reset rejected {"sessionKey":...} with "must have required property 'key'".
#   The witness asserts the param NAME, because a mock that accepts any shape proves nothing.
#   v28 (2026-10-23): the restart replacement uses `systemctl stop --no-block`, not
#   `--job-mode=replace`.  Measured: the latter blocked 30 s (rc=124) behind the pending
#   auto-restart and changed nothing, so every poll stalled and the purge looked frozen.
#   v27 (2026-10-23): the replacement prints systemctl's OWN refusal.  Live, the loop
#   printed only "refused" every poll, which is undiagnosable; a discarded diagnostic
#   stream is the defect, so the helper captures it and the caller no longer prints a
#   second generic line.
#   v26 (2026-10-23): the gone-wait prints its state and time left every 15 s.  A live run
#   sat silent for minutes and read as "frozen"; silence is not progress.  The interval is
#   a seam (OC_PURGE_PROGRESS_S) so the witness does not sleep.
#   v25 (2026-10-23): the purge's wait now REPLACES a queued restart while it waits.  The
#   loop used to only observe, so a `Restart=always` start (queued when systemd SIGKILLs a
#   unit that overran TimeoutStopUSec) always won and the purge always refused.  The
#   refusal message also names the real bound (it still said 120 after the bound became 360).
#   v24 (2026-10-23): purge proves the gateway ANSWERS RPC before touching the store.
#   Measured live: __so_start_gateway printed ONLINE (port 18789) and every openclaw call
#   then timed out at 30 s, so `sessions delete` could not land and the purge reported a
#   FAILED store with the rows still there.  A port is not a server.
#   v23 (2026-10-23): the purge's gone-wait bound is 360 s, not 120 — the unit's own
#   TimeoutStopUSec is 5min 30s, and a normal drain (queueSize=6, agentRuns=3) was
#   refused at 120 s.  `__oc_gateway_gone` no longer reads our own stop job as a return.
#   v22 (2026-10-23): `oc purge` now names the three things it used to overstate.  CRON
#   sessions are KEPT (Wayne, 2026-10-23) and counted, so the roster read-back ignores them
#   or every purge would fail over rows it deliberately kept.  Each agent's MAIN is kept, and
#   every agent main (OC_PURGE_RESET_MAIN; unset = all) is RESET through the gateway RPC
#   (`sessions.patch {archived:false}` then `sessions.reset`, both with expectedSessionId) so
#   it comes back empty — `sessions delete` refuses a main.  A main whose recovery tombstone
#   points at a successor the store no longer holds is REPAIRED the same way; purge deletes
#   that successor class, so without this it would manufacture the tombstone it leaves behind.
#   Read-backs are from the store (archivedAt and mainRestartRecovery gone), never the RPC's
#   own ok.  Bounded CLI calls carry `-k` because the CLI ignores SIGTERM.
#   v21 (2026-10-18): the purge's `timeout … openclaw` calls carry `-k` (10 s for a read,
#   15 s for the delete).  The CLI ignores SIGTERM — measured on `gateway stop` — so a
#   plain timeout could wait forever on a hung CLI.
#   v20 (2026-10-18): a purge with any failed step exits NON-ZERO.  The live run printed
#   "2 FAILED" and returned 0, so the caller could not tell that it had failed.
#   v19 (2026-10-18): a sessions dir with NO cold/ is still removed whole.  The cold/
#   guard must not leave an empty sessions/ behind, which would make the directory purge
#   a no-op on every agent that has no cold archive.
#   v18 (2026-10-18): the session-dir purge KEEPS `cold/`, because the store holds a row
#   per cold archive.  Measured: 110 rows pointed at files already removed by earlier
#   purges, and the usage-cost refresh failed on every one.  Rows are deleted through
#   the CLI; the files they name must outlive the pass that clears the directories.
#   v17 (2026-10-18): `oc purge` never sends a MAIN session to `sessions delete`.
#   Measured live: the CLI refuses it ("Cannot delete the main session"), and one
#   refused key fails the whole batch — so the first live purge deleted the non-main
#   sessions but reported the store delete as FAILED.  Mains are now counted and
#   reported as KEPT ("use /reset in that chat"), the batch carries only non-main keys,
#   and the roster read-back counts non-main rows so a correct purge is not a failure.
#   v16 (2026-10-18): `oc purge` resets the session STORES, not just the directories.
#   Measured: 47 sessions across 14 agents lived in agent/openclaw-agent.sqlite while the
#   deleted dirs held two archives; a tombstoned WhatsApp session ('failed', absent from
#   the roster) kept a poison retry loop, and a missing cold archive broke the usage-cost
#   refresh on every pass.  It now deletes every stored session (main included) through
#   `sessions delete`, restarts the gateway, and reads the roster back; --dry-run no
#   longer stops the gateway.
# ==============================================================================
# 09c-oc-core
# ==============================================================================
# @modular-section: openclaw
# @depends: constants, design-tokens, ui-engine, hooks, oc-gateway
# @uses: llm-runtime
# @exports: xo, oc, oc-restart, ocstart, ocstop, oc-purge

# Globals assigned by sibling modules at source time, named here instead of
# relying on a file-wide `disable=SC2154` (removed 2026-09-15): shellcheck lints
# each module in isolation and cannot see an assignment made elsewhere, so the
# module declares what it consumes.
#   colours — 03-design-tokens.sh (as `readonly`)
# `:=` assigns ONLY when the variable is unset, so this is a runtime no-op and is
# safe against the `readonly` in 03 (a plain C_Dim="$C_Dim" would abort).
: "${C_Reset:=}"
: "${C_Dim:=}"
: "${C_Error:=}"
: "${C_Success:=}"
: "${C_Highlight:=}"
: "${C_Warning:=}"

# Idempotent include guard: sub-modules are sourced both by their thin
# loader and directly by the profile/env loaders, so run the body once.
[[ -n "${__TAC_MOD_09C_OC_CORE_LOADED:-}" ]] && return 0
__TAC_MOD_09C_OC_CORE_LOADED=1

# `xo` — stop every OpenClaw process this box owns, then report what is still running.
function xo() {
    if [[ "$__TAC_OPENCLAW_OK" != "1" ]]; then
        __tac_info "OpenClaw" "[NOT INSTALLED - cannot stop gateway]" "$C_Error"
        return 1
    fi
    local _svc="openclaw-gateway.service"
    local _was_running=0

    # Hint for AI agents: xo stops but does not restart.
    if [[ -n "${OPENCLAW_AGENT_ID:-}" || -n "${AGENT_MODE:-}" ]]; then
        printf '%s\n' "${C_Warning:-}⚠ xo only stops the gateway. To restart, run: openclaw gateway restart${C_Reset}"
    fi

    # Check if anything is actually running before we try to stop
    # swallow-ok: an unloaded unit reads inactive; __test_port is the second opinion
    if systemctl --user is-active --quiet "$_svc" 2>/dev/null \
        || __test_port "$OC_PORT"
    then
        _was_running=1
    fi

    __oc_safe_gateway_shutdown

    # Also stop the LLM server if running — it holds GPU VRAM and doesn't
    # auto-die with the gateway. Otherwise a subsequent process (e.g.
    # investigator ingest) finds only ~150 MB free and fails to load its
    # embedder.
    if __llm_server_running; then
        printf '%s\n' "${C_Dim}Stopping LLM server ...${C_Reset}"
        # swallow-ok: failure IS the branch condition; the next line reports it
        if ! halt 2>/dev/null; then
            printf '%s\n' "${C_Dim}LLM stop did not land; it may still hold VRAM${C_Reset}"
        fi
    fi

    # The fleet lanes are PROTECTED from `model stop` by design (the watchdog owns them), so
    # name the ones still serving: otherwise "Llama Server [STOPPED]" reads as a whole-box
    # stop while four lanes keep their ports.  Reporting only; stopping them needs the
    # suspend marker and is the operator's call.
    local _lane _lane_state _lanes_up=0
    while read -r _lane _lane_state
    do
        [[ -n "$_lane" ]] || continue
        _lanes_up=$(( _lanes_up + 1 ))
        __tac_info "Llama lane" "[RUNNING — $_lane ($_lane_state)]" "$C_Warning"
    done < <(__llm_lane_rows)
    if (( _lanes_up == 0 ))
    then
        __tac_info "Llama lane" "[none running]" "$C_Dim"
    fi

    if (( _was_running ))
    then
        # The stop is claimed only after it is read back — and the read-back is WAITED for,
        # not sampled once: the stop is queued with --no-block and the unit's own drain
        # budget is TimeoutStopUSec, so a single early read calls an ordinary stop a failure
        # (measured 2026-10-24 19:05 BST: "[STILL RUNNING — the stop did not take]" while the
        # stop sat queued behind an auto-restart; the unit was `inactive` 30 s later and the
        # next run found nothing running).  __oc_wait_gateway_gone is in 09a.
        local _settle=""
        # Nothing was up when xo started, so there is no drain to wait out — only the stop
        # just signalled needs to settle.  A port held by an UNMANAGED process is never
        # going to clear, so it must not cost the drain-sized bound.
        (( _was_running )) || _settle="${OC_XO_SETTLE_S:-30}"
        if __oc_wait_gateway_gone "$_settle"
        then
            __tac_info "Gateway Processes" "[TERMINATED]" "$C_Error"
        else
            __tac_info "Gateway Processes" "[STILL RUNNING — the stop did not take]" "$C_Error"
            return 1
        fi
    else
        # The [NOT RUNNING] row is a READ-BACK too, not an echo of the probe above: a start
        # job can land between that probe and the stop (measured 2026-10-24 19:06:57 BST,
        # openclaw-gateway-guard started the unit a moment after xo's own probe), and the
        # shutdown then signals it — so what is true afterwards is what must be printed.
        if __oc_wait_gateway_gone "${OC_XO_SETTLE_S:-30}"
        then
            __tac_info "Gateway" "[NOT RUNNING]" "$C_Dim"
        else
            __tac_info "Gateway Processes" "[STILL RUNNING — the stop did not take]" "$C_Error"
            return 1
        fi
    fi
}

# ---------------------------------------------------------------------------
# oc — Unified OpenClaw command dispatcher.
# Usage: oc <subcommand> [args...]
# With no arguments, prints available subcommands.
# ---------------------------------------------------------------------------
function oc() {
    local sub="${1:-}"

    # Ensure gateway token is available for CLI commands.
    # Generate a per-install random token on first use if not already
    # configured via OPENCLAW_TOKEN env or ~/.openclaw/secrets.env.
    # This avoids a hardcoded default that would be in source control.
    if [[ -z "${OPENCLAW_TOKEN:-}" ]]
    then
        local _token_file="$HOME/.openclaw/.gateway_token"
        if [[ -f "$_token_file" ]]
        then
            OPENCLAW_TOKEN=$(< "$_token_file")
        else
            mkdir -p "$HOME/.openclaw"
            # Token source is a three-rung fallback: urandom, then openssl, then a timestamp
            # digest. Each rung's failure IS the reason for the next, so none is a silent
            # failure; the third cannot fail. Markers are inline because the scanner attaches
            # a marker only to the line directly below it, and each redirection is on a
            # continued line of its own.
            # swallow-ok: rung 1 of 3; its failure selects rung 2
            OPENCLAW_TOKEN=$(od -An -N16 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n' || \
                             openssl rand -hex 16 2>/dev/null || \  # swallow-ok: rung 2 of 3; rung 3 cannot fail
                             date +%s%N | sha256sum | head -c 32)
            printf '%s' "$OPENCLAW_TOKEN" > "$_token_file"
            chmod 600 "$_token_file"
        fi
    fi
    export OPENCLAW_TOKEN

    # Show help if no subcommand provided
    if [[ -z "$sub" ]]
    then
        printf '%s\n' "${C_Highlight}oc — OpenClaw Command Reference${C_Reset}"
        printf '%s\n' ""
        printf '%s\n' "${C_Highlight}Gateway${C_Reset}"
        printf '  %-20s %s\n' "restart"      "Full gateway restart: stop, wait, start"
        printf '  %-20s %s\n' "gs"           "Gateway deep health probe"
        printf '  %-20s %s\n' "status"       "Show detailed status (--all)"
        printf '  %-20s %s\n' "health"       "Ping gateway HTTP /api/health"
        printf '  %-20s %s\n' "tail"         "Live-tail gateway logs (Ctrl-C to stop)"
        printf '  %-20s %s\n' "v"            "Print OpenClaw CLI version"
        printf '  %-20s %s\n' "update"       "Update OpenClaw CLI to latest"
        printf '  %-20s %s\n' "tui"          "Launch the interactive terminal UI"
        printf '%s\n' ""
        printf '%s\n' "${C_Highlight}Agents & Sessions${C_Reset}"
        printf '  %-20s %s\n' "start"        "Dispatch an agent turn (-m '<msg>')"
        printf '  %-20s %s\n' "stop"         "Delete an agent by ID (--agent <id>)"
        printf '  %-20s %s\n' "agent-turn"   "Alias for start"
        printf '  %-20s %s\n' "mem-index"    "Rebuild OpenClaw vector memory index"
        printf '  %-20s %s\n' "memory-search" "Semantic search over stored memories"
        printf '  %-20s %s\n' "purge"        "Reset sessions (mains/cron kept); empty hal main"
        printf '%s\n' ""
        printf '%s\n' "${C_Highlight}Config & Logs${C_Reset}"
        printf '  %-20s %s\n' "conf"         "Open openclaw.json in VS Code"
        printf '  %-20s %s\n' "config"       "Get/set config keys (get|set|unset)"
        printf '  %-20s %s\n' "token"        "Print the gateway token and copy it to the clipboard"
        printf '  %-20s %s\n' "env"          "Dump all OC and LLM env variables"
        printf '  %-20s %s\n' "keys"         "List Windows API keys bridged to WSL"
        printf '  %-20s %s\n' "ms"           "List provider endpoints and keys"
        printf '  %-20s %s\n' "doc-fix"      "Run doctor --fix in a Gateway window"
        printf '  %-20s %s\n' "log-dir"      "cd to the OpenClaw logs folder"
        printf '  %-20s %s\n' "logs"         "Open runtime log in VS Code"
        printf '  %-20s %s\n' "sec"          "Deep security audit"
        printf '  %-20s %s\n' "docs"         "Search OpenClaw documentation"
        printf '  %-20s %s\n' "cache-clear"  "Wipe /dev/shm telemetry caches"
        printf '  %-20s %s\n' "diag"         "5-point check: doctor, gw, models, env, logs"
        printf '  %-20s %s\n' "doctor-local" "Validate local gateway + llama.cpp path end-to-end"
        printf '  %-20s %s\n' "restart-check" "Can WSL restart now? Names what would be interrupted"
        printf '  %-20s %s\n' "failover"     "Cloud LLM fallback (on|off|status)"
        printf '  %-20s %s\n' "refresh-keys" "Re-import Windows API keys; sync SecretRefs"
        printf '  %-20s %s\n' "export-keys-nas" "Export bridged API keys to the NAS"
        printf '  %-20s %s\n' "rotate-secrets" "Rotate checklist + optional bash log sanitization"
        # 'trust-sync' command removed
        printf '%s\n' ""
        printf '%s\n' "${C_Highlight}Data & Extensions${C_Reset}"
        printf '  %-20s %s\n' "wk"           "cd to OpenClaw workspace directory"
        printf '  %-20s %s\n' "root"         "cd to OpenClaw root directory"
        printf '  %-20s %s\n' "backup"       "Snapshot workspace + agents to ZIP"
        printf '  %-20s %s\n' "restore"      "Restore from most recent backup ZIP"
        printf '  %-20s %s\n' "cron"         "Scheduled tasks (list|add|runs)"
        printf '  %-20s %s\n' "skills"       "List installed/eligible skill modules"
        printf '  %-20s %s\n' "plugins"      "Manage plugins (list|doctor|enable|disable)"
        printf '  %-20s %s\n' "usage"        "Token and cost usage stats (default: 7d)"
        printf '  %-20s %s\n' "channels"     "Messaging channels (list|status|logs)"
        printf '  %-20s %s\n' "browser"      "Browser automation (status|start|stop)"
        printf '  %-20s %s\n' "nodes"        "Compute nodes (status|list|describe)"
        printf '  %-20s %s\n' "sandbox"      "Code sandboxes (list|recreate|explain)"
        printf '%s\n' ""
        printf '%s\n' "${C_Highlight}LLM Integration${C_Reset}"
        printf '  %-20s %s\n' "local-llm"    "Register local llama.cpp as provider"
        printf '  %-20s %s\n' "sync-models"  "Refresh OpenClaw's hosted model catalog"
        printf '%s\n' ""
        printf '%s\n' "${C_Highlight}Tools${C_Reset}"
        printf '  %-20s %s\n' "unittest"     "Run OpenClaw structural + protocol unit tests"
        printf '  %-20s %s\n' "g"            "Launch knowledge graph server in browser"
        return 0
    fi
    shift

    # Security: Use whitelist approach for subcommand validation
    # Only allow known subcommands matching pattern: lowercase letters, digits, hyphens
    if [[ ! "$sub" =~ ^[a-z][-a-z0-9]*$ ]]
    then
        __tac_info "SECURITY" "[INVALID SUBCOMMAND: $sub]" "$C_Error"
        return 1
    fi

    case "$sub" in
        # Gateway
        restart)       oc-restart "$@" ;;
        gs)            ocgs "$@" ;;
        status)        oc-status "$@" ;;
        stat)          oc-status "$@" ;;  # Legacy alias
        health)        oc-health "$@" ;;
        tail)          oc-tail "$@" ;;
        v)             ocv "$@" ;;
        update)        oc-update "$@" ;;
        tui)           oc-tui "$@" ;;
        # Agents & Sessions
        start)         ocstart "$@" ;;
        stop)          ocstop "$@" ;;
        agent-turn)    ocstart "$@" ;;
        agent-use)     oc-agent-use "$@" ;;
        agent-usage)   oc-agent-use "$@" ;;
        mem-index)     mem-index "$@" ;;
        memory-search) oc-memory-search "$@" ;;
        purge)         # A TURN'S LANE HINT SURVIVES; A DAEMON-WIDE ONE DOES NOT (v58).
                       # QWEN_CODE_AGENT_ID is exported by the host that runs the tool shell, and
                       # `oc purge` NEEDS it: measured 2026-12-01, a turn's shell carried it (and
                       # the `qwen serve` on this box does not), and without reading it the
                       # command could only ever print "name the lane" -- it already knew it.
                       # What is dropped is the export a SERVER hands every exec that has no lane
                       # of its own: `qwen serve` sets the id on the shells it spawns, so a
                       # teammate's lease must not be read as this shell's driver.  The rule is
                       # the one the rest of this file keeps -- a lane name is trusted only with
                       # its identity, and an id with no session attached to it is no identity.
                       # The declaration OC_PURGE_SELF_AGENT="" is honoured (no lane here).
                       if [[ -z "${QWEN_CODE_SESSION_ID:-}" ]]
                       then
                           QWEN_CODE_AGENT_ID=
                       fi
                       oc-purge "$@" ;;
        # Config & Logs
        conf)          occonf "$@" ;;
        config)        oc-config "$@" ;;
        token)         oc-token "$@" ;;
        env)           oc-env "$@" ;;
        keys)          ockeys "$@" ;;
        ms)            ocms "$@" ;;
        doc-fix)       ocdoc-fix "$@" ;;
        log-dir)       ologs "$@" ;;
        logs)          oclogs "$@" ;;
        sec)           oc-sec "$@" ;;
        docs)          oc-docs "$@" ;;
        cache-clear)   oc-cache-clear "$@" ;;
        diag)          oc-diag "$@" ;;
        restart-check) oc-restart-check "$@" ;;
        doctor-local)  oc-doctor-local "$@" ;;
        failover)      oc-failover "$@" ;;
        refresh-keys)  oc-refresh-keys "$@" ;;
        export-keys-nas) oc-export-keys-nas "$@" ;;
        rotate-secrets) oc-rotate-exposed-secrets "$@" ;;
        # trust-sync removed
        # Data & Extensions
        wk)            owk "$@" ;;
        root)          ocroot "$@" ;;
        backup)        oc-backup "$@" ;;
        restore)       oc-restore "$@" ;;
        cron)          oc-cron "$@" ;;
        skills)        oc-skills "$@" ;;
        plugins)       oc-plugins "$@" ;;
        usage)         oc-usage "$@" ;;
        channels)      oc-channels "$@" ;;
        browser)       oc-browser "$@" ;;
        nodes)         oc-nodes "$@" ;;
        sandbox)       oc-sandbox "$@" ;;
        # LLM Integration
        local-llm)     oc-local-llm "$@" ;;
        sync-models)   oc-sync-models "$@" ;;
        # Tools
        unittest)      "$HOME/.openclaw/workspace/unit-test/run-all-tests.sh" ;;
        g)             oc-kgraph "$@" ;;
        *)
            printf '%s\n' "${C_Error}Unknown subcommand:${C_Reset} $sub"
            printf '%s\n' "${C_Dim}Run 'oc' with no arguments for a list of commands.${C_Reset}"
            return 1
            ;;
    esac
}

# ---------------------------------------------------------------------------
# oc-token — Print the gateway token and copy it to the Windows clipboard.
# `gateway.auth.token` is resolved, not read raw: it is a plaintext string in older
# configs, and a SecretRef since 2026-11-01 12:12 ({source:"store", id:
# OPENCLAW_GATEWAY_TOKEN}), for which `openclaw config get` redacts the value and
# `openclaw secrets store get` refuses (secret-kind entries are write-only).  The env
# branch reads the gateway's own EnvironmentFile; the store branch reads the team-scoped
# row out of the state DB read-only.  Exit 1 on an unresolvable token or a refused copy.
# ---------------------------------------------------------------------------
function oc-token() {
    local cfg="${OPENCLAW_CONFIG_PATH:-$HOME/.openclaw/openclaw.json}"
    local token rc=0
    token=$("${TAC_PYTHON:-python3}" - "$cfg" <<'PY'
import json
import os
import sqlite3
import sys


def main() -> int:
    cfg_path = sys.argv[1]
    try:
        with open(cfg_path, encoding="utf-8") as fh:
            cfg = json.load(fh)
    except OSError:
        return 2   # 2 = the gateway config could not be read
    except ValueError:
        return 3   # 3 = the gateway config is not valid JSON
    ref = ((cfg.get("gateway") or {}).get("auth") or {}).get("token")
    if isinstance(ref, str):
        sys.stdout.write(ref)
        return 0
    if not isinstance(ref, dict):
        return 4   # 4 = gateway.auth.token is neither a resolved string nor a reference object
    source, name = ref.get("source"), ref.get("id")
    if source == "env" and name:
        value = os.environ.get(name)
        if value is None:
            for filename in ("gateway.systemd.env", ".env"):
                full = os.path.join(os.path.expanduser("~/.openclaw"), filename)
                try:
                    with open(full, encoding="utf-8") as fh:
                        for line in fh:
                            if line.startswith(name + "="):
                                value = line.rstrip("\n").split("=", 1)[1]
                                break
                except OSError:
                    continue
                if value is not None:
                    break
        if value:
            sys.stdout.write(value)
            return 0
        return 5   # 5 = the referenced env var is unset and absent from the fallback env files
    if source == "store" and name:
        db = os.environ.get("OPENCLAW_STATE_DB") or os.path.expanduser(
            "~/.openclaw/state/openclaw.sqlite"
        )
        try:
            con = sqlite3.connect(f"file:{db}?mode=ro", uri=True, timeout=2.0)
            row = con.execute(
                "select value from secret_store_entries "
                "where scope_kind='team' and name=? and deleted_at_ms is null "
                "order by updated_at_ms desc limit 1",
                (name,),
            ).fetchone()
            con.close()
        except sqlite3.Error:
            return 6   # 6 = the state DB could not be opened or queried
        if row and row[0]:
            value = row[0].decode("utf-8", "replace") if isinstance(row[0], bytes) else row[0]
            sys.stdout.write(value)
            return 0
        return 7   # 7 = the store holds no live entry for that name
    return 8   # 8 = the ref's source is neither "env" nor "store"


sys.exit(main())
PY
) || rc=$?
    if [[ $rc -ne 0 || -z "$token" ]]
    then
        __tac_info "Token" "[could not resolve gateway.auth.token (rc=$rc)]" "$C_Error"
        return 1
    fi
    printf '%s\n' "$token"
    local clip=""
    if command -v clip.exe >/dev/null
    then
        clip="clip.exe"
    elif [[ -x /mnt/c/Windows/System32/clip.exe ]]
    then
        clip="/mnt/c/Windows/System32/clip.exe"
    fi
    if [[ -n "$clip" ]] && printf '%s' "$token" | "$clip"
    then
        __tac_info "Clipboard" "[gateway token copied]" "$C_Success"
        return 0
    fi
    __tac_info "Clipboard" "[COPY FAILED - clip.exe unavailable or refused]" "$C_Error"
    return 1
}

# ---------------------------------------------------------------------------
# oc-restart — Restart the OpenClaw gateway (systemd-managed service).
# Now uses the native OpenClaw CLI restart for reliability.
# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# oc-restart-check — "can I restart WSL now?", and what would be interrupted.
#
# Thin wrapper: the probe is Python (it reads /proc and nvidia-smi and needs no shell), and
# its EXIT CODE is the answer — 0 safe, 1 not safe, 2 could not measure.  The status is
# passed through deliberately, and never polished into a zero: `oc restart-check && sudo
# shutdown` has to be safe to type, so an unreadable card must not read as a free one.
# ---------------------------------------------------------------------------
function oc-restart-check() {
    local _py="${TAC_PYTHON:-python3}"
    "$_py" "$TACTICAL_REPO_ROOT/scripts/oc-restart-check.py" "$@"
}

# oc-restart — restart the OpenClaw gateway (systemd-managed service).  Its rationale block
# is the comment above oc-restart-check, which was inserted between that block and this
# definition - so this line keeps every function here with a comment directly above it.
function oc-restart() {
    if [[ "$__TAC_OPENCLAW_OK" != "1" ]]; then
        __tac_info "OpenClaw" "[NOT INSTALLED - cannot restart gateway]" "$C_Error"
        return 1
    fi
    __oc_safe_gateway_shutdown
    openclaw gateway start "$@"
}

# ---------------------------------------------------------------------------
# ocstart — Send an agent turn to OpenClaw.
# Usage: ocstart --message "<message>" [--to <E.164>] [--agent <id>]
# ---------------------------------------------------------------------------
function ocstart() {
    if [[ -z "$*" ]]
    then
        printf '%s\n' "${C_Dim}Usage:${C_Reset} oc start --message \"<message>\" [--to <E.164>] [--agent <id>]"
        printf '%s\n' "${C_Dim}  --message     Message body for the agent (required)${C_Reset}"
        printf '%s\n' "${C_Dim}  --to          Recipient number in E.164 format${C_Reset}"
        printf '%s\n' "${C_Dim}  --agent       Agent ID to target${C_Reset}"
        printf '%s\n' "${C_Dim}  --session-id  Explicit session ID${C_Reset}"
        printf '%s\n' "${C_Dim}  --thinking    Thinking level (off|minimal|low|medium|high|xhigh)${C_Reset}"
        return 1
    fi
    openclaw agent "$@"
}

# ---------------------------------------------------------------------------
# ocstop — Delete / stop an agent.
# Usage: ocstop --agent <id>
# ---------------------------------------------------------------------------
function ocstop() {
    if [[ -z "$*" ]]
    then
        printf '%s\n' "${C_Dim}Usage:${C_Reset} oc stop --agent <id>"
        printf '%s\n' "${C_Dim}  --agent  Agent ID to stop (required)${C_Reset}"
        printf '%s\n' "${C_Dim}  Tip: run 'oa' to list agents${C_Reset}"
        return 1
    fi
    openclaw agents delete "$@"
}

# __oc_purge_classify_key — ONE classifier, so the preview, the reset scope and the delete
# batch cannot disagree about what a key is.  Echoes exactly one of:
#   main   / cronjob / cronrun / subagent / ephemeral
#
# WHY THIS EXISTS (2026-11-25, Wayne: "i don't think it works properly").  The delete filter
# was `grep -vE '(:main$|:cron:)'`, a substring test on the WHOLE key.  A cron RUN session is
# `agent:<a>:cron:<job>:run:<id>`; it contains `:cron:` and so was KEPT -- permanently, because
# nothing else ever reaches it.  Measured on this box the same day: 21 cron-run sessions across
# 14 agents, of which sarah alone held 12.  Those are the rows that make a "fresh start" not
# fresh, and they accumulate one per failed or slow automation run forever.
#
# The distinction the substring test cannot make is exactly the one that matters:
#   cronjob  = agent:<a>:cron:<job-id>            the automation's OWN session. KEPT (owner's
#                                                  call 2026-10-23: cron is automation state).
#   cronrun  = agent:<a>:cron:<job-id>:run:<id>   one execution. DELETED -- the run is over and
#                                                  its transcript is history, not state.
# Sub-agent sessions are DELETED too (Wayne's requirement 2026-11-25).  None exist on this box
# at the time of writing, so the arm is written from the shape rather than observed -- and it is
# ordered BEFORE the cron arms because a sub-agent spawned by a cron job is both, and the
# narrower meaning wins.
function __oc_purge_classify_key() {
    local _k="${1:-}"
    [[ -n "$_k" ]] || { printf 'ephemeral\n'; return 0; }
    # A sub-agent/spawn key, whether or not a cron job parented it.
    if [[ "$_k" =~ :(subagent|sub|spawn|child)(:|$) ]] || [[ "$_k" == *":sub:"* ]]
    then
        printf 'subagent\n'; return 0
    fi
    # Cron RUN: a trailing `:run:<uuid>` under a cron job id. Anchored to the end so the job's
    # own session (which has no `:run:`) is not caught.
    if [[ "$_k" =~ ^agent:[^:]+:cron:[^:]+:run:[^:]+$ ]]
    then
        printf 'cronrun\n'; return 0
    fi
    if [[ "$_k" == *":main" ]]
    then
        printf 'main\n'; return 0
    fi
    if [[ "$_k" == *":cron:"* ]]
    then
        printf 'cronjob\n'; return 0
    fi
    printf 'ephemeral\n'
}

# __oc_purge_delete_keys — the keys this command will DELETE, derived ONCE from the union of
# the CLI roster and every agent store.  Preview and batch both call this, so the dry run
# cannot list a set the real run does not perform (the defect its own v37 notes claim fixed
# for the reset scope only).
function __oc_purge_delete_keys() {
    local _key
    while IFS= read -r _key
    do
        [[ -n "$_key" ]] || continue
        case "$(__oc_purge_classify_key "$_key")" in
            main|cronjob) : ;;                 # kept; main is reset instead
            *)            printf '%s\n' "$_key" ;;
        esac
    done < <(__oc_purge_session_keys)
}

# __oc_purge_memory_flush — distill an agent's session history into durable memory BEFORE its
# main is reset, and PROVE something survived that outlives the transcript.  Returns 0 on a
# verified flush, 1 on failure.
#
# WHY THIS EXISTS (Wayne, 2026-11-25): "this should save key facts to memory, completely clear
# agent main sessions so nothing is in them".  Measured the same day, the purge had NO memory
# step at all -- grep -icE 'memory|distill|flush|persist' over oc-purge and its four helpers
# returned 0.  It reset mains to empty and relied on the agent having already written things
# down, which is a hope, not a control: anything said in a main and not yet written was
# destroyed.  A purge that cannot show it preserved context must not clear it.
#
# NO NEW EXTRACTION IS INVENTED HERE; the two existing commands do different jobs and only one
# of them can run while the gateway serves:
#   openclaw memory session-backfill --apply   ONLINE.  Distils retained transcript history into
#       staged candidates in the agent store's memory_index_* tables and writes DREAMS.md diary
#       entries.  Those live OUTSIDE the session tables, so they survive sessions.reset and are
#       the durable artefact this gate verifies.
#   openclaw memory promote --apply            OFFLINE-ONLY.  It refuses while the Gateway owns
#       the state root ("requires exclusive offline state ownership"), and oc-purge NEVER stops
#       the gateway by design (v33).  So promotion into MEMORY.md cannot happen here; it is
#       DEFERRED to the next offline maintenance window and SAID SO, rather than papered over.
#       Measured 2026-11-25: the refusal is a clean cli_error, not a corruption.
#
# THE PROOF IS A COUNT AND A HASH, NOT AN EXIT CODE (rule: "a success code is not a success").
# memory_index_sources rows and the DREAMS.md hash are read before and after.  The flush passes
# when the backfill ran AND at least one of: the index grew, DREAMS.md changed, or the backfill
# reported zero candidates (history already distilled -- backfill is idempotent, measured: a
# second --apply over processed days returns days:[] candidateCount 0).  Anything else refuses.
# __oc_purge_backfill_parse — read ONE session-backfill capture, or refuse it.
#
# WHY THIS IS ITS OWN FUNCTION (v69).  The capture carries `[secrets]` chatter ahead of the JSON
# (v50), so the body starts at the first line that begins with `{`; a body carrying `error`, or
# one without `applied`, is not a success even when the CLI exited 0 (v46/v50).  The loop that
# drains a large agent needs the SAME judgement at every chunk, and a second copy is the drift
# this file has already paid for.  Publishes three counts for its caller:
#   _OC_BF_CANDS   candidates this chunk reported (-1 when unreadable; the caller refuses)
#   _OC_BF_STAGED  staged entries this chunk reported
#   _OC_BF_DAYS    days this chunk covered (0 = no unprocessed day is left, the loop's stop)
# Returns 0 on a success body, 1 otherwise.
function __oc_purge_backfill_parse() {
    local _agent="${1:?__oc_purge_backfill_parse needs an agent id}"
    local _capture="$2"
    _OC_BF_CANDS=-1
    _OC_BF_STAGED=0
    _OC_BF_DAYS=0
    local _bj
    _bj=$(printf '%s\n' "$_capture" | sed -n '/^{/,$p')
    if printf '%s' "$_bj" | jq -e '.error != null' >/dev/null 2>&1 \
        || ! printf '%s' "$_bj" | jq -e 'has("applied")' >/dev/null 2>&1
    then
        __tac_info "Memory" \
            "[$_agent: session-backfill body is not a success - refusing its RESET]" "$C_Error"
        __oc_purge_stderr "$_capture"
        return 1
    fi
    local _q='.candidateCount // ([.days[]?.candidateCount // 0] | add) // 0'
    # swallow-ok: a failed parse reads -1, and the gate below refuses that as unreadable
    _OC_BF_CANDS=$(printf '%s' "$_bj" | jq -r "$_q" 2>/dev/null)
    # swallow-ok: as above; an unreadable staged count is reported as 0
    _OC_BF_STAGED=$(printf '%s' "$_bj" | jq -r '.stagedEntries // 0' 2>/dev/null)
    # swallow-ok: as above; a body without `days` covered no day the loop can name
    _OC_BF_DAYS=$(printf '%s' "$_bj" | jq -r '(.days // []) | length' 2>/dev/null)
    [[ "$_OC_BF_CANDS" =~ ^[0-9]+$ ]] || _OC_BF_CANDS=-1
    [[ "$_OC_BF_STAGED" =~ ^[0-9]+$ ]] || _OC_BF_STAGED=0
    [[ "$_OC_BF_DAYS" =~ ^[0-9]+$ ]] || _OC_BF_DAYS=0
    if (( _OC_BF_CANDS < 0 ))
    then
        __tac_info "Memory" \
            "[$_agent: body applied but candidateCount unreadable - refusing its RESET]" "$C_Error"
        __oc_purge_stderr "$_capture"
        return 1
    fi
    return 0
}

# __oc_purge_backfill_chunk — run ONE bounded backfill call and NAME a budget exhaustion.
#
# WHY THE CAP IS A PARAMETER (v69).  Measured 2026-12-02: `jarvis` (90,945 transcript events)
# spent the whole 900 s and `timeout` SIGTERMed the CLI, which printed "Command interrupted by
# SIGTERM" and an aborted-RPC body -- and the run called that "session-backfill FAILED", the
# same wording a real refusal gets.  The two are different: a refusal means the backfill said
# no, a budget means this command did not give it long enough, and only one of them is fixed by
# a bigger number.  The cap is OC_PURGE_BACKFILL_S (default 900, PER CALL) and the day window is
# OC_PURGE_BACKFILL_DAYS (default 7, passed as `--limit-days`), so a large history drains in
# chunks that each get their own budget instead of one call that can only ever time out.
# Returns 0 on a success body, 4 on a timeout, 5 on a gateway handover, 1 on any other failure.
function __oc_purge_backfill_chunk() {
    local _agent="${1:?__oc_purge_backfill_chunk needs an agent id}"
    local _cap="${OC_PURGE_BACKFILL_S:-900}"
    local _days="${OC_PURGE_BACKFILL_DAYS:-7}"
    [[ "$_cap" =~ ^[0-9]+$ ]] || _cap=900
    (( _cap < 1 )) && _cap=1
    [[ "$_days" =~ ^[0-9]+$ ]] || _days=7
    (( _days < 1 )) && _days=1
    local _bf="" _rc=0
    _bf=$(timeout -k 10 "$_cap" openclaw memory session-backfill \
        --agent "$_agent" --apply --limit-days "$_days" --json 2>&1) || _rc=$?
    if (( _rc == 124 ))
    then
        local _budget_msg="[$_agent: session-backfill BUDGET EXHAUSTED at ${_cap}s - NOT a refusal;"
        _budget_msg+=" raise OC_PURGE_BACKFILL_S or lower OC_PURGE_BACKFILL_DAYS]"
        __tac_info "Memory" "$_budget_msg" "$C_Warning"
        __oc_purge_stderr "$_bf"
        return 4   # 4 = budget exhausted; distinct from a CLI refusal (1)
    fi
    if (( _rc != 0 ))
    then
        # A HANDOVER IS NOT A REFUSAL (v81).  A reload of `agents.defaults.model.primary`
        # restarts the Gateway, and the mutation guard then answers "Gateway state owner or
        # requester changed; rerun against the current owner." for a call that was in flight.
        # Nothing was decided about this agent's history, so the caller waits and asks again;
        # reported as a refusal it withdrew a reset for a race the CLI itself says to re-run.
        if printf '%s' "$_bf" | grep -qE 'STATE_OWNER_CHANGED|state owner or requester changed'
        then
            return 5   # 5 = handover; the caller waits for the gateway and retries this chunk
        fi
        __tac_info "Memory" "[$_agent: session-backfill FAILED - refusing its RESET]" "$C_Error"
        __oc_purge_stderr "$_bf"
        return 1
    fi
    __oc_purge_backfill_parse "$_agent" "$_bf" || return 1
    return 0
}

# __oc_purge_backfill_chunk_retrying — ask for one chunk, waiting out a gateway handover.
#
# WHY (v81).  A reload of `agents.defaults.model.primary` restarts the Gateway, and a call that
# was in flight answers STATE_OWNER_CHANGED -- the chunk did no work and staged nothing, so it
# is asked again once the gateway answers health.  The retry is the SAME chunk: it does not
# consume the chunk budget, and it is bounded (OC_PURGE_HANDOVER_RETRIES, default 2) so a
# gateway that never settles ends the agent's phase instead of hanging it.
#
# Returns the chunk's own verdict (0 success, 4 budget, 1 refusal); 5 never escapes, because a
# handover that outlives the retries is reported here, in the words that name its cause.
function __oc_purge_backfill_chunk_retrying() {
    local _agent="${1:?__oc_purge_backfill_chunk_retrying needs an agent id}"
    local _retries="${OC_PURGE_HANDOVER_RETRIES:-2}"
    local _wait_s="${OC_PURGE_HANDOVER_WAIT_S:-180}"
    [[ "$_retries" =~ ^[0-9]+$ ]] || _retries=2
    [[ "$_wait_s" =~ ^[0-9]+$ ]] || _wait_s=180
    (( _wait_s < 1 )) && _wait_s=1
    local _handovers=0 _rc=0
    while :
    do
        _rc=0
        __oc_purge_backfill_chunk "$_agent" || _rc=$?
        (( _rc == 5 )) || break
        if (( _handovers >= _retries ))
        then
            break
        fi
        _handovers=$(( _handovers + 1 ))
        __tac_info "Memory" \
            "[$_agent: gateway handover (a config reload restarted it) - retry $_handovers/$_retries]" \
            "$C_Warning"
        if ! __oc_purge_wait_rpc "$_wait_s" 1
        then
            __tac_info "Memory" \
                "[$_agent: the gateway did not answer within ${_wait_s}s after a handover - refusing its RESET]" \
                "$C_Error"
            return 1
        fi
    done
    if (( _rc == 5 ))
    then
        __tac_info "Memory" \
            "[$_agent: $_handovers retry(ies) did not survive gateway handover(s) - refusing its RESET]" \
            "$C_Error"
        return 1
    fi
    return "$_rc"
}

# __oc_purge_memory_backfill_origin_rows — how many backfill provenance rows the store holds.
#
# WHY (v71).  Measured 2026-12-04: jarvis reported 172 candidate(s) with 0 staged and the gate
# passed on a DREAMS.md hash change alone.  The worry is that the candidates live only in the
# diary, where a later `memory promote` cannot carry them.  The table the promote reads is
# memory_entry_origins, so this reads THAT surface: a positive count is the store's own witness
# that backfill provenance is durable, and -1 means the table could not be read (never a zero).
function __oc_purge_memory_backfill_origin_rows() {
    local _db="${1:?__oc_purge_memory_backfill_origin_rows needs a store path}"
    local _has=""
    [[ -f "$_db" ]] || { printf -- '-1\n'; return 0; }
    # Note: an unreadable schema answers -1 on the fallback branch, never zero.
    _has=$(timeout -k 10 30 sqlite3 "file:$_db?mode=ro" \
        "select count(*) from sqlite_master where type='table' and name='memory_entry_origins';") \
        || { printf -- '-1\n'; return 0; }
    [[ "$_has" == "1" ]] || { printf '0\n'; return 0; }
    # Note: an unreadable count answers -1 on the fallback branch, never zero.
    timeout -k 10 30 sqlite3 "file:$_db?mode=ro" \
        "select count(*) from memory_entry_origins where entry_key like 'memory:session-backfill:%';" \
        || printf -- '-1\n'
}

# __oc_purge_memory_staging_note — say what "0 staged" means, or 1 when it means nothing durable.
#
# Prints "<n> staged" when the backfill staged entries; when it reported candidates and staged
# none, prints the backfill provenance count the store holds, or returns 1 when that count is
# zero or unreadable -- the caller names the refusal, because a message printed inside a command
# substitution is captured, not shown.
function __oc_purge_memory_staging_note() {
    local _cands="${1:-0}" _staged="${2:-0}" _origins="${3:-0}"
    if (( _cands <= 0 )) || (( _staged > 0 ))
    then
        printf '%s staged' "$_staged"
        return 0
    fi
    if [[ "$_origins" =~ ^[0-9]+$ ]] && (( _origins > 0 ))
    then
        printf '0 newly staged (the store holds %s backfill provenance row(s))' "$_origins"
        return 0
    fi
    return 1
}

# __oc_purge_memory_flush — verify ONE agent's online flush, or refuse its reset.
# __oc_purge_agent_workspace — the tree an agent's own memory files live in.
#
# WHY (v81).  This was `$HOME/.openclaw/workspace-<id>`, the pre-migration layout.  Every live
# agent's tree is `~/.openclaw/workspace/<Agent>`, declared per agent in `openclaw.json`
# (`agents.entries.<id>.workspace`) and carrying MEMORY.md and DREAMS.md; the `workspace-<id>`
# directories are leftovers that hold neither.  Measured 2026-12-10: kai and sarah were refused
# as "NO WORKSPACE" while their declared trees existed, and for the rest the DREAMS.md witness
# could never fire.
#
# The DECLARED path wins even when it is absent, so the refusal names the tree the agent
# actually uses; the legacy path answers only when the config declares nothing for that agent
# (an install older than the per-agent `workspace` entry).
function __oc_purge_agent_workspace() {
    local _id="${1:?__oc_purge_agent_workspace needs an agent id}"
    local _cfg="${OPENCLAW_CONFIG_PATH:-$HOME/.openclaw/openclaw.json}"
    local _ws=""
    if [[ -f "$_cfg" ]]
    then
        # `env.<name>`, not a jq variable: the program stays single-quoted, so the agent id is
        # DATA (never spliced into the program) and shellcheck's SC2016 has nothing to report.
        local _jq_prog='.agents.entries[env.OPENCLAW_PURGE_WS_AGENT].workspace // empty'
        # swallow-ok: an unreadable config answers empty, and the legacy path below decides
        _ws=$(timeout -k 10 30 env OPENCLAW_PURGE_WS_AGENT="$_id" jq -r "$_jq_prog" "$_cfg" 2>/dev/null) || _ws=""
    fi
    if [[ -n "$_ws" ]]
    then
        printf '%s\n' "$_ws"
        return 0
    fi
    printf '%s\n' "$HOME/.openclaw/workspace-$_id"
}

# __oc_purge_memory_flush — verify ONE agent's online flush, or refuse its reset.
function __oc_purge_memory_flush() {
    local _agent="${1:?__oc_purge_memory_flush needs an agent id}"
    local _ws=""
    _ws=$(__oc_purge_agent_workspace "$_agent")
    local _db="$OC_AGENTS/$_agent/agent/openclaw-agent.sqlite"
    if [[ ! -d "$_ws" ]]
    then
        __tac_info "Memory" "[$_agent: NO WORKSPACE at $_ws - cannot verify a flush, refusing its RESET]" "$C_Error"
        return 1
    fi

    local _idx_before=0 _idx_after=0 _dreams_before="" _dreams_after=""
    local _origins_after=0
    _idx_before=$(__oc_purge_memory_index_rows "$_db")
    [[ -f "$_ws/DREAMS.md" ]] && _dreams_before=$(sha256sum "$_ws/DREAMS.md" | cut -d' ' -f1)

    # THE WORKLOAD IS SAID BEFORE THE CAP IS SPENT (v69/v80).  A fixed budget against an
    # unbounded store is a wall the operator cannot see; the split summary distinguishes main
    # events from kept cron-job history beside the cap that has to cover them.
    local _ev_summary=""
    _ev_summary=$(__oc_purge_agent_event_summary "$_db" "$_agent")
    local _cap="${OC_PURGE_BACKFILL_S:-900}"
    local _days="${OC_PURGE_BACKFILL_DAYS:-7}"
    local _max="${OC_PURGE_BACKFILL_CHUNKS:-16}"
    [[ "$_cap" =~ ^[0-9]+$ ]] || _cap=900
    [[ "$_days" =~ ^[0-9]+$ ]] || _days=7
    [[ "$_max" =~ ^[0-9]+$ ]] || _max=16
    (( _max < 1 )) && _max=1
    __tac_info "Memory" \
        "[$_agent: $_ev_summary; $_days day(s)/chunk, ${_cap}s cap, max $_max chunk(s)]" \
        "$C_Dim"

    # ONE CALL WAS THE WALL (v69).  A history larger than the cap could only ever time out, and
    # the day window is the unit the backfill itself stages by, so the loop asks for the next
    # `--limit-days` window until a chunk covers ZERO days.  Every chunk's body is parsed by the
    # SAME helper, and a chunk that times out leaves the earlier chunks' staging durable.
    local _cands=0 _staged=0 _chunks=0 _drained=0
    while (( _chunks < _max ))
    do
        _chunks=$(( _chunks + 1 ))
        local _brc=0
        __oc_purge_backfill_chunk_retrying "$_agent" || _brc=$?
        if (( _brc == 4 ))
        then
            # A BUDGET IS NOT PROOF EITHER: the days this chunk did not reach would be destroyed
            # by the reset, so the reset is refused and the line says which arm stopped it.
            local _defer_msg="[$_agent: $_chunks chunk(s), $_cands candidate(s) before the cap;"
            _defer_msg+=" the rest is DEFERRED - re-run purge to continue]"
            __tac_info "Memory" "$_defer_msg" "$C_Warning"
            return 1
        fi
        (( _brc == 0 )) || return 1
        _cands=$(( _cands + _OC_BF_CANDS ))
        _staged=$(( _staged + _OC_BF_STAGED ))
        if (( _OC_BF_DAYS == 0 ))
        then
            _drained=1
            break
        fi
    done
    if (( _drained == 0 ))
    then
        # THE BOUND IS SAID OUT LOUD (v69).  A chunk bound that stops the loop while days remain
        # would otherwise read as a completed flush, and the reset would destroy the days it
        # never reached.
        __tac_info "Memory" \
            "[$_agent: $_chunks chunk(s), $_cands candidate(s); CHUNK BOUND reached - more history may remain]" \
            "$C_Warning"
        return 1
    fi

    _idx_after=$(__oc_purge_memory_index_rows "$_db")
    [[ -f "$_ws/DREAMS.md" ]] && _dreams_after=$(sha256sum "$_ws/DREAMS.md" | cut -d' ' -f1)
    _origins_after=$(__oc_purge_memory_backfill_origin_rows "$_db")

    # A DREAMS.md HASH IS NOT PROVENANCE (v71).  Measured 2026-12-04: jarvis reported 172
    # candidate(s) with 0 staged and the gate passed on the diary alone.  "0 staged" is the
    # IDEMPOTENT answer (already recorded) only when the store holds backfill provenance; it is
    # NOT proof when memory_entry_origins is empty or unreadable, because a later `memory promote`
    # reads that table and cannot carry a candidate that lives only in prose.
    local _origin_note=""
    _origin_note=$(__oc_purge_memory_staging_note "$_cands" "$_staged" "$_origins_after") || {
        __tac_info "Memory" \
            "[$_agent: ${_cands} candidate(s) reported, 0 staged and no backfill provenance - refusing its RESET]" \
            "$C_Error"
        return 1
    }

    # Promotion into MEMORY.md is OFFLINE-ONLY, so it is NOT attempted here: this function runs
    # while the Gateway serves and is called per agent.  __oc_purge_memory_promote_all does the
    # whole fleet inside ONE offline window -- stopping the Gateway once per agent would be
    # fourteen restarts for no gain.  The verdict below says which arm carried the proof.
    local _promote_state="pending offline pass"

    # THE GATE.  0 = a durable artefact was proven, 2 = ok:true and nothing to do, 1 = REFUSE.
    # The three are kept apart because the caller must act differently on 2 (nothing was
    # staged, so a promote has nothing to carry) and on 1 (refuse the reset).
    if (( _idx_after > _idx_before ))
    then
        local _msg="[$_agent: $_idx_before -> $_idx_after indexed source(s), ${_cands} candidate(s),"
        _msg+=" ${_origin_note}; MEMORY.md promote $_promote_state]"
        __tac_info "Memory" "$_msg" "$C_Dim"
        return 0
    fi
    if [[ -n "$_dreams_after" && "$_dreams_after" != "$_dreams_before" ]]
    then
        local _msg="[$_agent: DREAMS.md updated, ${_cands} candidate(s), ${_origin_note};"
        _msg+=" MEMORY.md promote $_promote_state]"
        __tac_info "Memory" "$_msg" "$C_Dim"
        return 0
    fi
    # Zero candidates is "nothing to do" ONLY because the body said ok:true two checks above --
    # never as a fallback for a body that could not be read.
    if (( _cands == 0 ))
    then
        __tac_info "Memory" \
            "[$_agent: body applied, 0 candidates (history already processed); promote $_promote_state]" "$C_Dim"
        return 2   # 2 = nothing to do (ok:true, no candidates); NOT a refusal, NOT a pass
    fi
    __tac_info "Memory" \
        "[$_agent: $_cands candidate(s) reported but NOTHING durable changed - refusing its RESET]" "$C_Error"
    return 1
}

# __oc_purge_flush_worker — run ONE agent's online flush with its report held in <log>.
#
# WHY (v63).  Phase 1 runs several agents at once, and `__tac_info` writes straight to the
# terminal: two agents finishing together would interleave their lines into unreadable
# fragments.  The worker sends the whole report to its own file and the caller prints that file
# when the agent finishes, so the unit a reader sees stays one agent.  The exit status is the
# flush verdict (0 durable, 2 nothing to do, 1 refuse), which is what the pool counts.
function __oc_purge_flush_worker() {
    local _agent="${1:?__oc_purge_flush_worker needs an agent id}"
    local _log="${2:?__oc_purge_flush_worker needs a log path}"
    __oc_purge_memory_flush "$_agent" > "$_log" 2>&1
}

# __oc_purge_flush_all — flush every agent id on stdin, at most OC_PURGE_FLUSH_JOBS at once.
#
# WHY A POOL (v63).  Each flush is an independent CLI run: measured 2026-12-01, hal alone spent
# ~4 minutes over 162 sessions (~14 s each) while thirteen other agents queued behind it.
# Running them together is the only lever that does not change what the flush proves.
# Each agent's report is held in its own file and printed when that agent finishes, so four
# lanes never interleave into unreadable fragments.  Its verdict is the function's own exit
# status, unchanged: 0 durable, 2 nothing to do, anything else refuses that agent's reset.
#
# Results are published in _OC_FLUSH_OK / _OC_FLUSH_SKIP (agent ids).  Read from stdin rather
# than from the session keys so this can be driven on its own.
function __oc_purge_flush_all() {
    _OC_FLUSH_OK=()
    _OC_FLUSH_SKIP=()
    # A GATE COUNT IS NOT A FLUSH COUNT (v73).  _OC_FLUSH_OK is the RESET scope -- rc 0 (a
    # durable staging) and rc 2 ("nothing to do", the delegate's own already-processed verdict)
    # both license a reset.  The banner printed ${#_OC_FLUSH_OK[@]} as "flushed", so a run whose
    # every agent answered "0 candidates (history already processed)" reported four flushed and
    # none distilled.  DONE and NONE are counted apart from the gate so the tally can say which.
    _OC_FLUSH_DONE=()
    _OC_FLUSH_NONE=()
    local _fjobs="${OC_PURGE_FLUSH_JOBS:-4}"
    [[ "$_fjobs" =~ ^[0-9]+$ ]] || _fjobs=4
    (( _fjobs < 1 )) && _fjobs=1
    local -a _fq=()
    local _fk _k
    while IFS= read -r _fk
    do
        [[ -n "$_fk" ]] && _fq+=("$_fk")
    done
    # JOB CONTROL ANNOUNCES EVERY BACKGROUND JOB IN AN INTERACTIVE SHELL -- "[1] 2769978",
    # "[1] Exit 2 __oc_purge_flush_worker ..." -- and on 2026-12-02 those lines buried the
    # per-agent reports in exactly the output they were meant to keep readable. Monitor mode is
    # off for the pool and restored before returning; the user's prompt needs it afterwards.
    # `Exit 2` is this command's own "nothing to do" verdict, not an error.
    local _mon=0
    [[ $- == *m* ]] && _mon=1
    (( _mon )) && set +m
    local _flogdir=""
    _flogdir=$(mktemp -d "${TMPDIR:-/tmp}/oc-purge-flush.XXXXXX")
    if [[ -z "$_flogdir" ]]
    then
        # No scratch directory means no per-agent report to replay, so the run falls back to
        # the serial order -- and says so, because a silent fallback would read as a pool that
        # finished in no time.
        __tac_info "Memory" "[no scratch directory - flushing one agent at a time]" "$C_Warning"
        for _k in "${_fq[@]}"
        do
            _frc=0
            # THE LOOP VARIABLE IS _k, NOT _fk (v69): _fk held the LAST key the reader above
            # consumed, so this fallback flushed that one agent once per queued agent and
            # recorded it as OK each time -- a report that claimed a pool it never ran.
            __oc_purge_memory_flush "$_k" || _frc=$?
            case "$_frc" in
                0)   _OC_FLUSH_OK+=("$_k"); _OC_FLUSH_DONE+=("$_k") ;;
                2)   _OC_FLUSH_OK+=("$_k"); _OC_FLUSH_NONE+=("$_k") ;;
                *)   _OC_FLUSH_SKIP+=("$_k") ;;
            esac
        done
        (( _mon )) && set -m
        return 0
    fi

    local -a _fpid=() _fagent=() _flog=()
    local _s _frc _fnext=0 _frun=0 _freaped=0 _total=${#_fq[@]}
    for (( _s = 0; _s < _fjobs; _s++ ))
    do
        _fpid[_s]=""; _fagent[_s]=""; _flog[_s]=""
    done
    while (( _frun > 0 || _fnext < _total ))
    do
        for (( _s = 0; _s < _fjobs && _fnext < _total; _s++ ))
        do
            if [[ -n "${_fpid[$_s]}" ]]
            then
                continue
            fi
            _fagent[_s]="${_fq[$_fnext]}"
            _flog[_s]="$_flogdir/${_fagent[$_s]}.log"
            # THE GROUP AND ITS STDERR REDIRECT EXIST FOR ONE REASON: bash announces a job
            # started INSIDE A FUNCTION with "[1] 27414" even with monitor mode off (measured
            # 2026-12-02: `set +m` at the function head, and again at the caller, both still
            # printed it). The worker's own stdout and stderr go into its log on the line
            # above, so this fd carries only that one announcement.
            # swallow-ok: the only output on this stderr is bash's job-start line
            { __oc_purge_flush_worker "${_fagent[$_s]}" "${_flog[$_s]}" & } 2>/dev/null
            _fpid[_s]=$!
            _fnext=$(( _fnext + 1 ))
            _frun=$(( _frun + 1 ))
        done
        _freaped=0
        for (( _s = 0; _s < _fjobs; _s++ ))
        do
            # swallow-ok: a gone pid IS "this lane finished"; the verdict comes from `wait` below
            if [[ -z "${_fpid[$_s]}" ]] || kill -0 "${_fpid[$_s]}" 2>/dev/null
            then
                continue
            fi
            # `wait` on a lane that refused returns non-zero, which must be a VERDICT here,
            # not an errexit stop: the first real skip would otherwise end the pool with that
            # lane's status and leave the rest unflushed (measured 2026-12-02 in the suite).
            _frc=0
            wait "${_fpid[$_s]}" || _frc=$?
            if [[ -s "${_flog[$_s]}" ]]
            then
                cat "${_flog[$_s]}"
            fi
            case "$_frc" in
                0) _OC_FLUSH_OK+=("${_fagent[$_s]}")
                   _OC_FLUSH_DONE+=("${_fagent[$_s]}") ;;
                2) _OC_FLUSH_OK+=("${_fagent[$_s]}")
                   _OC_FLUSH_NONE+=("${_fagent[$_s]}") ;;
                *) _OC_FLUSH_SKIP+=("${_fagent[$_s]}") ;;
            esac
            _fpid[_s]=""; _fagent[_s]=""; _flog[_s]=""
            _frun=$(( _frun - 1 ))
            _freaped=1
            break
        done
        (( _freaped )) || sleep 0.2
    done
    rm -rf -- "$_flogdir"
    (( _mon )) && set -m
    return 0
}

# __oc_purge_retire_orphan_rows — delete the store rows no session stands behind.
#
# WHY (v63). Every run reports the same population and cannot remove it: `session_nodes` rows
# with `entry_valid = -1` and `entry_json = '{}'` (every one a `:run:` key) that `sessions
# delete` answers not_found for and the roster omits. Measured 2026-12-02: 21 rows over six
# agents, and `openclaw sessions cleanup --fix-missing` left all four of hal's untouched on
# three consecutive runs, each printing the same "Current entries: 8". There is no CLI verb
# for it, so the repair the old message could only name lives here.
#
# SAFETY, MEASURED 2026-12-02 THE HARD WAY.  The first version deleted `session_windows` rows
# and then `session_nodes` under stock `sqlite3`, which starts with `foreign_keys = OFF`: the
# store's own ON DELETE CASCADE never fired, eleven hundred child rows in `transcript_events`,
# `session_transcript_index_state`, `transcript_rewrite_watermarks` and
# `trajectory_runtime_events` were left pointing at windows that no longer existed, and the CLI
# quarantined six agent databases on the next open.  The schema is now what the delete relies
# on: `session_windows.session_key -> session_nodes ON DELETE CASCADE`, and every child of
# `session_windows` is ON DELETE CASCADE too.  So the ONLY statement needed is on
# `session_nodes`, with `PRAGMA foreign_keys = ON` in the same session, and the count is
# re-read AND `PRAGMA foreign_key_check` must come back empty before the store is called clean.
# This runs INSIDE the offline window (gateway stopped), so no live writer races the delete.
#
# Prints a line per store that had rows and publishes the total in OC_PURGE_ORPHANS_RETIRED
# for the banner. Exit 1 when a store could not be cleaned, so a partial repair is never
# reported as "nothing left".
function __oc_purge_retire_orphan_rows() {
    local _db _agent _key _cls _esc _raw _list _left _fk _total=0 _bad=0
    OC_PURGE_ORPHANS_RETIRED=0
    for _db in "$OC_AGENTS"/*/agent/openclaw-agent.sqlite
    do
        [[ -f "$_db" ]] || continue
        _agent=$(basename "$(dirname "$(dirname "$_db")")")
        if ! _raw=$(__oc_purge_store_read "$_db" \
            "select session_key from session_nodes where entry_valid = -1;")
        then
            _bad=$(( _bad + 1 )); continue
        fi
        # THE DELETE SET IS DERIVED, NOT RESTATED IN SQL (v69).  This function used to issue
        # `delete from session_nodes where entry_valid = -1` with no key-class filter, so an
        # invalid MAIN lost its session_windows and transcript_events to the schema's cascade --
        # a destructive write to a main that phase 1's flush gate exists to prevent.  The
        # classifier is the ONE definition of "kept", so the rows are selected, classified, and
        # only the deletable classes are passed; a kept row is NAMED rather than removed.
        local -a _dead=()
        while IFS= read -r _key
        do
            [[ -n "$_key" ]] || continue
            _cls=$(__oc_purge_classify_key "$_key")
            case "$_cls" in
                main|cronjob)
                    __tac_info "Memory" \
                        "[$_agent: $_key is $_cls - KEPT, not retired]" "$C_Warning"
                    ;;
                *) _dead+=("$_key") ;;
            esac
        done <<< "$_raw"
        (( ${#_dead[@]} > 0 )) || continue
        _list=""
        for _key in "${_dead[@]}"
        do
            _esc=${_key//\'/\'\'}
            _list+="${_list:+,}'$_esc'"
        done
        if ! timeout -k 10 60 sqlite3 "$_db" <<SQL
PRAGMA foreign_keys = ON;
BEGIN;
delete from session_nodes where entry_valid = -1 and session_key in ($_list);
COMMIT;
SQL
        then
            _bad=$(( _bad + 1 )); continue
        fi
        # THE COUNT IS RE-READ OVER THE SAME KEY SET: a blanket count could be zero because the
        # delete took a row it was not given.
        if ! _left=$(timeout -k 10 30 sqlite3 "file:$_db?mode=ro" \
            "select count(*) from session_nodes where entry_valid = -1 and session_key in ($_list);")
        then
            _bad=$(( _bad + 1 )); continue
        fi
        if [[ ! "$_left" =~ ^[0-9]+$ ]] || (( _left > 0 ))
        then
            _bad=$(( _bad + 1 ))
            __tac_info "Memory" \
                "[$_agent: $_left orphan store row(s) STILL there after the delete]" "$C_Error"
            continue
        fi
        # A DELETE THAT LEAVES DANGLING CHILDREN IS WORSE THAN THE ROWS IT REMOVED: the CLI
        # quarantines the whole agent database. The cascade is verified, not assumed.
        if ! _fk=$(timeout -k 10 60 sqlite3 "file:$_db?mode=ro" "pragma foreign_key_check;")
        then
            _bad=$(( _bad + 1 )); continue
        fi
        if [[ -n "$_fk" ]]
        then
            _bad=$(( _bad + 1 ))
            __tac_info "Memory" \
                "[$_agent: the delete left referential damage - the CLI would quarantine this store]" \
                "$C_Error"
            continue
        fi
        _total=$(( _total + ${#_dead[@]} ))
        for _key in "${_dead[@]}"
        do
            __tac_info "Memory" \
                "[$_agent: $_key orphan store row retired - no session stood behind it]" "$C_Dim"
        done
    done
    OC_PURGE_ORPHANS_RETIRED=$_total
    if (( _bad > 0 ))
    then
        __tac_info "Memory" "[$_bad agent store(s) could not be cleaned of orphan rows]" "$C_Error"
        return 1
    fi
    return 0
}

# __oc_purge_main_session_ids — every session id a main key owns, one per line.
#
# WHY (v77).  The clear and its read-back both read `session_nodes.current_session_id`, so a main
# that had ROLLED OVER kept the events of its older `session_windows` row forever.  Measured
# 2026-12-04: agent:jarvis:main held 57,566 events on a window created 2026-10-23 beside the
# current id's 2, and the run reported "2547 cleared" and "2 event(s) written by the reset" --
# both true of the current id only, and no future purge could ever reach the older one because
# every run re-derives "current".  The window table is the definition of a key's ids; the node's
# current id is UNIONed in for a store old enough to carry no window row for it (and is the only
# source when the table is absent, as in an older fixture).
function __oc_purge_main_session_ids() {
    local _key="$1"
    local _db
    local _has_windows
    _db=$(__oc_purge_agent_store "$_key") || return 1
    [[ -n "$_db" && -f "$_db" ]] || return 1
    _has_windows=$(__oc_purge_store_read "$_db" \
        "select count(*) from sqlite_master where type='table' and name='session_windows';") || return 1
    if [[ "$_has_windows" == "1" ]]
    then
        __oc_purge_store_read "$_db" "
            select distinct session_id from session_windows where session_key='$_key'
            union
            select current_session_id from session_nodes where session_key='$_key';" || return 1
    else
        __oc_purge_store_read "$_db" \
            "select current_session_id from session_nodes where session_key='$_key';" || return 1
    fi
}

# __oc_purge_store_has_table <db> <table> — 0 when table exists, 2 when absent, 1 on read error.
function __oc_purge_store_has_table() {
    local _db="$1" _tbl="${2//\'/\'\'}" _n
    _n=$(__oc_purge_store_read "$_db" \
        "select count(*) from sqlite_master where type='table' and name='$_tbl';") || return 1
    [[ "$_n" =~ ^[0-9]+$ ]] || return 1
    [[ "$_n" == "1" ]] && return 0
    return 2   # 2 = table absent in an older or minimal fixture
}

# __oc_purge_table_has_column <db> <table> <col> — 0 when column exists, 2 absent, 1 read error.
function __oc_purge_table_has_column() {
    local _db="$1" _tbl="${2//\'/\'\'}" _col="${3//\'/\'\'}" _n
    _n=$(__oc_purge_store_read "$_db" \
        "select count(*) from pragma_table_info('$_tbl') where name='$_col';") || return 1
    [[ "$_n" =~ ^[0-9]+$ ]] || return 1
    [[ "$_n" == "1" ]] && return 0
    return 2   # 2 = column absent in an older or minimal fixture
}

# __oc_purge_main_sid_sql_list <key> — format all main session ids as SQL literals ('id1','id2').
function __oc_purge_main_sid_sql_list() {
    local _ids _sid _list=""
    _ids=$(__oc_purge_main_session_ids "$1") || return 1
    while IFS= read -r _sid
    do
        [[ -n "$_sid" ]] || continue
        _sid=${_sid//\'/\'\'}
        _list+="${_list:+,}'$_sid'"
    done <<< "$_ids"
    printf '%s\n' "$_list"
}

# __oc_purge_main_table_where <mode> <key_esc> <sid_list> — SQL WHERE clause for one main scope.
function __oc_purge_main_table_where() {
    local _mode="$1" _key_esc="$2" _list="$3"
    case "$_mode" in
        key_or_sid)
            if [[ -n "$_list" ]]
            then
                printf "session_key='%s' or session_id in (%s)" "$_key_esc" "$_list"
            else
                printf "session_key='%s'" "$_key_esc"
            fi ;;
        sid_only)
            if [[ -n "$_list" ]]
            then
                printf "session_id in (%s)" "$_list"
            fi ;;
        key_only)
            printf "session_key='%s'" "$_key_esc" ;;
        *) return 1 ;;
    esac
}

# __oc_purge_main_aux_counts <db> <key> <sid_list> — echo "<pending> <aux>" for one main key.
function __oc_purge_main_aux_counts() {
    local _db="$1" _key_esc="${2//\'/\'\'}" _list="$3"
    local _pending=0 _aux=0 _spec _tbl _mode _where _n _rc=0
    local -a _specs=(
        "session_pending_inputs:key_or_sid"
        "session_input_completions:key_or_sid"
        "session_reactions:key_or_sid"
        "trajectory_runtime_events:sid_only"
        "acp_parent_stream_events:sid_only"
        "session_transcript_fts_rows:sid_only"
        "session_suggestions:key_only"
        "session_progress_cards:key_only"
    )
    for _spec in "${_specs[@]}"
    do
        _tbl="${_spec%%:*}"
        _mode="${_spec#*:}"
        _rc=0
        __oc_purge_store_has_table "$_db" "$_tbl" || _rc=$?
        (( _rc == 2 )) && continue
        (( _rc == 0 )) || return 1
        _where=$(__oc_purge_main_table_where "$_mode" "$_key_esc" "$_list") || return 1
        [[ -n "$_where" ]] || continue
        _n=$(__oc_purge_store_read "$_db" "select count(*) from $_tbl where $_where;") || return 1
        [[ "$_n" =~ ^[0-9]+$ ]] || return 1
        if [[ "$_tbl" == "session_pending_inputs" ]]
        then
            _pending=$(( _pending + _n ))
        else
            _aux=$(( _aux + _n ))
        fi
    done
    printf '%s %s\n' "$_pending" "$_aux"
}

# __oc_purge_build_main_clear_sql <db> <key> <sid_list> — SQL statements to clear one main's rows.
function __oc_purge_build_main_clear_sql() {
    local _db="$1" _key_esc="${2//\'/\'\'}" _list="$3"
    local _spec _tbl _mode _where _rc=0
    local -a _specs=(
        "session_pending_inputs:key_or_sid"
        "session_input_completions:key_or_sid"
        "session_reactions:key_or_sid"
        "trajectory_runtime_events:sid_only"
        "acp_parent_stream_events:sid_only"
        "session_transcript_fts_rows:sid_only"
        "session_suggestions:key_only"
        "session_progress_cards:key_only"
    )
    if [[ -n "$_list" ]]
    then
        printf 'delete from transcript_events where session_id in (%s);\n' "$_list"
    fi
    for _spec in "${_specs[@]}"
    do
        _tbl="${_spec%%:*}"
        _mode="${_spec#*:}"
        _rc=0
        __oc_purge_store_has_table "$_db" "$_tbl" || _rc=$?
        (( _rc == 2 )) && continue
        (( _rc == 0 )) || return 1
        _where=$(__oc_purge_main_table_where "$_mode" "$_key_esc" "$_list") || return 1
        [[ -n "$_where" ]] || continue
        printf 'delete from %s where %s;\n' "$_tbl" "$_where"
    done
}

# __oc_purge_main_is_clean <key> — 0 only when main has at most reset markers and 0 aux/flags.
function __oc_purge_main_is_clean() {
    local _key="$1" _key_esc="${1//\'/\'\'}" _db _list _rc=0 _state _nav_rc=0 _role_rc=0 _non_struct _aux_out
    _db=$(__oc_purge_agent_store "$_key") || return 1
    [[ -n "$_db" && -f "$_db" ]] || return 1
    __oc_purge_store_has_table "$_db" "session_nodes" || return 1
    __oc_purge_store_has_table "$_db" "transcript_events" || return 1
    __oc_purge_table_has_column "$_db" "session_nodes" "entry_json" || _rc=$?
    (( _rc == 1 )) && return 1
    if (( _rc == 0 ))
    then
        _state=$(__oc_purge_store_read "$_db" \
            "select case when json_extract(entry_json,'\$.archivedAt') is null
                and json_extract(entry_json,'\$.mainRestartRecovery') is null
                then 'clean' else 'dirty' end
             from session_nodes where session_key='$_key_esc';") || return 1
        [[ "$_state" == "clean" ]] || return 1
    fi
    _list=$(__oc_purge_main_sid_sql_list "$_key") || return 1
    [[ -n "$_list" ]] || return 1
    __oc_purge_table_has_column "$_db" "transcript_events" "navigation_type" || _nav_rc=$?
    __oc_purge_table_has_column "$_db" "transcript_events" "message_role" || _role_rc=$?
    (( _nav_rc == 1 || _role_rc == 1 )) && return 1
    if (( _nav_rc == 0 && _role_rc == 0 ))
    then
        _non_struct=$(__oc_purge_store_read "$_db" \
            "select count(*) from transcript_events where session_id in ($_list)
             and not (coalesce(navigation_type,'') in ('session','reset')
             and message_role is null);") || return 1
    else
        _non_struct=$(__oc_purge_store_read "$_db" \
            "select count(*) from transcript_events where session_id in ($_list);") || return 1
    fi
    [[ "$_non_struct" == "0" ]] || return 1
    _aux_out=$(__oc_purge_main_aux_counts "$_db" "$_key" "$_list") || return 1
    [[ "$_aux_out" == "0 0" ]]
}

# __oc_purge_clear_main_transcripts — empty each main's transcript and leaf state offline.
#
# WHY (v67/v79).  The reset line claimed "transcript empty" and nothing made that true:
# `sessions.reset` is the only reset verb the gateway offers, and measured 2026-12-02 it returns
# ok while keeping the SAME session id and leaving every event in place (hal: 169,768 events
# before the call, 171,015 after).  It also leaves `session_pending_inputs` and sibling main
# leaf tables intact, so the chat UI kept showing cancelled updates/messages after a reset
# (measured 2026-12-04: 364 rows across finn, hal, jarvis, sarah).
#
# Deleting `transcript_events` for EVERY session id the main key owns cascades to
# transcript_event_identities and session_transcript_active_events (both ON DELETE CASCADE),
# while `session_pending_inputs` and sibling main-scoped leaf tables are deleted explicitly in
# the same `PRAGMA foreign_keys = ON` transaction and verified by zero read-back and empty
# `PRAGMA foreign_key_check`.
#
# Takes agent ids.  Publishes totals in OC_PURGE_TRANSCRIPTS_CLEARED / OC_PURGE_PENDING_CLEARED;
# exit 1 when a store could not be cleared, so a partial clear is never reported as "empty".
function __oc_purge_clear_main_transcripts() {
    local _agent _db _key _list _n _p _aux _aux_out _left _left_p _left_aux _fk _del_sql _msg
    local _total=0 _ptotal=0 _bad=0
    local -a _parts=()
    OC_PURGE_TRANSCRIPTS_CLEARED=0
    OC_PURGE_PENDING_CLEARED=0
    for _agent in "$@"
    do
        _db="$OC_AGENTS/$_agent/agent/openclaw-agent.sqlite"
        [[ -f "$_db" ]] || continue
        _key="agent:$_agent:main"
        if __oc_purge_main_is_clean "$_key"
        then
            continue
        fi
        _list=$(__oc_purge_main_sid_sql_list "$_key") \
            || { _bad=$(( _bad + 1 )); continue; }
        [[ -n "$_list" ]] || continue
        _n=$(timeout -k 10 30 sqlite3 "file:$_db?mode=ro" \
            "select count(*) from transcript_events where session_id in ($_list);") \
            || { _bad=$(( _bad + 1 )); continue; }
        [[ "$_n" =~ ^[0-9]+$ ]] || { _bad=$(( _bad + 1 )); continue; }
        _aux_out=$(__oc_purge_main_aux_counts "$_db" "$_key" "$_list") \
            || { _bad=$(( _bad + 1 )); continue; }
        read -r _p _aux <<< "$_aux_out" || { _bad=$(( _bad + 1 )); continue; }
        [[ "$_p" =~ ^[0-9]+$ && "$_aux" =~ ^[0-9]+$ ]] || { _bad=$(( _bad + 1 )); continue; }
        (( _n == 0 && _p == 0 && _aux == 0 )) && continue
        _del_sql=$(__oc_purge_build_main_clear_sql "$_db" "$_key" "$_list") \
            || { _bad=$(( _bad + 1 )); continue; }
        if ! timeout -k 10 120 sqlite3 "$_db" <<SQL
PRAGMA foreign_keys = ON;
BEGIN;
$_del_sql
COMMIT;
SQL
        then
            _bad=$(( _bad + 1 )); continue
        fi
        _left=$(timeout -k 10 30 sqlite3 "file:$_db?mode=ro" \
            "select count(*) from transcript_events where session_id in ($_list);") \
            || { _bad=$(( _bad + 1 )); continue; }
        if [[ ! "$_left" =~ ^[0-9]+$ ]] || (( _left > 0 ))
        then
            _bad=$(( _bad + 1 ))
            __tac_info "Memory" \
                "[$_agent: $_left transcript event(s) STILL there after the clear]" "$C_Error"
            continue
        fi
        _aux_out=$(__oc_purge_main_aux_counts "$_db" "$_key" "$_list") \
            || { _bad=$(( _bad + 1 )); continue; }
        read -r _left_p _left_aux <<< "$_aux_out" || { _bad=$(( _bad + 1 )); continue; }
        if [[ ! "$_left_p" =~ ^[0-9]+$ || ! "$_left_aux" =~ ^[0-9]+$ ]] \
            || (( _left_p > 0 || _left_aux > 0 ))
        then
            _bad=$(( _bad + 1 ))
            __tac_info "Memory" \
                "[$_agent: $_left_p pending input(s), $_left_aux aux record(s) STILL stored]" \
                "$C_Error"
            continue
        fi
        if ! _fk=$(timeout -k 10 60 sqlite3 "file:$_db?mode=ro" "pragma foreign_key_check;")
        then
            _bad=$(( _bad + 1 )); continue
        fi
        if [[ -n "$_fk" ]]
        then
            _bad=$(( _bad + 1 ))
            __tac_info "Memory" \
                "[$_agent: the transcript clear left referential damage]" "$C_Error"
            continue
        fi
        _total=$(( _total + _n ))
        _ptotal=$(( _ptotal + _p ))
        _parts=()
        (( _n > 0 )) && _parts+=("$_n transcript event(s)")
        (( _p > 0 )) && _parts+=("$_p pending input(s)")
        (( _aux > 0 )) && _parts+=("$_aux auxiliary record(s)")
        _msg=$(printf ', %s' "${_parts[@]}")
        __tac_info "Memory" "[$_agent: ${_msg#, } cleared]" "$C_Dim"
    done
    OC_PURGE_TRANSCRIPTS_CLEARED=$_total
    OC_PURGE_PENDING_CLEARED=$_ptotal
    if (( _bad > 0 ))
    then
        __tac_info "Memory" "[$_bad agent transcript(s) could not be cleared]" "$C_Error"
        return 1
    fi
    return 0
}

# __oc_purge_main_event_count — how many transcript events the main key holds.
# Read-only; used by the reset report so "transcript empty" is a measurement, not a claim.
# EVERY id the key owns is counted (v77), not just the current one: the report said
# "2 event(s) written by the reset" over a key that still held 57,566 on an older window.
# Defined at top level (v77): it used to sit INSIDE __oc_purge_memory_promote_all's body, so it
# existed only after that function had run in the same shell, and a run that skipped phase 2
# read "?" where the count should be.
function __oc_purge_main_event_count() {
    local _key="$1" _db _list
    _db=$(__oc_purge_agent_store "$_key") || return 1
    [[ -n "$_db" && -f "$_db" ]] || return 1
    _list=$(__oc_purge_main_sid_sql_list "$_key") || return 1
    if [[ -z "$_list" ]]
    then
        printf '0\n'
        return 0
    fi
    __oc_purge_store_read "$_db" \
        "select count(*) from transcript_events where session_id in ($_list);"
}

# __oc_purge_main_pending_count <key> — count session_pending_inputs rows for one main key.
# Returns 2 when the store file is absent (mocked runs), 1 on read error, 0 with count on stdout.
function __oc_purge_main_pending_count() {
    local _key="$1" _key_esc="${1//\'/\'\'}" _db _list="" _where _rc=0
    _db=$(__oc_purge_agent_store "$_key") || return 1
    [[ -n "$_db" && -f "$_db" ]] || return 2   # 2 = no store file (e.g. mocked unit tests)
    __oc_purge_store_has_table "$_db" "session_pending_inputs" || _rc=$?
    if (( _rc == 2 ))
    then
        printf '0\n'
        return 0
    fi
    (( _rc == 0 )) || return 1
    _list=$(__oc_purge_main_sid_sql_list "$_key") || return 1
    _where=$(__oc_purge_main_table_where "key_or_sid" "$_key_esc" "$_list") || return 1
    __oc_purge_store_read "$_db" "select count(*) from session_pending_inputs where $_where;"
}

# __oc_purge_multi_where <mode> <key_list> <sid_list> — SQL WHERE clause over key/session lists.
function __oc_purge_multi_where() {
    local _mode="$1" _klist="$2" _slist="$3"
    case "$_mode" in
        key_or_sid)
            if [[ -n "$_klist" && -n "$_slist" ]]
            then
                printf 'session_key in (%s) or session_id in (%s)' "$_klist" "$_slist"
            elif [[ -n "$_klist" ]]
            then
                printf 'session_key in (%s)' "$_klist"
            elif [[ -n "$_slist" ]]
            then
                printf 'session_id in (%s)' "$_slist"
            fi ;;
        sid_only)
            if [[ -n "$_slist" ]]
            then
                printf 'session_id in (%s)' "$_slist"
            fi ;;
        key_only)
            if [[ -n "$_klist" ]]
            then
                printf 'session_key in (%s)' "$_klist"
            fi ;;
        *) return 1 ;;
    esac
}

# __oc_purge_cron_job_keys <db> — kept cronjob session keys in one store, sorted unique.
function __oc_purge_cron_job_keys() {
    local _db="$1" _raw="" _part="" _k="" _rc=0
    __oc_purge_store_has_table "$_db" "session_windows" || _rc=$?
    (( _rc == 1 )) && return 1
    if (( _rc == 0 ))
    then
        _part=$(__oc_purge_store_read "$_db" "select distinct session_key from session_windows;") || return 1
        _raw+="${_raw:+$'\n'}$_part"
    fi
    _rc=0
    __oc_purge_store_has_table "$_db" "session_nodes" || _rc=$?
    (( _rc == 1 )) && return 1
    if (( _rc == 0 ))
    then
        _part=$(__oc_purge_store_read "$_db" "select distinct session_key from session_nodes;") || return 1
        _raw+="${_raw:+$'\n'}$_part"
    fi
    [[ -n "$_raw" ]] || return 0
    while IFS= read -r _k
    do
        [[ -n "$_k" ]] || continue
        if [[ "$(__oc_purge_classify_key "$_k")" == "cronjob" ]]
        then
            printf '%s\n' "$_k"
        fi
    done < <(printf '%s\n' "$_raw" | sed '/^[[:space:]]*$/d' | sort -u)
    return 0
}

# __oc_purge_cron_job_sql_lists <db> — echo SQL literal lists: line 1 keys, line 2 session_ids.
function __oc_purge_cron_job_sql_lists() {
    local _db="$1" _keys="" _k _klist="" _sids="" _part="" _sid _slist="" _rc=0
    _keys=$(__oc_purge_cron_job_keys "$_db") || return 1
    while IFS= read -r _k
    do
        [[ -n "$_k" ]] || continue
        _k=${_k//\'/\'\'}
        _klist+="${_klist:+,}'$_k'"
    done <<< "$_keys"
    if [[ -z "$_klist" ]]
    then
        printf '\n\n'
        return 0
    fi
    __oc_purge_store_has_table "$_db" "session_windows" || _rc=$?
    (( _rc == 1 )) && return 1
    if (( _rc == 0 ))
    then
        _part=$(__oc_purge_store_read "$_db" \
            "select distinct session_id from session_windows where session_key in ($_klist);") || return 1
        _sids+="${_sids:+$'\n'}$_part"
    fi
    _rc=0
    __oc_purge_store_has_table "$_db" "session_nodes" || _rc=$?
    (( _rc == 1 )) && return 1
    if (( _rc == 0 ))
    then
        _part=$(__oc_purge_store_read "$_db" \
            "select current_session_id from session_nodes where session_key in ($_klist);") || return 1
        _sids+="${_sids:+$'\n'}$_part"
    fi
    while IFS= read -r _sid
    do
        [[ -n "$_sid" ]] || continue
        _sid=${_sid//\'/\'\'}
        _slist+="${_slist:+,}'$_sid'"
    done < <(printf '%s\n' "$_sids" | sed '/^[[:space:]]*$/d' | sort -u)
    printf '%s\n%s\n' "$_klist" "$_slist"
}

# __oc_purge_cron_counts <db> <key_list> <sid_list> — echo "<ev> <pend> <aux> <stale>".
function __oc_purge_cron_counts() {
    local _db="$1" _klist="$2" _slist="$3"
    local _ev=0 _pend=0 _aux=0 _stale=0 _spec _tbl _mode _where _n _rc=0 _col_rc=0
    if [[ -z "$_klist" && -z "$_slist" ]]
    then
        printf '0 0 0 0\n'
        return 0
    fi
    local -a _specs=(
        "transcript_events:sid_only"
        "session_pending_inputs:key_or_sid"
        "session_input_completions:key_or_sid"
        "session_reactions:key_or_sid"
        "trajectory_runtime_events:sid_only"
        "acp_parent_stream_events:sid_only"
        "session_transcript_fts_rows:sid_only"
        "session_transcript_index_state:sid_only"
        "session_suggestions:key_only"
        "session_progress_cards:key_only"
    )
    for _spec in "${_specs[@]}"
    do
        _tbl="${_spec%%:*}"
        _mode="${_spec#*:}"
        _rc=0
        __oc_purge_store_has_table "$_db" "$_tbl" || _rc=$?
        (( _rc == 2 )) && continue
        (( _rc == 0 )) || return 1
        _where=$(__oc_purge_multi_where "$_mode" "$_klist" "$_slist") || return 1
        [[ -n "$_where" ]] || continue
        _n=$(__oc_purge_store_read "$_db" "select count(*) from $_tbl where $_where;") || return 1
        [[ "$_n" =~ ^[0-9]+$ ]] || return 1
        case "$_tbl" in
            transcript_events) _ev=$(( _ev + _n )) ;;
            session_pending_inputs) _pend=$(( _pend + _n )) ;;
            *) _aux=$(( _aux + _n )) ;;
        esac
    done
    _rc=0
    __oc_purge_store_has_table "$_db" "session_windows" || _rc=$?
    (( _rc == 1 )) && return 1
    if (( _rc == 0 )) && [[ -n "$_slist" ]]
    then
        __oc_purge_table_has_column "$_db" "session_windows" "row_transcript_json" || _col_rc=$?
        (( _col_rc == 1 )) && return 1
        if (( _col_rc == 0 ))
        then
            local _sq="select count(*) from session_windows where session_id in ($_slist) "
            _sq+="and (row_transcript_json like '%\"hasMessages\":true%' "
            _sq+="or (json_valid(row_transcript_json) "
            _sq+="and json_extract(row_transcript_json,'\$.lastMessagePreview') is not null));"
            _stale=$(__oc_purge_store_read "$_db" "$_sq") || return 1
            [[ "$_stale" =~ ^[0-9]+$ ]] || return 1
        fi
    fi
    printf '%s %s %s %s\n' "$_ev" "$_pend" "$_aux" "$_stale"
}

# __oc_purge_agent_has_dirty_cron <agent> — 0 when agent store has cron history/previews to clear.
function __oc_purge_agent_has_dirty_cron() {
    local _db="$OC_AGENTS/$1/agent/openclaw-agent.sqlite"
    local _lists _klist _slist _cout _ev _pend _aux _stale
    [[ -f "$_db" ]] || return 1
    _lists=$(__oc_purge_cron_job_sql_lists "$_db") || return 1
    _klist=$(printf '%s\n' "$_lists" | sed -n '1p')
    _slist=$(printf '%s\n' "$_lists" | sed -n '2p')
    [[ -n "$_klist" ]] || return 1
    _cout=$(__oc_purge_cron_counts "$_db" "$_klist" "$_slist") || return 1
    read -r _ev _pend _aux _stale <<< "$_cout" || return 1
    (( _ev > 0 || _pend > 0 || _aux > 0 || _stale > 0 ))
}

# __oc_purge_build_cron_clear_sql <db> <key_list> <sid_list> — SQL to empty cron job history.
function __oc_purge_build_cron_clear_sql() {
    local _db="$1" _klist="$2" _slist="$3"
    local _spec _tbl _mode _where _rc=0 _c1=0 _c2=0 _c3=0
    local -a _specs=(
        "transcript_events:sid_only"
        "session_pending_inputs:key_or_sid"
        "session_input_completions:key_or_sid"
        "session_reactions:key_or_sid"
        "trajectory_runtime_events:sid_only"
        "acp_parent_stream_events:sid_only"
        "session_transcript_fts_rows:sid_only"
        "session_transcript_index_state:sid_only"
        "session_suggestions:key_only"
        "session_progress_cards:key_only"
    )
    for _spec in "${_specs[@]}"
    do
        _tbl="${_spec%%:*}"
        _mode="${_spec#*:}"
        _rc=0
        __oc_purge_store_has_table "$_db" "$_tbl" || _rc=$?
        (( _rc == 2 )) && continue
        (( _rc == 0 )) || return 1
        _where=$(__oc_purge_multi_where "$_mode" "$_klist" "$_slist") || return 1
        [[ -n "$_where" ]] || continue
        printf 'delete from %s where %s;\n' "$_tbl" "$_where"
    done
    _rc=0
    __oc_purge_store_has_table "$_db" "session_windows" || _rc=$?
    (( _rc == 1 )) && return 1
    if (( _rc == 0 )) && [[ -n "$_slist" ]]
    then
        __oc_purge_table_has_column "$_db" "session_windows" "row_transcript_json" || _c1=$?
        __oc_purge_table_has_column "$_db" "session_windows" "transcript_updated_at" || _c2=$?
        __oc_purge_table_has_column "$_db" "session_windows" "row_transcript_updated_at" || _c3=$?
        (( _c1 == 1 || _c2 == 1 || _c3 == 1 )) && return 1
        if (( _c1 == 0 && _c2 == 0 && _c3 == 0 ))
        then
            local _empty_rt='{"hasMessages":false,"lastMessagePreview":null,'
            _empty_rt+='"lastAssistantMessage":null,"terminalModel":null,"indexedSeq":null}'
            printf "update session_windows set row_transcript_json='%s', " "$_empty_rt"
            printf 'transcript_updated_at=null, row_transcript_updated_at=null '
            printf 'where session_id in (%s);\n' "$_slist"
        fi
    fi
}

# __oc_purge_clear_cron_transcripts — clear kept cronjob transcripts/previews offline.
function __oc_purge_clear_cron_transcripts() {
    local _agent _db _lists _klist _slist _cout _ev _pend _aux _stale
    local _del_sql _l_ev _l_pend _l_aux _l_stale _fk _msg
    local _total=0 _ptotal=0 _bad=0
    local -a _parts=()
    OC_PURGE_CRON_TRANSCRIPTS_CLEARED=0
    OC_PURGE_CRON_PENDING_CLEARED=0
    for _agent in "$@"
    do
        _db="$OC_AGENTS/$_agent/agent/openclaw-agent.sqlite"
        [[ -f "$_db" ]] || continue
        _lists=$(__oc_purge_cron_job_sql_lists "$_db") || { _bad=$(( _bad + 1 )); continue; }
        _klist=$(printf '%s\n' "$_lists" | sed -n '1p')
        _slist=$(printf '%s\n' "$_lists" | sed -n '2p')
        [[ -n "$_klist" ]] || continue
        _cout=$(__oc_purge_cron_counts "$_db" "$_klist" "$_slist") \
            || { _bad=$(( _bad + 1 )); continue; }
        read -r _ev _pend _aux _stale <<< "$_cout" || { _bad=$(( _bad + 1 )); continue; }
        (( _ev == 0 && _pend == 0 && _aux == 0 && _stale == 0 )) && continue
        _del_sql=$(__oc_purge_build_cron_clear_sql "$_db" "$_klist" "$_slist") \
            || { _bad=$(( _bad + 1 )); continue; }
        if ! timeout -k 10 120 sqlite3 "$_db" <<SQL
PRAGMA foreign_keys = ON;
BEGIN;
$_del_sql
COMMIT;
SQL
        then
            _bad=$(( _bad + 1 )); continue
        fi
        _cout=$(__oc_purge_cron_counts "$_db" "$_klist" "$_slist") \
            || { _bad=$(( _bad + 1 )); continue; }
        read -r _l_ev _l_pend _l_aux _l_stale <<< "$_cout" || { _bad=$(( _bad + 1 )); continue; }
        if (( _l_ev > 0 || _l_pend > 0 || _l_aux > 0 || _l_stale > 0 ))
        then
            _bad=$(( _bad + 1 ))
            __tac_info "Memory" \
                "[$_agent: cron clear left $_l_ev ev / $_l_pend pend / $_l_aux aux / $_l_stale prev]" \
                "$C_Error"
            continue
        fi
        if ! _fk=$(timeout -k 10 60 sqlite3 "file:$_db?mode=ro" "pragma foreign_key_check;")
        then
            _bad=$(( _bad + 1 )); continue
        fi
        if [[ -n "$_fk" ]]
        then
            _bad=$(( _bad + 1 ))
            __tac_info "Memory" \
                "[$_agent: the cron transcript clear left referential damage]" "$C_Error"
            continue
        fi
        _total=$(( _total + _ev ))
        _ptotal=$(( _ptotal + _pend ))
        _parts=()
        (( _ev > 0 )) && _parts+=("$_ev cron event(s)")
        (( _pend > 0 )) && _parts+=("$_pend pending input(s)")
        (( _aux > 0 )) && _parts+=("$_aux auxiliary record(s)")
        (( _stale > 0 )) && _parts+=("$_stale preview(s)")
        _msg=$(printf ', %s' "${_parts[@]}")
        __tac_info "Memory" "[$_agent: ${_msg#, } cleared (cron job rows kept)]" "$C_Dim"
    done
    OC_PURGE_CRON_TRANSCRIPTS_CLEARED=$_total
    OC_PURGE_CRON_PENDING_CLEARED=$_ptotal
    if (( _bad > 0 ))
    then
        __tac_info "Memory" "[$_bad agent cron transcript(s) could not be cleared]" "$C_Error"
        return 1
    fi
    return 0
}

# __oc_purge_agent_event_summary <db> <agent> — split store event counts into main vs cron job.
function __oc_purge_agent_event_summary() {
    local _db="$1" _agent="$2" _total_ev="?" _windows="?" _main_ev=0 _cron_ev=0 _other=0
    local _lists _klist _slist _cout _main_label _rc=0
    __oc_purge_store_has_table "$_db" "transcript_events" || _rc=$?
    if (( _rc == 0 ))
    then
        _total_ev=$(__oc_purge_store_read "$_db" "select count(*) from transcript_events;") \
            || _total_ev="?"
    fi
    _rc=0
    __oc_purge_store_has_table "$_db" "session_windows" || _rc=$?
    if (( _rc == 0 ))
    then
        _windows=$(__oc_purge_store_read "$_db" \
            "select count(distinct session_key) from session_windows;") || _windows="?"
    fi
    [[ "$_total_ev" =~ ^[0-9]+$ ]] || _total_ev="?"
    [[ "$_windows" =~ ^[0-9]+$ ]] || _windows="?"
    if [[ "$_total_ev" == "?" ]]
    then
        printf '%s event(s), %s session(s)\n' "$_total_ev" "$_windows"
        return 0
    fi
    _main_ev=$(__oc_purge_main_event_count "agent:$_agent:main") || _main_ev=0
    [[ "$_main_ev" =~ ^[0-9]+$ ]] || _main_ev=0
    if _lists=$(__oc_purge_cron_job_sql_lists "$_db")
    then
        _klist=$(printf '%s\n' "$_lists" | sed -n '1p')
        _slist=$(printf '%s\n' "$_lists" | sed -n '2p')
        if [[ -n "$_klist" ]] && _cout=$(__oc_purge_cron_counts "$_db" "$_klist" "$_slist")
        then
            read -r _cron_ev _ _ _ <<< "$_cout" || _cron_ev=0
            [[ "$_cron_ev" =~ ^[0-9]+$ ]] || _cron_ev=0
        fi
    fi
    if (( _cron_ev > 0 ))
    then
        _main_label="$_main_ev main"
        if (( _main_ev > 0 )) && __oc_purge_main_is_clean "agent:$_agent:main"
        then
            _main_label="$_main_ev main (reset-only)"
        fi
        _other=$(( _total_ev - _main_ev - _cron_ev ))
        if (( _other > 0 ))
        then
            printf '%s, %s cron job, %s other event(s), %s session(s)\n' \
                "$_main_label" "$_cron_ev" "$_other" "$_windows"
        else
            printf '%s, %s cron job event(s), %s session(s)\n' \
                "$_main_label" "$_cron_ev" "$_windows"
        fi
        return 0
    fi
    printf '%s event(s), %s session(s)\n' "$_total_ev" "$_windows"
}

# __oc_purge_promote_run <agent> <cap> — one bounded `memory promote --apply`; body on stdout.
# The status IS the caller's verdict: GNU `timeout` answers 124 for its own expiry and otherwise
# propagates the command's status, which is what lets the call site tell OUR cap from a signal.
function __oc_purge_promote_run() {
    local _ag="$1" _cap="$2"
    [[ "$_cap" =~ ^[0-9]+$ ]] || _cap=300
    (( _cap < 1 )) && _cap=1
    # swallow-ok: the rc is the verdict at the call site, which names the body on failure
    timeout -k 10 "$_cap" openclaw memory promote --agent "$_ag" --apply --json 2>&1
}

# __oc_purge_promote_signalled <rc> <started> <cap> — 0 when the rc is a signal from OUTSIDE.
# 143 is always external (GNU `timeout` answers 124 for its own expiry — measured with a child
# that traps TERM and exits 143, and with one that exits 0).  137 is our `-k 10` arm only once
# the cap plus the grace has elapsed; before that it is an outside SIGKILL.
function __oc_purge_promote_signalled() {
    local _prc="$1" _started="$2" _cap="$3"
    (( _prc == 143 )) && return 0
    (( _prc == 137 )) && (( SECONDS - _started < _cap ))
}

# __oc_purge_promote_budget <rc> <started> <cap> — 0 when OUR cap ended the call.
function __oc_purge_promote_budget() {
    local _prc="$1" _started="$2" _cap="$3"
    (( _prc == 124 )) && return 0
    (( _prc == 137 )) && (( SECONDS - _started >= _cap ))
}

# __oc_purge_promote_attempt <agent> <cap> — run one agent's promote, retrying ONCE when a
# signal from outside the CLI killed the first attempt.  Publishes OC_PROMOTE_RC (the final
# status), OC_PROMOTE_OUT (the body) and OC_PROMOTE_KIND ("ok" is not used: "signal", "budget",
# or "other"), so the caller's loop stays a loop.
#
# WHY THE RETRY LIVES HERE (v78).  Measured 2026-12-04 17:58: a push CI run's suite contended
# with the offline window and `memory promote` died with "Command interrupted by SIGTERM"; the
# pass reported it as "CLI refused (rc 143)" even though nothing refused.  The promote is
# idempotent, so a transient killer costs one cheap retry inside the window that is already
# open; a recurring one is still named, with its own fix, by the caller.
function __oc_purge_promote_attempt() {
    local _ag="$1" _cap="$2" _started="" _rc=0 _out=""
    OC_PROMOTE_RC=0
    OC_PROMOTE_OUT=""
    OC_PROMOTE_KIND="other"
    _started=$SECONDS
    # swallow-ok: the rc is the verdict, classified below
    _out=$(__oc_purge_promote_run "$_ag" "$_cap") || _rc=$?
    if __oc_purge_promote_signalled "$_rc" "$_started" "$_cap"
    then
        __tac_info "Memory" \
            "[$_ag: memory promote INTERRUPTED from outside the CLI (rc $_rc) - retrying once]" \
            "$C_Warning"
        __oc_purge_stderr "$_out"
        _rc=0
        _started=$SECONDS
        # swallow-ok: as above; the retry's rc is classified below
        _out=$(__oc_purge_promote_run "$_ag" "$_cap") || _rc=$?
    fi
    OC_PROMOTE_RC=$_rc
    OC_PROMOTE_OUT=$_out
    if __oc_purge_promote_signalled "$_rc" "$_started" "$_cap"
    then
        OC_PROMOTE_KIND="signal"
    elif __oc_purge_promote_budget "$_rc" "$_started" "$_cap"
    then
        OC_PROMOTE_KIND="budget"
    fi
    return 0
}

# __oc_purge_promote_body_reason <body> — print why a finished promote is NOT a success.
# Returns 0 with the reason on stdout when the body is unusable, 1 (and nothing) when it is a
# success.  A SUCCESS CODE IS NOT A SUCCESS (v46), AND NEITHER IS A FIELD I ASSUMED (v48):
# measured 2026-11-26, `memory promote --json` DOES NOT EMIT AN `ok` FIELD AT ALL -- its keys
# are workspaceDir, storePath, lockPath, audit, candidates[, apply] -- so v46's `.ok == true`
# was false on every successful run.  `[secrets]` chatter goes to stderr and is merged by
# 2>&1, so the JSON starts at the first line beginning with '{'.
function __oc_purge_promote_body_reason() {
    local _out="$1" _json=""
    _json=$(printf '%s\n' "$_out" | sed -n '/^{/,$p')
    if ! printf '%s' "$_json" \
        | jq -e 'has("workspaceDir") and has("audit") and has("candidates")' >/dev/null 2>&1
    then
        printf 'body is not a success\n'
        return 0
    fi
    if printf '%s' "$_json" | jq -e '.error != null' >/dev/null 2>&1
    then
        printf 'body names an error\n'
        return 0
    fi
    return 1
}

# __oc_purge_memory_promote_all — promote every agent's staged candidates, for the agents
# that will be reset, inside ONE offline window (one stop, one guaranteed restart).
#
# This is the step that makes backfill's staged candidates DURABLE in MEMORY.md.  Without it a
# purge leaves them staged in the agent store and the promise "still able to access their
# memories" is met only by tables the agent cannot read as prose.  Wayne authorised the stop on
# 2026-11-25T19:06Z: "i dont mind purge closing the gateway as long as it starts again."
#
# THE RESET DOES NOT WAIT ON THIS.  The gate that decides whether an agent may be reset is
# __oc_purge_memory_flush, which runs online and has already proven durable staging.  Promotion
# is an UPGRADE of the same facts into prose, not the only place they exist -- so a promote that
# fails is reported and counted, and it does not license a refusal to reset an agent whose
# staging landed.  Saying that plainly matters: it is the difference between "memory preserved"
# and "memory preserved in a form the next session reads first".
function __oc_purge_memory_promote_all() {
    local -a _agents=("$@")
    local _key _a
    # PUBLISHED OUTCOME, INITIALIZED BEFORE THE WINDOW (v71): a probe-refused pass never runs
    # _oc_promote_pass, so a stale value from an earlier purge must not make the banner read
    # PARTIAL over a window that never opened.
    OC_PURGE_PROMOTE_FAILED=""
    OC_PURGE_PROMOTE_WRITTEN=0
    OC_PURGE_PROMOTE_DEFERRED=""
    if [[ ${#_agents[@]} -eq 0 ]]
    then
        while IFS= read -r _key
        do
            [[ "$_key" == *:main ]] || continue
            _a="${_key#agent:}"; _a="${_a%%:*}"
            _agents+=("$_a")
        done < <(__oc_purge_session_keys)
    fi
    if [[ ${#_agents[@]} -eq 0 ]]
    then
        __tac_info "Memory" "[no agents to promote]" "$C_Dim"
        return 0
    fi

    # WHY THIS SETS THE ENVIRONMENT (v46).  `openclaw memory promote` is admitted only with
    # exclusive offline state ownership, and the WHOLE `memory` family routes through
    # `memory.cli`, which the CLI will not admit while a Gateway lives -- measured 2026-11-26:
    # `openclaw memory status --json` with the Gateway serving answers "Cannot admit memory.cli
    # ... requires exclusive offline state ownership".  Meanwhile its secret targets (the
    # embedding provider apiKey, a SecretRef of source "env") are resolved through the Gateway
    # when one is up.  The two admission rules are mutually exclusive on this box, which is why
    # the 2026-11-25 run promoted nothing: 14/14 lanes logged
    #   [secrets] memory promote: gateway secrets.resolve unavailable (ECONNREFUSED)
    # The one lever this command has is to make the CLI's LOCAL resolution path work.  The unit
    # loads $HOME/.openclaw/gateway.systemd.env through EnvironmentFile=, but a CLI process does
    # not read that file, so OPENCLAW_EMBEDDING_API_KEY is simply absent to it.  Sourcing the
    # same file into the window's environment gives loadMemoryCommandConfig what it needs to
    # resolve locally instead of calling the Gateway.  This changes HOW the window invokes the
    # command; it does not change OpenClaw's admission rules.
    local _envfile="${OPENCLAW_ENV_FILE:-$HOME/.openclaw/gateway.systemd.env}"
    if [[ -f "$_envfile" ]]
    then
        set -a
        # The target is a RUNTIME path (`$_envfile`), so shellcheck cannot follow it; the
        # `source=` directive names that fact instead of muting the diagnostic, which is the
        # form this repo's suppression ratchet asks for (tests/tactical-console-fast.bats,
        # "shellcheck suppressions ratchet DOWN"). A `disable=SC1090` here would have been the
        # 17th suppression against a baseline of 16 — i.e. it would have raised a number the
        # ratchet exists to lower.
        # shellcheck source=/dev/null
        # swallow-ok: a failed source is reported by the arm on the same construct
        . "$_envfile" 2>/dev/null \
            || __oc_purge_stderr "(could not source $_envfile; promote may not resolve its secret)"
        set +a
    fi

    # The command the offline window runs: one `memory promote --apply` per agent, counting
    # a body that says ok:false as a failure even when the CLI exited 0.
    _oc_promote_pass() {
        local _ag _out _ok=0 _none=0 _bad=0
        local _mem _sha_before _sha_after _prc=0 _body_reason=""
        # THE CAP IS A KNOB, AND IT IS NAMED (v71).  Measured 2026-12-04: one agent's promote
        # spent the fixed 300 s, `timeout` SIGTERMed the CLI mid-pass, and the run reported
        # "1 FAILED of 4 - body+sha" with no agent and no reason.  A budget and a refusal are
        # different outcomes with different fixes, so the cap is OC_PURGE_PROMOTE_S (default
        # 300, per agent) and rc 124 is named "BUDGET EXHAUSTED ... NOT a refusal".
        local _cap="${OC_PURGE_PROMOTE_S:-300}"
        local -a _failed_agents=()
        [[ "$_cap" =~ ^[0-9]+$ ]] || _cap=300
        (( _cap < 1 )) && _cap=1
        OC_PURGE_PROMOTE_FAILED=""
        for _ag in "${_agents[@]}"
        do
            _mem="$(__oc_purge_agent_workspace "$_ag")/MEMORY.md"
            _sha_before=""
            [[ -f "$_mem" ]] && _sha_before=$(sha256sum "$_mem" | cut -d' ' -f1)
            _prc=0
            __oc_purge_promote_attempt "$_ag" "$_cap"
            _prc=$OC_PROMOTE_RC
            _out=$OC_PROMOTE_OUT
            # A signal from outside the CLI is named apart from a budget and a refusal (v78);
            # the attempt helper above carries the measurement and the one retry.
            if [[ "$OC_PROMOTE_KIND" == "signal" ]]
            then
                _bad=$(( _bad + 1 ))
                _failed_agents+=("$_ag: INTERRUPTED by an external signal (rc $_prc) - not a refusal")
                __tac_info "Memory" \
                    "[$_ag: memory promote INTERRUPTED by an external signal (rc $_prc) - NOT a refusal]" \
                    "$C_Error"
                __oc_purge_stderr "$_out"
                continue
            fi
            if [[ "$OC_PROMOTE_KIND" == "budget" ]]
            then
                _bad=$(( _bad + 1 ))
                _failed_agents+=("$_ag: BUDGET EXHAUSTED at ${_cap}s (not a refusal)")
                __oc_purge_stderr \
                    "[$_ag: memory promote BUDGET EXHAUSTED at ${_cap}s - NOT a refusal]"
                __oc_purge_stderr "$_out"
                continue
            fi
            if (( _prc != 0 ))
            then
                _bad=$(( _bad + 1 ))
                # AN OWNERSHIP REFUSAL IS A WINDOW FACT, NOT A CLI REFUSAL (v75).  Measured
                # 2026-12-04: finn's promote said "requires exclusive offline state ownership"
                # while a CI run held the state root, and the old arm folded it into "CLI
                # refused".  The two have different fixes: one is "re-run after the runner
                # drains", the other is "read the body and repair the command".
                if printf '%s' "$_out" | grep -q 'requires exclusive offline state ownership'
                then
                    _failed_agents+=("$_ag: WINDOW NOT EXCLUSIVE - the state root is still held")
                    local _win_msg="[$_ag: memory promote WINDOW NOT EXCLUSIVE -"
                    _win_msg+=" the state root is still held]"
                    __tac_info "Memory" "$_win_msg" "$C_Error"
                else
                    _failed_agents+=("$_ag: CLI refused (rc $_prc)")
                    __tac_info "Memory" \
                        "[$_ag: memory promote FAILED - CLI refused (rc $_prc)]" "$C_Error"
                fi
                __oc_purge_stderr "$_out"
                continue
            fi
            # A SUCCESS CODE IS NOT A SUCCESS (v46), AND NEITHER IS A FIELD I ASSUMED (v48).
            # Measured 2026-11-26 in a real offline window: `memory promote --json` DOES NOT
            # EMIT AN `ok` FIELD AT ALL.  Its keys are
            #   workspaceDir, storePath, lockPath, audit, candidates[, apply]
            # so v46's `.ok == true` was FALSE ON EVERY SUCCESSFUL RUN -- a gate that cannot
            # pass, which is the same class of defect it was written to repair.  The success
            # spelling here is the presence of the body's own structure plus a measured write.
            # `[secrets]` chatter goes to stderr and is merged by 2>&1, so the JSON starts at
            # the first line beginning with '{'.
            # A success code is not a success, and neither is a field I assumed (v46/v48).
            if _body_reason=$(__oc_purge_promote_body_reason "$_out")
            then
                _bad=$(( _bad + 1 ))
                _failed_agents+=("$_ag: $_body_reason")
                __oc_purge_stderr "[$_ag: memory promote $_body_reason]"
                __oc_purge_stderr "$_out"
                continue
            fi
            _sha_after=""
            [[ -f "$_mem" ]] && _sha_after=$(sha256sum "$_mem" | cut -d' ' -f1)
            # THE WRITE IS THE PROOF, NOT THE COUNT.  `.apply.applied` counts candidates the
            # scorer accepted; MEMORY.md growing is the only thing a next session can read.
            if [[ -n "$_sha_after" && "$_sha_after" != "$_sha_before" ]]
            then
                _ok=$(( _ok + 1 ))
            else
                # NOT A FAILURE, AND NOT SILENT.  Measured 2026-11-26: every lane's candidates
                # score BELOW the 0.75 default (hal tops at 0.486, finn 0.695, sarah 0.512) and
                # `uniqueQueries` reads 0 for all of them, so the diversity component is
                # structurally zero.  The honest wording for that is "nothing qualified", and
                # reporting it as FAILED would make the fleet look broken when it is the
                # promotion threshold that is unreachable.
                _none=$(( _none + 1 ))
            fi
        done
        # THE BANNER NEEDS THE OUTCOME, NOT JUST "the pass ran" (v60).  _promote_ok is 1 when the
        # offline pass executed, so the old banner said "14 flushed and promoted" on a run whose
        # own phase-2 line read "0 written, 14 nothing qualified" (measured 2026-12-01) — the
        # summary claiming a write that did not happen.  Only the written count is published,
        # because it is the one the banner reads; a published-but-unread variable is SC2034.
        OC_PURGE_PROMOTE_WRITTEN=$_ok
        # NAME THE FAILURE, NOT JUST THE COUNT (v71).  Measured 2026-12-04: the aggregate read
        # "1 FAILED of 4 - body+sha" and the body carried no agentId, so the operator had to
        # infer the lane from the flush order.  The list is published for the banner and said
        # in the phase-2 line, with the reason that decides the fix: budget vs refusal.
        local _failed_list=""
        for _ag in "${_failed_agents[@]}"
        do
            _failed_list+="${_failed_list:+; }$_ag"
        done
        OC_PURGE_PROMOTE_FAILED="$_failed_list"
        if (( _bad > 0 ))
        then
            # ONE ARGUMENT PER MESSAGE.  __tac_info takes (title, message, colour); a message
            # split across two literals before the colour makes the SECOND fragment the colour,
            # and the formatter prints the colour BEFORE the message — measured 2026-12-01:
            # "Memory  of 14 - below threshold, not an error][MEMORY.md promote: 0 written, 14
            # nothing qualified".  The counts were right and the line was unreadable.
            local _bad_msg="[MEMORY.md promote: $_ok written, $_none nothing qualified,"
            _bad_msg+=" $_bad FAILED of ${#_agents[@]} - ${_failed_list}]"
            __tac_info "Memory" "$_bad_msg" "$C_Error"
            return 1
        fi
        if (( _none > 0 ))
        then
            local _none_msg="[MEMORY.md promote: $_ok written, $_none nothing qualified"
            _none_msg+=" of ${#_agents[@]} - below threshold, not an error]"
            __tac_info "Memory" "$_none_msg" "$C_Warning"
            return 0
        fi
        __tac_info "Memory" \
            "[MEMORY.md promote: $_ok written of ${#_agents[@]} - MEMORY.md sha changed, not rc]" "$C_Success"
        return 0
    }

    # ASK INSIDE THE WINDOW, NOT BEFORE IT (D9, measured 2026-11-26 23:54Z).
    # The probe asks `memory promote`, which is REFUSED by admission while any Gateway serves.
    # Called here -- before __oc_purge_offline_window stops it -- the probe therefore read
    # "requires exclusive offline state ownership" on EVERY well-formed run and returned 1, so
    # the window was never opened and promote never ran.  The function's own header says it is
    # "called from INSIDE the offline window"; the call site contradicted it.  A probe that
    # can only ever see the precondition it is about to satisfy is not a probe.
    # So the window opens FIRST, and the admission question is asked where its answer means
    # something: inside, a refusal can only be the secret failing to resolve locally.
    _oc_promote_pass_with_probe() {
        if ! __oc_purge_promote_possible "${_agents[0]}"
        then
            local _did_msg="[promote DID NOT RUN - memory.cli is offline-only and its secret"
            _did_msg+=" did not resolve locally inside the window; MEMORY.md unchanged]"
            __tac_info "Memory" "$_did_msg" "$C_Error"
            return 1
        fi
        # THE STATUS MUST BE RETURNED EXPLICITLY. A bare `_oc_promote_pass` as the last
        # command returns its status, but this function has arm above it that can return 1 --
        # and bats test 23 measured status 0 where 1 was required once the indirection was
        # added, i.e. the gate's verdict stopped travelling. Name it.
        local _prc=0
        _oc_promote_pass || _prc=$?
        # THE SAME WINDOW OWNS THE STORE REPAIR (v63): these are the rows no CLI verb removes,
        # and a store-level write needs the state root unowned, which is exactly here. Its
        # status is kept apart from the promote's so a cleaned store cannot read as a failed
        # promote (or the reverse).
        __oc_purge_retire_orphan_rows
        OC_PURGE_ORPHANS_RC=$?
        # THE MAINS' TRANSCRIPTS ARE CLEARED IN THE SAME WINDOW (v67): no online verb empties
        # them -- measured 2026-12-02, `sessions.reset` returns ok and leaves every event in
        # place -- so the store is the only place it can happen, and the window is the only
        # safe moment to write it.
        __oc_purge_clear_main_transcripts "${_agents[@]}"
        OC_PURGE_TRANSCRIPTS_RC=$?
        __oc_purge_clear_cron_transcripts "${_agents[@]}"
        OC_PURGE_CRON_TRANSCRIPTS_RC=$?
        return $_prc
    }

    # A CI RUN IS A STATE-ROOT CONTENDER (v75).  Measured 2026-12-04: this window stopped the
    # gateway while CI run 47330722245 was in flight, and finn's promote then refused with
    # "requires exclusive offline state ownership" because the run's integration tests held the
    # state root.  The promote is DEFERRED, naming the run, instead of opening a window the run
    # owns; the resets proceed and the staged memory survives.
    local _ci=""
    _ci=$(__oc_purge_ci_in_flight)
    if [[ -n "$_ci" ]]
    then
        OC_PURGE_PROMOTE_DEFERRED="an in-flight CI run (${_ci%% *}, ${_ci##* }) holds the state root"
        local _defer_msg="[promote DEFERRED - ${OC_PURGE_PROMOTE_DEFERRED};"
        _defer_msg+=" the staged memory survives; re-run offline promote after the runner drains]"
        __tac_info "Memory" "$_defer_msg" "$C_Warning"
        return 0
    fi
    __oc_purge_offline_window _oc_promote_pass_with_probe
    local _rc=$?
    if (( _rc != 0 ))
    then
        __tac_info "Memory" "[promote pass INCOMPLETE - memory is staged but the prose was not written]" "$C_Error"
    fi
    return $_rc
}

# __oc_purge_memory_clause — build the banner's memory clause from the published outcome.
#
# WHY THIS IS ITS OWN FUNCTION (v71).  The banner said "PROMOTE DID NOT RUN" whenever
# `_promote_ok` was 0, the arm written for the PROBE-REFUSED case (v46).  Measured 2026-12-04, a
# PARTIAL pass (3 nothing qualified, 1 FAILED of 4) printed that same line while three agents had
# been evaluated and one had been terminated, so the summary claimed nothing had run.  The
# clause is derived here so a direct call can tell the three apart: a written count, a named
# partial failure, and an empty failure list (the probe refused).
# A GATE COUNT IS NOT A FLUSH COUNT (v73).  The first count is the RESET scope (rc 0 and rc 2);
# `_done`/`_none` are split out of it so the line says how many agents distilled and how many
# answered "history already processed".  A run with four no-ops printed "4 flushed" before this.
# Takes (flushed, resets, promote_ok, written, failed, done, none) and prints the leading
# ", memory: …" or nothing when there is no memory outcome to report.
function __oc_purge_memory_clause() {
    local _flushed="${1:-0}" _resets="${2:-0}" _promote_ok="${3:-0}"
    local _written="${4:-0}" _failed="${5:-}" _done="${6:-0}" _none="${7:-0}"
    local _deferred="${8:-}"
    if (( _flushed <= 0 )) || (( _resets <= 0 ))
    then
        return 0
    fi
    # A DEFERRAL IS NOT "below threshold" AND NOT "DID NOT RUN" (v75): the pass was refused
    # before it ran because a CI run held the state root, so the line names the run and says
    # what is owed.
    if [[ -n "$_deferred" ]]
    then
        printf ', memory: %s distilled, %s nothing to do, promote DEFERRED - %s' \
            "$_done" "$_none" "$_deferred"
        printf '; the staged memory survives; re-run offline promote after the runner drains'
        return 0
    fi
    if (( _promote_ok == 1 ))
    then
        if (( _written > 0 ))
        then
            printf ', memory: %s distilled, %s nothing to do, %s promoted' \
                "$_done" "$_none" "$_written"
        else
            printf ', memory: %s distilled, %s nothing to do, 0 promoted (below threshold)' \
                "$_done" "$_none"
        fi
        return 0
    fi
    if [[ -n "$_failed" ]]
    then
        printf ', memory: %s distilled, %s nothing to do, promote PARTIAL - %s' \
            "$_done" "$_none" "$_failed"
        printf '; the staged memory survives; re-run offline promote'
        return 0
    fi
    printf ', memory: %s distilled, %s nothing to do, PROMOTE DID NOT RUN' "$_done" "$_none"
}

# __oc_purge_promote_possible — 0 when `memory promote` can be admitted at all on this box.
# The probe asks OpenClaw and classifies its own answer, rather than predicting it: the refusal
# text names which admission rule refused, and an unreadable answer is NOT taken as an
# admission (a window that did not open must not be reported as one).
# It is called from INSIDE the offline window, where "not admitted" can only mean the secret
# still could not resolve -- so the two refusals are reported separately, because their fixes
# are different.
function __oc_purge_promote_possible() {
    local _out=""
    # swallow-ok: the rc is not the verdict here; the body is matched on the next line
    _out=$(timeout -k 10 120 openclaw memory promote --agent "$1" --json 2>&1) || true
    if [[ "$_out" == *"requires exclusive offline state ownership"* ]]
    then
        __tac_info "Memory" "[promote probe: still not admitted - a Gateway still owns the state root]" "$C_Error"
        return 1
    fi
    # RECOGNISE THE SUCCESS SPELLING (v48, rule 27).  A WORKING offline promote STILL PRINTS
    # the phrase this probe used to reject on: measured 2026-11-26, the successful body's stderr
    # carries
    #   [secrets] memory promote: gateway secrets.resolve unavailable (ECONNREFUSED ...
    #   ); resolved command secrets locally.
    # The old arm matched on the first half and refused a promote that had already worked, so
    # the window never ran.  The distinguishing clause is the SECOND half: "resolved command
    # secrets locally" is the success spelling, and its absence is the failure.
    if [[ "$_out" == *"secrets.resolve unavailable"* && "$_out" != *"resolved command secrets locally"* ]]
    then
        __tac_info "Memory" \
            "[promote probe: offline, but the secret still cannot resolve - MEMORY.md cannot be written]" "$C_Error"
        return 1
    fi
    # The success shape is the body's own structure; `ok` is not among its fields.
    local _pjson
    _pjson=$(printf '%s\n' "$_out" | sed -n '/^{/,$p')
    if printf '%s' "$_pjson" | jq -e 'has("workspaceDir") and has("candidates")' >/dev/null 2>&1 \
        && ! printf '%s' "$_pjson" | jq -e '.error != null' >/dev/null 2>&1
    then
        return 0
    fi
    __oc_purge_stderr "$_out"
    return 1
}

# __oc_purge_offline_window — stop the Gateway so the offline-only memory writes can run, run
# the caller's command, then GUARANTEE the Gateway comes back.  Returns 1 if it could not
# restart, 3 if the window was refused because this process lives in the Gateway's own cgroup,
# and says so loudly: a purge that leaves the fleet dark is worse than a purge that never ran.
#
# Wayne, 2026-11-25T19:06Z: "i dont mind purge closing the gateway as long as it starts again."
# That is a change of owner position.  v33 recorded "oc-purge NEVER stops or restarts the
# gateway" as a deliberate rule, and that rule was right for the reason it was written: the old
# version stopped the gateway to clear sessions/, which bought nothing.  This stop is different
# in kind -- `openclaw memory promote --apply` REFUSES while the Gateway owns the state root
# ("requires exclusive offline state ownership", measured 2026-11-25), so without an offline
# window the promote step can never run and the memory gate can only ever defer.
#
# The restart is a trap, not a following line: if the agent function dies, is interrupted, or
# the shell is told to exit, the Gateway still comes back.  A signal is not a bound unless the
# handler can land (rule 15), so the stop is bounded and the start is VERIFIED by asking
# `openclaw health`, not by `systemctl is-active` alone -- a unit can read active while the
# gateway is still binding its port.
function __oc_purge_offline_window() {
    local _svc="openclaw-gateway.service"
    local _cmd=("$@")
    if [[ ${#_cmd[@]} -eq 0 ]]
    then
        __tac_info "Offline" "[offline window: no command supplied]" "$C_Error"
        return 1
    fi
    # THE WINDOW'S OWN STOP WOULD KILL THIS RUN, SO THE FUNCTION REFUSES FROM THERE (v58).
    # `__oc_purge_owns_cgroup` was added in v54 (D7) to guard the CALLER, and the caller still
    # skips phase 2 when it answers yes -- but that guard is what proved this function's stop
    # kills its own caller, and a guard on one caller is not a property of the function.  A
    # `systemctl --user stop` is a cgroup kill (KillMode=mixed), so inside the gateway's cgroup
    # the command this function wraps would run and then the shell would die with the unit.
    # rc 3 = "not opened", distinct from the command's own status, so a caller can tell a
    # refused window from a promote that ran and failed.
    if __oc_purge_owns_cgroup
    then
        __tac_info "Offline" \
            "[offline window REFUSED - inside $_svc's cgroup; stopping it would kill this run]" \
            "$C_Error"
        return 3   # 3 = not opened (distinct from the wrapped command's own status)
    fi
    # swallow-ok: an inactive or absent unit IS the "already offline" answer; the caller then runs the command and the promote refusal reports itself
    if ! systemctl --user is-active -q "$_svc" 2>/dev/null
    then
        # Already offline (a maintenance window, or a stopped box): just run the command.
        __tac_info "Offline" "[Gateway not serving - no window to open; running the command]" "$C_Dim"
        "${_cmd[@]}"
        return $?
    fi

    local _restarted=0 _rc=0
    # The trap target: start the Gateway and wait for the PREDICATE (`openclaw health`), not
    # for systemd's `active` word, which reads active while the port is still binding.
    __oc_purge_gateway_restore() {
        (( _restarted == 1 )) && return 0
        _restarted=1
        systemctl --user start "$_svc" >/dev/null 2>&1
        # Verify at the predicate: the unit can read active before the port answers.
        local _i
        for (( _i = 1; _i <= 60; _i++ ))
        do
            # swallow-ok: a health probe that fails IS the retry condition; the loop's exhaustion is what reports the failure, loudly
            if timeout 10 openclaw health >/dev/null 2>&1
            then
                __tac_info "Offline" "[Gateway restarted and ANSWERING]" "$C_Success"
                return 0
            fi
            sleep 3
        done
        __tac_info "Offline" "[GATEWAY DID NOT COME BACK - start it by hand: systemctl --user start $_svc]" "$C_Error"
        return 1
    }
    trap '__oc_purge_gateway_restore; trap - EXIT INT TERM' EXIT INT TERM

    __tac_info "Offline" "[stopping $_svc for the memory promote]" "$C_Dim"
    # swallow-ok: the exit status IS the decision (rc 0 = stopped, non-zero = still up); systemd's error text is not read here, the branch below reports the outcome
    if ! timeout -k 30 180 systemctl --user stop "$_svc" 2>/dev/null
    then
        # The stop did not land, so the Gateway is STILL UP.  Run the command online (promote
        # will refuse and defer, which is honest) and do NOT run the restore arm -- nothing was
        # stopped, so "restarting" would be a false report of a window that never opened.
        trap - EXIT INT TERM
        __tac_info "Offline" "[could not stop the Gateway - continuing online, promote will defer]" "$C_Warning"
        "${_cmd[@]}"
        return $?
    fi

    __tac_info "Offline" "[Gateway stopped - offline window open]" "$C_Dim"
    "${_cmd[@]}"
    _rc=$?
    __oc_purge_gateway_restore || return 1
    trap - EXIT INT TERM
    return $_rc
}

# __oc_purge_memory_index_rows — count the durable memory rows for a store, 0 when unreadable.
# Used only as a before/after reading, so an unreadable store reads 0 on both sides and the
# gate falls through to the candidate/DREAMS arms rather than passing on a phantom increase.
function __oc_purge_memory_index_rows() {
    local _db="${1:-}"
    [[ -f "$_db" ]] || { printf '0\n'; return 0; }
    local _n
    # The store read is a before/after witness only: an unreadable or absent store reads 0
    # on BOTH sides, so the gate falls through to the candidate/DREAMS arms rather than
    # passing on a phantom increase. The marker is inline because the scanner attaches a
    # marker only to the line directly below it, and the redirection is on the continued line.
    _n=$(timeout 30 sqlite3 "file:$_db?mode=ro" \
        "select count(*) from memory_index_sources;" 2>/dev/null) || _n=0  # swallow-ok: unreadable reads 0 both sides
    [[ "$_n" =~ ^[0-9]+$ ]] || _n=0
    printf '%s\n' "$_n"
}

# ---------------------------------------------------------------------------
# oc-purge — Reset every agent: delete every stored non-main, non-cron session, reset the
# configured main to empty, repair any tombstoned main, prune the session files no store
# row names, and read the roster back.  Agent mains and cron sessions are KEPT and
# reported.
# Usage: oc purge [--dry-run]
#
# NEVER STOPS OR RESTARTS THE GATEWAY.  The store delete and the main reset run over RPC,
# so a SERVING gateway is the precondition: it is started only when it does not already
# answer, and a gateway that answers is left alone.  The outage the old version took
# bought nothing — its only purpose was clearing sessions/, and that clear was the defect.
#
# WHY THIS IS NOT "DELETE FILES" (measured 2026-10-18).  The gateway's sessions live in
# each agent's agent/openclaw-agent.sqlite, not in sessions/: the roster read 47 sessions
# across 14 agents on this box while the directories held two archives.  Deleting
# directories alone leaves every session, every tombstone and every cold-archive
# reference in place.  Two live failures proved it the same day: Hal's WhatsApp session
# was in a SessionRestartRecoveryTombstoneError retry loop (status 'failed' in
# session_windows, absent from the roster), and a cold archive missing under
# sessions/cold/ failed the usage-cost refresh on every pass.  The reset therefore goes
# through the CLI's own `sessions delete`, which removes the store rows and their live
# artifacts, and the roster is read back afterwards.
#
# WHAT sessions/ HOLDS (measured 2026-10-23).  Only `<uuid>.jsonl.deleted.<ts>.<hash>.zst`
# archives written by `sessions delete`; the live transcripts are `transcript_events` in
# the store.  Each file is named by an `archive_name` row in `session_transcript_archives`
# (and, for cold archives, `session_transcript_cold_archives`), so a blanket
# `rm -rf sessions/` ORPHANS those rows — measured: hal, finn and juno each held one file
# matching one row, while `del` held zero files and one row.  The prune is ORPHAN-ONLY: a
# file goes only when neither table names it, `cold/` is never walked, and a file whose
# store cannot be read is KEPT.
#
# ORDER: ensure serving -> delete store rows -> reset main -> repair tombstone -> prune
# orphans -> read the roster back.  Nothing here stops the gateway, so a gateway that is
# not serving is STARTED, never restarted, and a refusal names that nothing was deleted.
# ---------------------------------------------------------------------------
# __oc_purge_wait_rpc — 0 once the gateway answers `health` with ok:true, 1 at the bound.
#
# A PORT IS NOT A SERVER (measured 2026-10-23) and ONE SAMPLE IS NOT A WAIT (measured the
# same day): a restart took 38.1 s to log `http server listening` while the old step probed
# once with the CLI's own 10 s default and refused a gateway that was still starting.  So
# this waits, bounded by OC_PURGE_HEALTH_S (default 300 s), polling every
# OC_PURGE_HEALTH_STEP_S (default 5 s), and prints its state and the time left on the same
# cadence.  [$1] overrides the bound (a short probe asks "is it serving NOW?") and [$2] = 1
# silences the final probe dump, for a caller that only needs the yes/no.
function __oc_purge_wait_rpc() {
    local _bound="${1:-${OC_PURGE_HEALTH_S:-300}}" _quiet="${2:-0}"
    local _step="${OC_PURGE_HEALTH_STEP_S:-5}"
    local _progress="${OC_PURGE_PROGRESS_S:-15}"
    local _unit="openclaw-gateway.service"
    local _waited=0 _probe="" _state=""
    (( _step > 0 )) || _step=1
    while (( _waited < _bound ))
    do
        if _probe=$(timeout -k 10 45 openclaw gateway call health --json 2>&1) \
            && printf '%s\n' "$_probe" | jq -e '.ok == true' >/dev/null 2>&1
        then
            return 0
        fi
        sleep "$_step"
        _waited=$(( _waited + _step ))
        if (( _progress > 0 && _waited % _progress == 0 && _waited < _bound ))
        then
            # swallow-ok: an unreadable unit state is named unknown and does not decide
            _state=$(systemctl --user show -p ActiveState --value "$_unit" 2>/dev/null | tr -d ' \n')
            __tac_info "Gateway" \
                "[up, not answering RPC yet — ${_state:-unknown}, $(( _bound - _waited ))s left]" "$C_Dim"
        fi
    done
    (( _quiet )) || __oc_purge_stderr "$_probe"
    return 1
}

# __oc_purge_ensure_serving — 0 once the gateway is SERVING; START it only when it is not.
#
# The store delete and the reset run over RPC, so a serving gateway is the precondition.
# A gateway that already answers is never touched: no stop, no restart.  The short probe
# asks "is it serving now?" without spending the full cold-start budget on it.
function __oc_purge_ensure_serving() {
    __oc_purge_wait_rpc "${OC_PURGE_PROBE_S:-5}" 1 && return 0
    __tac_info "Gateway" "[STARTING - the store delete runs over RPC]" "$C_Warning"
    __so_start_gateway "openclaw-gateway.service" || return 1
    __oc_purge_wait_rpc
}

# __oc_purge_session_keys — every session key the stores hold, one per line.
# The roster omits FAILED sessions, so each agent's store is read as well (measured
# 2026-10-18: Hal's tombstoned WhatsApp session was in session_windows with status
# 'failed' and in no `sessions --all-agents` row).  Reads only; the delete goes through
# the CLI so the gateway, not this script, owns the mutation.
function __oc_purge_session_keys() {
    local _db
    {
        timeout -k 10 60 openclaw sessions --all-agents --json \
            | jq -r '.sessions[].key'
        for _db in "$OC_AGENTS"/*/agent/openclaw-agent.sqlite
        do
            [[ -f "$_db" ]] || continue
            timeout 30 sqlite3 "file:$_db?mode=ro" \
                "select distinct session_key from session_windows;"
        done
    } | sed '/^[[:space:]]*$/d' | sort -u
}

# __oc_purge_agent_ids — every CONFIGURED agent's id, one per line, from the roster's own
# `stores[]`.  Exit 1 when the body is not the roster shape, so "could not tell" is never
# reported as an empty fleet.
#
# WHY (v77).  The reset loop walks the mains that exist, not the agents that should have one:
# measured 2026-12-04, ten of fourteen agents (aris, chief, del, juno, kai, lyra, marlowe,
# nexus, rook, vigil) held no session row at all and produced no line, under a header that
# claimed "every agent main".  The roster is already this command's source for keys, and its
# `stores[]` names every agent, including one whose store is empty.
function __oc_purge_agent_ids() {
    local _body
    # swallow-ok: a failed or silent roster answers the shape check on the next line
    _body=$(timeout -k 10 60 openclaw sessions --all-agents --json 2>/dev/null) || return 1
    printf '%s\n' "$_body" \
        | jq -e 'has("stores") and (.stores | type == "array")' >/dev/null 2>&1 || return 1
    printf '%s\n' "$_body" | jq -r '.stores[]?.agentId | select(. != null and . != "")'
}

# __oc_purge_report_absent_mains — NAME every configured agent that has no main session.
# Prints nothing when every agent has one; names an unreadable agent list as a reporting gap.
# ONE place, so the preview and the real run cannot disagree about who is missing a main.
function __oc_purge_report_absent_mains() {
    local _fleet="" _has_main="" _absent="" _absent_n=0 _absent_list="" _msg=""
    if ! _fleet=$(__oc_purge_agent_ids)
    then
        __tac_info "Sessions" \
            "[the agent list could not be read - agents with no main session cannot be named]" \
            "$C_Warning"
        return 0
    fi
    _has_main=$(__oc_purge_session_keys \
        | sed -n 's/^agent:\(.*\):main$/\1/p' | sort -u)
    _absent=$(comm -23 \
        <(printf '%s\n' "$_fleet" | sed '/^[[:space:]]*$/d' | sort -u) \
        <(printf '%s\n' "$_has_main" | sed '/^[[:space:]]*$/d' | sort -u))
    [[ -n "$_absent" ]] || return 0
    _absent_n=$(printf '%s\n' "$_absent" | wc -l)
    _absent_list=$(printf '%s\n' "$_absent" | paste -sd ' ' -)
    _msg="[$_absent_n agent(s) have NO main session to empty: $_absent_list]"
    __tac_info "Sessions" "$_msg" "$C_Warning"
    __tac_info "Sessions" \
        "[a main is created when each of those lanes next runs - no reset was owed]" "$C_Dim"
}

# __oc_purge_delete_sessions — delete every stored session through the serving gateway.
# Prints the number of keys it asked to delete.  Returns 1 when the delete did not land,
# with the CLI's own output on stderr rather than discarded.
function __oc_purge_delete_sessions() {
    local _key _out="" _mains=0 _cron=0 _runs=0 _cls
    local -a _all=()
    # The KEPT classes are counted here for the report; the DELETE SET comes from
    # __oc_purge_delete_keys, the same function the dry run calls, so the preview cannot list a
    # set this batch does not perform.  Counting and selecting are deliberately separate: the
    # counts describe what was scanned, the batch acts on one derivation.
    while IFS= read -r _key
    do
        [[ -n "$_key" ]] || continue
        _all+=("$_key")
        _cls=$(__oc_purge_classify_key "$_key")
        # Counts describe what was SCANNED; the delete set comes from __oc_purge_delete_keys
        # below.
        case "$_cls" in
            # No `*` arm on purpose: a class this block does not name is simply not counted,
            # and a catch-all would make an unrecognised key look like a known one.
            main)    _mains=$(( _mains + 1 )) ;;   # CLI refuses mains; reset instead
            cronjob) _cron=$(( _cron + 1 ))   ;;   # automation state, kept (2026-10-23)
            cronrun) _runs=$(( _runs + 1 )) ;;     # one execution: deleted
        esac
    done < <(__oc_purge_session_keys)

    # ONE derivation of what is deleted.
    local -a _keys=()
    while IFS= read -r _key
    do
        [[ -n "$_key" ]] || continue
        _keys+=("$_key")
    done < <(__oc_purge_delete_keys)

    # THE BATCH IS PER AGENT (v46).  Measured 2026-11-25: one `sessions delete` over 21 keys, of
    # which the CLI refused a single `:run:` key it did not list, failed the WHOLE batch -- the
    # run printed "1 FAILED" and every cron-run transcript stayed in its store.  A fleet-wide
    # batch makes one unlisted key everyone's problem; per agent, a refusal is that agent's
    # failure and the other thirteen still land.  A refusal counts as a failure, never a skip.
    local _deleted=0 _dfail=0 _invisible=0 _agent _batch _gone=0 _unread=0
    local -a _batch_keys=()
    local -A _seen=()
    for _key in "${_keys[@]}"
    do
        _agent="${_key#agent:}"; _agent="${_agent%%:*}"
        _seen["$_agent"]=1
    done
    for _agent in $(printf '%s\n' "${!_seen[@]}" | sort)
    do
        _batch_keys=()
        for _key in "${_keys[@]}"
        do
            [[ "${_key#agent:}" == "$_agent:"* ]] || continue
            _batch_keys+=("$_key")
        done
        (( ${#_batch_keys[@]} > 0 )) || continue
        local _ok_body=1 _exited_zero=1
        if ! _out=$(timeout -k 15 300 openclaw sessions delete "${_batch_keys[@]}" --yes --json 2>&1)
        then
            _ok_body=0
            _exited_zero=0
        elif ! printf '%s' "$_out" | jq -e '.ok != false' >/dev/null 2>&1
        then
            _ok_body=0
        fi
        if (( _ok_body == 1 ))
        then
            _deleted=$(( _deleted + ${#_batch_keys[@]} ))
        else
            # `not_found` IS NOT A REFUSAL (v50).  Measured 2026-11-26 in a real purge: 21 keys
            # answered `"status":"not_found"` while the store still held a `session_windows` row
            # for each, status `done`.  The CLI's delete reads a roster those rows are absent
            # from, so it cannot see them -- and `sessions cleanup --fix-missing` (which removes
            # store entries whose transcript files are gone) does not see them either, on the
            # same store.  The desired END STATE for a `:run:` key is "absent", and a key the CLI
            # reports not_found is already in that state from the CLI's point of view. Two very
            # different things share that answer, so they are counted apart:
            #   * EVERY key in the batch is not_found  -> the CLI could not see the batch at all.
            #     Not a failure it caused, and not a deletion: counted as INVISIBLE and reported
            #     with the store count that proves the rows still exist.
            #   * mixed / other errors                 -> a real refusal, counted as FAILED.
            # Closer to the socket than this would need the CLI to name why it cannot see a row
            # its own store holds; until then the honest report is "N invisible", with the
            # store row count as the witness.
            local _nf
            # swallow-ok: a failed parse reads 0 on the next line (nothing was invisible)
            _nf=$(printf '%s' "$_out" | jq -r '[.results[]? | select(.status=="not_found")] | length' 2>/dev/null)
            [[ "$_nf" =~ ^[0-9]+$ ]] || _nf=0
            # swallow-ok: a failed parse reads 0 on the next line (no key was deleted)
            _okdel=$(printf '%s' "$_out" | jq -r '[.results[]? | select(.status=="deleted")] | length' 2>/dev/null)
            [[ "$_okdel" =~ ^[0-9]+$ ]] || _okdel=0
            # AN UNPARSEABLE BODY IS NOT EVIDENCE OF A REFUSAL (v51).  The batch is only sent
            # for keys the store holds AND the classifier did not keep, so the CLI's `not_found`
            # answer is the shape a key it cannot describe takes.  When the body says nothing at
            # all, that answer is indistinguishable from `not_found` -- and the honest thing is
            # to ask the STORE, which is the witness the read-back already uses, rather than to
            # call 14 healthy agent stores "REFUSED" because their CLI prints no JSON.  Measured
            # 2026-11-26: a delete mock with no body made a correct purge report 1 FAILED.
            #   empty or unparsed body -> the keys still sit in the store, so they are counted
            #                             INVISIBLE (reported with the store count) unless the
            #                             store no longer holds them, in which case they are
            #                             counted DELETED.
            # A NON-ZERO EXIT IS A REFUSAL (v51).  The silent-body arm is for a CLI that exited
            # 0 and said nothing -- the shape a `not_found` batch takes when its report is
            # empty.  A CLI that exited non-zero HAS refused, whatever it printed, and asking
            # the store then would relabel the refusal as "invisible".  Measured 2026-11-26: the
            # mixed-batch case (one agent refused, one landed) read 2 refusals instead of 1.
            if (( _exited_zero == 1 )) && ! printf '%s' "$_out" | jq -e '.' >/dev/null 2>&1
            then
                local _gone=0
                for _key in "${_batch_keys[@]}"
                do
                    # `case "$(fn)"` CANNOT SEE THE STATUS (measured: an empty substitution
                    # matches `*)`, so a 0 that prints nothing fell through to the failure arm).
                    # Capture first, then branch on the code.
                    __oc_purge_store_still_holds "$_key"
                    # 0 = still stored -> invisible; 1 = gone -> deleted; 2 = unreadable
                    # -> a failure.  The codes are the helper's interface, named here.
                    case "$?" in
                        0) : ;;
                        1) _gone=$(( _gone + 1 )) ;;
                        *) _dfail=$(( _dfail + 1 ))
                           __tac_info "Sessions" \
                               "[$_agent: cannot read the store back for $_key]" "$C_Error" ;;
                    esac
                done
                _deleted=$(( _deleted + _gone ))
                _invisible=$(( _invisible + ${#_batch_keys[@]} - _gone - _dfail ))
                continue
            fi
            if (( _nf == ${#_batch_keys[@]} ))
            then
                _invisible=$(( _invisible + _nf ))
            elif (( _nf > 0 )) && (( _nf + _okdel == ${#_batch_keys[@]} ))
            then
                # A MIXED BATCH WITH NO REAL REFUSAL IS NOT A REFUSAL (v58).  Measured
                # 2026-12-01 in a real purge: four batches answered `ok:false` holding four
                # `not_found` results and one `ok:true` — the CLI fails a batch when ANY key it
                # was handed is absent — and the run reported "at least one agent's delete batch
                # was REFUSED" and exited 1, though every one of those keys had gone before it
                # began.  The absent keys are resolved against the STORE (see
                # __oc_purge_absent_counts): gone counts deleted, still held counts invisible,
                # unreadable counts a failure.  A result refusing for any OTHER reason, or a
                # non-zero exit, still takes the refusal arm below, so a real partial failure is
                # not laundered by this.
                # Two integers from a helper of this same file; an empty read is 0 0.
                read -r _gone _unread <<< "$(__oc_purge_absent_counts "$_out")"
                _deleted=$(( _deleted + _okdel + _gone ))
                _dfail=$(( _dfail + _unread ))
                _invisible=$(( _invisible + _nf - _gone - _unread ))
                (( _unread == 0 )) || __tac_info "Sessions" \
                    "[$_agent: ${_unread} absent key(s) could not be read back from the store]" "$C_Warning"
            else
                _dfail=$(( _dfail + 1 ))
                __tac_info "Sessions" \
                    "[$_agent: delete REFUSED for ${#_batch_keys[@]} key(s) - reported, not claimed]" "$C_Error"
                __oc_purge_stderr "$_out"
            fi
        fi
    done

    printf '%s %s %s %s %s %s\n' "$_deleted" "$_mains" "$_cron" "$_runs" "$_dfail" "$_invisible"
    (( ${#_keys[@]} == 0 )) && return 0
    (( _dfail == 0 )) || return 1
    return 0
}

# __oc_purge_stderr — the one place this command writes a diagnostic to stderr, so a
# scan whose stdout is the RESULT list cannot be corrupted by its own warnings.
function __oc_purge_stderr() {
    # An EMPTY body has nothing to report.  Callers pass the CLI's captured output even
    # when the CLI printed none — a refusal with a silent body leaves it "" — and
    # `printf '%s\n' ""` then writes a bare newline.  Measured 2026-11-26: that phantom
    # line prepended an empty first line to the delete report, so its own regression test
    # (which pins the report line exactly) failed on noise rather than on a count.
    [[ -n "${1:-}" ]] || return 0
    printf '%s\n' "$1" >&2
}

# __oc_purge_agent_store — the store path owning a session key; empty when the key is not
# agent-qualified (nothing to read) or the store is absent.
function __oc_purge_agent_store() {
    local _key="$1"
    local _agent
    [[ "$_key" == agent:*:* ]] || return 0
    _agent="${_key#agent:}"
    _agent="${_agent%%:*}"
    printf '%s\n' "$OC_AGENTS/$_agent/agent/openclaw-agent.sqlite"
}

# __oc_purge_store_read — one value from an agent store, read-only.
function __oc_purge_store_read() {
    local _db="$1"
    local _sql="$2"
    [[ -f "$_db" ]] || return 1
    timeout -k 10 30 sqlite3 "file:$_db?mode=ro" "$_sql"
}

# __oc_purge_store_left_count — print how many session_windows rows across ALL agent stores
# are neither a main nor a cron JOB (i.e. the class this command claims to have removed).
# Exit 1 when a store cannot be read, so "could not tell" is never reported as 0 -- the same
# rule the orphan prune follows, for the same reason.
#
# WHY A SECOND COUNT EXISTS (v46).  The CLI roster omits rows the stores still hold, so a
# verify that reads only the roster can be green while the defect is present.  Measured
# 2026-11-25: roster said 0 non-main sessions, stores held 21 `:run:` rows.
function __oc_purge_store_left_count() {
    local _db _n _total=0 _bad=0
    for _db in "$OC_AGENTS"/*/agent/openclaw-agent.sqlite
    do
        [[ -f "$_db" ]] || continue
        if ! _n=$(timeout -k 10 30 sqlite3 "file:$_db?mode=ro" \
            "select count(distinct session_key) from session_windows;")
        then
            _bad=$(( _bad + 1 )); continue
        fi
        [[ "$_n" =~ ^[0-9]+$ ]] || { _bad=$(( _bad + 1 )); continue; }
        # Count the class here rather than in SQL: the classifier is ONE shell function, and a
        # second implementation in SQL is exactly the drift this file has already paid for.
        while IFS= read -r _key
        do
            [[ -n "$_key" ]] || continue
            case "$(__oc_purge_classify_key "$_key")" in
                main|cronjob) : ;;
                *) _total=$(( _total + 1 )) ;;
            esac
        done < <(timeout -k 10 30 sqlite3 "file:$_db?mode=ro" \
            "select distinct session_key from session_windows;")
    done
    printf '%s\n' "$_total"
    (( _bad == 0 ))
}

# __oc_purge_store_left_keys — the population __oc_purge_store_left_count counts, as KEYS (one
# per line, de-duplicated across stores).  A count cannot answer the question the read-back now
# asks -- "of these leftovers, which can the gateway actually see?" -- so the keys have to
# travel.  The classifier is the same shell function the delete uses; there is no second
# implementation.
# __oc_purge_store_still_holds — 0 = the key still has a row in its store, 1 = it does not,
# 2 = the store could not be read.  The three are kept apart for the same reason the census
# keeps them apart: "could not tell" must never be reported as either answer.  Used by the
# delete arm when the CLI returns no parseable body, so a silent CLI is resolved against the
# STORE rather than against a guess about what it meant.
function __oc_purge_store_still_holds() {
    local _key="$1"
    local _db _n
    _db=$(__oc_purge_agent_store "$_key")
    # 2 = the store could not be read; never reported as either answer
    [[ -n "$_db" && -f "$_db" ]] || return 2
    local _sql="select count(*) from session_windows where session_key='$_key';"
    # swallow-ok: an unreadable store returns code 2 below, never gone or still stored
    _n=$(timeout -k 10 30 sqlite3 "file:$_db?mode=ro" "$_sql" 2>/dev/null)
    # 2 = the read failed (the assignment carries sqlite3's status)
    [[ $? -eq 0 ]] || return 2
    # 2 = the store answered with something that is not a count
    [[ "$_n" =~ ^[0-9]+$ ]] || return 2
    (( _n > 0 )) && return 0
    return 1
}

# __oc_purge_absent_counts <body> — echo "<gone> <unread>" for a batch whose only failures
# were `not_found`.
#
# A `not_found` key is resolved against the STORE, the witness the empty-body arm already uses:
# gone from `session_windows` counts a deletion that did land, still held counts invisible (the
# roster the CLI reads cannot see a row its own store holds), and an unreadable store counts a
# failure rather than either answer.  Split out of __oc_purge_delete_sessions so that function
# stays under the §18.3 100-line bound.
function __oc_purge_absent_counts() {
    local _body="$1"
    local _q='.results[]? | select(.status=="not_found") | .key'
    local _raw="" _key _gone=0 _unread=0
    # swallow-ok: a failed parse leaves no keys, and no keys is the honest answer here
    _raw=$(printf '%s' "$_body" | jq -r "$_q" 2>/dev/null)
    while IFS= read -r _key
    do
        [[ -n "$_key" ]] || continue
        __oc_purge_store_still_holds "$_key"
        case "$?" in
            1) _gone=$(( _gone + 1 )) ;;
            2) _unread=$(( _unread + 1 )) ;;
            *) : ;;
        esac
    done <<< "$_raw"
    printf '%s %s\n' "$_gone" "$_unread"
}

# __oc_purge_store_left_keys — the leftover keys themselves.
function __oc_purge_store_left_keys() {
    local _db _key
    for _db in "$OC_AGENTS"/*/agent/openclaw-agent.sqlite
    do
        [[ -f "$_db" ]] || continue
        # swallow-ok: an unreadable store contributes no keys; the census refuses such a run
        timeout -k 10 30 sqlite3 "file:$_db?mode=ro" "select distinct session_key from session_windows;" 2>/dev/null
    done | sed '/^[[:space:]]*$/d' | sort -u | while IFS= read -r _key
    do
        case "$(__oc_purge_classify_key "$_key")" in
            main|cronjob) : ;;
            *) printf '%s\n' "$_key" ;;
        esac
    done
}

# __oc_purge_prune_orphans — delete only the session files NO store row names.
#
# sessions/ holds `<uuid>.jsonl.deleted.<ts>.<hash>.zst` archives, and each one is named by
# an `archive_name` row in the same agent's store (`session_transcript_archives`, or
# `session_transcript_cold_archives` for cold/).  A blanket clear ORPHANS those rows
# (measured 2026-10-23: `del` held zero files and one row), so a file goes only when
# neither table names it.  `cold/` is never walked — its rows are the reason the directory
# is kept — and a file whose store cannot be READ is kept too: "could not tell" is not
# "unreferenced".  Prints the number pruned.
function __oc_purge_prune_orphans() {
    local _db _dir _file _base _named _cold _cold_sql
    local _pruned=0
    for _db in "$OC_AGENTS"/*/agent/openclaw-agent.sqlite
    do
        [[ -f "$_db" ]] || continue
        _dir="$(dirname "$(dirname "$_db")")/sessions"
        [[ -d "$_dir" ]] || continue
        while IFS= read -r _file
        do
            _base=$(basename "$_file")
            _base=${_base//\'/\'\'}
            _named=$(__oc_purge_store_read "$_db" \
                "select archive_name from session_transcript_archives where archive_name='$_base';") \
                || continue   # an unreadable store keeps the file
            [[ -z "$_named" ]] || continue
            _cold_sql="select archive_name from session_transcript_cold_archives where archive_name='$_base';"
            # swallow-ok: a store without the cold table names no file, so the file is kept
            _cold=$(__oc_purge_store_read "$_db" "$_cold_sql" 2>/dev/null) || _cold=""
            [[ -z "$_cold" ]] || continue
            if rm -f "$_file"
            then
                _pruned=$(( _pruned + 1 ))
            else
                __oc_purge_stderr "(could not prune $_file)"
            fi
        done < <(find "$_dir" -mindepth 1 -maxdepth 1 -type f)
    done
    printf '%s\n' "$_pruned"
}

# __oc_purge_store_has_nodes — 0 when the store carries session_nodes, 2 when it does not
# (an older fixture or an agent that never stored a session), 1 when the store cannot be
# read at all.  The three are kept apart so an unreadable store is a FAILURE, not a skip.
function __oc_purge_store_has_nodes() {
    local _db="$1"
    local _n
    _n=$(__oc_purge_store_read "$_db" \
        "select count(*) from sqlite_master where type='table' and name='session_nodes';") || return 1
    [[ "$_n" == "1" ]] || return 2   # 2 = store has no session_nodes
    return 0
}

# __oc_purge_rpc — one gateway method call, bounded.  A JSON body with ok != true is a
# failure even when the CLI exits 0 (measured: sessions delete --dry-run did exactly that).
function __oc_purge_rpc() {
    local _method="$1"
    local _params="$2"
    local _out
    if ! _out=$(timeout -k 15 120 openclaw gateway call "$_method" \
        --params "$_params" --json 2>&1)
    then
        __oc_purge_stderr "$_out"
        return 1
    fi
    if ! printf '%s\n' "$_out" | jq -e '.ok == true' >/dev/null 2>&1
    then
        __oc_purge_stderr "$_out"
        return 1
    fi
    return 0
}

# __oc_purge_rpc_capture — as __oc_purge_rpc, but leaves the body in __OC_PURGE_RPC_OUT so a
# caller can tell WHICH refusal it got.  The tombstone refusal is not a generic failure: it
# has its own supported path, and treating it as "failed" hides the only remedy there is.
function __oc_purge_rpc_capture() {
    local _method="$1"
    local _params="$2"
    __OC_PURGE_RPC_OUT=""
    if ! __OC_PURGE_RPC_OUT=$(timeout -k 15 120 openclaw gateway call "$_method" \
        --params "$_params" --json 2>&1)
    then
        __oc_purge_stderr "$__OC_PURGE_RPC_OUT"
        return 1
    fi
    if ! printf '%s\n' "$__OC_PURGE_RPC_OUT" | jq -e '.ok == true' >/dev/null 2>&1
    then
        __oc_purge_stderr "$__OC_PURGE_RPC_OUT"
        return 1
    fi
    return 0
}

# __oc_purge_reset_main — reset one main session in place.  0 = reset and read back clean,
# 3 = nothing to reset, 1 = failed.  `sessions delete` refuses a main, so the supported
# path is patch (only when archived) then reset, each bounded by the store's session id.
# The read-back is the STORE: archivedAt and mainRestartRecovery both gone.
function __oc_purge_reset_main() {
    local _key="$1"
    local _db
    local _sid
    local _archived
    local _state
    local _agent
    local _params
    _db=$(__oc_purge_agent_store "$_key")
    [[ -n "$_db" ]] || return 3   # 3 = nothing to reset
    [[ -f "$_db" ]] || return 3   # 3 = nothing to reset
    __oc_purge_store_has_nodes "$_db"
    case $? in
        0) ;;
        2) return 3 ;;   # 3 = nothing to reset
        *) return 1 ;;
    esac
    _sid=$(__oc_purge_store_read "$_db" \
        "select current_session_id from session_nodes where session_key='$_key';") || return 1
    [[ -n "$_sid" ]] || return 3   # 3 = nothing to reset
    _agent="${_key#agent:}"
    _agent="${_agent%%:*}"
    _archived=$(__oc_purge_store_read "$_db" "
        select coalesce(json_extract(entry_json,'\$.archivedAt'),'')
        from session_nodes where session_key='$_key';") || return 1
    if [[ -n "$_archived" ]]
    then
        _params=$(jq -cn --arg k "$_key" --arg a "$_agent" --arg s "$_sid" \
            '{key:$k,agentId:$a,expectedSessionId:$s,archived:false}') || return 1
        __oc_purge_rpc "sessions.patch" "$_params" || return 1
        _sid=$(__oc_purge_store_read "$_db" \
            "select current_session_id from session_nodes where session_key='$_key';") || return 1
        [[ -n "$_sid" ]] || return 1
    fi
    _params=$(jq -cn --arg k "$_key" --arg a "$_agent" --arg s "$_sid" \
        '{key:$k,agentId:$a,expectedSessionId:$s}') || return 1
    if ! __oc_purge_rpc_capture "sessions.reset" "$_params"
    then
        # A build that TOMBSTONES a main (restart recovery) refuses this reset with
        # "ended during restart recovery. Use /new or /reset" — the reset is refused BY the
        # tombstone, so retrying it is the one thing that cannot work.  `sessions.recover` is
        # the supported replacement path: it starts a continuation in a NEW session.
        # Measured 2026-10-29 on 2026.10.10-beta.4: recover returns ok and creates that
        # successor, and the tombstone row REMAINS (the lane still reads `failed`, and the
        # doctor's wedged count is unchanged).  So this returns 4 — successor started,
        # tombstone still set — and NEVER reports a repair.
        if [[ "$__OC_PURGE_RPC_OUT" == *"ended during restart recovery"* ]]
        then
            local _rec_params
            _rec_params=$(jq -cn --arg k "$_key" '{key:$k}') || return 1
            if __oc_purge_rpc "sessions.recover" "$_rec_params"
            then
                return 4   # 4 = successor started, tombstone left set
            fi
            return 1
        fi
        return 1
    fi
    _state=$(__oc_purge_store_read "$_db" "
        select case when json_extract(entry_json,'\$.mainRestartRecovery') is null
            and json_extract(entry_json,'\$.archivedAt') is null
            then 'clean' else 'dirty' end
        from session_nodes where session_key='$_key';") || return 1
    [[ "$_state" == "clean" ]]
}

# __oc_purge_broken_tombstones — "<key>\t<missing successor>" for every main whose recovery
# tombstone names a successor the store no longer holds.  That is the shape that refuses
# recovery; a tombstone whose successor IS present is left to the gateway's own recovery.
function __oc_purge_broken_tombstones() {
    local _db
    local _key
    local _recovered
    local _exists
    for _db in "$OC_AGENTS"/*/agent/openclaw-agent.sqlite
    do
        [[ -f "$_db" ]] || continue
        __oc_purge_store_has_nodes "$_db"
        case $? in
            0) ;;
            2) continue ;;
            *) __oc_purge_stderr "(unreadable tombstone state: $_db)"; continue ;;
        esac
        while IFS='|' read -r _key _recovered
        do
            [[ -n "$_key" && -n "$_recovered" ]] || continue
            _exists=$(__oc_purge_store_read "$_db" "
                select (select count(*) from session_nodes where session_key='$_recovered')
                     + (select count(*) from session_windows where session_key='$_recovered');") \
                || { __oc_purge_stderr "(unreadable successor state: $_db)"; continue; }
            if [[ "$_exists" == "0" ]]
            then
                printf '%s\t%s\n' "$_key" "$_recovered"
            fi
        done < <(__oc_purge_store_read "$_db" "
            select session_key,
                   json_extract(entry_json,'\$.mainRestartRecovery.tombstone.recoveredSessionKey')
            from session_nodes
            where session_key like '%:main'
              and json_extract(entry_json,'\$.mainRestartRecovery.tombstone') is not null;")
    done
}

# oc-purge — see the header above for the order and what is no longer out of scope.
# __oc_purge_reset_scope — the reset scope, derived in ONE place so the preview and the real
# run cannot disagree.  Measured defect (2026-10-29): the dry run read
# ${OC_PURGE_RESET_MAIN-hal} while the real run read ${OC_PURGE_RESET_MAIN-all}, so with the
# variable UNSET the preview named one main and the run reset all fourteen.
#   unset -> "all" (every main) · explicit empty -> "" (reset disabled) · "all" -> "all"
#   any other value -> that agent's name
function __oc_purge_reset_scope() {
    printf '%s\n' "${OC_PURGE_RESET_MAIN-all}"
}

# __oc_purge_self_agent — the agent whose main session owns THIS shell, or nothing.
#
# WHY (measured 2026-11-26, D6 in workspace-hal/reports/2026-11-26-oc-purge-plan.md). The
# reset loop walks `__oc_purge_session_keys | grep -E ':main$' | sort -u`, i.e. alphabetical:
# aris, chief, del, finn, hal, jarvis, ...  The 14:47 run was launched from hal's own main, so
# the FIFTH reset (hal, 14:51:34) terminated the agent turn that owned the exec running the
# loop -- holderSignalAborted=true on a 57.6-minute holder -- and the run stopped there. Five
# of fourteen mains were reset; nine kept their pre-run ids; phase 2 never opened because the
# process that would have stopped the gateway was gone. A destructive command must not be
# able to kill its own driver, so purge REFUSES to reset the main it is itself running in.
#
# TWO SOURCES, AND THE ORDER BETWEEN THEM IS THE DESIGN (v58).
#   HINT         whatever the shell exports as QWEN_CODE_AGENT_ID.  Measured 2026-12-01: it is
#                in the environment of the tool shells this box's agent turns run (it was
#                empty there, i.e. no lane named), and it is ABSENT from the unapplied default
#                of a daemon, so its presence means an agent host is driving the shell.  It
#                needs nothing typed, which is what the pasted report asked for -- "name the
#                lane" was printed WITHOUT the lane to name.
#   DECLARATION  OC_PURGE_SELF_AGENT.  v54 established that no source on this box names the
#                lane (2026-11-26, in this order: the gateway's environ has OPENCLAW_SERVICE_*
#                but no OPENCLAW_AGENT_ID; the /proc walk up is exec-tool bash -> spawn-broker
#                worker.js -> service-child-group-anchor.js -> openclaw-gateway -> systemd
#                --user, no link names a lane; `sessions --all-agents --json` carries no run
#                state).  So when the hint is absent the caller still declares:
#                  OC_PURGE_SELF_AGENT=<id>  that lane's main is this shell's driver: SKIPPED
#                  OC_PURGE_SELF_AGENT=     no driver lane: honest at a terminal, a lie from an
#                                            agent turn
#                  unset                     the caller did not say: REFUSED
# The precedence, stated rather than implied (v54's single source had none because it had no
# second source): the DECLARATION is checked LAST and by IDENTITY, so a stale export cannot
# silently outrank a measured hint, and a second derivation cannot quietly replace the first.
#   hint only                          -> the hint's lane
#   hint present, declaration EMPTY    -> the hint's lane (the lane-less word is overruled,
#                                         because this shell was driven by a lane)
#   hint present, declaration names the SAME id -> that lane (agreement, nothing to weigh)
#   hint present, declaration names one whose ID differs -> rc 2 (a CONTRADICTION; the id names
#                                         an unchecked agent host, so identity cannot be proven)
#   no hint, declaration names one     -> that lane
#   no hint, declaration EMPTY         -> rc 0 with no output: declared lane-less
#   no hint, declaration UNSET         -> rc 1: undetermined, the destructive phases REFUSE
# STATUS IS THE ONLY CHANNEL for "undetermined" (rc 1) or "contradiction" (rc 2); the lane, when
# there is one, is the output.  A control that must GUESS which lane it is about to destroy is
# the defect, not the fix -- the same shape as promote's offline gate: no unambiguous identity,
# no destructive phase.
# OC_PURGE_ALLOW_SELF_RESET=1 overrides the skip for a detached driver that genuinely wants all
# fourteen; it is the only way the invoking lane's main is emptied while it is still live, and
# it is what a `qwen serve` shell -- which belongs to no lane, so it can skip nothing -- must use.
# Returns 0 with the lane (or with nothing when declared lane-less), 1 undetermined, 2 contradiction.
function __oc_purge_self_agent() {
    local _hint="${QWEN_CODE_AGENT_ID:-}" _decl=""
    if [[ -n "${OC_PURGE_SELF_AGENT+set}" ]]
    then
        _decl="${OC_PURGE_SELF_AGENT}"
    fi
    if [[ -n "$_decl" ]]
    then
        if [[ -n "$_hint" && "$_hint" != "$_decl" ]]
        then
            __oc_purge_stderr "(OC_PURGE_SELF_AGENT=$_decl contradicts QWEN_CODE_AGENT_ID=$_hint:" \
                " identity cannot be proven, so neither is trusted)"
            return 2   # 2 = the two sources contradict each other
        fi
        printf '%s\n' "$_decl"
        return 0
    fi
    if [[ -n "$_hint" ]]
    then
        printf '%s\n' "$_hint"
        return 0
    fi
    if [[ -n "${OC_PURGE_SELF_AGENT+set}" ]]
    then
        return 0
    fi
    return 1
}

# A human at a terminal declares "no driver lane" once, at shell start, instead of
# typing `OC_PURGE_SELF_AGENT= ` before every purge. Both tests are required, and
# both say the same thing: a prompt (`$-` carries `i`; there is no `-o interactive`)
# AND a terminal on stdin. An agent driving `bash -i -c …` has the first and not
# the second, and so does every tool shell and systemd unit — those keep the
# REFUSAL v54 exists for, because only they know which lane drives them.
if [[ $- == *i* && -t 0 && -z "${OC_PURGE_SELF_AGENT+set}" ]]
then
    export OC_PURGE_SELF_AGENT=""
fi
# __oc_purge_self_refusal — what to do about an undetermined (rc 1) or contradictory
# (rc 2) driving lane.  ONE place, so the refusal and the dry run cannot give different
# instructions for the same status -- the defect this command has already paid for twice (the
# reset scope, v37; the preview's list against the run's, v54).
#
# WHY "EMPTY" IS NO LONGER THE LEADING ADVICE (v58).  v54's two lines were "[name the lane:
# OC_PURGE_SELF_AGENT=hal. EMPTY for a terminal/detached run." and they were read, in the
# report that prompted this change, by something that had to choose.  An agent carrying the
# report and a `qwen serve` shell are both satisfied by EMPTY -- and the lane-less declaration
# then silently resets the lane the turn is driving, which is the D6 run exactly.  So the
# lane-less word is qualified where it is printed and the way out that can kill nothing comes
# first.  `OC_PURGE_ALLOW_SELF_RESET=1` is the third case: it skips no lane, so a shell that
# belongs to no lane (qwen serve) still completes all fourteen.
function __oc_purge_self_refusal() {
    case "${1:-1}" in
        2)
            printf '%s\n' \
                "[OC_PURGE_SELF_AGENT disagrees with this shell's QWEN_CODE_AGENT_ID]" \
                "[unset both, or name the lane whose id the shell already carries]" ;;
        *)
            printf '%s\n' \
                "[name the lane: OC_PURGE_SELF_AGENT=<id>; this shell's id is ${QWEN_CODE_AGENT_ID:-none}]" \
                "[no lane of your own (terminal, detached unit): OC_PURGE_SELF_AGENT=]" \
                "[this shell drives a lane but carries no id: OC_PURGE_ALLOW_SELF_RESET=1 sweeps all]" ;;
    esac
}

# __oc_purge_owns_cgroup — is this shell INSIDE the gateway's own service cgroup?
#
# WHY (measured 2026-11-26, D7). `openclaw-gateway.service` is `KillMode=mixed`, and a tool
# shell spawned by an agent turn runs in that service's cgroup: measured /proc/self/cgroup on
# this very exec returned exactly the unit's ControlGroup. A `systemctl --user stop` therefore
# SIGKILLs the whole cgroup, so phase 2's offline window ends the purge in the middle of the
# run — the same defect as D6 through a different mechanism (D6 was one RPC; D7 is the stop
# that phase 2 exists to perform). Co-location is a FACT, not a guess, so this is measurable
# without the caller declaring anything: read /proc/self/cgroup and compare it to the unit.
#
# This does NOT refuse. A run that cannot open the window simply does not promote, and says so:
# promote is the one phase that needs the gateway down, and skipping it leaves MEMORY.md
# unchanged rather than half-written.
function __oc_purge_owns_cgroup() {
    local _mine="" _unit=""
    # swallow-ok: an unreadable cgroup file is a refusal, handled by the || return 1
    _mine=$(sed -n 's/^0:://p' /proc/self/cgroup 2>/dev/null | head -n 1) || return 1
    # swallow-ok: as above; the same || return 1 handles it
    _unit=$(systemctl --user show openclaw-gateway.service -p ControlGroup --value 2>/dev/null) \
        || return 1
    [[ -n "$_mine" && -n "$_unit" ]]
    # NOT an equality test: a process in the unit's cgroup reads the unit's path with a CHILD
    # appended (`.../openclaw-gateway.service/gateway` for an agent exec), so `==` answered NO
    # for the co-located case it was written to detect -- the guard never fired in production,
    # and the window it exists to refuse was never refused. Measured 2026-12-03: `_mine` was
    # `.../openclaw-gateway.service/gateway`, `_unit` `.../openclaw-gateway.service`. The `/*`
    # arm covers a child; the plain arm covers a unit that runs its command directly. The glob
    # cannot over-match a NEIGHBOUR: `openclaw-gateway.service2` fails it, because a child's
    # path continues with `/` immediately after the unit name, which the pattern requires.
    [[ "$_mine" == "$_unit" || "$_mine" == "$_unit"/* ]]
}

# __oc_purge_ci_in_flight — echo "<run id> <sha>" for a push-triggered CI run in flight.
#
# WHY (v75).  Measured 2026-12-04: oc purge stopped the gateway for the promote while CI run
# 47330722245 (the previous tip 400fb016) was in flight; the pass then failed finn with
# "Cannot admit memory.cli ... requires exclusive offline state ownership", so the window was
# not exclusive and the promote deferred.  A CI run is a state-root contender: its integration
# tests start the real gateway, and the only runner was busy.  The purge now DEFERS the
# promote, naming the run, instead of stopping the gateway into a window the run owns.  The
# resets proceed; the staged memory survives.
# A QUEUED RUN IS IN FLIGHT TOO (v75): after the push, both runs read `queued` for over ten
# minutes while `wsl-console-arm64` was online but not picking them up.  A queued run starts as
# soon as the runner frees, so a window opened now is the same race -- the helper reads every
# non-completed push run, not just `in_progress`.  Empty when none, or when gh is absent or
# unreadable -- "no known holder", never a claim that the state root is free; the pass's own
# admission check inside the window still refuses and is named.
function __oc_purge_ci_in_flight() {
    command -v gh >/dev/null 2>&1 || return 0
    local _raw=""
    # swallow-ok: an unreadable run list answers empty below, never a fabricated holder
    _raw=$(timeout -k 10 30 gh run list --limit 10 --json databaseId,headSha,event,status 2>/dev/null) \
        || return 0
    # Note: an unparseable body answers empty below, never a fabricated holder.
    # A BODY WITHOUT `event`/`status` IS A HOLDER, NOT A CLEAN WORKER (v75): the older stubs and
    # a truncated read both lack the fields, and "unknown" must not read as "completed".
    printf '%s' "$_raw" \
        | jq -r '.[]? | select((.event // "push") == "push" and (.status // "queued") != "completed")
                 | "\(.databaseId) \(.headSha[0:12])"' \
            2>/dev/null | head -n 1  # swallow-ok: unparseable JSON yields empty, never a holder
}

# __oc_purge_wacli_store — resolve the wacli store directory the CLI actually uses.
#
# WHY IT IS NOT ~/.openclaw/store/wacli (v75).  The `wacli` wrapper in ~/.openclaw/.local/bin
# injects `--store ~/.openclaw/store/wacli`, but that path is absent on this box; the live store
# is the CLI's own XDG default, ~/.local/state/wacli/wacli.db (measured 2026-12-04: 424K, 0
# messages, 0 chats).  The purge reads the same surface the CLI reads: OC_PURGE_WACLI_STORE,
# then WACLI_STORE_DIR, then $XDG_STATE_HOME/wacli, then ~/.local/state/wacli, then ~/.wacli.
# A value ending in .db is taken as the database itself.  Prints the path whether or not it
# exists; the caller checks with -f.
function __oc_purge_wacli_store() {
    local _base=""
    if [[ -n "${OC_PURGE_WACLI_STORE:-}" ]]
    then
        _base="$OC_PURGE_WACLI_STORE"
    elif [[ -n "${WACLI_STORE_DIR:-}" ]]
    then
        _base="$WACLI_STORE_DIR"
    elif [[ -n "${XDG_STATE_HOME:-}" ]]
    then
        _base="$XDG_STATE_HOME/wacli"
    elif [[ -d "$HOME/.local/state/wacli" ]]
    then
        _base="$HOME/.local/state/wacli"
    else
        _base="$HOME/.wacli"
    fi
    [[ "$_base" == *.db ]] && { printf '%s\n' "$_base"; return 0; }
    printf '%s/wacli.db\n' "${_base%/}"
}

# __oc_purge_wacli_counts <db> — echo "<messages> <chats>", or -1 when the store cannot be read.
# A missing file is -1, never "0 0": "could not tell" must not read as an empty store.
function __oc_purge_wacli_counts() {
    local _db="${1:?__oc_purge_wacli_counts needs a store path}"
    local _raw=""
    [[ -f "$_db" ]] || { printf -- '-1 -1\n'; return 0; }
    local _q="select (select count(*) from messages) || ' ' || (select count(*) from chats);"
    # swallow-ok: a failed read answers -1 on the next line, never "0 0"
    _raw=$(timeout -k 10 30 sqlite3 "file:$_db?mode=ro" "$_q" 2>/dev/null) \
        || { printf -- '-1 -1\n'; return 0; }
    [[ "$_raw" =~ ^[0-9]+\ [0-9]+$ ]] || _raw="-1 -1"
    printf '%s\n' "$_raw"
}

# __oc_purge_wacli_clear — clear the WhatsApp message store, keep the link, and NAME the outcome.
#
# THE OWNER'S SCOPE (2026-12-04): "Message store only (Recommended)" — messages and chats are
# cleared; ~/.openclaw/credentials/whatsapp (the linked account) is NEVER touched, and no
# `openclaw channels logout` runs.  The clear is the wacli CLI's own verb
# (`wacli store cleanup --days N --confirm`), because that is the store the channel serves;
# the purge does not hand-delete rows the CLI owns.  The proof is a STORE read-back, not the
# body's rc: the count before and after must fall, and 0 cleared with 0 rows is "nothing to
# clean up", not a pass on a non-empty store.  Prints the clause appended to the banner.
# Returns 0 cleared/nothing, 1 refused/failed, 4 budget, 2 skipped (tool absent or disabled).
function __oc_purge_wacli_clear() {
    local _db _bin _before _after _prc=0 _out="" _bm _bc _am _ac
    local _days="${OC_PURGE_WACLI_DAYS:-1}"
    [[ "${OC_PURGE_WACLI:-1}" == "1" ]] || { printf 'skipped (OC_PURGE_WACLI=0)'; return 2; }  # 2 = skipped
    _db=$(__oc_purge_wacli_store)
    if [[ ! -f "$_db" ]]
    then
        printf 'nothing to clean up (no wacli store)'
        return 0
    fi
    _before=$(__oc_purge_wacli_counts "$_db")
    _bm=${_before%% *}; _bc=${_before##* }
    if [[ "$_bm" == "-1" ]]
    then
        printf 'NOT CLEARED - the store could not be read'
        return 1
    fi
    # AN EMPTY STORE NEEDS NO TOOL (v75): check the counts BEFORE resolving wacli, so a store
    # with nothing to clear is a pass even when the CLI is not installed.  The old order made
    # "nothing to clean up" unreachable on a box without wacli.
    if (( _bm == 0 )) && (( _bc == 0 ))
    then
        printf 'nothing to clean up'
        return 0
    fi
    _bin="${OC_PURGE_WACLI_BIN:-}"
    if [[ -z "$_bin" ]]
    then
        # a failed lookup falls to the box-local path, which the -x check below names
        _bin=$(command -v wacli) || _bin="$HOME/.openclaw/.local/bin/wacli"
    fi
    if [[ ! -x "$_bin" ]]
    then
        printf 'NOT CLEARED - wacli NOT FOUND (the store was not read)'
        return 1
    fi
    [[ "$_days" =~ ^[0-9]+$ ]] && (( _days > 0 )) || _days=1
    _out=$(timeout -k 10 300 "$_bin" --store "${_db%/*}" store cleanup \
        --days "$_days" --confirm --json 2>&1) || _prc=$?  # the rc IS the verdict below
    if (( _prc == 124 ))
    then
        printf 'BUDGET EXHAUSTED at 300s - NOT a refusal'
        __oc_purge_stderr "$_out"
        return 4   # 4 = budget exhausted, not a refusal
    fi
    if (( _prc != 0 ))
    then
        printf 'FAILED - wacli refused (rc %s)' "$_prc"
        __oc_purge_stderr "$_out"
        return 1
    fi
    # A SUCCESS BODY IS REQUIRED (v75): wacli emits {success, data, error}, never `ok`.
    if ! printf '%s' "$_out" | jq -e '.success == true and .error == null' >/dev/null 2>&1
    then
        printf 'FAILED - the wacli body is not a success'
        __oc_purge_stderr "$_out"
        return 1
    fi
    _after=$(__oc_purge_wacli_counts "$_db")
    _am=${_after%% *}; _ac=${_after##* }
    if [[ "$_am" == "-1" ]]
    then
        printf 'FAILED - the store could not be read back'
        return 1
    fi
    printf '%s message(s), %s chat(s) cleared; the link is kept' \
        "$(( _bm - _am ))" "$(( _bc - _ac ))"
    return 0
}

# __oc_purge_store_census — count readable agent stores, and FAIL when the census is
# incomplete.  Every key list here starts from a store read, so an unreadable store makes the
# delete list shorter and the dry run LESS alarming than the truth — the failure is silent in
# the one direction that matters.  Measured 2026-10-29: with sqlite3 absent the dry run
# printed 14 unreadable tombstones and still ended "Purge Complete", because nothing counted
# the failures.  A banner is not evidence; this is the check that can refuse.
function __oc_purge_store_census() {
    local _db _total=0 _bad=0 _out=""
    if ! command -v sqlite3 >/dev/null 2>&1
    then
        __tac_info "Stores" "[sqlite3 NOT FOUND - the store census cannot be read]" "$C_Error"
        return 1
    fi
    for _db in "$OC_AGENTS"/*/agent/openclaw-agent.sqlite
    do
        [[ -f "$_db" ]] || continue
        _total=$(( _total + 1 ))
        if ! _out=$(timeout -k 10 30 sqlite3 "file:$_db?mode=ro" \
            "select count(*) from sqlite_master;" 2>&1)
        then
            _bad=$(( _bad + 1 ))
            __tac_info "Stores" "[unreadable] $_db" "$C_Error"
            __oc_purge_stderr "$_out"
        fi
    done
    # THE WHATSAPP STORE IS A STORE TOO (v75, owner's call 2026-12-04): it is read here, by the
    # same census that refuses on an unreadable agent store, so "Stores [16/16 readable]" is a
    # claim about the channel too.  The path is the wacli CLI's own resolution, not the absent
    # ~/.openclaw/store/wacli the wrapper injects.
    local _wdb=""
    _wdb=$(__oc_purge_wacli_store)
    if [[ -f "$_wdb" ]]
    then
        local _wc=""
        _total=$(( _total + 1 ))
        _wc=$(__oc_purge_wacli_counts "$_wdb")
        if [[ "$_wc" == "-1 -1" ]]
        then
            _bad=$(( _bad + 1 ))
            __tac_info "Stores" "[WhatsApp wacli unreadable] $_wdb" "$C_Error"
        else
            __tac_info "Stores" \
                "[WhatsApp wacli: ${_wc%% *} message(s), ${_wc##* } chat(s)]" "$C_Dim"
        fi
    fi
    __tac_info "Stores" "[$(( _total - _bad ))/$_total readable]" "$C_Dim"
    (( _bad == 0 ))
}

# Purge stale OpenClaw sessions, wacli stores, and backfill state safely.
function oc-purge() {
    if [[ "$__TAC_OPENCLAW_OK" != "1" ]]; then
        # DEFECT E (2026-11-25): __TAC_OPENCLAW_OK is probed once at source time and cached in
        # /dev/shm for 300 s, so ONE transient failure makes purge refuse with "[NOT INSTALLED]"
        # for up to five minutes.  Measured: in a clean cache dir purge refused while
        # `openclaw --version` printed 2026.11.10 and returned 0 in the same shell.  A
        # housekeeping command that refuses for minutes after a blip is indistinguishable from
        # a broken one.  So RE-PROBE before refusing, bypassing the cache, and say which check
        # answered -- the cache was never the authority, only a shortcut.
        if command -v openclaw >/dev/null 2>&1 && timeout -k 5 30 openclaw --version >/dev/null 2>&1
        then
            __tac_info "OpenClaw" "[cached probe said NOT INSTALLED; live re-probe OK - continuing]" "$C_Warning"
            __TAC_OPENCLAW_OK=1
            # REFRESH THE CACHE THAT WAS WRONG.  The warning above recurs on every command until
            # the 300 s TTL expires, so a transient failure keeps announcing itself after the
            # box is healthy again.  ttl 0 forces __tac_probe_ok's own probe and its atomic
            # write, so the next command and the next shell see the truth.
            # swallow-ok: the cache is a shortcut; a failed refresh only costs a future re-probe
            __tac_probe_ok tac_openclaw_ok 0 openclaw --version || true
        else
            __tac_info "OpenClaw" "[NOT INSTALLED - cannot purge sessions]" "$C_Error"
            __tac_info "OpenClaw" "[re-probed live: openclaw --version also failed - the refusal is real]" "$C_Dim"
            return 1
        fi
    fi

    # Validate OC_AGENTS path — prevent catastrophic rm -rf
    if [[ -z "$OC_AGENTS" || "$OC_AGENTS" == "/" || ! "$OC_AGENTS" =~ ^(/home|/dev/shm|/tmp) ]]; then
        __tac_info "Purge" "[REFUSED - unsafe OC_AGENTS path: ${OC_AGENTS:-(empty)}]" "$C_Error"
        return 1
    fi

    local _dry_run=0
    [[ "${1:-}" == "--dry-run" ]] && _dry_run=1

    # A key list built on an unreadable store understates what this command deletes, and the
    # dry run is where that matters most: its job is to let the owner see the blast radius.
    if ! __oc_purge_store_census
    then
        __tac_info "Purge" \
            "[REFUSED - an agent store could not be read, so this run's blast radius would be UNDERSTATED]" \
            "$C_Error"
        return 1
    fi

    # --dry-run reads only: it names the session KEYS and the directories, and it does
    # not touch the gateway.  The old code stopped the gateway before deciding it was a
    # dry run, which is a side effect the name denies.
    if (( _dry_run == 1 ))
    then
        local _agent_dir _key _tb_recovered _dry_key _line _self="" _self_rc=0
        # The destructive arm lists every KEY it would delete.  Its old form printed one summary
        # line while every other arm listed keys -- so the one irreversible action was the one
        # with no preview (Wayne, 2026-11-25: "i don't think it works properly").  Derived from
        # the same __oc_purge_delete_keys the real run uses, so a preview cannot diverge from it.
        local _dcount=0
        while IFS= read -r _key
        do
            [[ -n "$_key" ]] || continue
            _dcount=$(( _dcount + 1 ))
            __tac_info "Session" "[WOULD DELETE] $_key" "$C_Dim"
        done < <(__oc_purge_delete_keys)
        if (( _dcount == 0 ))
        then
            __tac_info "Sessions" "[WOULD DELETE nothing - no deletable sessions]" "$C_Dim"
        else
            __tac_info "Sessions" "[WOULD DELETE $_dcount session(s) listed above]" "$C_Dim"
        fi
        while IFS= read -r _key
        do
            case "$(__oc_purge_classify_key "$_key")" in
                main)           __tac_info "Session" "[WOULD KEEP - agent main] $_key" "$C_Dim" ;;
                cronjob)        __tac_info "Session" "[WOULD KEEP - cron job] $_key" "$C_Dim" ;;
                *)              : ;;
            esac
        done < <(__oc_purge_session_keys)
        _reset_scope=$(__oc_purge_reset_scope)
        # The driver's own main is SKIPPED, and the preview must say so too: a dry run that
        # promises fourteen resets and a real run that performs thirteen is the same
        # preview/run disagreement the single-derivation rule above exists to prevent. An
        # UNDECLARED caller does not suppress the list -- it is listed as WOULD RESET and the
        # phase is flagged REFUSED above it, because a preview's job is to show what the run
        # would do if admitted, and the refusal is what the run actually does.
        _self=""
        _self_rc=0
        if [[ "${OC_PURGE_ALLOW_SELF_RESET:-0}" == "1" ]]
        then
            _self=""
        else
            _self=$(__oc_purge_self_agent)
            _self_rc=$?
        fi
        if (( _self_rc != 0 ))
        then
            __tac_info "Sessions" \
                "[WOULD REFUSE the reset phase - undetermined or contradictory driving lane]" "$C_Error"
            while IFS= read -r _line
            do
                __tac_info "Sessions" "$_line" "$C_Dim"
            done < <(__oc_purge_self_refusal "$_self_rc")
        elif [[ -n "$_self" ]]
        then
            __tac_info "Sessions" \
                "[WOULD KEEP - agent:$_self:main is this run's own driver]" "$C_Warning"
        fi
        if [[ -n "$_reset_scope" ]]
        then
            if [[ "$_reset_scope" == "all" ]]
            then
                __tac_info "Sessions" "[WOULD RESET every agent main to empty]" "$C_Dim"
            else
                __tac_info "Sessions" "[WOULD RESET - main left empty] agent:$_reset_scope:main" "$C_Dim"
            fi
            while IFS= read -r _dry_key
            do
                [[ "$_dry_key" == *:main ]] || continue
                if [[ "$_reset_scope" != "all" && "$_dry_key" != "agent:$_reset_scope:main" ]]
                then
                    continue
                fi
                [[ -n "$_self" && "$_dry_key" == "agent:$_self:main" ]] && continue
                if __oc_purge_main_is_clean "$_dry_key"
                then
                    __tac_info "Session" "[WOULD KEEP - already clean] $_dry_key" "$C_Dim"
                else
                    __tac_info "Session" "[WOULD RESET] $_dry_key" "$C_Dim"
                fi
            done < <(__oc_purge_session_keys | grep -E ':main$' | sort -u)
            # An agent with no main has nothing to empty, and the preview says so rather than
            # leaving a reader to count the WOULD RESET lines against fourteen agents (v77).
            [[ "$_reset_scope" == "all" ]] && __oc_purge_report_absent_mains
            local _dry_cron_ag _dry_db
            if [[ "$_reset_scope" == "all" ]]
            then
                for _dry_db in "$OC_AGENTS"/*/agent/openclaw-agent.sqlite
                do
                    [[ -f "$_dry_db" ]] || continue
                    _dry_cron_ag="$(basename "$(dirname "$(dirname "$_dry_db")")")"
                    [[ -n "$_self" && "$_dry_cron_ag" == "$_self" ]] && continue
                    if __oc_purge_agent_has_dirty_cron "$_dry_cron_ag"
                    then
                        __tac_info "Session" \
                            "[WOULD CLEAR - cron job history] $_dry_cron_ag (cron job rows kept)" "$C_Dim"
                    fi
                done
            elif [[ -z "$_self" || "$_reset_scope" != "$_self" ]]
            then
                if __oc_purge_agent_has_dirty_cron "$_reset_scope"
                then
                    __tac_info "Session" \
                        "[WOULD CLEAR - cron job history] $_reset_scope (cron job rows kept)" "$C_Dim"
                fi
            fi
        else
            __tac_info "Sessions" "[reset DISABLED - OC_PURGE_RESET_MAIN is set and empty]" "$C_Dim"
        fi
        while IFS=$'\t' read -r _key _tb_recovered
        do
            [[ -n "$_key" ]] || continue
            __tac_info "Sessions" "[WOULD REPAIR - tombstoned main] $_key -> $_tb_recovered (missing)" "$C_Dim"
        done < <(__oc_purge_broken_tombstones)
        for _agent_dir in "$OC_AGENTS"/*/
        do
            [[ -d "${_agent_dir%/}/sessions" ]] \
                && __tac_info "Session" "[WOULD PRUNE] ${_agent_dir%/}/sessions (files no store row names)" "$C_Dim"
        done
        # D8 (measured 2026-11-26): this return skips phases 1-3 ENTIRELY, so the one phase
        # that rewrites MEMORY.md on every agent and the reset arm have never had a preview --
        # and a real run that printed "1 FAILED" looked identical here, i.e. invisible.  The
        # preview cannot run them (it may not flush, stop the gateway, or reset), but it MUST
        # say what it is not showing, or "DRY RUN" reads as "this is the whole operation".
        __tac_info "Memory" \
            "[NOT PREVIEWED - phase 1 flush, phase 2 promote and phase 3 reset run only on a real run]" \
            "$C_Warning"
        __tac_info "Memory" \
            "[a real run reports its memory outcome in the final banner; the dry run cannot]" \
            "$C_Dim"
        __tac_info "Purge Complete" "[DRY RUN - nothing deleted, gateway untouched]" "$C_Dim"
        return 0
    fi

    local _pruned=0 _failed=0 _deleted=0 _mains=0 _cron=0 _resets=0 _repairs=0 _tombstoned=0
    local _reset_events=""
    # D8: WHY counts live beside the count itself -- a bare number is not a finding.
    local -a _failed_why=()
    # v54: the driving lane's own main, kept by design. Declared here because this function is
    # the one that increments it, and an undeclared counter is a shell error under `set -u`.
    local _self_skipped=0
    local _counts=""

    # 1. A SERVING gateway is the precondition, not a stop.  The delete and the reset run
    #    over RPC, so the gateway is STARTED only when it does not already answer: a
    #    serving gateway is never stopped or restarted, and nothing below deletes state
    #    under one that is down.
    if ! __oc_purge_ensure_serving
    then
        __tac_info "Purge" "[REFUSED - the gateway is not serving; nothing was deleted]" "$C_Error"
        printf '%s\n' "  ${C_Dim}The gateway was stopped and nothing was deleted. Check 'so' and 'le'.${C_Reset}"
        return 1
    fi

    # 2. Clear session state caches
    # THE PREFIX IS PART OF THE GUARD, NOT DECORATION (v58).  Under `set -u` an unset
    # TAC_CACHE_DIR makes `"$TAC_CACHE_DIR/oc_sessions.json"` a SHELL ERROR, not a missing file:
    # `rm` never runs, the expansion fails, and depending on errexit the whole of `oc purge`
    # exits before the first delete.  Measured 2026-12-01 in the 09c suite, where every purge
    # case stopped dead at the first cache line.  A real shell sources the constants that set
    # it, so this is the test's exposure as much as production's -- and an expansion that
    # cannot fail is better than one that does.  One prefix, four uses, so the four lines
    # cannot drift apart.
    # The files go one to a line on purpose: the swallow on the last one carries its marker
    # on THAT line, because the counter attaches a marker only to the line directly below it,
    # and measured 2026-12-01 the continuation form left the redirection unclassified.
    local _cache_dir="${TAC_CACHE_DIR:-}"
    if [[ -n "$_cache_dir" ]]
    then
        rm -f "$_cache_dir/oc_sessions.json"
        rm -f "$_cache_dir/oc_agents.json"
        rm -f "$_cache_dir/oc_agent_use.txt"
        rm -f "$_cache_dir/oc_agent_stats.tsv" 2>/dev/null  # swallow-ok: absent cache is intended; rebuilt on read
    else
        __tac_info "Sessions" "[TAC_CACHE_DIR is unset - no session shell cache to clear]" "$C_Dim"
    fi

    # THE DRIVER GUARD RUNS BEFORE ANY MUTATION (v59).  It used to sit after the session
    # delete, so a run that would be REFUSED at the reset phase had already deleted sessions:
    # measured 2026-12-01 22:31 — the report read "0 session key(s) deleted" and then REFUSED,
    # meaning every line above the refusal had already been acted on.  Refusing here makes
    # REFUSED mean that nothing ran.
    #
    # An undeclared caller aborts the destructive phases (v54, D6).  Measured 2026-11-26
    # 14:47-14:51: the run reset the five alphabetically-first mains and then stopped, because
    # the fifth was the main whose turn owned the exec running the loop.  A destructive run must
    # not be able to kill its driver, and it must not guess which lane that is.  v63 reads the
    # lane from the shell's own QWEN_CODE_AGENT_ID when the host exported one and treats
    # OC_PURGE_SELF_AGENT as the cross-check; an undetermined (rc 1) or contradictory (rc 2)
    # answer REFUSES, and the advice comes from __oc_purge_self_refusal so this arm and the
    # preview cannot give different instructions.
    local _self="" _self_rc=0 _self_out=""
    if [[ "${OC_PURGE_ALLOW_SELF_RESET:-0}" != "1" ]]
    then
        # The status must be read from the substitution's own line: wrapping the call in an
        # `if` makes a non-zero return the BRANCH condition, and a `return 1` inside a braced
        # group there ends the whole command -- measured in the suite, where the refusal's
        # `return 1` propagated out of oc-purge and bats reported a function failure at this
        # line instead of a clean exit status.
        _self_out=$(__oc_purge_self_agent)
        _self_rc=$?
        _self="$_self_out"
        if (( _self_rc != 0 ))
        then
            __tac_info "Purge" \
                "[REFUSED (rc $_self_rc) - the driving lane is undetermined or contradictory]" \
                "$C_Error"
            local _line
            while IFS= read -r _line
            do
                __tac_info "Purge" "$_line" "$C_Dim"
            done < <(__oc_purge_self_refusal "$_self_rc")
            __tac_info "Purge" "[nothing was deleted and no session was flushed]" "$C_Dim"
            # The preview is read-only and needs no declaration, so the refusal names it: a run
            # that cannot say which lane drives it can still show its blast radius safely.
            __tac_info "Purge" "[preview it read-only with: oc purge --dry-run]" "$C_Dim"
            return 1
        fi
    fi

    # 3. Delete every stored session EXCEPT each agent's main and cron sessions.  The CLI
    #    refuses to delete a main ("Cannot delete the main session", measured 2026-10-18),
    #    and one refused key fails the whole batch; cron is automation state this command
    #    keeps (owner's call 2026-10-23), so neither may reach the batch.
    __tac_info "Sessions" "[reading keys and deleting non-main, non-cron sessions]" "$C_Dim"
    if ! _counts=$(__oc_purge_delete_sessions)
    then
        # A REFUSAL IS NOT THE ONLY REASON THIS ARM CAN RUN (v51).  The helper exits non-zero
        # when ONE agent's batch was refused, and it has already printed which agent and why.
        # The old wording claimed the whole delete failed, which it does not: the other thirteen
        # batches landed.  Say what the exit means and let the per-agent lines above name who.
        __tac_info "Sessions" \
            "[at least one agent's delete batch was REFUSED - see the line above naming it]" "$C_Error"
        _failed=$(( _failed + 1 ))
        _failed_why+=("the session delete was refused for at least one agent")
    else
        # FIVE FIELDS, NOT FOUR (v48).  __oc_purge_delete_sessions prints
        # "<deleted> <mains> <cron> <runs> <dfail>"; this read listed four names, so the LAST
        # variable absorbed the remainder and read "0 0".  `(( _runs > 0 ))` then became
        # `(( 0 0 > 0 ))` and bash printed "arithmetic syntax error in expression (error token
        # is \"0\")" into the middle of the purge report.  Measured 2026-11-26 in the 02 suite.
        # SIX FIELDS, AND THE COUNT MUST MATCH THE printf (v50).  v48 fixed the four-into-five
        # read; the report then gained a sixth field, so this line has to move with it or the
        # same arithmetic error comes back through the other door.
        local _runs=0 _dfail=0 _deleted=0 _mains=0 _cron=0
        read -r _deleted _mains _cron _runs _dfail _invisible <<< "$_counts"
        __tac_info "Sessions" "[$_deleted session key(s) deleted]" "$C_Dim"
        if (( _invisible > 0 ))
        then
            # Two statements because the message is over the 120-column ratchet as one line.
            local _inv_msg="[$_invisible cron-run record(s) the CLI cannot see or delete;"
            _inv_msg+=" the offline window below retires them]"
            __tac_info "Sessions" "$_inv_msg" "$C_Warning"
        fi
        # NOT "of those": `_runs` counts the cron-run keys that were SENT, and `_invisible`
        # counts the ones the CLI could not see.  Stacking the two readings is true only when
        # every run row was invisible, which is exactly the case that hid the arithmetic bug
        # v48 fixed.  State the two populations apart.
        if (( _runs > 0 ))
        then
            __tac_info "Sessions" "[$_runs cron RUN transcript(s) were in the delete set]" "$C_Dim"
        fi
        # THE THREE NUMBERS MUST ACCOUNT FOR EACH OTHER (v60).  Measured 2026-12-01: 22 run keys
        # were sent, 21 were invisible and 0 deleted — one key unaccounted for, and nothing in
        # the report said so; the previous run's 21/21/0 did reconcile.  With no per-agent
        # failure (which would own its own key) the gap is reportable, not inferable.
        if (( _dfail == 0 )) && (( _runs > _invisible + _deleted ))
        then
            local _gap_msg="[$_runs run key(s) sent, but only $(( _invisible + _deleted ))"
            _gap_msg+=" accounted for - one or more keys reached no outcome]"
            __tac_info "Sessions" "$_gap_msg" "$C_Warning"
        fi
        if (( _mains > 0 ))
        then
            __tac_info "Sessions" "[$_mains main session(s) KEPT - the CLI refuses to delete main]" "$C_Dim"
        fi
        if (( _cron > 0 ))
        then
            __tac_info "Sessions" "[$_cron cron JOB session(s) KEPT - automation state is not purge's]" "$C_Dim"
        fi
    fi

    # 3b-0. MEMORY FIRST, THEN CLEAR (Wayne, 2026-11-25), in the order the owner stated and the
    # code had inverted (v46).  The 2026-11-25T23:20Z run measured the inversion: promote ran
    # FIRST and offline, before a single backfill, and promoted nothing -- MEMORY.md was
    # untouched in all 14 workspaces.
    #   PHASE 1  ONLINE per-agent flush: `session-backfill --apply`, verified durable.  This is
    #            what decides whether an agent may be reset at all.
    #   PHASE 2  ONE offline window: `memory promote --apply` for every agent whose flush
    #            proved something, so the staged candidates become prose in MEMORY.md.
    #   PHASE 3  the resets, which need the Gateway back because they are RPC.
    # Phase 1 runs first because a promote before a flush has nothing to carry, and because the
    # resets must not happen until both have been given their chance.
    local -a _flush_ok=() _flush_skip=() _flush_done=() _flush_none=()
    local -a _clean_mains=() _dirty_cron_agents=() _fkeys=()
    local -A _flush_set=()
    # THE SCOPE MUST EXIST BEFORE PHASE 1 READS IT (v50).  `_reset_scope` used to be assigned
    # further down, next to the reset loop, so at THIS line it was still empty -- and phase 1's
    # own filter `[[ "$_reset_scope" != "all" && "$_reset_key" != "agent::main" ]]` was true for
    # every key.  The loop therefore iterated ZERO times, `_flush_ok` stayed empty, and every
    # reset was skipped with "memory flush not proven" while the same function called by hand
    # returned 2 for all 14 agents.  Measured 2026-11-26 on three consecutive real runs; the
    # function was right and its caller's variable was not.
    local _reset_scope=""
    _reset_scope=$(__oc_purge_reset_scope)
    # The guard itself ran before the session phase (see "THE DRIVER GUARD RUNS BEFORE ANY
    # MUTATION"); what is left here is its effect on the reset scope.
    if [[ -n "$_self" && "$_reset_scope" == "all" ]]
    then
        __tac_info "Sessions" \
            "[agent:$_self:main is this run's driver and will be SKIPPED]" "$C_Warning"
    fi
    if [[ -n "$_reset_scope" ]] && (( ! _dry_run ))
    then
        # ONE AGENT AT A TIME WAS THE WALL CLOCK (v63).  Each flush is an independent CLI run:
        # measured 2026-12-01, hal alone spent ~4 minutes over 162 sessions (~14 s each) while
        # thirteen other agents queued behind it.  The agents now run in a bounded pool, one
        # report per agent held in its own file so four lanes never interleave.  A single bad
        # lane still only costs its own reset (the gate below is unchanged), and
        # OC_PURGE_FLUSH_JOBS=1 restores the old strict order.
        local _fk _fk_ag _cron_db
        while IFS= read -r _fk
        do
            [[ "$_fk" == *:main ]] || continue
            if [[ "$_reset_scope" != "all" && "$_fk" != "agent:$_reset_scope:main" ]]
            then
                continue
            fi
            # The driving lane is not reset, so there is nothing to carry and nothing to
            # promote for it: flushing it would spend an offline window's worth of time on a
            # lane whose main is about to be reset by someone else, and its session is still
            # live so the flush's own read-back is meaningless.
            [[ -n "$_self" && "$_fk" == "agent:$_self:main" ]] && continue
            _fk_ag="${_fk#agent:}"
            _fk_ag="${_fk_ag%%:*}"
            if __oc_purge_main_is_clean "$_fk"
            then
                _clean_mains+=("$_fk_ag")
            else
                _flush_set["$_fk_ag"]=1
            fi
        done < <(__oc_purge_session_keys | grep -E ':main$' | sort -u)
        if [[ "$_reset_scope" == "all" ]]
        then
            for _cron_db in "$OC_AGENTS"/*/agent/openclaw-agent.sqlite
            do
                [[ -f "$_cron_db" ]] || continue
                _fk_ag="$(basename "$(dirname "$(dirname "$_cron_db")")")"
                [[ -n "$_self" && "$_fk_ag" == "$_self" ]] && continue
                if __oc_purge_agent_has_dirty_cron "$_fk_ag"
                then
                    _dirty_cron_agents+=("$_fk_ag")
                    _flush_set["$_fk_ag"]=1
                fi
            done
        elif [[ -z "$_self" || "$_reset_scope" != "$_self" ]]
        then
            if __oc_purge_agent_has_dirty_cron "$_reset_scope"
            then
                _dirty_cron_agents+=("$_reset_scope")
                _flush_set["$_reset_scope"]=1
            fi
        fi
        if (( ${#_flush_set[@]} > 0 ))
        then
            while IFS= read -r _fk_ag
            do
                [[ -n "$_fk_ag" ]] && _fkeys+=("$_fk_ag")
            done < <(printf '%s\n' "${!_flush_set[@]}" | sort)
        fi
        if (( ${#_fkeys[@]} == 0 ))
        then
            if (( ${#_clean_mains[@]} > 0 )) || [[ "$_reset_scope" == "all" ]]
            then
                __tac_info "Memory" \
                    "[all mains and cron job transcripts are already clean - nothing to flush]" "$C_Dim"
            fi
        else
            __tac_info "Memory" "[phase 1/3: distilling session history per agent, online]" "$C_Dim"
            __oc_purge_flush_all < <(printf '%s\n' "${_fkeys[@]}")
            _flush_ok+=("${_OC_FLUSH_OK[@]}")
            _flush_skip+=("${_OC_FLUSH_SKIP[@]}")
            _flush_done+=("${_OC_FLUSH_DONE[@]}")
            _flush_none+=("${_OC_FLUSH_NONE[@]}")
            if (( ${#_flush_skip[@]} > 0 ))
            then
                __tac_info "Memory" \
                    "[${#_flush_skip[@]} agent(s) cannot show a durable flush: ${_flush_skip[*]}]" \
                    "$C_Error"
            fi
        fi
    fi

    # 3b-0ii. PHASE 2: the one offline window.  It runs AFTER phase 1 and BEFORE the resets.
    local _promote_ok=1 _window_opened=0
    # Published by the window's own commands: how many dead store rows were retired, how many
    # transcript events were cleared, and whether either repair failed.  Zero here means the
    # window never opened.
    OC_PURGE_ORPHANS_RETIRED=0
    OC_PURGE_ORPHANS_RC=0
    OC_PURGE_TRANSCRIPTS_CLEARED=0
    OC_PURGE_PENDING_CLEARED=0
    OC_PURGE_TRANSCRIPTS_RC=0
    OC_PURGE_CRON_TRANSCRIPTS_CLEARED=0
    OC_PURGE_CRON_PENDING_CLEARED=0
    OC_PURGE_CRON_TRANSCRIPTS_RC=0
    if (( ${#_flush_ok[@]} > 0 )) && (( ! _dry_run ))
    then
        _window_opened=1
        # D7.  THE OFFLINE WINDOW WOULD KILL THIS RUN IF IT RUNS IN THE GATEWAY'S CGROUP.
        # Measured 2026-11-26: this exec's /proc/self/cgroup IS the unit's ControlGroup, and the
        # unit is KillMode=mixed, so `systemctl --user stop` SIGKILLs every process left in it —
        # including this one.  The window is the whole point of phase 2, so the run does not open
        # it from inside the cgroup; it says why and leaves MEMORY.md alone, which is the honest
        # half of the operation rather than a half-written one.
        if __oc_purge_owns_cgroup
        then
            _promote_ok=0
            __tac_info "Memory" \
                "[phase 2 SKIPPED - this run is inside the gateway's cgroup; stopping it would kill the run]" \
                "$C_Warning"
            __tac_info "Memory" \
                "[run the purge from a detached unit to get an offline promote: systemd-run --user --collect ...]" \
                "$C_Dim"
        else
            __tac_info "Memory" "[phase 2/3: promote into MEMORY.md inside one offline window]" "$C_Dim"
            __oc_purge_memory_promote_all "${_flush_ok[@]}" || _promote_ok=0
        fi
        if (( OC_PURGE_ORPHANS_RC != 0 ))
        then
            _failed=$(( _failed + 1 ))
            _failed_why+=("orphan store rows could not be retired")
        fi
        if (( OC_PURGE_TRANSCRIPTS_RC != 0 ))
        then
            _failed=$(( _failed + 1 ))
            _failed_why+=("a main transcript could not be cleared")
        fi
        if (( OC_PURGE_CRON_TRANSCRIPTS_RC != 0 ))
        then
            _failed=$(( _failed + 1 ))
            _failed_why+=("cron job transcripts could not be cleared")
        fi
        # THE GATEWAY MUST BE SERVING BEFORE THE RESETS: they are RPC, and phase 2 owns a stop.
        if ! __oc_purge_ensure_serving
        then
            __tac_info "Purge" \
                "[REFUSED - the gateway did not come back from the offline window; no main was reset]" "$C_Error"
            return 1
        fi
    elif [[ -n "$_reset_scope" ]] && (( ! _dry_run )) && (( ${#_fkeys[@]} == 0 ))
    then
        __tac_info "Offline" "[skipped - nothing to promote or clear; gateway untouched]" "$C_Dim"
    fi

    # 3b. Reset EVERY agent's main so each comes back EMPTY (owner's call 2026-10-24).
    #     `sessions delete` refuses a main, so the supported path is patch (only when
    #     archived) then reset, each bounded by the store's current session id and read
    #     back from the STORE.  `OC_PURGE_RESET_MAIN` narrows the scope to one agent when
    #     it names one; unset or `all` means every main.
    local _reset_key="" _tb_key="" _tb_recovered=""
    # _reset_scope is computed ABOVE, before phase 1 reads it; do not re-assign it here.
    local _rc=0
    # Unset = every main; an explicit EMPTY value disables the reset (the repair case uses
    # that to exercise the tombstone arm alone); any other value names one agent.
    if [[ -n "$_reset_scope" ]]
    then
        __tac_info "Sessions" "[resetting every agent main to empty]" "$C_Dim"
        # EVERY CONFIGURED AGENT IS IN THE SCOPE, NOT ONLY THE MAINS THAT HAPPEN TO EXIST (v77).
        # Measured 2026-12-04: ten of fourteen agents held no session row, so this loop printed
        # nothing for them under a header claiming every main, and the banner's "4 main(s) reset"
        # read as fourteen-of-fourteen.  A main is created by a lane's first run, not by purge, so
        # the honest report NAMES the agents that have none instead of inventing a reset for them.
        # ONE derivation (the helper), so a narrowed scope is never reported against the fleet.
        if [[ "$_reset_scope" == "all" ]]
        then
            __oc_purge_report_absent_mains
        fi
        if (( ${#_clean_mains[@]} > 0 ))
        then
            __tac_info "Sessions" \
                "[${#_clean_mains[@]} main session(s) already clean - skipped reset: ${_clean_mains[*]}]" \
                "$C_Dim"
        fi
        while IFS= read -r _reset_key
        do
            [[ "$_reset_key" == *:main ]] || continue
            if [[ "$_reset_scope" != "all" && "$_reset_key" != "agent:$_reset_scope:main" ]]
            then
                continue
            fi
            # 3b-0. THE DRIVER IS NOT A CANDIDATE (v54, D6). Resetting this main ends the turn
            # that owns the shell running this loop, so the run stops wherever the driver sorts
            # in the key order -- measured as five of fourteen on 2026-11-26. It is a SKIP, not
            # a failure: nothing went wrong, the lane was deliberately kept, and the summary
            # says so.
            if [[ -n "$_self" && "$_reset_key" == "agent:$_self:main" ]]
            then
                _self_skipped=1
                __tac_info "Sessions" \
                    "[$_reset_key KEPT - this run's own driver; not reset]" "$C_Warning"
                continue
            fi
            # 3b-i. THE GATE'S VERDICT, from phase 1.  A flush that returned 1 refuses THIS
            # agent's reset; skipping the agent -- rather than aborting the run -- is deliberate:
            # a purge that dies on the first bad lane leaves the fleet half-purged.
            local _reset_agent="${_reset_key#agent:}"
            _reset_agent="${_reset_agent%%:*}"
            if (( ${#_clean_mains[@]} > 0 ))
            then
                local _is_clean=0 _cm
                for _cm in "${_clean_mains[@]}"
                do
                    [[ "$_cm" == "$_reset_agent" ]] && _is_clean=1
                done
                (( _is_clean == 1 )) && continue
            fi
            local _proven=0 _a
            for _a in "${_flush_ok[@]}"
            do
                [[ "$_a" == "$_reset_agent" ]] && _proven=1
            done
            if (( _proven == 0 ))
            then
                _failed=$(( _failed + 1 ))
                _failed_why+=("$_reset_key was not reset - its memory flush was not proven")
                __tac_info "Sessions" "[$_reset_key reset SKIPPED - memory flush not proven]" "$C_Error"
                continue
            fi
            __oc_purge_reset_main "$_reset_key"
            _rc=$?
            case "$_rc" in
                0) _resets=$(( _resets + 1 ))
                   _reset_events=$(__oc_purge_main_event_count "$_reset_key") || _reset_events="?"
                   if [[ "$_reset_events" == "0" ]]
                   then
                       __tac_info "Sessions" "[$_reset_key reset - transcript empty]" "$C_Dim"
                   elif (( ${OC_PURGE_TRANSCRIPTS_RC:-1} == 0 ))
                   then
                       # THE CLEAR PROVED 0 BEFORE THE RESET (v73): these events are the reset's
                       # own writes, not leftovers.  "still stored" read as a failed clear on a
                       # run whose phase-2 line already said the session was emptied.
                       __tac_info "Sessions" \
                           "[$_reset_key reset - context restarted, $_reset_events event(s) written by the reset]" \
                           "$C_Dim"
                   else
                       # SAY WHAT IS TRUE: the reset restarts the lane's context, but the clear
                       # did not prove the session was 0, so these are leftovers the operator
                       # must inspect -- not a promise.
                       __tac_info "Sessions" \
                           "[$_reset_key reset - context restarted, $_reset_events event(s) still stored - the clear did not prove 0]" \
                           "$C_Warning"
                   fi
                   local _reset_pending="" _pend_rc=0 _pend_msg=""
                   _reset_pending=$(__oc_purge_main_pending_count "$_reset_key") || _pend_rc=$?
                   if (( _pend_rc == 1 ))
                   then
                       __tac_info "Sessions" \
                           "[$_reset_key: could not read pending inputs back from the store]" \
                           "$C_Warning"
                   elif [[ "$_reset_pending" =~ ^[1-9][0-9]*$ ]]
                   then
                       _pend_msg="[$_reset_key: $_reset_pending pending input(s) STILL stored"
                       _pend_msg+=" - chat UI will still show them]"
                       __tac_info "Sessions" "$_pend_msg" "$C_Warning"
                   fi ;;
                3) : ;;
                4) _tombstoned=$(( _tombstoned + 1 ))
                   __tac_info "Sessions" \
                       "[$_reset_key TOMBSTONED - successor started, tombstone REMAINS]" "$C_Warning" ;;
                *) _failed=$(( _failed + 1 ))
                   _failed_why+=("$_reset_key could not be reset")
                   __tac_info "Sessions" "[FAILED to reset $_reset_key]" "$C_Error" ;;
            esac
        done < <(__oc_purge_session_keys | grep -E ':main$' | sort -u)
    fi
    # 3c. Repair a main whose recovery tombstone names a successor the store no longer
    #     holds.  The delete above can create exactly that row, because a rollover
    #     successor is an ordinary non-main key.
    while IFS=$'\t' read -r _tb_key _tb_recovered
    do
        [[ -n "$_tb_key" ]] || continue
        __oc_purge_reset_main "$_tb_key"
        _rc=$?
        case "$_rc" in
            0) _repairs=$(( _repairs + 1 ))
               __tac_info "Sessions" "[$_tb_key repaired - tombstone pointed at missing $_tb_recovered]" "$C_Dim" ;;
            3) : ;;
            4) _tombstoned=$(( _tombstoned + 1 ))
               __tac_info "Sessions" "[$_tb_key TOMBSTONED - successor started, tombstone REMAINS]" "$C_Warning" ;;
            *) _failed=$(( _failed + 1 ))
               _failed_why+=("$_tb_key could not be repaired")
               __tac_info "Sessions" "[FAILED to repair $_tb_key]" "$C_Error" ;;
        esac
    done < <(__oc_purge_broken_tombstones)

    # 4. Prune ONLY the session files no store row names.  sessions/ holds the deleted
    #    transcripts themselves, each named by an archive_name row, so the old blanket
    #    clear orphaned rows (measured 2026-10-23: `del` had one row and no file).  A
    #    file is removed only when neither archive table names it; cold/ is never walked;
    #    a file whose store cannot be read is kept.
    __tac_info "Sessions" "[pruning session files no store row names]" "$C_Dim"
    if ! _pruned=$(__oc_purge_prune_orphans)
    then
        _failed=$(( _failed + 1 ))
        _failed_why+=("orphan session files could not be pruned")
        __tac_info "Sessions" "[FAILED to prune orphan session files]" "$C_Error"
    elif (( _pruned > 0 ))
    then
        __tac_info "Sessions" "[$_pruned orphan session file(s) pruned]" "$C_Dim"
    fi

    # 4b. WhatsApp message store (the owner's scope 2026-12-04: message store only, keep the
    #     link).  The clear runs after the session delete and prune, before the read-back, and
    #     its own read-back is the proof: the message/chat count must fall.  The link in
    #     ~/.openclaw/credentials/whatsapp is never touched, because unlinking the account is a
    #     different, destructive decision the owner did not make.
    local _wacli_clause="" _wrc=0
    _wacli_clause=$(__oc_purge_wacli_clear) || _wrc=$?
    case "$_wrc" in
        0) __tac_info "WhatsApp" "[$_wacli_clause]" "$C_Dim" ;;
        2) __tac_info "WhatsApp" "[$_wacli_clause]" "$C_Warning" ;;
        *) _failed=$(( _failed + 1 ))
           _failed_why+=("WhatsApp: $_wacli_clause")
           __tac_info "WhatsApp" "[$_wacli_clause]" "$C_Error" ;;
    esac

    # 5. Read the store back TWO ways (v46).  The 2026-11-25 run's verify arm read ONLY the CLI
    #    roster, which omits exactly the rows in question: it reported 0 "non-main, non-cron"
    #    sessions while 21 cron-RUN rows sat in the agent stores -- a green about a population
    #    that excludes the defect.  The roster is still read (it is the CLI's own view), and the
    #    STORES are counted too, because that is where a surviving row actually lives.  "Purge
    #    complete" is a claim about both, made from a fresh read, never from the delete's rc.
    local _roster_left="" _store_left=0 _roster_raw=""
    # PIPELINE STATUS IS jq's, NOT THE CLI's (v51).  The old form was
    # `if ! x=$(openclaw … | jq …)`: a substitution's status is the LAST element's, so a CLI that
    # died was hidden by a jq that exited 0 on empty stdin, and the "could not read the roster"
    # arm was unreachable for the half it names.  The CLI's own rc is taken on its own line now,
    # and a body that does not parse is a FAILURE rather than a silent zero.
    if ! _roster_raw=$(timeout -k 10 60 openclaw sessions --all-agents --json)
    then
        _failed=$(( _failed + 1 ))
        _failed_why+=("the session roster could not be read back")
        __tac_info "Sessions" "[could not read the roster back after delete]" "$C_Error"
    else
        _roster_left=$(printf '%s\n' "$_roster_raw" \
            | jq -r '[.sessions[]? | .key
                      | select((endswith(":main") or contains(":cron:"))|not)] | length' \
                2>/dev/null)  # swallow-ok: an unparseable body fails the numeric check below
        if [[ ! "$_roster_left" =~ ^[0-9]+$ ]]
        then
            _roster_left=""
            _failed=$(( _failed + 1 ))
            _failed_why+=("the roster body could not be parsed as a session list")
            __tac_info "Sessions" "[the roster body could not be parsed as a session list]" "$C_Error"
        fi
    fi
    # The helper's rc does survive the assignment (measured: `x=$(f)` takes f's exit status), so
    # this arm reads the verdict directly.
    # The helper's rc survives the assignment (measured: `x=$(f)` takes f's status), so this
    # arm reads the verdict directly.
    _store_left=$(__oc_purge_store_left_count)
    local _store_rc=$?
    if (( _store_rc != 0 ))
    then
        _failed=$(( _failed + 1 ))
        _failed_why+=("the session stores could not be read back")
        __tac_info "Sessions" "[could not read the STORES back after delete]" "$C_Error"
    fi
    if [[ -n "$_roster_left" && "$_roster_left" != "0" ]]
    then
        _failed=$(( _failed + 1 ))
        _failed_why+=("$_roster_left session(s) are still in the CLI roster")
        __tac_info "Sessions" "[$_roster_left non-main session(s) still in the CLI ROSTER after delete]" "$C_Error"
    fi
    # A STORE ROW THE CLI CANNOT SEE IS NOT A SURVIVING SESSION (v51).
    # Measured 2026-11-26 on a real run and re-measured by hand the same day: 21 of the 31
    # delete candidates are `:run:` rows whose session_nodes entry is `{}` with
    # `entry_valid = -1`.  The gateway cannot describe them (`sessions.describe` returns
    # `{"session":null}`), the roster lists none of them, and `sessions delete` answers
    # `not_found` for every one -- so the delete arm above counted them INVISIBLE, and this
    # read-back then counted the same rows as EVIDENCE OF FAILURE.  The command deleted what
    # it could see, reported "N FAILED" for what it could not, and exited non-zero: an
    # unfixable red on every run, which is worse than no check.
    # They are a DIFFERENT population and get a different verdict:
    #   roster leftover > 0                     -> FAILED.  The CLI's own view says a session
    #                                              survived; that is this command's job.
    #   store rows the CLI could not see only   -> INVISIBLE, named, NOT counted as failed.
    #                                              Set OC_PURGE_INVISIBLE_IS_FAILURE=1 to make
    #                                              it fail for a scripted sweep that must prove
    #                                              the stores are empty.
    # The count is derived by asking the gateway, never by assuming: every leftover key that
    # `sessions.describe` cannot answer for is invisible, and any it CAN answer for is a
    # genuine survivor that fails the run.
    local _survivors=0 _invisible_left=0
    if [[ "$_store_left" =~ ^[0-9]+$ ]] && (( _store_left > 0 ))
    then
        local _lk _desc
        while IFS= read -r _lk
        do
            [[ -n "$_lk" ]] || continue
            # A kept key is not a leftover this check answers for: the classifier is the one
            # definition of "kept", and the `*` arm is its stated complement.
            case "$(__oc_purge_classify_key "$_lk")" in
                main|cronjob) continue ;;
                *) : ;;   # every other class is exactly what this loop is asking about
            esac
            local _params
            _params=$(jq -cn --arg k "$_lk" '{key:$k}')
            # swallow-ok: a describe that fails is read as not visible, the conservative arm
            _desc=$(timeout -k 10 30 openclaw gateway call sessions.describe --params "$_params" --json 2>/dev/null)
            if printf '%s' "$_desc" | jq -e '.session != null' >/dev/null 2>&1
            then
                _survivors=$(( _survivors + 1 ))
                __tac_info "Sessions" "[STORED and visible - delete did not land] $_lk" "$C_Error"
            else
                _invisible_left=$(( _invisible_left + 1 ))
            fi
        done < <(__oc_purge_store_left_keys)
        if (( _survivors > 0 ))
        then
            _failed=$(( _failed + 1 ))
            _failed_why+=("$_survivors session(s) survived the delete in the store")
            __tac_info "Sessions" \
                "[$_survivors stored, gateway-visible session(s) survived the delete]" "$C_Error"
        fi
        if (( _invisible_left > 0 ))
        then
            if [[ "${OC_PURGE_INVISIBLE_IS_FAILURE:-0}" == "1" ]]
            then
                _failed=$(( _failed + 1 ))
                _failed_why+=("$_invisible_left invisible store row(s) left, as requested")
                __tac_info "Sessions" \
                    "[$_invisible_left orphan store row(s) the CLI cannot see - failing as requested]" \
                    "$C_Error"
            else
                __tac_info "Sessions" \
                    "[$_invisible_left orphan store row(s) the CLI cannot see - NOT deleted, NOT a purge failure]" \
                    "$C_Warning"
                __tac_info "Sessions" \
                    "[they are leftover cron-run records with no session behind them]" "$C_Dim"
                __tac_info "Sessions" \
                    "[the offline window retires them; this run never opened one]" "$C_Dim"
            fi
        fi
    fi

    # THE BANNER'S OWN ACCUMULATOR MUST EXIST BEFORE IT IS APPENDED TO (v51).  `local _extra=""`
    # sat BELOW this block, so the memory clauses below appended to the GLOBAL `_extra` (whatever
    # the calling shell last left there), and the successful-looking line `[store reset, N
    # orphan(s) pruned, 1 main(s) reset]` -- measured live -- silently dropped every memory clause
    # to the `[Purge Complete]` CANCEL.  `local` at function scope discards the global's value, so
    # a leaked string could never be printed, only lost.  Declared here, before the first use.
    local _extra=""
    local _mem_acted=$(( _resets + ${#_dirty_cron_agents[@]} ))
    # MEMORY OUTCOME, said in the banner rather than buried (v46).  The clause itself lives in
    # __oc_purge_memory_clause (v71), where "did not run" and "ran with a named failure" are
    # told apart; the banner must not call a partial pass a pass that never ran.
    _extra+=$(__oc_purge_memory_clause "${#_flush_ok[@]}" "$_mem_acted" "$_promote_ok" \
        "${OC_PURGE_PROMOTE_WRITTEN:-0}" "${OC_PURGE_PROMOTE_FAILED:-}" \
        "${#_flush_done[@]}" "${#_flush_none[@]}" "${OC_PURGE_PROMOTE_DEFERRED:-}")
    _extra+=", WhatsApp: $_wacli_clause"
    if (( ${#_flush_skip[@]} > 0 ))
    then
        _extra+=", ${#_flush_skip[@]} reset(s) skipped (no durable flush)"
    fi
    # Report result.  `_extra` is declared at the top of this block; do not re-declare it here,
    # or every memory clause appended above is thrown away again.
    if (( _resets > 0 ))
    then
        _extra+=", $_resets main(s) reset"
    fi
    if (( ${#_clean_mains[@]} > 0 ))
    then
        _extra+=", ${#_clean_mains[@]} main(s) already clean"
    fi
    if (( _repairs > 0 ))
    then
        _extra+=", $_repairs tombstone(s) repaired"
    fi
    if (( _tombstoned > 0 ))
    then
        _extra+=", $_tombstoned main(s) TOMBSTONED (successor started, not reset)"
    fi
    # The kept driver is not a failure and not a tombstone: it is the one main this run was
    # forbidden to empty, and a banner that omits it would read as fourteen-of-fourteen.
    if (( _self_skipped > 0 ))
    then
        _extra+=", the driving lane's own main KEPT (not reset by design)"
    fi
    # The orphan population is said in the banner too, in words that distinguish it from a
    # failure: a run that deleted everything it could and left 21 invisible rows must not read
    # the same as a run that failed.
    if (( ${OC_PURGE_ORPHANS_RETIRED:-0} > 0 ))
    then
        _extra+=", ${OC_PURGE_ORPHANS_RETIRED} orphan store row(s) retired"
    fi
    if (( ${OC_PURGE_TRANSCRIPTS_CLEARED:-0} > 0 ))
    then
        _extra+=", ${OC_PURGE_TRANSCRIPTS_CLEARED} transcript event(s) cleared"
    fi
    if (( ${OC_PURGE_CRON_TRANSCRIPTS_CLEARED:-0} > 0 ))
    then
        _extra+=", ${OC_PURGE_CRON_TRANSCRIPTS_CLEARED} cron transcript event(s) cleared"
    fi
    local _pending_total=$(( ${OC_PURGE_PENDING_CLEARED:-0} + ${OC_PURGE_CRON_PENDING_CLEARED:-0} ))
    if (( _pending_total > 0 ))
    then
        _extra+=", ${_pending_total} pending input(s) cleared"
    fi
    if (( ${_invisible_left:-0} > 0 ))
    then
        _extra+=", $_invisible_left orphan store row(s) left (invisible to the CLI)"
    fi
    if (( _window_opened == 0 && ${#_fkeys[@]} == 0 && ${#_clean_mains[@]} > 0 ))
    then
        _extra+=", gateway untouched"
    fi
    if (( _failed > 0 ))
    then
        # MEASURED 2026-11-26 (D8): run 1 printed "1 FAILED" and named NOTHING -- \`grep -c
        # "could not read"\` was 0 -- because a _failed increment on a transient read has no
        # message of its own, and because THIS line discarded \`$_extra\`, which by then held
        # "memory: 13 flushed, PROMOTE DID NOT RUN, 13 main(s) reset, the driving lane's own
        # main KEPT".  A failure summary that drops the run's outcome is worse than a terse
        # one: the operator cannot tell what DID land.  Every increment now also names itself
        # (\`_failed_why\`), and the banner keeps \`$_extra\`.
        local _why="${_failed_why[*]}"
        __tac_info "Purge Complete" \
            "[store reset, $_pruned orphan(s) pruned, $_failed FAILED${_why:+: $_why}${_extra}]" \
            "$C_Error"
        # A summary that says FAILED must not exit 0.  Measured live 2026-10-19: the run
        # printed "2 FAILED" and returned 0, so a caller (and the background task's
        # rc=0) read it as success — the exit code is what a caller actually sees.
        return 1
    fi
    # A tombstone is not a store failure — the delete and the prune landed — but it IS an
    # unresolved lane, so the banner may not be the plain success colour.
    if (( _tombstoned > 0 ))
    then
        __tac_info "Purge Complete" "[store reset, $_pruned orphan(s) pruned${_extra}]" "$C_Warning"
        return 0
    fi
    __tac_info "Purge Complete" "[store reset, $_pruned orphan(s) pruned${_extra}]" "$C_Success"
}

# ---------------------------------------------------------------------------
# oc-agent-use — Show per-agent active session counts (simple, cached).
#
# Data flow:
#   1. Read oc_agents.json and oc_sessions.json from /dev/shm cache
#   2. If caches are stale, refresh from `openclaw agents list --json` /
#      `openclaw sessions --all-agents --json` (background for agents, sync for sessions)
#   3. Build per-agent stats via jq grouping pipeline → oc_agent_stats.tsv
#   4. Render a formatted table with token usage, cap%, and colored bars
#   5. Cache the rendered text to /dev/shm/oc_agent_use.txt (5s TTL)
# ---------------------------------------------------------------------------
# end of file

# end of file

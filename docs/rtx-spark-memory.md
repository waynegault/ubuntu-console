# RTX Spark unified memory — guard, checklist, failure catalogue, bench method

Adapted 2026-12-23 from Wayne's approved RTX Spark shortlist (items 1
and 4 of the 2026-12-23 repos assessment). Nothing here installs or
runs third-party code: the gb10-guard *principle* is reimplemented in
`bin/_tac-mem-guard.sh`, and the feb212 / LeonMarzollDev / TensorFold /
Eclipse lessons are checklists and method, credited below. External
claims are labelled **unverified** where this box has not measured
them (feb212's labelling discipline, adopted deliberately).

## 1. The memory guard (gb10-guard principle, adapted)

Three parts, all in `bin/_tac-mem-guard.sh`, wired into `model use`
(`scripts/11e-llm-model.sh`):

- **Pre-flight fit check before load.** `__model_use_fit_preflight`
  already judged placement against MemAvailable before displacing a
  lane; the guard adds the MemFree dimension. Live on this box
  2026-12-23: MemFree 9,206 MiB, MemAvailable 70,233 MiB, Cached
  ~63 GiB — MemAvailable is mostly page cache. A CUDA allocation on
  the shared pool is backed by guest RAM and cannot assume that cache
  evaporates on demand (measured 2026-11-07: `cudaMalloc` of
  72,114 MiB failed while nvidia-smi reported 92,393 MiB free).
  Verdicts: `refuse` when need + reserve exceeds MemAvailable, or
  MemFree is below the floor (default 1,024 MiB,
  `TAC_MEM_GUARD_MEMFREE_FLOOR_MB`) on a shared-memory host; `warn`
  when the load only fits by reclaiming cache, naming both figures;
  `unknown` (never a silent ok) when meminfo is unreadable.
- **Cross-process allocation lock.** An flock held from fit preflight
  until the lane is healthy or the launch failed, so two `model use`
  processes cannot both pass the same fit check and load on top of
  each other — the co-load OOM/freeze class (side-port is not
  isolation on unified memory). It serialises *allocation*, not
  serving: co-resident lanes are unaffected once loaded. Re-entrant
  in-process, pass-through for a holder's children, bounded wait
  (`TAC_MEM_GUARD_LOCK_WAIT_S`, default 300) then a named refusal
  with the holder record. The kernel drops the flock if the holder
  dies; there is no stale lock.
- **MemFree-aware telemetry.** One `key=value` line (total / free /
  available / cache gap / need) printed at fit preflight — the
  Eclipse memory-preview idea: show the memory picture *before* the
  load, not in the post-mortem. `bin/_tac-mem-guard.sh telemetry`
  prints it standalone; `check <need_mb> [reserve_mb] [shared]`
  mirrors the verdict exit code.

Opt out by name with `TAC_MEM_GUARD=off`. Falsifiers:
`tests/unit/118-mem-guard.bats` (stub meminfo in the captured live
shape; a second process is refused cleanly while the first holds the
allocation lock, and production keeps serving — no model is loaded
by the suite).

Not adopted from gb10-guard: LD_PRELOAD interposition, a daemon, or
sysctl tuning — unproven in WSL and a certification-contamination
risk. The principle transfers; the mechanism does not.

## 2. Carveout / pagefile checklist (feb212, adapted)

The Windows carveout is firmware-set and DXGI is the truth for what
the GPU side may address; guest MemTotal is the truth for what WSL
can back. Both numbers are certification metadata: a tps measured at
one split does not describe another, and changing the split for one
engine penalises the others. Check after any BIOS/driver/Windows
update, and record beside any certification run:

- [ ] Carveout as DXGI/nvidia-smi reports it, against the validated
      78/79 GB range on a 128 GB machine (**unverified** here beyond
      this box's own readings; do not chase a larger carve for one
      engine's sake).
- [ ] Guest MemTotal (`/proc/meminfo`) — 96,363 MiB measured
      2026-12-23 — and `.wslconfig` memory/swap caps, if any, that
      explain a change.
- [ ] Windows pagefile ≥ 128 GiB (two shortlist repos converge on
      this; **unverified** as a requirement on this box — check the
      current setting before changing anything, and never shrink it
      to reclaim disk without re-running a large load).
- [ ] Guest swap (24,576 MiB total measured 2026-12-23) and whether
      a load actually touched it — swap use during measurement is a
      clamp witness, not headroom.
- [ ] Reserve kept for the host: `LLAMA_FIT_KEEP_RESERVE_MB=12288`
      on this profile. A single allocation near 90% of guest RAM
      took the whole distro down on 2026-11-07; the reserve is what
      keeps the OS alive, not wasted memory.
- [ ] Any figure copied from another machine/repo labelled
      **unverified** until measured here, with the date it was
      checked. One-machine evidence expires fast in this field.

## 3. Unified-memory failure catalogue (LeonMarzollDev, adapted)

| Failure | Signature | Guard / response |
|---|---|---|
| MemAvailable illusion | Fit passes, `cudaMalloc` fails; nvidia-smi free ≫ guest available | MemFree floor + cache-reclaim warning (§1) |
| Co-load OOM / freeze | Second large load beside production; whole distro or adapter dies | Allocation lock; never co-load large models; side-port ≠ isolation |
| Check-then-load race | Two loaders pass the same preflight, then collide | Lock held across check → healthy, not just the check |
| Cache-reclaim stall | Load succeeds but streams for minutes; tps collapse after | `warn` verdict names reclaim dependence; telemetry beside results |
| Carveout shrink | MemTotal drops after BIOS/driver update; certified rows stop fitting | Checklist (§2) after updates; carveout recorded as metadata |
| Pagefile/swap thrash | Host paging during load; standby-like clamps | Pagefile checklist; swap-touch invalidates a measurement |
| Shard staging wall | Split GGUF's largest shard cannot stage in guest RAM | Existing host-budget verdict (`insufficient_host_staging`) |
| Prefix-cache breakage | Speculative/DFlash build silently loses warm-prefix reuse | Bench method (§4): cold and warm prefill measured separately |
| Standby clamp | Kernel-Power 506 during measurement; filled-vs-empty tps gap | AlwaysOn-LLM scheme + DISPLAY hold (existing); observer CSV witness |

## 4. Bench methodology (TensorFold nonce/A-B gate, adapted)

Where it fits the existing autotune/bench, and no further:

- **Nonce every probe payload** so prefix-cache reuse cannot turn a
  cold-prefill/TTFT measurement warm (landed 2026-12-23, f010ef45).
  Cold and warm prefill are different quantities; report both or
  label which one a figure is.
- **A/B gate on identical inputs:** same model, quant, prompts, ctx
  and batch for both arms; a win smaller than the run-to-run spread
  is not a win. Report median and spread with the count, never a
  bare best-of.
- **Telemetry beside results:** SparkHelper observer CSV (thermal /
  power witness) and the mem-guard line (memory witness) filed with
  the run, so a clamp is distinguishable from a slow model without
  re-running.
- **Fidelity beside speed:** needle/extraction checks at the ctx the
  figure claims, especially across quant or KV-type changes; a fast
  wrong answer is not a certification.
- **Metadata with every figure:** carveout, guest MemTotal, pagefile
  and reserve (§2), build, and whether the row is certified,
  indicative or **unverified**. Counts counted from source with
  their denominator.

## Sources

Shortlist assessment: `rtx-spark-repos-assessment-2026-12-23.md`
(Wayne's workspace). Repos credited for principles only —
Grant-Wishes/gb10-guard (MIT), feb212/qwen4-rtx-spark-deploy,
LeonMarzollDev/local-llm-rtx-spark, TheJeff/tensorfold-win-arm64,
Albin0903/eclipse-vllm. No code copied; no licence encumbered.

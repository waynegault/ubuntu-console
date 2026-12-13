# Autotune, in plain English — what it does, what it tunes, and where we think it is weak

This describes a tool that tunes local LLM serving on two laptops. It runs unattended overnight,
writes its results into a model registry, and the serving services read those results at start-up.
I am publishing it because the measurement discipline took far more work than the search itself, and
I would like to know whether the search is over-built, under-specified, or missing something obvious.

## The problem

Each model has no single "best" set of launch settings. Tokens per second depends on how much of the
model is on the GPU, how large a context you ask for, the batch sizes, the KV-cache precision, and
whether speculative decoding helps — and those interact. The hardware is not uniform:

| box | accelerator | memory | what that means |
|---|---|---|---|
| Dell XPS 15 | RTX 3050 Ti, 4 GB **discrete** | no system-RAM path for the GPU | a 2 GB model plus its cache barely fits; offload is a real constraint |
| Dell XPS 15 | Intel Iris Xe | shares ~32 GB of guest RAM | different lane, different model sizes |
| ASUS ProArt P16 | GB10, 128 GB **unified** | the card *is* system memory | full offload (`-ngl 999`) is normal |

So the answer is per model *and* per box. Guessing costs an hour of a serving lane running at
half its achievable speed; measuring naively is worse, because the measurement lies (see below).

## What it optimises

**Maximise decode tokens/sec, subject to: at least a usable context, and a figure we can defend.**

Every row in the registry ends up with: context size, batch/ubatch, GPU layers, KV-cache quant,
mmap/load mode, speculative-decode type and depth, threads, parallel slots, the tokens/sec, the
prefill rate, time-to-first-token, and a `meas_state` of `certified` or `indicative`.

## The variables it actually tunes

| variable | values explored | why it matters |
|---|---|---|
| context size (ctx) | ladder, e.g. 9,216 → 13,824 → 18,432 → … | KV cache grows with ctx; on a 4 GB card this is usually the binding constraint |
| batch / ubatch | 512–4096 / 128–1024, scaled to model size | prefill throughput vs VRAM; ubatch is the compute chunk |
| GPU layers (ngl) | full offload, or a band above 55% of the pool | partial offload trades speed for fitting |
| KV-cache quant | `q8_0/q8_0`, `q4_0/q4_0` | halves cache size, may cost quality |
| load mode | mmap vs direct | affects page-cache behaviour and VRAM residency |
| spec-decode | off, `ngram` (blocks 4/8/16/32), `draft-mtp` (model's own nextn head) | can be a large win, or pure overhead if drafts never hit |
| threads | measured, capped per box (6 on the Dell to stay off E-cores) | over-subscription hurts decode |
| parallel slots | 1 (sweeps) / 4 (ASUS serving) | throughput vs per-request latency |
| workload | `chat`, `legal`, `agentic`, `mix` | the scoring prompt set; a legal workload does not rank the same as chat |

Not tuned: quantisation of the weights themselves (chosen when the model is acquired), the
sampler, and anything about the host power state.

## The protocol, step by step

1. **Pre-flight.** Read the model file, compute the KV bytes-per-1k-tokens from the model's own
   geometry, subtract the model from the *free* VRAM, and derive the KV budget. Refuse to run if the
   card is throttled, if another job holds the box, or if the model cannot fit at a minimum context.
2. **Phase 1 — context probe.** A short decode at several context sizes to find where throughput
   falls off a cliff. Cheap, empty-cache.
3. **Phase 2 — beam search.** Batch/ubatch grid at the best context: pick the fastest.
4. **Phase 3 — offload/KV sweep.** GPU layers and KV quant, only when the model is large relative to
   the pool (below a threshold the full-offload answer is obvious).
5. **Phase 4 — floor recovery and certification.** Fill the KV cache, take five samples, use the
   **median**, and walk the context *down* until the rate clears a floor (10 tps here). This is the
   number that gets saved.
6. **Phase 5a — speculative decoding.** Try ngram and draft-MTP blocks; record only ones that actually
   accept draft tokens. **5c — time-to-first-token** at the winning context.
7. **Phase 6 — verification.** Re-measure the winning configuration from a second position in time,
   compare the two, check clocks and thermal state, and decide `certified` or `indicative`.

## What makes a number trustworthy (the part that took the longest)

Every rule below exists because a plausible-looking figure was wrong:

- **Median of five, not one sample**, with the spread judged on the middle three samples — one stray
  sample should not condemn a row whose other four agree within 7%.
- **Filled cache vs filled cache.** Comparing an empty-cache probe against a filled measurement is not
  a comparison; that mistake once discarded a row's best figure.
- **Readiness is "the work reached the card"**, measured as memory-bus utilisation during the decode,
  not as an SM clock percentage — on a bandwidth-bound model the SM legitimately sits at half speed,
  and a clock floor then rejects every row by construction.
- **A low clock is only a fault if the card says so** (throttle bits). Otherwise it is this workload's
  own power response, and the measurement stands.
- **Clamp/thermal checks before saving**, because a throttled card measures the power state, not the model.
- **A failed verification never overwrites a certified row.** The candidate is kept as `indicative`
  and the previous certified figure stays.
- **Single-tenant isolation.** Before measuring: stop the serving lanes, hold the CI runners, drain the
  card, and refuse if anything else is using the GPU. Contention produced 8–15× errors here.

## Budget and self-repair

The GPU is leased in **cycles** — one cycle per model launch, 60 per boot, tracked per boot. That is a
deliberate cap: WSL leaks GPU memory over hours, so a long sweep ends up measuring a degraded card.
When the budget is spent, the tool writes a resume plan and reboots the machine; after boot, the plan
carries the remaining rows forward and the sweep continues. A 11-row sweep spans roughly three boots
at current cost.

## Where we think this is weak — please tell us

Status is stated per point, because "we know" and "we fixed" are different claims.

| # | weakness | status |
|---|---|---|
| 1 | **Cost per row is high: ~15-20 launches**, one boot covers ~4 rows (measured: 22 cycles, 26m22s for one 3 B row). `model bench` answers "how fast is this" in one launch. | **Partly addressed.** The ngram gate below removes two launches per row; the rest is dominated by two-position verification (row 3). |
| 2 | **Phases discover what the file already says.** | **Fixed for spec decoding.** The sweep tests the prompt text for a repeated 4-word span before sweeping ngram at all — no repetition means no possible draft hit, and two launches were spent proving it twice (`accept len 0`). A missing nextn head was already a metadata check; the thread probe is already a no-op when the ceiling equals the base. |
| 3 | **Two-position verification doubles the cost** to catch *position drift*, a box artefact rather than a model property. | **Open — proposal below.** |
| 4 | **Greedy ladder, not a modelled search** — no surrogate, no Bayesian optimisation, no transfer between similar architectures. | **Open — proposal below.** Step 1 of the Bayesian design (top-k interleaved confirmation, `tools/autotune/confirmation.py`) is prototyped and unit-tested off-box, including a seeded winner's-curse simulation; it is not yet wired into the sweep, and on-hardware validation is outstanding. |
| 5 | **Hand-chosen grids** (two KV quants, three batch sizes, fixed context ladder, 55% offload threshold). | **Partly addressed.** The batch/ubatch grid is a *declared pair* per box, so a box states its own grid without unbalancing the two axes. The context ladder and the KV-quant pair are still fixed. |
| 6 | **Thresholds are box-local** (10 tps floor, 25% spread, clock bounds), calibrated on one machine. | **Made visible, not portable.** Every row logs the thresholds in force, so a figure is never read against another box's tolerances. Calibrating the other box is unmeasured work, not a code change. |
| 7 | **Run-to-run variance is real** (1.8x between runs at identical coordinates); we demote to `indicative` instead of knowing the noise floor. | **Open.** The data to measure it is already written per row — five sample values, their spread and the clock state — so the noise floor can be computed retrospectively rather than guessed. |
| 8 | **No quality axis** — speculative decoding and KV quantisation are accepted on throughput alone. | **Open, and the first thing we would fix if a quality regression were suspected.** |

### The two proposals we have not implemented

**Conditional second position.** Re-measure from a second position only when the first is *not*
comfortable: certified with a trimmed spread above ~10%, or within ~20% of the tps floor, or with a
clock state that did not judge `ok`. A row that certifies cleanly on a steady card would keep the
single position and a later spot-check. Not done because it trades a known cost for an unknown blind
spot, and we would rather measure how often the second position *disagrees* first — the logs already
contain both positions.

**Warm start.** Begin the context ladder at the configuration a *similar* row already certified (same
architecture family, comparable size) instead of the box default. Cheap to implement, easy to test,
and it addresses "every row starts from scratch" without a surrogate model we cannot validate.

### Questions we would ask a reviewer

- Is two-position verification worth 2× the cost, or should a row be certified on one position plus a
  later spot-check?
- Should the per-row budget be adaptive (stop when the marginal gain is below the noise floor) instead
  of walking a fixed grid?
- Is a cheap `bench`-first screen the right front end: measure once, and only search configurations
  for models that pass?
- What is the right statistic for "this figure is stable" with five samples?
- Is there a published approach to this (llama.cpp tuning, MLPerf-style serving benchmarks) that we
  should be following instead of our own protocol?

## Reproducing the environment, if that helps

WSL2 Ubuntu on two laptops; `llama.cpp` built per box (CUDA on both, OpenCL for the Xe lane); models
as GGUF, 0.5 B–9 B in this sweep; the serving lane is a systemd user unit; the sweep is a shell
program that writes a pipe-delimited registry, one row per model. Everything is local; no cloud calls.

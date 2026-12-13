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

1. **Cost per row is high: ~15–20 launches.** One boot's budget covers about four rows. A single
   `model bench` (one launch) answers "how fast is this model" for a tenth of the price, so we are
   probably over-investing in exhaustive search for models we will never serve at that context.
2. **Phases discover what the file already knows.** The spec-decode grid spends launches finding
   "this model has no useful drafts" and "no nextn head" — both readable from GGUF metadata. Same for
   a thread probe that is skipped because the ceiling equals the base.
3. **The verification protocol doubles the cost** (two positions, each with warm-up retries) to detect
   *position drift* — which is an artefact of the box warming up, not a property of the model. It
   catches real problems, but it may be the wrong tool for that job.
4. **The search is greedy, not modelled.** A ladder plus a grid, no surrogate, no Bayesian
   optimisation, no transfer between similar architectures. Every row starts from scratch.
5. **Hand-chosen grids.** Two KV quants, three batch sizes, a fixed context ladder, an offload
   threshold at 55% of the pool. These were picked on one box; they may not be right on the other.
6. **Thresholds are box-local.** A 10 tps floor, a 25% spread tolerance, clock floors — calibrated on
   the XPS. Portability is untested.
7. **Run-to-run variance is real.** The same configuration has opened 1.8× apart on successive runs.
   We handle it by demoting to `indicative`; we do not know the true noise floor per box.
8. **No quality axis beyond "it runs".** Speculative decoding and KV quantisation are accepted on
   throughput alone; a quality regression would not be caught here.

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

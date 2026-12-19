# The Basalt engine on this box

Basalt ([`jesdga95/basalt`](https://github.com/jesdga95/basalt), MIT) is a C++/CUDA engine for
Blackwell GPUs. `docs/arm64.md` there builds Arm64 for "an integrated Blackwell GPU of compute
capability 12.1", which is this machine: `RTX Spark N1X`, `compute_cap 12.1`.

Measured **2026-12-18** on `asus-n1n-rtx-spark`:

| | |
|---|---|
| prerequisites | driver 621.47 (CUDA 13.5), cuBLAS 13.2.1, glibc 2.43, GCC 15.2, CMake 4.2.3, Ninja, uv — `bin/basalt doctor` ends **"no problems found"** |
| binary | `basalt-v0.8.0-linux-arm64.tar.gz` (89 MB) at `/home/wayne/basalt/v0.8.0`, symlinked as `/home/wayne/basalt/current`; `uv sync` once in that folder |
| model | its **own** `.basalt` container — `jesdga/Qwen4-35B-A3B-NVFP4.basalt`, 32.0 GiB, in the store at `qwen4-35b-a3b/basalt-NVFP4/` |
| load | 30.3 GiB in 24.5 s (6195 MB/s): cuda0 19.1 GiB, RAM 0.5 GiB, n-gram table 10.7 GiB |
| decode | 97.0 tok/s (96 tok in 824 ms), prompt 170.7 tok/s, drafts 26/43 |

## It loads only its own container

`nvidia/Qwen4-35B-A3B-NVFP4` (the 46.9 GB NVFP4 safetensors bundle also in the store) **cannot** be
fed to Basalt: the only documented converter is GGUF → `.basalt`
(`tools/convert/convert.py`), and there is no safetensors → `.basalt` path.

## The card has to be Basalt's alone

The carve is 24,576 MiB and the production Qwen4 lane holds 20,616 of it. Basalt reserves ~3.8 GiB of
non-expert weights first and then needs ≥ 529 MiB for its expert cache, so beside the lane it found
~160 MiB free and refused to load — it does not share the card at this carve size.

`bin/basalt-lane.sh` therefore takes the card the same way the benches do: the shared
`_tac_measurement_window_enter` / `_exit` window (suspend hold, CI gate, clean-room stand-down,
clear-VRAM baseline) with a restore trap.

```bash
bin/basalt-lane.sh --smoke                 # load, one generation, print timings, restore
bin/basalt-lane.sh --hold 600              # serve for ten minutes, then restore
bin/basalt-lane.sh --smoke --ctx 8192      # a smaller session when VRAM is tight
```

Refusals it will give, each before anything is stood down: no `.basalt` pack (`BASALT_PACK`), no
engine binary (`BASALT_BIN`), no resolved lane / unmatched host profile, another tenant's GPU lock
(rc 5), and CI in flight (rc 7 — a row beside a CI job is contended, measured 8–15×).

## Two flags are not the defaults you would guess

- **`--ple-io ram` is required here.** The store is on `/dev/sdd`, which reports `ROTA=1`, and
  `direct` reads the n-gram table at random; Basalt warns it "can stall a prompt for minutes". The
  table then costs 10.73 GiB of RAM.
- **`--vram-reserve-mib` does not exist in v0.8.0** (its `serve --help` carries `--gpu-share`,
  `--config`, `--port`, `--kv-pool`, `--kv-resident`), although `docs/arm64.md` describes it.

## Stopping it needs the process group

`bin/basalt serve` spawns a python `serve.server` plus a child `bin/basalt --serve`. Killing the
launcher alone left the engine holding 19 GiB and stranded the returning lane at `503 Loading model`
for five minutes. The switch starts the pair in its own session and signals the **group**.

## The pack is a registry row

`model scan` discovers `*.basalt` packs under the store — on the
Spark/aarch64 profile only; on the Dell (`intel-xe-cuda`) a pack is counted
as skipped and no row is written, because that box cannot load it. The row
is tagged `backend=basalt` (the registry's engine column), `model list`
shows it under `ENGINE=basalt` beside the GGUF rows' `llama`, and
`pack_sha256` (column 52) records its hash. A plain scan never hashes
33 GiB: it records the known pack's known hash
(`09bc931b…07c0` for `Qwen4-35B-A3B-NVFP4.basalt` at 32.0 GiB), carries a
previous row's hash, or leaves the column empty. `model scan --hash-basalt`
computes it; `BASALT_VERIFY_SHA256=1 model use N` re-reads the pack and
refuses on a mismatch.

`model` is a shell function sourced when the shell starts, so a
`git checkout`/`git pull` alone does **not** change the running shell's
copy: run `reload` (or `exec bash`) first, or the old scan/list runs and
the pack stays invisible with no ENGINE column (measured on the ASUS
2026-12-18, PR #16 validation). A reloaded scan names its Basalt outcome:
registered count, or the skip reason per pack.

```bash
reload                # exec bash — pick up checked-out/pulled scripts
model scan            # registers the pack
model list            # ENGINE column: basalt vs llama
model use N           # validate, then serve through bin/basalt-lane.sh
model status          # engine=basalt, port 18095
model stop            # stop the lane; its trap restores the production lane
model use M           # a GGUF row: stops the Basalt lane first, then loads
```

`model use N` validates host profile, pack and engine binary (and the
recorded hash, when verification is asked for) **before** anything is stood
down or the active pointer moves, so a refusal leaves the previously active
model exactly as it was. The lane then runs in the background and the row is
flagged active only once `/health` reports `"loaded": true` (Basalt's
json.dumps spacing; not still `loading`), on
`BASALT_PORT` (default 18095), with the row's tuned KV type
(`quant_cache` = `basalt/<kv>/<kv>`, default int8; `BASALT_KV` overrides).

## Autotune and bench

`model autotune N` on a Basalt row sweeps the KV types the engine
reports as supported and non-experimental in `/v1/models` (captured
2026-12-18: fp16, int8, nvfp4, k8v4; k8v5 is experimental and never
swept) at the row's ctx, inside ONE measurement window — restoring
production between candidates would cost a multi-minute reload each.
`basalt-bench` output format is undocumented, so each candidate is
endpoint-probed (`tools/autotune/basalt_bench.py`): pp/tg timings from
`/v1/chat/completions` at depth 0 and 8192, 3 reps, actual `prompt_n`
recorded, SM clocks sampled for the thermal clamp gate. Confirmation
is the same depth-confirm honesty as llama finalists: certified only
when one KV wins at both depths with margin clearing noise and no
clamped finalist; otherwise the best measured KV serves labelled
indicative. The record lands in the registry row (tps, prefill,
meas_state), so `model list` shows measured TOK/S and verdict, and
`model use N` serves the tuned KV. `model bench N` alone re-measures
the current KV only. Eval/recommend still never select a Basalt row.


Serving vs measuring (2026-12-18): `model use` passes `--serve`; serving is
not a measurement row, so the CI contention gate and runner hold are skipped
(suspend, lane stand-down and drain still apply), and the lane's stdin is
/dev/null so it can never prompt on /dev/tty. `--smoke` quotes timings and
keeps every gate. Suspend markers record pid, start-time, purpose and cmd;
aged legacy bare-shell markers and recycled pids read stale, while
purpose=serve/measure holds are protected.

#!/usr/bin/env bash
# tac_hostmetrics.sh - Query Windows host CPU + dual GPU utilization.
# Output: cpu|gpu0|gpu1  (pipe-delimited integers, 0-100)
# Optional side effect: if TAC_GPU_ENGINES_OUT is set, writes a short summary
# of active NVIDIA dGPU engine classes to that path.
# GPU0 = Intel Iris Xe (via typeperf 3D engine counter)
# GPU1 = NVIDIA GeForce RTX dGPU load (max of Windows engine telemetry and
#        nvidia-smi compute utilisation)
# Requires: typeperf.exe (ships with Windows), gawk, nvidia-smi (optional)
# Typical runtime: ~5s from WSL
# AI: Output format is a contract — callers split on '|'. Do not change it.
# AI INSTRUCTION: Increment version on significant changes.
# Module Version: 4
#   v4 (2026-12-22): the remaining swallow sites are classified — every
#       2>/dev/null / || true now carries a `# swallow-ok:` reason
#       (check-contracts swallows).  The nvidia-smi pipeline's two continuation
#       lines were joined so the marker can sit on the site line.  No behaviour
#       change.
#   Bump counter for tools/check-module-versions.sh, which parses exactly this
#   line — any edit here must move it, or the pre-commit guard rejects the
#   commit.  Deliberately separate from VERSION= below (significant edits only).
#   Added 2026-09-14: this script was outside the version guard until then.
#   v3 (2026-10-27): the engine summary folds per-instance names ("Cuda#1",
#   "3D#2") and the CUDA/Compute/Graphics families into the row's labels and
#   sorts by load.  The old fixed whitelist dropped every CUDA counter, so a
#   dGPU at 90% under a WSL inference run rendered "Idle".  TAC_TYPERF_EXE
#   redirects the probe (test seam, mirroring TAC_GPU_ENGINES_OUT).
VERSION="1.3"
set -euo pipefail

# --version (diagnostic; also keeps VERSION referenced so the repo's no-unused
# lint rule holds without a suppression comment).
if [[ "${1:-}" == "--version" || "${1:-}" == "-V" ]]; then
    echo "tac_hostmetrics $VERSION"
    exit 0
fi

# gawk is REQUIRED: the GPU parsers below use gawk-only match(re, m) (3-arg) and
# strtonum(); mawk (Ubuntu's default awk) cannot stand in. Without a probe, a
# host missing gawk aborts mid-script under `set -e` and emits NO contract line,
# leaving the dashboard stuck at 0|0|0 with no visible cause. Degrade explicitly
# instead: warn and still print a well-formed cpu|gpu0|gpu1 line.
if ! command -v gawk >/dev/null 2>&1; then
    echo "[tac_hostmetrics] warning: gawk not found — host CPU/GPU metrics unavailable (install gawk)" >&2
    echo "0|0|0"
    exit 0
fi

# Resolve typeperf.exe absolutely first: many WSL setups disable
# appendWindowsPath, so the bare name is not on PATH even though the Windows
# binary exists (same reason WSL_NVIDIA_SMI below uses an absolute path).
# TAC_TYPERF_EXE redirects the probe.  The default is the absolute Windows path
# because appendWindowsPath is often off, but an absolute default also means a
# PATH stub cannot reach it — the tests need a fixture, not this host's card.
WSL_TYPERF_EXE="${TAC_TYPERF_EXE:-/mnt/c/Windows/System32/typeperf.exe}"
typerf_cmd="$WSL_TYPERF_EXE"
if [[ ! -x "$typerf_cmd" ]]
then
    # swallow-ok: typeperf.exe absent from PATH is the ordinary fallback answer; the -x test below decides
    typerf_cmd=$(command -v typeperf.exe 2>/dev/null || true)
fi

raw=""
if [[ -n "$typerf_cmd" && -x "$typerf_cmd" ]]
then
    # NOTE: the GPU Engine(*) wildcard expands to one column per engine instance,
    # so the header alone can be ~100 KB and the query can take >15s on a busy
    # GPU. Too tight a timeout truncates the sample and every metric silently
    # reads 0, so allow 25s and warn when no data row comes back.
    raw=$(timeout 25 "$typerf_cmd" "\Processor(_Total)\% Processor Time" \
      "\GPU Engine(*)\Utilization Percentage" \
          -sc 1 2>/dev/null | tr -d '\r"' || true)  # swallow-ok: a timed-out or failed typeperf yields empty raw
    # swallow-ok: grep -c exits 1 on an empty sample; the count itself is the data the warning below reads
    raw_rows=$(printf '%s\n' "$raw" | grep -c . || true)
    if (( raw_rows < 2 )); then
        echo "[tac_hostmetrics] warning: typeperf returned no data row (slow/truncated GPU enumerator query) — CPU/iGPU metrics report 0" >&2
    fi
else
    echo "[tac_hostmetrics] typeperf.exe not found; host CPU/iGPU metrics unavailable" >&2
fi

# typeperf CSV structure: line 1 = blank, line 2 = column headers,
# line 3 = data values.  Column 2 = CPU %.  +0.5 rounds to nearest int.
cpu=$(awk -F',' 'NR==3 { printf "%d", $2+0.5 }' <<< "$raw")

# Intel iGPU (gpu0) from typeperf.
# Each GPU engine counter embeds a LUID (Locally Unique Identifier) in its
# column header. We parse LUIDs from the header row (NR==2), sum utilisation
# values per LUID from the data row (NR==3), then sort by LUID.  The lowest
# LUID corresponds to the Intel Iris Xe integrated GPU (enumerated first by
# Windows).  The highest LUID is the NVIDIA discrete GPU (see gpu1 below).
gpu0=$(echo "$raw" | gawk -F',' '
NR==2 {
  for(i=3;i<=NF;i++) {
    if (match($i, /luid_0x[0-9a-fA-F]+_0x([0-9a-fA-F]+).*engtype_([^\\)]*)/, m)) {
      luids[i] = m[1]
      engines[i] = m[2]
    }
  }
}
NR==3 {
  for(i=3;i<=NF;i++) {
    if (luids[i] != "" && engines[i] == "3D")
      sums[luids[i]] += ($i + 0)
  }
}
END {
  min_luid = ""
  min_val = -1
  for (luid in sums) {
    luid_val = strtonum("0x" luid)
    if (min_val < 0 || luid_val < min_val) {
      min_val = luid_val
      min_luid = luid
    }
  }
  if (min_luid != "") printf "%d", int(sums[min_luid]+0.5)
  else printf "0"
}')

# Windows dGPU telemetry from the highest GPU LUID. We aggregate all engine
# counters for the discrete adapter and clamp to 100 so the dashboard reflects
# Windows-side video/graphics load that nvidia-smi in WSL can miss.
gpu1_windows=$(echo "$raw" | gawk -F',' '
NR==2 {
  for(i=3;i<=NF;i++) {
    if (match($i, /luid_0x[0-9a-fA-F]+_0x([0-9a-fA-F]+)/, m))
      luids[i] = m[1]
  }
}
NR==3 {
  for(i=3;i<=NF;i++) {
    if (luids[i] != "")
      sums[luids[i]] += ($i + 0)
  }
}
END {
  max_luid = ""
  max_val = -1
  for (luid in sums) {
    luid_val = strtonum("0x" luid)
    if (luid_val > max_val) {
      max_val = luid_val
      max_luid = luid
    }
  }
  if (max_luid != "") {
    util = sums[max_luid]
    if (util > 100) util = 100
    printf "%d", int(util+0.5)
  } else {
    printf "0"
  }
}')

# NVIDIA dGPU (gpu1) via nvidia-smi - still needed for CUDA/compute workloads
# that Windows engine counters in WSL can miss or lag.
WSL_NVIDIA_SMI="/usr/lib/wsl/lib/nvidia-smi"
smi_cmd="$WSL_NVIDIA_SMI"
if [[ ! -x "$smi_cmd" ]]
then
    # swallow-ok: nvidia-smi absent from PATH is the ordinary fallback answer; the -x test below decides, and gpu1_windows covers the gap
    smi_cmd=$(command -v nvidia-smi 2>/dev/null || true)
fi
if [[ -n "$smi_cmd" && -x "$smi_cmd" ]]
then
    # swallow-ok: an unreadable nvidia-smi yields empty, which ${gpu1_smi:-0} and the Windows-engine figure already cover
    gpu1_smi=$("$smi_cmd" --query-gpu=utilization.gpu 2>/dev/null \
        --format=csv,noheader,nounits | awk '{printf "%d", $1+0.5}' \
        || true)  # swallow-ok: the pipeline's rc is awk's; || true only covers a killed awk
    gpu1_smi=${gpu1_smi:-0}
    if (( gpu1_smi > gpu1_windows ))
    then
        gpu1=$gpu1_smi
    else
        gpu1=$gpu1_windows
    fi
else
    gpu1=$gpu1_windows
fi

echo "${cpu:-0}|${gpu0:-0}|${gpu1:-0}"

if [[ -n "${TAC_GPU_ENGINES_OUT:-}" ]]
then
    gpu1_engines=$(echo "$raw" | gawk -F',' '
NR==2 {
  for(i=3;i<=NF;i++) {
    if (match($i, /luid_0x[0-9a-fA-F]+_0x([0-9a-fA-F]+).*engtype_([^\\)]*)/, m)) {
      luids[i] = m[1]
      eng = m[2]
      if (eng == "") eng = "Other"
      engines[i] = eng
    }
  }
}
NR==3 {
  for(i=3;i<=NF;i++) {
    if (luids[i] != "") {
      sums[luids[i]] += ($i + 0)
      engsum[luids[i] SUBSEP engines[i]] += ($i + 0)
    }
  }
}
END {
  max_luid = ""
  max_val = -1
  for (luid in sums) {
    luid_val = strtonum("0x" luid)
    if (luid_val > max_val) {
      max_val = luid_val
      max_luid = luid
    }
  }

  for (key in engsum) {
    split(key, parts, SUBSEP)
    if (parts[1] != max_luid)
      continue

    util = engsum[key]
    if (util < 1)
      continue

    # Windows reports one counter per engine INSTANCE ("Cuda#1", "3D#2"),
    # and the class a WSL CUDA run loads is "Cuda" — names the fixed whitelist
    # below never matched, so a dGPU at 90% rendered "Idle".  Fold the instance
    # suffix and the CUDA/Compute/Graphics families into the row labels, and
    # key the map on the LABEL so the families sum rather than overwrite.
    eng = parts[2]
    sub(/#[0-9]+$/, "", eng)
    if (eng == "VideoDecode") eng = "VDec"
    else if (eng == "VideoEncode") eng = "VEnc"
    else if (eng == "VideoProcessing") eng = "VProc"
    else if (eng == "LegacyOverlay") eng = "Overlay"
    else if (eng ~ /^Cuda/ || eng ~ /^Compute/) eng = "Comp"
    else if (eng ~ /^Graphics/) eng = "3D"

    util_map[eng] += util
  }

  # Highest load first: the row has room for three classes, and the fixed
  # VDec-first order hid a saturated Comp/Cuda behind an idle decoder.
  n = 0
  for (eng in util_map)
    ranked[++n] = eng
  for (i = 1; i <= n; i++)
    for (j = i + 1; j <= n; j++)
      if (util_map[ranked[j]] > util_map[ranked[i]]) {
        swap = ranked[i]; ranked[i] = ranked[j]; ranked[j] = swap
      }

  for (i = 1; i <= n && i <= 3; i++) {
    eng = ranked[i]
    util = util_map[eng]
    if (util > 100)
      util = 100
    if (printed > 0)
      printf " | "
    printf "%s %d%%", eng, int(util + 0.5)
    printed++
  }

  if (printed == 0)
    printf "Idle"
}')
    printf '%s\n' "${gpu1_engines:-Idle}" > "$TAC_GPU_ENGINES_OUT"
fi

# end of file

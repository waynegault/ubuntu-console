"""Clock, throttle, clamp-evidence, memory-bus trend, spread, and drift math."""

from __future__ import annotations

import ctypes
import logging
import os
import re
from collections.abc import Sequence
from pathlib import Path

from tools.autotune.models import (
    ClampEvidenceResult,
    ClockSampleStats,
    ClockVerdictResult,
    SampleSpreadResult,
)

logger = logging.getLogger(__name__)

_INT_RE = re.compile(r"^[0-9]+$")
_FLOAT_RE = re.compile(r"^[0-9]+(\.[0-9]+)?$")
_HEX_RE = re.compile(r"^0x[0-9a-fA-F]+$")
_HEX_PLAIN_RE = re.compile(r"^[0-9a-fA-F]+$")
_BENIGN_THROTTLE_BITS = 0x1 | 0x100


def _int_median(values: Sequence[int]) -> int:
    """Compute the integer median matching awk's floor-averaged midpoint."""
    s = sorted(values)
    n = len(s)
    if n % 2 == 1:
        return s[n // 2]
    return (s[n // 2 - 1] + s[n // 2]) // 2


def _half_median_spread_pct(values: Sequence[int]) -> int:
    """Compute half-median relative difference percentage ``|m1 - m2| * 100 // max(m1, m2)``."""
    n = len(values)
    half = n // 2
    first = _int_median(values[:half])
    second = _int_median(values[half:])
    hi = max(first, second)
    if hi <= 0:
        return 0
    return (abs(first - second) * 100) // hi


def _read_lines(path: Path) -> list[str] | None:
    """Read lines from *path* with strict UTF-8 fallback replacement; return None if unreadable."""
    try:
        with path.open("r", encoding="utf-8", errors="replace") as handle:
            return handle.read().splitlines()
    except OSError:
        # An absent sample file is the normal first-run case, and the caller answers None.
        # Logged at debug so a genuinely unreadable path is still traceable.
        logger.debug("clock samples unreadable: %s", path, exc_info=True)
        return None


_DEFAULT_FLOOR_PCT = 60

#: A sample is LOADED at this ``utilization.gpu`` share or above — the same
#: evidence bar ``__bench_clock_level`` uses (11g): below it the card is
#: between requests and its clock is DVFS parking, not clamp evidence.
_LOADED_UTIL_PCT = 50


def _sm_pct(line: str) -> int | None:
    """SM clock as a percentage of max for one sample row, or ``None`` if unreadable."""
    parts = line.split(",")
    if len(parts) < 2:
        return None
    raw_sm, raw_mx = parts[0].strip(), parts[1].strip()
    if not (_INT_RE.match(raw_sm) and _INT_RE.match(raw_mx)):
        return None
    mx = int(raw_mx)
    return (int(raw_sm) * 100) // mx if mx > 0 else None


def _loaded_lines(lines: list[str]) -> list[str]:
    """Keep only LOADED samples when the file carries ``utilization.gpu`` (column 7).

    THE IDLE GAP IS NOT A CLAMP.  The Basalt sampler (bin/basalt-lane.sh) runs
    across a whole depth probe, including the gaps BETWEEN requests, where
    utilisation falls to ~0 and the clock parks at its idle level (663 MHz of
    3003 on this box).  Judged over every sample, those gaps read as a card
    held at 22% of max — a clamp verdict on a window whose loaded samples sat
    at 86%.  A genuine Modern Standby clamp holds the clock low while the
    card is 87-95% busy (measured 2026-12-02), so judging loaded samples
    only loses no clamp evidence and stops condemning idle time.

    Column 7 is append-only: 1 sm, 2 max, 3 temp, 4 throttle mask, 5 power,
    6 utilization.memory (bus), 7 utilization.gpu.  A legacy file with no
    seventh column cannot say which samples were loaded, so it is judged
    whole, exactly as before.  A file WITH the column whose samples are all
    idle (or whose utilisation is unreadable, ``[N/A]``) yields no loaded
    samples: the statistics then answer ``None``/unknown rather than
    fabricating a clamp from a parked card.
    """
    if not any(len(line.split(",")) >= 7 for line in lines):
        return lines
    loaded: list[str] = []
    for line in lines:
        parts = line.split(",")
        if len(parts) < 7:
            continue
        raw = parts[6].strip()
        if _INT_RE.match(raw) and int(raw) >= _LOADED_UTIL_PCT:
            loaded.append(line)
    return loaded


def _working_lines(lines: list[str], floor_pct: int = _DEFAULT_FLOOR_PCT) -> list[str]:
    """Loaded samples only, cold head dropped ONCE, for every window statistic.

    The sampler truncates the file when the bench spawns and starts sampling
    immediately, while the card is still parking at its idle clock (see
    :func:`clock_low_pct`, v231).  Only the low end trimmed that head, so one
    window could read low-end 87% while its drift, throttle share, clamp
    counts and power/bus trends were computed over the parked card — the
    statistics disagreed about which stretch they described.  Every statistic
    now starts from this same cut: the first sample at or above *floor_pct*.

    A window that never reaches the floor is returned whole (held low is the
    finding, not a head to trim), as is one that touches the floor only on its
    last usable sample (no working stretch follows it).
    """
    lines = _loaded_lines(lines)
    pcts = [_sm_pct(line) for line in lines]
    start = next((i for i, v in enumerate(pcts) if v is not None and v >= floor_pct), None)
    if start is None or start == 0:
        return lines
    if sum(1 for v in pcts[start:] if v is not None) < 2:
        return lines
    return lines[start:]


def clock_state_from_samples(path: Path) -> ClockSampleStats | None:
    """Summarize SM clock drift, pct-of-max, median GPU temp (C), and median SM MHz from CSV rows.

    Returns ``None`` when *path* is unreadable or contains fewer than 2 valid rows.
    """
    lines = _read_lines(path)
    if lines is None:
        return None
    lines = _working_lines(lines)
    sm_vals: list[int] = []
    max_vals: list[int] = []
    temp_vals: list[int] = []
    for line in lines:
        parts = line.split(",")
        if len(parts) < 2:
            continue
        col1, col2 = parts[0], parts[1]
        if not (_INT_RE.match(col1) and _INT_RE.match(col2)):
            continue
        sm = int(col1)
        mx = int(col2)
        if mx <= 0:
            continue
        sm_vals.append(sm)
        max_vals.append(mx)
        if len(parts) >= 3 and _FLOAT_RE.match(parts[2]):
            temp_vals.append(int(float(parts[2])))

    if len(sm_vals) < 2:
        return None

    drift = _half_median_spread_pct(sm_vals)
    sm_med = _int_median(sm_vals)
    max_med = _int_median(max_vals)
    pct = (sm_med * 100) // max_med if max_med > 0 else 0
    temp_med = _int_median(temp_vals) if temp_vals else 0
    return ClockSampleStats(drift_pct=drift, pct_of_max=pct, temp_med_c=temp_med, sm_med_mhz=sm_med)


def clock_throttle_from_samples(path: Path) -> bool:
    """Return True if any sample reports SW thermal slowdown bit ``0x20`` in column 4."""
    throttled, _total = clock_throttle_counts_from_samples(path)
    return throttled > 0


def clock_throttle_counts_from_samples(path: Path) -> tuple[int, int]:
    """Return ``(throttled, total)`` samples whose column 4 carries SW thermal bit ``0x20``.

    WHY A SHARE AND NOT A BOOLEAN.  Measured 2026-12-13 21:19 in the 20:46 sweep: a row that had
    cleared the floor at ctx 27,648 (trimmed spread 2.59%) was stamped INDICATIVE for
    "SW Thermal Slowdown was ACTIVE during measurement", on a card that read 63 °C with
    `sw_thermal_slowdown: Not Active` minutes later.  The old predicate answered "was the bit
    seen in ANY sample", and the sampler takes ~130 samples across a bench, so one flicker of the
    driver's bit condemned the whole measurement — the same single-sample-decides shape the spread
    verdict already had.  A sustained cap must still demote; a blip must not, so the caller
    compares this share against its own bound and the log can say "3 of 138 samples".
    """
    lines = _read_lines(path)
    if lines is None:
        return (0, 0)
    lines = _working_lines(lines)
    total = 0
    throttled = 0
    for line in lines:
        parts = line.split(",")
        if len(parts) < 4:
            continue
        raw = re.sub(r"\s+", "", parts[3]).lower()
        if raw.startswith("0x"):
            raw = raw[2:]
        if not _HEX_PLAIN_RE.match(raw):
            continue
        total += 1
        if (int(raw, 16) & 0x20) != 0:
            throttled += 1
    return (throttled, total)


def clock_throttle_pct_from_samples(path: Path) -> int:
    """Percentage of samples (0-100) carrying the SW thermal bit, or 0 when there are none."""
    throttled, total = clock_throttle_counts_from_samples(path)
    if total == 0:
        return 0
    return (throttled * 100) // total


def clock_low_pct(path: Path, *, floor_pct: int = 60) -> int | None:
    """10th percentile of SM clock as a percentage of ``clocks.max.sm``, over the WORKING stretch.

    THE WINDOW, NOT THE FILE (v231).  The sample file covers one bench, and it OPENS ON A COLD
    CARD: ``_bench_clock_sampler`` truncates the file when the bench spawns and starts sampling
    immediately, while the card is still parking at its idle clock and before the decode has
    driven it up.  A bare percentile of that set is therefore pinned to the head by
    construction.  Measured 2026-12-15 10:16-11:05 across rows 4, 10 and 11 of one sweep: the
    low end read 35% on ALL THREE while their own certification windows read 87%, 68% and 68%
    — a statistic that cannot tell a healthy window from a clamped one is measuring the file,
    not the window.  The head is only a handful of samples out of ~60-120, which is exactly why
    a 10th percentile lands in it.

    So the samples from the start of the file up to the first one at or above *floor_pct* are
    dropped: the window begins when the card gets to work.  This adds no new threshold — the
    cut is the same floor the verdict compares against — and it keeps both measured cases right:

    * a window HELD LOW never reaches the floor, nothing is dropped, and it keeps reading its
      true low end (the 2026-12-15 row 10 shape at 735/2100 = 35%), which is the signature the
      clamp term and ``probe_regime`` exist to catch;
    * a window that merely STARTED cold — 20 samples at 210 and 735, then 120 at 1837 — drops
      the cold head and reads 87% instead of 35%.

    A window that changes regime after it has warmed up is the trend term's business, not this
    one: the half-median spread answers "did the level move", this answers "how low did the
    working level then go".

    Returns ``None`` when the file is unreadable or holds fewer than 2 usable samples, so the
    caller keeps its own strict handling rather than judging an absent signal.
    """
    lines = _read_lines(path)
    if lines is None:
        return None
    lines = _working_lines(lines, floor_pct)
    values: list[int] = []
    for line in lines:
        parts = line.split(",")
        if len(parts) < 2:
            continue
        raw_sm, raw_mx = parts[0].strip(), parts[1].strip()
        if not (_INT_RE.match(raw_sm) and _INT_RE.match(raw_mx)):
            continue
        sm = int(raw_sm)
        mx = int(raw_mx)
        if mx > 0:
            values.append((sm * 100) // mx)
    if len(values) < 2:
        return None

    working = sorted(values)
    # The same index the shell's awk used (k = int(n/10) + 1), so an untrimmed window reads
    # exactly as it did before this change.
    return working[len(working) // 10]


def clamp_evidence(
    path: Path,
    *,
    floor_pct: int = 60,
    clamp_power_w: int = 0,
    share_pct: int = 50,
) -> ClampEvidenceResult | None:
    """Detect whether the GPU card reported a SUSTAINED hardware/power clamp at low clock.

    Returns ``None`` if *path* is unreadable or contains zero numeric sample rows.

    A CAP IS A SHARE, NOT A SINGLE SAMPLE (v230).  Measured 2026-12-15 10:40-11:05 in the
    rows 10/11 sweep: both rows certified healthy figures (48.02 and 57.66 tps at 68-76% of
    max clock) and were then VOIDed as "P1 card clamped at 35% of max clock", because a couple
    of samples in the window sat at 735 MHz carrying ``0x4`` (SW Power Cap) — a 45 W laptop card
    doing exactly what its power limit says during a sustained decode.  That is the same
    single-sample-decides shape ``clock_throttle_counts_from_samples`` had until v224, where one
    flicker of the driver's thermal bit condemned a whole bench.

    TWO conditions, both from the same window, because either alone answers the wrong question:

    1. **The window must be MOSTLY below the floor.**  A row that held 87% of its clock for 20
       of 22 samples has proved the card can reach the floor; a dip at the end is not a clamp.
       Measuring this over the below-floor samples alone is not enough — with two such samples
       both capped the share is trivially 100%, which is how rows 10/11 were still refused on
       the first version of this fix.
    2. **Most of those slow samples must carry the card's own cap bit.**  This is what separates
       a host clamp from a CPU-bound row that is simply slow: a card reporting none is the row's
       own DVFS response, and the caller says so rather than refusing it (v202).

    So a genuine Modern Standby clamp — which holds the clock low across the whole window —
    satisfies both and the row is still refused, as Wayne's 2026-12-02 ruling requires ("there
    is absolutely no point running bench when the pc is clamped").  A cap covering part of the
    window no longer discards the measurement made in the rest of it.
    """
    lines = _read_lines(path)
    if lines is None:
        return None
    lines = _working_lines(lines, floor_pct)

    seen = 0
    below = 0
    capped = 0
    power_vals: list[float] = []
    for line in lines:
        if not re.match(r"^[0-9]+", line):
            continue
        seen += 1
        parts = line.split(",")
        if len(parts) < 2:
            continue
        raw_sm, raw_mx = parts[0], parts[1]
        if not (_INT_RE.match(raw_sm) and _INT_RE.match(raw_mx)):
            continue
        sm = int(raw_sm)
        mx = int(raw_mx)
        if mx <= 0 or (sm * 100) // mx >= floor_pct:
            continue
        below += 1
        if len(parts) >= 4:
            mask = re.sub(r"\s+", "", parts[3])
            if _HEX_RE.match(mask) and (int(mask, 16) & ~_BENIGN_THROTTLE_BITS) != 0:
                capped += 1
        if len(parts) >= 5:
            p_raw = re.sub(r"\s+", "", parts[4])
            if _FLOAT_RE.match(p_raw):
                power_vals.append(float(p_raw))

    if seen == 0:
        return None

    below_share = (below * 100) // seen if seen > 0 else 0
    capped_share = (capped * 100) // below if below > 0 else 0
    bits_clamp = below > 0 and below_share >= share_pct and capped_share >= share_pct

    if clamp_power_w > 0 and len(power_vals) >= 2:
        sp = sorted(power_vals)
        n = len(sp)
        med = sp[n // 2] if n % 2 == 1 else (sp[n // 2 - 1] + sp[n // 2]) / 2.0
        med_rounded = round(med, 2)
        power_clamp = med_rounded > 0.0 and med_rounded <= float(clamp_power_w)
        return ClampEvidenceResult(
            clamped=bits_clamp or power_clamp,
            sample_count=seen,
            low_clock_samples=below,
            clamped_samples=capped,
            low_clock_power_median_w=med_rounded,
        )

    return ClampEvidenceResult(
        clamped=bits_clamp,
        sample_count=seen,
        low_clock_samples=below,
        clamped_samples=capped,
    )


def _power_draw_values(lines: Sequence[str]) -> list[float]:
    """Return the ``power.draw`` readings (column 5) from sample rows, in file order."""
    vals: list[float] = []
    for line in lines:
        parts = line.split(",")
        if len(parts) >= 5:
            raw = re.sub(r"\s+", "", parts[4])
            if _FLOAT_RE.match(raw):
                vals.append(float(raw))
    return vals


def power_trend(path: Path) -> int | None:
    """Half-median spread (%) of ``power.draw`` over a bench window, or ``None`` if unreadable.

    THE TREND SIGNAL WHERE THE BUS AND THE MEMORY CLOCK ARE UNREADABLE, and the readiness
    signal the warm-up waits on there.  ``utilization.memory`` answers 0 in every sample on this
    box's unified-memory RTX Spark and ``clocks.mem`` is ``N/A`` (measured 2026-12-15: 0 while
    ``utilization.gpu`` read 90 through a 13.6 tps decode), so neither can say whether two
    positions ran in the same state.  Power draw can, because it is the workload's own energy
    per token: the same request read 44.97 tps at 2567 MHz / ~48 W and 18.3-20.6 tps at
    663-780 MHz / 3.3 W.

    Same statistic as :func:`bus_trend` — half-median spread — so one tolerance reads both, and
    an oscillating card does not demote a row whose two halves sat at the same level.
    """
    lines = _read_lines(path)
    if lines is None:
        return None
    vals = _power_draw_values(_working_lines(lines))
    if len(vals) < 2:
        return None
    # Rescale to integers for the shared median helper without losing the tenth of a watt the
    # clamp/boost difference lives in (3.35 W vs 48.14 W).
    milliw = [int(round(v * 1000)) for v in vals]
    return _half_median_spread_pct(milliw)


def bus_trend(path: Path) -> int | None:
    """Compute half-median spread (%) over ``utilization.memory`` (column 6) or ``None`` if absent."""
    lines = _read_lines(path)
    if lines is None:
        return None
    lines = _working_lines(lines)
    vals: list[int] = []
    for line in lines:
        parts = line.split(",")
        if len(parts) >= 6 and _INT_RE.match(parts[5]):
            vals.append(int(parts[5]))
    if len(vals) < 2:
        return None
    return _half_median_spread_pct(vals)


def probe_regime(low: str, *, floor_pct: int = 60) -> str:
    """Name ONE probe window's clock regime: ``boosted`` / ``clamped`` / ``unknown``.

    THE COLLAPSE GUARD'S QUESTION IS NOT THE ROW'S QUESTION.  ``clock_verdict`` asks whether a
    window was steady and boosted enough to certify; the collapse guard asks whether TWO probes,
    one earlier and one later in the same row, ran in the same regime — because only then is
    their tps ratio attributable to the configuration or to a degradation.  A per-window answer
    is all that is needed for that: compare the two.  Measured 2026-12-14 22:06 (row 4,
    Qwen4-35B-A3B): the card read 48.14 W and SM 2587 MHz at 22:09, fell to 3.4 W and P8 at
    22:12, and its probes split 37.30 / 13.20 tps.  No dxgkrnl line existed and the die held
    42 C, yet the figure was discarded as "GPU may be degraded".  Re-measured 2026-12-15 on the
    idle lane: the same request reads 44.97 tps at 2567 MHz and 18.3-20.6 tps at 663-780 MHz
    (P8, 3.3 W), so the 13 was the idle clock and the 37 was the boosted outlier.

    ``low`` is the window's low end as a percentage of ``clocks.max.sm`` (the 10th percentile
    ``__autotune_clock_low_pct`` already computes).  An unreadable low end is ``unknown``: the
    caller must not claim a regime change on evidence it does not have.
    """
    if not _INT_RE.match(low):
        return "unknown"
    return "clamped" if int(low) < floor_pct else "boosted"


def regime_change(earlier: str, later: str) -> str:
    """Compare two probes' regimes: ``same`` / ``changed`` / ``floor`` / ``unknown``.

    The two arguments are :func:`probe_regime` answers, one per probe.  ``changed`` is the
    answer that makes a tps ratio between the probes meaningless without meaning anything is
    wrong with the GPU.
    """
    if earlier == "unknown" or later == "unknown":
        return "unknown"
    early_clamped = earlier == "clamped"
    late_clamped = later == "clamped"
    if early_clamped and late_clamped:
        return "floor"
    if early_clamped != late_clamped:
        return "changed"
    return "same"


def collapse_cause(earlier: str, later: str) -> str:
    """Decide WHY two probes of one row differ by >=2x: ``clock`` / ``degraded`` / ``unattributable``.

    The collapse guard's whole judgement, in one place so it can be tested without a GPU:

    - ``clock``          the two probes ran in different regimes, or both sat clamped.  Their
                         ratio is not a measurement and the GPU has not failed.  Measured
                         2026-12-14 22:06: row 4 split 37.30 / 13.20 tps while the card moved
                         between P0 (2587 MHz, 48 W) and P8 (663-780 MHz, 3.3 W); the log
                         called it "GPU may be degraded (WSL2 dxgkrnl leak)" and told Wayne to
                         restart WSL, which cannot help a card that is merely idle-clocked.
    - ``degraded``       both probes held the clock floor and the tps still halved: the one
                         reading that fits an adapter degradation, and the only one that
                         justifies the restart advice.
    - ``unattributable`` either window's clock state is unreadable, so neither a regime change
                         nor a degradation may be claimed from the ratio.
    """
    if any(r not in ("boosted", "clamped") for r in (earlier, later)):
        return "unattributable"
    # `changed` (one clamped, one boosted) and `floor` (both clamped) are two shapes of the
    # same fact: the clock, not the adapter, explains the ratio.
    return "degraded" if regime_change(earlier, later) == "same" else "clock"


def clock_verdict(
    drift: str,
    ofmax: str,
    clamp: str = "",
    bus: str = "",
    low: str = "",
    *,
    floor_pct: int = 60,
    tol_pct: int = 10,
) -> ClockVerdictResult:
    """Judge clock window stability: ``floor`` / ``trend`` / ``ok`` / ``unknown``.

    ``low`` is the LOW END of the window as a percentage of max clock (10th percentile of the
    sampled SM percentages).  A trend invalidates a measurement only when it crosses a REGIME —
    when part of the window sat below ``floor_pct``.  Measured 2026-12-14 03:57 in the
    model-bench autotune stage: a row cleared the floor at ctx 26,112 with 33.31 tps and was
    demoted for "P1 clock trend (drift 14 MHz, 87% of ceiling); SM clock trend 15% > 10%" — the
    half-medians were roughly 1,830 and 2,100 MHz, BOTH boosted, so the 15% was their ratio and
    not a change of state.  The bus was steady, which is what makes it this workload's own DVFS.

    An absent/unreadable ``low`` keeps the strict refuse, on the same principle as ``clamp`` and
    ``bus``: only positive evidence may promote a row.  An unreadable ``bus`` does NOT refuse on
    its own (v228): on this box's unified memory the column reads 0 or is absent, so testing
    ``bus == ""`` as a demotion made every trend a demotion there.  The bus is a licence to
    PASS only when it is readable and steady; otherwise the low end decides, and a low end that
    crossed below the floor demotes without waiting for a bus that cannot answer.  v229 extends
    that to the LEVEL: a window whose own percentage of max sits below the floor, on a card
    that cannot report the bus, is ``floor`` — the reading that would have refused row 4 at
    07:57 instead of certifying 14.37 tps at 22% of the clock.
    """
    if not (_INT_RE.match(drift) and _INT_RE.match(ofmax)):
        return ClockVerdictResult(verdict="unknown")
    drift_i = int(drift)
    ofmax_i = int(ofmax)
    if ofmax_i < floor_pct and clamp != "0":
        return ClockVerdictResult(verdict="floor")
    # A LEVEL BELOW THE FLOOR IS ITSELF THE FINDING WHEN NOTHING ELSE CAN SPEAK (v229).
    # Measured 2026-12-15 07:57 on row 4: the whole row ran at 669-692 MHz (22% of 3003), the
    # warm-up expired twice saying so, and the window was certified at 14.37 tps — then refused
    # by the collapse guard, whose measured pair read "14.37 vs 14.73", not a 2x drop, because
    # the baseline that fired was the REGISTRY's 42.15.  Nothing in the row was steady-and-fast:
    # `clamp` evidence is unusable on this box (no throttle bit, and its draw sits under the
    # pinned threshold), so the clamp branch above could never fire and a steady window at 22%
    # of the clock passed as `ok`.  Where the bus cannot report that the workload is
    # bandwidth-bound, a window whose level is under the floor has no evidence to defend it.
    if ofmax_i < floor_pct and not _INT_RE.match(bus) and _INT_RE.match(low) and int(low) < floor_pct:
        return ClockVerdictResult(verdict="floor")
    if drift_i > tol_pct:
        # THE TREND ARM MUST BE REFUTABLE (2026-12-21, Dell row 10).  Trend was
        # the only clock arm the card could never answer: floor honours the
        # v202 no-clamp evidence, trend ignored it, so a steady low window the
        # card itself reported unclamped (735/2100, no cap bits, steady bus)
        # demoted on its level alone.  With clamp == "0" AND a readable steady
        # bus, the low end is the row's own DVFS response, not a regime change.
        # Held-low only: a window whose LEVEL cleared the floor but whose low
        # end crossed it changed regime mid-window and still trends (v226).
        # Capped (clamp == "1"), unreadable evidence, or a moving bus keeps
        # trend — the paired falsifier in the tests pins both directions.
        if ofmax_i < floor_pct and clamp == "0" and _INT_RE.match(bus) and int(bus) <= tol_pct:
            return ClockVerdictResult(verdict="ok")
        if low == "" or not _INT_RE.match(low) or int(low) < floor_pct:
            return ClockVerdictResult(verdict="trend")
        if _INT_RE.match(bus) and int(bus) > tol_pct:
            return ClockVerdictResult(verdict="trend")
    return ClockVerdictResult(verdict="ok")


def sample_spread(values: Sequence[float]) -> SampleSpreadResult:
    """Return ``(full_pct, trimmed_pct)`` where trimmed drops 1 low and 1 high when ``n >= 4``."""
    if not values:
        return SampleSpreadResult(full_pct=0.0, trimmed_pct=0.0)
    s = sorted(values)
    full = ((s[-1] - s[0]) * 100.0 / s[-1]) if s[-1] > 0.0 else 0.0
    full_r = round(full, 2)
    trimmed_r = full_r
    if len(s) >= 4:
        lo, hi = s[1], s[-2]
        if hi > 0.0:
            trimmed_r = round((hi - lo) * 100.0 / hi, 2)
    return SampleSpreadResult(full_pct=full_r, trimmed_pct=trimmed_r)


def position_drift(p1: str, p2: str) -> str:
    """Return formatted ``(max - min) / max * 100`` to 2 decimals, or ``""`` if invalid/non-positive."""
    if not (_FLOAT_RE.match(p1) and _FLOAT_RE.match(p2)):
        return ""
    a = float(p1)
    b = float(p2)
    if a <= 0.0 or b <= 0.0:
        return ""
    hi = max(a, b)
    lo = min(a, b)
    return f"{((hi - lo) / hi) * 100.0:.2f}"


# ---------------------------------------------------------------------------
# NVML clock sampling: the loaded window nvidia-smi cannot see on the Dell
# ---------------------------------------------------------------------------
# Measured 2026-12-28 on XPS15-9520 (RTX 3050 Ti, WSL2): under a sustained
# decode every nvidia-smi form hangs past its timeout and returns nothing
# (serial 5 s, serial 1 s and concurrent polls all captured ~1 idle sample
# per certification window; the Windows .exe and dmon hung the same way),
# so row 12's P1 window held one sample and the row stamped INDICATIVE on
# "P1 SM clock unreadable" three runs running.  The same queries through
# NVML directly answer in ~0.02 s under the same load (735/2100 MHz,
# 75 C, 30.7 W, util.gpu 95%, util.memory 67%, throttle 0x20).  The sampler
# therefore reads NVML when the library is present and falls back to
# nvidia-smi where it is not (the ASUS GB10 has no NVML device); the CSV
# schema is identical either way, with utilization.gpu as column 7.

#: NVML library candidates, in order.  TAC_NVML_LIB replaces the list
#: (the hermetic tests pin it to a nonexistent path for the fallback).
_NVML_LIB_CANDIDATES = (
    "/usr/lib/wsl/lib/libnvidia-ml.so.1",
    "libnvidia-ml.so.1",
    "libnvidia-ml.so",
)

_NVML_CLOCK_SM = 1
_NVML_TEMP_GPU = 0


def format_clock_sample(
    sm_mhz: int,
    max_sm_mhz: int,
    temp_c: int,
    throttle_mask: int,
    power_w: float,
    util_memory_pct: int,
    util_gpu_pct: int,
) -> str:
    """One raw clock-sample CSV row: sm,max,temp,throttle,power,util.mem,util.gpu."""
    return f"{sm_mhz},{max_sm_mhz},{temp_c},0x{throttle_mask:016x},{power_w:.2f},{util_memory_pct},{util_gpu_pct}"


class _NvmlUtilization(ctypes.Structure):
    _fields_ = [("gpu", ctypes.c_uint), ("memory", ctypes.c_uint)]


class NvmlClockSampler:
    """NVML clock sampler for device 0; raises OSError when NVML is absent.

    One instance per stream: NVML is initialised once, each ``sample()``
    is a handful of driver calls, and ``close()`` shuts NVML down.  A
    failed field read returns ``None`` for that sample rather than a
    fabricated row -- an unreadable clock must stay unjudged, not pass.
    """

    def __init__(self, lib_path: str | None = None) -> None:
        candidates: tuple[str, ...]
        if lib_path is not None:
            candidates = (lib_path,)
        elif os.environ.get("TAC_NVML_LIB"):
            candidates = (os.environ["TAC_NVML_LIB"],)
        else:
            candidates = _NVML_LIB_CANDIDATES
        self._lib: ctypes.CDLL | None = None
        last_error: OSError | None = None
        for candidate in candidates:
            try:
                self._lib = ctypes.CDLL(candidate)
                break
            except OSError as exc:
                last_error = exc
        if self._lib is None:
            raise OSError(f"NVML library unavailable: {last_error}")
        if self._lib.nvmlInit_v2() != 0:
            raise OSError("NVML init failed")
        handle = ctypes.c_void_p()
        if self._lib.nvmlDeviceGetHandleByIndex_v2(0, ctypes.byref(handle)) != 0:
            self._lib.nvmlShutdown()
            raise OSError("NVML device 0 unavailable")
        self._handle = handle

    def _uint(self, fn_name: str, *args: int) -> int | None:
        assert self._lib is not None
        value = ctypes.c_uint()
        rc = getattr(self._lib, fn_name)(self._handle, *args, ctypes.byref(value))
        return int(value.value) if rc == 0 else None

    def sample(self) -> str | None:
        """One CSV sample row, or ``None`` when any field is unreadable."""
        assert self._lib is not None
        sm = self._uint("nvmlDeviceGetClockInfo", _NVML_CLOCK_SM)
        max_sm = self._uint("nvmlDeviceGetMaxClockInfo", _NVML_CLOCK_SM)
        temp = self._uint("nvmlDeviceGetTemperature", _NVML_TEMP_GPU)
        power_mw = self._uint("nvmlDeviceGetPowerUsage")
        throttle = ctypes.c_ulonglong()
        throttle_rc = self._lib.nvmlDeviceGetCurrentClocksThrottleReasons(self._handle, ctypes.byref(throttle))
        util = _NvmlUtilization()
        util_rc = self._lib.nvmlDeviceGetUtilizationRates(self._handle, ctypes.byref(util))
        if sm is None or max_sm is None or temp is None or power_mw is None or throttle_rc != 0 or util_rc != 0:
            return None
        return format_clock_sample(
            sm,
            max_sm,
            temp,
            int(throttle.value),
            power_mw / 1000.0,
            int(util.memory),
            int(util.gpu),
        )

    def close(self) -> None:
        """Shut NVML down; safe to call more than once."""
        if self._lib is not None:
            self._lib.nvmlShutdown()
            self._lib = None


def nvml_clock_sample(lib_path: str | None = None) -> str | None:
    """One NVML clock sample row, or ``None`` when NVML is unavailable."""
    try:
        sampler = NvmlClockSampler(lib_path)
    except OSError:
        logger.debug("NVML clock sample unavailable", exc_info=True)
        return None
    try:
        return sampler.sample()
    finally:
        sampler.close()

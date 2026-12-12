from __future__ import annotations

import hashlib
import os
import re
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

import pytest

import _bats_suites

REPO_ROOT = Path(__file__).resolve().parents[1]


def _resolve_bats() -> str | None:
    """The shared resolver, kept as a module-local name for existing callers."""
    return _bats_suites.resolve_bats()


BATS_EXECUTABLE: str | None = _resolve_bats()

# Host-coupled: the generated cases execute shell suites against this box's live
# services and filesystem.  The push lane runs `-m "not host_coupled"`; PR/dispatch
# and the nightly BATS lane run them in full.
pytestmark = [
    pytest.mark.host_coupled,
    pytest.mark.skipif(BATS_EXECUTABLE is None, reason="bats executable not found"),
]
#: How long a killed group may refuse to die between SIGTERM and SIGKILL.  The same figure
#: test_bats_unittest uses for the same job, so the two bridges stop a run alike.
_GROUP_STOP_GRACE_S = 5.0

# ── BATS suite definitions ─────────────────────────────────────────────────
# The table itself is tests/bats-suites.tsv — the file the stdlib bridge
# (tests/test_bats_unittest.py) reads too, so the two runners cannot drift on which
# suites exist or what bounds them.  tests/_bats_suites.py parses it and rejects a
# malformed row, a suite whose glob matches nothing, and a file matched by two rows.
#
# per_test_timeout_s   bounds ONE case.  It is passed to BATS as BATS_TEST_TIMEOUT, so a
#                      hung case is reported as that case failing and the rest of the file
#                      still produces results.  A FILTERED run's OS-process budget is this
#                      value plus _FILTERED_PROCESS_OVERHEAD_S, so the wrapper's own fixed
#                      cost (bats startup, setup_file) is never charged to the case.
# whole_file_timeout_s bounds a whole-file run of every case in the suite, so it is
#                      a different quantity from the per-test figure and must not be
#                      compared with it.
#
# FILTERED PROCESS HEADROOM.  A filtered run's OS-process budget is the case's own
# per_test_timeout_s PLUS this, because the process must also pay bats startup and the
# file's setup_file before the case begins.  Measured 2026-11-18: with the process budget
# equal to the case budget, the escaped-quote case (120s) failed at 120s on a busy box and
# passed in 15.9s alone, and two e2e cases (300s) timed out behind a CI suite and a panel
# session, then passed in one 725.71s run that had queued ~12 minutes first.  120s covers
# the ~8.8s-per-spawn fixed cost with a wide margin while keeping a genuinely hung case
# bounded; BATS_TEST_TIMEOUT still bounds the CASE itself, unchanged.
_FILTERED_PROCESS_OVERHEAD_S = 120

# The suite's marker is resolved by NAME from that same row, which is what makes the
# table's marker column load-bearing: pytest.ini registers every name it can hold, so
# a typo is the --strict-markers collection error that names it rather than a silent
# fall-through to a marker no -m selection asks for.
_BATS_SUITES: list[_bats_suites.BatsSuite] = _bats_suites.load_suites()

# Cache: maps file stem -> {test_name: {"passed": bool, "output": str}}
_bats_results_cache: dict[str, dict[str, dict[str, Any]]] = {}


#: Escapes bash honours inside a double-quoted string, a line continuation included.
_BASH_DQ_ESCAPE = re.compile(r'\\(["\\$`]|\n)')


def _decode_bash_double_quoted(name: str) -> str:
    """Decode the escapes bash honours inside a double-quoted @test name.

    This parser reads the .bats SOURCE, but bats keys a case by the name BASH DECODED:
    ``@test "a \\"b\\"" {`` is reported as ``a "b"``.  A name carrying an escaped quote
    therefore never matched its TAP line and the caller reported the case as "not found
    in output" — which is what tests/unit/32-report-rows-safety.bats's
    ``cl report: ... not \\"no ghost units\\"`` did, in a full pytest run.  Only the
    escapes bash honours inside double quotes are decoded; a single-quoted name is
    literal bash and is left exactly as written.
    """
    return _BASH_DQ_ESCAPE.sub(lambda m: "" if m.group(1) == "\n" else m.group(1), name)


# A heredoc body is DATA, not code: an `@test "name" {` line INSIDE one is fixture text written into
# a sandbox file, and scanning it fabricates a case that never runs. Measured 2026-12-12:
# tests/unit/108-stub-seams.bats writes `@test "example" {` into $SANDBOX/tests/a.bats four times, and
# the extractor reported four cases all named "example" - the generated ids collided and collection
# aborted for the whole suite ("duplicate generated test id ..._example").
# A HEREDOC, NOT A HERESTRING (2026-12-12).  The pattern used to read `<<-?`, which also
# matches the `<<<` of `__model_archive 4 <<< "y"` — measured in
# tests/unit/14-registry-identity.bats, where that herestring opened a "heredoc" tagged `y`
# that never closed, blanking nine @test declarations (parsed 33 against bats' 42).  A
# herestring is not a heredoc: its operand is a line of shell, not a body.
_HEREDOC_OPEN = re.compile(r"(?<!<)<<(?!<)-?\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\1")

# WHERE THE OPENER ENDS (2026-12-12).  A `<<` is a heredoc only when its tag is the last
# thing on the line, or is followed by a command separator or a redirection.  Measured over
# every suite: 518 of 518 real openers end their line and two are backgrounded (` &`).  The
# bare pattern also matched two NON-openers, one of which blanked real cases:
#   * `(( x << n ))` — a bitshift, whose operand `n` opened a phantom heredoc that never
#     closed and hid every @test below it (the shape of the 14-registry-identity defect,
#     one level deeper);
#   * `awk "/<<'PS1'/{f=1;next} ..."` in tests/unit/60-wsl-restart.bats — a quoted awk
#     program whose text parsed as an opener tagged PS1.
# `)` is deliberately NOT allowed after the tag: it is arithmetic, never a heredoc, because
# a command substitution's own `)` sits on the line AFTER the terminator.
_HEREDOC_TAIL = re.compile(r"[ \t]*(?:[|&;<>].*)?$")


def _strip_heredocs(text: str) -> str:
    """Return *text* with every heredoc body blanked out, preserving the line count."""
    out: list[str] = []
    tag: str | None = None
    for line in text.splitlines():
        if tag is not None:
            if line.strip() == tag:
                tag = None
            out.append("")
            continue
        out.append(line)
        # A SHELL COMMENT IS NOT A HEREDOC OPENER (2026-12-12).  Measured in this suite:
        # tests/unit/08-autotune-workload.bats:1936 documents the probe as "between
        # `parsed=$(...<< 'PYEOF'` and its PYEOF", so the opener inside that comment was
        # taken as real, no closing line ever appeared, and every @test from 1992 to EOF
        # was blanked — parsed 74 against bats' 81.  The oracle below caught it, which is
        # what it is for; this line is what stops it recurring.
        if line.lstrip().startswith("#"):
            continue
        m = _HEREDOC_OPEN.search(line)
        if m and _HEREDOC_TAIL.match(line[m.end() :]):
            tag = m.group(2)
    return "\n".join(out)


def _parse_bats_tests(bats_file: Path, *, raw: bool = False) -> list[str]:
    """Extract individual @test names from a .bats file.

    Anchored to the start of a line, with the opening `{` REQUIRED.  An unanchored
    match also captures @test text that is not a declaration, and two real cases in
    tests/tactical-console-fast.bats proved it: line 98 is a comment about
    `@test "name" {`, and line 113 prints `@test "unterminated" {` into a fixture
    file.  Both fabricated a pytest test for a BATS case that does not exist, so the
    bridge reported "test not found" for two tests that never ran — and made the
    suite look like 64 cases when `bats --count` says 62.  The oracle that catches
    this class is `bats --count`; see test_bridge_parse_matches_bats_count.

    The closing quote must match the opening quote (backreference) so a name
    containing an apostrophe inside double quotes — e.g. "...last request's stats" —
    is not truncated at the inner quote.

    A double-quoted name is then decoded with bash's rules
    (:func:`_decode_bash_double_quoted`), because the name this returns is the key the
    caller looks up against bats' TAP output.

    ``raw=True`` returns the name as the FILE writes it.  The generated id's digest is
    taken over that form on purpose: an escaping correction is not a rename, and an id
    that moves for one churns every editor cache holding it.  When the decode was first
    added the digest moved with it and VS Code went on asking for the old id — the names
    here are otherwise identical, so no editor should see the difference.
    """
    text = _strip_heredocs(bats_file.read_text(encoding="utf-8"))
    names: list[str] = []
    for m in re.finditer(r'^[ \t]*@test[ \t]+(["\'])(.*?)\1[ \t]*\{', text, re.MULTILINE):
        name = m.group(2)
        if m.group(1) == '"' and not raw:
            name = _decode_bash_double_quoted(name)
        names.append(name)
    return names


def _timeout_tail(exc: subprocess.TimeoutExpired) -> tuple[list[str], list[str]]:
    stdout_tail: list[str] = []
    stderr_tail: list[str] = []
    for attr, dst in [("output", stdout_tail), ("stderr", stderr_tail)]:
        raw = getattr(exc, attr, None)
        if raw is not None:
            out: str = raw.decode() if isinstance(raw, bytes) else raw
            dst.extend(out.splitlines()[-40:])
    return stdout_tail, stderr_tail


def _read_temp_files(tf_out, tf_err) -> tuple[str, str]:
    tf_out.seek(0)
    tf_err.seek(0)
    return tf_out.read(), tf_err.read()


def _kill_process_group(pid: int) -> None:
    """Take a timed-out run's whole process group down: SIGTERM, then SIGKILL.

    The group id is resolved ONCE, before the first signal, and every later probe uses
    it.  Reading it back from *pid* is what made the SIGKILL never land: bats exits on
    SIGTERM, so ``os.getpgid(pid)`` then raises ProcessLookupError while the group still
    holds the ``bats-exec-*`` children that ignored or deferred the signal.  The old loop
    read that error as "the group is gone" and returned before signalling again —
    measured 2026-11-04, against the survivors still writing into the run directory bats's
    EXIT trap had already deleted, so each of their remaining cases failed at ``source``
    with "bats.<pid>.src: No such file or directory".

    Group-wide on purpose, and polled rather than waited on: nothing drains the child's
    output pipe here, and a full pipe would block it instead of exiting.  Same shape as
    test_bats_unittest._stop_process_group, which already did this correctly.
    """
    try:
        pgid = os.getpgid(pid)
    except (ProcessLookupError, OSError):
        return
    for sig in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(pgid, sig)
        except (ProcessLookupError, OSError):
            return
        deadline = time.monotonic() + _GROUP_STOP_GRACE_S
        while time.monotonic() < deadline:
            try:
                os.killpg(pgid, 0)
            except (ProcessLookupError, OSError):
                return
            time.sleep(0.25)


def _run_bats(
    bats_file: Path,
    timeout_s: int,
    filter_pattern: str | None = None,
    per_test_timeout_s: int | None = None,
) -> subprocess.CompletedProcess[str]:
    """Run a BATS file (or a single filtered test) using temp files.

    When *filter_pattern* is given, only tests matching that filter
    (passed via ``--filter``) are executed — much faster than running
    the entire suite when only one result is needed.

    *timeout_s* bounds this OS process.  *per_test_timeout_s* is passed to BATS as
    ``BATS_TEST_TIMEOUT`` and bounds each individual case inside it, which is what
    keeps a whole-file run (many cases in one process) from turning a single hung
    case into a file-wide failure — bats reports that case as
    ``not ok N name in Xms # timeout after Ns`` and carries on with the next one.
    """
    if BATS_EXECUTABLE is None:
        pytest.skip("bats executable not found")
    env = os.environ.copy()
    env.setdefault("TERM", "xterm-256color")
    if per_test_timeout_s is not None:
        env["BATS_TEST_TIMEOUT"] = str(per_test_timeout_s)
    cmd = [BATS_EXECUTABLE, "--tap", "--timing", str(bats_file)]
    if filter_pattern is not None:
        cmd += ["--filter", filter_pattern]

    # ONE BOUND, AND IT IS THE PYTHON ONE (2026-12-12).  This used to wrap the command in
    # `timeout -k 5 (timeout_s + 15)` while waiting only `timeout_s`, so the wrapper could
    # never expire: its SIGTERM and its `-k 5` escalation were dead code, and the
    # `returncode == 124` translation could only fire for a suite that exited 124 itself —
    # which it would then have misreported as a timeout.  The escalation that DOES work is
    # _kill_process_group: SIGTERM to the whole session, up to the grace period, then
    # SIGKILL, which is the same graceful-then-hard sequence the wrapper was there to give
    # bats (it gets its grace period to run the EXIT trap and clean up its run directory).
    # With no wrapper, 124 can only mean bats or a case exited 124, so it is reported as
    # that process's own status — never rewritten as a timeout.
    with (
        tempfile.NamedTemporaryFile(mode="w+", suffix=".bats-stdout", delete=False) as tf_out,
        tempfile.NamedTemporaryFile(mode="w+", suffix=".bats-stderr", delete=False) as tf_err,
    ):
        stdout_path = tf_out.name
        stderr_path = tf_err.name

        try:
            with subprocess.Popen(
                cmd,
                cwd=REPO_ROOT,
                stdout=tf_out,
                stderr=tf_err,
                text=True,
                env=env,
                start_new_session=True,
            ) as proc:
                try:
                    proc.wait(timeout=timeout_s)
                except subprocess.TimeoutExpired:
                    _kill_process_group(proc.pid)
                    stdout_data, stderr_data = _read_temp_files(tf_out, tf_err)
                    raise subprocess.TimeoutExpired(cmd=cmd, timeout=timeout_s, output=stdout_data, stderr=stderr_data)
            stdout_data, stderr_data = _read_temp_files(tf_out, tf_err)
        finally:
            for p in (stdout_path, stderr_path):
                try:
                    os.unlink(p)
                except OSError:
                    pass

    return subprocess.CompletedProcess(cmd, proc.returncode, stdout_data, stderr_data)


# TAP line shapes bats 1.11.1 emits under `--timing`, taken from real output:
#   ok 1 quick in 19ms
#   not ok 2 slow in 2033ms # timeout after 2s     <- BATS_TEST_TIMEOUT
#   ok 3 skipped in 9ms # skip not today
_TAP_LINE_RE = re.compile(r"^(ok|not ok)\s+\d+\s+(.*)$")
_TAP_TIMING_RE = re.compile(r"\s+in\s+(\d+(?:\.\d+)?)(ms|s|sec)$")
# Trailing markers bats appends after the name (and after the timing suffix).
_TAP_MARKERS = (" # skip", " # timeout after")


def _parse_bats_tap(stdout: str) -> dict[str, dict[str, Any]]:
    """Parse BATS TAP output into a per-test results dict.

    Handles "ok N test_name in Xms" / "not ok N test_name in Xms" lines,
    "# skip (reason)" markers (before or after the name), the
    "# timeout after Ns" marker BATS_TEST_TIMEOUT adds to a case that overran, and
    "# ..." diagnostic lines that follow a failed test.

    Each result also carries ``seconds`` — the "in Xms" suffix, in seconds — when
    bats reported one, so a caller can attribute a case's OWN runtime instead of
    the wall clock of whatever invocation produced it.  That matters for a
    whole-file run, whose wall clock belongs to every case in the file.

    The timing suffix sits BEFORE the trailing marker, verified against bats
    1.11.1 output: ``ok 3 skipped in 9ms # skip not today`` and
    ``not ok 2 slow in 2033ms # timeout after 2s``.  The name is therefore taken
    as everything up to the first marker, with the timing stripped from its tail —
    a pattern anchored to the end of the line instead keeps the timing glued to
    the name, which is how a skipped case came back as "skipped in 9ms" and was
    then reported to the caller as "not found in output".
    """
    diagnostic_re = re.compile(r"^#\s+(.*)")
    results: dict[str, dict[str, Any]] = {}
    current_test: str | None = None
    diagnostics: dict[str, list[str]] = {}
    for line in stdout.splitlines():
        m = _TAP_LINE_RE.match(line)
        if m:
            status = m.group(1)
            raw_name = m.group(2)
            if status is None or raw_name is None:
                # _TAP_LINE_RE captures both groups, so this cannot happen; fail
                # loudly rather than index `results` with a None name if the
                # pattern is ever edited to make a group optional.
                raise ValueError(f"TAP line matched without its captures: {line!r}")
            seconds: float | None = None
            marker_at = -1
            for marker in _TAP_MARKERS:
                found = raw_name.find(marker)
                if found >= 0 and (marker_at < 0 or found < marker_at):
                    marker_at = found
            if marker_at >= 0:
                raw_name = raw_name[:marker_at]
            elif raw_name.startswith("# skip"):
                close_paren = raw_name.find(") ", 7)
                raw_name = raw_name[close_paren + 2 :] if close_paren >= 0 else ""
            timing = _TAP_TIMING_RE.search(raw_name)
            if timing:
                value = float(timing.group(1))
                seconds = value / 1000 if timing.group(2) == "ms" else value
                raw_name = raw_name[: timing.start()]
            current_test = raw_name
            results[raw_name] = {
                "passed": status == "ok",
                "output": line,
                "seconds": seconds,
            }
        elif current_test is not None:
            dm = diagnostic_re.match(line)
            if dm:
                diagnostics.setdefault(current_test, []).append(dm.group(1))

    # Append diagnostics to the output of failed tests
    for tname, diags in diagnostics.items():
        if tname in results and not results[tname]["passed"]:
            results[tname]["output"] += "\n" + "\n".join(diags)

    return results


def _run_and_cache_bats(
    bats_file: Path,
    per_test_timeout_s: int,
    file_timeout_s: int,
    test_name: str | None = None,
    run_whole_file: bool = False,
    filter_name: str | None = None,
) -> dict[str, dict[str, Any]]:
    """Run a BATS file and return a per-test results dict (cached by file stem).

    Two execution modes, chosen by the caller's selection:

    * *run_whole_file* — one ``bats`` process runs every case in the file.  Each
      invocation pays a large fixed cost (bats startup plus the file's
      ``setup_file``), measured at ~8.8 s per spawn for tests/tactical-console.bats:
      eight of its cases cost 69.0 s as eight filtered invocations and 7.5 s as one
      whole-file invocation.  A one-process-per-case run therefore spends nearly all
      of its time re-paying that cost — which is what made a full pytest run take
      over an hour.  ``BATS_TEST_TIMEOUT`` still bounds each case individually, so a
      hung case fails alone and the rest of the file still reports.
    * *filtered* (``--filter``) — exactly one case, used when the session did NOT
      select the whole file (a single VS Code launch, ``-k``, ``--deselect``):
      running 387 cases because two were asked for would be slower, not faster.
      The result is cached by file stem so follow-up tests sharing the cache
      benefit, and a cache hit that lacks the requested test is treated as a miss,
      so an individual VS Code launch never falls back to the full suite.
    """
    stem = bats_file.stem
    if stem in _bats_results_cache and test_name in _bats_results_cache[stem]:
        return _bats_results_cache[stem]

    results: dict[str, dict[str, Any]] = {}
    if run_whole_file:
        try:
            result = _run_bats(bats_file, file_timeout_s, per_test_timeout_s=per_test_timeout_s)
        except subprocess.TimeoutExpired as exc:
            # Keep whatever the run managed to report: BATS_TEST_TIMEOUT marks the
            # cases that overran, and the process budget only proves the file as a
            # whole did not finish.  Blaming every case for it would hide which part
            # of the file was healthy.
            results = _parse_bats_tap(_timeout_output(exc))
            for name in _parse_bats_tests(bats_file):
                if name not in results:
                    results[name] = {
                        "passed": False,
                        "output": f"BATS file timed out ({file_timeout_s}s)",
                    }
            _bats_results_cache[stem] = results
            return results

        results = _parse_bats_tap(result.stdout)
        for name in _parse_bats_tests(bats_file):
            if name not in results:
                results[name] = {"passed": False, "output": f"BATS test '{name}' not found in output"}
        _bats_results_cache[stem] = results
        return results

    if test_name is None or filter_name is None:
        raise AssertionError(
            "a BATS run needs a test_name (the decoded key the case is looked up by), a "
            "filter_name (the raw declaration bats matches --filter against), or "
            "run_whole_file: falling through to a whole-file run here would silently run "
            "the entire suite for every case"
        )

    # bats matches --filter against the name AS THE FILE WRITES IT, while its TAP output
    # reports the name bash DECODED.  Verified on tests/unit/32-report-rows-safety.bats's
    # quoted case: re.escape(raw) matches it (1..1) and re.escape(decoded) matches nothing
    # (1..0), so filtering with the decoded form found no case and a single VS Code launch
    # of it reported "test not found".  The two forms are the same string everywhere else.
    filter_ = re.escape(filter_name)

    # A filtered run can occasionally come back with no TAP line for the
    # requested test (transient process/resource hiccup rather than a real
    # test failure, since a genuine failure still emits a "not ok" line).
    # Retry once before giving up so these flakes don't fail the build.
    for _attempt in range(2):
        try:
            # The PROCESS budget, not the case budget (measured 2026-11-18).  It was
            # `per_test_timeout_s`, so the OS timeout equalled the case's own allowance and
            # anything spent before the case began was charged to it.  Measured: the
            # escaped-quote case has a 120s budget and failed at 120s while the box was
            # busy, then passed in 15.9s alone; and two e2e cases with 300s budgets timed
            # out while a CI suite and a panel session held heavy-job, then passed in one
            # 725.71s run that had itself queued ~12 minutes.  `_run_bats` adds bats
            # startup plus the file's setup_file on top of the case, and a filtered launch
            # from the panel pays that every time, so the process needs its own headroom.
            # BATS_TEST_TIMEOUT still bounds the CASE exactly as before — this only stops
            # the wrapper's fixed cost from being charged against the case.
            _process_timeout_s = per_test_timeout_s + _FILTERED_PROCESS_OVERHEAD_S
            result = _run_bats(bats_file, _process_timeout_s, filter_pattern=filter_)
        except subprocess.TimeoutExpired:
            # Only the requested case is blamed: the other cases in the file were
            # never asked for, and recording them as failed would turn one hung
            # case into a file-wide failure that the cache then hands to every
            # later case.
            _bats_results_cache[stem] = {
                test_name: {
                    "passed": False,
                    "output": f"BATS test timed out ({per_test_timeout_s}s)",
                }
            }
            return _bats_results_cache[stem]

        results = _parse_bats_tap(result.stdout)
        if test_name in results:
            break

    _bats_results_cache[stem] = results
    return results


def _timeout_output(exc: subprocess.TimeoutExpired) -> str:
    """The stdout captured before a timed-out BATS run was killed."""
    raw = exc.output
    if raw is None:
        return ""
    return raw.decode() if isinstance(raw, bytes) else raw


# ── Generate one pytest test per individual BATS @test block ──────────────

# (stem, test_name, raw_name, suite_marker, per_test_s, file_s)
_INDIVIDUAL_TESTS: list[tuple[str, str, str, pytest.MarkDecorator, int, int]] = []
# stem -> file, resolved in ONE pass.  `_make_test` used to search with a recursive
# glob per test (654 of them); `**/` walks the whole repo, so the search was already
# wasteful and making it deterministic with sorted() turned that into 654 full-tree
# walks — collection appeared to hang.  Every BATS file comes from the suite table,
# and a stem claimed by two rows is an error there, so one indexed pass is exact.
_BATS_BY_STEM: dict[str, Path] = {}
# stem -> number of @test cases, so a caller asked for every case can be answered
# without re-reading the file per test.
_CASE_COUNT_BY_STEM: dict[str, int] = {}

for _suite, _p in _bats_suites.suite_files(_BATS_SUITES):
    _stem = _p.stem
    _BATS_BY_STEM.setdefault(_stem, _p)
    _case_names = _parse_bats_tests(_p)
    # The id's digest is taken over the RAW declaration, not the decoded name, so a
    # future escaping fix cannot churn editor caches (see _parse_bats_tests).
    _raw_names = _parse_bats_tests(_p, raw=True)
    _CASE_COUNT_BY_STEM.setdefault(_stem, len(_case_names))
    _marker = getattr(pytest.mark, _suite.marker)
    for _tname, _raw in zip(_case_names, _raw_names, strict=True):
        _INDIVIDUAL_TESTS.append((_stem, _tname, _raw, _marker, _suite.per_case_timeout_s, _suite.file_timeout_s))


def _session_selected_every_case(request: pytest.FixtureRequest, bats_file: Path) -> bool:
    """True when this session selected every @test case in *bats_file*.

    Selecting all of them is the normal full-suite run, and then one whole-file
    BATS invocation does exactly the work the per-case invocations would do, minus
    one fixed cost per case.  A partial selection (`-k`, `--deselect`, `--last-failed`,
    or a single VS Code test launch) keeps the filtered path — running 387 cases
    because two were asked for would be slower, not faster.

    A one-case file is always filtered: the whole-file run would do the same work,
    so there is no reason to give up the "one launch runs one case" property.
    """
    total = _CASE_COUNT_BY_STEM.get(bats_file.stem, 0)
    if total < 2:
        return False
    selected = 0
    for item in request.session.items:
        if getattr(getattr(item, "function", None), "_bats_file", None) == bats_file:
            selected += 1
            if selected >= total:
                # Can't exceed total (ids are unique per case), so stop early: this
                # runs once per case, against a session of over a thousand items.
                return True
    return False


def _make_test(
    stem: str,
    test_name: str,
    raw_name: str,
    marker: pytest.MarkDecorator,
    per_test_timeout_s: int,
    file_timeout_s: int,
):
    """Generate a pytest test function for a single BATS test case."""
    bats_file = _BATS_BY_STEM[stem]

    def _test(request: pytest.FixtureRequest):
        if BATS_EXECUTABLE is None:
            pytest.skip("bats executable not found")
        results = _run_and_cache_bats(
            bats_file,
            per_test_timeout_s,
            file_timeout_s,
            test_name=test_name,
            run_whole_file=_session_selected_every_case(request, bats_file),
            filter_name=raw_name,
        )
        r = results.get(test_name, {"passed": False, "output": "test not found"})
        # conftest's duration tracker reads this: when the file ran as one process
        # this item's wall clock is the whole file, so the case's own TAP time is
        # the honest measurement (and for a cache hit it is the only one there is).
        setattr(request.node, "_bats_case_seconds", r.get("seconds"))
        if not r["passed"]:
            # Show the failing line + surrounding context
            bats_tests = _parse_bats_tests(bats_file)
            try:
                idx = bats_tests.index(test_name)
            except ValueError:
                idx = -1
            prefix = f"FAILED: {stem} / {test_name}\n"
            if idx >= 0:
                prefix += f"  (test #{idx + 1} of {len(bats_tests)} in {stem}.bats)\n"
            pytest.fail(prefix + r["output"])

    # Sanitize: VS Code's vscode_pytest plugin chokes on test IDs with
    # spaces, colons, slashes, asterisks, or other special characters.
    safe_stem = re.sub(r"[^a-zA-Z0-9_]", "_", stem)
    safe_name = re.sub(r"[^a-zA-Z0-9_]", "_", test_name)
    safe_name = re.sub(r"_+", "_", safe_name).strip("_") or "unnamed"

    # Long names are truncated for readability, but the truncation must NOT be the
    # only thing distinguishing two tests.  It used to be: the name was cut at 60
    # characters and a collision was broken by an appended counter, which depends on
    # DEFINITION ORDER.  Two consequences, both real:
    #   * inserting a test whose truncated name shared a prefix renumbered unrelated
    #     tests, so a saved node id could silently point at a DIFFERENT test
    #     (12-gpu-exclusivity has such a pair today);
    #   * any rename changed the id, so an editor's cached node id went stale — on
    #     2026-09-15 VS Code asked for `..._is_no`, a 60-character cut of a name that
    #     no longer existed, and its test runner errored out.
    # A digest of the FULL name makes every id depend only on the file stem and the
    # test's own name: unique, order-independent, and still readable.  It is taken over
    # the RAW declaration (raw_name) so that correcting how a name is ESCAPED - which
    # changes nothing about the case - cannot move the id, because editors cache it.
    if len(safe_name) > 60:
        _digest = hashlib.sha1(raw_name.encode("utf-8")).hexdigest()[:8]
        safe_name = f"{safe_name[:60]}_{_digest}"

    _final = f"test_{safe_stem}_{safe_name}"

    # Expose BATS file and the file-level budget for conftest's lock fixture: a
    # whole-file run holds the per-file lock for the whole file, so the wait for
    # that lock has to cover it.
    setattr(_test, "_bats_file", bats_file)
    setattr(_test, "_bats_timeout", file_timeout_s)

    # Apply markers via decoration so pytest -m filtering works.  The suite marker is
    # the one its own table row names, never a lookup by timeout: two rows may share a
    # timeout, and matching on that picked a marker by table position rather than by
    # what the table said.
    _test = pytest.mark.bats(_test)
    _test = marker(_test)
    if per_test_timeout_s >= 600:
        _test = pytest.mark.slow(_test)

    # pytest.ini's --timeout is a per-item backstop.  In whole-file mode the first
    # case of a file carries that file's entire run, which for
    # tests/tactical-console.bats exceeds the 1000 s default — and pytest-timeout's
    # thread method kills the whole session, so the default would abort the run
    # rather than report a result.  The real per-case bound is BATS_TEST_TIMEOUT
    # (and _run_bats' own process timeout); this only has to be looser than the
    # file budget so it never fires first.
    _test = pytest.mark.timeout(file_timeout_s + 60)(_test)
    _test.__name__ = _final
    _test.__qualname__ = _final
    return _test


for _stem, _tname, _raw, _marker, _per_test_s, _file_s in _INDIVIDUAL_TESTS:
    _fn = _make_test(_stem, _tname, _raw, _marker, _per_test_s, _file_s)
    if _fn.__name__ in globals():
        # Ids are unique by construction (unique file stems + a digest of the full
        # name), so this can only fire if two @test blocks in one file share a name —
        # where a silent overwrite would drop one of them from the suite entirely.
        raise RuntimeError(
            f"duplicate generated test id {_fn.__name__!r}: two @test blocks in one "
            f"file share a name. Give them distinct names — the id is derived from "
            f"stem + name, so a duplicate collides and would silently overwrite."
        )
    globals()[_fn.__name__] = _fn


# ── The generated ids are an interface: keep them unique and order-independent ──
# VS Code's test explorer, `pytest <node-id>`, and every saved "run this test"
# action key off these strings.  They were derived from a 60-character cut plus a
# position-dependent counter, which is what broke on 2026-09-15.


def _generated_tests() -> dict[str, Any]:
    """The bridge's generated per-BATS-case tests (identified by their attributes)."""
    return {
        name: obj
        for name, obj in globals().items()
        if name.startswith("test_") and callable(obj) and hasattr(obj, "_bats_file")
    }


def test_bridge_generates_one_distinct_test_per_bats_case() -> None:
    """Every @test block gets its own id — no silent overwrite."""
    generated = _generated_tests()
    assert len(generated) == len(_INDIVIDUAL_TESTS), (
        f"{len(_INDIVIDUAL_TESTS)} BATS cases but {len(generated)} generated tests: "
        f"ids collided and one test overwrote another"
    )


def test_resolve_bats_skips_broken_wrapper_missing_libexec(tmp_path, monkeypatch) -> None:
    """A half-installed ~/.local/bin/bats wrapper whose ../libexec/bats-core/bats is missing must be rejected."""
    broken_bin = tmp_path / "bin"
    broken_bin.mkdir(parents=True)
    wrapper = broken_bin / "bats"
    wrapper.write_text(
        '#!/usr/bin/env bash\nexec "$BATS_ROOT/libexec/bats-core/bats" "$@"\n',
        encoding="utf-8",
    )
    wrapper.chmod(0o755)
    assert _bats_suites._is_usable_bats(wrapper) is False

    libexec = tmp_path / "libexec" / "bats-core"
    libexec.mkdir(parents=True)
    real_core = libexec / "bats"
    real_core.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
    real_core.chmod(0o755)
    assert _bats_suites._is_usable_bats(wrapper) is True


def test_bridge_parse_matches_bats_count() -> None:
    """The parser's case count must equal `bats --count` for every suite.

    This is the oracle for the whole class: the bridge decides what to generate from
    its OWN regex, so a parser that invents a case produces a pytest test for a BATS
    case that does not exist, and running it fails "test not found" (the real
    2026-09-17 failure: tactical-console-fast parsed 64 cases against bats' 62 —
    a comment about `@test "name" {` and a printf string `@test "unterminated" {`
    were both counted as declarations).  Comparing against the runner makes any such
    parse drift a test failure instead of a phantom test.
    """
    if BATS_EXECUTABLE is None:
        pytest.skip("bats executable not found")
    checked = 0
    for _suite, bats_file in _bats_suites.suite_files(_BATS_SUITES):
        real = int(
            subprocess.run(
                [BATS_EXECUTABLE, "--count", str(bats_file)],
                cwd=REPO_ROOT,
                capture_output=True,
                text=True,
                check=True,
            ).stdout.strip()
        )
        parsed = len(_parse_bats_tests(bats_file))
        assert parsed == real, (
            f"{bats_file.relative_to(REPO_ROOT)}: parsed {parsed} @test cases but "
            f"bats --count says {real} — the parser is matching text that is not a "
            f"declaration (comment, string, or heredoc)"
        )
        checked += 1
    assert checked, "expected at least one BATS suite to compare against"


def test_bridge_parse_names_cases_despite_trailing_markers() -> None:
    """A case is keyed by its NAME, not by the text bats glues onto the line.

    bats 1.11.1 with ``--timing`` emits the timing BEFORE the trailing marker —
    ``ok 3 skipped in 9ms # skip not today`` and, under BATS_TEST_TIMEOUT,
    ``not ok 2 slow in 2033ms # timeout after 2s``.  A pattern anchored at the line
    end cannot match the timing there, so the name came back as
    ``skipped in 9ms``: the caller's lookup missed and the case was reported as
    "not found in output" instead of with its real result.  The per-case ``seconds``
    is what a whole-file run needs to attribute a case's own runtime, and is
    captured here too.
    """
    tap = "\n".join(
        [
            "1..4",
            "ok 1 quick in 19ms",
            "not ok 2 slow in 2033ms # timeout after 2s",
            "# (in test file probe.bats, line 8)",
            "#   `sleep 30' failed due to timeout",
            "ok 3 skipped in 9ms # skip not today",
            "not ok 4 fails in 6ms",
            "#   `false' failed",
        ]
    )
    results = _parse_bats_tap(tap)

    assert set(results) == {"quick", "slow", "skipped", "fails"}
    assert results["quick"]["passed"] is True
    assert results["slow"]["passed"] is False
    assert results["skipped"]["passed"] is True
    assert results["fails"]["passed"] is False
    # Supplied by the run's "in Xms" suffix, in seconds.
    assert results["quick"]["seconds"] == 0.019
    assert results["slow"]["seconds"] == 2.033
    # The diagnostics after a failure stay attached to that failure.
    assert "failed due to timeout" in results["slow"]["output"]
    assert "`false' failed" in results["fails"]["output"]


def _tests_conftest():
    """This directory's conftest module, however the runner registered it."""
    for name, module in sys.modules.items():
        if name == "conftest" or name.endswith(".conftest"):
            path = getattr(module, "__file__", None)
            if path and Path(path).parent == Path(__file__).parent:
                return module
    raise AssertionError("tests/conftest.py is not in sys.modules — the duration tracker is untested")


def test_a_bridged_cases_duration_is_judged_by_its_tap_time_not_the_files_run(monkeypatch) -> None:
    """A case is judged against its own measurement, or every file's first case lies.

    A whole-file BATS run attributes the whole file's cost to its first case —
    measured 2026-11-19: 12.2 s, then 13.3 s on a re-run of the same unchanged case —
    while the recorder stored that case's own TAP seconds (~0.25 s).  Judging the wall
    clock against that history reported a 66x regression for a case that had not
    changed, on the first case of every bridged file.

    The criterion: the figure recorded and the figure judged are the same
    measurement, so a case whose own TAP time matches its baseline never warns.  The
    control keeps the check honest — with no reported figure the wall clock IS the
    measurement, and a 48x overrun must still warn.
    """
    conftest = _tests_conftest()

    class _Item:
        nodeid = "tests/test_bats_bridge.py::test_case"
        name = "test_case"
        # Declared so mypy can see the attribute the bridge sets on real items.
        _bats_case_seconds: float | None = None

    bridged = _Item()
    bridged._bats_case_seconds = 0.246
    key = conftest._duration_key(bridged)
    monkeypatch.setattr(conftest, "_DURATIONS", {})
    monkeypatch.setattr(conftest, "_load_durations", lambda: {key: [0.25, 0.25, 0.25, 0.25]})

    assert conftest._record_duration(bridged, 12.2) is None
    assert conftest._DURATIONS[key] == [0.246]

    unbridged = _Item()
    unbridged_key = conftest._duration_key(unbridged)
    monkeypatch.setattr(conftest, "_load_durations", lambda: {unbridged_key: [0.25, 0.25, 0.25, 0.25]})
    warning = conftest._record_duration(unbridged, 12.2)
    assert warning is not None
    assert "12.2s" in warning

    # And a ratio under the floor is noise, not a regression: 4ms to 9ms is "2.2x".
    # The criterion is tools/run-tests.sh's own anomaly rule — a ratio AND a 0.5s floor.
    noisy = _Item()
    noisy_key = conftest._duration_key(noisy)
    monkeypatch.setattr(conftest, "_load_durations", lambda: {noisy_key: [0.004] * 4})
    assert conftest._record_duration(noisy, 0.009) is None


def test_a_nonzero_suite_exit_is_returned_not_raised_as_a_timeout(tmp_path: Path, monkeypatch) -> None:
    """Only OUR bound makes a timeout; a suite's own 124 is its status.

    `_run_bats` used to wrap the command in `timeout -k 5 (timeout_s + 15)` and wait only
    `timeout_s`, so the wrapper never fired and `returncode == 124` could only come from
    bats itself — which was then rewritten as a TimeoutExpired and reported as a hung file.
    The bound is now the Python wait alone, so a 124 is returned with whatever TAP the run
    produced.  A stub runner is used because a real suite cannot be made to exit 124
    honestly: bats converts a case's own `exit 124` into a normal failure report.

    Fails on the wrapped code, where this raises TimeoutExpired for a run that finished.
    """
    stub = tmp_path / "bats"
    stub.write_text(
        "#!/usr/bin/env bash\nprintf '1..1\\nok 1 a case in 1ms\\n'\nexit 124\n",
        encoding="utf-8",
    )
    stub.chmod(0o755)
    probe = tmp_path / "probe.bats"
    probe.write_text('@test "a case" {\n    true\n}\n', encoding="utf-8")

    monkeypatch.setattr("test_bats_bridge.BATS_EXECUTABLE", str(stub))
    result = _run_bats(probe, 60)

    assert result.returncode == 124
    assert "ok 1 a case" in result.stdout


def test_bridge_parse_decodes_a_quoted_name_the_way_bats_reports_it(tmp_path) -> None:
    """An escaped quote in a name must still match bats' own TAP line.

    This reached a full pytest run: the parser returned the SOURCE text
    (``... not \\"no ghost units\\"``) while bats printed the DECODED name, so the only
    case in tests/unit/32-report-rows-safety.bats that quotes anything came back as
    "not found in output".  The assertion is an ORACLE against a real bats run of a
    probe file rather than a restatement of the decode, so it fails on any future
    divergence between what the parser reads and what bats reports.
    """
    if BATS_EXECUTABLE is None:
        pytest.skip("bats executable not found")
    probe = tmp_path / "quoted-name.bats"
    probe.write_text(
        '#!/usr/bin/env bats\n@test "cl report: not \\"no ghost units\\"" {\n    true\n}\n',
        encoding="utf-8",
    )
    parsed = _parse_bats_tests(probe)
    assert parsed == ['cl report: not "no ghost units"']
    # The RAW form is what the generated id's digest is taken over, so correcting an
    # escape cannot move an id an editor is holding.
    assert _parse_bats_tests(probe, raw=True) == ['cl report: not \\"no ghost units\\"']

    result = subprocess.run(
        [BATS_EXECUTABLE, "--tap", "--timing", str(probe)],
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 0
    assert set(parsed) == set(_parse_bats_tap(result.stdout))


def test_filtered_run_matches_a_case_whose_name_carries_an_escaped_quote() -> None:
    """The filtered path must filter with the RAW declaration and look up the DECODED name.

    bats matches ``--filter`` against the name AS THE FILE WRITES IT, while its TAP output
    reports the name bash DECODED.  Filtering with the decoded form therefore matched nothing
    at all, and a single VS Code launch of this case reported "test not found" instead of its
    result.  This runs the REAL filtered path, so it fails on the pre-fix code rather than
    restating the fix.
    """
    if BATS_EXECUTABLE is None:
        pytest.skip("bats executable not found")
    bats_file = REPO_ROOT / "tests" / "unit" / "32-report-rows-safety.bats"
    pairs = [
        (name, raw, per_s, file_s)
        for stem, name, raw, _marker, per_s, file_s in _INDIVIDUAL_TESTS
        if stem == bats_file.stem and "\\" in raw
    ]
    assert pairs, "expected the quoted case to be in the generated table"
    decoded, raw, per_test_timeout_s, file_timeout_s = pairs[0]
    assert decoded != raw

    _bats_results_cache.pop(bats_file.stem, None)
    # The budgets come from the SUITE TABLE, never a literal (measured 2026-11-18).  This
    # call passed `120, 600` while tests/bats-suites.tsv declares `300 900` for
    # `tests/unit/*.bats`, so the case ran under a budget stricter than the one the repo
    # gives it and the panel failed at 120s on a busy box while the same case passes in
    # ~12s alone.  A hardcoded bound here also drifts silently if the table moves.
    results = _run_and_cache_bats(
        bats_file,
        per_test_timeout_s,
        file_timeout_s,
        test_name=decoded,
        run_whole_file=False,
        filter_name=raw,
    )
    assert results[decoded]["passed"] is True, results[decoded]["output"]


def test_kill_process_group_reaps_a_child_that_outlives_the_leader(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    """A timed-out run must leave NOTHING behind, not merely a dead leader.

    Catches: the SIGKILL never being sent because the group id was resolved from the
    leader inside the wait loop.  Measured 2026-11-04 — bats exits on SIGTERM, the next
    ``os.getpgid(pid)`` raises ProcessLookupError, the loop read that as "group gone" and
    returned, and the child below survived.  Those survivors are what re-created bats's
    run directory after its EXIT trap deleted it and failed every remaining case at
    ``source``.

    The observable is the GROUP: ``killpg(pgid, 0)`` succeeds while any member lives, so
    the case fails if a single child outlives the call.  The grace period is shortened
    through the module constant so a passing run costs ~0.5 s, not 5.
    """
    monkeypatch.setattr("test_bats_bridge._GROUP_STOP_GRACE_S", 0.5)
    proc = subprocess.Popen(
        ["bash", "-c", "trap 'exit 0' TERM; ( trap '' TERM; sleep 60 ) & wait"],
        start_new_session=True,
    )
    pgid = os.getpgid(proc.pid)
    try:
        _kill_process_group(proc.pid)
        proc.wait(timeout=10)
        deadline = time.monotonic() + 10
        while True:
            try:
                os.killpg(pgid, 0)
            except ProcessLookupError:
                return
            assert time.monotonic() < deadline, "a process outlived the group kill"
            time.sleep(0.1)
    finally:
        try:
            os.killpg(pgid, signal.SIGKILL)
        except (ProcessLookupError, OSError):
            pass
        proc.wait(timeout=10)


def test_bridge_long_name_ids_carry_a_digest_of_the_full_name() -> None:
    """A truncated id still depends on the WHOLE name, not on definition order.

    Two of these names share their first 60 characters, so a bare truncation makes
    the id ambiguous and the tie-break was previously "whichever is defined first".
    """
    generated = _generated_tests()
    checked = 0
    for stem, test_name, raw_name, _marker, _per_test_s, _file_s in _INDIVIDUAL_TESTS:
        safe_name = re.sub(r"_+", "_", re.sub(r"[^a-zA-Z0-9_]", "_", test_name)).strip("_")
        if len(safe_name) <= 60:
            continue
        digest = hashlib.sha1(raw_name.encode("utf-8")).hexdigest()[:8]
        expected = f"test_{re.sub(r'[^a-zA-Z0-9_]', '_', stem)}_{safe_name[:60]}_{digest}"
        assert expected in generated, f"missing generated id {expected!r} for {test_name!r}"
        checked += 1
    assert checked, "expected some BATS test names longer than 60 characters"


def test_bats_executable_is_resolved_by_absolute_path() -> None:
    """The bridge must not depend on the caller's PATH.

    Catches: a regression to ``BATS_EXECUTABLE = "bats"``, which failed every generated
    case in the VS Code extension host — its PATH omits ``~/.local/bin`` (measured
    2026-11-05), so the Testing panel showed 1759 reds under this file for a healthy
    bridge, reproduced outside VS Code with the same stripped PATH.  The observable is
    an absolute, executable path; WHICH path it is stays the resolver's business.
    """
    if BATS_EXECUTABLE is None:
        pytest.skip("bats executable not found")
    assert os.path.isabs(BATS_EXECUTABLE)
    assert os.access(BATS_EXECUTABLE, os.X_OK)


def test_filtered_run_gives_the_process_more_budget_than_the_case(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    """A filtered run's OS timeout must EXCEED the case's own allowance.

    Catches: the process budget being the case budget, which charges the wrapper's fixed
    cost (bats startup plus the file's setup_file) against the case.  Measured 2026-11-18:
    the escaped-quote case carries a 120s budget and failed at exactly 120s on a busy box
    while passing in 15.9s alone, and two e2e cases with 300s budgets timed out behind a
    CI suite and a panel session — then passed in a single 725.71s run that had itself
    queued roughly twelve minutes before the first case started.

    The expected relationship comes from the wrapper's own contract, not from the code
    under test: BATS_TEST_TIMEOUT is what bounds the CASE, so the process must be given
    strictly more or the two are the same quantity by construction.
    """
    bats_file = REPO_ROOT / "tests" / "unit" / "32-report-rows-safety.bats"
    seen: list[int] = []
    decoded = _parse_bats_tests(bats_file)[0]

    def _recording_run_bats(file: Path, timeout_s: int, **_: object) -> subprocess.CompletedProcess[str]:
        seen.append(timeout_s)
        return subprocess.CompletedProcess(args=[], returncode=0, stdout=f"1..1\nok 1 {decoded} in 1ms\n", stderr="")

    monkeypatch.setattr("test_bats_bridge._run_bats", _recording_run_bats)
    monkeypatch.setattr("test_bats_bridge.BATS_EXECUTABLE", "/bin/true")
    _bats_results_cache.pop(bats_file.stem, None)
    # A literal budget on purpose: this case asserts the RELATIONSHIP between the two
    # numbers, and a fixed input is what makes the arithmetic checkable.  The run it
    # describes is stubbed, so no suite is actually bounded by it.
    _run_and_cache_bats(bats_file, 120, 600, test_name=decoded, run_whole_file=False, filter_name=decoded)

    assert seen, "the filtered path never called _run_bats"
    assert seen[0] > 120, f"the process budget {seen[0]}s does not exceed the case budget 120s"


class _ConfigureStub:
    """The one attribute ``pytest_configure`` touches: the raw positional args.

    A declared attribute, not a ``type("_Config", (), {"args": ...})`` throwaway: an
    ad-hoc class carries no annotation, so a type checker cannot see ``.args`` and the
    tests read as errors in the editor even though they pass.  ``config.args`` is a plain
    list pytest hands over before collection, which is all the hook needs.
    """

    def __init__(self, args: list[str]) -> None:
        self.args = args


def test_a_renamed_bridged_id_is_dropped_and_NAMED_not_fatal() -> None:
    """An editor's cached id for a renamed case must not cost the whole run.

    Measured 2026-12-10: the VS Code Testing panel asked for 104 saved ids and one of them
    no longer existed, because that BATS case was RENAMED ("exclusive: a shared-memory box
    keeps the byte bound").  pytest answered the stale id with "ERROR: not found" and
    exit 4 **before running any of the other 103** — the panel showed "0 test(s)".

    What this case would catch: a configure hook that drops too much (the live id and the
    other modules' ids must survive), one that drops silently (the stale id must be NAMED,
    or a genuinely vanished case loses its coverage with no trace), and one that only
    looks right on the ids that happen to exist today — the stale id here is DERIVED from
    a live one, so it cannot go stale itself.
    """
    conftest = _tests_conftest()
    generated = sorted(_generated_tests())
    assert generated, "expected the bridge to generate at least one case"
    live = generated[0]
    stale = f"{live}_renamed"
    other = "tests/test_some_other_module.py::test_something"
    config = _ConfigureStub([f"tests/test_bats_bridge.py::{stale}", f"tests/test_bats_bridge.py::{live}", other])

    conftest.pytest_configure(config)

    assert config.args == [f"tests/test_bats_bridge.py::{live}", other], config.args


def test_a_dropped_bridged_id_is_printed_and_an_unreadable_bridge_drops_nothing(
    monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    """The drop is SAID; and when the bridge cannot be read, nothing is dropped.

    Two halves of one contract.  The stale id must be visible in the run's own output
    (otherwise a case that really disappeared is lost without a trace), and an
    unanswerable question must fall back to pytest's normal behaviour rather than
    guessing which ids are dead.
    """
    conftest = _tests_conftest()
    generated = sorted(_generated_tests())
    assert generated, "expected the bridge to generate at least one case"
    stale = f"{generated[0]}_renamed"

    config = _ConfigureStub([f"tests/test_bats_bridge.py::{stale}"])
    conftest.pytest_configure(config)
    assert config.args == [], config.args
    assert stale in capsys.readouterr().err, "a dropped id must be named in the output"

    monkeypatch.setattr(conftest, "_bridge_names", lambda: None)
    untouched = _ConfigureStub([f"tests/test_bats_bridge.py::{stale}"])
    conftest.pytest_configure(untouched)
    assert untouched.args == [f"tests/test_bats_bridge.py::{stale}"], untouched.args


def test_an_at_test_inside_a_heredoc_is_not_a_case(tmp_path: Path) -> None:
    """A heredoc body is fixture DATA: an `@test` line inside one must not become a pytest case.

    Measured 2026-12-12: tests/unit/108-stub-seams.bats writes `@test "example" {` into a sandbox file
    four times, and scanning those bodies produced four cases all named "example" — the generated ids
    collided and collection aborted for the whole suite. This fails if the extractor ever reads
    heredoc bodies again.
    """
    bats = tmp_path / "fixture.bats"
    bats.write_text(
        "#!/usr/bin/env bats\n"
        "\n"
        '@test "a real case" {\n'
        "    cat > \"$BATS_TEST_TMPDIR/x\" <<'EOS'\n"
        '@test "fixture only" {\n'
        "    run true\n"
        "}\n"
        "EOS\n"
        "    run true\n"
        "}\n"
        "\n"
        '@test "another real case" {\n'
        "    run true\n"
        "}\n",
        encoding="utf-8",
    )
    assert _parse_bats_tests(bats) == ["a real case", "another real case"]


def test_a_shift_or_a_quoted_awk_program_is_not_a_heredoc(tmp_path: Path) -> None:
    """A `<<` inside arithmetic, or inside a quoted string, carries no heredoc body.

    Measured 2026-12-12 over every suite: 518 real openers end their line and two are
    backgrounded (` &`), while the bare pattern also matched `(( x << n ))` and the quoted
    awk program `"/<<'PS1'/{f=1;...}"` in tests/unit/60-wsl-restart.bats.  A phantom opener
    never closes, so every @test below it vanishes from the generated suite: the count
    oracle reports it, but only after those cases are already gone.

    Fails if a shift, or a `<<` inside a quoted string, is read as an opener again — and
    fails the other way too, since the fixture's last case is behind a REAL opener whose
    body must still be blanked.
    """
    bats = tmp_path / "fixture.bats"
    bats.write_text(
        "#!/usr/bin/env bats\n"
        "\n"
        '@test "after a shift" {\n'
        "    local x=1 n=3\n"
        "    (( x = x << n ))\n"
        "    run true\n"
        "}\n"
        "\n"
        '@test "after a quoted awk program" {\n'
        "    awk \"/<<'PS1'/{f=1;next} /^PS1$/{f=0} f\" /dev/null\n"
        "    run true\n"
        "}\n"
        "\n"
        '@test "after a real opener" {\n'
        "    cat <<'EOS'\n"
        "body\n"
        "EOS\n"
        "}\n",
        encoding="utf-8",
    )
    assert _parse_bats_tests(bats) == ["after a shift", "after a quoted awk program", "after a real opener"]


def test_neither_a_commented_opener_nor_a_herestring_hides_real_cases(tmp_path: Path) -> None:
    """Two ways a NON-heredoc opened a phantom heredoc and blanked real declarations.

    Measured 2026-12-12, both caught by test_bridge_parse_matches_bats_count and by nothing
    else, so the parser's own cases must pin them:

    * tests/unit/08-autotune-workload.bats:1936 documents a probe as "between
      `parsed=$(...<< 'PYEOF'` and its PYEOF" — the opener inside that COMMENT was taken as
      real, never closed, and seven @test declarations below it vanished (74 vs bats' 81).
    * tests/unit/14-registry-identity.bats prints `__model_archive 4 <<< "y"` — a HERESTRING,
      whose `<<<` the old `<<-?` pattern matched, tagging a heredoc `y` that never closed and
      blanking nine declarations (33 vs 42).

    Fails if the stripper reads a comment as an opener, or a herestring as a heredoc.
    """
    bats = tmp_path / "fixture.bats"
    bats.write_text(
        "#!/usr/bin/env bats\n"
        "\n"
        "# the probe runs between `parsed=$(...<< 'PYEOF'` and its PYEOF\n"
        '@test "after a commented opener" {\n'
        '    __model_archive 4 <<< "y"\n'
        "    run true\n"
        "}\n"
        "\n"
        '@test "after a herestring" {\n'
        "    run true\n"
        "}\n",
        encoding="utf-8",
    )
    assert _parse_bats_tests(bats) == ["after a commented opener", "after a herestring"]

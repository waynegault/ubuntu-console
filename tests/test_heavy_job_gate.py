"""The pytest runner QUEUES behind the box's heavy-job lock instead of starving.

Criteria this suite is written against, both external to this module:

* ``bin/heavy-job``'s own header: at most ONE saturating job runs at a time, and it
  names pytest among them.  Its ``--timeout`` contract is "give up rather than queue
  forever (exit 3)".
* Wayne's ruling of 2026-11-04: a test-panel (VS Code) run must WAIT behind an
  autotune instead of competing with it.  Measured the same day: load average 181,
  every bridged suite 8-15x slower, suites reported failed that pass in isolation.

Each case names the concrete wrong outcome it detects.  The lock is the real one —
these spawn ``bin/heavy-job`` and read its ``--status`` — so an implementation that
locked a private path, or leaked the lock after the session, fails here.
"""

from __future__ import annotations

import os
import subprocess
import time
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from pathlib import Path
from types import SimpleNamespace
from typing import Any

import pytest

import conftest
from _test_harness import pytest_interpreter

REPO_ROOT = Path(__file__).resolve().parents[1]
HEAVY_JOB = REPO_ROOT / "bin" / "heavy-job"


class _StubConfig:
    """Stand-in for pytest.Config: only add_cleanup() is used by the gate."""

    def __init__(self) -> None:
        self.cleanups: list[Callable[[], None]] = []

    def add_cleanup(self, func: Callable[[], None]) -> None:
        self.cleanups.append(func)


class _StubItem:
    """Stand-in for a collected item: only iter_markers() is used by the gate."""

    def __init__(self, *markers: str) -> None:
        self._markers = markers

    def iter_markers(self) -> list[Any]:
        return [SimpleNamespace(name=name) for name in self._markers]


def _heavy_env(lock_path: Path) -> dict[str, str]:
    """Environment for the real binary: our temp lock, and NOT inside a session."""
    env = {**os.environ, "HEAVY_JOB_LOCK": str(lock_path)}
    env.pop("HEAVY_JOB_HELD", None)
    return env


def _status(lock_path: Path) -> str:
    result = subprocess.run(
        [str(HEAVY_JOB), "--status"],
        env=_heavy_env(lock_path),
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
    )
    return result.stdout.strip()


@contextmanager
def _held_by_heavy_job(lock_path: Path) -> Iterator[None]:
    """Hold the lock with the real binary until ``--status`` demonstrably says BUSY."""
    env = _heavy_env(lock_path)
    proc = subprocess.Popen(
        [str(HEAVY_JOB), "sleep", "30"],
        env=env,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    try:
        deadline = time.monotonic() + 20
        while time.monotonic() < deadline:
            if "BUSY" in _status(lock_path):
                break
            time.sleep(0.05)
        else:
            raise AssertionError(
                f"bin/heavy-job never reported {lock_path} as BUSY — the premise of this case could not be established"
            )
        yield
    finally:
        proc.terminate()
        proc.wait(timeout=20)


@pytest.fixture(autouse=True)
def _isolate_gate(monkeypatch: pytest.MonkeyPatch) -> None:
    """Reset the module's session state and the variables the gate reads."""
    monkeypatch.setattr(conftest, "_HEAVY_JOB_FD", None)
    monkeypatch.delenv("HEAVY_JOB_HELD", raising=False)
    monkeypatch.delenv("TAC_HEAVY_JOB_WAIT_S", raising=False)


def test_a_saturating_session_queues_instead_of_starting_beside_a_heavy_job(
    tmp_path: Path,
) -> None:
    """Catches a run that starts beside an autotune: it must wait, and say who holds the box.

    Wrong outcome detected: acquire_heavy_job_lock() returns a descriptor while
    bin/heavy-job holds the same file — which is what the pre-fix runner did.
    """
    lock_path = tmp_path / "heavy-job.lock"
    with _held_by_heavy_job(lock_path):
        with pytest.raises(conftest.HeavyJobBusy) as excinfo:
            conftest.acquire_heavy_job_lock(lock_path, wait_s=1, owner="test")

    message = str(excinfo.value)
    assert "still held after 1s" in message
    # The holder is read from bin/heavy-job's own advisory record, so this also proves
    # we contend on ITS file and not on a look-alike.
    assert "pid=" in message


def test_the_gate_takes_the_lock_heavy_job_reports_and_releases_it(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Catches taking a lock nobody honours, and leaking it past the session.

    Wrong outcome detected: `bin/heavy-job --status` reads free while a gated pytest
    session runs (so a heavy job would start beside it), or still BUSY after the
    session's cleanup ran (so the next heavy job never gets the box).
    """
    lock_path = tmp_path / "heavy-job.lock"
    monkeypatch.setenv("HEAVY_JOB_LOCK", str(lock_path))

    config = _StubConfig()
    conftest.ensure_heavy_job_session(config, [_StubItem("bats_unit")])

    busy = _status(lock_path)
    assert "BUSY" in busy, f"the session should hold the box, but --status said: {busy}"
    assert "cmd=pytest" in busy, f"the holder should be named as pytest, got: {busy}"

    assert config.cleanups, "the session must register a cleanup to release the lock"
    for cleanup in config.cleanups:
        cleanup()

    assert _status(lock_path).startswith("heavy-job: free")


def test_inside_a_heavy_session_the_gate_does_not_queue(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    """Catches the deadlock: a nested run must pass through, never re-take the lock.

    Wrong outcome detected: tools/run-tests.sh (which holds the lock and exports
    HEAVY_JOB_HELD) starting pytest that blocks on the lock its own parent holds —
    the whole flow then hangs until a timeout kills it.
    """
    lock_path = tmp_path / "heavy-job.lock"
    monkeypatch.setenv("HEAVY_JOB_LOCK", str(lock_path))
    monkeypatch.setenv("HEAVY_JOB_HELD", "1")
    monkeypatch.setenv("TAC_HEAVY_JOB_WAIT_S", "1")

    config = _StubConfig()
    with _held_by_heavy_job(lock_path):
        conftest.ensure_heavy_job_session(config, [_StubItem("bats_unit")])

    assert conftest._HEAVY_JOB_FD is None, "a nested session must not take the lock"
    assert config.cleanups == [], "a pass-through registers nothing to release"


def test_a_python_only_selection_does_not_queue(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    """Catches making every pure-Python run wait behind an autotune.

    Wrong outcome detected: a one-test Python run (no BATS marker) blocking for the
    full wait budget while the box is busy — pure-Python tests are not saturating.
    """
    lock_path = tmp_path / "heavy-job.lock"
    monkeypatch.setenv("HEAVY_JOB_LOCK", str(lock_path))
    monkeypatch.setenv("TAC_HEAVY_JOB_WAIT_S", "1")

    config = _StubConfig()
    with _held_by_heavy_job(lock_path):
        conftest.ensure_heavy_job_session(config, [_StubItem()])

    assert conftest._HEAVY_JOB_FD is None
    assert config.cleanups == []


def test_a_queued_run_says_so_instead_of_costing_silence(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    """Catches the measured 2026-11-04 shape: a panel run that queues INVISIBLY.

    A panel run queued behind tools/run-tests.sh and executed no test for six minutes
    with nothing in its output; the run read as hung, and the operator's report was
    "so many tests are not running".  Wrong outcome detected: the wait begins and
    nothing names the holder, or the wait is not bounded.
    """
    lock_path = tmp_path / "heavy-job.lock"
    monkeypatch.setenv("HEAVY_JOB_LOCK", str(lock_path))
    monkeypatch.setenv("TAC_HEAVY_JOB_WAIT_S", "1")
    monkeypatch.setenv("TEST_RUN_PIPE", "/run/user/1000/python-test-results-test")

    config = _StubConfig()
    with _held_by_heavy_job(lock_path):
        with pytest.raises(Exception) as excinfo:
            conftest.ensure_heavy_job_session(config, [_StubItem("bats_unit")])

    err = capsys.readouterr().err
    assert "VS Code panel queued behind" in err, err
    assert "pid=" in err, f"the holder must be NAMED, got: {err!r}"
    # Bounded: the failure names the budget rather than hanging out the hour.
    assert "still held after 1s" in str(excinfo.value)


def test_the_queue_bound_is_an_hour_for_every_runner_including_the_panel(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    """The panel WAITS like a terminal run; it is never turned into a zero.

    This case pinned the opposite from 2026-12-07 — a two-minute panel leash that
    exited 3 without running a test — after Wayne measured a silent hour-long panel
    queue behind a live `model bench`.  He overruled it on 2026-12-21 ("dont allow
    tests to skip"): a named selection that executes nothing is a skip, and the
    queue line now names the runner and the holder, so the wait is not silent.
    What must NOT change is the other half: the panel still never competes with the
    heavy job, it only waits for it, bounded.
    """
    monkeypatch.delenv("TAC_HEAVY_JOB_WAIT_S", raising=False)
    monkeypatch.delenv("TAC_HEAVY_JOB_WAIT_S_PANEL", raising=False)
    monkeypatch.delenv("TEST_RUN_PIPE", raising=False)
    monkeypatch.delenv("RUN_TEST_IDS_PIPE", raising=False)
    # A terminal or CI run keeps the hour: it is not watching a panel.
    assert conftest.heavy_job_wait_s() == 3600
    # ...and a panel marker now keeps the same hour, on either marker.
    monkeypatch.setenv("TEST_RUN_PIPE", "/run/user/1000/python-test-results-test")
    assert conftest.heavy_job_wait_s() == 3600
    monkeypatch.delenv("TEST_RUN_PIPE")
    monkeypatch.setenv("RUN_TEST_IDS_PIPE", "/run/user/1000/test-ids-test.txt")
    assert conftest.heavy_job_wait_s() == 3600
    # The panel bound is tunable on its own, and the global override outranks both.
    monkeypatch.setenv("TAC_HEAVY_JOB_WAIT_S_PANEL", "45")
    assert conftest.heavy_job_wait_s() == 45
    monkeypatch.setenv("TAC_HEAVY_JOB_WAIT_S", "7")
    assert conftest.heavy_job_wait_s() == 7


def test_a_dash_k_python_selection_does_not_queue_behind_a_held_lock(tmp_path: Path) -> None:
    """Catches the measured 2026-11-04 queue: a one-test Python selection waiting an hour.

    Importing tests/test_bats_bridge.py registers one item per BATS case (~1000) in its
    module globals, and the gate used to run in pytest_collection_modifyitems — BEFORE
    -k removes any — so `pytest tests -k one_python_test` saw a BATS-carrying collection
    and queued behind whatever held the heavy-job lock.  That is what made a panel run
    execute no test at all.

    This runs the real conftest in a subprocess against a lock the real bin/heavy-job
    holds, with a 2 s wait budget: a gate that still fired would exit 3, and the selected
    test would never run.  Wrong outcome detected: rc != 0, or the case not reported.
    """
    lock_path = tmp_path / "heavy-job.lock"
    env = _heavy_env(lock_path)
    env["TAC_HEAVY_JOB_WAIT_S"] = "2"
    env.pop("TEST_RUN_PIPE", None)
    # The interpreter that RUNS this suite, not a hardcoded .venv: a CI runner has no
    # repo venv, and its tool python carries a pytest install missing pluggy (measured
    # 2026-11-11: FileNotFoundError here, ModuleNotFoundError in the sibling case).
    with _held_by_heavy_job(lock_path):
        proc = subprocess.run(
            [
                pytest_interpreter(),
                "-m",
                "pytest",
                "tests",
                "-k",
                "test_the_queue_bound_is_an_hour_for_every_runner_including_the_panel",
                "-q",
                "--no-header",
                "-p",
                "no:cacheprovider",
            ],
            cwd=REPO_ROOT,
            env=env,
            capture_output=True,
            text=True,
            timeout=300,
            check=False,
        )
    combined = proc.stdout + proc.stderr
    assert proc.returncode == 0, f"the selection queued or failed (rc={proc.returncode}):\n{combined}"
    assert "1 passed" in combined, combined


class _FakeCache:
    """A pytest cache with the two keys the prune touches, in memory."""

    def __init__(self, lastfailed: dict[str, bool], nodeids: list[str]) -> None:
        self._data: dict[str, Any] = {"cache/lastfailed": lastfailed, "cache/nodeids": nodeids}
        self.written: list[str] = []

    def get(self, key: str, default: Any = None) -> Any:
        return self._data.get(key, default)

    def set(self, key: str, value: Any) -> None:
        self._data[key] = value
        self.written.append(key)


class _FakeLF:
    """pytest's LFPlugin, whose in-memory dict is what its sessionfinish flushes."""

    def __init__(self, lastfailed: dict[str, bool]) -> None:
        self.lastfailed = lastfailed


class _FakeSession:
    def __init__(self, cache: _FakeCache, lastfailed: dict[str, bool], collected: set[str] | None, whole: bool) -> None:
        pluginmanager = SimpleNamespace(getplugin=lambda name: _FakeLF(lastfailed) if name == "lfplugin" else None)
        self.config = SimpleNamespace(
            cache=cache,
            pluginmanager=pluginmanager,
            _tac_collected=collected,
            _tac_whole_tree=whole,
        )


def test_vanished_nodeids_are_pruned_and_live_ones_are_kept() -> None:
    """Catches: a rename leaving its old id in lastfailed, which the panel reads as a cross.

    Measured 2026-11-11: a BATS case rename left its retired node id behind and the VS Code
    Testing panel reported it as a red cross forever, because pytest only clears a
    lastfailed entry when THAT id passes.
    """
    live = "tests/x.py::test_live"
    gone = "tests/x.py::test_renamed_away"
    cache = _FakeCache({live: True, gone: True}, [live, gone, "tests/y.py::test_other"])
    session = _FakeSession(cache, {live: True, gone: True}, {live}, whole=True)

    conftest._prune_vanished_nodeids(session)  # type: ignore[arg-type]

    # The plugin's dict is what its own sessionfinish writes back — a prune that only
    # touched cache.set would be undone a moment later (measured).
    assert session.config.pluginmanager.getplugin("lfplugin").lastfailed == {live: True}
    assert cache.get("cache/nodeids") == [live]


def test_the_prune_writes_nothing_for_a_narrowed_or_empty_collection() -> None:
    """Catches: a file-scoped or failed collection wiping the cache on ids it never looked at.

    A run naming one FILE collects only that file, so "absent" says nothing about the rest —
    an early version dropped 939 nodeids on such a run.  An empty collection is the same
    hazard with no floor at all.
    """
    stale = {"tests/x.py::test_gone": True}
    for whole, collected in ((False, {"tests/x.py::test_live"}), (True, None), (True, set())):
        cache = _FakeCache(dict(stale), ["tests/x.py::test_gone"])
        session = _FakeSession(cache, dict(stale), collected, whole=whole)
        conftest._prune_vanished_nodeids(session)  # type: ignore[arg-type]
        assert cache.written == [], f"pruned on whole_tree={whole} collected={collected!r}"
        assert cache.get("cache/lastfailed") == stale


def _run_selection(lock_path: Path, selection: list[str]) -> tuple[int, str]:
    """Run a real pytest selection against a lock the real bin/heavy-job holds."""
    env = _heavy_env(lock_path)
    env["TAC_HEAVY_JOB_WAIT_S"] = "2"
    env.pop("TEST_RUN_PIPE", None)
    with _held_by_heavy_job(lock_path):
        proc = subprocess.run(
            [pytest_interpreter(), "-m", "pytest", *selection, "-q", "--no-header", "-p", "no:cacheprovider"],
            cwd=REPO_ROOT,
            env=env,
            capture_output=True,
            text=True,
            timeout=300,
            check=False,
        )
    return proc.returncode, proc.stdout + proc.stderr


def test_a_busy_box_fails_the_bats_cases_and_still_runs_the_rest(tmp_path: Path) -> None:
    """Catches the measured 2026-12-13 panel run that executed NOTHING, and the 2026-12-25 one
    that came back "2 passed, 13 skipped ... exit 0".

    A VS Code selection carried one BATS-bridge case plus pure-Python cases while a live
    autotune held the lock; the old gate called ``pytest.exit(returncode=3)`` for the WHOLE
    session, so the Python cases that never touch the card were lost with the one that needed
    it. The gate narrowed instead — but it marked the BATS items SKIPPED, which is a green run
    that measured nothing (Wayne, 2026-12-25: "these should not skip"). The BATS item must FAIL
    with the holder named, and the pure-Python case must still run and pass.

    Wrong outcome detected: rc == 0 (a green run with the BATS item skipped), "skipped" for
    the BATS item, or the Python case not reported.
    """
    rc, combined = _run_selection(
        tmp_path / "heavy-job.lock",
        [
            "tests",
            "-k",
            "dxg_tight_budget or test_the_queue_bound_is_an_hour_for_every_runner_including_the_panel",
        ],
    )
    assert rc == 1, f"a BATS item the box could not run must fail the run (rc={rc}):\n{combined}"
    assert "1 passed" in combined, combined
    # pytest reports a pytest.fail raised in setup as an ERROR, not a FAILED: red either way.
    assert "1 error" in combined, combined
    assert "ERROR at setup of" in combined, combined
    assert "skipped" not in combined, combined
    assert "BATS case(s) REFUSED" in combined, combined


def test_an_all_bats_selection_still_refuses_rather_than_reporting_a_silent_zero(tmp_path: Path) -> None:
    """The narrowing must not swallow a selection that has nothing left to run.

    Wrong outcome detected: an all-BATS selection returning 0 with everything skipped — a
    green that measured nothing, which is the shape the original refusal existed to prevent.
    """
    rc, combined = _run_selection(tmp_path / "heavy-job.lock", ["tests", "-k", "dxg_tight_budget"])
    assert rc == 3, f"an all-BATS selection must stay NOT-RUN (rc={rc}):\n{combined}"
    assert "refusing to start a saturating run" in combined, combined

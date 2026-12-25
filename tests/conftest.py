"""Pytest configuration: serialize BATS suite execution and enforce timeouts.

BATS suites run shellcheck on all ~24 scripts and source the full tactical
profile.  Running multiple suites in parallel saturates CPU/disk and causes
hangs when the thread-based timeout cannot interrupt blocked I/O.
"""

from __future__ import annotations

import fcntl
import os
import sys
import tempfile
import time
from collections.abc import Callable, Generator, Iterable
from datetime import datetime
from pathlib import Path
from typing import Any, Protocol

import pytest

from _test_harness import ephemeral_http_server, load_script

# pytest must NOT collect tests/test_bats_unittest.py.  That module is the stdlib
# runner: it generates one case per BATS suite FILE and runs each whole file, so
# collecting it here as well would run every suite a second time — the same suites,
# twice, in a session that is already ~30 min long.
#
# It is a variable in conftest rather than `collect_ignore` in pytest.ini because that
# key does not exist there: pytest 9.1.1 rejects it with --strict-config and
# "Unknown config option: collect_ignore" (measured 2026-09-24; `collect_ignore_glob`
# in the ini is rejected the same way and silently collects the file anyway).
collect_ignore = ["test_bats_unittest.py"]

_LOCK_DIR = Path(tempfile.gettempdir()) / "tac-pytest-bats-locks"
# Floor for the lock wait.  The wait is bounded by the BATS file's own timeout
# (see _serialize_bats_suites): concurrent runs of the same file must
# serialise, and a single invocation is allowed to run for up to that timeout.
# A shorter cap turned legitimate contention into spurious setup errors.
_MIN_LOCK_WAIT = 60


def _lock_pid_path(lock_path: Path) -> Path:
    """Return the companion pid file for a BATS lock."""
    return lock_path.with_suffix(lock_path.suffix + ".pid")


def has_conftest_is_stale_lock(lock_path: Path, pid_path: Path) -> bool:
    """Public alias for _is_stale_lock (exported for test_bats_lock_fixture.py)."""
    return _is_stale_lock(lock_path, pid_path)


def _proc_start_time(pid: int) -> str:
    """Return field 22 (starttime) from /proc/<pid>/stat, or '' if unavailable.

    The comm field can contain spaces and parentheses, so parse from the last
    ')' in the line rather than splitting the whole record.
    """
    try:
        data = Path(f"/proc/{pid}/stat").read_text(encoding="utf-8")
    except OSError:
        return ""
    rparen = data.rfind(")")
    if rparen < 0:
        return ""
    fields = data[rparen + 2 :].split()
    return fields[19] if len(fields) > 19 else ""


def _read_holder(pid_path: Path) -> tuple[int, str]:
    """Parse a holder record: '<pid>' (legacy) or '<pid> <starttime>'."""
    try:
        parts = pid_path.read_text(encoding="utf-8").split()
    except OSError:
        return 0, ""
    if not parts:
        return 0, ""
    try:
        pid = int(parts[0])
    except ValueError:
        return 0, ""
    return pid, (parts[1] if len(parts) > 1 else "")


def _is_stale_lock(lock_path: Path, pid_path: Path) -> bool:
    """Return True when the lock owner is gone, invalid, or a recycled PID."""
    if not pid_path.exists():
        return False
    pid, recorded_start = _read_holder(pid_path)
    if pid <= 0:
        return True
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return True
    except PermissionError:
        return False
    except OSError:
        return False
    # The PID is alive, but is it still the process that took the lock? PIDs
    # are recycled (notably across reboots, since the lock dir lives in /tmp);
    # a recorded start time that no longer matches means the original holder is
    # gone and its PID now belongs to an unrelated process.
    if recorded_start:
        current_start = _proc_start_time(pid)
        if current_start and current_start != recorded_start:
            return True
    return False


def _cleanup_stale_locks() -> None:
    """Remove lock files whose owning process is no longer alive."""
    if not _LOCK_DIR.is_dir():
        return
    for f in _LOCK_DIR.iterdir():
        if f.suffix == ".pid":
            lock_path = f.with_suffix("")
            if _is_stale_lock(lock_path, f):
                lock_path.unlink(missing_ok=True)
                f.unlink(missing_ok=True)


_cleanup_stale_locks()


def _is_vscode_discovery() -> bool:
    """Return True when pytest is running discovery (VS Code --collect-only)."""
    return "--collect-only" in __import__("sys").argv


# ═══════════════════════════════════════════════════════════════════════
# Heavy-job serialisation: a pytest run QUEUES, it does not starve
# ═══════════════════════════════════════════════════════════════════════
# bin/heavy-job exists because two lanes running mypy/pytest/kgraph together
# oversubscribe all 16 cores — its own header names pytest.  tools/run-tests.sh
# routes through it, but the test panel's runner does not, so a VS Code run
# competed with whatever heavy job already held the box: measured 2026-11-04, load
# average 181 while bin/autotune-rows.sh swept three models, every bridged suite
# 8-15x slower, and suites reported failed that pass in isolation.
#
# Taking the SAME lock makes such a run wait for its turn instead.  It is taken once,
# at collection, so the wait is charged to no test's timeout, and HEAVY_JOB_HELD is
# exported for the whole session: a heavy entry point invoked *inside* a test then
# passes through rather than blocking on the lock its own session holds.  That is
# bin/heavy-job's nested-invocation rule, and it is not an optimisation — flock is held
# per open file description, so a descendant taking the lock again would deadlock
# against its own session, not re-enter it.

_HEAVY_JOB_FD: int | None = None


class HeavyJobBusy(RuntimeError):
    """The box's heavy-job lock stayed held for the whole bounded wait."""


class _CleanupRegistrar(Protocol):
    """The one Config capability this module needs (tests pass a stub)."""

    def add_cleanup(self, func: Callable[[], None]) -> None: ...


def heavy_job_lock_path() -> Path:
    """Return the lock bin/heavy-job uses, read from the same variable it reads."""
    return Path(os.environ.get("HEAVY_JOB_LOCK", "/tmp/heavy-job.lock"))


def _holder_text(lock_path: Path) -> str:
    """The holder's advisory record, or '' when it cannot be read.

    Advisory only: the flock decides that the lock is busy, and this text only NAMES the
    process that took it, so an unreadable record must not make the wait fail.
    """
    try:
        return lock_path.read_text(encoding="utf-8").strip()
    except OSError:
        # swallow-ok: advisory as bin/heavy-job's own read says — an unreadable record means "no holder named", and the flock, never this text, decided the lock was busy
        return ""


def _is_interactive_runner() -> bool:
    """True for a VS Code Testing run, false for a terminal or CI pytest.

    The Python extension's ``run_pytest_script.py`` exports TEST_RUN_PIPE (and
    RUN_TEST_IDS_PIPE) for the run it spawns; nothing else does.  It names the runner in
    the wait's own line, so an operator reading the panel can tell which launch is queued.
    """
    return bool(os.environ.get("TEST_RUN_PIPE") or os.environ.get("RUN_TEST_IDS_PIPE"))


def heavy_job_wait_s() -> int:
    """How long this session queues for the heavy-job lock.

    An HOUR for EVERY runner, the VS Code Testing panel included (Wayne,
    2026-12-21: "dont allow tests to skip", which overrides the panel half of
    his 2026-12-07 ruling).  A two-minute panel leash turned a held lock into a
    run that executed NOTHING: an all-BATS selection exited 3 with "no tests
    ran" while a live `pytest tests/` batch held the box, so a selected case
    that never runs is a skip whatever the exit code is called.

    2026-12-07's reason for the short leash was silence — "the panel streams
    nothing while a collection-time wait runs".  That is no longer true: the
    queue line below names the runner, the holder and the bound on the first
    busy read, so an hour-long wait is visible in the panel's own log.

    `TAC_HEAVY_JOB_WAIT_S` overrides the bound for any runner;
    `TAC_HEAVY_JOB_WAIT_S_PANEL` still tunes the panel alone, for an operator
    who deliberately wants a shorter leash.
    """
    override = os.environ.get("TAC_HEAVY_JOB_WAIT_S")
    if override:
        return int(override)
    if _is_interactive_runner():
        return int(os.environ.get("TAC_HEAVY_JOB_WAIT_S_PANEL", "3600"))
    return 3600


def acquire_heavy_job_lock(
    lock_path: Path, wait_s: int, owner: str, announce: Callable[[str], None] | None = None
) -> int:
    """Take the heavy-job lock, waiting up to ``wait_s`` seconds.

    Raises :class:`HeavyJobBusy` rather than hanging: a bounded poll is what lets the
    message name the job still holding the box instead of dying at the harness timeout.

    *announce* is called once, with the holder's own advisory record, if the first
    attempt finds the lock busy.  The VS Code Testing panel shows nothing while a
    collection-time wait runs, so without it an interactive run sits silent for the whole
    bound and reads as hung (measured 2026-11-04: a panel run queued behind
    tools/run-tests.sh and ran no test for six minutes).
    """
    deadline = time.monotonic() + wait_s
    announced = False
    while True:
        fd = os.open(lock_path, os.O_RDWR | os.O_CREAT | os.O_CLOEXEC, 0o644)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            os.close(fd)
            if not announced:
                announced = True
                if announce is not None:
                    announce(_holder_text(lock_path))
            if time.monotonic() >= deadline:
                raise HeavyJobBusy(
                    f"the heavy-job lock {lock_path} was still held after {wait_s}s"
                    + (f" (holder: {_holder_text(lock_path)})" if _holder_text(lock_path) else "")
                ) from None
            time.sleep(1)
            continue
        # Advisory record in bin/heavy-job's own format, so its --status attributes the
        # box to this session rather than to the previous holder.
        started = datetime.now().astimezone().isoformat(timespec="seconds")
        os.ftruncate(fd, 0)
        os.write(fd, f"class=batch pid={os.getpid()} started={started} cmd={owner}\n".encode())
        return fd


def release_heavy_job_lock(fd: int) -> None:
    """Release and close a lock returned by :func:`acquire_heavy_job_lock`."""
    fcntl.flock(fd, fcntl.LOCK_UN)
    os.close(fd)


def _is_bats_item(item: Any) -> bool:
    """Return True for a test item carrying any ``bats*`` marker."""
    return any(marker.name.startswith("bats") for marker in item.iter_markers())


def ensure_heavy_job_session(
    config: _CleanupRegistrar,
    items: Iterable[Any],
    *,
    collect_only: bool = False,
) -> None:
    """Queue this session behind any heavy job holding the box, once.

    No-op when the selection carries no BATS suite (pure-Python runs are not
    saturating), during discovery, or when an enclosing job already holds the lock.
    """
    global _HEAVY_JOB_FD
    if _HEAVY_JOB_FD is not None:
        return
    # Class-aware: measure/batch (legacy "1" = measure) already hold the main
    # lock this session needs; a serve ancestor does not, so fall through and
    # take main beside it — the pair then reads as measure below.
    if collect_only or os.environ.get("HEAVY_JOB_HELD") in ("measure", "batch", "1"):
        return
    if not any(_is_bats_item(item) for item in items):
        return

    wait_s = heavy_job_wait_s()
    owner = f"pytest {' '.join(sys.argv[1:])}"[:160]
    lock_path = heavy_job_lock_path()

    def _announce(holder: str) -> None:
        # Stderr and unbuffered: a collection-time wait produces no test output, so this
        # line is the only thing that says the run is QUEUED rather than hung.
        runner = "VS Code panel" if _is_interactive_runner() else "pytest"
        print(
            f"heavy-job: {runner} queued behind {holder or 'an unnamed holder'} — waiting up to {wait_s}s",
            file=sys.stderr,
            flush=True,
        )

    try:
        _HEAVY_JOB_FD = acquire_heavy_job_lock(lock_path, wait_s, owner, announce=_announce)
    except HeavyJobBusy as exc:
        # A BUSY BOX NARROWS THE SELECTION; IT DOES NOT CANCEL IT (measured 2026-12-13).
        # This used to `pytest.exit(..., returncode=3)` for the WHOLE session, so a VS Code
        # selection that carried one BATS-bridge case plus ten pure-Python cases ran NOTHING
        # while a live sweep held the lock — the panel showed "0 test(s), exit 3" and the ten
        # cases that never touch the card were lost with the one that needed it.  The lock
        # exists to keep a measurement uncontended, and only BATS items saturate: so those are
        # refused BY NAME with the holder quoted, and the rest run.
        #
        # THEY FAIL, NOT SKIP (Wayne, 2026-12-25: "these should not skip").  Marking them
        # `pytest.mark.skip` made a 15-test selection read "2 passed, 13 skipped ... exit 0" —
        # a green run that measured almost nothing, which is the same silent-zero the original
        # refusal existed to prevent.  A BATS item the gate could not run is set up to FAIL with
        # the holder named (see pytest_runtest_setup), so the run is red and says why.
        #
        # An all-BATS selection keeps the old refusal, because then nothing could run and a
        # silent zero would read as a pass.  Returncode 3 still means NOT-RUN.
        bats_items = [i for i in items if _is_bats_item(i)]
        other_items = [i for i in items if not _is_bats_item(i)]
        if not other_items:
            pytest.exit(
                f"heavy-job: {exc}\n"
                "heavy-job: refusing to start a saturating run beside it — see `bin/heavy-job --status`.\n"
                f"heavy-job: this run gave up after {wait_s}s; TAC_HEAVY_JOB_WAIT_S=<seconds> raises the bound.",
                returncode=3,
            )
        for _item in bats_items:
            setattr(_item, "_heavy_job_busy_reason", f"heavy-job: the box is held by {exc}")
        print(
            f"heavy-job: {len(bats_items)} BATS case(s) REFUSED — the box is held;"
            f" ran the {len(other_items)} that need no GPU."
            f" Holder: {_holder_text(lock_path) or 'unnamed'}",
            file=sys.stderr,
            flush=True,
        )
        return
    # Inside serve, taking main completes the pair: both locks held = measure.
    os.environ["HEAVY_JOB_HELD"] = (
        "measure" if os.environ.get("HEAVY_JOB_HELD") == "serve" else "batch"
    )  # saturating, not measuring: serving runs beside a plain batch
    config.add_cleanup(_release_heavy_job_session)


def _release_heavy_job_session() -> None:
    """Release the session's heavy-job lock, if this session took one."""
    global _HEAVY_JOB_FD
    if _HEAVY_JOB_FD is not None:
        release_heavy_job_lock(_HEAVY_JOB_FD)
        _HEAVY_JOB_FD = None


def _bridge_names() -> set[str] | None:
    """Every test name the BATS bridge defines, hand-written and generated alike.

    The module namespace IS that set: one function per generated id is installed into
    ``globals()`` beside the bridge's own cases.  Reading it here, rather than
    re-implementing the sanitiser and the digest, is what stops the two drifting.
    None means "cannot tell", and the caller then leaves the selection alone: a stale id
    must not become a dropped id on a guess.
    """
    try:
        import test_bats_bridge as bridge
    except ImportError as exc:
        # Stated, not swallowed: an unimportable bridge is collection's failure to report,
        # and dropping ids on a guess would hide it.  The selection is left alone.
        print(
            f"[pytest] cannot import the BATS bridge ({exc}) - leaving the selection unfiltered",
            file=sys.stderr,
            flush=True,
        )
        return None
    return set(vars(bridge))


def _stale_bridge_ids(args: list[str]) -> list[str]:
    """The args that name a bridged test the bridge no longer defines.

    Scope is deliberately narrow.  Only ``test_bats_bridge.py::<name>`` args are
    considered, because those are the ids an editor CACHES; a missing id for any other
    module is a real mistake and must still stop the run.
    """
    candidates = [arg for arg in args if _names_bridge(arg)]
    if not candidates:
        return []
    live = _bridge_names()
    if live is None:
        return []
    return [arg for arg in candidates if arg.partition("::")[2] not in live]


def _names_bridge(arg: str) -> bool:
    """True for ``<...>/test_bats_bridge.py::<name>``, whatever form the path takes."""
    return "::" in arg and Path(arg.partition("::")[0]).name == "test_bats_bridge.py"


def pytest_configure(config: pytest.Config) -> None:
    """Drop a bridged node id that no longer exists, instead of aborting the whole run.

    Measured 2026-12-10: the VS Code Testing panel asked for 104 saved ids, and one of
    them — ``..._exclusive_with_no_census_the_byte_bound_is_unchanged`` — no longer
    existed because that BATS case was RENAMED ("exclusive: a shared-memory box keeps
    the byte bound") in the same commit that changed its behaviour.  The bridge's ids are
    stem + case name, so a rename moves the id, and pytest answered the stale one with
    "ERROR: not found" and **exit 4 before running any of the other 103**.  The same
    class is recorded in the bridge's own docstring (2026-09-15, a truncated id VS Code
    still held): an editor's cache is not a test failure, and it must not stand in for
    the run.

    The drop is SAID, never silent: each stale id is printed by name, so a case that
    really did vanish is visible rather than quietly losing coverage.
    """
    args = list(config.args)
    stale = _stale_bridge_ids(args)
    if not stale:
        return
    drop = set(stale)
    config.args = [arg for arg in args if arg not in drop]
    for arg in stale:
        print(
            f"[pytest] dropped a stale bridged node id (that BATS case was renamed or removed): {arg}",
            file=sys.stderr,
            flush=True,
        )


def pytest_collection_finish(session: pytest.Session) -> None:
    """Gate a BATS-carrying SELECTION behind the box's heavy-job lock, and prune stale ids.

    Deliberately NOT pytest_collection_modifyitems: that hook sees every item the
    session COLLECTED, before -k/--deselect remove any, and importing
    tests/test_bats_bridge.py registers one item per BATS case (~1000 of them) in
    ``globals()``.  So a `-k one_python_test` selection collected the whole BATS table
    and queued for the heavy-job lock anyway — measured 2026-11-04, a one-test Python run
    waiting behind a full tools/run-tests.sh.  ``session.items`` here is the selection
    after deselection, which is what the gate's "no BATS item, no queue" rule means.

    That same post-deselection view is why the PRUNE below cannot use it: a ``-k`` run
    must not drop every id it did not select.  The fence it needs is recorded, unfiltered,
    by ``pytest_collection_modifyitems`` above — see ``_prune_vanished_nodeids``.
    """
    _prune_vanished_nodeids(session)
    ensure_heavy_job_session(session.config, session.items, collect_only=_is_vscode_discovery())


@pytest.hookimpl(tryfirst=True)
def pytest_collection_modifyitems(session: pytest.Session, config: pytest.Config, items: list[pytest.Item]) -> None:
    """Record the UNFILTERED collected node set, for the stale-id prune.

    ``tryfirst`` so it sees every item before pytest's own ``-k``/``-m`` deselection
    (which is a later ``modifyitems`` impl).  Measured 2026-11-11: on a
    ``-k 54_qwen_memory_style_patch`` run this hook sees **2000** items while
    ``session.items`` in ``pytest_collection_finish`` holds **6** — so this is the only
    unfiltered view there is, and there is no separate collect-only pass to borrow one
    from.  ``session.config.cache`` may be absent (``-p no:cacheprovider``), which is why
    the recorder touches nothing but the attribute.  Nothing is mutated here.

    ``_tac_whole_tree`` records whether the ANSWER covers the whole tree: a run that
    named a FILE (``pytest tests/test_bats_bridge.py``) collects only that file, so
    "absent from this collection" says nothing about ids from anywhere else — measured
    2026-11-11, an early version of this prune dropped 939 nodeids on such a run.  The
    test is NOT "no args": ``pytest.ini`` sets ``testpaths``, so even a bare run carries
    ``args=['tests', 'nas/butler/openclaw/salus-it500/tests']`` (measured), which is why
    the coverage is asked as "are the collector dirs exactly those".
    """
    setattr(config, "_tac_collected", {item.nodeid for item in items})
    inipath = config.inipath
    dirs = getattr(session, "_initialpaths", ())
    if inipath is None:
        setattr(config, "_tac_whole_tree", False)
        return
    testpaths = {str(inipath.parent / path) for path in config.getini("testpaths")}
    setattr(config, "_tac_whole_tree", bool(dirs) and {str(d) for d in dirs} == testpaths)


def _prune_vanished_nodeids(session: pytest.Session) -> None:
    """Drop ``lastfailed``/``nodeids`` entries for tests that no longer collect.

    pytest only removes a lastfailed id when THAT id passes; a renamed or deleted test
    keeps its entry forever.  Measured 2026-11-11 on this repo: eight such ids sat in
    ``lastfailed``, including the one a BATS case rename retired minutes earlier.  They
    are what the VS Code Testing panel reads, so the cost is a stale red cross, and
    ``--lf``/``--failed-first`` replay ids that cannot be found.

    A rename is not a test that failed, so "it does not collect" is sufficient, and it
    needs no full run (unlike the duration prune) because the answer is the collection
    itself — recorded unfiltered by ``pytest_collection_modifyitems`` above.  Two fences
    stop it over-reaching: it prunes only when the run covered the WHOLE rootdir (a file
    argument collects just that file), and never on an empty collection (a pattern that
    matched nothing, a collection error).
    """
    if not hasattr(session.config, "cache"):
        # -p no:cacheprovider (or --co on a bare config): there is no file to prune.
        return
    if not getattr(session.config, "_tac_whole_tree", False):
        return
    cache = session.config.cache
    collected = getattr(session.config, "_tac_collected", None)
    if not collected:
        # Nothing to subtract from (a plugin-supplied collection, a collection error, a
        # selection pattern matching nothing).  Pruning on an empty set would delete the cache.
        return
    # cache/lastfailed is OWNED by pytest's LFPlugin, which loads it in __init__ and
    # writes that in-memory copy back at sessionfinish — so writing the cache here is
    # undone a moment later (measured 2026-11-11: the prune reported 8 ids, the file kept
    # all 8).  Mutate the plugin's dict, and its own flush persists the prune.
    lf_plugin = session.config.pluginmanager.getplugin("lfplugin")
    lastfailed: dict[str, bool] | None = getattr(lf_plugin, "lastfailed", None)
    for key, saved in (
        ("cache/lastfailed", lastfailed if lastfailed is not None else cache.get("cache/lastfailed", {})),
        ("cache/nodeids", cache.get("cache/nodeids", {})),
    ):
        vanished = sorted(set(saved) - collected)
        if not vanished:
            continue
        if isinstance(saved, dict):
            for nodeid in vanished:
                del saved[nodeid]
        else:
            saved = [nodeid for nodeid in saved if nodeid in collected]
        cache.set(key, saved)
        print(f"\033[2mtac-cache: pruned {len(vanished)} vanished id(s) from {key}\033[0m")


@pytest.fixture(autouse=True)
def _serialize_bats_suites(request: pytest.FixtureRequest):
    """Acquire a per-BATS-file lock so BATS suites never run concurrently.

    Only gates suites that carry a ``bats`` marker — pure-Python tests are
    not serialised.

    The lock name is derived from the **BATS file's stem** (not the test file's
    stem), so different BATS files (unit, integration, tactical-console) can
    run concurrently without blocking each other.
    """
    # Skip entirely during VS Code test discovery
    if _is_vscode_discovery():
        yield
        return

    is_bats = _is_bats_item(request.node)
    if not is_bats:
        yield
        return

    _LOCK_DIR.mkdir(mode=0o700, exist_ok=True)

    # Read _bats_file / _bats_timeout from the test function's own attributes
    # (set by test_bats_bridge.py's _make_test).  For a bridged BATS case the
    # budget is the FILE-level one, because a whole-file run holds this lock for
    # the whole file.  Falls back to the old callspec.params path for any
    # remaining parametrized BATS tests.
    fn = request.node.function
    bats_file: Path | None = getattr(fn, "_bats_file", None)
    timeout_s: int = getattr(fn, "_bats_timeout", 60)
    if bats_file is None and hasattr(request.node, "callspec"):
        bats_file = request.node.callspec.params.get("bats_file")
        timeout_s = int(request.node.callspec.params.get("timeout_s", 60))

    lock_name = Path(bats_file).stem if bats_file else Path(request.path).stem
    lock_path = _LOCK_DIR / f"{lock_name}.lock"
    pid_path = _lock_pid_path(lock_path)

    wait_s = max(_MIN_LOCK_WAIT, timeout_s)
    deadline = time.monotonic() + wait_s
    fd: int | None = None
    while True:
        # Open a fresh fd every attempt so a stale-cleanup unlink below never
        # leaves us flocking an unlinked inode that a third process has since
        # replaced with a new file (which would break mutual exclusion).
        fd = os.open(lock_path, os.O_RDWR | os.O_CREAT | os.O_CLOEXEC, 0o600)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            break
        except BlockingIOError:
            os.close(fd)
            fd = None
            if _is_stale_lock(lock_path, pid_path):
                lock_path.unlink(missing_ok=True)
                pid_path.unlink(missing_ok=True)
                continue
            if time.monotonic() > deadline:
                holder_pid = "unknown"
                try:
                    holder_pid = pid_path.read_text(encoding="utf-8").strip()
                except OSError:
                    pass
                pytest.fail(
                    f"Could not acquire BATS serialisation lock within "
                    f"{wait_s}s — another BATS suite may be hung. "
                    f"Check for stale processes holding {lock_path} "
                    f"(lock owner pid: {holder_pid})"
                )
            time.sleep(1)
    # Record the holder only after acquisition, so the pid file identifies
    # the actual lock owner for stale detection and error messages.  The
    # process start time is stored alongside the pid so a recycled PID is
    # detected as stale rather than mistaken for a live holder.
    _self_pid = os.getpid()
    pid_path.write_text(f"{_self_pid} {_proc_start_time(_self_pid)}".strip(), encoding="utf-8")
    try:
        yield
    finally:
        if fd is not None:
            fcntl.flock(fd, fcntl.LOCK_UN)
            os.close(fd)
        pid_path.unlink(missing_ok=True)


# ═══════════════════════════════════════════════════════════════════════
# Duration tracking + regression detection
# ═══════════════════════════════════════════════════════════════════════
# Stores per-test durations in .pytest_cache/tac-durations.json and
# warns when a test is >2x slower than its historical baseline.

_DURATIONS_FILE = Path(".pytest_cache/tac-durations.json")
_DURATIONS: dict[str, list[float]] = {}
_REGRESSION_THRESHOLD = 2.0  # warn if duration exceeds baseline × this
# Below this a ratio is noise, not a signal: a 4ms case that takes 9ms is "2.2x" and
# says nothing.  tools/run-tests.sh's own anomaly check draws the same 0.5s floor.
_REGRESSION_FLOOR_S = 0.5
# Set on an item that skipped or failed, so its wall clock is not recorded as a
# duration: a skip costs ~1 ms and a setup error costs whatever the fixture did.
_NOT_MEASURED = "_tac_not_measured"


def _load_durations() -> dict[str, list[float]]:
    """Load historical duration baselines from cache."""
    path = Path(__file__).resolve().parent.parent / _DURATIONS_FILE
    if not path.exists():
        return {}
    try:
        import json

        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def _save_durations(durations: dict[str, list[float]]) -> None:
    """Persist duration baselines to cache."""
    import json

    path = Path(__file__).resolve().parent.parent / _DURATIONS_FILE
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(durations, indent=2), encoding="utf-8")


def _measured_duration(item: pytest.Item, elapsed_s: float) -> float:
    """The duration that describes *item*, not the invocation that produced it.

    A bridged BATS case reports its own TAP duration ("in 2033ms"), and that is the
    only per-case measurement when the whole file ran as one process: the first case
    of a file carries that file's whole-file BATS run, and every later case is a
    cache lookup near zero.  So the reported figure wins whenever bats gave one.
    """
    reported = getattr(item, "_bats_case_seconds", None)
    return elapsed_s if reported is None else reported


def _record_duration(item: pytest.Item, elapsed_s: float) -> str | None:
    """Record this run's duration, and return a regression warning if warranted.

    Recording and checking take the SAME figure.  They used to differ — the recorder
    preferred the TAP seconds while the check was handed the wall clock — so a
    whole-file BATS run's first case (12.2 s, the FILE's cost) was compared against a
    baseline of per-case TAP times (0.2 s) and reported a false 66x regression for a
    case that had not changed (measured 2026-11-19).
    """
    duration_s = _measured_duration(item, elapsed_s)
    _DURATIONS.setdefault(_duration_key(item), []).append(duration_s)
    return _check_regression(item, duration_s)


def _check_regression(item: pytest.Item, duration_s: float) -> str | None:
    """Return a warning string if *duration_s* is a significant regression."""
    baselines = _load_durations()
    key = _duration_key(item)
    history = baselines.get(key)
    if not history or len(history) < 2:
        return None
    if duration_s < _REGRESSION_FLOOR_S:
        return None
    # Use median of historical runs as the stable baseline
    sorted_hist = sorted(history)
    median = sorted_hist[len(sorted_hist) // 2]
    ratio = duration_s / median if median > 0 else 0
    if ratio > _REGRESSION_THRESHOLD:
        return f"\033[33m⚠ {key} took {duration_s:.1f}s ({ratio:.1f}× historical median {median:.1f}s)\033[0m"
    return None


def _duration_key(item: pytest.Item) -> str:
    """The key a duration is stored under — one place, so the writer and the pruner agree."""
    return f"{item.nodeid.split('::')[0]}::{getattr(item, 'originalname', None) or item.name}"


_SEEN: set[str] = set()


def _is_full_run(config: pytest.Config) -> bool:
    """True only when this session runs the WHOLE collection, so pruning cannot lose history.

    A narrowed run (-k, -m, -x, --lf, --deselect, or explicit node ids) leaves tests unrun, and
    their baselines must survive; only a session that visits every collected test may drop keys.
    """
    option = config.option
    return not (
        config.args
        or getattr(option, "keyword", None)
        or getattr(option, "markexpr", None)
        or getattr(option, "exitfirst", False)
        or getattr(option, "maxfail", 0)
        or getattr(option, "lf", False)
        or getattr(option, "ff", False)
        or getattr(option, "deselect", None)
    )


def pytest_runtest_setup(item: pytest.Item) -> None:
    """FAIL a BATS item the busy-box gate could not run — never skip it.

    Wayne, 2026-12-25: "these should not skip", after a panel selection of 15 tests came back
    "2 passed, 13 skipped ... exit 0": the heavy-job wait had expired and the 13 BATS-bridge
    cases were marked skipped, which reads as a green run that measured almost nothing.  A
    case the box could not run is a refusal with the holder named, so it fails (rc 1) and says
    which lock and which process held it.
    """
    reason = getattr(item, "_heavy_job_busy_reason", None)
    if reason:
        pytest.fail(reason, pytrace=False)


@pytest.hookimpl(hookwrapper=True)
def pytest_runtest_makereport(item: pytest.Item, call: pytest.CallInfo) -> Generator[None, Any, None]:
    """Mark an item that did not run, so its wall clock is not recorded as a duration.

    A skipped case costs ~1 ms and a test that errors in setup costs whatever the
    failed fixture did — neither measures the test.  Recorded anyway they made the
    history bimodal: measured 2026-11-19, test_bridge_parse_matches_bats_count held
    five ~1 ms entries beside nine 13-20 s ones, because the ~1 ms entries came from
    runs where bats was absent and the case skipped.  A later genuine run was then
    flagged as a 162x regression against a median taken from those skips.
    """
    outcome = yield
    report = outcome.get_result()
    if report.skipped or report.failed:
        setattr(item, _NOT_MEASURED, True)


@pytest.hookimpl(hookwrapper=True)
def pytest_runtest_protocol(item: pytest.Item) -> Generator[None, None, None]:
    """Wrap each test to capture its wall-clock duration."""
    import time as _time

    start = _time.monotonic()
    yield
    elapsed = _time.monotonic() - start
    if not _is_vscode_discovery() and not getattr(item, _NOT_MEASURED, False):
        _SEEN.add(_duration_key(item))
        warning = _record_duration(item, elapsed)
        if warning:
            import sys as _sys

            print(warning, file=_sys.stderr)


def pytest_sessionfinish(session: pytest.Session) -> None:
    """Persist accumulated durations at the end of a successful run.

    A full run also PRUNES entries whose test no longer exists. Without this the cache only
    ever grew: measured 2026-11-05 it held 1731 bridge keys against 1718 that still collect,
    so ranking "the slowest test" by this file could name a retired case — the 41s e2e entry
    it reported had not run for days. Pruning is gated on _is_full_run() so a filtered run
    keeps every baseline it did not visit.
    """
    if _is_vscode_discovery() or not _DURATIONS:
        return
    baselines = _load_durations()
    for key, times in _DURATIONS.items():
        baselines.setdefault(key, []).extend(times)
        # Keep only the last 20 runs to avoid unbounded growth
        baselines[key] = baselines[key][-20:]
    if _is_full_run(session.config) and _SEEN:
        stale = [key for key in baselines if key not in _SEEN]
        if stale:
            for key in stale:
                del baselines[key]
            print(
                f"\033[2mtac-durations: pruned {len(stale)} entr"
                f"{'y' if len(stale) == 1 else 'ies'} whose test no longer collects\033[0m"
            )
    _save_durations(baselines)


@pytest.fixture
def script_loader() -> Callable[..., Any]:
    """Fixture providing the dynamic script loader."""
    return load_script


@pytest.fixture
def http_server() -> Callable[..., Any]:
    """Fixture providing the ephemeral HTTP server context manager."""
    return ephemeral_http_server

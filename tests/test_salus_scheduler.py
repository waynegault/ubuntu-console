"""The Salus scheduler's two synchronous state transitions.

`wait_and_execute` is async and shells out, so it is exercised by the scheduler's own
use rather than here; `cancel_task` and `cleanup_old_tasks` are the two operations a
future test can pin without a wall clock or a subprocess.
"""

from __future__ import annotations

import asyncio
import json
from datetime import datetime, timedelta

from salus_scheduler import SalusScheduler, ScheduledTask


def _task(task_id: str, *, created_at: str, status: str = "pending") -> ScheduledTask:
    return ScheduledTask(
        task_id=task_id,
        scheduled_time=(datetime.now() + timedelta(hours=1)).isoformat(),
        command=["get-state"],
        description="",
        created_at=created_at,
        status=status,
    )


def test_cancel_task_cancels_a_pending_task_and_persists_it(tmp_path) -> None:
    """Detects: cancelling a completed task, or a cancellation that never reaches the store."""
    state = tmp_path / "state.json"
    scheduler = SalusScheduler(state_file=state)
    scheduler.tasks["a"] = _task("a", created_at=datetime.now().isoformat())

    assert scheduler.cancel_task("a") is True
    assert scheduler.tasks["a"].status == "cancelled"
    assert scheduler.cancel_task("a") is False, "an already-cancelled task is not pending"
    assert scheduler.cancel_task("missing") is False
    assert json.loads(state.read_text(encoding="utf-8"))["tasks"][0]["status"] == "cancelled"


def test_cleanup_removes_only_finished_tasks_older_than_the_cutoff(tmp_path) -> None:
    """Detects: deleting a pending task, or keeping a finished one past the cutoff."""
    scheduler = SalusScheduler(state_file=tmp_path / "state.json")
    old = (datetime.now() - timedelta(days=30)).isoformat()
    now = datetime.now().isoformat()
    scheduler.tasks["done"] = _task("done", created_at=old, status="completed")
    scheduler.tasks["pending"] = _task("pending", created_at=old, status="pending")
    scheduler.tasks["recent"] = _task("recent", created_at=now, status="completed")

    assert scheduler.cleanup_old_tasks(older_than_days=7) == 1
    assert set(scheduler.tasks) == {"pending", "recent"}


def test_wait_and_execute_runs_a_past_due_task_and_reports_a_missing_one(tmp_path, monkeypatch) -> None:
    """Detects: a past-due task that never reaches the executor, or a missing id that
    reports success.  The executor is stubbed, so no subprocess and no secrets file."""
    scheduler = SalusScheduler(state_file=tmp_path / "state.json")
    scheduler.tasks["a"] = ScheduledTask(
        task_id="a",
        scheduled_time=(datetime.now() - timedelta(seconds=1)).isoformat(),
        command=["get-state"],
        description="",
        created_at=datetime.now().isoformat(),
    )
    ran: list[str] = []

    async def fake_execute(task: ScheduledTask) -> None:
        ran.append(task.task_id)
        task.status = "completed"

    monkeypatch.setattr(scheduler, "_execute_task", fake_execute)
    assert asyncio.run(scheduler.wait_and_execute("a")) is True
    assert ran == ["a"]
    assert scheduler.tasks["a"].status == "completed"
    assert asyncio.run(scheduler.wait_and_execute("missing")) is False

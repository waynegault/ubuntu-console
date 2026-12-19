"""Tests for the console CI verdict gate (card CI-WATCH-CONSOLE-001).

The gate exists because CI is a write-only signal here: nothing read GitHub's
verdict, so a red main sat unread (Nightly Full Suite 36215222418, 2026-09-26) and
a run that never started looked exactly like a quiet one.

These tests pin the four decisions the card names, each as a case that can fail:

* a RED verdict for the pushed tip blocks, and a governed exemption must EXPIRE;
* a queued/in-progress run is "no verdict yet" — never green, never red;
* a completed run for a DIFFERENT commit is never attributed to the current head
  (the console difference: ci.yml has no `concurrency:`, so superseded runs queue);
* being unable to read the verdict is reported as UNKNOWN, never as green.

The mutation proof is `TestMainMutationProof`: the same fixture returns exit 0 and
then exit 1 when one field — the conclusion — is flipped.  A gate nobody can make
red is not evidence.

Two kinds of class below, deliberately: the pure ones are `unittest.TestCase` and
the ones needing pytest fixtures (monkeypatch/tmp_path/capsys) are plain pytest
classes, because a unittest method receives no injected fixtures.
"""

from __future__ import annotations

import json
import unittest
from datetime import UTC, date, datetime, timedelta
from pathlib import Path
from types import SimpleNamespace

import pytest
from _paths import REPO_ROOT

import check_ci_status as mod

TIP = "a" * 40
OTHER = "b" * 40
GRACE = 20
NOW = datetime(2026, 9, 26, 12, 0, tzinfo=UTC)
FUTURE = date.today() + timedelta(days=7)
PAST = date.today() - timedelta(days=1)


def run_row(
    workflow: str,
    conclusion: str,
    created: datetime,
    *,
    status: str = "completed",
    sha: str = TIP,
    event: str = "push",
) -> dict:
    """Build one GitHub run row as `gh run list --json` emits it."""
    return {
        "workflowName": workflow,
        "conclusion": conclusion,
        "status": status,
        "headSha": sha,
        "createdAt": created.isoformat().replace("+00:00", "Z"),
        "url": f"https://example.invalid/{workflow}",
        "event": event,
    }


def entry(
    workflow: str, *, expiry: date, owner: str = "wayne", card: str = "CI-WATCH-CONSOLE-001"
) -> mod.BaselineEntry:
    """Build a baseline exemption."""
    return mod.BaselineEntry(workflow=workflow, owner=owner, card=card, expiry=expiry, reason="test", lineno=1)


def evaluate(
    runs: list[dict],
    entries: list[mod.BaselineEntry] | None = None,
    *,
    tip: str = TIP,
    tip_at: datetime | None = None,
    grace: int = GRACE,
    local_sha: str = "",
    awaiting_push_reason: str = "",
) -> mod.Report:
    """Evaluate with the newest push-run stamp derived from `runs`."""
    stamps = mod._push_run_stamps(runs)
    return mod.evaluate(
        runs,
        list(entries or []),
        branch="main",
        tip_sha=tip,
        tip_committed_at=tip_at,
        newest_push_run_at=max(stamps) if stamps else None,
        grace_minutes=grace,
        local_sha=local_sha,
        awaiting_push_reason=awaiting_push_reason,
    )


class ParseBaselineTests(unittest.TestCase):
    def test_parses_a_governed_entry(self) -> None:
        text = "# a comment\n\nworkflow=CI | owner=wayne | card=CI-WATCH-CONSOLE-001 | expiry=2099-01-01 | flaky\n"
        (parsed,) = mod.parse_baseline(text)
        self.assertEqual(parsed.workflow, "CI")
        self.assertEqual(parsed.owner, "wayne")
        self.assertEqual(parsed.card, "CI-WATCH-CONSOLE-001")
        self.assertEqual(parsed.expiry.isoformat(), "2099-01-01")
        self.assertIn("flaky", parsed.reason)

    def test_missing_governance_field_is_an_error_not_a_skip(self) -> None:
        with self.assertRaises(ValueError) as ctx:
            mod.parse_baseline("workflow=CI | owner=wayne | expiry=2099-01-01 | no card\n")
        self.assertIn("card", str(ctx.exception))

    def test_unparseable_expiry_is_an_error(self) -> None:
        with self.assertRaises(ValueError):
            mod.parse_baseline("workflow=CI | owner=w | card=C | expiry=soon | reason\n")

    def test_missing_workflow_prefix_is_an_error(self) -> None:
        with self.assertRaises(ValueError):
            mod.parse_baseline("CI | owner=w | card=C | expiry=2099-01-01 | reason\n")

    def test_expired_entry_reports_expired(self) -> None:
        (parsed,) = mod.parse_baseline("workflow=CI | owner=w | card=C | expiry=2000-01-01 | old\n")
        self.assertTrue(parsed.expired)

    def test_live_entry_is_not_expired(self) -> None:
        (parsed,) = mod.parse_baseline("workflow=CI | owner=w | card=C | expiry=2099-01-01 | live\n")
        self.assertFalse(parsed.expired)


class NewestPerWorkflowTests(unittest.TestCase):
    def test_newest_completed_run_wins(self) -> None:
        runs = [
            run_row("CI", "failure", NOW - timedelta(hours=2)),
            run_row("CI", "success", NOW - timedelta(hours=1)),
        ]
        (status,) = mod.newest_per_workflow(runs)
        self.assertEqual(status.conclusion, "success")

    def test_cancelled_is_skipped_so_it_never_reds(self) -> None:
        runs = [
            run_row("CI", "cancelled", NOW - timedelta(hours=1)),
            run_row("CI", "success", NOW - timedelta(hours=2)),
        ]
        (status,) = mod.newest_per_workflow(runs)
        self.assertEqual(status.conclusion, "success")

    def test_each_workflow_tracked_separately(self) -> None:
        runs = [
            run_row("CI", "success", NOW),
            run_row("Nightly Full Suite", "failure", NOW),
        ]
        by_name = {s.workflow: s for s in mod.newest_per_workflow(runs)}
        self.assertFalse(by_name["CI"].red)
        self.assertTrue(by_name["Nightly Full Suite"].red)

    def test_an_unfinished_run_is_pending_and_has_no_verdict(self) -> None:
        runs = [run_row("CI", "", NOW, status="in_progress")]
        (status,) = mod.newest_per_workflow(runs)
        self.assertTrue(status.pending)
        self.assertEqual(status.conclusion, "")
        self.assertFalse(status.red)

    def test_queued_run_does_not_replace_the_last_verdict(self) -> None:
        # The console's shape: a queued (not cancelled) run sits on top of the last
        # completed verdict, which is still the PREVIOUS commit's.
        runs = [
            run_row("CI", "", NOW, status="queued", sha=TIP),
            run_row("CI", "success", NOW - timedelta(hours=1), sha=OTHER),
        ]
        (status,) = mod.newest_per_workflow(runs)
        self.assertTrue(status.pending)
        self.assertEqual(status.head_sha, OTHER)
        self.assertEqual(status.conclusion, "success")

    def test_an_unparseable_timestamp_cannot_displace_a_known_verdict(self) -> None:
        """A malformed createdAt must not make an older run look like the newest.

        The failure this catches: `_parse_ts` returns None, and the old comparison
        treated that as "not older", so the malformed row overwrote a real verdict.
        A red run with a corrupt timestamp could then be reported as the tip's
        conclusion — or hide one.
        """
        malformed = run_row("CI", "failure", NOW, sha=OTHER)
        malformed["createdAt"] = "not-a-timestamp"
        runs = [
            run_row("CI", "success", NOW - timedelta(hours=1), sha=TIP),
            malformed,
        ]
        (status,) = mod.newest_per_workflow(runs)
        self.assertEqual(status.conclusion, "success")
        self.assertEqual(status.head_sha, TIP)

    def test_a_known_timestamp_replaces_a_verdict_with_unknown_time(self) -> None:
        """The inverse ordering: a timed run outranks one that cannot be placed."""
        malformed = run_row("CI", "success", NOW, sha=OTHER)
        malformed["createdAt"] = "not-a-timestamp"
        runs = [
            malformed,
            run_row("CI", "failure", NOW - timedelta(hours=1), sha=TIP),
        ]
        (status,) = mod.newest_per_workflow(runs)
        self.assertEqual(status.conclusion, "failure")
        self.assertEqual(status.head_sha, TIP)


class EvaluateRedTests(unittest.TestCase):
    def test_red_run_for_the_tip_without_exemption_blocks(self) -> None:
        report = evaluate([run_row("CI", "failure", NOW)])
        self.assertTrue(report.failing)
        self.assertEqual([s.workflow for s in report.red], ["CI"])

    def test_red_run_exempted_by_a_live_entry_does_not_block(self) -> None:
        report = evaluate([run_row("CI", "failure", NOW)], [entry("CI", expiry=FUTURE)])
        self.assertFalse(report.failing)
        self.assertEqual(len(report.exempted), 1)

    def test_expired_exemption_does_not_exempt_and_itself_fails(self) -> None:
        report = evaluate([run_row("CI", "failure", NOW)], [entry("CI", expiry=PAST)])
        self.assertTrue(report.failing)
        self.assertEqual(len(report.red), 1)
        self.assertEqual(len(report.expired_entries), 1)

    def test_a_red_tip_with_commits_ahead_is_reported_but_does_not_block(self) -> None:
        """A repair push must be possible while the tip it repairs is red.

        Measured 2026-10-30: a red main made tools/lint.sh refuse the commit that
        fixed it, and the documented escape (CI_STATUS_ALLOW_UNKNOWN=1) relaxes
        UNKNOWN, not RED, so there was no override at all.
        """
        report = evaluate(
            [run_row("CI", "failure", NOW)],
            local_sha=OTHER,
            awaiting_push_reason="local HEAD is not the pushed tip",
        )
        # Named, not swallowed: the red is still in the report.
        self.assertEqual([s.workflow for s in report.red], ["CI"])
        self.assertTrue(report.repair_queued)
        self.assertFalse(report.failing)

    def test_a_red_tip_with_nothing_ahead_still_blocks(self) -> None:
        """The exemption is for a queued repair, not for red main in general."""
        report = evaluate([run_row("CI", "failure", NOW)])
        self.assertFalse(report.repair_queued)
        self.assertTrue(report.failing)

    def test_an_expired_exemption_still_blocks_during_a_repair(self) -> None:
        """A lapsed waiver is a fact about the baseline, not about this push."""
        report = evaluate(
            [run_row("CI", "failure", NOW)],
            [entry("CI", expiry=PAST)],
            local_sha=OTHER,
            awaiting_push_reason="local HEAD is not the pushed tip",
        )
        self.assertTrue(report.repair_queued)
        self.assertTrue(report.failing)

    def test_exemption_for_a_different_workflow_does_not_leak(self) -> None:
        report = evaluate(
            [run_row("CI", "failure", NOW)],
            [entry("Nightly Full Suite", expiry=FUTURE)],
        )
        self.assertTrue(report.failing)
        self.assertEqual(len(report.red), 1)

    def test_green_run_reports_nothing_red(self) -> None:
        report = evaluate([run_row("CI", "success", NOW)])
        self.assertFalse(report.failing)
        self.assertTrue(report.green)

    def test_timed_out_and_startup_failure_are_red(self) -> None:
        for conclusion in ("timed_out", "startup_failure", "action_required"):
            with self.subTest(conclusion=conclusion):
                report = evaluate([run_row("CI", conclusion, NOW)])
                self.assertTrue(report.failing)


class SupersededAndPendingTests(unittest.TestCase):
    """The measured console difference — a superseded run queues, it is not cancelled."""

    def test_a_green_for_another_commit_is_not_this_heads_green(self) -> None:
        report = evaluate([run_row("CI", "success", NOW, sha=OTHER)])
        self.assertEqual(len(report.superseded), 1)
        self.assertFalse(report.green)
        self.assertFalse(report.failing)

    def test_a_red_for_another_commit_is_not_this_heads_red(self) -> None:
        report = evaluate([run_row("CI", "failure", NOW, sha=OTHER)])
        self.assertEqual(report.red, [])
        self.assertFalse(report.failing)
        self.assertEqual(len(report.superseded), 1)

    def test_a_queued_run_for_the_tip_is_no_verdict_yet(self) -> None:
        runs = [
            run_row("CI", "", NOW, status="queued", sha=TIP),
            run_row("CI", "success", NOW - timedelta(hours=1), sha=OTHER),
        ]
        report = evaluate(runs)
        self.assertEqual(len(report.pending), 1)
        self.assertEqual(report.superseded, [])
        self.assertFalse(report.green)
        self.assertFalse(report.failing)

    def test_a_workflow_with_only_a_queued_run_is_pending(self) -> None:
        report = evaluate([run_row("CI", "", NOW, status="in_progress", sha=TIP)])
        self.assertEqual(len(report.pending), 1)
        self.assertFalse(report.green)

    def test_a_tip_verdict_together_with_a_pending_rerun_is_still_green(self) -> None:
        runs = [
            run_row("CI", "", NOW, status="queued", sha=TIP),
            run_row("CI", "success", NOW - timedelta(minutes=5), sha=TIP),
        ]
        report = evaluate(runs)
        self.assertEqual(report.pending, [])
        self.assertTrue(report.green)


class EvaluateDarkTests(unittest.TestCase):
    def test_no_push_run_at_all_is_dark(self) -> None:
        report = evaluate([], tip_at=NOW)
        self.assertTrue(report.dark)

    def test_commit_newer_than_newest_push_run_is_dark(self) -> None:
        report = evaluate(
            [run_row("CI", "success", NOW - timedelta(hours=2))],
            tip_at=NOW,
        )
        self.assertTrue(report.dark)

    def test_run_within_the_grace_window_is_not_dark(self) -> None:
        report = evaluate(
            [run_row("CI", "success", NOW - timedelta(minutes=5))],
            tip_at=NOW,
        )
        self.assertFalse(report.dark)

    def test_a_fresh_SCHEDULED_run_does_not_clear_dark(self) -> None:
        # nightly.yml is schedule-driven by design: it says nothing about whether a
        # push produced a run, so DARK is judged on push-triggered runs only.
        report = evaluate(
            [run_row("Nightly Full Suite", "success", NOW, event="schedule")],
            tip_at=NOW,
        )
        self.assertTrue(report.dark)

    def test_a_fresh_push_run_does_clear_dark(self) -> None:
        report = evaluate([run_row("CI", "success", NOW)], tip_at=NOW)
        self.assertFalse(report.dark)

    def test_dark_alone_does_not_block(self) -> None:
        report = evaluate([], tip_at=NOW)
        self.assertTrue(report.dark)
        self.assertFalse(report.failing)


class AwaitingPushTests(unittest.TestCase):
    def test_local_head_ahead_is_awaiting_push_not_dark_not_failing(self) -> None:
        report = evaluate(
            [run_row("CI", "success", NOW)],
            tip_at=NOW,
            local_sha=OTHER,
            awaiting_push_reason="local HEAD is not the pushed tip",
        )
        self.assertTrue(report.awaiting_push)
        self.assertFalse(report.dark)
        self.assertFalse(report.failing)
        self.assertTrue(report.green)


class FeedStalenessTests(unittest.TestCase):
    def test_backwards_is_stale(self) -> None:
        self.assertTrue(mod._feed_went_backwards(NOW, NOW + timedelta(minutes=1)))

    def test_forward_is_not_stale(self) -> None:
        self.assertFalse(mod._feed_went_backwards(NOW, NOW - timedelta(minutes=1)))

    def test_equal_is_not_stale(self) -> None:
        self.assertFalse(mod._feed_went_backwards(NOW, NOW))

    def test_missing_either_side_is_not_stale(self) -> None:
        self.assertFalse(mod._feed_went_backwards(None, NOW))
        self.assertFalse(mod._feed_went_backwards(NOW, None))


class TestPushedTipAndSlug:
    """Plain pytest class: these cases take the `monkeypatch` fixture."""

    def test_parses_the_commit_payload(self, monkeypatch) -> None:
        monkeypatch.setattr(
            mod,
            "_gh_json",
            lambda args, *, timeout: {
                "sha": TIP,
                "commit": {"committer": {"date": "2026-09-26T10:00:00Z"}},
            },
        )
        sha, stamp = mod.pushed_tip("owner/name", "main")
        assert sha == TIP
        assert stamp == datetime(2026, 9, 26, 10, 0, tzinfo=UTC)

    def test_missing_committer_date_is_no_time_not_an_error(self, monkeypatch) -> None:
        monkeypatch.setattr(mod, "_gh_json", lambda args, *, timeout: {"sha": TIP})
        sha, stamp = mod.pushed_tip("owner/name", "main")
        assert sha == TIP
        assert stamp is None

    def test_non_object_payload_is_unknown(self, monkeypatch) -> None:
        monkeypatch.setattr(mod, "_gh_json", lambda args, *, timeout: [])
        with pytest.raises(mod.CiStatusUnknown):
            mod.pushed_tip("owner/name", "main")

    def test_slug_is_derived_from_the_origin_remote(self) -> None:
        slug = mod.repo_slug()
        assert slug.count("/") == 1
        assert not slug.startswith("/")

    def test_cache_file_lives_inside_dot_git(self) -> None:
        # Never committed, and therefore needs no .gitignore entry.
        assert ".git" in mod.CACHE_FILE.parts

    def test_the_baseline_sits_with_the_other_baselines(self) -> None:
        # Location and governance, NOT emptiness.  The file's own header says an entry
        # legitimately exists while the commit that fixes a red main is being pushed, so
        # asserting the shipped file parses to [] made the Python suite red for exactly
        # the exemption this repo's own gate had parked: measured 2026-09-30, it was the
        # ONLY remaining failure of runs e852b434 and 5a1a75ca, with every other job
        # green.  An empty file is a state here, not a rule — `parse_baseline` is what
        # rejects a malformed or ungoverned entry, and expiry is the deadline the gate
        # itself enforces, so the assertions below are the ones that carry meaning.
        assert mod.BASELINE_FILE.parent.name == "tools"
        assert mod.BASELINE_FILE.exists()
        entries = mod.parse_baseline(mod.BASELINE_FILE.read_text())
        for entry in entries:
            assert not entry.expired, f"{entry.workflow}: exemption expired {entry.expiry}"

    def test_the_repo_root_resolves(self) -> None:
        assert str(mod.REPO_DIR) == REPO_ROOT


class TestMainUnknown:
    """An unreadable verdict is UNKNOWN, never green."""

    @staticmethod
    def _patch(monkeypatch, tmp_path) -> None:
        monkeypatch.setattr(mod, "CACHE_FILE", tmp_path / "ci.json")

        def boom(*args: object, **kwargs: object) -> None:
            raise mod.CiStatusUnknown("no egress")

        monkeypatch.setattr(mod, "repo_slug", boom)
        monkeypatch.setattr(mod, "local_head", lambda: (TIP, NOW))
        monkeypatch.setattr(mod, "pushed_tip", lambda slug, branch: (TIP, NOW))

    def test_unknown_warns_and_passes_without_strict(self, monkeypatch, tmp_path, capsys) -> None:
        self._patch(monkeypatch, tmp_path)
        assert mod.main([]) == 0
        assert "UNKNOWN" in capsys.readouterr().err

    def test_unknown_is_fatal_with_strict(self, monkeypatch, tmp_path) -> None:
        self._patch(monkeypatch, tmp_path)
        assert mod.main(["--strict-unknown"]) == 2

    def test_unknown_is_never_green_in_json(self, monkeypatch, tmp_path, capsys) -> None:
        self._patch(monkeypatch, tmp_path)
        mod.main(["--json"])
        payload = json.loads(capsys.readouterr().out)
        assert payload["unknown"]
        assert not payload.get("green", False)


class TestCachedReplay:
    """A replayed probe must not invent a verdict the live one did not have."""

    def test_a_cached_probe_does_not_claim_green_for_an_unfinished_tip(self, monkeypatch, tmp_path, capsys) -> None:
        # Found live on 2026-09-26: the cache stored only red/exempted, so a replay for a tip
        # whose run had not finished reported green: true.  The exit code was unaffected
        # (`failing` drives it), but the claim was wrong, so pending/superseded are cached now.
        cache = tmp_path / "ci.json"
        cache.write_text(
            json.dumps(
                {
                    "checked_at": datetime.now(UTC).isoformat(),
                    "branch": "main",
                    "tip_sha": TIP,
                    "red": [],
                    "exempted": [],
                    "pending": [{"workflow": "CI", "sha": TIP}],
                    "superseded": [{"workflow": "Nightly Full Suite", "sha": OTHER}],
                    "dark": False,
                    "dark_reason": "",
                    "newest_push_run_at": NOW.isoformat(),
                    "local_sha": TIP,
                    "awaiting_push_reason": "",
                }
            )
        )
        monkeypatch.setattr(mod, "CACHE_FILE", cache)
        assert mod.main(["--json"]) == 0
        payload = json.loads(capsys.readouterr().out)
        assert [(i["workflow"], i["reason"]) for i in payload["no_verdict_yet"]] == [
            ("Nightly Full Suite", "superseded"),
            ("CI", "pending"),
        ]
        assert payload["green"] is False

    def test_a_cached_probe_does_not_replay_a_stale_awaiting_push(self, monkeypatch, tmp_path, capsys) -> None:
        # Criterion: card CI-STATUS-CACHE-001 (measured 2026-10-24) — after a successful
        # push the cached probe still printed "local HEAD … is not the pushed tip …",
        # while `git rev-list --left-right --count origin/main...HEAD` was `0 0`.  The
        # payload cannot tell whether the push landed after it was written, so the
        # conclusion must not be replayed as a current fact.
        cache = tmp_path / "ci.json"
        stale_reason = (
            f"local HEAD {TIP[:12]} is not the pushed tip {OTHER[:12]} — commits "
            "are awaiting push, so no run for them is expected yet"
        )
        cache.write_text(
            json.dumps(
                {
                    "checked_at": datetime.now(UTC).isoformat(),
                    "branch": "main",
                    "tip_sha": OTHER,
                    "red": [],
                    "exempted": [],
                    "pending": [],
                    "superseded": [],
                    "dark": False,
                    "dark_reason": "",
                    "newest_push_run_at": NOW.isoformat(),
                    "local_sha": TIP,
                    "awaiting_push_reason": stale_reason,
                }
            )
        )
        monkeypatch.setattr(mod, "CACHE_FILE", cache)
        assert mod.main([]) == 0
        out = capsys.readouterr().out
        assert stale_reason not in out
        assert "awaiting push   : not re-checked" in out

    def test_a_cached_replay_reports_awaiting_push_as_unverified_in_json(self, monkeypatch, tmp_path, capsys) -> None:
        cache = tmp_path / "ci.json"
        cache.write_text(
            json.dumps(
                {
                    "checked_at": datetime.now(UTC).isoformat(),
                    "branch": "main",
                    "tip_sha": OTHER,
                    "red": [],
                    "exempted": [],
                    "pending": [],
                    "superseded": [],
                    "dark": False,
                    "dark_reason": "",
                    "newest_push_run_at": NOW.isoformat(),
                    "local_sha": TIP,
                    "awaiting_push_reason": (f"local HEAD {TIP[:12]} is not the pushed tip {OTHER[:12]}"),
                }
            )
        )
        monkeypatch.setattr(mod, "CACHE_FILE", cache)
        assert mod.main(["--json"]) == 0
        payload = json.loads(capsys.readouterr().out)
        assert payload["awaiting_push"] is False
        assert payload["awaiting_push_reason"] == ""
        assert payload["awaiting_push_unverified"] is True


class TestMainMutationProof:
    """The card's acceptance: the gate must be provably red-able by mutation."""

    @staticmethod
    def _patch(monkeypatch, tmp_path, runs) -> None:
        monkeypatch.setattr(mod, "CACHE_FILE", tmp_path / "ci.json")
        # An ABSENT baseline, so this class is isolated from whatever the SHIPPED file
        # currently parks.  This class proves the gate is red-able by mutation, and a
        # shipped exemption masks exactly that: measured 2026-09-30, the console's own
        # CI entry exempted the flipped conclusion, so the mutation returned 0.  CI's
        # own run never showed it because pytest runs with `-x` there and stopped at an
        # earlier case in this file — replicate the job locally to see both.
        monkeypatch.setattr(mod, "BASELINE_FILE", tmp_path / "no-baseline.txt")
        monkeypatch.setattr(mod, "repo_slug", lambda: "owner/name")
        monkeypatch.setattr(mod, "local_head", lambda: (TIP, NOW))
        monkeypatch.setattr(mod, "pushed_tip", lambda slug, branch: (TIP, NOW))
        monkeypatch.setattr(mod, "_run_gh", lambda args, *, timeout: list(runs))

    def test_the_same_fixture_is_green_then_red_by_one_field(self, monkeypatch, tmp_path) -> None:
        runs = [run_row("CI", "success", NOW)]
        self._patch(monkeypatch, tmp_path, runs)
        assert mod.main(["--fail"]) == 0

        # MUTATION: flip the conclusion only, and re-probe past the cache.
        runs[0]["conclusion"] = "failure"
        monkeypatch.setattr(mod, "CACHE_FILE", tmp_path / "ci-mutated.json")
        assert mod.main(["--fail"]) == 1

    def test_red_is_exempted_by_the_baseline_file(self, monkeypatch, tmp_path) -> None:
        baseline = tmp_path / "ci-status-baseline.txt"
        baseline.write_text(
            "workflow=CI | owner=wayne | card=CI-WATCH-CONSOLE-001 "
            f"| expiry={(date.today() + timedelta(days=1)).isoformat()} | being fixed\n"
        )
        self._patch(monkeypatch, tmp_path, [run_row("CI", "failure", NOW)])
        monkeypatch.setattr(mod, "BASELINE_FILE", baseline)
        assert mod.main(["--fail"]) == 0

    def test_a_malformed_baseline_fails_loudly(self, monkeypatch, tmp_path) -> None:
        baseline = tmp_path / "ci-status-baseline.txt"
        baseline.write_text("workflow=CI | owner=wayne | expiry=2099-01-01 | no card\n")
        self._patch(monkeypatch, tmp_path, [run_row("CI", "success", NOW)])
        monkeypatch.setattr(mod, "BASELINE_FILE", baseline)
        assert mod.main(["--fail"]) == 1

    def test_the_cache_short_circuits_a_second_probe(self, monkeypatch, tmp_path) -> None:
        calls = {"n": 0}

        def counting_run_gh(args: list[str], *, timeout: int) -> list[dict]:
            calls["n"] += 1
            return [run_row("CI", "success", NOW)]

        self._patch(monkeypatch, tmp_path, [])
        monkeypatch.setattr(mod, "_run_gh", counting_run_gh)
        assert mod.main(["--fail"]) == 0
        assert mod.main(["--fail"]) == 0
        assert calls["n"] == 1


class TestCLISurface:
    def test_print_baseline_shows_the_format(self, capsys) -> None:
        assert mod.main(["--print-baseline"]) == 0
        assert "workflow=<name> | owner=<owner> | card=<card> | expiry=YYYY-MM-DD" in (capsys.readouterr().out)


class TestGhResolutionOrder:
    """Where ``gh`` comes from, and that the call site actually uses it.

    The failure this pins is silent by construction: the gate exits 0 on UNKNOWN, so a
    caller whose PATH cannot reach ``gh`` used to read UNKNOWN as health. Measured
    2026-09-27 on the CI runner's service PATH
    (/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/snap/bin): every verdict degraded
    to UNKNOWN while tools/lint.sh printed PASS. ``gh_binary()`` now walks
    ``shutil.which("gh")`` and then ``GH_FALLBACKS``.

    Modelled on the investigator repo's ``TestGhResolutionOrder`` (its CI-WATCH-002), and
    deliberately in that stronger shape: each candidate is a REAL executable whose stdout
    names which one ran, so these cases observe which program actually EXECUTED — through
    ``_gh_json``, the one choke point every ``gh`` call passes through (``_run_gh`` wraps
    it, and the commits query calls it directly) — rather than that a helper returned a
    string. ``shutil`` is faked at the MODULE's own binding, never globally, so no other
    module's ``shutil`` use is disturbed.
    """

    @staticmethod
    def _script(path: Path, marker: str) -> Path:
        """An executable ``sh`` script whose stdout names it."""
        path.write_text(f'#!/bin/sh\necho \'{{"used": "{marker}"}}\'\n', encoding="utf-8")
        path.chmod(0o755)
        return path

    @staticmethod
    def _which_finds_nothing(monkeypatch) -> None:
        monkeypatch.setattr(mod, "shutil", SimpleNamespace(which=lambda name: None))

    def test_which_wins_over_the_fallbacks(self, tmp_path, monkeypatch) -> None:
        on_path = self._script(tmp_path / "gh-on-path", "which")
        fallback = self._script(tmp_path / "gh-fallback", "fallback")
        monkeypatch.setattr(mod, "shutil", SimpleNamespace(which=lambda name: str(on_path)))
        monkeypatch.setattr(mod, "GH_FALLBACKS", (str(fallback),))
        assert mod._gh_json([], timeout=30) == {"used": "which"}

    def test_repo_shim_gets_real_cli_on_path(self, tmp_path, monkeypatch) -> None:
        repo = tmp_path / "repo"
        repo_shim = repo / "bin" / "gh"
        repo_shim.parent.mkdir(parents=True)
        linuxbrew_dir = tmp_path / "linuxbrew"
        linuxbrew_dir.mkdir()
        real = self._script(linuxbrew_dir / "gh", "fallback")
        repo_shim.write_text(
            f'#!/bin/sh\ncase "$PATH" in "{real.parent}":*) printf \'{{"used": "shim"}}\\n\' ;; *) exit 91 ;; esac\n',
            encoding="utf-8",
        )
        repo_shim.chmod(0o755)
        path_dir = tmp_path / "path"
        path_dir.mkdir()
        path_shim = path_dir / "gh"
        path_shim.symlink_to(repo_shim)
        monkeypatch.setattr(mod, "REPO_DIR", repo)
        monkeypatch.setattr(mod, "shutil", SimpleNamespace(which=lambda name: str(path_shim)))
        monkeypatch.setattr(mod, "GH_FALLBACKS", (str(path_shim), str(real)))
        assert mod._gh_json([], timeout=30) == {"used": "shim"}

    def test_a_fallback_is_used_when_which_finds_nothing(self, tmp_path, monkeypatch) -> None:
        fallback = self._script(tmp_path / "gh-fallback", "fallback")
        self._which_finds_nothing(monkeypatch)
        monkeypatch.setattr(mod, "GH_FALLBACKS", (str(tmp_path / "absent"), str(fallback)))
        assert mod._gh_json([], timeout=30) == {"used": "fallback"}

    def test_a_non_executable_fallback_is_skipped(self, tmp_path, monkeypatch) -> None:
        """A file that exists but cannot execute is not a usable gh."""
        present_but_not_executable = tmp_path / "gh-not-executable"
        present_but_not_executable.write_text("#!/bin/sh\necho '{}'\n", encoding="utf-8")
        usable = self._script(tmp_path / "gh-usable", "fallback")
        self._which_finds_nothing(monkeypatch)
        monkeypatch.setattr(mod, "GH_FALLBACKS", (str(present_but_not_executable), str(usable)))
        assert mod._gh_json([], timeout=30) == {"used": "fallback"}

    def test_a_which_hit_that_is_a_directory_is_skipped(self, tmp_path, monkeypatch) -> None:
        """Measured 2026-12-11 on the CI runner: ../bin/gh resolved to the repo's bin DIR.

        Inside a job the runner is the cwd, so ``shutil.which("gh")`` found ``./bin/gh`` and
        ``.resolve()`` produced ``$cwd/bin`` — a directory.  ``_gh_environment`` prepended it
        to PATH, the shim saw only itself, and the gate read "refusing to exec itself" as
        strict-unknown, failing both lint jobs on a tree whose own lint passes.

        What this case would catch: a directory accepted as "the real gh", which the shim
        then cannot use — the shim is the executor here, and it must reach a real binary.
        """
        repo = tmp_path / "repo"
        bin_dir = repo / "bin"
        bin_dir.mkdir(parents=True)
        repo_shim = bin_dir / "gh"
        (tmp_path / "npm-global").mkdir()
        real = self._script(tmp_path / "npm-global" / "gh", "real")
        # The SHIM is what executes, so ghost an `gh` binary inside bin/ itself — the same
        # shape as ~/.local/bin/gh in the real tree.  Without it, which()→bin/ reaches
        # _gh_json's cmd[0] as a directory, and this case would only prove that a
        # directory cannot be EXECUTED, not that it was skipped.
        (bin_dir / "gh").write_text(
            f'#!/bin/sh\ncase "$PATH" in "{real.parent}":*) printf \'{{"used": "shim"}}\\n\' ;; *) exit 91 ;; esac\n',
            encoding="utf-8",
        )
        repo_shim.chmod(0o755)
        monkeypatch.setattr(mod, "REPO_DIR", repo)
        monkeypatch.setattr(mod, "shutil", SimpleNamespace(which=lambda name: str(bin_dir)))
        monkeypatch.setattr(mod, "GH_FALLBACKS", (str(bin_dir), str(real)))
        # gh_binary() now refuses a DIRECTORY (2026-12-11) and resolves the real CLI from
        # the fallbacks; _gh_environment must reject the same directory when the SHIM is
        # the resolved executable.
        assert mod.gh_binary() == str(real)
        env = mod._gh_environment(str(repo_shim))
        assert env is not None, "a directory hit left the shim with no real gh"
        assert env["PATH"].split(":")[0] == str(real.parent), env["PATH"]
        assert mod._gh_json([], timeout=30) == {"used": "real"}

    def test_nothing_resolvable_raises_unknown(self, tmp_path, monkeypatch) -> None:
        # gh_binary() falls back to the bare name "gh", which does not exist here, so the
        # exec fails — and the gate must say UNKNOWN rather than return something plausible.
        self._which_finds_nothing(monkeypatch)
        monkeypatch.setattr(mod, "GH_FALLBACKS", (str(tmp_path / "absent"),))
        with pytest.raises(mod.CiStatusUnknown):
            mod._gh_json([], timeout=30)


class TestRetryBackoff:
    """Card d486cea2: a stale run window is retried with a BACKOFF, and gets more
    attempts than a network/403 failure — without softening the fail-closed default.

    A transient stale window cleared in a minute or two, yet a single retry with no
    pause could still catch the same stale window and refuse a push.  Each case here
    pins a number: the backoff between attempts, and the two DIFFERENT attempt caps.
    """

    @staticmethod
    def _patch(monkeypatch, tmp_path, run_gh, watermark: datetime) -> list[float]:
        # A cache with ONLY the high-water mark is stale (no checked_at), so it
        # supplies the watermark for the backwards check without short-circuiting.
        cache = tmp_path / "ci.json"
        cache.write_text(json.dumps({"newest_push_run_at": watermark.isoformat()}), encoding="utf-8")
        monkeypatch.setattr(mod, "CACHE_FILE", cache)
        monkeypatch.setattr(mod, "BASELINE_FILE", tmp_path / "no-baseline.txt")
        monkeypatch.setattr(mod, "repo_slug", lambda: "owner/name")
        monkeypatch.setattr(mod, "local_head", lambda: (TIP, NOW))
        monkeypatch.setattr(mod, "pushed_tip", lambda slug, branch: (TIP, NOW))
        monkeypatch.setattr(mod, "_run_gh", run_gh)
        sleeps: list[float] = []
        # Patch the MODULE's own sleep seam, never the global time.sleep.
        monkeypatch.setattr(mod, "_sleep", sleeps.append)
        return sleeps

    def test_a_stale_window_clears_on_the_retry_and_a_backoff_is_taken(self, monkeypatch, tmp_path) -> None:
        watermark = NOW + timedelta(minutes=5)
        attempts = [
            [run_row("CI", "success", NOW - timedelta(hours=3))],  # backwards -> stale
            [run_row("CI", "success", watermark)],  # forward -> fresh
        ]
        seen = {"n": 0}

        def run_gh(args, *, timeout):
            i = min(seen["n"], len(attempts) - 1)
            seen["n"] += 1
            return list(attempts[i])

        sleeps = self._patch(monkeypatch, tmp_path, run_gh, watermark)
        assert mod.main(["--fail"]) == 0
        assert seen["n"] == 2
        assert sleeps == [mod._RETRY_BACKOFF_S]

    def test_a_network_failure_gets_the_network_cap(self, monkeypatch, tmp_path) -> None:
        seen = {"n": 0}

        def run_gh(args, *, timeout):
            seen["n"] += 1
            raise mod.CiStatusUnknown("gh HTTP 403")

        sleeps = self._patch(monkeypatch, tmp_path, run_gh, NOW)
        assert mod.main(["--fail", "--strict-unknown"]) == 2
        assert seen["n"] == mod._NETWORK_ATTEMPTS
        assert sleeps == [mod._RETRY_BACKOFF_S] * (mod._NETWORK_ATTEMPTS - 1)

    def test_a_persistent_stale_window_gets_the_stale_cap_and_fails_closed(self, monkeypatch, tmp_path) -> None:
        seen = {"n": 0}

        def run_gh(args, *, timeout):
            seen["n"] += 1
            return [run_row("CI", "success", NOW - timedelta(hours=3))]

        sleeps = self._patch(monkeypatch, tmp_path, run_gh, NOW)
        assert mod.main(["--fail", "--strict-unknown"]) == 2
        assert seen["n"] == mod._STALE_ATTEMPTS
        # The stale cap is strictly greater than the network cap (the card's ask).
        assert seen["n"] > mod._NETWORK_ATTEMPTS
        assert sleeps == [mod._RETRY_BACKOFF_S] * (mod._STALE_ATTEMPTS - 1)


def test_a_baseline_entry_renders_the_shared_governance_line() -> None:
    """Detects: a field dropped or reordered in the line the gate and notes share."""
    entry = mod.BaselineEntry(
        workflow="ci.yml",
        owner="wayne",
        card="CARD-1",
        expiry=date(2026, 12, 1),
        reason="known red",
        lineno=7,
    )
    assert entry.as_line() == ("workflow=ci.yml | owner=wayne | card=CARD-1 | expiry=2026-12-01 | known red")

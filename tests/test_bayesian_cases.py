"""Bayesian case collection: schema-complete, counted, never validating."""

from __future__ import annotations

import json
from pathlib import Path

from tools.autotune.bayesian_cases import (
    append_cases,
    cases_from_depth_record,
    read_cases,
    readiness,
)
from tools.autotune.cli import main


def _record(status: str = "certified", telemetry: str = "ok") -> dict:
    return {
        "status": status,
        "model": "/home/wayne/models/active/M/m.gguf",
        "reps": 3,
        "finalists": [
            {"name": "1024:512", "extra": "-b 1024 -ub 512"},
            {"name": "2048:512", "extra": "-b 2048 -ub 512"},
        ],
        "telemetry": {
            "1024:512": {"status": telemetry},
            "2048:512": {"status": "ok"},
        },
        "per_depth": {
            str(depth): {
                "depth": depth,
                "winner": "1024:512" if status == "certified" else None,
                "candidates": [
                    {
                        "name": "1024:512",
                        "mean_tps": 50.0,
                        "stddev_tps": 0.5,
                        "engine_build": "b13729",
                        "engine_commit": "a7309679f",
                        "backends": "CUDA",
                    },
                    {
                        "name": "2048:512",
                        "mean_tps": 45.0,
                        "stddev_tps": 0.4,
                        "engine_build": "b13729",
                        "engine_commit": "a7309679f",
                        "backends": "CUDA",
                    },
                ],
            }
            for depth in (0, 8192)
        },
    }


def test_depth_record_becomes_schema_complete_cases() -> None:
    cases = cases_from_depth_record(_record(), box="asus-n1n-rtx-spark", ts_utc="2026-12-30T00:00:00Z")
    assert len(cases) == 4
    eligible = [case for case in cases if case.eligible]
    assert len(eligible) == 2  # winner at depth 0 and 8192 only
    assert {case.depth for case in eligible} == {0, 8192}
    assert {case.group for case in eligible} == {
        "asus-n1n-rtx-spark|M/m.gguf|depth=0",
        "asus-n1n-rtx-spark|M/m.gguf|depth=8192",
    }
    assert all(case.engine_build == "b13729" and case.stddev_tps is not None for case in cases)


def test_provisional_unknown_telemetry_and_missing_box_are_not_eligible() -> None:
    provisional = cases_from_depth_record(_record("provisional"), box="asus-n1n-rtx-spark")
    assert not any(case.eligible for case in provisional)
    unknown = cases_from_depth_record(_record(telemetry="unknown"), box="asus-n1n-rtx-spark")
    assert not any(case.eligible for case in unknown)
    no_box = cases_from_depth_record(_record(), box="")
    assert not any(case.eligible for case in no_box)
    assert all(case.group == "" for case in no_box)


def test_append_read_and_readiness_counts_without_validation(tmp_path: Path) -> None:
    path = tmp_path / "bayesian-cases.jsonl"
    cases = cases_from_depth_record(_record(), box="asus-n1n-rtx-spark")
    assert append_cases(str(path), cases) == 4
    assert append_cases(str(path), cases) == 4
    loaded = read_cases(str(path))
    report = readiness(loaded, box="asus-n1n-rtx-spark")
    assert report["records_total"] == 8
    assert report["eligible_cases"] == 4
    assert report["groups"] == 2
    assert report["max_group_share"] == 0.5
    assert report["ready_to_validate"] is False
    assert report["validation_run"] is False
    assert report["decides_certification"] is False


def test_readiness_cli_counts_missing_file_as_zero(tmp_path: Path, capsys) -> None:
    path = tmp_path / "missing.jsonl"
    rc = main(["bayesian-readiness", "--file", str(path), "--box", "asus-n1n-rtx-spark", "--json"])
    assert rc == 0
    report = json.loads(capsys.readouterr().out)
    assert report["eligible_cases"] == 0
    assert report["groups"] == 0
    assert report["ready_to_validate"] is False

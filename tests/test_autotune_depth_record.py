"""Depth-record persistence: provisional can never read as certified."""

from __future__ import annotations

import copy
import json
from pathlib import Path

import pytest

from tools.autotune.depth_record import (
    DepthRecordError,
    certified_winner,
    read_depth_record,
    validate_depth_record,
    write_depth_record,
)

CERTIFIED = {
    "status": "certified",
    "provisional_reasons": [],
    "model": "m.gguf",
    "depths": [0, 8192],
    "winner": "base",
    "per_depth": {
        "0": {"depth": 0, "winner": "base", "margin_exceeds_noise": True,
              "candidates": [{"name": "base", "mean_tps": 266.0}, {"name": "q8kv", "mean_tps": 257.0}]},
        "8192": {"depth": 8192, "winner": "base", "margin_exceeds_noise": True,
                 "candidates": [{"name": "base", "mean_tps": 210.0}, {"name": "q8kv", "mean_tps": 197.0}]},
    },
    "errors": {},
}
PROVISIONAL = {
    **copy.deepcopy(CERTIFIED),
    "status": "provisional",
    "winner": None,
    "provisional_reasons": ["depth winners disagree: depth 0=base, depth 8192=q8kv"],
}


def test_certified_round_trip(tmp_path: Path) -> None:
    path = write_depth_record(tmp_path / "rec.json", CERTIFIED)
    assert read_depth_record(path)["winner"] == "base"
    assert certified_winner(CERTIFIED) == "base"


def test_provisional_never_yields_winner(tmp_path: Path) -> None:
    assert certified_winner(PROVISIONAL) is None
    path = write_depth_record(tmp_path / "rec.json", PROVISIONAL)
    assert certified_winner(read_depth_record(path)) is None


@pytest.mark.parametrize("mutate", [
    lambda r: r.update(winner="q8kv"),
    lambda r: r.update(provisional_reasons=["margin inside noise"]),
    lambda r: r["per_depth"]["8192"].update(margin_exceeds_noise=False),
    lambda r: r["per_depth"]["0"]["candidates"].append({"name": "ghost", "mean_tps": None}),
    lambda r: r.update(depths=[0]),
    lambda r: r.update(status="certified-ish"),
])
def test_tampered_certified_rejected(mutate) -> None:
    record = copy.deepcopy(CERTIFIED)
    mutate(record)
    with pytest.raises(DepthRecordError):
        validate_depth_record(record)
    assert certified_winner(record) is None


def test_provisional_with_winner_rejected() -> None:
    record = {**copy.deepcopy(PROVISIONAL), "winner": "base"}
    with pytest.raises(DepthRecordError):
        validate_depth_record(record)


def test_malformed_json_and_missing_file(tmp_path: Path) -> None:
    bad = tmp_path / "bad.json"
    bad.write_text("{not json", encoding="utf-8")
    with pytest.raises(DepthRecordError):
        read_depth_record(bad)
    with pytest.raises(DepthRecordError):
        read_depth_record(tmp_path / "absent.json")
    assert json.loads(json.dumps(CERTIFIED)) == CERTIFIED

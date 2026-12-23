"""Kill-then-resume falsifiers for depth-confirm pending records.

Dell 2026-12-22: a killed depth-confirm (rc=143) forced a full
re-autotune because finalists were never persisted.  These tests pin:
pending written before probing and cleared on completion, resume
re-probes from the record alone, and a changed registry row/model
refuses instead of probing stale finalists.
"""

from __future__ import annotations

import json
import os
import stat

from tools.autotune import cli
from tools.autotune.depth_pending import build_pending, load_pending, validate_pending, write_pending


def _fake_bench(tmp_path, *, fail=False):
    script = tmp_path / "llama-bench"
    rows = [
        {"n_prompt": 0, "n_gen": 128, "n_depth": 0, "avg_ts": 100.0, "stddev_ts": 1.0},
        {"n_prompt": 0, "n_gen": 128, "n_depth": 8192, "avg_ts": 90.0, "stddev_ts": 1.0},
    ]
    body = "import sys; sys.exit(9)" if fail else f"import json; print(json.dumps({rows!r}))"
    script.write_text(f"#!/usr/bin/env python3\n{body}\n")
    script.chmod(script.stat().st_mode | stat.S_IEXEC)
    return str(script)


def _setup(tmp_path):
    model = tmp_path / "m.gguf"
    model.write_bytes(b"gguf")
    registry = tmp_path / "models.conf"
    registry.write_text(f"11|MoE|{model.name}|x\n")
    return model, registry


def test_pending_round_trip_and_stale_guards(tmp_path):
    model, registry = _setup(tmp_path)
    pending = build_pending(
        model=str(model),
        finalists=["512:512=-b 512 -ub 512"],
        depths="0,8192",
        reps=3,
        rounds=1,
        ngl=28,
        score=True,
        sample_telemetry=False,
        llama_bench="llama-bench",
        out=str(tmp_path / "out.json"),
        registry=str(registry),
    )
    path = tmp_path / "pending.json"
    write_pending(str(path), pending)
    assert load_pending(str(path))["finalists"] == ["512:512=-b 512 -ub 512"]
    assert validate_pending(pending) == []
    registry.write_text(f"11|MoE|{model.name}|changed\n")
    assert any("registry row" in p for p in validate_pending(pending))
    registry.write_text(f"11|MoE|{model.name}|x\n")
    model.write_bytes(b"gguf-changed")
    assert any("model file changed" in p for p in validate_pending(pending))


def test_killed_probe_leaves_pending_and_resume_completes(tmp_path, monkeypatch):
    model, registry = _setup(tmp_path)
    pending_path = tmp_path / "dc.pending.json"
    out_path = tmp_path / "dc.json"

    # A kill mid-probe: KeyboardInterrupt stands in for SIGTERM (rc=143
    # at the shell); no record is written and pending must survive.
    def _killed(*a, **k):
        raise KeyboardInterrupt

    monkeypatch.setattr(cli, "confirm_finalists_at_depth", _killed)
    try:
        cli.main(
            [
                "depth-confirm",
                "--model",
                str(model),
                "--finalist",
                "a=-b 512 -ub 512",
                "--finalist",
                "b=-b 1024 -ub 256",
                "--out",
                str(out_path),
                "--pending-out",
                str(pending_path),
                "--registry",
                str(registry),
                "--llama-bench",
                _fake_bench(tmp_path),
            ]
        )
        raise AssertionError("kill should propagate")
    except KeyboardInterrupt:
        pass
    monkeypatch.undo()
    assert pending_path.exists(), "a non-completing probe must leave its finalists behind"
    # Resume with a working bench: no autotune, record written, pending cleared.
    rc = cli.main(
        [
            "depth-confirm-resume",
            "--pending",
            str(pending_path),
            "--llama-bench",
            _fake_bench(tmp_path),
        ]
    )
    assert rc in (0, 3)
    assert out_path.exists()
    assert json.loads(out_path.read_text())["status"] in ("certified", "provisional")
    assert not pending_path.exists(), "completion clears the pending record"


def test_resume_refuses_stale_registry_row(tmp_path, capsys):
    model, registry = _setup(tmp_path)
    pending = build_pending(
        model=str(model),
        finalists=["a=-b 512 -ub 512", "b=-b 1024 -ub 256"],
        depths="0,8192",
        reps=3,
        rounds=1,
        ngl=None,
        score=False,
        sample_telemetry=False,
        llama_bench=_fake_bench(tmp_path),
        out=str(tmp_path / "out.json"),
        registry=str(registry),
    )
    path = tmp_path / "pending.json"
    write_pending(str(path), pending)
    registry.write_text(f"12|MoE|{model.name}|renumbered\n")
    rc = cli.main(["depth-confirm-resume", "--pending", str(path)])
    assert rc == 2
    assert "refused" in capsys.readouterr().err
    assert path.exists(), "a refused resume keeps the record for inspection"
    assert os.path.exists(model)

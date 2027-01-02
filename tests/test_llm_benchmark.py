"""Tests for the opt-in local LLM performance benchmark."""

import json
import platform
import subprocess
import sys
import time
from collections.abc import Mapping
from pathlib import Path

import pytest

from _test_harness import SilentHTTPHandler, ephemeral_http_server
from tools import llm_benchmark


class _StreamingHandler(SilentHTTPHandler):
    def do_POST(self):
        length = int(self.headers["Content-Length"])
        request = json.loads(self.rfile.read(length))
        assert request["stream"] is True
        assert request["stream_options"]["include_usage"] is True
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        prompt = request["messages"][-1]["content"]
        events: tuple[Mapping[str, object], ...]
        if prompt == "server-error":
            events = ({"error": {"message": prompt}},)
        elif prompt == "reasoning-first":
            events = (
                {"choices": [{"delta": {"reasoning_content": "thinking"}}]},
                {"choices": [{"delta": {"content": "answer"}}]},
                {"choices": [{"delta": {}}], "usage": {"prompt_tokens": 17, "completion_tokens": 4}},
            )
        elif prompt == "reasoning-only":
            events = (
                {"choices": [{"delta": {"reasoning_content": "thinking step 1"}}]},
                {"choices": [{"delta": {"reasoning_content": " thinking step 2"}}]},
                {"choices": [{"delta": {}}], "usage": {"prompt_tokens": 17, "completion_tokens": 256}},
            )
        elif prompt == "empty-stream":
            events = ({"choices": [{"delta": {}}], "usage": {"prompt_tokens": 17, "completion_tokens": 1}},)
        elif prompt == "missing-usage":
            events = ({"choices": [{"delta": {"content": "answer"}}]},)
        else:
            assert prompt == "prompt text must never enter the report"
            events = (
                {"choices": [{"delta": {"content": "answer"}}]},
                {"choices": [{"delta": {}}], "usage": {"prompt_tokens": 17, "completion_tokens": 4}},
            )
        for event in events:
            self.wfile.write(f"data: {json.dumps(event)}\n\n".encode())
            self.wfile.flush()
            time.sleep(0.2 if prompt == "reasoning-first" and "reasoning_content" in json.dumps(event) else 0.01)
        self.wfile.write(b"data: [DONE]\n\n")
        self.wfile.flush()

    def log_message(self, _format, *_args):
        return


@pytest.fixture
def streaming_server():
    with ephemeral_http_server(_StreamingHandler) as (_server, base_url):
        yield base_url


def _write_artifact(path: Path, *, median: float, status: str = "complete", context: int = 4096):
    manifest = {
        "model_sha256": "abc123",
        "quantization": "Q4_K_M",
        "runtime_version": "test",
        "runtime_build": "fixture",
        "gpu_name": "fixture gpu",
        "gpu_driver": "1.0",
        "context_size": context,
        "max_tokens": 32,
        "concurrency": 1,
        "workloads": [
            {"id": "sample", "prompt_sha256": "prompt", "system_sha256": "", "max_tokens": 32, "temperature": 0.0}
        ],
    }
    payload = {
        "schema_version": llm_benchmark.SCHEMA_VERSION,
        "status": status,
        "manifest": manifest,
        "workloads": [
            {
                "id": "sample",
                "summary": {
                    "decode_tokens_per_second": {"median": median},
                },
            }
        ],
    }
    path.write_text(json.dumps(payload), encoding="utf-8")
    return path


def test_endpoint_refuses_remote_or_credential_urls():
    with pytest.raises(llm_benchmark.BenchmarkError, match="non-loopback"):
        llm_benchmark._local_endpoint("http://example.com:8080")
    with pytest.raises(llm_benchmark.BenchmarkError, match="loopback"):
        llm_benchmark._local_endpoint("http://user:secret@127.0.0.1:8080")
    assert llm_benchmark._local_endpoint("http://[::1]:8080") == ("http://[::1]:8080/v1/chat/completions")


def test_workload_loader_is_strict_and_rejects_duplicate_ids(tmp_path):
    path = tmp_path / "workloads.jsonl"
    path.write_text(
        '{"id":"one","prompt":"hi"}\n{"id":"one","prompt":"again"}\n',
        encoding="utf-8",
    )
    with pytest.raises(llm_benchmark.BenchmarkError, match="duplicate workload id"):
        llm_benchmark._load_workloads(path, 32)
    path.write_text('{"id":"one","prompt":"hi","max_tokens":true}\n', encoding="utf-8")
    with pytest.raises(llm_benchmark.BenchmarkError, match="positive integer"):
        llm_benchmark._load_workloads(path, 32)


def test_summary_reports_median_tail_and_failures():
    samples = [
        {
            "warmup": False,
            "status": "ok",
            "ttft_ms": 10,
            "end_to_end_ms": 30,
            "decode_tokens_per_second": 20,
            "observed_prompt_tokens_per_second": 100,
        },
        {
            "warmup": False,
            "status": "ok",
            "ttft_ms": 20,
            "end_to_end_ms": 50,
            "decode_tokens_per_second": 10,
            "observed_prompt_tokens_per_second": 50,
        },
        {"warmup": False, "status": "failed", "error": "timeout"},
        {"warmup": True, "status": "ok", "ttft_ms": 2},
    ]
    summary = llm_benchmark._summarize(samples)
    assert summary["sample_count"] == 3
    assert summary["success_count"] == 2
    assert summary["failure_count"] == 1
    assert summary["decode_tokens_per_second"]["median"] == 15
    assert summary["decode_tokens_per_second"]["p90"] == 19


def test_run_writes_reproducible_redacted_artifact_and_concurrency_metrics(
    tmp_path,
    streaming_server,
    monkeypatch,
):
    workload_file = tmp_path / "workloads.jsonl"
    prompt = "prompt text must never enter the report"
    workload_file.write_text(json.dumps({"id": "sanity", "prompt": prompt}) + "\n", encoding="utf-8")
    model_file = tmp_path / "model.gguf"
    model_file.write_bytes(b"test-model")
    output = tmp_path / "run.json"
    monkeypatch.setattr(llm_benchmark, "_gpu_metadata", lambda _index: (None, None))

    result = llm_benchmark.main(
        [
            "run",
            "--endpoint",
            streaming_server,
            "--workloads",
            str(workload_file),
            "--output",
            str(output),
            "--model-id",
            "fixture-model",
            "--model-file",
            str(model_file),
            "--quantization",
            "Q4_K_M",
            "--runtime-version",
            "fixture-version",
            "--runtime-build",
            "fixture-build",
            "--context-size",
            "4096",
            "--max-tokens",
            "32",
            "--repetitions",
            "3",
            "--warmups",
            "1",
            "--concurrency",
            "2",
        ]
    )

    assert result == 0
    artifact_text = output.read_text(encoding="utf-8")
    assert prompt not in artifact_text
    artifact = json.loads(artifact_text)
    assert artifact["schema_version"] == 1
    assert artifact["status"] == "complete"
    manifest = artifact["manifest"]
    assert len(manifest["model_sha256"]) == 64
    assert manifest["concurrency"] == 2
    assert manifest["cache_protocol"]["warmups_per_workload"] == 1
    row = artifact["workloads"][0]
    assert len(row["samples"]) == 8
    assert len(row["groups"]) == 4
    assert row["summary"]["success_count"] == 6
    assert row["summary"]["failure_count"] == 0
    assert row["summary"]["ttft_ms"]["median"] > 0
    assert row["summary"]["concurrency_group_decode_tokens_per_second"]["median"] > 0
    assert all(sample["status"] == "ok" for sample in row["samples"])


def test_stream_failures_are_not_converted_to_success(streaming_server):
    endpoint = llm_benchmark._local_endpoint(streaming_server)
    for prompt, message in (
        ("server-error", "inference server returned an error"),
        ("missing-usage", "omitted usage"),
        ("empty-stream", "without any generated token"),
    ):
        workload = {
            "id": "failure",
            "prompt": prompt,
            "system": "",
            "max_tokens": 8,
            "temperature": 0.0,
        }
        with pytest.raises(llm_benchmark.BenchmarkError, match=message) as exc_info:
            llm_benchmark._request_stream(endpoint, workload, 2, None)
        assert prompt not in str(exc_info.value)


def test_reasoning_only_stream_measures_ttft_and_decode(streaming_server):
    """A reasoning model emitting only reasoning_content within max_tokens still yields TTFT and decode."""
    endpoint = llm_benchmark._local_endpoint(streaming_server)
    workload = {
        "id": "reasoning-only",
        "prompt": "reasoning-only",
        "system": "",
        "max_tokens": 256,
        "temperature": 0.0,
    }
    sample = llm_benchmark._request_stream(endpoint, workload, 2, None)
    assert sample["status"] == "ok"
    assert sample["completion_tokens"] == 256
    assert sample["ttft_ms"] > 0
    assert sample["decode_tokens_per_second"] is not None
    assert sample["decode_tokens_per_second"] > 0


def test_runner_never_overwrites_artifact_without_force(tmp_path, capsys):
    output = tmp_path / "existing.json"
    output.write_text("preserve me", encoding="utf-8")
    with pytest.raises(llm_benchmark.BenchmarkError, match="output already exists"):
        llm_benchmark._atomic_json_write(output, {"ok": True}, force=False)
    assert output.read_text(encoding="utf-8") == "preserve me"

    workload = tmp_path / "workloads.jsonl"
    workload.write_text('{"id":"one","prompt":"hello"}\n', encoding="utf-8")
    model_file = tmp_path / "model.gguf"
    model_file.write_bytes(b"fixture")
    result = llm_benchmark.main(
        [
            "run",
            "--endpoint",
            "http://127.0.0.1:1",
            "--workloads",
            str(workload),
            "--output",
            str(output),
            "--model-id",
            "fixture",
            "--model-file",
            str(model_file),
            "--quantization",
            "Q4_K_M",
            "--runtime-version",
            "test",
            "--runtime-build",
            "fixture",
            "--context-size",
            "2048",
        ]
    )
    assert result == 2
    assert "output already exists" in capsys.readouterr().err
    assert output.read_text(encoding="utf-8") == "preserve me"


def test_runner_preserves_racing_output_created_after_initial_check(tmp_path, monkeypatch):
    output = tmp_path / "race.json"
    original_link = llm_benchmark.os.link

    def create_competing_output(source, destination):
        Path(destination).write_text("created concurrently", encoding="utf-8")
        return original_link(source, destination)

    monkeypatch.setattr(llm_benchmark.os, "link", create_competing_output)

    with pytest.raises(llm_benchmark.BenchmarkError, match="output already exists"):
        llm_benchmark._atomic_json_write(output, {"result": "new"}, force=False)

    assert output.read_text(encoding="utf-8") == "created concurrently"
    assert list(tmp_path.glob(".race.json.*.tmp")) == []


def test_comparison_rejects_incompatible_or_failed_runs(tmp_path):
    baseline = _write_artifact(tmp_path / "baseline.json", median=100)
    current = _write_artifact(tmp_path / "current.json", median=80)
    result = llm_benchmark.compare_artifacts(baseline, current, 10)
    assert result["compatible"] is True
    assert result["passed"] is False
    assert result["regressions"][0]["drop_pct"] == 20

    incompatible = _write_artifact(tmp_path / "incompatible.json", median=80, context=8192)
    result = llm_benchmark.compare_artifacts(baseline, incompatible, 10)
    assert result["compatible"] is False
    assert "context_size" in result["mismatches"]

    failed = _write_artifact(tmp_path / "failed.json", median=80, status="failed")
    result = llm_benchmark.compare_artifacts(baseline, failed, 10)
    assert result["compatible"] is False
    assert "status" in result["mismatches"]


@pytest.mark.parametrize("mutation", ["missing", "extra"])
def test_comparison_rejects_workload_rows_that_do_not_match_manifest(tmp_path, mutation):
    baseline = _write_artifact(tmp_path / "baseline.json", median=100)
    current = _write_artifact(tmp_path / "current.json", median=100)
    payload = json.loads(current.read_text(encoding="utf-8"))
    if mutation == "missing":
        payload["workloads"] = []
    else:
        payload["workloads"].append(
            {
                "id": "unmanifested",
                "summary": {"decode_tokens_per_second": {"median": 1}},
            }
        )
    current.write_text(json.dumps(payload), encoding="utf-8")

    with pytest.raises(
        llm_benchmark.BenchmarkError,
        match="workload rows do not match manifest workload definitions",
    ):
        llm_benchmark.compare_artifacts(baseline, current, 10)


def test_compare_cli_reports_regression_with_nonzero_status(tmp_path, capsys):
    baseline = _write_artifact(tmp_path / "baseline.json", median=100)
    current = _write_artifact(tmp_path / "current.json", median=80)
    result = llm_benchmark.main(
        [
            "compare",
            str(baseline),
            str(current),
            "--max-regression-pct",
            "10",
        ]
    )
    report = json.loads(capsys.readouterr().out)
    assert result == 1
    assert report["passed"] is False


def _write_artifact_with_samples(path: Path, rates: list[float]) -> Path:
    """An artefact carrying per-sample decode rates, the shape a real run writes."""
    manifest = {
        "model_sha256": "abc123",
        "quantization": "Q4_K_M",
        "runtime_version": "test",
        "runtime_build": "fixture",
        "gpu_name": "fixture gpu",
        "gpu_driver": "1.0",
        "context_size": 4096,
        "max_tokens": 32,
        "concurrency": 1,
        "workloads": [
            {
                "id": "sample",
                "prompt_sha256": "prompt",
                "system_sha256": "",
                "max_tokens": 32,
                "temperature": 0.0,
            }
        ],
    }
    payload = {
        "schema_version": llm_benchmark.SCHEMA_VERSION,
        "status": "complete",
        "manifest": manifest,
        "workloads": [
            {
                "id": "sample",
                "samples": [{"warmup": False, "status": "ok", "decode_tokens_per_second": rate} for rate in rates],
                "summary": {"decode_tokens_per_second": {"median": sorted(rates)[len(rates) // 2]}},
            }
        ],
    }
    path.write_text(json.dumps(payload), encoding="utf-8")
    return path


def _write_concurrent_artifact(path: Path, group_rates: list[float]) -> Path:
    """An artefact at concurrency 2, where throughput lives on the GROUP, not a sample."""
    manifest = {
        "model_sha256": "abc123",
        "quantization": "Q4_K_M",
        "runtime_version": "test",
        "runtime_build": "fixture",
        "gpu_name": "fixture gpu",
        "gpu_driver": "1.0",
        "context_size": 4096,
        "max_tokens": 32,
        "concurrency": 2,
        "workloads": [
            {
                "id": "sample",
                "prompt_sha256": "prompt",
                "system_sha256": "",
                "max_tokens": 32,
                "temperature": 0.0,
            }
        ],
    }
    median = sorted(group_rates)[len(group_rates) // 2]
    payload = {
        "schema_version": llm_benchmark.SCHEMA_VERSION,
        "status": "complete",
        "manifest": manifest,
        "workloads": [
            {
                "id": "sample",
                "samples": [
                    {"warmup": False, "status": "ok", "decode_tokens_per_second": rate / 2} for rate in group_rates
                ],
                "groups": [{"warmup": False, "status": "ok", "decode_tokens_per_second": rate} for rate in group_rates],
                "summary": {
                    "decode_tokens_per_second": {"median": median / 2},
                    "concurrency_group_decode_tokens_per_second": {"median": median},
                },
            }
        ],
    }
    path.write_text(json.dumps(payload), encoding="utf-8")
    return path


def test_concurrent_comparison_uses_the_group_population_for_welch(tmp_path):
    """Concurrency throughput must get a Welch interval, not a silent median fallback.

    The failure this catches: `_measured_rates` scans `samples`, but the group rate
    exists only on `groups`, so every concurrent comparison reported method="median"
    with sample_count 0 while still advertising the Welch rule.
    """
    baseline = _write_concurrent_artifact(tmp_path / "b.json", [99.0, 100.0, 101.0])
    current = _write_concurrent_artifact(tmp_path / "c.json", [79.0, 80.0, 81.0])

    report = llm_benchmark.compare_artifacts(baseline, current, 10)

    row = next(r for r in report["checked"] if r["metric"] == "concurrency_group_decode_tokens_per_second")
    assert row["method"] == "welch_95"
    assert row["sample_count"] == {"baseline": 3, "current": 3}
    assert row["regression"] is True


def test_compare_tolerates_a_drop_the_noise_can_explain(tmp_path):
    """The measured 2026-10-25 case: about -9% on samples whose spread dwarfs the drop.

    Fails if the gate reverts to a flat percentage on medians, which is what let a -8.6% run
    both "pass" and prove nothing.
    """
    baseline = _write_artifact_with_samples(tmp_path / "b.json", [62.0, 100.0, 138.0])
    current = _write_artifact_with_samples(tmp_path / "c.json", [56.0, 91.0, 126.0])

    report = llm_benchmark.compare_artifacts(baseline, current, 10)

    assert report["passed"] is True
    row = report["checked"][0]
    assert row["method"] == "welch_95"
    assert row["ci_low_pct"] < 10
    assert row["regression"] is False


def test_compare_flags_a_drop_wider_than_the_interval(tmp_path):
    """A 20% drop with tight samples is larger than the noise, so it must still fail."""
    baseline = _write_artifact_with_samples(tmp_path / "b.json", [99.0, 100.0, 101.0])
    current = _write_artifact_with_samples(tmp_path / "c.json", [79.0, 80.0, 81.0])

    report = llm_benchmark.compare_artifacts(baseline, current, 10)

    assert report["passed"] is False
    assert report["regressions"][0]["method"] == "welch_95"
    assert report["regressions"][0]["ci_low_pct"] > 10


def test_compare_without_samples_keeps_the_median_rule(tmp_path):
    """An artefact from before samples were stored stays comparable, and says which rule ran."""
    baseline = _write_artifact(tmp_path / "b.json", median=100)
    current = _write_artifact(tmp_path / "c.json", median=80)

    report = llm_benchmark.compare_artifacts(baseline, current, 10)

    assert report["passed"] is False
    assert report["checked"][0]["method"] == "median"


def test_decode_rate_counts_reasoning_time_not_just_content_burst(streaming_server):
    # Captured 2026-12-24: Nemotron perf median read 894 tps because all
    # completion tokens (mostly reasoning) were divided by the short
    # content-only interval after a ~25s reasoning phase.
    endpoint = llm_benchmark._local_endpoint(streaming_server)
    workload = {
        "id": "reasoning",
        "prompt": "reasoning-first",
        "system": "",
        "max_tokens": 8,
        "temperature": 0.0,
    }
    sample = llm_benchmark._request_stream(endpoint, workload, 2, None)
    assert sample["completion_tokens"] == 4
    assert sample["ttft_ms"] > 150
    assert sample["decode_tokens_per_second"] < 100


def test_artifact_loader_refuses_what_it_cannot_compare(tmp_path):
    """Every refusal in _load_artifact is a named BenchmarkError, never a silent accept.

    The failure this catches: a malformed or wrong-schema artifact being loaded as if it
    were valid, so a comparison reports "no regressions" from data it could not read.
    Each case is a distinct guard in the loader; all five must refuse and name the file.
    """
    good = json.loads(_write_artifact(tmp_path / "good.json", median=100).read_text(encoding="utf-8"))

    def write(name: str, payload: object) -> Path:
        path = tmp_path / name
        path.write_text(json.dumps(payload), encoding="utf-8")
        return path

    not_json = tmp_path / "broken.json"
    not_json.write_text("{not json", encoding="utf-8")

    wrong_schema = dict(good, schema_version=llm_benchmark.SCHEMA_VERSION + 1)
    no_manifest = {key: value for key, value in good.items() if key != "manifest"}
    manifest_not_a_list = json.loads(json.dumps(good))
    manifest_not_a_list["manifest"]["workloads"] = "not-a-list"

    cases = {
        "unreadable": (not_json, "cannot load benchmark artifact"),
        "wrong schema": (write("schema.json", wrong_schema), "unsupported or invalid benchmark artifact schema"),
        "no manifest": (write("nomanifest.json", no_manifest), "must contain manifest and workloads"),
        "manifest workloads not a list": (
            write("nolist.json", manifest_not_a_list),
            "manifest must contain workload definitions",
        ),
    }
    for label, (path, message) in cases.items():
        with pytest.raises(llm_benchmark.BenchmarkError, match=message) as exc_info:
            llm_benchmark._load_artifact(path)
        assert path.name in str(exc_info.value), f"{label}: the refusal did not name the file"

    # A well-formed artifact is still accepted: the guards above must not refuse everything.
    assert llm_benchmark._load_artifact(tmp_path / "good.json")["manifest"]["context_size"] == 4096


def test_comparison_refuses_a_median_it_cannot_compare(tmp_path):
    """A zero or non-numeric median is a broken measurement, not a 0% or -100% move.

    The failure this catches: a guard that silently skips the row, so a corrupt artifact
    compares as "passed" — or one that divides by zero. Criterion: the compare contract
    appends {"error": "invalid metric median"} to regressions and fails the run.
    """
    baseline = _write_artifact(tmp_path / "baseline.json", median=100)
    for label, median in (("zero", 0.0), ("negative", -5.0)):
        current = _write_artifact(tmp_path / f"{label}.json", median=median)
        report = llm_benchmark.compare_artifacts(baseline, current, 10)
        assert report["passed"] is False, f"{label}: an invalid median compared as passed"
        assert any(row.get("error") == "invalid metric median" for row in report["regressions"]), (
            f"{label}: the invalid median was not named: {report['regressions']}"
        )

    # A bool is an int in Python and must not slip through as a rate of 1.
    boolean = json.loads(_write_artifact(tmp_path / "bool.json", median=100).read_text(encoding="utf-8"))
    boolean["workloads"][0]["summary"]["decode_tokens_per_second"]["median"] = True
    bool_path = tmp_path / "bool.json"
    bool_path.write_text(json.dumps(boolean), encoding="utf-8")
    report = llm_benchmark.compare_artifacts(baseline, bool_path, 10)
    assert report["passed"] is False, "a bool median compared as passed"
    assert any(row.get("error") == "invalid metric median" for row in report["regressions"]), (
        f"a bool median was not named: {report['regressions']}"
    )


def test_default_concurrency_follows_the_active_box_profile(monkeypatch):
    """The default must come from the box's own parallel_slots, not a hardcoded 1.

    The failure this catches: a default of 1 on a box whose profile serves 4 slots, so a
    benchmark silently measures serial throughput on a box that never serves serially.
    Both fleet profiles are asserted, so a fix that hardcodes either box's number fails.
    """
    from tools.box import get_hardware_profile

    monkeypatch.delenv("TAC_HOST_PROFILE_ID", raising=False)
    monkeypatch.delenv("TAC_HOST_PROFILE", raising=False)
    monkeypatch.setenv("LLM_HOST_PROFILE", "asus-n1n-rtx-spark")
    assert llm_benchmark._default_concurrency() == get_hardware_profile("asus-n1n-rtx-spark").serving.parallel_slots
    assert llm_benchmark._default_concurrency() == 4

    monkeypatch.setenv("LLM_HOST_PROFILE", "intel-xe-cuda")
    assert llm_benchmark._default_concurrency() == get_hardware_profile("intel-xe-cuda").serving.parallel_slots
    assert llm_benchmark._default_concurrency() == 1

    # No profile selected: fall back to 1 rather than guessing a box.
    for name in ("LLM_HOST_PROFILE", "TAC_HOST_PROFILE_ID", "TAC_HOST_PROFILE"):
        monkeypatch.delenv(name, raising=False)
    assert llm_benchmark._default_concurrency() == 1

    # An unknown profile id must not crash the benchmark: the resolver's refusal is a
    # documented fallback to 1, not an exception escaping into the CLI.
    monkeypatch.setenv("LLM_HOST_PROFILE", "no-such-box")
    assert llm_benchmark._default_concurrency() == 1


def _run_args(**overrides: str) -> list[str]:
    """A complete `run` invocation, so a case can vary one argument and still parse."""
    args = {
        "--endpoint": "http://127.0.0.1:1",
        "--workloads": "w.jsonl",
        "--output": "o.json",
        "--model-id": "m",
        "--model-file": "m.gguf",
        "--quantization": "Q4_K_M",
        "--runtime-version": "v",
        "--runtime-build": "b",
        "--context-size": "4096",
    }
    args.update(overrides)
    flat: list[str] = ["run"]
    for key, value in args.items():
        flat.extend([key, value])
    return flat


def test_cli_refuses_a_count_it_cannot_measure_with():
    """A zero or negative count is rejected at the parser, before any request is made.

    The failure this catches: `--context-size 0` or `--repetitions 0` reaching the
    manifest, where it means no context or no samples — a run that "succeeds" having
    measured nothing, or divides by zero. Criterion: these counts are positive integers
    and the GPU index is non-negative, refused by argparse with its own status 2.
    """
    for flag in ("--context-size", "--max-tokens", "--repetitions", "--concurrency"):
        for value in ("0", "-3"):
            with pytest.raises(SystemExit) as exc_info:
                llm_benchmark._build_parser().parse_args(_run_args(**{flag: value}))
            assert exc_info.value.code == 2, f"{flag} {value} was not refused"
    with pytest.raises(SystemExit) as exc_info:
        llm_benchmark._build_parser().parse_args(_run_args(**{"--gpu-index": "-1"}))
    assert exc_info.value.code == 2, "--gpu-index -1 was not refused"

    # Text that is not a number at all is refused by the same validators, not by a
    # downstream int() deep inside the run.
    for flag in ("--context-size", "--gpu-index"):
        with pytest.raises(SystemExit) as exc_info:
            llm_benchmark._build_parser().parse_args(_run_args(**{flag: "not-a-number"}))
        assert exc_info.value.code == 2, f"{flag} accepted a non-integer"

    # The boundaries that must still be accepted: 1 is positive and index 0 is valid.
    parsed = llm_benchmark._build_parser().parse_args(
        _run_args(**{"--context-size": "1", "--gpu-index": "0", "--repetitions": "1"})
    )
    assert parsed.context_size == 1
    assert parsed.gpu_index == 0


def test_cli_refusals_are_errors_with_a_message_not_a_traceback(tmp_path, capsys):
    """Values the parser cannot decide are refused in main() as exit 2 with a reason.

    The failure this catches: a non-finite timeout or regression band propagating into a
    run or a comparison, where NaN silently defeats every `<` test — a NaN threshold
    never fires, so a regression of any size would read as passing.
    """
    cases = [
        ({"--repetitions": "1"}, "repetitions must be at least"),
        ({"--warmups": "-1"}, "warmups must be non-negative"),
        ({"--timeout": "0"}, "timeout must be a finite number greater than zero"),
        ({"--timeout": "nan"}, "timeout must be a finite number greater than zero"),
        ({"--timeout": "inf"}, "timeout must be a finite number greater than zero"),
    ]
    for overrides, message in cases:
        result = llm_benchmark.main(_run_args(**overrides))
        assert result == 2, f"{overrides}: refused with {result}, not 2"
        assert message in capsys.readouterr().err, f"{overrides}: the reason was not stated"

    baseline = _write_artifact(tmp_path / "baseline.json", median=100)
    current = _write_artifact(tmp_path / "current.json", median=80)
    for band in ("-1", "nan"):
        result = llm_benchmark.main(["compare", str(baseline), str(current), "--max-regression-pct", band])
        assert result == 2, f"band {band}: refused with {result}, not 2"
        assert "max regression percentage must be finite and non-negative" in capsys.readouterr().err, (
            f"band {band}: the reason was not stated"
        )


def test_cli_exit_codes_separate_pass_regression_and_incompatible(tmp_path, capsys):
    """0 = no regression, 1 = a measured regression, 2 = the runs cannot be compared.

    The failure this catches: an incompatible pair sharing code 1 with a real regression,
    so a caller cannot tell "this model got slower" from "this comparison was never
    valid" — and a gate treats both as the same finding.
    """
    baseline = _write_artifact(tmp_path / "same.json", median=100)
    regressed = _write_artifact(tmp_path / "slower.json", median=80)
    incompatible = _write_artifact(tmp_path / "other-ctx.json", median=100, context=8192)

    def run_compare(other: Path) -> tuple[int, dict[str, object]]:
        code = llm_benchmark.main(["compare", str(baseline), str(other)])
        return code, json.loads(capsys.readouterr().out)

    code, report = run_compare(baseline)
    assert code == 0, f"an identical pair exited {code}"
    assert report["passed"] is True

    code, report = run_compare(regressed)
    assert code == 1, f"a 20% regression exited {code}"
    assert report["passed"] is False

    code, report = run_compare(incompatible)
    assert code == 2, f"an incompatible pair exited {code}, colliding with a regression"
    assert report["compatible"] is False


def test_module_entry_point_runs_as_a_program(tmp_path):
    """`python -m tools.llm_benchmark` must work, with the same exit codes as main().

    The failure this catches: a broken `__main__` guard — the module imports fine and
    every in-process test passes, while the actual command a caller types does nothing
    or exits 0 regardless. Only a subprocess can see that, so this runs the real entry
    point and compares its status with the documented contract.
    """
    baseline = _write_artifact(tmp_path / "baseline.json", median=100)
    regressed = _write_artifact(tmp_path / "slower.json", median=80)

    def run(*args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, "-m", "tools.llm_benchmark", *args],
            capture_output=True,
            text=True,
            check=False,
            timeout=120,
        )

    helped = run("--help")
    assert helped.returncode == 0, f"--help exited {helped.returncode}: {helped.stderr}"
    assert "run" in helped.stdout and "compare" in helped.stdout

    passed = run("compare", str(baseline), str(baseline))
    assert passed.returncode == 0, f"an identical pair exited {passed.returncode}"
    assert json.loads(passed.stdout)["passed"] is True

    failed = run("compare", str(baseline), str(regressed))
    assert failed.returncode == 1, f"a 20% regression exited {failed.returncode} from the CLI"

    broken = run("compare", str(baseline), str(tmp_path / "absent.json"))
    assert broken.returncode == 2, f"an unreadable artifact exited {broken.returncode}"
    assert "llm-benchmark: error:" in broken.stderr


def _fake_nvidia_smi(tmp_path: Path, body: str) -> Path:
    """Write an `nvidia-smi` that runs `body`, and return the dir to prepend to PATH.

    A real executable rather than a patched subprocess.run: the probes' contract is with
    the PROCESS (exit status, empty stdout, an absent binary), and only a real child
    exercises FileNotFoundError and CalledProcessError as the probe will meet them.
    """
    binary = tmp_path / "nvidia-smi"
    binary.write_text("#!/bin/sh\n" + body + "\n", encoding="utf-8")
    binary.chmod(0o755)
    return tmp_path


def test_gpu_metadata_asks_for_name_and_driver_and_degrades_to_none(tmp_path, monkeypatch):
    """A host without a working nvidia-smi must yield (None, None), never raise.

    The failure this catches: a bench that dies on a box with no NVIDIA tooling, or one
    that records a driver as the GPU's name because the query string drifted. The argv is
    asserted too — a typo in --query-gpu returns empty output on a real box, so the probe
    would silently record None while looking like it ran.
    """
    record = tmp_path / "argv"
    monkeypatch.setenv("PROBE_ARGV", str(record))
    bindir = _fake_nvidia_smi(
        tmp_path,
        'printf "%s\\n" "$@" > "$PROBE_ARGV"\nprintf "%s\\n" "NVIDIA RTX 3050 Ti Laptop GPU, 550.54"',
    )
    monkeypatch.setenv("PATH", str(bindir))
    assert llm_benchmark._gpu_metadata(3) == ("NVIDIA RTX 3050 Ti Laptop GPU", "550.54")
    assert record.read_text(encoding="utf-8").splitlines() == [
        "--id",
        "3",
        "--query-gpu=name,driver_version",
        "--format=csv,noheader",
    ]

    # An absent binary, a failing one, and output the probe cannot split are all a None,
    # not an exception: the manifest records "unknown", which is honest.
    monkeypatch.setenv("PATH", str(tmp_path / "no-such-bin"))
    assert llm_benchmark._gpu_metadata(0) == (None, None)

    for body, expected in (
        ("exit 1", (None, None)),
        ("exit 0", (None, None)),
        ('printf "%s\\n" "a-name-without-a-comma"', (None, None)),
        ('printf "%s\\n" ", 550.54"', (None, "550.54")),
        ('printf "%s\\n" "  Padded Card  ,  550.54  "', ("Padded Card", "550.54")),
    ):
        bindir = _fake_nvidia_smi(tmp_path, body)
        monkeypatch.setenv("PATH", str(bindir))
        assert llm_benchmark._gpu_metadata(0) == expected, f"body {body!r}"


def test_gpu_memory_sample_rejects_what_it_cannot_read_as_two_numbers(tmp_path, monkeypatch):
    """The device sample is two integers or nothing — never a guessed figure.

    The failure this catches: a parse that accepts "1234 MiB" or a three-field line and
    records memory or utilisation it did not read, so a resource series carries plausible
    numbers from the wrong column.
    """
    for body, expected in (
        ('printf "%s\\n" "1234, 56"', (1234, 56)),
        ('printf "%s\\n" "0, 0"', (0, 0)),
        ("exit 1", (None, None)),
        ("exit 0", (None, None)),
        ('printf "%s\\n" "1234 MiB, 56 %"', (None, None)),
        ('printf "%s\\n" "1234, 56, 78"', (None, None)),
        ('printf "%s\\n" "1234"', (None, None)),
    ):
        bindir = _fake_nvidia_smi(tmp_path, body)
        monkeypatch.setenv("PATH", str(bindir))
        assert llm_benchmark._read_gpu_sample(0) == expected, f"body {body!r}"

    monkeypatch.setenv("PATH", str(tmp_path / "no-such-bin"))
    assert llm_benchmark._read_gpu_sample(0) == (None, None)

    # A field that is all digits but too long for int() — Python refuses past 4300 digits
    # (CVE-2020-10735 hardening), so `isdigit()` alone does not make the conversion safe.
    # Catches a probe that trusts isdigit() and then raises out of the sampler, killing
    # the request it was measuring.
    long_field = "9" * 5000
    bindir = _fake_nvidia_smi(tmp_path, f'printf "%s\\\\n" "{long_field}, 56"')
    monkeypatch.setenv("PATH", str(bindir))
    assert llm_benchmark._read_gpu_sample(0) == (None, None)


def test_system_probes_report_bytes_and_a_consistent_idle_share():
    """/proc readings are converted to BYTES and idle never exceeds total.

    The failure this catches: a memory figure left in kB, a 1024x error that would make
    every resource metric in an artifact nonsense while still looking plausible, and an
    idle counter summed from the wrong columns so busy time exceeds elapsed time.
    """
    used, total = llm_benchmark._read_system_memory()
    assert total is not None and total > 0, "no MemTotal was parsed"
    # A kB figure for this fleet's RAM is ~1e8; bytes is ~1e11. The threshold is the
    # conversion, not the box's size, so it holds on both boxes.
    assert total > 1_000_000_000, f"MemTotal looks unconverted: {total}"
    assert used is not None and 0 <= used <= total, f"used/total inconsistent: {used}/{total}"

    first = llm_benchmark._read_cpu_counters()
    assert first is not None, "no /proc/stat totals were parsed"
    total_ticks, idle_ticks = first
    assert total_ticks > 0, "no CPU ticks were parsed"
    assert 0 <= idle_ticks <= total_ticks, f"idle {idle_ticks} outside total {total_ticks}"
    # Successive samples only move forward; a backwards reading means the column
    # arithmetic mixes counters (e.g. subtracting a per-cpu line).
    second = llm_benchmark._read_cpu_counters()
    assert second is not None, "/proc/stat stopped parsing between reads"
    assert second[0] >= total_ticks and second[1] >= idle_ticks, f"counters went backwards: {first} -> {second}"


class _StubPath:
    """A Path stand-in for one probe: returns fixed text, or raises what /proc would."""

    def __init__(self, text: str | None = None, error: OSError | None = None) -> None:
        self._text = text
        self._error = error

    def read_text(self, encoding: str | None = None) -> str:
        if self._error is not None:
            raise self._error
        assert self._text is not None
        return self._text


def test_system_readers_degrade_to_none_instead_of_raising(tmp_path, monkeypatch):
    """An unreadable or malformed /proc entry is a None, never an exception or a guess.

    The failure this catches: a bench dying on a host whose /proc it cannot read, and —
    worse — a reader that pairs a missing MemAvailable with a zero, reporting the whole
    machine as used. The module-local `Path` is the seam, so nothing else is shadowed.
    """
    # MemAvailable absent: the documented half-answer is (None, total), not (0, total).
    monkeypatch.setattr(
        llm_benchmark,
        "Path",
        lambda _arg: _StubPath(text="MemTotal:       1000 kB\n"),
    )
    assert llm_benchmark._read_system_memory() == (None, 1000 * 1024)

    for stub, expected in (
        (_StubPath(error=OSError("no /proc")), (None, None)),
        (_StubPath(text="MemTotal: not-a-number kB\n"), (None, None)),
        (_StubPath(text=""), (None, None)),
    ):
        monkeypatch.setattr(llm_benchmark, "Path", lambda _arg, _s=stub: _s)
        assert llm_benchmark._read_system_memory() == expected

    for stub in (
        _StubPath(error=OSError("no /proc")),
        # Five numeric fields behind a non-`cpu` label: the label is the ONLY thing that
        # can refuse this line. A shorter one (e.g. "intr 1 2 3") also returns None, but
        # via IndexError, which would let a removed label check pass unnoticed.
        _StubPath(text="intr 1 2 3 4 5\n"),
        _StubPath(text=""),
        _StubPath(text="cpu  not-numbers\n"),
    ):
        monkeypatch.setattr(llm_benchmark, "Path", lambda _arg, _s=stub: _s)
        assert llm_benchmark._read_cpu_counters() is None


def test_cpu_model_reads_cpuinfo_and_falls_back_only_when_it_cannot(monkeypatch):
    """The CPU model comes from /proc/cpuinfo on whichever box this is, never None.

    The failure this catches: the probe returning None on the box that serves. aarch64
    /proc/cpuinfo has no `model name` line and platform.processor() is empty under WSL,
    so cpu_model — a COMPATIBILITY field — discriminated nothing here until 2027-01-02.
    The oracle is /proc/cpuinfo itself, branched by what it actually contains, so this
    case means the same thing on the x86 box and this one.
    """
    text = Path("/proc/cpuinfo").read_text(encoding="utf-8")
    model_lines = [line for line in text.splitlines() if line.lower().startswith("model name")]
    part_lines = [line for line in text.splitlines() if line.strip().lower().startswith("cpu part")]

    reported = llm_benchmark._cpu_model()
    assert reported is not None and reported.strip(), "no CPU model was reported"
    if model_lines:
        assert reported == model_lines[0].split(":", 1)[1].strip(), f"x86 model name not read: {reported!r}"
    else:
        assert part_lines, "neither a model name nor an ARM part in /proc/cpuinfo"
        assert part_lines[0].split(":", 1)[1].strip() in reported, f"ARM part not read: {reported!r}"

    # Unreadable, readable-but-unlabelled, and empty: each falls back to a coarse but
    # TRUE answer rather than None, so the field still separates the two boxes.
    coarse = platform.processor() or platform.machine() or None
    assert coarse, "this box cannot describe itself even coarsely"
    for stub in (
        _StubPath(error=OSError("no /proc")),
        _StubPath(text="processor\t: 0\nBogoMIPS\t: 2000.00\n"),
        _StubPath(text=""),
    ):
        monkeypatch.setattr(llm_benchmark, "Path", lambda _arg, _s=stub: _s)
        assert llm_benchmark._cpu_model() == coarse

    # The OTHER box's shape, pinned from here because this suite cannot run on an Intel
    # machine: an x86 cpuinfo must yield its model name exactly, not the ARM branch.
    monkeypatch.setattr(
        llm_benchmark,
        "Path",
        lambda _arg: _StubPath(text="processor\t: 0\nmodel name\t: Intel(R) Core(TM) i9-12900HK\nCPU part\t: 0xd85\n"),
    )
    assert llm_benchmark._cpu_model() == "Intel(R) Core(TM) i9-12900HK"


def test_percentile_is_exact_at_the_boundaries():
    """The p90 and median figures must be right at the ends, not only mid-range.

    The failure this catches: an interpolation that mishandles a single sample or a
    position that lands ON an index. Both feed `p90` in every summary — the figure a
    comparison reads — so an off-by-one there moves a verdict without any error.
    Expected values are hand arithmetic, not read off the function:
    - one sample -> that sample (no interpolation is possible);
    - [1,2,3] at 0.5 -> position (3-1)*0.5 = 1.0, exactly ordered[1] = 2;
    - [1,2,3] at 0.9 -> position 1.8, weight 0.8 -> 2*0.2 + 3*0.8 = 2.8.
    """
    assert llm_benchmark._percentile([5.0], 0.9) == 5.0
    assert llm_benchmark._percentile([1.0, 2.0, 3.0], 0.5) == 2.0
    assert llm_benchmark._percentile([1.0, 2.0, 3.0], 0.0) == 1.0
    assert llm_benchmark._percentile([1.0, 2.0, 3.0], 1.0) == 3.0
    assert llm_benchmark._percentile([1.0, 2.0, 3.0], 0.9) == pytest.approx(2.8)


def test_endpoint_does_not_double_the_completions_path():
    """A caller may pass the full completions URL; it must not gain a second suffix.

    The failure this catches: `http://127.0.0.1:8080/v1/chat/completions` becoming
    `.../v1/chat/completions/v1/chat/completions`, which 404s — and the bench then
    reports a failed run rather than a misconfigured one, or measures nothing.
    """
    for given in (
        "http://127.0.0.1:8080/v1/chat/completions",
        "http://127.0.0.1:8080/v1/chat/completions/",
    ):
        assert llm_benchmark._local_endpoint(given) == "http://127.0.0.1:8080/v1/chat/completions"


def test_runner_refuses_an_output_that_would_replace_an_input(tmp_path, capsys):
    """`--output` pointing at the model or the workload file is refused, and nothing is lost.

    The failure this catches: a mistyped --output overwriting the GGUF or the workload
    list. That is unrecoverable data loss in a command whose whole purpose is to write a
    file, so the guard matters more than its rarity. The model file is read back, because
    "returned an error" and "did not destroy the model" are different claims.
    """
    model = tmp_path / "model.gguf"
    model.write_bytes(b"do-not-touch")
    workload = tmp_path / "w.jsonl"
    workload.write_text('{"id":"one","prompt":"hi"}\n', encoding="utf-8")

    for target, flag in ((model, "--model-file"), (workload, "--workloads")):
        result = llm_benchmark.main(
            _run_args(**{"--model-file": str(model), "--workloads": str(workload), "--output": str(target)})
        )
        assert result == 2, f"--output == {flag} exited {result}"
        assert "must not replace the model or workload input" in capsys.readouterr().err
        assert model.read_bytes() == b"do-not-touch", f"{flag}: the model file was written"
        assert workload.read_text(encoding="utf-8") == '{"id":"one","prompt":"hi"}\n'


def test_an_unreadable_model_is_named_not_crashed(tmp_path):
    """A model path that cannot be read is a BenchmarkError naming the file.

    The failure this catches: a raw OSError escaping to the caller (a traceback instead of
    a refusal), and — worse — an empty or wrong sha256 reaching the manifest, where it is
    a COMPATIBILITY field and would let two different models compare as the same.
    """
    directory = tmp_path / "a-directory"
    directory.mkdir()
    with pytest.raises(llm_benchmark.BenchmarkError, match="cannot read model file") as exc_info:
        llm_benchmark._file_sha256(directory)
    assert "a-directory" in str(exc_info.value), "the refusal did not name the path"


@pytest.mark.parametrize(
    ("row", "message"),
    [
        ('{"id":"one","prompt":"hi","extra":1}', "unknown field"),
        ('["not","an","object"]', "must be an object"),
        ('{"id":"","prompt":"hi"}', "id must be a non-empty string"),
        ('{"id":"one","prompt":"  "}', "prompt must be a non-empty string"),
        ('{"id":"one","prompt":"hi","system":5}', "system must be a string"),
        ('{"id":"one","prompt":"hi","max_tokens":true}', "max_tokens must be a positive integer"),
        ('{"id":"one","prompt":"hi","temperature":null}', "temperature must be"),
    ],
)
def test_workload_loader_refuses_each_malformed_row(tmp_path, row, message):
    """Every malformed workload row is refused BY NAME, never silently defaulted.

    The failure this catches: a typo'd field (say `max_token`) being ignored so the run
    uses the default, or a blank prompt measuring an empty request — both produce a
    number that looks real and describes something else.
    """
    path = tmp_path / "workloads.jsonl"
    path.write_text(row + "\n", encoding="utf-8")
    with pytest.raises(llm_benchmark.BenchmarkError, match=message) as exc_info:
        llm_benchmark._load_workloads(path, 32)
    assert ":1:" in str(exc_info.value), f"the row was not identified: {exc_info.value}"

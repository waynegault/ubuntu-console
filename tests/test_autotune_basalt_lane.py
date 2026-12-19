"""Hermetic tests for the Basalt engine-lane seam (no binary, no GPU)."""

import pytest

from tools.autotune.basalt_lane import (
    QWEN4_BASALT_NVFP4,
    BasaltLaneError,
    build_basalt_config,
    find_basalt,
    parse_basalt_bench,
    parse_doctor,
)


def test_registry_restricted_to_spark():
    e = QWEN4_BASALT_NVFP4
    assert e.engine == "basalt" and len(e.sha256) == 64
    assert e.offered_on("asus-n1n-rtx-spark", "aarch64")
    assert not e.offered_on("intel-xe-cuda", "x86_64")  # never the Dell
    assert not e.offered_on("asus-n1n-rtx-spark", "x86_64")


def test_find_basalt_explicit_and_missing(tmp_path):
    fake = tmp_path / "basalt"
    fake.write_text("#!/bin/sh\n")
    fake.chmod(0o755)
    assert find_basalt(str(fake), env={}, home=tmp_path) == str(fake)
    with pytest.raises(BasaltLaneError):
        find_basalt(str(tmp_path / "nope"), env={}, home=tmp_path)
    with pytest.raises(BasaltLaneError):
        find_basalt(env={"PATH": ""}, home=tmp_path)


def test_find_basalt_current_symlink_layout(tmp_path):
    bindir = tmp_path / "basalt/current/bin"
    bindir.mkdir(parents=True)
    fake = bindir / "basalt"
    fake.write_text("#!/bin/sh\n")
    fake.chmod(0o755)
    assert find_basalt(env={"PATH": ""}, home=tmp_path) == str(fake)


def test_doctor_never_healthy_without_binary():
    clean = "basalt doctor: GPU 0 RTX Spark N1X (12.1)\nbasalt doctor: no problems found\n"
    assert parse_doctor(clean, binary_found=True)["healthy"]
    assert not parse_doctor(clean, binary_found=False)["healthy"]
    assert not parse_doctor("basalt doctor: problem: no cuBLAS\n", binary_found=True)["healthy"]


def test_config_shape():
    cfg = build_basalt_config("/m/pack.basalt", port=18095, max_context=8192)
    assert cfg["version"] == 2
    assert cfg["models"][0]["model"] == "/m/pack.basalt"
    assert cfg["models"][0]["max-context"] == 8192
    assert cfg["server"] == {"host": "127.0.0.1", "port": 18095}
    with pytest.raises(BasaltLaneError):
        build_basalt_config("/m/pack.basalt", port=0)


def test_bench_parser_refuses_undocumented_format():
    with pytest.raises(BasaltLaneError, match="undocumented"):
        parse_basalt_bench("synthetic fixture, not a real basalt-bench output")

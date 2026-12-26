"""Image-creator classification + image autotune lane falsifiers.

Real fixture: registry row 4 as scanned 2026-12-26 (arch qwen_image),
which llama autotune failed with 'tensor name too long' + strike 1.
"""

import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("image_autotune", ROOT / "bin" / "image-autotune.py")
lane = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lane)


def test_real_qwen_image_row_is_image_creator():
    assert lane.is_image_creator(
        "qwen-image-2.1-turbo-Q8_0", "Qwen-Image-2.1-Turbo-Quantized/qwen-image-2.1-turbo-Q8_0.gguf", "qwen_image"
    )


def test_llama_rows_are_not_image_creators():
    assert not lane.is_image_creator("Qwen4-35B-A3B", "qwen4-35b-a3b/Qwen4-35B-A3B.gguf", "qwen4exp")
    assert not lane.is_image_creator("Muse-Glimmer-1.5-30B", "muse-glimmer.gguf", "muse-glimmer")


def test_sigmas_resample_monotonic():
    for steps in (4, 6, 8, 12):
        s = lane.sigmas_for(steps)
        assert len(s) == steps + 1 and s[0] == 1.0 and s[-1] == 0.0
        assert all(a >= b for a, b in zip(s, s[1:]))


def _row(label, secs, psnr=30, edge=1.0, res=1024):
    return dict(label=label, seconds=secs, psnr=psnr, edge_ratio=edge, res=res)


def test_certifies_only_faster_and_equivalent():
    rows = [
        _row("steps8", 12),
        _row("steps8", 12),
        _row("steps6", 9),
        _row("steps6", 9),
        _row("steps4", 6, psnr=12),
        _row("steps4", 6, psnr=12),
    ]
    certified, _ = lane.verdict(rows)
    assert certified == "steps6"


def test_reference_kept_when_nothing_equivalent():
    rows = [_row("steps8", 12), _row("steps4", 6, psnr=10)]
    certified, why = lane.verdict(rows)
    assert certified == "steps8" and "stays certified" in why


def test_resolution_variant_never_certified():
    rows = [_row("steps8", 12), _row("res768", 6, res=768)]
    assert lane.verdict(rows)[0] == "steps8"

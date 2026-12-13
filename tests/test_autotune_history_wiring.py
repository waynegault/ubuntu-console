"""The sweep's call site for the measurement history — a wiring assertion.

Without a GPU the sweep's certification path cannot be driven here, so this reads
the shipped script and checks the call it makes.  What it can catch: a flag dropped
from the call (the tool then refuses and the sweep prints its WARNING), a state that
collapsed to one value, or a path that escaped LLM_STATE_DIR.  What it cannot: prove
the values passed are the right ones.
"""

from __future__ import annotations

from pathlib import Path


def test_sweep_call_site_passes_every_required_flag() -> None:
    script = Path(__file__).resolve().parent.parent / "scripts" / "autotune-model.sh"
    text = script.read_text(encoding="utf-8")
    assert "-m tools.autotune history-append" in text
    for flag in (
        "--file",
        "--model",
        "--ctx",
        "--batch",
        "--ubatch",
        "--samples",
        "--p2-state",
        "--meas-state",
    ):
        assert flag in text, flag
    # The three states the sweep can actually observe, each named literally.
    for state in ('_hist_p2="no-figure"', '_hist_p2="skipped-budget"', '_hist_p2="measured"'):
        assert state in text, state
    # A sidecar under the state dir, never a box-local literal.
    assert '--file "$LLM_STATE_DIR/autotune-history.jsonl"' in text

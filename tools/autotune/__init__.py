"""Typed Pydantic v2 decision math and HTTP/SSE probing for LLM autotune."""

from tools.autotune.clocks import (
    bus_trend,
    clamp_evidence,
    clock_state_from_samples,
    clock_throttle_from_samples,
    clock_verdict,
    position_drift,
    sample_spread,
)
from tools.autotune.failures import classify_and_label, classify_failure, failure_label
from tools.autotune.http_probe import (
    bench_request_once,
    build_ttft_payload,
    ttft_preflight,
    ttft_stream_probe,
)
from tools.autotune.models import (
    ClampEvidenceResult,
    ClockSampleStats,
    ClockVerdictResult,
    FailureClassificationResult,
    HttpProbeMetrics,
    MeasurementVerdictResult,
    SampleSpreadResult,
    SizingPlan,
    TtftStreamResult,
)
from tools.autotune.sizing import (
    anchors,
    build_sizing_plan,
    combos,
    engram_off_fits,
    kv_bytes_per_element,
    moe_descent_next,
    oom_remedy,
)
from tools.autotune.verdicts import (
    beam_anchors_flat,
    beam_round_improved,
    collapse_verdict,
    measurement_verdict,
    spec_monotonic_stop,
)

__all__ = [
    "ClampEvidenceResult",
    "ClockSampleStats",
    "ClockVerdictResult",
    "FailureClassificationResult",
    "HttpProbeMetrics",
    "MeasurementVerdictResult",
    "SampleSpreadResult",
    "SizingPlan",
    "TtftStreamResult",
    "anchors",
    "beam_anchors_flat",
    "beam_round_improved",
    "bench_request_once",
    "build_sizing_plan",
    "build_ttft_payload",
    "bus_trend",
    "clamp_evidence",
    "classify_and_label",
    "classify_failure",
    "clock_state_from_samples",
    "clock_throttle_from_samples",
    "clock_verdict",
    "collapse_verdict",
    "combos",
    "engram_off_fits",
    "failure_label",
    "kv_bytes_per_element",
    "measurement_verdict",
    "moe_descent_next",
    "oom_remedy",
    "position_drift",
    "sample_spread",
    "spec_monotonic_stop",
    "ttft_preflight",
    "ttft_stream_probe",
]

"""Hermetic tests for the `model bench` capability-eval stage (11e v175; default-on since v187)."""

from __future__ import annotations

import os
import subprocess
import tempfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent

# Rows 5 and 6 are the selectors these cases exercise.  They are owned here because
# LLM_REGISTRY otherwise resolves to the box's live store, where row 6 is a Basalt
# pack (field 15 "basalt", file "*.basalt") and `model eval`/`--eval-only` correctly
# refuses it by name -- so an inherited registry makes the case assert a different
# code path on different boxes.  Non-Basalt on purpose: this file tests dispatch.
_REGISTRY_FIXTURE = (
    "#|name|file|size_gb\n5|Fixture Row Five|fixture/five.gguf|0.8G\n6|Fixture Row Six|fixture/six.gguf|0.8G\n"
)


def _run(script: str, *, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    run_env = os.environ.copy()
    run_env.pop("LLM_BENCH_EVAL", None)
    run_env.pop("LLM_BENCH_EVAL_ONLY", None)
    # jq is a required dependency (13-init) but on this box it lives in
    # ~/.local/bin, which non-interactive/CI PATHs omit; eval-artefact
    # identity scans shell out to it, so pin the user bin like qwen-gate.
    _user_bin = str(Path.home() / ".local" / "bin")
    if _user_bin not in run_env.get("PATH", "").split(os.pathsep):
        run_env["PATH"] = _user_bin + os.pathsep + run_env.get("PATH", "")
    with tempfile.TemporaryDirectory() as tmp:
        registry = Path(tmp) / "models.conf"
        registry.write_text(_REGISTRY_FIXTURE, encoding="utf-8")
        run_env["LLM_REGISTRY"] = str(registry)
        if env is not None:
            run_env.update(env)
        return subprocess.run(
            ["bash", "-c", script],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="strict",
            timeout=30,
            env=run_env,
            check=False,
        )


def _source() -> str:
    # __tac_info lives in 05-ui-engine, which this harness does not need to source;
    # a stub keeps an operator-facing line from reading as `command not found`.
    return (
        f'source "{REPO_ROOT}/scripts/11e-llm-model.sh" >/dev/null 2>&1\n'
        '__tac_info() { printf "INFO:%s\\n" "$*" >&2; }\n'
    )


def _bench_stub() -> str:
    """Stub __model_bench capturing args AND eval env at dispatch time.

    The dispatcher restores the caller's LLM_BENCH_EVAL[_ONLY] on return
    (P1 fix 6: a one-shot --eval-only must not leak into later benches),
    so reading the env after `model bench` returns observes the restored
    unset state, not the values the bench run itself was given.  The
    capture therefore lives inside the stub — the derivation point.
    """
    return (
        '__model_bench() { printf "ARGS:%s\\nEVAL=%s ONLY=%s\\n" "$*" '
        '"${LLM_BENCH_EVAL-<unset>}" "${LLM_BENCH_EVAL_ONLY-<unset>}"; }\n'
    )


def test_bench_no_eval_flag_is_consumed_not_matched_as_selector() -> None:
    """`model bench --no-eval 5 qwen` must reach __model_bench as `5 qwen`."""
    res = _run(_source() + _bench_stub() + "model bench --no-eval 5 qwen\n")
    assert res.returncode == 0, res.stderr
    assert "ARGS:5 qwen" in res.stdout
    assert "EVAL=0" in res.stdout


def test_bench_without_flag_passes_selectors_through() -> None:
    """Plain selectors are untouched and LLM_BENCH_EVAL stays unset."""
    res = _run(_source() + _bench_stub() + "model bench 5 qwen\n")
    assert res.returncode == 0, res.stderr
    assert "ARGS:5 qwen" in res.stdout
    assert "EVAL=<unset>" in res.stdout


def test_bench_no_eval_alone_sends_no_selectors() -> None:
    """`model bench --no-eval` benches every row with the eval stage off."""
    res = _run(_source() + '__model_bench() { printf "ARGS:[%s]\\n" "$*"; }\n' + "model bench --no-eval\n")
    assert res.returncode == 0, res.stderr
    assert "ARGS:[]" in res.stdout


def test_bench_eval_flag_is_consumed_not_matched_as_selector() -> None:
    """`model bench --eval 5` must reach __model_bench as `5`, stage on.

    Criterion: owner decision 2026-12-10 — the stage is on by default (v187);
    --eval remains as an explicit no-op for readability.
    """
    res = _run(_source() + _bench_stub() + "model bench --eval 5\n")
    assert res.returncode == 0, res.stderr
    assert "ARGS:5" in res.stdout
    assert "EVAL=1" in res.stdout


def test_bench_eval_enabled_is_on_by_default() -> None:
    """__bench_eval_enabled: ON unless LLM_BENCH_EVAL asks for off.

    Criterion: owner decision 2026-12-10 — the capability eval is the point of
    a bench run, so unset means enabled; only an explicit off-value disables
    it, and the served-model guard in __bench_eval_row covers the stray-
    listener case the v179 opt-in was protecting against.
    """
    cases = (("", "0"), ("0", "1"), ("false", "1"), ("off", "1"), ("1", "0"), ("true", "0"), ("yes", "0"), ("on", "0"))
    for value, expected in cases:
        res = _run(
            _source() + "__bench_eval_enabled; printf 'RC=%s\\n' \"$?\"\n",
            env={"LLM_BENCH_EVAL": value} if value else {},
        )
        assert res.returncode == 0, res.stderr
        assert f"RC={expected}" in res.stdout, (value, res.stdout)


def test_bench_eval_only_flag_sets_both_knobs_and_passes_selectors() -> None:
    """`model bench --eval-only 6` reaches __model_bench as `6` with eval forced on."""
    res = _run(_source() + _bench_stub() + "model bench --eval-only 6\n")
    assert res.returncode == 0, res.stderr
    assert "ARGS:6" in res.stdout
    assert "EVAL=1 ONLY=1" in res.stdout


def test_bench_no_eval_after_eval_only_clears_eval_only() -> None:
    """Last flag wins: --eval-only then --no-eval leaves a plain speed-only bench."""
    res = _run(_source() + _bench_stub() + "model bench --eval-only --no-eval 6\n")
    assert res.returncode == 0, res.stderr
    assert "ARGS:6" in res.stdout
    assert "EVAL=0 ONLY=<unset>" in res.stdout


def test_bench_eval_row_defined_inside_model_bench() -> None:
    """__bench_eval_row is DEFINED inside __model_bench (dynamic scope over b_* rows).

    Asserted on the definition line, not on a count of mentions: v178 added a
    `declare -fx __bench_eval_row …` line inside the same body, so a bare count
    read 3 where the property still held.
    """
    res = _run(_source() + 'declare -f __model_bench | grep -c "function __bench_eval_row ()"\n')
    assert res.returncode == 0, res.stderr
    assert res.stdout.strip() == "1"


def test_bench_eval_skips_perf_on_clamped_card() -> None:
    """v184: a clamped card skips only the perf phase inside the row runner.

    The row's VOID verdict does not exist until the runner exits, so the
    runner reads the still-running clock sampler itself and sets
    LLM_BENCH_SKIP_PERF for the eval frame — outcomes and contract are
    clock-independent and must still run.
    """
    res = _run(
        _source()
        + "declare -f __model_bench | grep -q 'LLM_BENCH_SKIP_PERF=1'; echo SKIP=$?\n"
        + "declare -f __model_bench | grep -q 'declare -fx.*__bench_clock_level'; echo EXPORTED=$?\n"
    )
    assert res.returncode == 0, res.stderr
    assert res.stdout.split() == ["SKIP=0", "EXPORTED=0"]


def test_bench_eval_row_names_a_mismatched_served_model() -> None:
    """v187: with the stage on by default, a foreign listener is named, not scored.

    The v179 opt-in existed because the stage curled whatever answered
    127.0.0.1:$LLM_PORT; the identity guard is what makes default-on safe, so
    its presence is the property under test.
    """
    res = _run(
        _source()
        + "declare -f __model_bench | grep -q 'served-model mismatch'; echo GUARD=$?\n"
        + "declare -f __model_bench | grep -q 'v1/models'; echo PROBE=$?\n"
    )
    assert res.returncode == 0, res.stderr
    assert res.stdout.split() == ["GUARD=0", "PROBE=0"]


def test_bench_eval_only_skips_autotune_burn_and_speed_tsv() -> None:
    """--eval-only rates capability at the recorded config: no autotune trigger,
    no burn, and no speed TSV ("EVAL" marks the row instead of a bogus rate)."""
    res = _run(
        _source()
        + "declare -f __model_bench | grep -q "
        + "'_bench_eval_only == 0.*__llm_autotune_done_for_model'; echo AUTOTUNE=$?\n"
        + "declare -f __model_bench | grep -q '_row_eval_only == 0.*burn'; echo BURN=$?\n"
        + "declare -f __model_bench | grep -q 'tps=\"EVAL\"'; echo MARKER=$?\n"
        # The speed-TSV write sits under a second `_bench_eval_only == 0` guard
        # (autotune and TSV; the burn skip and the "EVAL" tps marker use the
        # == 1 polarity, and the guard and `bench_file=` are on separate lines
        # so a single-line grep cannot see the pairing).
        + "declare -f __model_bench | grep -c '_bench_eval_only == 0'\n"
    )
    assert res.returncode == 0, res.stderr
    lines = res.stdout.split()
    assert lines[:3] == ["AUTOTUNE=0", "BURN=0", "MARKER=0"]
    assert lines[3] == "2"


def test_model_report_dispatches_to_selection_report() -> None:
    """`model report` is the fleet scorecard wrapper around llm_selection_report.py."""
    res = _run(
        _source()
        + "declare -f model | grep -q '__model_report'; echo DISPATCH=$?\n"
        + "declare -f __model_report | grep -q 'llm_selection_report.py'; echo WRAP=$?\n"
        + "declare -f __model_report | grep -q -- '--evals'; echo EVALS=$?\n"
    )
    assert res.returncode == 0, res.stderr
    assert res.stdout.split() == ["DISPATCH=0", "WRAP=0", "EVALS=0"]


def test_model_eval_outcomes_path_finds_renamed_file_by_recorded_id(tmp_path: Path) -> None:
    """A rescan rename orphans the <safe-file> artefact name; the locator falls
    back to the model id the artefact itself recorded."""
    latest = tmp_path / "state" / "evals" / "latest"
    latest.mkdir(parents=True)
    (latest / "old_layout_model.gguf.outcomes.json").write_text(
        '{"model": "/models/qwen3/NewLayout.gguf", "summary": {"accuracy": 0.5}}\n',
        encoding="utf-8",
    )
    res = _run(
        _source()
        + f'LLM_STATE_DIR="{tmp_path}/state"\n'
        + 'p=$(__model_eval_outcomes_path "elsewhere/NewLayout.gguf")\n'
        + 'printf "PATH=%s\\n" "${p##*/}"\n'
    )
    assert res.returncode == 0, res.stderr
    assert "PATH=old_layout_model.gguf.outcomes.json" in res.stdout


def test_model_eval_outcomes_path_ignores_a_different_models_artefact(tmp_path: Path) -> None:
    """The fallback must not borrow another model's rating."""
    latest = tmp_path / "state" / "evals" / "latest"
    latest.mkdir(parents=True)
    (latest / "other.gguf.outcomes.json").write_text(
        '{"model": "/models/phi/Other.gguf", "summary": {"accuracy": 0.9}}\n',
        encoding="utf-8",
    )
    res = _run(
        _source()
        + f'LLM_STATE_DIR="{tmp_path}/state"\n'
        + 'p=$(__model_eval_outcomes_path "qwen/NewLayout.gguf")\n'
        + 'printf "PATH=[%s]\\n" "$p"\n'
    )
    assert res.returncode == 0, res.stderr
    assert "PATH=[]" in res.stdout


def test_model_eval_dispatches_to_bench_eval_only() -> None:
    """`model eval 6` routes to `model bench --eval-only 6`, and `--help` exits 0."""
    res = _run(
        _source()
        + _bench_stub()
        + "model eval 6\n"
        + 'printf "RESTORED=%s/%s\\n" "${LLM_BENCH_EVAL-<unset>}" "${LLM_BENCH_EVAL_ONLY-<unset>}"\n'
        + "model eval --help\n"
    )
    assert res.returncode == 0, res.stderr
    assert "ARGS:6" in res.stdout
    assert "EVAL=1 ONLY=1" in res.stdout
    # ...and the caller's env is restored afterwards (no leak, P1 fix 6).
    assert "RESTORED=<unset>/<unset>" in res.stdout
    assert "Usage: model eval [MODEL ...]" in res.stdout


def test_model_eval_artefact_path_resolves_contract_and_perf_independently(tmp_path: Path) -> None:
    """__model_eval_artefact_path resolves contract (.model) and perf (.manifest.model_id) under renames."""
    latest = tmp_path / "state" / "evals" / "latest"
    latest.mkdir(parents=True)
    (latest / "old_dir_alpha.gguf.contract.json").write_text(
        '{"model": "/models/NewDir/alpha.gguf", "legal": {"passed": 3, "probes": 3}}\n',
        encoding="utf-8",
    )
    (latest / "old_dir_alpha.gguf.perf.json").write_text(
        '{"manifest": {"model_id": "ALPHA.GGUF"}, "workloads": []}\n',
        encoding="utf-8",
    )
    res = _run(
        _source()
        + f'LLM_STATE_DIR="{tmp_path}/state"\n'
        + 'c=$(__model_eval_artefact_path "sub/Alpha.gguf" contract)\n'
        + 'p=$(__model_eval_artefact_path "sub/Alpha.gguf" perf)\n'
        + 'printf "CON=%s\\nPERF=%s\\n" "${c##*/}" "${p##*/}"\n'
    )
    assert res.returncode == 0, res.stderr
    assert "CON=old_dir_alpha.gguf.contract.json" in res.stdout
    assert "PERF=old_dir_alpha.gguf.perf.json" in res.stdout


def test_model_list_states_the_active_directory_from_the_store(tmp_path: Path) -> None:
    """`model list` puts the store's full path on the header row, not in the table.

    A registry row records its file by NAME only (its identity is the path relative to the
    store), so the directory was absent from the listing entirely.  It is stated once, above
    the columns, and the expectation is the requirement: the line shows the STORE it was
    told, so a hardcoded /mnt/m/active would pass on this box's default and fail wherever a
    box points elsewhere.  Per row is NOT the shape — 18 of 18 rows share one directory, so
    a PATH column repeats the same value down the table.
    """
    registry = tmp_path / "models.conf"
    registry.write_text(
        "#|name|file|size_gb\n1|Fixture Model|fixture.gguf|1.0G\n2|Second Model|other.gguf|1.0G\n",
        encoding="utf-8",
    )
    store = tmp_path / "elsewhere" / "active"
    res = _run(_source() + f'LLM_REGISTRY="{registry}"\nLLAMA_MODEL_DIR="{store}"\n' + "__model_list\n")
    assert res.returncode == 0, res.stderr
    lines = res.stdout.splitlines()
    # The store stands alone on its own line, ABOVE the column header.
    header_idx = next(i for i, ln in enumerate(lines) if "MODEL" in ln and "TOK/S" in ln)
    store_idx = next(i for i, ln in enumerate(lines) if store.as_posix() in ln)
    assert store_idx < header_idx, res.stdout
    assert lines[store_idx].strip() == store.as_posix(), lines[store_idx]
    # ...once.  No row repeats a file path: neither the store nor a bare name appears below.
    below = "\n".join(lines[header_idx:])
    assert store.as_posix() not in below
    assert "fixture.gguf" not in below
    assert "PATH" not in lines[header_idx]
    # NOTES sits beside MODEL and CONTRACT is its own column; the legend
    # explains EVAL in plain words, not "multi-axis eval cell".
    assert lines[header_idx].index("MODEL") < lines[header_idx].index("NOTES") < lines[header_idx].index("ENGINE")
    assert "CONTRACT" in lines[header_idx]
    assert "capability, not speed" in res.stdout
    assert "multi-axis" not in res.stdout
    assert "that check has never been run" in res.stdout
    # The machine-readable modes keep their own shape: --json carries the registry's own
    # relative "file" and no store path.
    res_json = _run(_source() + f'LLM_REGISTRY="{registry}"\nLLAMA_MODEL_DIR="{store}"\n' + "__model_list --json\n")
    assert res_json.returncode == 0, res_json.stderr
    assert '"models"' in res_json.stdout
    assert store.as_posix() not in res_json.stdout


def test_model_list_eval_cell_formats_multi_axis_summary(tmp_path: Path) -> None:
    """__model_list_eval_cell surfaces accuracy, ok/cases, inv/abs flags, and contract ratio."""
    latest = tmp_path / "state" / "evals" / "latest"
    latest.mkdir(parents=True)
    (latest / "m1.gguf.outcomes.json").write_text(
        '{"model": "m1.gguf", "summary": {"accuracy": 0.769, "cases": 13, '
        '"counts": {"correct": 10, "incorrect": 3, "abstain": 0, "invalid": 0}}}\n',
        encoding="utf-8",
    )
    (latest / "m2.gguf.outcomes.json").write_text(
        '{"model": "m2.gguf", "summary": {"accuracy": 0.692, "cases": 13, '
        '"counts": {"correct": 9, "incorrect": 2, "abstain": 1, "invalid": 1}}}\n',
        encoding="utf-8",
    )
    (latest / "m2.gguf.contract.json").write_text(
        '{"model": "m2.gguf", "policy": "strict", '
        '"legal": {"passed": 3, "probes": 3}, "agentic": {"passed": 2, "probes": 3}}\n',
        encoding="utf-8",
    )
    (latest / "m3.gguf.contract.json").write_text(
        '{"model": "m3.gguf", "policy": "strict", '
        '"legal": {"passed": 3, "probes": 3}, "agentic": {"passed": 2, "probes": 3}}\n',
        encoding="utf-8",
    )
    res = _run(
        _source()
        + f'LLM_STATE_DIR="{tmp_path}/state"\n'
        + 'printf "M1=[%s]\\n" "$(__model_list_eval_cell m1.gguf)"\n'
        + 'printf "M2=[%s]\\n" "$(__model_list_eval_cell m2.gguf)"\n'
        + 'printf "M3=[%s]\\n" "$(__model_list_eval_cell m3.gguf)"\n'
        + 'printf "M4=[%s]\\n" "$(__model_list_eval_cell missing.gguf)"\n'
    )
    assert res.returncode == 0, res.stderr
    assert "M1=[ 77% 10/13]" in res.stdout
    assert "M2=[ 69%  9/13 (1 inv, 1 abs) · contract 5/6]" in res.stdout
    assert "M3=[contract 5/6]" in res.stdout
    assert "M4=[-]" in res.stdout
    # NOTES: traits stated by name/arch only; '-' when nothing is stated.
    res_notes = _run(
        _source()
        + 'printf "N1=[%s]\\n" "$(__model_list_notes "Nemotron-120B-A12B" "x.gguf" nemotron_h_moe)"\n'
        + 'printf "N2=[%s]\\n" "$(__model_list_notes "Qwen3 Coder Next" "x.gguf" qwen3next)"\n'
        + 'printf "N3=[%s]\\n" "$(__model_list_notes "Muse-Glimmer-30B" "x.gguf" muse-glimmer)"\n'
        + 'printf "N4=[%s]\\n" "$(__model_list_notes "Qwen-Image-2.1-Turbo" "x.gguf" qwen_image)"\n'
        + 'printf "N5=[%s]\\n" "$(__model_list_notes "Vicuna 7B v1.5" "x.gguf" llama)"\n'
        + 'printf "N6=[%s]\\n" "$(__model_list_notes "Qwen4-35B-A3B-abliterated" "x.gguf" qwen4exp)"\n'
    )
    assert res_notes.returncode == 0, res_notes.stderr
    assert "N1=[MoE]" in res_notes.stdout
    assert "N2=[coding]" in res_notes.stdout
    assert "N3=[vision]" in res_notes.stdout
    assert "N4=[image creator]" in res_notes.stdout
    assert "N5=[-]" in res_notes.stdout
    assert "N6=[abliterated, MoE]" in res_notes.stdout


def test_model_info_formats_eval_axes_cleanly_and_independently(tmp_path: Path) -> None:
    """__model_info prints readable eval_accuracy (no raw tabs) and surfaces contract/perf without outcomes."""
    latest = tmp_path / "state" / "evals" / "latest"
    latest.mkdir(parents=True)
    models_dir = tmp_path / "models"
    models_dir.mkdir()
    (models_dir / "alpha.gguf").write_text("stub", encoding="utf-8")
    (latest / "alpha.gguf.outcomes.json").write_text(
        '{"model": "alpha.gguf", "summary": {"accuracy": 0.769, "cases": 13, '
        '"counts": {"correct": 10, "incorrect": 2, "abstain": 1, "invalid": 0}}}\n',
        encoding="utf-8",
    )
    (latest / "alpha.gguf.contract.json").write_text(
        '{"model": "alpha.gguf", "policy": "strict", '
        '"legal": {"passed": 3, "probes": 3}, "agentic": {"passed": 2, "probes": 3}}\n',
        encoding="utf-8",
    )
    (latest / "alpha.gguf.perf.json").write_text(
        '{"manifest": {"model_id": "alpha.gguf"}, "workloads": ['
        '{"summary": {"decode_tokens_per_second": {"median": 42.5}, "ttft_ms": {"p90": 950.0}}}]}\n',
        encoding="utf-8",
    )
    (latest / "beta.gguf.contract.json").write_text(
        '{"model": "beta.gguf", "policy": "strict", '
        '"legal": {"passed": 2, "probes": 3}, "agentic": {"passed": 3, "probes": 3}}\n',
        encoding="utf-8",
    )
    (latest / "beta.gguf.perf.json").write_text(
        '{"manifest": {"model_id": "beta.gguf"}, "workloads": ['
        '{"summary": {"decode_tokens_per_second": {"median": 18.0}, "ttft_ms": {"p90": 1500.0}}}]}\n',
        encoding="utf-8",
    )
    row_alpha = (
        "1|Alpha|alpha.gguf|2.0G|Q4/q8_0/q8_0|qwen|999|32768|16384|10|1024|256|1|256|llama_server|"
        "auto|on|40.0|yes|no|no||||||||||||||||||||||||||||||||"
    )
    row_beta = (
        "2|Beta|beta.gguf|2.0G|Q4/q8_0/q8_0|qwen|999|32768|16384|10|1024|256|1|256|llama_server|"
        "auto|on|20.0|yes|no|no||||||||||||||||||||||||||||||||"
    )
    script = (
        _source()
        + f'LLM_STATE_DIR="{tmp_path}/state"\n'
        + f'LLAMA_MODEL_DIR="{models_dir}"\n'
        + '__tac_info() { printf "%s=%s\\n" "$1" "$2"; }\n'
        + '__llm_quant_rating() { printf "recommended"; }\n'
        + f'__llm_registry_entry_by_num() {{ if [[ "$1" == "1" ]]; then printf "%s\\n" "{row_alpha}"; '
        + f'elif [[ "$1" == "2" ]]; then printf "%s\\n" "{row_beta}"; fi; }}\n'
        + "echo ---ROW1---\n__model_info 1\necho ---ROW2---\n__model_info 2\n"
    )
    res = _run(script)
    assert res.returncode == 0, res.stderr
    row1, row2 = res.stdout.split("---ROW2---")
    assert "\t" not in row1
    assert "eval_accuracy=77% (10 ok · 2 wrong · 1 abstain · 0 invalid / 13)" in row1
    assert "eval_contract=legal 3/3 · agentic 2/3 (strict)" in row1
    assert "eval_perf=decode med 42.5 tps · ttft p90 max 950.0 ms · 1 workloads" in row1
    assert "eval_accuracy=" not in row2
    assert "eval_contract=legal 2/3 · agentic 3/3 (strict)" in row2
    assert "eval_perf=decode med 18.0 tps · ttft p90 max 1500.0 ms · 1 workloads" in row2


def test_bench_eval_outcomes_wires_repeat_knob() -> None:
    """__bench_eval_outcomes reads LLM_BENCH_OUTCOMES_REPEAT and passes --repeat."""
    res = _run(
        _source()
        + "declare -f __model_bench | grep -q 'LLM_BENCH_OUTCOMES_REPEAT'; echo KNOB=$?\n"
        + "declare -f __model_bench | grep -q -- '--repeat'; echo FLAG=$?\n"
    )
    assert res.returncode == 0, res.stderr
    assert res.stdout.split() == ["KNOB=0", "FLAG=0"]


def test_model_info_surfaces_flaky_cases_count(tmp_path: Path) -> None:
    """__model_info appends flaky count when summary.flaky_cases is non-empty."""
    latest = tmp_path / "state" / "evals" / "latest"
    latest.mkdir(parents=True)
    models_dir = tmp_path / "models"
    models_dir.mkdir()
    (models_dir / "alpha.gguf").write_text("stub", encoding="utf-8")
    (latest / "alpha.gguf.outcomes.json").write_text(
        '{"model": "alpha.gguf", "summary": {"accuracy": 0.75, "cases": 4, '
        '"counts": {"correct": 3, "incorrect": 1, "abstain": 0, "invalid": 0}, '
        '"flaky_cases": ["chat-arithmetic", "mix-unit"]}}\n',
        encoding="utf-8",
    )
    row_alpha = (
        "1|Alpha|alpha.gguf|2.0G|Q4/q8_0/q8_0|qwen|999|32768|16384|10|1024|256|1|256|llama_server|"
        "auto|on|40.0|yes|no|no||||||||||||||||||||||||||||||||"
    )
    script = (
        _source()
        + f'LLM_STATE_DIR="{tmp_path}/state"\n'
        + f'LLAMA_MODEL_DIR="{models_dir}"\n'
        + '__tac_info() { printf "%s=%s\\n" "$1" "$2"; }\n'
        + '__llm_quant_rating() { printf "recommended"; }\n'
        + f'__llm_registry_entry_by_num() {{ printf "%s\\n" "{row_alpha}"; }}\n'
        + "__model_info 1\n"
    )
    res = _run(script)
    assert res.returncode == 0, res.stderr
    assert "eval_accuracy=75% (3 ok · 1 wrong · 0 abstain · 0 invalid / 4 · 2 flaky)" in res.stdout


def test_bench_eval_outcomes_promotes_on_rc_0_or_1_and_refuses_incomplete(tmp_path: Path) -> None:
    """__bench_eval_outcomes forwards --max-tokens and promotes rc 0/1 (complete runs), never rc 2/124."""
    bench_src = REPO_ROOT / "scripts" / "11g-llm-bench.sh"
    for fake_rc, expect_promoted in ((0, True), (1, True), (2, False), (124, False)):
        case_dir = tmp_path / f"rc_{fake_rc}"
        run_dir = case_dir / "run"
        eval_root = case_dir / "evals"
        state_dir = case_dir / "state"
        (eval_root / "latest").mkdir(parents=True)
        (state_dir / "outcomes").mkdir(parents=True)
        run_dir.mkdir(parents=True)
        log_file = case_dir / "bench.log"
        argv_log = case_dir / "argv.log"
        script = f"""
eval "$(awk '/^function __bench_eval_outcomes\\(\\)/,/^}}/{{print}}' '{bench_src}')"
TACTICAL_REPO_ROOT='{REPO_ROOT}'
LLM_STATE_DIR='{state_dir}'
_eval_root='{eval_root}'
_run_dir='{run_dir}'
_safe='model.gguf'
_base='http://127.0.0.1:18081'
_served='model.gguf'
_req_timeout=30
_py='python3'
_log='{log_file}'
_eval_notes=''
__bench_run_with_timeout() {{
    shift
    printf '%s\\n' "$*" > '{argv_log}'
    printf '{{"summary": {{"accuracy": 0.5}}}}\\n' > "$_run_dir/$_safe.outcomes.json"
    return {fake_rc}
}}
LLM_BENCH_OUTCOMES_MAX_TOKENS=768 __bench_eval_outcomes 0
printf 'NOTES=[%s]\\n' "$_eval_notes"
"""
        res = _run(script)
        assert res.returncode == 0, res.stderr
        assert "--max-tokens 768" in argv_log.read_text(encoding="utf-8")
        latest_copy = eval_root / "latest" / "model.gguf.outcomes.json"
        outcomes_copy = state_dir / "outcomes" / "model.gguf.json"
        assert latest_copy.exists() is expect_promoted, (fake_rc, res.stdout)
        assert outcomes_copy.exists() is expect_promoted, (fake_rc, res.stdout)
        if not expect_promoted:
            assert f"outcomes failed (rc={fake_rc}); latest/ not updated" in res.stdout


def test_bench_eval_outcomes_defaults_to_4096_max_tokens(tmp_path: Path) -> None:
    """__bench_eval_outcomes defaults to 4096 tokens so reasoning models are not truncated."""
    bench_src = REPO_ROOT / "scripts" / "11g-llm-bench.sh"
    run_dir = tmp_path / "run"
    eval_root = tmp_path / "evals"
    state_dir = tmp_path / "state"
    (eval_root / "latest").mkdir(parents=True)
    (state_dir / "outcomes").mkdir(parents=True)
    run_dir.mkdir(parents=True)
    argv_log = tmp_path / "argv.log"
    script = f"""
eval "$(awk '/^function __bench_eval_outcomes\\(\\)/,/^}}/{{print}}' '{bench_src}')"
TACTICAL_REPO_ROOT='{REPO_ROOT}'
LLM_STATE_DIR='{state_dir}'
_eval_root='{eval_root}'
_run_dir='{run_dir}'
_safe='model.gguf'
_base='http://127.0.0.1:18081'
_served='model.gguf'
_req_timeout=30
_py='python3'
_log='{tmp_path / "bench.log"}'
_eval_notes=''
unset LLM_BENCH_OUTCOMES_MAX_TOKENS
__bench_run_with_timeout() {{
    shift
    printf '%s\\n' "$*" > '{argv_log}'
    printf '{{"summary": {{"accuracy": 1.0}}}}\\n' > "$_run_dir/$_safe.outcomes.json"
    return 0
}}
__bench_eval_outcomes 0
"""
    res = _run(script)
    assert res.returncode == 0, res.stderr
    assert "--max-tokens 4096" in argv_log.read_text(encoding="utf-8")


def test_bench_eval_contract_uses_configurable_max_tokens(tmp_path: Path) -> None:
    """__bench_eval_contract sends max_tokens 4096 by default and honours LLM_BENCH_CONTRACT_MAX_TOKENS.

    The default moved 1024 -> 4096 on 2026-12-28: the legal/agentic probes are long
    enough that a thinking model spent the whole 1024 inside its reasoning and
    answered `content: ""`, which read as a contract failure in `model list`.
    """
    bench_src = REPO_ROOT / "scripts" / "11g-llm-bench.sh"
    for env_val, expected_mt in (("", "4096"), ("512", "512")):
        case_dir = tmp_path / f"mt_{expected_mt}"
        run_dir = case_dir / "run"
        eval_root = case_dir / "evals"
        (eval_root / "latest").mkdir(parents=True)
        run_dir.mkdir(parents=True)
        log_file = case_dir / "bench.log"
        payloads = case_dir / "payloads.jsonl"
        env_prefix = f"LLM_BENCH_CONTRACT_MAX_TOKENS={env_val} " if env_val else ""
        script = f"""
source '{REPO_ROOT}/scripts/prompt-sets.sh'
eval "$(awk '/^function __bench_eval_contract\\(\\)/,/^}}/{{print}}' '{bench_src}')"
TACTICAL_REPO_ROOT='{REPO_ROOT}'
_eval_root='{eval_root}'
_run_dir='{run_dir}'
_safe='model.gguf'
_url='http://127.0.0.1:18081/v1/chat/completions'
_served='model.gguf'
_req_timeout=30
_py='{REPO_ROOT}/.venv/bin/python3'
_log='{log_file}'
_eval_notes=''
curl() {{
    local prev=''
    for arg in "$@"; do
        if [[ "$prev" == "-d" ]]; then
            printf '%s\\n' "$arg" >> '{payloads}'
        fi
        prev="$arg"
    done
    printf '{{"choices":[{{"message":{{"content":"VALIDATED"}}}}]}}\\n'
}}
LLM_BENCH_CONTRACT_REPEAT=1 {env_prefix}__bench_eval_contract 0
"""
        res = _run(script)
        assert res.returncode == 0, res.stderr
        lines = [ln for ln in payloads.read_text(encoding="utf-8").splitlines() if ln.strip()]
        assert len(lines) == 2
        for line in lines:
            assert f'"max_tokens":{expected_mt}' in line, line


def test_model_list_cells_name_the_code_that_dominates_them(tmp_path: Path) -> None:
    """Catches three different invalids reading as the same bare "13 inv" (2026-12-28).

    Qwen4-9B had 10 `outcome-no-answer-marker` + 3 `raw-syntax`, Zubr Mini had 10
    `outcome-truncated`, and Qwen2.5-1.5B-MoE echoed and looped — all shown as
    "0% 0/13 (13 inv)".  Likewise five rows read CONTRACT `0/6` with every probe
    `empty`/`truncated`, which is a budget finding about the harness, not six
    contract failures by the model.  Wrong outcome detected: a bare count hides an
    instrument failure behind what reads as a model verdict.
    """
    latest = tmp_path / "state" / "evals" / "latest"
    latest.mkdir(parents=True)
    (latest / "m5.gguf.outcomes.json").write_text(
        '{"model": "m5.gguf", "summary": {"accuracy": 0.0, "cases": 13, '
        '"counts": {"correct": 0, "incorrect": 0, "abstain": 0, "invalid": 13}, '
        '"code_counts": {"outcome-no-answer-marker": 10, "raw-syntax": 3}}}\n',
        encoding="utf-8",
    )
    (latest / "m6.gguf.contract.json").write_text(
        '{"model": "m6.gguf", "policy": "strict", '
        '"legal": {"passed": 0, "probes": 3, "counts": {"truncated": 3}}, '
        '"agentic": {"passed": 0, "probes": 3, "counts": {"truncated": 3}}}\n',
        encoding="utf-8",
    )
    res = _run(
        _source()
        + f'LLM_STATE_DIR="{tmp_path}/state"\n'
        + 'printf "M5=[%s]\\n" "$(__model_list_eval_cell m5.gguf)"\n'
        + 'printf "M6=[%s]\\n" "$(__model_list_eval_cell m6.gguf)"\n'
    )
    assert res.returncode == 0, res.stderr
    assert "M5=[  0%  0/13 (13 inv: 10 no-answer-marker)]" in res.stdout, res.stdout
    assert "M6=[contract 0/6 (6 trunc)]" in res.stdout, res.stdout

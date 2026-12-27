"""Selection-report tests: the dimensions are joined, and absent evidence never wins.

The report exists to stop a throughput winner from passing as a quality winner.  So
the load-bearing properties are:

  * a dimension that was not measured is printed as ABSENT, never as zero and never
    silently omitted,
  * a model with no correctness observation says so instead of inheriting a figure,
  * the recommendation check can only say "agrees" when there was measured evidence
    to agree WITH, and
  * `best_measured` never picks a model that has no observation.

# REF: "Jev Your Engines: Seven Open Decision Models vs. a Generative LLM"
# (Lambert Leong, TDS, 2026-10-15) —
# https://towardsdatascience.com/jev-your-engines-seven-open-decision-models-vs-a-generative-llm/
# "Measure correct routes, invalid outputs, latency and abstentions together" — the
# requirement this report implements, and the reason a missing dimension is printed
# ABSENT instead of being quietly left out.
"""

import json

from tools.llm_selection_report import (
    OUTCOME_COLUMNS,
    image_summary_for,
    load_image_autotune,
    Dimension,
    agreement,
    best_measured,
    eval_for,
    load_evals,
    load_outcomes,
    outcome_for,
    parse_registry,
    render_markdown,
)

_REGISTRY = "\n".join(
    [
        "#|name|file|size_gb|quant_cache|arch|gpu_layers|gguf_ctx|ctx|threads|batch|ubatch|parallel|"
        "fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram|prefill_tps|"
        "p2_ctx|p2_batch|p2_ubatch|p2_tps|p2_prefill|spec_type|spec_draft_model|spec_draft_n_max|"
        "spec_draft_ngl|spec_draft_device|spec_accept_len|workload|ttft_ms|bench_ctx|"
        "bench_max_chunks|bench_avg_prompt_tokens|repeat_penalty|repeat_last_n|meas_load|"
        "meas_n|meas_spread|meas_drift|meas_state",
        # a full 45-column certified row
        "1|Alpha Coder|alpha.gguf|2.3G|Q4|phi3|999|32768|24064|6|512|128|1|256|native|auto|on|"
        "41.5|yes|no|no|137.3|21504|1024|256|12.6|851.0|ngram||4|||0|"
        "chat|1200|8192|4|700|1.1|256|1.0|3|0.1|0.0|certified",
        # the same shape, indicative
        "2|Beta|beta.gguf|3.1G|Q4|llama|999|262144|12288|6|1024|128|1|256|native|auto|on|"
        "12.0|yes|no|no|99.0|12288|1024|128|11.0|700.0|||||||"
        "chat|2000|8192|4|700|1.1|256|1.0|3|0.1|0.0|indicative",
        # a LEGACY 20-column row: no workload, no meas_state
        "3|Gamma|gamma.gguf|1.1G|Q4|qwen|999|4096|4|256|64|1|128|native|auto|on|5.0|yes|no|no",
    ]
)


def _write_registry(tmp_path) -> str:
    path = tmp_path / "models.conf"
    path.write_text(_REGISTRY + "\n", encoding="utf-8")
    return str(path)


def _artefact(path, model, results, limits=None):
    artefact = {
        "tool": "llm_outcome_cases",
        "model": model,
        "summary": {"cases": len(results)},
        "results": results,
        "limits": limits or [],
    }
    path.write_text(json.dumps(artefact), encoding="utf-8")
    return str(path)


def _result(workload: str, outcome: str) -> dict[str, str]:
    return {"case": f"{workload}-x", "workload": workload, "outcome": outcome}


def test_registry_rows_are_parsed_and_a_legacy_row_is_padded_not_dropped(tmp_path):
    rows = parse_registry(_write_registry(tmp_path))
    assert [row.num for row in rows] == ["1", "2", "3"]
    assert rows[0].workload == "chat"
    assert rows[0].meas_state == "certified"
    assert rows[0].certified is True
    # the legacy row survives, with its unrecorded columns visible as absent
    assert rows[2].workload == "-"
    assert rows[2].meas_state == "-"
    assert rows[2].certified is False


def test_a_row_is_joinable_by_display_name_or_by_artifact_filename(tmp_path):
    rows = parse_registry(_write_registry(tmp_path))
    # the registry carries both, and a server may report either
    assert rows[0].key == "alpha coder"
    assert rows[0].file_key == "alpha"
    assert rows[0].matches("alpha") is True
    assert rows[0].matches("alpha coder") is True
    assert rows[0].matches("beta") is False


def test_a_filename_keyed_artefact_still_joins(tmp_path):
    """A server reports the GGUF it launched; the registry stores both names."""
    rows = parse_registry(_write_registry(tmp_path))
    outcomes, _ = load_outcomes(_artefact(tmp_path / "a.json", "alpha.gguf", [_result("chat", "correct")]))
    markdown = render_markdown(
        rows, outcomes, {}, [Dimension(source="correctness", detail="1 model")], agreement("", {}, rows)
    )
    row = next(line for line in markdown.splitlines() if line.startswith("| 1 |"))
    assert "| 1 |" in row
    assert "no observation" not in row


def test_report_is_explicitly_quality_blind_with_no_outcomes(tmp_path):
    rows = parse_registry(_write_registry(tmp_path))
    markdown = render_markdown(
        rows,
        {},
        {},
        [Dimension(source="correctness", detail="not supplied"), Dimension(source="format", detail="n/a")],
        agreement("", {}, rows),
    )
    assert "QUALITY-BLIND" in markdown
    assert "no observation" in markdown
    assert "a faster model with worse answers cannot lose" in markdown


def test_a_model_without_an_observation_is_named_in_coverage(tmp_path):
    rows = parse_registry(_write_registry(tmp_path))
    outcomes, _ = load_outcomes(_artefact(tmp_path / "a.json", "Alpha Coder", [_result("chat", "correct")]))
    markdown = render_markdown(
        rows, outcomes, {}, [Dimension(source="correctness", detail="1 model")], agreement("", {}, rows)
    )
    assert "no correctness observation for 2 model(s)" in markdown
    assert "QUALITY-BLIND" not in markdown


def test_both_dimensions_appear_together_in_one_table(tmp_path):
    rows = parse_registry(_write_registry(tmp_path))
    outcomes, _ = load_outcomes(
        _artefact(
            tmp_path / "a.json",
            "Alpha Coder",
            [
                _result("chat", "correct"),
                _result("chat", "incorrect"),
                _result("chat", "invalid"),
            ],
        )
    )
    fmt = {"workload": "agentic", "probes": 3, "policy": "strict", "counts": {"ok": 3}}
    markdown = render_markdown(
        rows,
        outcomes,
        fmt,
        [Dimension(source="correctness", detail=""), Dimension(source="format", detail="")],
        agreement("", {}, rows),
    )
    # one row of the table carries throughput AND the four outcome columns
    row = next(line for line in markdown.splitlines() if line.startswith("| 1 |"))
    assert "41.5" in row
    for column in OUTCOME_COLUMNS:
        assert column in markdown
    assert "policy=strict" in markdown


def test_an_absent_dimension_is_reported_ABSENT_not_zero(tmp_path):
    rows = parse_registry(_write_registry(tmp_path))
    markdown = render_markdown(
        rows,
        {},
        {},
        [Dimension(source="correctness", detail="x"), Dimension(source="format", detail="not supplied")],
        agreement("", {}, rows),
    )
    assert "**ABSENT**" in markdown


def test_a_directory_of_artefacts_is_read_per_model(tmp_path):
    directory = tmp_path / "outcomes"
    directory.mkdir()
    _artefact(directory / "a.json", "Alpha Coder", [_result("chat", "correct")])
    _artefact(directory / "b.json", "Beta", [_result("chat", "invalid")])
    outcomes, dimension = load_outcomes(str(directory))
    assert set(outcomes) == {"alpha coder", "beta"}
    assert dimension.present is True
    assert "2 model(s)" in dimension.detail


def test_best_measured_ranks_on_correct_first_then_fewest_invalid(tmp_path):
    """The two criteria must DISAGREE, or this case cannot tell which one ran.

    Alpha has more correct answers but five invalid ones; Beta has fewer invalid
    but only one correct.  Correct-first selects Alpha; fewest-invalid-first
    selects Beta.  The old fixture gave Alpha both advantages, so it passed under
    either rule and `assert worse and better` only silenced unused names.
    """
    rows = parse_registry(_write_registry(tmp_path))
    _artefact(
        tmp_path / "alpha.json",
        "Alpha Coder",
        [_result("chat", "correct"), _result("chat", "correct")] + [_result("chat", "invalid")] * 5,
    )
    _artefact(
        tmp_path / "beta.json",
        "Beta",
        [_result("chat", "correct")],
    )
    outcomes, _ = load_outcomes(str(tmp_path))
    best = best_measured(outcomes, rows)
    assert best is not None
    assert best[0] == "Alpha Coder"


def test_best_measured_ignores_a_model_with_no_observation(tmp_path):
    rows = parse_registry(_write_registry(tmp_path))
    outcomes, _ = load_outcomes(_artefact(tmp_path / "a.json", "Alpha Coder", [_result("chat", "invalid")]))
    best = best_measured(outcomes, rows)
    assert best is not None
    assert best[0] == "Alpha Coder"  # the only measured model, even though it failed
    assert "Beta" not in [best[0]]


def test_the_recommendation_check_says_agrees_only_when_it_did(tmp_path):
    rows = parse_registry(_write_registry(tmp_path))
    directory = tmp_path / "outcomes"
    directory.mkdir()
    _artefact(directory / "alpha.json", "Alpha Coder", [_result("chat", "correct")])
    _artefact(directory / "beta.json", "Beta", [_result("chat", "invalid")])
    outcomes, _ = load_outcomes(str(directory))

    agrees = agreement("1", outcomes, rows)
    assert agrees["available"] is True
    assert agrees["agree"] is True
    assert agrees["best_measured"] == "Alpha Coder"

    disagrees = agreement("2", outcomes, rows)
    assert disagrees["available"] is True
    assert disagrees["agree"] is False


def test_the_recommendation_check_admits_when_it_has_no_evidence(tmp_path):
    rows = parse_registry(_write_registry(tmp_path))
    missing = agreement("1", {}, rows)
    assert missing["available"] is False
    assert "no correctness observations" in missing["reason"]

    outcomes, _ = load_outcomes(_artefact(tmp_path / "a.json", "Alpha Coder", [_result("chat", "correct")]))
    unknown = agreement("99", outcomes, rows)
    assert unknown["available"] is False
    assert "not in the registry" in unknown["reason"]


def _bench_evals_dir(tmp_path):
    """A `model bench` evals/latest directory: one model's three artefact types."""
    directory = tmp_path / "evals"
    directory.mkdir()
    safe = "alpha.gguf"
    _artefact(
        directory / f"{safe}.outcomes.json",
        safe,
        [_result("chat", "correct"), _result("chat", "incorrect")],
    )
    (directory / f"{safe}.contract.json").write_text(
        json.dumps(
            {
                "model": safe,
                "policy": "strict",
                "legal": {"workload": "legal", "policy": "strict", "probes": 3, "passed": 3, "failed": 0},
                "agentic": {"workload": "agentic", "policy": "strict", "probes": 3, "passed": 2, "failed": 1},
            }
        ),
        encoding="utf-8",
    )
    (directory / f"{safe}.perf.json").write_text(
        json.dumps(
            {
                "manifest": {"model_id": safe},
                "status": "complete",
                "workloads": [
                    {
                        "id": "chat-reasoning",
                        "summary": {
                            "decode_tokens_per_second": {"median": 50.0},
                            "ttft_ms": {"p90": 1200.0},
                        },
                    },
                    {
                        "id": "math-word",
                        "summary": {
                            "decode_tokens_per_second": {"median": 52.0},
                            "ttft_ms": {"p90": 900.0},
                        },
                    },
                ],
            }
        ),
        encoding="utf-8",
    )
    return str(directory)


def test_load_evals_reads_all_three_bench_artefact_families(tmp_path):
    outcomes, contracts, perfs, dims = load_evals(_bench_evals_dir(tmp_path))
    assert set(outcomes) == {"alpha"}
    assert set(contracts) == {"alpha"}
    assert set(perfs) == {"alpha"}
    assert contracts["alpha"]["workloads"]["legal"]["passed"] == 3
    assert perfs["alpha"]["decode_median"] == 52.0  # upper-middle of the sorted medians
    assert perfs["alpha"]["ttft_p90_max"] == 1200.0
    assert all(d.present for d in dims)


def test_load_evals_on_a_missing_path_reports_absent_not_crash(tmp_path):
    outcomes, contracts, perfs, dims = load_evals(str(tmp_path / "nope"))
    assert outcomes == {} and contracts == {} and perfs == {}
    assert all(not d.present for d in dims)


def test_render_markdown_adds_contract_and_perf_columns_only_when_present(tmp_path):
    rows = parse_registry(_write_registry(tmp_path))
    outcomes, contracts, perfs, dims = load_evals(_bench_evals_dir(tmp_path))
    markdown = render_markdown(
        rows,
        outcomes,
        {},
        dims,
        agreement("", outcomes, rows),
        contracts=contracts,
        perfs=perfs,
    )
    row = next(line for line in markdown.splitlines() if line.startswith("| 1 |"))
    assert "contract" in markdown
    assert "perf tps" in markdown
    assert "legal 3/3" in row
    assert "agentic 2/3" in row
    assert "52.0" in row
    # a row with no eval artefact still renders, with dashes
    gamma = next(line for line in markdown.splitlines() if line.startswith("| 3 |"))
    assert "no observation" in gamma


def test_render_markdown_hides_eval_columns_when_no_evals_were_supplied(tmp_path):
    rows = parse_registry(_write_registry(tmp_path))
    outcomes, _ = load_outcomes(_artefact(tmp_path / "a.json", "Alpha Coder", [_result("chat", "correct")]))
    markdown = render_markdown(
        rows, outcomes, {}, [Dimension(source="correctness", detail="")], agreement("", {}, rows)
    )
    assert "contract" not in markdown.splitlines()[3]
    assert "perf tps" not in markdown


def test_render_markdown_header_has_single_trailing_pipe(tmp_path):
    rows = parse_registry(_write_registry(tmp_path))
    outcomes, contracts, perfs, dims = load_evals(_bench_evals_dir(tmp_path))
    md_plain = render_markdown(
        rows, outcomes, {}, [Dimension(source="correctness", detail="")], agreement("", {}, rows)
    )
    md_eval = render_markdown(rows, outcomes, {}, dims, agreement("", outcomes, rows), contracts=contracts, perfs=perfs)
    for md in (md_plain, md_eval):
        header = next(line for line in md.splitlines() if line.startswith("| # |"))
        assert header.endswith(" |")
        assert not header.endswith("||")


def test_load_evals_joins_alias_server_id_by_artefact_filename_without_duplicating(tmp_path):
    """Server reporting an alias id ('local-alias') still joins to `sub/alpha.gguf` via stem."""
    reg_path = tmp_path / "models.conf"
    reg_path.write_text(
        "\n".join(
            [
                "#|name|file|size_gb|tps|workload|ttft_ms|meas_state",
                "1|Alpha Coder|sub/alpha.gguf|2.3G|Q4|chat|999|32768|24064|6|512|128|1|256|native|auto|on|"
                "41.5|yes|no|no|137.3|21504|1024|256|12.6|851.0|ngram||4|||0|"
                "chat|1200|8192|4|700|1.1|256|1.0|3|0.1|0.0|certified",
            ]
        )
        + "\n",
        encoding="utf-8",
    )
    rows = parse_registry(str(reg_path))
    eval_dir = tmp_path / "evals"
    eval_dir.mkdir()
    safe = "sub_alpha.gguf"
    _artefact(eval_dir / f"{safe}.outcomes.json", "local-alias", [_result("chat", "correct")])
    (eval_dir / f"{safe}.contract.json").write_text(
        json.dumps({"model": "local-alias", "policy": "strict", "legal": {"probes": 3, "passed": 3, "failed": 0}}),
        encoding="utf-8",
    )
    (eval_dir / f"{safe}.perf.json").write_text(
        json.dumps(
            {
                "manifest": {"model_id": "local-alias"},
                "status": "complete",
                "workloads": [{"summary": {"decode_tokens_per_second": {"median": 48.0}, "ttft_ms": {"p90": 800.0}}}],
            }
        ),
        encoding="utf-8",
    )
    outcomes, contracts, perfs, dims = load_evals(str(eval_dir))
    assert len(outcomes) == 1
    assert len(contracts) == 1
    assert len(perfs) == 1
    assert outcome_for(rows[0], outcomes) is not None
    assert eval_for(rows[0], contracts) is not None
    assert eval_for(rows[0], perfs) is not None
    md = render_markdown(rows, outcomes, {}, dims, agreement("1", outcomes, rows), contracts=contracts, perfs=perfs)
    row_line = next(line for line in md.splitlines() if line.startswith("| 1 |"))
    assert "no observation" not in row_line
    assert "legal 3/3" in row_line
    assert "48.0" in row_line


def test_load_evals_joins_renamed_artefact_by_recorded_model_id(tmp_path):
    """An artefact renamed by a rescan still joins via its recorded model id."""
    reg_path = tmp_path / "models.conf"
    reg_path.write_text(
        "\n".join(
            [
                "#|name|file|size_gb",
                "1|Alpha Coder|new_dir/alpha.gguf|2.3G|Q4|phi3|999|32768|24064|6|512|128|1|256|native|auto|on|"
                "41.5|yes|no|no|137.3|21504|1024|256|12.6|851.0|ngram||4|||0|"
                "chat|1200|8192|4|700|1.1|256|1.0|3|0.1|0.0|certified",
            ]
        )
        + "\n",
        encoding="utf-8",
    )
    rows = parse_registry(str(reg_path))
    eval_dir = tmp_path / "evals"
    eval_dir.mkdir()
    _artefact(eval_dir / "old_dir_alpha.gguf.outcomes.json", "/models/alpha.gguf", [_result("chat", "correct")])
    outcomes, _, _, _ = load_evals(str(eval_dir))
    assert outcome_for(rows[0], outcomes) is not None


def test_image_row_reports_s_per_image_not_tok_s(tmp_path, monkeypatch):
    """A comfyui row joins its ComfyUI sweep: s/img + certified config."""
    monkeypatch.setenv("HOME", str(tmp_path))  # no legacy record to fall back to
    reg_path = tmp_path / "models.conf"
    reg_path.write_text(
        "\n".join(
            [
                "#|name|file|size_gb",
                "4|qwen-image-2.1-turbo-Q8_0|Qwen-Image/qwen-image-2.1-turbo-Q8_0.gguf|7.2G|"
                "Q8_0/q8_0/q8_0|qwen_image|999|0|16384|14|1024|256|1|1024|comfyui|auto|on|0|"
                "no|no|no||||||||||||||chat|||||1.1|256||||||||",
            ]
        )
        + "\n",
        encoding="utf-8",
    )
    rows = parse_registry(str(reg_path))
    assert rows[0].is_image and rows[0].backend == "comfyui"
    latest = tmp_path / "latest.json"
    latest.write_text(
        json.dumps(
            {
                "name": "qwen-image-2.1-turbo-Q8_0",
                "unet": "qwen-image-2.1-turbo-Q8_0.gguf",
                "certified": "steps6",
                "verdict": "steps6 certified: 12.1s/image vs reference 14.6s",
                "stamp": "20261226-183220",
                "rows": [
                    {"label": "steps6", "seconds": 12.1},
                    {"label": "steps6", "seconds": 12.0},
                ],
            }
        ),
        encoding="utf-8",
    )
    image = load_image_autotune(str(latest))
    summary = image_summary_for(rows[0], image)
    assert summary is not None
    assert summary["certified"] == "steps6"
    assert summary["s_per_image"] == 12.1
    md = render_markdown(rows, {}, {}, [], agreement("", {}, rows), image_autotune=image)
    row_line = next(line for line in md.splitlines() if line.startswith("| 4 |"))
    assert "12.1s/img" in row_line
    assert "image steps6 certified" in row_line
    assert "| image |" in row_line
    # No sweep record: absent figure, never an invented one.
    md_bare = render_markdown(rows, {}, {}, [], agreement("", {}, rows))
    bare_line = next(line for line in md_bare.splitlines() if line.startswith("| 4 |"))
    assert "s/img" not in bare_line and "| image |" in bare_line
    assert load_image_autotune(str(tmp_path / "missing.json")) is None

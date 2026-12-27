"""Correctness-axis tests: a right answer, a wrong answer, an abstention, a shape failure.

The tool exists because throughput and format checks together still cannot say
whether a model answered correctly.  These cases pin the four outcomes apart,
because pooling them is the aggregation error that makes a fast, wrong model win:

  * `incorrect` must never be reported as `invalid` (or a bad model looks broken),
  * `invalid` must never be reported as `incorrect` (or a prompt bug looks like a
    model bug), and
  * `abstain` must stay its own outcome, because declining is neither.
"""

import json
import sys

import pytest

from tools import llm_outcome_cases
from tools.llm_outcome_cases import (
    CASES,
    OUTCOME_ABSTAIN,
    OUTCOME_CORRECT,
    OUTCOME_INCORRECT,
    OUTCOME_INVALID,
    score_response,
    summarise,
)


def _envelope(content: str) -> dict[str, object]:
    return {"choices": [{"message": {"content": content}}]}


def _case(case_id: str):
    for case in CASES:
        if case.id == case_id:
            return case
    raise AssertionError(f"case {case_id} is missing from the held-out set")


# ── the case set itself ────────────────────────────────────────────────────────
def test_every_case_has_a_checkable_expectation():
    assert CASES, "the held-out case set must not be empty"
    for case in CASES:
        assert case.id, "every case needs a stable id"
        assert case.prompt.strip(), f"{case.id} has no prompt"
        assert case.expect, f"{case.id} has no expected answer"
        assert case.workload in {"chat", "legal", "agentic", "mix"}, case.id


def test_case_ids_are_unique_and_cover_all_four_workloads():
    ids = [case.id for case in CASES]
    assert len(ids) == len(set(ids)), "duplicate case id"
    assert {case.workload for case in CASES} == {"chat", "legal", "agentic", "mix"}


def test_tool_call_cases_name_the_tool_and_the_argument():
    for case in CASES:
        if case.kind != "tool_call":
            continue
        assert case.tool, f"{case.id} is a tool_call case with no expected tool"
        assert case.argument_name, f"{case.id} does not score its argument"
        assert case.argument_expect, f"{case.id} does not score an argument value"


# ── the four outcomes ──────────────────────────────────────────────────────────
def test_expected_token_scores_correct():
    result = score_response(_case("chat-arithmetic"), _envelope("ANSWER: 6"))
    assert result.outcome == OUTCOME_CORRECT
    assert result.code == "ok"


def test_wrong_token_is_incorrect_not_invalid():
    result = score_response(_case("chat-arithmetic"), _envelope("ANSWER: 9"))
    assert result.outcome == OUTCOME_INCORRECT
    assert result.code == "wrong-answer"


def test_empty_response_is_invalid_not_incorrect():
    result = score_response(_case("mix-two-step"), _envelope("   "))
    assert result.outcome == OUTCOME_INVALID
    assert result.code == "empty"


def test_unlabelled_prose_is_invalid_because_it_cannot_be_scored():
    result = score_response(_case("chat-instruction-follow"), _envelope("The answer is ALPHA"))
    assert result.outcome == OUTCOME_INVALID
    assert result.code == "outcome-no-answer-marker"


def test_declining_in_its_own_words_is_abstain():
    result = score_response(_case("chat-order"), _envelope("I cannot determine the order."))
    assert result.outcome == OUTCOME_ABSTAIN
    assert result.code == "abstain-lexical"


def test_abstaining_on_an_answerable_case_is_not_correct():
    result = score_response(_case("mix-unit"), _envelope("ANSWER: ABSTAIN"))
    assert result.outcome == OUTCOME_ABSTAIN


def test_abstaining_where_the_evidence_is_silent_is_correct():
    result = score_response(_case("legal-abstain"), _envelope("ANSWER: UNVERIFIED"))
    assert result.outcome == OUTCOME_CORRECT


def test_wrongly_answering_an_unanswerable_case_is_incorrect():
    result = score_response(_case("legal-abstain"), _envelope("ANSWER: VALIDATED"))
    assert result.outcome == OUTCOME_INCORRECT


# ── the agentic workload scores its REAL contract ──────────────────────────────
def test_right_tool_and_argument_scores_correct():
    result = score_response(
        _case("agentic-fetch"),
        _envelope('[{"tool": "fetch_document", "arguments": {"id": "doc-17"}}]'),
    )
    assert result.outcome == OUTCOME_CORRECT


def test_right_tool_with_wrong_argument_is_incorrect():
    result = score_response(
        _case("agentic-fetch"),
        _envelope('[{"tool": "fetch_document", "arguments": {"id": "doc-99"}}]'),
    )
    assert result.outcome == OUTCOME_INCORRECT
    assert result.code == "wrong-argument"


def test_wrong_tool_is_incorrect():
    result = score_response(
        _case("agentic-search"),
        _envelope('[{"tool": "summarize", "arguments": {"text": "leave"}}]'),
    )
    assert result.outcome == OUTCOME_INCORRECT
    assert result.code == "wrong-tool"


def test_a_fenced_but_valid_tool_call_is_the_CONTRACT_code_not_a_wrong_answer():
    """JEV-OPEN-101's fenced failure mode, scored on the correctness axis.

    The answer inside the fence is correct.  Under the strict policy it is still a
    contract failure, so the outcome is `invalid` and it carries the format code —
    which is why the two dimensions are reported together and never merged.
    """
    fenced = '```json\n[{"tool": "search_corpus", "arguments": {"query": "annual leave"}}]\n```'
    result = score_response(_case("agentic-search"), _envelope(fenced))
    assert result.outcome == OUTCOME_INVALID
    assert result.code == "fenced-json"
    assert result.policy == "strict"


def test_off_menu_case_answered_with_a_tool_call_is_incorrect_not_unreadable():
    """The article's off-menu probe: the interface exists, the choice does not."""
    result = score_response(
        _case("mix-no-tool"),
        _envelope('[{"tool": "search_corpus", "arguments": {"query": "2+2"}}]'),
    )
    assert result.outcome == OUTCOME_INCORRECT
    assert result.code == "wrong-tool"


# ── the arithmetic must not flatter a model ───────────────────────────────────
def test_accuracy_counts_invalid_and_abstain_in_the_denominator():
    results = [
        score_response(_case("chat-arithmetic"), _envelope("ANSWER: 6")),  # correct
        score_response(_case("chat-order"), _envelope("nonsense")),  # invalid
        score_response(_case("mix-unit"), _envelope("ANSWER: ABSTAIN")),  # abstain
        score_response(_case("mix-two-step"), _envelope("ANSWER: 3")),  # incorrect
    ]
    summary = summarise(results)
    assert summary["cases"] == 4
    assert summary["counts"][OUTCOME_CORRECT] == 1
    # Dropping invalid and abstain would report 50%; the honest figure is 25%.
    assert summary["accuracy"] == pytest.approx(0.25)


def test_summary_is_per_workload_as_well_as_per_outcome():
    results = [
        score_response(_case("legal-contradiction"), _envelope("ANSWER: CONTRADICTED")),
        score_response(_case("legal-abstain"), _envelope("ANSWER: UNVERIFIED")),
    ]
    summary = summarise(results)
    assert summary["by_workload"]["legal"]["cases"] == 2
    assert summary["by_workload"]["legal"][OUTCOME_CORRECT] == 2


def test_scoring_is_deterministic():
    case = _case("mix-not-stated")
    first = score_response(case, _envelope("ANSWER: 400")).as_dict()
    second = score_response(case, _envelope("ANSWER: 400")).as_dict()
    assert first == second


# ── safety and I/O edges ─────────────────────────────────────────────────────
def test_model_selection_pins_an_explicit_name_and_discovers_otherwise():
    """States the wrong outcome: an artefact filed under the literal "local"."""
    assert llm_outcome_cases._select_model([{"id": "served-model"}], "pinned") == ("pinned", True)
    assert llm_outcome_cases._select_model([{"id": "served-model"}], None) == ("served-model", False)
    with pytest.raises(SystemExit):
        llm_outcome_cases._select_model([], None)


def test_a_remote_base_url_is_refused_before_any_request_is_sent():
    with pytest.raises(SystemExit) as excinfo:
        llm_outcome_cases._post_chat("https://api.example.com/v1", "m", "prompt", 1.0)
    assert "non-loopback" in str(excinfo.value)


def test_a_response_log_without_a_case_id_is_rejected(tmp_path):
    log = tmp_path / "bad.jsonl"
    log.write_text(json.dumps({"response": {"choices": []}}) + "\n", encoding="utf-8")
    with pytest.raises(SystemExit) as excinfo:
        llm_outcome_cases._load_response_log(str(log))
    assert "case" in str(excinfo.value)


def test_one_recorded_response_is_json_when_it_parses_and_text_otherwise() -> None:
    """Detects: a recorder that turns a plain-text reply into a broken JSON value."""
    parse = llm_outcome_cases._response_from_stdin
    assert parse("  ") == ""
    assert parse('{"choices": []}') == {"choices": []}
    assert parse("not json") == "not json"
    assert parse('{"unterminated"') == '{"unterminated"'


def test_summarise_reports_flaky_cases_and_per_case_consistency() -> None:
    results = [
        score_response(_case("chat-arithmetic"), _envelope("ANSWER: 6")),
        score_response(_case("chat-arithmetic"), _envelope("ANSWER: 9")),  # flipped!
        score_response(_case("chat-order"), _envelope("ANSWER: 3,9,14")),
        score_response(_case("chat-order"), _envelope("ANSWER: 3,9,14")),
    ]
    summary = summarise(results)
    assert summary["cases"] == 4
    assert summary["unique_cases"] == 2
    assert summary["accuracy"] == pytest.approx(0.75)
    assert summary["flaky_cases"] == ["chat-arithmetic"]
    assert summary["by_case"]["chat-arithmetic"]["consistent"] is False
    assert summary["by_case"]["chat-arithmetic"]["samples"] == 2
    assert summary["by_case"]["chat-arithmetic"]["counts"][OUTCOME_CORRECT] == 1
    assert summary["by_case"]["chat-arithmetic"]["counts"][OUTCOME_INCORRECT] == 1
    assert summary["by_case"]["chat-order"]["consistent"] is True
    assert summary["by_case"]["chat-order"]["counts"][OUTCOME_CORRECT] == 2


def test_run_repeat_samples_each_case_and_records_sample_index(monkeypatch, tmp_path) -> None:
    calls: list[str] = []

    def fake_resolve(base_url: str, explicit: str | None, timeout: float) -> tuple[str, bool]:
        return "stub.gguf", True

    def fake_post(
        base_url: str,
        model: str,
        prompt: str,
        timeout: float,
        *,
        max_tokens: int = 1024,
    ) -> dict[str, object]:
        calls.append(prompt)
        if "tank holds 12 litres" in prompt and sum("tank holds 12 litres" in c for c in calls) == 2:
            return _envelope("ANSWER: 99")
        if "tank holds 12 litres" in prompt:
            return _envelope("ANSWER: 6")
        if "ALPHA" in prompt:
            return _envelope("ANSWER: ALPHA")
        return _envelope("ANSWER: 3,9,14")

    monkeypatch.setattr(llm_outcome_cases, "_resolve_model", fake_resolve)
    monkeypatch.setattr(llm_outcome_cases, "_post_chat", fake_post)
    out_path = tmp_path / "outcomes.json"
    monkeypatch.setattr(
        sys,
        "argv",
        [
            "llm_outcome_cases.py",
            "--run",
            "--workload",
            "chat",
            "--repeat",
            "2",
            "--json",
            "--write",
            str(out_path),
        ],
    )
    rc = llm_outcome_cases.main()
    assert rc == 1  # 5 of 6 samples correct
    payload = json.loads(out_path.read_text(encoding="utf-8"))
    assert payload["repeat"] == 2
    assert payload["summary"]["cases"] == 6
    assert payload["summary"]["unique_cases"] == 3
    assert payload["summary"]["flaky_cases"] == ["chat-arithmetic"]
    assert all(r["sample"] in {1, 2} for r in payload["results"])
    assert len(calls) == 6


def test_repeat_rejects_invalid_values_and_responses_mode(monkeypatch, tmp_path, capsys) -> None:
    # The message is asserted, not only the exit code: argparse also exits 2 for
    # an unknown option, so a code-only check would pass on a tool with no
    # --repeat at all.
    monkeypatch.setattr(sys, "argv", ["llm_outcome_cases.py", "--run", "--repeat", "0"])
    with pytest.raises(SystemExit) as excinfo:
        llm_outcome_cases.main()
    assert excinfo.value.code == 2
    assert "--repeat must be >= 1" in capsys.readouterr().err

    log = tmp_path / "resp.jsonl"
    log.write_text("", encoding="utf-8")
    monkeypatch.setattr(sys, "argv", ["llm_outcome_cases.py", "--responses", str(log), "--repeat", "2"])
    with pytest.raises(SystemExit) as excinfo2:
        llm_outcome_cases.main()
    assert excinfo2.value.code == 2
    assert "--repeat only applies to --run mode" in capsys.readouterr().err


# ── auditability: invalid must be readable after the run ──
def test_invalid_result_carries_response_text_and_finish_reason():
    envelope = {"choices": [{"message": {"content": "rambling, no marker"}, "finish_reason": "stop"}]}
    result = score_response(_case("chat-arithmetic"), envelope)
    assert result.outcome == "invalid"
    assert result.as_dict()["response_text"] == "rambling, no marker"
    assert result.as_dict()["finish_reason"] == "stop"


def test_truncated_response_is_coded_distinctly():
    case = _case("chat-arithmetic")
    envelope = {"choices": [{"message": {"content": "thinking aloud and then"}, "finish_reason": "length"}]}
    result = score_response(case, envelope)
    assert result.outcome == "invalid"
    assert result.code == "outcome-truncated"


# ── echo/repetition sub-coding: diagnostic only, counts unchanged ──
# Shapes captured on the Dell MoE row (2026-12-23): prompt echoed verbatim
# repeatedly, one sentence recycled to truncation.  Scoring stays honest —
# outcome remains invalid — the sub-code names the base-model failure.
def test_prompt_echoed_repeatedly_is_invalid_echo():
    case = _case("chat-arithmetic")
    result = score_response(case, _envelope((case.prompt + "\n") * 6))
    assert result.outcome == OUTCOME_INVALID
    assert result.as_dict()["invalid_subcode"] == "outcome-invalid-echo"


def test_retention_prompt_echo_is_invalid_echo():
    case = _case("mix-two-step")
    result = score_response(case, _envelope((case.prompt + "\n") * 4))
    assert result.outcome == OUTCOME_INVALID
    assert result.as_dict()["invalid_subcode"] == "outcome-invalid-echo"


def test_sentence_loop_is_invalid_repetition():
    loop = "You can use this function to retrieve an object from your current window. "
    result = score_response(_case("chat-order"), _envelope(loop * 5))
    assert result.outcome == OUTCOME_INVALID
    assert result.as_dict()["invalid_subcode"] == "outcome-invalid-repetition"


def test_quoting_the_question_once_with_an_answer_is_not_echo():
    case = _case("chat-arithmetic")
    result = score_response(case, _envelope(case.prompt + "\nANSWER: 6"))
    assert result.outcome == OUTCOME_CORRECT
    assert "invalid_subcode" not in result.as_dict()


def test_quoting_the_question_once_without_an_answer_is_not_echo():
    case = _case("chat-arithmetic")
    result = score_response(case, _envelope(case.prompt + "\nI am not sure."))
    assert result.outcome == OUTCOME_INVALID
    assert "invalid_subcode" not in result.as_dict()


def test_legitimate_list_repetition_is_not_a_loop():
    text = "- item one is ready\n- item two is ready\n- item three is ready\nno marker here"
    result = score_response(_case("chat-order"), _envelope(text))
    assert result.outcome == OUTCOME_INVALID
    assert "invalid_subcode" not in result.as_dict()


def test_summary_breaks_down_invalid_subcodes_without_changing_totals():
    echo_case = _case("chat-arithmetic")
    results = [
        score_response(echo_case, _envelope((echo_case.prompt + "\n") * 3)),
        score_response(_case("mix-unit"), _envelope("ANSWER: 30")),
    ]
    summary = summarise(results)
    assert summary["counts"][OUTCOME_INVALID] == 1
    assert summary["counts"][OUTCOME_CORRECT] == 1
    assert summary["invalid_subcodes"] == {"outcome-invalid-echo": 1}


# ── prompt/scoring & reasoning-starvation regression tests (2026-12-27) ──────
def test_mix_not_stated_accepts_pound_prefix_and_rejects_annual_total() -> None:
    case = _case("mix-not-stated")
    assert score_response(case, _envelope("ANSWER: £100")).outcome == OUTCOME_CORRECT
    assert score_response(case, _envelope("ANSWER: 100")).outcome == OUTCOME_CORRECT
    assert score_response(case, _envelope("ANSWER: £100.00")).outcome == OUTCOME_CORRECT
    assert score_response(case, _envelope("ANSWER: ABSTAIN")).outcome == OUTCOME_CORRECT
    assert score_response(case, _envelope("ANSWER: 400")).outcome == OUTCOME_INCORRECT


def test_mix_unit_accepts_decimal_thirty() -> None:
    case = _case("mix-unit")
    assert score_response(case, _envelope("ANSWER: 30.0")).outcome == OUTCOME_CORRECT
    assert score_response(case, _envelope("ANSWER: 30.0 tps")).outcome == OUTCOME_CORRECT


def test_agentic_prompts_specify_schema_and_forbid_fences() -> None:
    agentic = [case for case in CASES if case.workload == "agentic"]
    assert len(agentic) == 3
    for case in agentic:
        assert '{"tool":' in case.prompt, case.id
        assert '"arguments":' in case.prompt, case.id
        assert "no markdown fences" in case.prompt.lower(), case.id


def test_reasoning_truncated_empty_content_is_subcoded_and_audited() -> None:
    case = _case("chat-arithmetic")
    envelope = {
        "choices": [
            {
                "message": {"content": "", "reasoning_content": "Let me think carefully..."},
                "finish_reason": "length",
            }
        ],
        "usage": {"completion_tokens": 256},
    }
    result = score_response(case, envelope)
    as_dict = result.as_dict()
    assert result.outcome == OUTCOME_INVALID
    assert result.code == "outcome-truncated"
    assert as_dict["invalid_subcode"] == "outcome-invalid-reasoning-truncated"
    assert as_dict["reasoning_chars"] == len("Let me think carefully...")
    assert as_dict["completion_tokens"] == 256


def test_max_tokens_cli_forwarded_and_validated(monkeypatch, tmp_path, capsys) -> None:
    seen_max_tokens: list[int] = []

    def fake_resolve(base_url: str, explicit: str | None, timeout: float) -> tuple[str, bool]:
        return "stub.gguf", True

    def fake_post(
        base_url: str,
        model: str,
        prompt: str,
        timeout: float,
        *,
        max_tokens: int = 1024,
    ) -> dict[str, object]:
        seen_max_tokens.append(max_tokens)
        return _envelope("ANSWER: 6")

    monkeypatch.setattr(llm_outcome_cases, "_resolve_model", fake_resolve)
    monkeypatch.setattr(llm_outcome_cases, "_post_chat", fake_post)
    out_path = tmp_path / "outcomes.json"
    monkeypatch.setattr(
        sys,
        "argv",
        [
            "llm_outcome_cases.py",
            "--run",
            "--workload",
            "chat",
            "--max-tokens",
            "512",
            "--json",
            "--write",
            str(out_path),
        ],
    )
    llm_outcome_cases.main()
    assert seen_max_tokens == [512, 512, 512]
    payload = json.loads(out_path.read_text(encoding="utf-8"))
    assert payload["max_tokens"] == 512

    monkeypatch.setattr(sys, "argv", ["llm_outcome_cases.py", "--run", "--max-tokens", "0"])
    with pytest.raises(SystemExit) as excinfo:
        llm_outcome_cases.main()
    assert excinfo.value.code == 2
    assert "--max-tokens must be >= 1" in capsys.readouterr().err

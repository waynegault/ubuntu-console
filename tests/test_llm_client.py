"""Tests for tools/llm_client — the shared transport every lane tool now uses.

Each case names the wrong outcome it catches.  The client's job is to make one
malformed response produce one typed error, and to keep a prompt out of an error
line, so the assertions are about those two things rather than about bytes on the
wire.
"""

from __future__ import annotations

import io
import json
import urllib.error
from email.message import Message
from unittest import mock

import pytest

from _test_harness import SilentHTTPHandler, ephemeral_http_server
from tools import llm_client


class _FakeResponse(io.BytesIO):
    """A urlopen() result: iterable by line for SSE, readable for a body."""

    def __enter__(self):
        return self

    def __exit__(self, *_exc):
        return False


def _sse(*events: str) -> _FakeResponse:
    return _FakeResponse("".join(f"data: {event}\n\n" for event in events).encode())


def test_usage_rejects_a_boolean_token_count():
    """Catches `True` being counted as one token, which yields a throughput figure from nothing."""
    with pytest.raises(llm_client.LLMClientError, match="prompt_tokens"):
        llm_client.extract_usage({"usage": {"prompt_tokens": True, "completion_tokens": 5}})


def test_usage_rejects_a_missing_count():
    """Catches a partial usage record being read as zero completion tokens."""
    with pytest.raises(llm_client.LLMClientError, match="completion_tokens"):
        llm_client.extract_usage({"usage": {"prompt_tokens": 3}})


def test_an_error_event_is_a_server_error_and_does_not_echo_the_prompt():
    """Catches a server failure reported as a transport failure, and a prompt leaking into the message."""
    prompt = "SECRET-PROMPT-TEXT"
    response = _sse(json.dumps({"error": {"message": prompt}}))
    with mock.patch.object(llm_client, "_open", return_value=response):
        with pytest.raises(llm_client.LLMServerError) as exc_info:
            list(llm_client.stream_url("http://127.0.0.1:1/v1/chat/completions", {"messages": []}, timeout=1))
    assert prompt not in str(exc_info.value)


def test_a_malformed_sse_event_is_not_silently_skipped():
    """Catches a broken stream being read as an empty-but-successful reply."""
    response = _sse("{not json")
    with mock.patch.object(llm_client, "_open", return_value=response):
        with pytest.raises(llm_client.LLMClientError, match="malformed SSE"):
            list(llm_client.stream_url("http://127.0.0.1:1/v1/chat/completions", {}, timeout=1))


def test_the_stream_ends_on_done_and_carries_usage():
    """Catches [DONE] being ignored, and a usage-only final event being dropped."""
    response = _sse(
        json.dumps({"choices": [{"delta": {"content": "hi"}}]}),
        json.dumps({"choices": [], "usage": {"prompt_tokens": 2, "completion_tokens": 1}}),
        "[DONE]",
        json.dumps({"choices": [{"delta": {"content": "after-done"}}]}),
    )
    with mock.patch.object(llm_client, "_open", return_value=response):
        chunks = list(llm_client.stream_url("http://127.0.0.1:1/v1/chat/completions", {}, timeout=1))
    assert [chunk.content for chunk in chunks] == ["hi", "", ""]
    assert chunks[-1].done is True
    assert chunks[1].usage == {"prompt_tokens": 2, "completion_tokens": 1}
    assert all("after-done" != chunk.content for chunk in chunks)


def test_get_models_refuses_an_empty_list():
    """Catches a model-less endpoint being read as "use whatever", which files a score under no name."""
    response = _FakeResponse(b'{"data": []}')
    with mock.patch.object(llm_client, "_open", return_value=response):
        with pytest.raises(llm_client.LLMClientError, match="listed no models"):
            llm_client.get_models("http://127.0.0.1:1/v1", timeout=1)


def test_an_http_error_carries_its_status():
    """Catches a 404 being reported as a connection failure, which sends the reader to the wrong fault.

    A real loopback server, not a patched urlopen: the mapping under test lives in
    the code that calls urlopen, so replacing urlopen would test the double.
    """

    class _NotFound(SilentHTTPHandler):
        def do_GET(self):
            self.send_response(404)
            self.end_headers()

    with ephemeral_http_server(_NotFound) as (_server, base_url):
        with pytest.raises(llm_client.LLMClientError) as exc_info:
            llm_client.get_models(f"{base_url}/v1", timeout=5)
        assert exc_info.value.status == 404


def test_http_error_closes_response_resource():
    """Catches an HTTPError socket or temporary file leak when status is non-2xx."""
    mock_err = urllib.error.HTTPError(
        "http://127.0.0.1:1/v1/models", 500, "Internal Server Error", Message(), io.BytesIO(b"")
    )

    # patch.object replaces the bound method on THIS instance only.  Assigning
    # `mock_err.close = MagicMock(...)` also worked at run time, but it is not a
    # legal assignment to a method and mypy refuses it.
    with mock.patch.object(mock_err, "close", wraps=mock_err.close) as close_spy:
        with mock.patch("urllib.request.urlopen", side_effect=mock_err):
            with pytest.raises(llm_client.LLMClientError):
                llm_client.get_url("http://127.0.0.1:1/v1/models", timeout=1)
    close_spy.assert_called_once()


def test_post_chat_validates_request_payload_via_pydantic():
    """Catches malformed chat request payloads (invalid role or temperature out of range) before HTTP send."""
    with pytest.raises(llm_client.LLMClientError, match="invalid chat request payload"):
        llm_client.post_chat(
            "http://127.0.0.1:1/v1",
            {"model": "m", "messages": [{"role": "invalid_role", "content": "hi"}]},
            timeout=1.0,
        )
    with pytest.raises(llm_client.LLMClientError, match="invalid chat request payload"):
        llm_client.post_chat(
            "http://127.0.0.1:1/v1",
            {"model": "m", "messages": [{"role": "user", "content": "hi"}], "temperature": 5.0},
            timeout=1.0,
        )


def test_extract_text_validates_response_via_pydantic():
    """Catches malformed chat responses (invalid role in choice message) at extraction boundary."""
    assert (
        llm_client.extract_text({"choices": [{"index": 0, "message": {"role": "assistant", "content": "ok"}}]}) == "ok"
    )
    with pytest.raises(llm_client.LLMClientError, match="invalid chat response"):
        llm_client.extract_text({"choices": [{"index": 0, "message": {"role": "unknown_role", "content": "ok"}}]})


def test_stream_chat_targets_the_completions_endpoint_and_forwards_the_timeout(monkeypatch) -> None:
    """Detects: stream_chat bypassing stream_url, or losing the mandatory timeout."""
    calls: dict[str, object] = {}

    def fake_stream(url, payload, *, timeout, api_key=None):
        calls.update(url=url, payload=payload, timeout=timeout, api_key=api_key)
        return iter(())

    monkeypatch.setattr(llm_client, "stream_url", fake_stream)
    assert list(llm_client.stream_chat("http://example.invalid/v1", {"messages": []}, timeout=7, api_key="k")) == []
    assert calls["url"] == "http://example.invalid/v1/chat/completions"
    assert calls["timeout"] == 7
    assert calls["api_key"] == "k"

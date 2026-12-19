"""The NAS CPAP fetcher's two live-OAuth helpers, driven against canned responses.

The script's name contains hyphens, so `import nas_cpap_unified` cannot work; it is
loaded by path.  kGraph therefore cannot record an import edge for this test (a known
limitation of a hyphenated entry point), but the two flows are proved here.
"""

from __future__ import annotations

import importlib.util
import json
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "nas" / "butler" / "scripts" / "nas-cpap-unified.py"


def _module():
    spec = importlib.util.spec_from_file_location("nas_cpap_unified_under_test", SCRIPT)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class _Response:
    def __init__(self, payload: dict) -> None:
        self._payload = json.dumps(payload).encode()

    def read(self) -> bytes:
        return self._payload

    def __enter__(self) -> "_Response":
        return self

    def __exit__(self, *exc: object) -> None:
        return None


class _Redirect:
    def __init__(self, location: str) -> None:
        self.status = 302
        self.headers = {"Location": location}

    def __enter__(self) -> "_Redirect":
        return self

    def __exit__(self, *exc: object) -> None:
        return None


def test_get_fresh_otp_polls_the_mailbox_and_deletes_the_message(monkeypatch) -> None:
    """Detects: an OTP read from a non-ResMed sender, or the email left undeleted."""
    module = _module()
    sleeps: list[int] = []
    deleted: list[str] = []
    monkeypatch.setattr(
        module.urllib.request,
        "urlopen",
        lambda req, timeout: _Response({"status": "MFA_REQUIRED"}),
    )
    monkeypatch.setattr(module.time, "sleep", lambda seconds: sleeps.append(seconds))
    monkeypatch.setattr(module, "extract_otp", lambda text: "123456" if "resmed" in text.lower() else "")
    monkeypatch.setattr(
        module,
        "_graph_get",
        lambda url: {
            "value": [
                {
                    "id": "m1",
                    "subject": "ResMed verification code",
                    "bodyPreview": "use it",
                    "sender": {"emailAddress": {"address": "noreply@resmed.com"}},
                }
            ]
        },
    )

    def fake_delete(url: str) -> int:
        deleted.append(url)
        return 0

    monkeypatch.setattr(module, "_graph_delete", fake_delete)

    assert module._get_fresh_otp() == "123456"
    assert deleted == [f"{module.GRAPH_API}/me/messages/m1"]
    assert sleeps, "the poll must wait between mailbox reads"


def test_get_bearer_token_follows_authn_verify_authorize_and_token(monkeypatch) -> None:
    """Detects: a broken OAuth chain, or a redirect location whose code is dropped."""
    module = _module()
    responses: dict[str, dict[str, object]] = {
        module.EU_OKTA_AUTHN_URL: {
            "stateToken": "state",
            "_embedded": {
                "factors": [
                    {
                        "factorType": "email",
                        "_links": {"verify": {"href": "https://verify.example"}},
                    }
                ]
            },
        },
        "https://verify.example": {"sessionToken": "session"},
        module.EU_OKTA_TOKEN_URL: {"access_token": "tok"},
    }

    def fake_urlopen(req, timeout):
        url = req.full_url if hasattr(req, "full_url") else str(req)
        if url in responses:
            return _Response(responses[url])
        raise AssertionError(f"unexpected url {url}")

    class _Opener:
        def open(self, req, timeout):
            return _Redirect("https://myair.example/callback?code=abc")

    monkeypatch.setattr(module.urllib.request, "urlopen", fake_urlopen)
    monkeypatch.setattr(module.urllib.request, "build_opener", lambda *handlers: _Opener())

    assert module._get_bearer_token("123456") == "tok"

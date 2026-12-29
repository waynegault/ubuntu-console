"""Image-creator classification + image autotune lane falsifiers.

v250: the certified sweep must surface in list/info, `model use`
on a comfyui row must reach ComfyUI (never llama), and embedding/
unsupported files in the store must be named, not invisible.

Real fixture: registry row 4 as scanned 2026-12-26 (arch qwen_image),
which llama autotune failed with 'tensor name too long' + strike 1.
"""

import importlib.util
import json
import os
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("image_autotune", ROOT / "bin" / "image-autotune.py")
# spec_from_file_location returns ModuleSpec | None and its loader is optional, so the
# narrowing is stated rather than suppressed: a fixture that cannot load its subject is
# a broken test, and it must say so loudly instead of failing on an AttributeError.
if spec is None or spec.loader is None:
    raise RuntimeError(f"cannot load the image-autotune module from {ROOT / 'bin' / 'image-autotune.py'}")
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


# --- v250: record surfaces + model use + non-registry notices ---

_IMAGE_ROW = (
    "4|qwen-image-2.1-turbo-Q8_0|Qwen-Image-2.1-Turbo-Quantized/qwen-image-2.1-turbo-Q8_0.gguf|"
    "7.2G|Q8_0/q8_0/q8_0|qwen_image|999|0|16384|14|1024|256|1|1024|comfyui|auto|on|0|no|no|no" + "|" * 32
)
_CHAT_ROW = (
    "1|Alpha|alpha.gguf|2.0G|Q4/q8_0/q8_0|qwen2|999|32768|16384|10|1024|256|1|256|"
    "llama_server|auto|on|40.0|yes|no|no" + "|" * 32
)
_LATEST = {
    "row": 4,
    "name": "qwen-image-2.1-turbo-Q8_0",
    "unet": "qwen-image-2.1-turbo-Q8_0.gguf",
    "stamp": "20261226-183220",
    "certified": "steps6",
    "verdict": "steps6 certified: 12.1s/image vs reference 14.6s",
    "rows": [
        {"label": "steps8", "seconds": 14.1},
        {"label": "steps8", "seconds": 15.1},
        {"label": "steps6", "seconds": 12.1},
        {"label": "steps6", "seconds": 12.0},
    ],
}


def _fixture(tmp_path, *, latest=True):
    store = tmp_path / "active"
    (store / "Qwen-Image-2.1-Turbo-Quantized").mkdir(parents=True, exist_ok=True)
    (store / "Qwen-Image-2.1-Turbo-Quantized" / "qwen-image-2.1-turbo-Q8_0.gguf").write_text("x")
    (store / "alpha.gguf").write_text("x")
    registry = tmp_path / "models.conf"
    registry.write_text("#|name|file\n" + _CHAT_ROW + "\n" + _IMAGE_ROW + "\n")
    state = tmp_path / "state"
    if latest:
        (state / "image-autotune").mkdir(parents=True, exist_ok=True)
        (state / "image-autotune" / "latest.json").write_text(json.dumps(_LATEST))
    return store, registry, state


def _bash(tmp_path, script, env=None):
    store, registry, state = _fixture(tmp_path)
    run_env = dict(os.environ)
    run_env.pop("TAC_PYTHON", None)
    # jq lives in ~/.local/bin on this box (see test_bench_eval_stage).
    _user_bin = str(Path.home() / ".local" / "bin")
    if _user_bin not in run_env.get("PATH", "").split(os.pathsep):
        run_env["PATH"] = _user_bin + os.pathsep + run_env.get("PATH", "")
    if env:
        run_env.update(env)
    full = (
        f'source "{ROOT}/scripts/11e-llm-model.sh" >/dev/null 2>&1\n'
        '__tac_info() { printf "%s=%s\n" "$1" "$2"; }\n'
        "__llm_registry_sync_state() { return 0; }\n"
        '__llm_default_file() { printf ""; }\n'
        '__llm_quant_rating() { printf "unknown"; }\n'
        '__llm_json_escape() { printf "%s" "$1"; }\n'
        f'LLM_REGISTRY="{registry}"\nLLAMA_MODEL_DIR="{store}"\n'
        f'LLM_STATE_DIR="{state}"\nLLAMA_DRIVE_ROOT="{tmp_path}"\n'
        "LLAMA_DRIVE_SIZE=1099511627776\n"
        'C_Dim=""; C_Reset=""; C_Success=""; C_Highlight=""; C_Error=""; C_Warning=""; C_Text=""\n'
        'BOX_SL="-"\n' + script
    )
    return subprocess.run(["bash", "-c", full], capture_output=True, text=True, timeout=60, env=run_env)


def test_mean_seconds_and_state_dir(monkeypatch, tmp_path):
    rows = [{"label": "steps6", "seconds": 12.1}, {"label": "steps6", "seconds": 12.0}]
    assert lane.mean_seconds(rows, "steps6") == 12.1
    assert lane.mean_seconds(rows, "steps8") is None
    monkeypatch.setenv("LLM_STATE_DIR", str(tmp_path / "state"))
    assert lane.state_image_dir() == tmp_path / "state" / "image-autotune"


def test_list_shows_certified_image_sweep(tmp_path):
    res = _bash(tmp_path, "__model_list\n__model_list --json\n__model_list --plain\n")
    assert res.returncode == 0, res.stderr
    assert "12.1s/img" in res.stdout
    assert "image steps6" in res.stdout
    assert "comfyui" in res.stdout
    # TUNED=yes on the image row (human line carries name + yes).
    image_line = next(ln for ln in res.stdout.splitlines() if "qwen-image" in ln and "s/img" in ln)
    assert " yes " in image_line or image_line.rstrip().endswith("yes") or "yes" in image_line
    assert '"engine":"comfyui"' in res.stdout
    assert '"image_autotune":{"certified":"steps6","s_per_image":12.1' in res.stdout
    assert "|comfyui" in res.stdout


def test_info_shows_image_autotune_record(tmp_path):
    script = '__llm_registry_entry_by_num() { printf "%s\n" "' + _IMAGE_ROW + '"; }\n__model_info 4\n'
    res = _bash(tmp_path, script)
    assert res.returncode == 0, res.stderr
    assert "engine=comfyui" in res.stdout
    assert "autotuned=yes (image lane: steps6 certified, 12.1s/image)" in res.stdout
    assert "image_autotune=steps6 certified: 12.1s/image" in res.stdout
    assert "tps=12.1s/image (image lane; not tok/s)" in res.stdout


def test_model_use_image_row_checks_comfyui_never_llama(tmp_path):
    script = (
        "curl() { return 0; }\n"
        "__model_use_launch_server() { echo SHOULD_NOT_LAUNCH_LLAMA; return 1; }\n"
        '__llm_registry_entry_by_num() { printf "%s\n" "' + _IMAGE_ROW + '"; }\n'
        "__test_port() { return 1; }\n"
        "__model_idle_release_stop() { return 0; }\n"
        'LLM_PORT=18081\nLLM_REGISTRY_HEADER="#|name|file"\n'
        "__model_use 4; echo RC=$?\n"
    )
    res = _bash(tmp_path, script)
    assert "SHOULD_NOT_LAUNCH_LLAMA" not in res.stdout, res.stdout
    assert "ComfyUI already answering at http://127.0.0.1:8188" in res.stdout
    assert "certified steps6 at 12.1s/image" in res.stdout
    assert "active/default unchanged" in res.stdout
    assert "RC=0" in res.stdout


def test_model_use_image_row_refuses_when_comfyui_down_and_autostart_off(tmp_path):
    script = (
        "curl() { return 1; }\n"
        '__llm_registry_entry_by_num() { printf "%s\n" "' + _IMAGE_ROW + '"; }\n'
        "__test_port() { return 1; }\n"
        "__model_idle_release_stop() { return 0; }\n"
        'LLM_PORT=18081\nLLM_REGISTRY_HEADER="#|name|file"\n'
        "COMFYUI_AUTOSTART=0 __model_use 4; echo RC=$?\n"
    )
    res = _bash(tmp_path, script)
    assert "ComfyUI not answering at http://127.0.0.1:8188" in res.stdout
    assert "main.py --listen 127.0.0.1 --port 8188" in res.stdout
    assert "RC=1" in res.stdout


def test_model_use_image_row_starts_local_comfyui(tmp_path):
    comfy = tmp_path / "ComfyUI"
    (comfy / ".venv" / "bin").mkdir(parents=True)
    (comfy / "main.py").write_text("# stub\n")
    marker = tmp_path / "comfy-started"
    stub = comfy / ".venv" / "bin" / "python"
    stub.write_text(f'#!/bin/sh\ntouch "{marker}"\n')
    stub.chmod(0o755)
    script = (
        f'curl() {{ [[ -f "{marker}" ]]; }}\n'
        '__llm_registry_entry_by_num() { printf "%s\n" "' + _IMAGE_ROW + '"; }\n'
        "__test_port() { return 1; }\n"
        "__model_idle_release_stop() { return 0; }\n"
        'LLM_PORT=18081\nLLM_REGISTRY_HEADER="#|name|file"\n'
        f'COMFYUI_DIR="{comfy}" COMFYUI_START_TIMEOUT_S=10 __model_use 4; echo RC=$?\n'
    )
    res = _bash(tmp_path, script)
    assert marker.exists(), res.stdout + res.stderr
    assert "ready in ComfyUI at http://127.0.0.1:8188" in res.stdout
    assert "RC=0" in res.stdout


def test_model_default_refuses_image_row(tmp_path):
    script = (
        '__llm_registry_entry_by_num() { printf "%s\n" "' + _IMAGE_ROW + '"; }\n'
        f'LLM_DEFAULT_FILE="{tmp_path}/default.conf"\n'
        "__model_default 4; echo RC=$?\n"
    )
    res = _bash(tmp_path, script)
    assert "cannot be the default chat model" in res.stdout
    assert "RC=1" in res.stdout
    assert not (tmp_path / "default.conf").exists()


def test_nonregistry_notices_name_embedding_and_neutrino(tmp_path):
    store, registry, state = _fixture(tmp_path)
    harrier = store / "harrier-oss-v1-0.6b" / "Q8_0"
    harrier.mkdir(parents=True)
    emb = harrier / "harrier-oss-v1-0.6b-Q8_0.gguf"
    with open(emb, "wb") as fh:
        fh.write(b"pooling_type")
        fh.truncate(301_000_000)
    neutrino = store / "Neutrino-2"
    neutrino.mkdir()
    (neutrino / "neutrino-2-server.weights").write_text("proprietary")
    res = _bash(tmp_path, "__model_nonregistry_notices\n__model_list\n")
    assert res.returncode == 0, res.stderr
    assert "embedding: harrier-oss-v1-0.6b/Q8_0/harrier-oss-v1-0.6b-Q8_0.gguf" in res.stdout
    assert "unsupported: Neutrino-2/neutrino-2-server.weights" in res.stdout
    assert "FERMION_ENABLE=1" in res.stdout
    assert "Not in registry (no row, by design):" in res.stdout
    # Row count unchanged: notices add no registry rows.
    assert len(registry.read_text().splitlines()) == 3


def test_scan_dry_run_names_embedding_and_unsupported(tmp_path):
    store = tmp_path / "active"
    store.mkdir()
    with open(store / "alpha.gguf", "wb") as fh:
        fh.truncate(400_000_000)
    harrier = store / "harrier-oss-v1-0.6b" / "Q8_0"
    harrier.mkdir(parents=True)
    with open(harrier / "harrier-oss-v1-0.6b-Q8_0.gguf", "wb") as fh:
        fh.write(b"pooling_type")
        fh.truncate(400_000_000)
    neutrino = store / "Neutrino-2"
    neutrino.mkdir()
    (neutrino / "neutrino-2-server.weights").write_text("proprietary")
    registry = tmp_path / "models.conf"
    script = (
        f'export HOME="{tmp_path}/home"\nmkdir -p "$HOME"\n'
        f'source "{ROOT}/scripts/01-constants.sh" >/dev/null 2>&1\n'
        f'source "{ROOT}/scripts/11a-llm-registry.sh" >/dev/null 2>&1\n'
        f'source "{ROOT}/scripts/03-design-tokens.sh" >/dev/null 2>&1\n'
        f'source "{ROOT}/scripts/05-ui-engine.sh" >/dev/null 2>&1\n'
        f'source "{ROOT}/scripts/_startup-env.sh" >/dev/null 2>&1\n'
        f'source "{ROOT}/scripts/prompt-sets.sh" >/dev/null 2>&1\n'
        f'source "{ROOT}/scripts/11c-llm-server.sh" >/dev/null 2>&1\n'
        f'source "{ROOT}/scripts/11d-llm-gpu.sh" >/dev/null 2>&1\n'
        f'source "{ROOT}/scripts/11e-llm-model.sh" >/dev/null 2>&1\n'
        f'LLM_REGISTRY="{registry}"\nLLAMA_MODEL_DIR="{store}"\n'
        f'LLAMA_DRIVE_ROOT="{tmp_path}"\nLLM_STATE_DIR="{tmp_path}/state"\n'
        f'TAC_STATE_DIR="{tmp_path}/tac"\nACTIVE_LLM_FILE="{tmp_path}/active_llm"\n'
        f'LLM_DEFAULT_FILE="{tmp_path}/default.conf"\nQUANT_GUIDE="{tmp_path}/no-guide"\n'
        "__LLAMA_DRIVE_MOUNTED=1\nLLM_SCAN_WRITE_GUARD_SEC=0\nFERMION_ENABLE=0\n"
        "__gguf_metadata() { printf 'Alpha|qwen2|40|8192|8\\n'; }\n"
        "__llm_server_running() { return 1; }\n__test_port() { return 1; }\n"
        'printf "%s\\n" "$LLM_REGISTRY_HEADER" > "$LLM_REGISTRY"\n'
        "__model_scan --dry-run; echo RC=$?\n"
    )
    env = dict(os.environ)
    env.pop("TAC_PYTHON", None)
    _user_bin = str(Path.home() / ".local" / "bin")
    if _user_bin not in env.get("PATH", "").split(os.pathsep):
        env["PATH"] = _user_bin + os.pathsep + env.get("PATH", "")
    res = subprocess.run(["bash", "-c", script], capture_output=True, text=True, timeout=60, env=env)
    assert "RC=0" in res.stdout, res.stdout + res.stderr
    assert "harrier-oss-v1-0.6b" in res.stdout and "not a chat row" in res.stdout
    assert "Neutrino-2/neutrino-2-server.weights" in res.stdout
    assert "FERMION_ENABLE=1" in res.stdout
    # Dry-run wrote nothing: header only, no embedding/neutrino rows.
    assert len(registry.read_text().splitlines()) == 1


def test_image_record_legacy_home_fallback(tmp_path):
    """The 2026-12-26 sweep landed in ~/.llm (lane ignored the state
    dir); readers fall back there until a sweep writes canonical."""
    legacy_home = tmp_path / "legacy-home"
    (legacy_home / ".llm" / "image-autotune").mkdir(parents=True)
    (legacy_home / ".llm" / "image-autotune" / "latest.json").write_text(json.dumps(_LATEST))
    empty_state = tmp_path / "empty-state"
    empty_state.mkdir()
    script = (
        f'HOME="{legacy_home}"\nLLM_STATE_DIR="{empty_state}"\n'
        "__model_image_autotune_summary qwen-image-2.1-turbo-Q8_0 "
        "Qwen-Image-2.1-Turbo-Quantized/qwen-image-2.1-turbo-Q8_0.gguf\n"
    )
    res = _bash(tmp_path, script)
    assert res.returncode == 0, res.stderr
    assert "steps6" in res.stdout and "12.1" in res.stdout

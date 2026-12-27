#!/usr/bin/env python3
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 2
#   v2 (2026-12-27): the record is readable where the console
#     looks for it. Reports land under $LLM_STATE_DIR/image-
#     autotune (was always ~/.llm, so a relocated state dir
#     hid the certified result from list/info/report), latest.
#     json always refreshes there even with a custom --out-dir,
#     and the report carries certified/reference s-per-image
#     summary fields so readers need not re-derive the mean.
#   v1 (2026-12-26): image autotune lane. A diffusion GGUF (Qwen-Image)
#     registered as a llama row failed autotune with "tensor name too
#     long" and earned a strike for being an image model. This lane
#     sweeps it where it actually runs — ComfyUI's API — over steps,
#     sampler, cache and resolution on fixed prompts/seeds, reporting
#     s/image and similarity to the 8-step reference. A config is
#     certified only when it is >10% faster AND quality-equivalent
#     (PSNR + edge-energy bounds on every prompt); otherwise the
#     reference stays the certified default. No CLIP/vision judge is
#     claimed: metrics + a contact sheet for Wayne's eyes.
"""Sweep an image-creator row through ComfyUI; certify only faster+equivalent."""

import argparse
import json
import math
import os
import sys
import time
import urllib.request
import uuid
from pathlib import Path

REF_SIGMAS = [1.0, 0.978453, 0.95418, 0.926626, 0.89508, 0.845148, 0.704534, 0.414568, 0.0]
PROMPTS = [
    (
        "stag",
        42,
        "A photorealistic Scottish Highland landscape at golden "
        "hour, a red deer stag beside a still loch, purple heather in the "
        "foreground, soft mist over distant mountains, natural light",
    ),
    (
        "harbour",
        43,
        "A photorealistic Scottish fishing harbour at dawn, "
        "colourful boats reflected in calm water, stone cottages, gulls, "
        "soft pink sky, highly detailed",
    ),
]
IMAGE_HINTS = (
    "qwen-image",
    "stable-diffusion",
    "sdxl",
    "flux",
    "text-to-image",
    "image-gen",
    "z-image",
    "hunyuan-image",
)
IMAGE_ARCHS = {"qwen_image", "qwen-image", "flux", "sdxl", "stable-diffusion", "sd3", "z_image"}


def is_image_creator(name, file, arch):
    if (arch or "").lower() in IMAGE_ARCHS:
        return True
    hay = f"{name} {file}".lower()
    return any(h in hay for h in IMAGE_HINTS)


def sigmas_for(steps):
    """Resample the reference Turbo schedule to `steps` intervals."""
    if steps == len(REF_SIGMAS) - 1:
        return list(REF_SIGMAS)
    out = []
    for i in range(steps + 1):
        pos = i * (len(REF_SIGMAS) - 1) / steps
        lo, hi = int(math.floor(pos)), min(int(math.ceil(pos)), len(REF_SIGMAS) - 1)
        frac = pos - lo
        out.append(REF_SIGMAS[lo] * (1 - frac) + REF_SIGMAS[hi] * frac)
    out[0], out[-1] = 1.0, 0.0
    return out


def configs():
    base = dict(steps=8, sampler="euler", cache=True, res=1024)
    rows = [dict(base, steps=s, label=f"steps{s}") for s in (4, 6, 8, 12)]
    rows.append(dict(base, sampler="euler_ancestral", label="euler_ancestral"))
    rows.append(dict(base, cache=False, label="no-cache"))
    rows.append(dict(base, res=768, label="res768"))
    rows.append(dict(base, res=1280, label="res1280"))
    return rows


def workflow(cfg, prompt, seed, unet, clip, vae, prefix):
    model_src = ["2", 0] if cfg["cache"] else ["1", 0]
    wf = {
        "1": {"class_type": "UnetLoaderGGUF", "inputs": {"unet_name": unet}},
        "3": {"class_type": "CLIPLoader", "inputs": {"clip_name": clip, "type": "qwen_image"}},
        "4": {"class_type": "VAELoader", "inputs": {"vae_name": vae}},
        "5": {
            "class_type": "TextEncodeQwenImage21",
            "inputs": {"clip": ["3", 0], "prompt": prompt, "negative_prompt": "", "resolution": cfg["res"]},
        },
        "6": {
            "class_type": "CFGGuider",
            "inputs": {"model": model_src, "positive": ["5", 0], "negative": ["5", 1], "cfg": 1.0},
        },
        "7": {
            "class_type": "ManualSigmas",
            "inputs": {"sigmas": ", ".join(f"{s:.6g}" for s in sigmas_for(cfg["steps"]))},
        },
        "8": {"class_type": "KSamplerSelect", "inputs": {"sampler_name": cfg["sampler"]}},
        "9": {"class_type": "RandomNoise", "inputs": {"noise_seed": seed}},
        "10": {
            "class_type": "EmptyLatentImage",
            "inputs": {"width": cfg["res"], "height": cfg["res"], "batch_size": 1},
        },
        "11": {
            "class_type": "SamplerCustomAdvanced",
            "inputs": {
                "noise": ["9", 0],
                "guider": ["6", 0],
                "sampler": ["8", 0],
                "sigmas": ["7", 0],
                "latent_image": ["10", 0],
            },
        },
        "12": {"class_type": "VAEDecode", "inputs": {"samples": ["11", 0], "vae": ["4", 0]}},
        "13": {"class_type": "SaveImage", "inputs": {"images": ["12", 0], "filename_prefix": prefix}},
    }
    if cfg["cache"]:
        wf["2"] = {
            "class_type": "QwenImage21Cache",
            "inputs": {"model": ["1", 0], "device": "auto", "dtype": "default"},
        }
    return wf


def api(url, path, payload=None, timeout=30):
    req = urllib.request.Request(
        url + path, data=json.dumps(payload).encode() if payload else None, headers={"Content-Type": "application/json"}
    )
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read() or b"{}")


def run_one(url, wf, timeout=300):
    cid = str(uuid.uuid4())
    t0 = time.time()
    pid = api(url, "/api/prompt", {"prompt": wf, "client_id": cid})["prompt_id"]
    while time.time() - t0 < timeout:
        hist = api(url, f"/api/history/{pid}")
        if pid in hist:
            outs = hist[pid].get("outputs", {})
            for node in outs.values():
                for img in node.get("images", []):
                    return time.time() - t0, img
            raise RuntimeError(f"completed with no image: {hist[pid]}")
        time.sleep(1)
    raise TimeoutError(f"no image within {timeout}s")


def metrics(path):
    """File metrics only — no vision judge is claimed."""
    from PIL import Image

    im = Image.open(path).convert("RGB")
    gray = im.convert("L").resize((128, 128))
    px = list(gray.getdata())
    mean = sum(px) / len(px)
    var = sum((p - mean) ** 2 for p in px) / len(px)
    edge = 0.0
    for y in range(128):
        for x in range(127):
            edge += abs(px[y * 128 + x + 1] - px[y * 128 + x])
    return dict(
        bytes=Path(path).stat().st_size,
        size=im.size,
        mean=round(mean, 1),
        std=round(math.sqrt(var), 1),
        edge=round(edge / (128 * 127), 2),
        thumb=list(im.convert("L").resize((64, 64)).getdata()),
    )


def psnr(a, b):
    mse = sum((x - y) ** 2 for x, y in zip(a, b)) / len(a)
    return 99.0 if mse == 0 else round(10 * math.log10(255**2 / mse), 1)


def mean_seconds(rows, label):
    """Mean s/image for one config label, or None when unrun."""
    secs = [r["seconds"] for r in rows if r["label"] == label]
    return round(sum(secs) / len(secs), 1) if secs else None


def state_image_dir():
    """Where sweeps record: $LLM_STATE_DIR/image-autotune."""
    return Path(os.environ.get("LLM_STATE_DIR", Path.home() / ".llm")) / "image-autotune"


def verdict(rows):
    """Certify fastest config >10% faster than ref, equivalent on all
    prompts (PSNR>=20, edge ratio 0.8-1.25, same resolution)."""
    ref = [r for r in rows if r["label"] == "steps8"]
    if not ref:
        return None, "no reference run"
    ref_s = sum(r["seconds"] for r in ref) / len(ref)
    best = None
    for label in sorted({r["label"] for r in rows}):
        grp = [r for r in rows if r["label"] == label]
        if label == "steps8" or grp[0]["res"] != 1024:
            continue
        mean_s = sum(r["seconds"] for r in grp) / len(grp)
        ok = all(r["psnr"] >= 20 and 0.8 <= r["edge_ratio"] <= 1.25 for r in grp)
        if ok and mean_s < 0.9 * ref_s and (best is None or mean_s < best[1]):
            best = (label, mean_s)
    if best:
        return best[0], (
            f"{best[0]} certified: {best[1]:.1f}s/image vs "
            f"reference {ref_s:.1f}s, quality-equivalent "
            f"within bounds on every prompt"
        )
    return "steps8", (
        f"steps8 reference stays certified default "
        f"({ref_s:.1f}s/image); no candidate was both "
        f">10% faster and quality-equivalent"
    )


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--row", type=int, required=True)
    ap.add_argument(
        "--registry", default=os.environ.get("LLM_REGISTRY", str(Path.home() / "models/active/models.conf"))
    )
    ap.add_argument("--comfy-url", default=os.environ.get("COMFYUI_URL", "http://127.0.0.1:8188"))
    ap.add_argument("--comfy-dir", default=str(Path.home() / "github-wsl/ComfyUI"))
    ap.add_argument("--out-dir", default="")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args(argv)

    row = None
    for line in Path(args.registry).read_text().splitlines():
        f = line.split("|")
        if f and f[0] == str(args.row):
            row = f
            break
    if row is None:
        print(f"image-autotune: row {args.row} not in registry", file=sys.stderr)
        return 2
    name, file, arch = row[1], row[2], row[5]
    if not is_image_creator(name, file, arch):
        print(
            f"image-autotune: row {args.row} ({name}) is not an image creator — use the llama autotune lane",
            file=sys.stderr,
        )
        return 2
    unet = Path(file).name
    comfy = Path(args.comfy_dir)

    def find(sub, pats):
        d = comfy / "models" / sub
        for p in pats:
            hits = sorted(d.glob(p)) if d.is_dir() else []
            if hits:
                return hits[0].name
        return None

    clip = find("text_encoders", ["*qwen*vl*.safetensors", "*.safetensors"])
    vae = find("vae", ["*qwen*image*vae*.safetensors", "*.safetensors"])
    plan = configs()
    print(f"image autotune row {args.row}: {name} ({unet})")
    print(f"  prompts={len(PROMPTS)} configs={len(plan)} images={len(PROMPTS) * len(plan)} reference=steps8/1024/euler")
    for c in plan:
        print(f"  {c['label']:<16} steps={c['steps']} sampler={c['sampler']} cache={c['cache']} res={c['res']}")
    if args.dry_run:
        print("  dry-run: nothing sent to ComfyUI, no ledger spent")
        return 0
    if not clip or not vae:
        print(f"image-autotune: text encoder or VAE not found under {comfy}/models", file=sys.stderr)
        return 1
    try:
        api(args.comfy_url, "/api/system_stats", timeout=5)
    except Exception as e:
        print(
            f"image-autotune: ComfyUI not answering at "
            f"{args.comfy_url} ({e}); start it: cd {comfy} && "
            f".venv/bin/python main.py --listen 127.0.0.1 --port 8188",
            file=sys.stderr,
        )
        return 1

    stamp = time.strftime("%Y%m%d-%H%M%S")
    out = Path(args.out_dir) if args.out_dir else (state_image_dir() / stamp)
    out.mkdir(parents=True, exist_ok=True)
    rows, refs = [], {}
    # ComfyUI node-cache: an identical prompt/seed returns in ~1s and
    # would fake the reference timing. One nonce per sweep, same for
    # every config, keeps seeds comparable and uncached.
    nonce = int(time.time()) % 100000
    # Reference first so similarity is always against a warm steps8.
    ordered = sorted(plan, key=lambda c: c["label"] != "steps8")
    for cfg in ordered:
        for pname, seed, prompt in PROMPTS:
            prefix = f"image-autotune/{stamp}-{cfg['label']}-{pname}"
            secs, img = run_one(args.comfy_url, workflow(cfg, prompt, seed + nonce, unet, clip, vae, prefix))
            src = comfy / "output" / img.get("subfolder", "") / img["filename"]
            m = metrics(src)
            r = dict(
                label=cfg["label"],
                prompt=pname,
                seed=seed + nonce,
                steps=cfg["steps"],
                sampler=cfg["sampler"],
                cache=cfg["cache"],
                res=cfg["res"],
                seconds=round(secs, 1),
                file=str(src),
                **{k: v for k, v in m.items() if k != "thumb"},
            )
            if cfg["label"] == "steps8":
                refs[pname] = m
                r["psnr"], r["edge_ratio"] = 99.0, 1.0
            else:
                r["psnr"] = psnr(m["thumb"], refs[pname]["thumb"])
                r["edge_ratio"] = round(m["edge"] / refs[pname]["edge"], 2) if refs[pname]["edge"] else 0
            rows.append(r)
            print(
                f"  {cfg['label']:<16} {pname:<8} {secs:6.1f}s psnr={r['psnr']} edge_ratio={r['edge_ratio']}",
                flush=True,
            )
    certified, why = verdict(rows)
    # Contact sheet for Wayne's eyes (metrics are not a vision judge).
    try:
        from PIL import Image, ImageDraw

        labels = [c["label"] for c in plan]
        sheet = Image.new("RGB", (256 * len(labels), 256 * len(PROMPTS) + 20), "white")
        d = ImageDraw.Draw(sheet)
        for j, (pname, _, _) in enumerate(PROMPTS):
            for i, label in enumerate(labels):
                r = next(x for x in rows if x["label"] == label and x["prompt"] == pname)
                im = Image.open(r["file"]).convert("RGB").resize((256, 256))
                sheet.paste(im, (256 * i, 256 * j))
                d.text((256 * i + 4, 256 * j + 4), f"{label} {r['seconds']}s", fill="yellow")
        sheet.save(out / "contact-sheet.png")
    except Exception as e:
        print(f"  contact sheet skipped: {e}")
    report = dict(
        row=args.row,
        name=name,
        unet=unet,
        stamp=stamp,
        certified=certified,
        certified_s_per_image=mean_seconds(rows, certified) if certified else None,
        reference_s_per_image=mean_seconds(rows, "steps8"),
        verdict=why,
        rows=rows,
    )
    (out / "report.json").write_text(json.dumps(report, indent=1))
    # latest.json is the console's record (list/info/report read it):
    # always refresh it in the state dir, even for a custom --out-dir.
    latest_dir = state_image_dir()
    latest_dir.mkdir(parents=True, exist_ok=True)
    latest = latest_dir / "latest.json"
    latest.write_text(json.dumps(report, indent=1))
    print(f"\n{'config':<16} {'s/image':>8} {'psnr':>6} {'edge':>6}")
    for label in [c["label"] for c in plan]:
        grp = [r for r in rows if r["label"] == label]
        print(
            f"{label:<16} "
            f"{sum(r['seconds'] for r in grp) / len(grp):8.1f} "
            f"{min(r['psnr'] for r in grp):6} "
            f"{min(r['edge_ratio'] for r in grp):6}"
        )
    print(f"\n{why}\nreport: {out}/report.json\ncontact sheet: {out}/contact-sheet.png")
    return 0


if __name__ == "__main__":
    sys.exit(main())

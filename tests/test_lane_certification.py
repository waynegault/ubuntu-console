"""A serving lane may deviate from its certified row — but only where it DECLARES why.

Measured 2026-11-19: the registry certified row 6 (Qwen3-Coder-30B) at ctx 262144,
batch 512/ubatch 256, threads 6, 1 slot, and the live unit served 131072, 2048/512,
threads 10, 4 slots.  The ctx halving had a written reason, outside the repo and
therefore outside review; the batch/thread differences had none at all — they are the
unit's own author's choice, and reading the unit tells you they are *chosen*, not why.

This suite pins the mechanism that makes a deviation auditable.  The property, from
the same-day decision in AGENTS.md §3 ("no silent divergence"): a lane's systemd
parameters must equal the registry row's certified values, except where the *tracked*
unit file carries a `# lane-deviation: <field> <value> — <reason>` line naming the
field, the value it serves, and why.

What each case would catch, in one sentence:
  * `undeclared deviations` — someone edits a batch size or a thread count in the unit
    and the served lane silently stops matching what was measured;
  * `stale declarations` — the unit is changed back to the certified value and the
    deviation line stays, so the next reader is told a difference that no longer exists;
  * `reasonliness` — a declaration with no reason, which satisfies the syntax and
    records nothing, exactly the kind of gate that cannot fail;
  * `per-box numbers` — a shared unit names a certified VALUE in its reason, which only one
    box's certification can make true (certification is per box, Wayne 2026-12-02).

The registry path is read from the box profile, not hardcoded: the XPS names its own
store and this module must not fail there for the ASUS's layout.
"""

from __future__ import annotations

import os
import re
import subprocess
import sys
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parent.parent
SYSTEMD = REPO_ROOT / "systemd"

# field -> the ExecStart flag it is served by.  Only fields whose row value the lane
# must honour are listed; `ctx` is included because a lane that halves its window has
# to say so *here*, beside the flag, not in an installed drop-in.
FLAG = {
    "ctx": "--ctx-size",
    "batch": "--batch-size",
    "ubatch": "--ubatch-size",
    "threads": "--threads",
    "parallel": "--parallel",
    "gpu_layers": "--n-gpu-layers",
    # A LIVE lane states both spellings: the hand-written units pin `-ngl 999`,
    # while the launcher (scripts/11e-llm-model.sh:2675) emits `--cache-type-k`.
    "kv_k": ("--cache-type-k", "-ctk"),
    "kv_v": ("--cache-type-v", "-ctv"),
}

# `[^—]*` rather than `\S.*`: a reason is prose and often spans continuation lines
# ("…the\n#        certified 512 is…"), but it may never contain the em dash that ends it.
# `\S.*` in the first cut stopped at the first space and recorded "tuned for" as the whole
# reason, so the certified-value check matched nothing and three declarations passed
# vacuously — the failure mode this file exists to prevent.
DECLARATION = re.compile(r"^#\s*lane-deviation:\s*(\w+)\s+(\S+)\s+—\s*([^—]*)$", re.S)

REGISTRY_HEADER_FIELDS = {
    "file": 3,
    "quant_cache": 5,
    "gpu_layers": 7,
    "ctx": 9,
    "threads": 10,
    "batch": 11,
    "ubatch": 12,
    "parallel": 13,
}


def _certified(row: dict[str, str], field: str) -> str:
    """The row's certified value for a served field.

    `kv_k` / `kv_v` live in the row's quant_cache (`QUANT/type-k/type-v`); the same
    field carries a q4_0/q5_0 quant whose LAST segment is not always the cache type,
    so an absent cache segment is the launcher's q8_0 default (scripts/11e-llm-model.sh).
    """
    if field == "kv_k":
        return row["quant_cache"].split("/")[1]
    if field == "kv_v":
        parts = row["quant_cache"].split("/")
        return parts[2] if len(parts) > 2 else "q8_0"
    return row[field]


def _registry_path() -> Path:
    """The registry this box resolves, through the same profile the lanes run under."""
    res = subprocess.run(
        [
            "bash",
            "-c",
            'source "$1" >/dev/null 2>&1; tac_host_profile_apply >/dev/null 2>&1; printf "%s" "${LLM_REGISTRY:-}"',
            "_",
            str(REPO_ROOT / "scripts" / "01-constants.sh"),
        ],
        env={"PATH": os.environ["PATH"], "HOME": os.environ.get("HOME", "/")},
        capture_output=True,
        text=True,
        check=False,
        timeout=60,
    )
    return Path(res.stdout.strip()) if res.stdout.strip() else Path("")


def _row(path: Path, name: str) -> dict[str, str]:
    lines = path.read_text(encoding="utf-8").splitlines()
    for line in lines[1:]:
        cells = line.split("|")
        if len(cells) > REGISTRY_HEADER_FIELDS["parallel"] and cells[2] == name:
            return {k: cells[i - 1] for k, i in REGISTRY_HEADER_FIELDS.items()}
    raise AssertionError(f"{name} is not a row of {path}")


def _registry_rows() -> list[str]:
    """This box's registry rows, or [] when the box has no registry at all.

    Measured 2026-12-07: `/home/wayne/models/active/models.conf` did not exist and the
    store beside it held no `.gguf`, so every caller that read the file blindly raised
    FileNotFoundError instead of answering "this box certifies nothing".
    """
    registry = _registry_path()
    if not registry.is_file():
        return []
    return registry.read_text(encoding="utf-8").splitlines()[1:]


def _registry_line(
    *,
    num: int,
    file: str,
    arch: str,
    quant_cache: str = "Q4_K_M/q8_0/q8_0",
    gpu_layers: str = "24",
    ctx: str = "4096",
    threads: str = "6",
    batch: str = "512",
    ubatch: str = "256",
    parallel: str = "1",
) -> str:
    """One registry row in the column order docs/llm.md documents.

    `#|name|file|size_gb|quant_cache|arch|gpu_layers|gguf_ctx|ctx|threads|batch|ubatch|
    parallel|fit_target_mb|backend|…`, so a row runs well past the `parallel` column the
    readers bound themselves by (`len(cells) > 13`).  The fixture row is written by the
    same layout rather than by a second, looser one — a 13-cell row is REJECTED by both
    readers, which is exactly what happened when this helper first emitted one.
    """
    cells = [
        "#",
        str(num),
        file,
        "4.0G",
        quant_cache,
        arch,
        gpu_layers,
        ctx,
        ctx,
        threads,
        batch,
        ubatch,
        parallel,
        "0",  # fit_target_mb
        "cuda",  # backend
    ]
    return "|".join(cells)


def _row_for(unit: Path) -> dict[str, str] | None:
    """The row certifying *unit*'s model ON THIS BOX, or None when nothing certifies it.

    None is an ANSWER, not an error.  This box had no registry file at all on 2026-12-07,
    and `_row` raising FileNotFoundError turned "nothing is certified here" into an
    exception that is neither an undeclared deviation nor a stale declaration — it is the
    absence of the thing being compared against.  `_row` still raises for a row that
    genuinely should exist (a registry that is present but lacks the model), because that
    is a different fact and the callers want it loud.
    """
    model = _model_file(unit)
    if model == _FIXTURE_ROW["file"]:
        # The fixture lane is certified by the fixture row, not by a registry this box may
        # not have.  Without this branch the parametrised cases would need a monkeypatch,
        # which a collection-time parametrisation cannot apply.
        return dict(_FIXTURE_ROW)
    if not _has_row(_registry_rows(), model):
        return None
    return _row(_registry_path(), model)


def _has_row(rows: list[str], name: str) -> bool:
    """True when this box's registry carries a row for *name*.

    Separate from :func:`_row`, which RAISES when the row is absent: a caller asking
    "is this certified here?" needs a false, not an exception.
    """
    for line in rows:
        cells = line.split("|")
        if len(cells) > REGISTRY_HEADER_FIELDS["parallel"] and cells[2] == name:
            return True
    return False


def _served(unit: Path) -> dict[str, str]:
    """The parameters the unit's LAST (effective) ExecStart serves for FLAG's fields."""
    served: dict[str, str] = {}
    for line in unit.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        # systemd resets the list on a bare `ExecStart=`; each reset or new line below
        # replaces what an earlier ExecStart said, so only the last one is effective.
        if line == "ExecStart=":
            served = {}
            continue
        if not line.startswith("ExecStart=") or line == "ExecStart=":
            continue
        args = line[len("ExecStart=") :].split()
        current: dict[str, str] = {}
        for i, arg in enumerate(args):
            for field, flag in FLAG.items():
                flags = flag if isinstance(flag, tuple) else (flag,)
                if arg in flags and i + 1 < len(args):
                    current[field] = args[i + 1]
        served = current
    return served


def _declared(unit: Path) -> dict[str, tuple[str, str]]:
    """field -> (served value, the paragraph that follows the em dash).

    A reason is prose, so it runs to the next declaration, the next shell section or
    the end of the file — not to the end of one line.  The continuation lines are the
    unit's `#` comments, stripped so the reason reads as a sentence.
    """
    lines = unit.read_text(encoding="utf-8").splitlines()
    starts: list[tuple[int, re.Match[str]]] = []
    for i, line in enumerate(lines):
        m = DECLARATION.match(line.strip())
        if m:
            starts.append((i, m))
    out: dict[str, tuple[str, str]] = {}
    for n, (i, m) in enumerate(starts):
        end = starts[n + 1][0] if n + 1 < len(starts) else len(lines)
        body = [m.group(3)]
        # A continuation is a comment line that does not start a NEW sentence: the
        # declarations are written as wrapped clauses ("…the certified 512 is…"), while
        # the openers below begin the next paragraph — provenance, or the config argument
        # that explains why one lane is not autotunable at all.
        openers = ("lane-deviation:", "PROVENANCE", "WHY", "lxc-autotune")
        for follow in lines[i + 1 : end]:
            stripped = follow.strip()
            if stripped.startswith("[") or stripped.startswith("ExecStart="):
                break
            text = stripped[1:].strip() if stripped.startswith("#") else stripped
            if stripped.startswith("#") and not text.startswith(openers):
                body.append(text)
                continue
            break
        out[m.group(1)] = (m.group(2), " ".join(part for part in body if part))
    return out


# A FIXTURE lane and row.  Deriving the subject from THIS box's registry has failed three
# times — 2026-12-02 (one row), 2026-12-04 (no row: the store reshuffle removed the three
# GGUFs the tracked units name), 2026-12-07 (no registry file and no `.gguf` at all, only
# `archived/Qwen3.8-27B…`) — and which models a box happens to hold is not what "a lane may
# deviate only where it declares why" means.  So the rule is proved against this lane, which
# always exists, and the real lanes are certified as well on any box that has them.
_FIXTURE_UNIT_PATH = Path(__file__).resolve().parent / "fixtures" / "lane-certification" / "llama-cuda-fixture-chat.service"
_FIXTURE_UNIT = _FIXTURE_UNIT_PATH.read_text(encoding="utf-8")
_FIXTURE_ROW = {
    "file": "fixture-q4_k_m.gguf",
    "quant_cache": "Q4_K_M/q8_0/q8_0",
    "gpu_layers": "24",
    "ctx": "4096",
    "threads": "6",
    "batch": "512",
    "ubatch": "256",
    "parallel": "1",
}


def _certified_units(units: list[Path], rows: list[str]) -> list[Path]:
    """The chat/serving lanes among *units* whose model IS a row of *rows*.

    The embedding lanes are excluded by their ARCH, not by their name: `autotune-rows.sh
    --all` skips `arch ~ embedding` for the same reason (a fixed-function encoder is not
    tuned on decode throughput).  Taking `units` and `rows` as arguments is what makes the
    rule provable on a fixture — the caller decides whether they come from this box.
    """
    found: list[Path] = []
    for unit in sorted(units):
        text = unit.read_text(encoding="utf-8")
        if "models/active/" not in text or "ExecStart=" not in text:
            continue
        name = _model_file(unit)
        for line in rows:
            cells = line.split("|")
            if len(cells) > REGISTRY_HEADER_FIELDS["parallel"] and cells[2] == name:
                if "embedding" not in cells[5].lower():
                    found.append(unit)
                break
    return found


def _lane_units(rows: list[str] | None = None) -> list[Path]:
    """The tracked lanes this box certifies; `rows` defaults to this box's registry."""
    if rows is None:
        rows = _registry_rows()
    return _certified_units(list(SYSTEMD.glob("llama-cuda-*.service")), rows)


def _certification_subjects() -> list[Path]:
    """What the parametrised cases certify: this box's lanes, or the fixture lane.

    A box that certifies nothing still has to answer "is an undeclared change caught?", so
    the fixture stands in.  Its id says `fixture`, so a substituted subject can never read
    as a real certification of this box.
    """
    return _lane_units() or [_FIXTURE_UNIT_PATH]


def test_the_embedding_lanes_are_the_only_ones_excluded(tmp_path: Path) -> None:
    # The exclusion is by ARCH, so state it: an encoder is skipped and a chat lane is not.
    # WHICH lanes exist is a BOX fact — the tracked units serve rows from THIS box's
    # registry, and the XPS's registry does not hold the ASUS's 30B row (measured
    # 2026-12-02).  What must hold EVERYWHERE is the rule itself, so the live half below
    # checks this box when it has rows and the fixture half checks the rule always.
    all_lanes = {
        u.stem for u in SYSTEMD.glob("llama-cuda-*.service") if "models/active/" in u.read_text(encoding="utf-8")
    }
    assert all_lanes, "no llama-cuda-*.service unit names a model -- the exclusion check is vacuous"

    rows = _registry_rows()
    certified = {u.stem for u in _lane_units(rows=rows)}
    for name in all_lanes - certified:
        model = _model_file(SYSTEMD / f"{name}.service")
        if not _has_row(rows, model):
            continue  # no row on this box: not certified, so not evidence of an exclusion
        assert "embed" in name, f"{name} serves a registry row but was excluded"

    # The rule, on units and a registry this test owns.  A chat lane whose model is a row
    # is CERTIFIED — the arch filter did not swallow it — and an encoder row is excluded.
    # This is the half that used to be a SKIP on a box with no rows, which made the whole
    # case vacuous exactly where it mattered (measured 2026-12-07: no registry, no GGUF).
    chat = tmp_path / "llama-cuda-fixture-chat.service"
    chat.write_text(_FIXTURE_UNIT, encoding="utf-8")
    embed = tmp_path / "llama-cuda-fixture-embed.service"
    embed.write_text(_FIXTURE_UNIT.replace("fixture-q4_k_m.gguf", "fixture-embed-q8_0.gguf"), encoding="utf-8")
    fixture_rows = [
        _registry_line(num=1, file="fixture-q4_k_m.gguf", arch="chat"),
        _registry_line(num=2, file="fixture-embed-q8_0.gguf", arch="embedding", quant_cache="Q8_0/q8_0/q8_0"),
    ]
    assert [u.stem for u in _certified_units([chat, embed], fixture_rows)] == ["llama-cuda-fixture-chat"], (
        "the arch exclusion must certify the chat lane and exclude the encoder"
    )


def _model_file(unit: Path) -> str:
    m = re.search(r"-m\s+\S*/models/active/(\S+)", unit.read_text(encoding="utf-8"))
    assert m, f"{unit.name} does not name a model under models/active"
    return m.group(1)


@pytest.mark.parametrize("unit", _certification_subjects(), ids=lambda p: p.stem)
def test_undeclared_deviations(unit: Path) -> None:
    row = _row_for(unit)
    if row is None:
        # Not certified on this box: there is no certified value to deviate FROM, so this
        # case has nothing to say.  The parametrised subjects are either certified lanes or
        # the fixture, so this is reachable only when a caller names a unit by hand.
        return
    served = _served(unit)
    declared = _declared(unit)
    undeclared = {
        field: (_certified(row, field), served[field])
        for field in FLAG
        if field in served and served[field] != _certified(row, field) and field not in declared
    }
    assert not undeclared, (
        f"{unit.name} deviates from its certified row ({row['file']}) without declaring "
        f"it (certified, served): {undeclared}\n"
        "Add a `# lane-deviation: <field> <served value> — <the measurement and why>` "
        "line to the tracked unit, or serve the certified value."
    )


@pytest.mark.parametrize("unit", _certification_subjects(), ids=lambda p: p.stem)
def test_declarations_match_what_is_served(unit: Path) -> None:
    served = _served(unit)
    declared = _declared(unit)
    # SELF-CONSISTENCY FIRST, for every declaration: does the unit serve what its own line
    # says it serves?  This half needs no registry at all, so the gate keeps its teeth on a
    # box that certifies nothing — tests/unit/98-lane-certification.bats drives this
    # function directly with a mutated copy of a tracked unit and expects THIS assertion to
    # fire.  It used to run last, so a box with no registry raised FileNotFoundError from
    # the row lookup before the mutation was ever judged (measured 2026-12-07).
    for field, (value, reason) in declared.items():
        assert field in FLAG, f"{unit.name} declares an unknown field: {field}"
        assert field in served, f"{unit.name} declares {field} but does not serve it"
        assert served[field] == value, f"{unit.name} declares {field}={value} but serves {served[field]}"
        assert re.search(r"[A-Za-z]{3,}", reason), f"{unit.name} declares {field} with no reason: {reason!r}"

    row = _row_for(unit)
    if row is None:
        # Nothing here certifies this lane, so there is no certified value to call a
        # declaration stale against.  The half above already judged the unit against
        # itself; inventing a comparison would be judging the box.
        return

    for field, (value, reason) in declared.items():
        certified = _certified(row, field)
        # A DECLARATION THAT EQUALS THIS BOX'S CERTIFIED VALUE IS NOT STALE, and this
        # assertion used to say it was.  Wayne's rule of 2026-12-02 — "certifications of
        # ctx for models is unique to each box and should not be carried over between
        # boxes" — makes a shared unit's declaration load-bearing on ONE box and inert on
        # the other by construction.  Measured on this same 3B lane: `ubatch 128` differs
        # from the ASUS's certified 256, and EQUALS the XPS's certified 128.  The old
        # assertion therefore red-ed the XPS for being the box it is (run 46899669866, job
        # 143525481463 — the only red), and would red the ASUS symmetrically if the row
        # ever moved.  Re-deciding it needs the OTHER box's registry, which this test
        # cannot read, so it is REPORTED rather than failed: a stale declaration must
        # still not go silent.
        # Reported on stderr, not through warnings.warn: the suite runs under `-W error`, which
        # would turn this deliberate, non-failing report into the very failure described above.
        if value == certified:
            print(
                f"{unit.stem}: {field}={value} equals this box's certified value, so the "
                "declaration explains no difference HERE. It may still be load-bearing on "
                "the other box; nothing on this box can decide that.",
                file=sys.stderr,
            )
        # CERTIFICATION IS PER BOX (Wayne, 2026-12-02: "certifications of ctx for models is
        # unique to each box and should not be carried over between boxes").  A tracked unit
        # is installed on BOTH boxes, so a reason that names a certified VALUE is true on one
        # and false on the other by construction -- measured: the same 3B row certifies batch
        # 2048 on the ASUS and 512 on the XPS.  The per-box checks that remain are above:
        # served == declared, and declared != certified on this box.
        assert not re.search(r"\bcertified\s+\d", reason), (
            f"{unit.name}'s {field} reason names a certified VALUE ({reason!r}); certification "
            "is per box, so argue from the measurement instead of the number"
        )


def test_the_lane_set_is_not_empty() -> None:
    # A glob that matched nothing would make every case above vacuous, so a repo with no
    # lane units still fails here.
    tracked = [u for u in SYSTEMD.glob("llama-cuda-*.service") if "models/active/" in u.read_text(encoding="utf-8")]
    assert tracked, "no llama-cuda-*.service unit names a model -- the check is vacuous"

    # The parametrised cases certify THIS box's lanes when it has any, and the fixture lane
    # otherwise, so the set they receive is never empty — and saying which is the point of
    # this case.  It used to SKIP when the box certified nothing, which is a hole where a
    # guarantee is wanted (measured 2026-12-07: no registry file and no `.gguf` beside it).
    subjects = _certification_subjects()
    assert subjects, "the parametrised cases were handed an empty set -- nothing would be certified"
    if _lane_units():
        assert _FIXTURE_UNIT_PATH not in subjects, "a box with real lanes must not certify the fixture"
    else:
        assert subjects == [_FIXTURE_UNIT_PATH], (
            "with no certified lane the subject must be the fixture, and only the fixture"
        )


def _reasons(unit: Path, serving: dict[str, str], registry: dict[str, str], into: Path) -> Path:
    """A copy of `unit` in `into` whose ExecStart serves `serving` instead."""
    text = unit.read_text(encoding="utf-8")
    original = _served(unit)
    for field, value in serving.items():
        flags = FLAG[field] if isinstance(FLAG[field], tuple) else (FLAG[field],)
        for flag in flags:
            text = re.sub(rf"({flag} )\S+", rf"\g<1>{value}", text)
    assert _served_text(text) != original or serving == original
    copy = into / f"{unit.stem}.mutant.service"
    copy.write_text(text, encoding="utf-8")
    return copy


def _served_text(text: str) -> dict[str, str]:
    """`_served`, for a unit body held in memory (the mutation harness's only seam)."""
    served: dict[str, str] = {}
    for line in text.splitlines():
        line = line.strip()
        if line == "ExecStart=":
            served = {}
            continue
        if not line.startswith("ExecStart="):
            continue
        args = line[len("ExecStart=") :].split()
        current: dict[str, str] = {}
        for i, arg in enumerate(args):
            for field, flag in FLAG.items():
                flags = flag if isinstance(flag, tuple) else (flag,)
                if arg in flags and i + 1 < len(args):
                    current[field] = args[i + 1]
        served = current
    return served


def test_an_undeclared_change_fails_the_gate(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    # The gate's teeth.  Every case above passes today, so nothing yet shows the check
    # can go red — and a gate that cannot fail is the failure mode this whole session
    # was spent on.  Mutate the one lane whose batch is certified to sit at the sweep's
    # ceiling and assert the gate names the field.  tmp_path is where the mutants are
    # written: `SYSTEMD` is parametrised at COLLECTION, so a mutant left in systemd/
    # would become a lane of its own on the next run.
    # Patch THIS module object, not the dotted name: the file is collected as
    # `test_lane_certification`, so "tests.test_lane_certification" can be a SECOND module
    # object and the patch then lands on the copy nothing calls.
    monkeypatch.setattr(sys.modules[__name__], "_row_for", lambda unit: dict(_FIXTURE_ROW), raising=True)

    base = tmp_path / "llama-cuda-fixture-chat.service"
    base.write_text(_FIXTURE_UNIT, encoding="utf-8")
    assert test_undeclared_deviations(base) is None
    assert test_declarations_match_what_is_served(base) is None

    # A DECLARED deviation is accepted by BOTH checks — served == declared, and the field is
    # named.  Without it the two `is None` above are vacuous: the base unit declares nothing,
    # so the declarations check has no clause to exercise.
    deviating = tmp_path / "llama-cuda-fixture-deviating.service"
    deviating.write_text(
        _FIXTURE_UNIT.replace("--batch-size 512", "--batch-size 4096")
        + "# lane-deviation: batch 4096 — measured 4096 on the fixture lane\n",
        encoding="utf-8",
    )
    assert test_undeclared_deviations(deviating) is None
    assert test_declarations_match_what_is_served(deviating) is None

    # ...and the two directions a careless edit takes.  A served value changed with NO
    # declaration is the case this file exists for:
    undeclared = _reasons(base, {"batch": "4096"}, dict(_FIXTURE_ROW), tmp_path)
    with pytest.raises(AssertionError, match=r"deviates from its certified row"):
        test_undeclared_deviations(undeclared)

    # ...and a declaration left out of step with what the unit now serves.  Changing BOTH
    # value and declaration is invisible to a file-reading checker — that is what review is
    # for, and no case here pretends otherwise.
    stale = _reasons(deviating, {"batch": "8192"}, dict(_FIXTURE_ROW), tmp_path)
    with pytest.raises(AssertionError, match=r"declares batch=4096 but serves 8192"):
        test_declarations_match_what_is_served(stale)

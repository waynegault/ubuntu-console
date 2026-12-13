"""kgraph is installable as a package another repository can depend on.

Measured 2026-12-13, on Wayne's order that "another package be able to use kgraph".

The failure this catches: the wheel builds and imports, but a CONSUMER's clean venv
cannot use it — which happened three times while writing the metadata, each found only
by installing into a fresh venv rather than by reading the file:

1. `tools.fsutil` is imported by cli/html/report/pr_dashboard/benchmark, and `tools/`
   lives at the repo ROOT, so shipping `kgraph` alone gave `ModuleNotFoundError: tools`.
2. `kgraph.constants` loads `config/concept-aliases.json` AT IMPORT and raises
   `ConceptConfigError` when absent — the wheel had the code and not the data, so
   `import kgraph.cli` failed in the clean venv.
3. `templates/kgraph.html` and the `networkx` dependency were both missing: the viewer
   template logged "missing or unreadable" and community detection degraded to
   "will return the graph unchanged".

So the case builds the wheel, installs it into a throwaway venv with NO PYTHONPATH, and
imports the CLI plus the alias table, asserting the data actually shipped.
"""

from __future__ import annotations

import json
import pathlib
import shutil
import subprocess
import tempfile
import zipfile

import pytest

REPO = pathlib.Path(__file__).resolve().parents[1]
PYPROJECT = REPO / "pyproject.toml"
UV = shutil.which("uv")


def _stage(tmp: pathlib.Path) -> pathlib.Path:
    """Lay out the two packages beside a copy of the real manifest, so the build is isolated."""
    (tmp / "scripts").mkdir(parents=True)
    shutil.copytree(REPO / "scripts" / "kgraph", tmp / "scripts" / "kgraph")
    shutil.copytree(REPO / "tools", tmp / "tools")
    shutil.copy2(PYPROJECT, tmp / "pyproject.toml")
    return tmp


def _run(*args: str, cwd: pathlib.Path | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(args, cwd=cwd, capture_output=True, text=True, check=False)


@pytest.mark.skipif(UV is None, reason="uv is the repo's package manager; without it the wheel cannot be built")
def test_the_wheel_carries_the_data_and_imports_in_a_clean_venv() -> None:
    # The decorator refuses the run when uv is absent; mypy cannot read a skipif as proof,
    # so this states the narrowing the three _run calls below depend on.
    assert UV is not None
    with tempfile.TemporaryDirectory() as raw:
        stage = _stage(pathlib.Path(raw) / "src")
        built = _run(UV, "build", "--wheel", cwd=stage)
        assert built.returncode == 0, built.stderr[-2000:]

        wheel = next(stage.glob("dist/*.whl"))
        names = zipfile.ZipFile(wheel).namelist()
        # The import-time data and the viewer template, both asserted inside the artifact
        # rather than inferred from the source tree.
        assert "kgraph/config/concept-aliases.json" in names
        assert "kgraph/templates/kgraph.html" in names
        assert "tools/fsutil.py" in names

        venv = pathlib.Path(raw) / "venv"
        assert _run(UV, "venv", "--python", "3.12", str(venv)).returncode == 0
        python = venv / "bin" / "python3"
        installed = _run(UV, "pip", "install", "--python", str(python), str(wheel))
        assert installed.returncode == 0, installed.stderr[-2000:]

        probe = _run(
            str(python),
            "-c",
            "import json, kgraph, kgraph.cli, kgraph.constants as c;"
            "print(json.dumps({'version': kgraph.__version__, 'aliases': len(c.CONCEPT_ALIASES)}))",
            cwd=pathlib.Path(raw),  # NOT the repo: the venv alone must answer
        )
        assert probe.returncode == 0, probe.stderr[-2000:]
        payload = json.loads(probe.stdout.strip().splitlines()[-1])
        assert payload["aliases"] > 0, "the concept config shipped but parsed to nothing"

"""The Cockpit integration artifacts: the pinned patch and its helpers.

The patch itself is generated from a cockpit checkout at the pinned revision
and ships under integrations/cockpit/patches/ (integrations/cockpit/README.md
describes it). These tests hold the delivery in step: the helpers pin the same
cockpit revision the docs name, and the patch carries the backend, the
registration, the schema, the catalog records and the command-policy tests.
"""

import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
COCKPIT_PIN = "4424ccff6a4e0d842315723c731ce259fb883da7"


def test_cockpit_integration_ships_a_pinned_patch_and_its_helpers():
    patches = list((ROOT / "integrations" / "cockpit" / "patches").glob("*.patch"))
    assert patches, "the version-pinned cockpit patch must ship under integrations/cockpit/patches/"
    patch = patches[0].read_text(encoding="utf-8")
    assert "Imagination Studio" in patch
    # The patch adds the backend package, the registration, the schema, the
    # catalog records and the command-policy tests.
    for needle in ("ai_toolbox_cockpit/backends/studio/runner.py",
                   "ai_toolbox_cockpit/backends/registry.py",
                   "ai_toolbox_cockpit/catalog/schema.py",
                   "ai_toolbox_cockpit/assets/toolboxes.json",
                   "ai_toolbox_cockpit/assets/models.json",
                   "tests/test_studio_commands.py"):
        assert needle in patch, needle


def test_cockpit_install_and_remove_helpers(name=""):
    for name in ("install.sh", "remove.sh"):
        path = ROOT / "integrations" / "cockpit" / name
        done = subprocess.run(["bash", "-n", str(path)], capture_output=True, text=True, check=False)
        assert done.returncode == 0, done.stderr
        text = path.read_text(encoding="utf-8")
        assert COCKPIT_PIN in text, "the helpers are pinned to the reviewed cockpit revision"


def test_docs_and_helpers_agree_on_the_cockpit_pin():
    docs = (ROOT / "docs" / "strix-halo-container.md").read_text(encoding="utf-8")
    readme = (ROOT / "integrations" / "cockpit" / "README.md").read_text(encoding="utf-8")
    assert COCKPIT_PIN in docs
    assert COCKPIT_PIN in readme

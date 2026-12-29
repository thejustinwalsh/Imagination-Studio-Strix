"""The Strix Halo container's pins and its generated container command.

These are the container's command-policy tests: the pinned inputs (base image
digest, ComfyUI pin, published image name) stay in step across the files that
read them, and the `podman run` command the helpers generate is asserted exactly
— devices, supplementary groups, ports, volumes, pass-throughs — without
executing a container. The build itself, the image's smoke check and the GPU
validation are separate levels (docs/strix-halo-container.md, "Test levels").
"""

import os
import re
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
CONTAINER = ROOT / "container"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def base_env():
    env = {}
    for line in read("container/base.env").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        name, _, value = line.partition("=")
        env[name.strip()] = value.strip()
    return env


# --- the pinned inputs -------------------------------------------------------

def test_base_env_carries_the_pins():
    env = base_env()
    assert env["STRIX_BASE_REGISTRY"] == "docker.io"
    assert env["STRIX_BASE_IMAGE"] == "kyuz0/amd-strix-halo-comfyui"
    assert re.fullmatch(r"sha256:[0-9a-f]{64}", env["STRIX_BASE_DIGEST"]), env["STRIX_BASE_DIGEST"]
    assert re.fullmatch(r"[0-9a-f]{40}", env["STRIX_BASE_REVISION"])
    assert re.fullmatch(r"[0-9a-f]{40}", env["STRIX_COMFYUI_PIN"])
    assert env["STRIX_PUBLISHED_IMAGE"] == "ghcr.io/thejustinwalsh/imagination-studio-strix"
    assert env["STRIX_CONTAINER_PORT"] == "7870"
    assert env["STRIX_HOST_PORT"] == "18081"  # 18080 belongs to another service on the target machine


def test_containerfile_defaults_match_base_env():
    env = base_env()
    text = read("container/Containerfile")
    default = re.search(r"^ARG BASE_IMAGE=(\S+)$", text, re.M)
    assert default, "the Containerfile must default to the pinned base image"
    assert default.group(1) == f"{env['STRIX_BASE_REGISTRY']}/{env['STRIX_BASE_IMAGE']}@{env['STRIX_BASE_DIGEST']}"
    pin = re.search(r"^ARG COMFYUI_PIN=(\S+)$", text, re.M)
    assert pin and pin.group(1) == env["STRIX_COMFYUI_PIN"]
    revision = re.search(r'^ARG BASE_REVISION="?([0-9a-f]+)"?$', text, re.M)
    assert revision and revision.group(1) == env["STRIX_BASE_REVISION"]


def test_comfyui_pin_is_the_recipes_tested_one():
    # docs/rocm-setup-recipe.md pins the ComfyUI the ROCm install tested; the
    # container must carry the same commit, not the later H3-Image pin.
    env = base_env()
    assert env["STRIX_COMFYUI_PIN"] in read("docs/rocm-setup-recipe.md")
    assert "b9b290e43f1eb379946dfeb013faf9bbefa1a618" == env["STRIX_COMFYUI_PIN"]


def test_ci_workflow_sources_the_pins_and_never_hardcodes_a_digest():
    text = read(".github/workflows/container.yml")
    assert "container/base.env" in text
    # No digest value in the workflow (a `sha256:{64}` regex in a fallback is a
    # pattern, not a pin): every pin comes from container/base.env.
    assert re.search(r"sha256:[0-9a-f]{64}", text) is None
    assert "packages: write" in text  # the publisher needs it
    assert "workflow_dispatch" in text  # publishing is manual, from the feature branch


def test_ignore_files_agree():
    def entries(name):
        return sorted(line.strip() for line in read(name).splitlines()
                      if line.strip() and not line.strip().startswith("#"))
    assert entries(".containerignore") == entries(".dockerignore")


def test_studio_requirements_never_touch_the_gpu_stack():
    lines = [line.strip() for line in read("container/studio-requirements.txt").splitlines()
             if line.strip() and not line.strip().startswith("#")]
    forbidden = re.compile(r"^(torch|torchvision|torchaudio|triton|pytorch-triton)", re.I)
    assert [line for line in lines if forbidden.match(line)] == []
    # The Studio server's own stack is pinned.
    pinned = {line.split("==")[0] for line in lines if "==" in line}
    assert {"fastapi", "uvicorn", "starlette", "python-multipart", "transformers", "huggingface_hub"} <= pinned


def test_gpu_lock_is_recorded_and_wellformed():
    lock = CONTAINER / "gpu-packages.lock"
    assert lock.exists(), "the base image's GPU inventory is recorded in container/gpu-packages.lock"
    names = set()
    for line in lock.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        assert "==" in line, line
        name, _, version = line.partition("==")
        assert name and version and " " not in line
        names.add(name)
    assert {"torch", "torchvision", "torchaudio", "triton"} <= names
    # The device-scoped bundles are what tie the stack to the AMD target: the
    # record must carry them, or a later install could swap them unnoticed.
    assert "amd-torch-device-gfx1151" in names
    assert "rocm-sdk-device-gfx1151" in names


def test_gpu_lock_records_the_inspected_base_image():
    lock = CONTAINER / "gpu-packages.lock"
    if not lock.exists():
        pytest.skip("no lock yet")
    text = lock.read_text(encoding="utf-8")
    env = base_env()
    assert env["STRIX_BASE_DIGEST"] in text, "the lock must name the base digest it was recorded from"
    inventory = CONTAINER / "base-image-inventory.txt"
    assert inventory.exists(), "the full inventory record ships beside the lock"


# --- the generated container command -----------------------------------------

def podman_args(**overrides):
    env = dict(os.environ)
    env.pop("STRIX_IMAGE", None)
    env.update(overrides)
    done = subprocess.run(["bash", str(CONTAINER / "podman-args.sh")],
                          capture_output=True, text=True, env=env, check=False)
    return done


def test_run_command_is_rejected_without_an_image_reference():
    done = podman_args()
    assert done.returncode != 0
    assert "STRIX_IMAGE" in done.stderr


def test_default_command_carries_the_gpu_devices_and_the_group():
    done = podman_args(STRIX_IMAGE="ghcr.io/example/strix@sha256:" + "0" * 64)
    assert done.returncode == 0, done.stderr
    args = done.stdout.splitlines()
    assert args.count("--device") == 2
    assert args[args.index("--device") + 1] == "/dev/kfd"
    assert "/dev/dri" in args
    # rootless Podman reaches the compute device through the host user's
    # supplementary groups; crun keeps them.
    g = args.index("--group-add")
    assert args[g + 1] == "keep-groups"


def test_default_command_publishes_loopback_18081_only():
    done = podman_args(STRIX_IMAGE="ghcr.io/example/strix@sha256:" + "0" * 64)
    args = done.stdout.splitlines()
    p = args.index("--publish")
    assert args[p + 1] == "127.0.0.1:18081:7870"


def test_lan_publish_and_a_configured_port():
    done = podman_args(STRIX_IMAGE="ghcr.io/example/strix@sha256:" + "0" * 64,
                       STRIX_PUBLISH="lan", STRIX_HOST_PORT="19090")
    args = done.stdout.splitlines()
    p = args.index("--publish")
    assert args[p + 1] == "0.0.0.0:19090:7870"


def test_bind_to_a_specific_interface_address():
    # The host listener binds to that one interface address — a direct -p bind.
    done = podman_args(STRIX_IMAGE="ghcr.io/example/strix@sha256:" + "0" * 64,
                       STRIX_PUBLISH="192.168.50.10")
    assert done.returncode == 0, done.stderr
    args = done.stdout.splitlines()
    p = args.index("--publish")
    assert args[p + 1] == "192.168.50.10:18081:7870"
    # A specific bind is still a plain publish: no proxy, no host network, no privilege.
    assert "--network" not in args
    assert "--privileged" not in args


def test_specific_bind_refuses_anything_that_is_not_an_ipv4_address():
    for bad in ("eth0", "enp3s0", "192.168.1", "192.168.1.256", "999.1.1.1",
                "192.168.1.1.1", "localhost", "10.0.0.", "::1"):
        done = podman_args(STRIX_IMAGE="ghcr.io/example/strix@sha256:" + "0" * 64,
                           STRIX_PUBLISH=bad)
        assert done.returncode == 2, f"{bad!r} should be refused, got {done.returncode}"
        assert "STRIX_PUBLISH" in done.stderr


def test_an_empty_publish_falls_back_to_the_loopback_default():
    # STRIX_PUBLISH="" is unset, not a refusal: the default (loopback) applies.
    done = podman_args(STRIX_IMAGE="ghcr.io/example/strix@sha256:" + "0" * 64,
                       STRIX_PUBLISH="")
    assert done.returncode == 0, done.stderr
    args = done.stdout.splitlines()
    assert args[args.index("--publish") + 1] == "127.0.0.1:18081:7870"


def test_docker_runtime_omits_the_crun_group_flag():
    done = podman_args(STRIX_IMAGE="ghcr.io/example/strix@sha256:" + "0" * 64, STRIX_RUNTIME="docker")
    assert "keep-groups" not in done.stdout


def test_the_four_persistent_mounts_and_no_privilege():
    done = podman_args(STRIX_IMAGE="ghcr.io/example/strix@sha256:" + "0" * 64,
                       STRIX_DATA="/home/user/strix-data")
    args = done.stdout.splitlines()
    for folder in ("models", "hf-cache", "studio", "prefix"):
        assert f"/home/user/strix-data/{folder}:/data/{folder}:z" in args
    assert "--privileged" not in args
    assert "--network" not in args
    # No host ROCm and no weights: the GPU arrives through the devices only.
    assert "/opt/rocm" not in done.stdout
    assert done.stdout.rstrip().endswith("imagination-studio")


def test_passthrough_names_without_values_and_only_when_set():
    env = dict(os.environ)
    env["STRIX_IMAGE"] = "ghcr.io/example/strix@sha256:" + "0" * 64
    env["STRIX_PASSTHROUGH"] = "HF_TOKEN SOME_OTHER"
    env.pop("HF_TOKEN", None)
    env.pop("SOME_OTHER", None)
    done = subprocess.run(["bash", str(CONTAINER / "podman-args.sh")], capture_output=True, text=True, env=env, check=False)
    assert done.returncode == 0, done.stderr
    assert "--env" not in done.stdout  # neither is set on the host
    env["HF_TOKEN"] = "hf_secret_value"
    done = subprocess.run(["bash", str(CONTAINER / "podman-args.sh")], capture_output=True, text=True, env=env, check=False)
    assert "--env" in done.stdout
    assert "HF_TOKEN" in done.stdout
    assert "hf_secret_value" not in done.stdout  # the value never reaches argv
    assert "SOME_OTHER" not in done.stdout


def test_bad_inputs_are_refused():
    done = podman_args(STRIX_IMAGE="x", STRIX_PUBLISH="everywhere")
    assert done.returncode == 2
    done = podman_args(STRIX_IMAGE="x", STRIX_HOST_PORT="abc")
    assert done.returncode == 2
    done = podman_args(STRIX_IMAGE="x", STRIX_PASSTHROUGH="HF_TOKEN; rm -rf /")
    assert done.returncode == 2


def test_extra_args_are_appended_before_the_image():
    image = "ghcr.io/example/strix@sha256:" + "0" * 64
    done = podman_args(STRIX_IMAGE=image, STRIX_EXTRA_ARGS="--ulimit nofile 65536")
    args = done.stdout.splitlines()
    assert args[-2:] == [image, "imagination-studio"]
    u = args.index("--ulimit")
    assert args[u + 1:u + 3] == ["nofile", "65536"]
    assert u < args.index(image)  # extra args land before the image reference


# --- the entrypoint and the checks -------------------------------------------

@pytest.mark.parametrize("name", ["entrypoint.sh", "smoke.sh", "gpu-check.sh", "podman-args.sh",
                                  "make-gpu-constraints.sh", "check-gpu-lock.sh", "check-base-lock.sh",
                                  "assert-constraints-unchanged.sh", "inspect-base.sh"])
def test_container_scripts_parse(name):
    done = subprocess.run(["bash", "-n", str(CONTAINER / name)], capture_output=True, text=True, check=False)
    assert done.returncode == 0, done.stderr


def test_entrypoint_sets_the_rocm_settings_and_never_tunableop():
    text = read("container/entrypoint.sh")
    assert "TORCH_ROCM_AOTRITON_ENABLE_EXPERIMENTAL=1" in text
    assert "TORCH_BLAS_PREFER_HIPBLASLT=1" in text
    assert "PYTORCH_TUNABLEOP" not in text  # the recipe's Known gaps: it changes the picture
    # The Studio's own lifecycle stays Studio's: the entrypoint starts the app,
    # never a second ComfyUI, and stops the queue's ComfyUI on the way out.
    assert "scripts/app.sh" in text
    assert "comfy.sh\" stop" in text or "comfy.sh' stop" in text or "comfy.sh stop" in text
    assert "main.py --listen" not in text
    # The CUDA installers must never run here (docs/rocm-setup-recipe.md).
    assert "oneshot-setup" not in text


def test_entrypoint_seeds_the_inherited_venv_by_link_not_copy():
    text = read("container/entrypoint.sh")
    assert 'ln -s /opt/venv "$PREFIX/venv"' in text
    assert "pip install" not in text  # the image installs; the entrypoint only seeds


def test_smoke_check_covers_the_whole_image():
    text = read("container/smoke.sh")
    for needle in ("--prepare-only", "/api/state", "/api/memory", "access-key", "SIGTERM",
                   "gpu-packages.lock", "version.hip", "COMFYUI_PIN"):
        assert needle in text, needle


def test_smoke_gate_requires_libx264_and_libx265_exactly():
    # The Studio calls `ffmpeg -c:v libx264` by name; the gate must assert libx264
    # and libx265 exactly (ffmpeg -h encoder=NAME), and the fuzzy match that once
    # let libopenh264 stand in for libx264 must be gone for good.
    text = read("container/smoke.sh")
    assert "libx264" in text and "libx265" in text
    assert "encoder=" in text
    assert "libx264|libopenh264" not in text


def test_ffmpeg_pin_is_recorded_and_verified_by_the_build():
    env = {}
    for line in read("container/ffmpeg-pin.env").splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            key, _, value = line.partition("=")
            env[key.strip()] = value.strip()
    containerfile = read("container/Containerfile")
    assert re.search(r"^FROM ghcr\.io/[^ ]+@sha256:[0-9a-f]{64} AS verified-studio$", containerfile, re.M)
    assert "COPY --from=verified-studio /usr/local/bin/ffmpeg /usr/local/bin/ffprobe /usr/local/bin/" in containerfile
    for name in ("FFMPEG_SHA256", "FFPROBE_SHA256"):
        assert re.fullmatch(r"[0-9a-f]{64}", env.get(name, "")), f"the pin records {name}"
        assert f'"${name}"' in containerfile
    assert "ffmpeg-pin.env" in containerfile
    assert "sha256sum -c" in containerfile
    assert "libx264" in containerfile and "libx265" in containerfile


def test_studio_release_keeps_the_verified_runtime_and_checks_dependency_pins():
    recipe = read("container/Containerfile").split("FROM verified-studio AS studio-release\n", 1)[1]
    assert "COPY --from=studio-source /opt/studio/ /opt/studio/" in recipe
    for file in ("requirements.lock", "app/motion-requirements.txt", "container/gpu-packages.lock", "container/base.env"):
        assert file in recipe
    assert "build the runtime target" in recipe
    workflow = read(".github/workflows/container.yml")
    assert "default: studio-release" in workflow and '--target "$STRIX_BUILD_TARGET"' in workflow


def test_deployment_docs_name_the_port_and_the_digest_pull():
    text = read("docs/strix-halo-container.md")
    assert "18081" in text
    assert "18080" in text  # the other service, named as untouched
    # The exact digest pull. Until the first publish records a digest, the docs
    # carry the placeholder; once they carry a real one this test holds it too.
    assert re.search(
        r"podman pull ghcr\.io/thejustinwalsh/imagination-studio-strix@sha256:(?:[0-9a-f]{64}|<digest>)",
        text), "the docs must give the exact digest pull, not an assumed latest"

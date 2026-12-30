# Imagination Studio on AMD Strix Halo: the container

A reproducible container deployment of Imagination Studio for the AMD Strix Halo
APU (Ryzen AI Max+ 395, Radeon 8060S, `gfx1151`, unified memory), built on
[kyuz0's optimized ComfyUI image](https://github.com/kyuz0/amd-strix-halo-comfyui)
and running the Studio unchanged: its queue, its scheduling, its memory guards
and its access key. The native install path — tested on real hardware, with
measurements — remains [docs/rocm-setup-recipe.md](rocm-setup-recipe.md). This
page is the container path around it.

**Status, honestly:** the container has been built and smoke-checked (see
[Test levels](#test-levels)); **no GPU validation has run yet**. On the target
machine, run the [GPU validation](#gpu-validation-on-the-target-host) below
before trusting a render. The base image is a candidate selected from registry
metadata, not a hardware-validated choice
([docs/strix-halo-container-handoff.md](strix-halo-container-handoff.md)).

## What the image is

| Input | Pin | Where it is recorded |
|---|---|---|
| Base image | `docker.io/kyuz0/amd-strix-halo-comfyui@sha256:384aa1fe…` (see `container/base.env` for the full digest; built from toolboxes revision `66894c7`) | `container/base.env` |
| ComfyUI | `b9b290e43f1eb379946dfeb013faf9bbefa1a618` — the commit the ROCm recipe tested | `container/base.env`, `container/Containerfile` |
| Studio code | this repository's commit, tagged `sha-<commit>` in the published image | the image label `io.strix.studio-ref` |
| Published image | `ghcr.io/thejustinwalsh/imagination-studio-strix` | `container/base.env`, this page's *Recorded image* |

The base image brings the GPU-enabled PyTorch stack (TheRock multi-arch builds
scoped to `device-gfx1151`), Python 3.13 in `/opt/venv`, and ffmpeg.

### What the base image actually carries (recorded 10 December 2026)

The CI `inspect-base` run of the pinned digest recorded the real inventory
(`container/base-image-inventory.txt`; the GPU-critical subset is
`container/gpu-packages.lock`, and the build fails on drift from it):

| | Recorded |
|---|---|
| OS | Fedora Linux 45 (container image prerelease) |
| Python | 3.13.14 in `/opt/venv` |
| torch | `2.14.0a0+rocm7.15.0a20260721`, HIP 7.15.0; arch list includes `gfx1151` |
| torchvision / torchaudio | `0.29.0a0+rocm7.15.0a20260721` / `2.11.0.2+rocm7.15.0a20260728` |
| triton | `3.8.0+git4774139f.rocm7.15.0a20260721` |
| Device scoping | `amd-torch-device-gfx1151`, `amd-torch-device-gfx115x`, `rocm-sdk-device-gfx1151` |
| Inherited ComfyUI | `62b3c94bd45154f6486c7abf1b9efcacee96ea69` — not the tested pin; left inert |
| ffmpeg | 8.1.2, ffmpeg-free: `libopenh264` and `aac` encoders, no `libx264`; `imageio-ffmpeg` bundles v7.0.2 |

**Compatibility, decided not assumed.** The native recipe tested Python 3.12
with torch `2.14.1+rocm7.2` (HIP 7.2.53211) on the hardware; the container
carries Python 3.13 with torch `2.14.0a0+rocm7.15` (HIP 7.15.0) — the same
torch 2.14 line, a newer ROCm alpha build, a newer Python. These environments
are **not** equivalent, and the recipe's measured figures are the native
install's, not the container's. Per the handoff document, the inherited
optimized GPU packages are preserved (constraints + the lock + the
post-install assertions), and the GPU validation below is what decides
compatibility on the real hardware.

The base image also lacks tools the Studio's lifecycle needs (`pgrep`,
`pkill`, `ps`, `find`, `awk`, `diff`): the derived image adds `procps-ng`,
`findutils` and `gawk` — `spark/comfy.sh` manages ComfyUI with `pgrep`/`pkill`
— and the build's checks avoid `diff(1)` entirely. The
Containerfile:

- links the inherited venv into the runtime prefix (`$PREFIX/venv` is a symlink
  to `/opt/venv` — never replaced, never reinstalled into),
- installs ComfyUI at the tested pin and the Studio's dependencies
  (`container/studio-requirements.txt`) **under constraints generated from the
  base image itself**, so no later install can swap the ROCm wheels for CUDA or
  CPU builds,
- asserts after every install that the GPU packages are unchanged and HIP
  support remains (`container/make-gpu-constraints.sh`,
  `container/check-gpu-lock.sh`),
- records the resolved inventory in the image (`/opt/strix-venv-freeze.txt`),
- installs a **real ffmpeg** over the base's ffmpeg-free (below).

### The real ffmpeg (pinned, SHA256-verified)

The base image's ffmpeg is **ffmpeg-free**: it has `libopenh264` and `aac` but
**no `libx264` and no `libx265`**. The Studio calls `ffmpeg -c:v libx264` by
name in `app/chain.py` (long-video concat), `app/finish.py` (Finish / Tesseract
MP4 / dailies reel), `app/hlg.py` (HDR finish) and `app/lineart.py`, so those
paths need a build that carries the encoders. (An earlier smoke check matched
`libx264|libopenh264` and so passed on `libopenh264` alone — that masked the
gap; the gate now asserts `libx264`/`libx265` exactly and fails the build.)

The image ships **BtbN's ffmpeg 9.1 release-branch build** (`g0cad0744d7`). The
container recipe copies `ffmpeg` and `ffprobe` from the verified Studio image
pinned in its `verified-studio` stage and checks both binary hashes against
`container/ffmpeg-pin.env`. Keep the donor digest in GHCR for reproducible builds.
The build's configure line carries `--enable-libx264 --enable-libx265
--enable-vaapi --enable-amf`, third-party libs linked static, and runtime CPU
dispatch: on Strix Halo (Zen 5, full-width AVX-512) ffmpeg and x264 both detect
the CPU at run time, so this generic build **uses AVX-512 on the machine**
without a Strix-specific compile, and VAAPI/AMF expose the Radeon 8060S's GPU
decode/encode (available; the Studio's current paths encode on CPU). It installs
to `/usr/local/bin`, ahead of the base's `/usr/bin/ffmpeg` on `PATH`; the base's
ffmpeg-free stays, shadowed. It is a GPL/version3 build, so the corresponding
source (ffmpeg, x264, x265 — all public) must accompany the image; see
`THIRD_PARTY_NOTICES.md`.

Model weights are never in the image. Nothing in the build downloads a model.

The image keeps the base image's `CMD /bin/bash` (Distrobox relies on it). The
Studio is an explicit command: `imagination-studio`
(`container/entrypoint.sh`), which `scripts/strix-container-run.sh` passes.

### Feature setup checklist

Open **Studio → Apps → All** for the searchable tool directory, or use
`Ctrl+K` / `⌘K` to jump to a tool by name. **Looks** lists the separate LoRA
library. Use **Cockpit → Models → Imagination Studio** for the pinned model
bundles, their license terms, and the space still needed at the download path.

The image includes Node, headless Chromium and Blender. Start Studio in
Cockpit as usual. On first start the container installs the pinned
HyperFrames and GSAP packages into `<Data root>/prefix/graphics`, then
**Edit → Graphics** is ready. Later starts reuse that directory; you don’t
need a setup command or any host packages. First start needs access to the
npm registry. If setup can’t finish, Studio still starts and retries on the
next start. See `<Data root>/prefix/graphics-bootstrap.log`.

Container CI exercises that startup path against an empty prefix, queues a
three-second title, checks the MP4 with ffprobe, and verifies Blender loads a
scene in background mode. The Blender executable is available in the same
container; this doesn’t start an MCP session or a desktop window. Cockpit
already passes `/dev/dri` and `/dev/kfd` through. Cycles HIP on `gfx1151`
still needs a separate device and render check on the Strix host.

Download the feature bundle in **Cockpit → Models → Imagination Studio**,
then **Stop Studio → Start Studio** once after the downloads. A bundle pulls
its missing prerequisites too. The table reports completeness of local
files; GPU compatibility is a separate check. For gated Hugging Face models,
accept the repository’s terms and sign in through Cockpit first.

| Feature | How to enable it on Strix |
|---|---|
| Pictures and edits | **Qwen-Image Turbo**, **Qwen-Image Full**, or **FLUX3-K Fast and Full**; **MOSS-Image** is for pictures only. |
| Video, first/last frames, and reference media | **FastH3** for video, **MiniMax H3 FL2VA** for the base first/last-frame route, **MiniMax H3 Ref2VA** for picture/video/audio references and its Turbo option. |
| Library actions | **Turnaround sheet**, **Upscale video**, **Remove a person**, **Swap the character**, or **SAM 3.1 (Find a person)**. The image carries the pinned custom nodes; the bundles include their required weights and adapters. HDR finish uses the included ffmpeg. |
| Music and voice | **MiniMax Music 3** and **Drama 3**. Music uses ComfyUI; Drama 3 uses the PyTorch ROCm route. |
| Sound effects and Foley | **Stable Audio Open 1.0** (accept the gate) and **MMAudio (Foley)** (includes BigVGAN). |
| Graphics, captions and Motion Previs | **Edit → Graphics** and **Previs → Motion Previs**. Both set up on first start. Motion Previs downloads its checksum-verified pose and depth models; captions may fetch a Whisper model when first transcribing. |
| Finish and export | **Editor → Send to Resolve · with media** exports a timeline ZIP without extra tools. **Finish** uses Mirage Tesseract (`tsrct`) for the final MP4 and mix, and the MIT-licensed `tsrct-conv` for Premiere Pro and After Effects. Mirage’s [terms](https://github.com/mirage-hq/tesseract/blob/main/TERMS.md) prohibit redistribution of the renderer. The Strix image does not supply either tool; skip those Finish routes if you cannot install the tools separately. |
| Agent chat | Sign in with the provider in the Agent tab; CLI setup is automatic. The optional CLI update command is below. |
| H3-Image, Stable Audio 3 Small SFX, YuE2, local Bolt, LoRA training | Not enabled by this Strix build. H3-Image needs a newer ComfyUI pin; the other routes need a compatible setup or separate qualification. |
| Blender and Blockout | Blender is included headlessly; the Blender Agent connection is separate and Cycles HIP still needs hardware validation. Studio imports Blockout shot exports; its desktop editor is separate. |

No manual installer is needed for the built-in Strix tools. For a failed
automatic setup, check `<Data root>/prefix/{graphics,motion,agent}-bootstrap.log`.

#### Disk space

| Cockpit catalog files | Disk space (decimal GB) |
|---|---:|
| Qwen Turbo alone | 24.3 GB |
| FastH3 alone | 74.6 GB |
| Qwen Turbo + FastH3 | 98.9 GB |
| Original four bundles (add Music 3 and Drama 3) | 132.2 GB |
| Original four + Ref2VA and its Turbo adapter | 174.4 GB |
| All 21 entries, shared files counted once | **367.0 GB (341.8 GiB)** |

Reserve **500 GB free** as a starting budget for all catalog models, image
updates, runtime caches and some project media. The catalog total excludes
the Podman image store, scratch space, Whisper and Motion Previs caches,
separate Looks downloads and project media. Large projects may need more.
If Podman’s rootless image store is on another filesystem, budget space there
separately. Check both destinations on the host:

```bash
df -h /data
df -h "$(podman info --format '{{.Store.GraphRoot}}')"
```

### Claude Code and Codex in the Agent tab

The image includes a pinned Codex CLI. On first start it installs pinned
Claude Code from Anthropic’s npm package into `<Data root>/prefix/agent-cli`.
Both CLIs keep their provider sign-ins in that directory, outside the
Studio’s project and media folder.

For the Agent tab on a private DNS URL, set **Agent access hostname** in
Cockpit’s Studio server panel to one exact name already in **Allowed DNS
names**, save, then restart Studio. Open that URL, authenticate with the
Studio access key, and choose **Connect** on either Agent card. Provider login
is separate from the Studio key. Share the key only with people allowed to
use those agent sessions. Tool configuration and SSH linking remain local.

To update both CLIs while no conversation is running:

```bash
podman exec imagination-studio-strix imagination-studio-agent update
```

This installs current npm releases into the persistent directory. Studio
prefers them to the image’s baseline without an image rebuild. The next
turn uses the updated CLIs, and credentials aren’t changed by the update.

## Host prerequisites

The target machine: Linux (Ubuntu 26.04), an AMD Strix Halo APU, rootless
Podman with crun. The native recipe's kernel parameters matter here too —
`amdgpu.gttsize=98304 ttm.pages_limit=25165824` (FastH3 holds 70–77 GB of
GPU-visible memory; check with `tr ' ' '\n' < /proc/cmdline | grep -E
'gttsize|pages_limit'`).

The user running the container needs access to the compute device (`video` and
`render` groups) and readable `/dev/kfd`, `/dev/dri/renderD*`:

```bash
ls -l /dev/kfd /dev/dri/renderD*        # your user can read them
podman info 2>/dev/null | grep -i runtime   # crun, not runc: --group-add keep-groups is crun's
```

No host ROCm installation is mounted into the container: the image carries its
own. The GPU reaches the container through `/dev/kfd` and `/dev/dri` only — no
privileged mode, ever.

## Get the image

The published image is pulled **by digest**, never by an assumed `latest`. The
digest recorded for the current build is in *Recorded image* below.

```bash
podman pull ghcr.io/thejustinwalsh/imagination-studio-strix@sha256:b2ab91f69323678df952681e34a6bd13f51680c052739124a8e95324b3ac0409
```

The package is public (the repository is public): anonymous pulls work, no
login needed. If a future build ships a private package, authenticate without
writing secrets to disk:

```bash
podman login ghcr.io   # username + a read:packages token (a classic PAT or fine-grained token)
```

## Run it

From a checkout of this repository (the helpers live in `scripts/`):

```bash
STRIX_IMAGE=ghcr.io/thejustinwalsh/imagination-studio-strix@sha256:b2ab91f69323678df952681e34a6bd13f51680c052739124a8e95324b3ac0409 \
  scripts/strix-container-run.sh
```

The helper (or the raw command it generates, `container/podman-args.sh`):

- publishes **127.0.0.1:18081** → the container's 7870. Port 18080 belongs to
  another service on the target machine and is never touched. `STRIX_PUBLISH`
  chooses the interface address the host listener binds to:
  - `loopback` (default) — `127.0.0.1` only, this machine;
  - `lan` — `0.0.0.0`, every interface;
  - a **specific IPv4 address** (e.g. `STRIX_PUBLISH=192.168.50.10`) — that one
    interface only, so the Studio is reachable on that network and no other.

  This is always a **direct `-p` bind**: no reverse proxy, no port forwarding,
  no `--network host`. To choose another host port, `STRIX_HOST_PORT=19090`.
  Inside the container the Studio listens on `0.0.0.0:7870` (the image's `HOST`/
  `PORT`); Podman maps the chosen host interface and port to it, so the
  container-internal bind stays fixed and the host-side interface is what you
  control.
- passes `--device /dev/kfd --device /dev/dri` and
  `--group-add keep-groups` (rootless Podman + crun: the host user's
  supplementary groups reach the devices),
- creates and mounts the four persistent folders under `STRIX_DATA`
  (default `~/.local/share/imagination-studio-strix`):

| Host folder | Container | What lives there |
|---|---|---|
| `models/` | `/data/models` (`SPARK_MODELS`) | the model trees (FastH3, Qwen-Image, Music 3, Drama 3, …) |
| `hf-cache/` | `/data/hf-cache` (`HF_HOME`) | Hugging Face cache for gated downloads and transformers |
| `studio/` | `/data/studio` (`STUDIO_HOME`) | projects, uploads, renders, settings, **the access key** |
| `prefix/` | `/data/prefix` (`PREFIX`) | the seeded ComfyUI, ComfyUI's user data and output, logs, triton/matplotlib caches |

- stops with a 60 s grace period (`--stop-timeout 60`): the server shuts down
  gracefully (it stops the session's ComfyUI itself), and the entrypoint runs
  `spark/comfy.sh stop` as a safety net on the way out.

Open `http://127.0.0.1:18081`. The access key is created at
`$STRIX_DATA/studio/access-key` (0600) on first start; from another device every
request carries it (`X-Studio-Key` header or the `/?key=…` cookie — the same
rules as the native install, `app/access.py`). Loopback-only publishing keeps
the machine itself key-free, as the native service is.

### Models

Download into the models mount with the image's own `hf` (or on the host into
the same folder — it is ordinary files):

```bash
podman exec -it imagination-studio-strix \
  /opt/venv/bin/hf download Comfy-Org/Qwen-Image-2.1 \
  diffusion_models/qwen_image_2.1_turbo_bf16.safetensors \
  text_encoders/qwen3vl_8b_int8_convrot.safetensors \
  vae/qwen_image_2.1_vae_bf16.safetensors \
  --local-dir /data/models/Qwen-Image-2.1-Comfy
```

Read each model's licence first (the recipe's *Model downloads* section lists
them and their sizes). `extra_model_paths.yaml` is written at every start from
the mounted models path, so a moved `STRIX_DATA` is picked up.

### Audio-driven takes

Use the Studio MCP tool `queue_performance_clip` with a Library `first_frame`,
a `prompt` for the action and camera, and a 2–15 second Library `audio` cue.
An isolated lead vocal is a good cue for a singing close-up. If you want the
export to play the full mix, cut that mix to the same start and duration and
pass it as `mix`. For API clients, send a `video` job to `/api/jobs` with
`image`, `prompt`, `performance_audio` and optional `performance_mix` in
`params`. The cue sets the duration. Choose a native GPU preset such as
`small` or `p720` and a FastH3 quality such as `fh8`.

The Studio queue runs this take on the local Strix GPU using its existing
FastH3 models, ComfyUI and memory guard. The sampler holds the encoded vocal
fixed while generating the picture. Studio trims the output to the cue and
uses the supplied recording for playback. The completed take appears in the
Library for cutting in the Editor. Check the mouth timing and face continuity
on a short take before committing to longer renders.

### Build it yourself

On the target host (rootless Podman), from a checkout:

```bash
scripts/strix-container-build.sh --smoke    # builds <published>:sha-<commit> and smoke-checks it
```

CI (`.github/workflows/container.yml`) builds the same image on every push to
`main` and publishes **only on `workflow_dispatch`**. In Actions → strix-container
→ *Run workflow*, choose `studio-release` for a code update on the verified Studio
runtime. That build checks the dependency pins and keeps the established ROCm,
graphics, and FFmpeg runtime from the digest in `container/Containerfile`. Choose
`runtime` when changing dependencies or rebuilding the runtime. Record the digest
from the successful workflow in *Recorded image* below.

## Update and rollback

Both are pulls of a different recorded digest; the data folders are untouched.

```bash
# Update: pull the new digest, then re-run the helper with it.
podman pull ghcr.io/thejustinwalsh/imagination-studio-strix@sha256:<new-digest>
podman stop imagination-studio-strix
STRIX_IMAGE=ghcr.io/thejustinwalsh/imagination-studio-strix@sha256:<new-digest> \
  scripts/strix-container-run.sh

# Rollback: the previous digest, same shape.
podman stop imagination-studio-strix
STRIX_IMAGE=ghcr.io/thejustinwalsh/imagination-studio-strix@sha256:<old-digest> \
  scripts/strix-container-run.sh
```

The entrypoint refreshes `$PREFIX/ComfyUI` when a new image changes the pin,
keeping `user/`, `output/` and `custom_nodes/`. A rollback to an older image
with the older ComfyUI pin does the same in reverse. Nothing in `/data` is
deleted by any of this.

The queue's memory admission, the memory guards and the runtime floors are the
Studio's own, unchanged: the guard reads the machine's `/proc/meminfo` (the
container does not namespace it), so the floor under renders is the machine's,
as on the native install. Do not give the container a `--memory` limit that
hides the machine's memory from the guard; the Strix Halo pool is shared with
whatever else runs, and the guards exist for that.

## Distrobox

The image's `CMD` is `/bin/bash`, so a Distrobox created from it works the way
its lifecycle expects. The Studio is not a Distrobox service: start it
explicitly (`imagination-studio`) or through the run helper above. Validating
Distrobox on the target machine is a separate check from the Podman path and
has not run yet.

## Cockpit

Native Cockpit integration ships as an **experimental, version-pinned patch**
under [integrations/cockpit/](../integrations/cockpit/) — a backend for
[AI Toolbox Cockpit](https://github.com/kyuz0/ai-toolbox-cockpit) pinned to
revision `4424ccff6a4e0d842315723c731ce259fb883da7`, applied to a separate
checkout by its `install.sh` (never
to an installed Cockpit). It gives the Studio a registered backend: a server
panel (pull/start/stop/status with the generated command confirmed before it
runs), a models panel (the Studio's model trees, pinned revisions and measured
sizes, with a first-class Download / Repair that fetches what is missing on the
host into the mounted models folder), and pure command builders that
generate the same container command the standalone helpers do — digest-pinned
image, 18081, the device passthrough with `keep-groups`, the four persistent
mounts. Its command-policy, catalog and headless-panel tests run against the
patched checkout; **no hardware validation has run**, and the server maturity
stays `experimental` until it does.

The supported integration path until then is the standalone one above.
Cockpit's existing ComfyUI panel must not be presented as Studio
integration: it launches an independent server and bypasses the Studio's
scheduling, queue and memory guards.

## GPU validation on the target host

Three levels, kept apart — what passed at one level is never reported as the
other:

1. **Static** (`tests/test_strix_container.py`, shellcheck): pins, ignore
   files, the generated container command. Runs in CI on every push.
2. **Container** (`imagination-studio-smoke`, run by CI on the built image and
   by the build helper with `--smoke`): the inherited ROCm torch (HIP support,
   versions against `container/gpu-packages.lock`), the seeded ComfyUI pin, the
   Studio server starting and answering `/api/state` and `/api/memory`, the
   access key, clean SIGTERM shutdown. **No GPU is involved.**
3. **GPU** (this section; not yet run anywhere):

```bash
# Inside the running container on the Strix Halo host:
podman exec imagination-studio-strix imagination-studio-gpu-check
#   /dev/kfd and /dev/dri readable; torch.version.hip set; the device named;
#   gfx1151. Exits non-zero on any failure.

# One small render through the Studio's queue (models must be on the mount):
KEY="$(cat "$HOME/.local/share/imagination-studio-strix/studio/access-key")"
curl -s http://127.0.0.1:18081/api/jobs -H 'Content-Type: application/json' -H "X-Studio-Key: $KEY" -d '{
  "kind": "scout",
  "title": "container check",
  "params": {
    "prompt": "a yellow kayak on a calm mountain lake at dawn, mist on the water, photograph",
    "count": 1, "width": 1344, "height": 768, "image_model": "qwen", "seed": 31
  }
}'
# Follow it: curl -s http://127.0.0.1:18081/api/jobs/<id> -H "X-Studio-Key: $KEY"
```

The native recipe's measured figures (section 7 of
[docs/rocm-setup-recipe.md](rocm-setup-recipe.md)) are measurements of the
*native* install; they are not results of this container and are not repeated
here as new ones.

## A systemd user unit (optional)

```ini
# ~/.config/systemd/user/imagination-studio-strix.service
[Unit]
Description=Imagination Studio (Strix Halo container)
After=network-online.target

[Service]
Type=simple
Environment=STRIX_IMAGE=ghcr.io/thejustinwalsh/imagination-studio-strix@sha256:b2ab91f69323678df952681e34a6bd13f51680c052739124a8e95324b3ac0409
ExecStart=%h/imagination-studio/scripts/strix-container-run.sh
ExecStop=%h/.local/bin/podman-stop %h
TimeoutStopSec=90
Restart=on-failure
RestartSec=10

[Install]
WantedBy=default.target
```

(Adapt the checkout path; `strix-container-run.sh` needs `STRIX_IMAGE` and the
data folders under `STRIX_DATA`. The unit is a convenience, not a requirement:
`podman run -d` via the helper works the same.)

## Troubleshooting

| Symptom | What to check |
|---|---|
| `permission denied` on `/dev/kfd` inside the container | The host user is not in `video`/`render`, or the runtime is not crun: `--group-add keep-groups` is what carries the groups. `podman info` shows the runtime. |
| `torch.version.hip` is `None` in the smoke check | The image was built from a different base: rebuild from `container/base.env`'s digest; the Containerfile's first RUN step refuses a non-ROCm torch. |
| A build step says the GPU lock drifted | The base image or a constraint changed without review: regenerate the lock from a fresh `inspect-base` inventory, review the diff, commit. Never silence the check. |
| The container will not start: `cannot use /data/…` | The bind mounts are not owned by the user running the container (rootless Podman maps the container's root to it). The run helper creates them; if you made them by hand with another owner, fix the ownership. |
| Studio answers but the queue refuses jobs | Read the refusal: it names what holds the memory. `GET /api/memory` (`headroom_mb`, `others`). Do not lower a floor to make a job fit. |
| `401` from another device | The access key: `X-Studio-Key` header or `/?key=…` once. It lives in `$STRIX_DATA/studio/access-key`. |
| Video muxing fails on a codec | The image ships a pinned real ffmpeg (BtbN 9.1 GPL, `container/ffmpeg-pin.env`) with `libx264`/`libx265`; the smoke gate asserts them exactly. If a mux still fails, check `ffmpeg -hide_banner -encoders` inside the container and the pinned build's configure line. |

## Recorded image

The digest of the image CI published from this branch, with the run that
published it. Updated by hand from the workflow summary; the pull, run and
rollback commands above use exactly this reference.

- **Published image:** `ghcr.io/thejustinwalsh/imagination-studio-strix@sha256:b2ab91f69323678df952681e34a6bd13f51680c052739124a8e95324b3ac0409`
- **Tag:** `ghcr.io/thejustinwalsh/imagination-studio-strix:sha-6005cd0b29469cde1b3535c490e3cce1841a7b39`
- **Studio commit:** `6005cd0b29469cde1b3535c490e3cce1841a7b39` (`io.strix.studio-ref`). Includes audio-driven FastH3 and the EGL and GLES loaders for CPU pose analysis.
- **Platform:** `linux/amd64` (the published manifest is an OCI index; the amd64 child is `sha256:94b2dcbc3afb5cb4f5923e3a184239cddb0aa0dd0f6f6c45eac197f75f155ea7`)
- **Base image:** `docker.io/kyuz0/amd-strix-halo-comfyui@sha256:384aa1fe…` (full digest in `container/base.env`)
- **Publish run:** <https://github.com/thejustinwalsh/Imagination-Studio-Strix/actions/runs/52762048450> — verified runtime with the MediaPipe EGL and GLES loaders added. The publish workflow smoke-checks the built image and the pulled digest.
- **Package visibility:** public (anonymous pulls verified against the registry).
- **Previous image:** `ghcr.io/thejustinwalsh/imagination-studio-strix@sha256:fc82103a7bd64983a9674672610a6128ee4a74a48c8c6cfbd47d38e176645ed6`. This is also the verified runtime donor for this release.

To move to a newer build, run `.github/workflows/container.yml` (workflow_dispatch)
from the commit whose image you want, then replace the digest above and in the
commands with the one that run prints.

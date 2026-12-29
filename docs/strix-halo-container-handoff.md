# Strix Halo container implementation handoff

## Status — 10 December 2026 (published; GPU validation open)

Per the owner's instruction of 10 December 2026, the implementation now lives
on the repository's default branch `main`: the work was merged from
`setup/strix-halo-container-handoff` (a normal merge commit — no reset, no
force-push, every commit preserved; the branch is kept for reference). With the
workflow on the default branch, `workflow_dispatch` of
`.github/workflows/container.yml` works directly: it builds, smoke-checks and
publishes `ghcr.io/thejustinwalsh/imagination-studio-strix:sha-<commit>`, and
the verify job pulls the published digest back.

**The image is published and carries the real ffmpeg.** The first publish (run
48608965333, from `17e5b65`) was superseded by run 48626990849 (from `f1dd2c2`),
which adds the pinned ffmpeg (BtbN 9.1, `container/ffmpeg-pin.env`, SHA256-verified
at build time, libx264/libx265 gated exactly) the Studio's concat/Finish/HDR/line-art
paths need. Run 49173249468 (from `31f9355`) adds Blender and automatic
Graphics setup. Run 49179956146 (from `044c148`) adds persistent agent CLIs
and opt-in Agent access on a DNS hostname. Run 49339378200 (from `60e7e74`) adds the
optional workflow nodes, model aliases and Motion Previs bootstrap. Run 52604848770
(from `63475e3`) makes the audio-driven FastH3 path available on that verified runtime.
The current image is
`ghcr.io/thejustinwalsh/imagination-studio-strix@sha256:fc82103a…` (full reference,
tag and run link in `docs/strix-halo-container.md` "Recorded image"); the package is
public (anonymous pulls verified against the registry), and the run's verify job
pulled the digest back and re-ran the smoke check on the published artifact. The
specific-interface bind (`STRIX_PUBLISH=loopback|lan|<IPv4>`, a direct `-p` bind, no
proxy) is in the run helper. What remains is the GPU validation on the target host —
the only level this environment cannot run — which must also settle the torch/ROCm
7.15-vs-7.2 and AVX-512-speed questions.

The container path is implemented and CI-validated at the static and container
levels; no container or GPU test has run on hardware. What exists now:

- `container/`: the derived `Containerfile` (base pinned by digest in
  `container/base.env`, ComfyUI at the recipe's tested pin, dependency installs
  under constraints generated from the base image itself, post-install
  assertions), `.containerignore`/`.dockerignore`, the entrypoint
  (`imagination-studio`: seeds the prefix, links the inherited venv, writes
  `extra_model_paths.yaml`, sets the ROCm environment the login shell would,
  forwards signals, stops the queue's ComfyUI on the way out), the smoke check,
  the GPU check, the pure `podman-args.sh` command builder, the inventory and
  lock-check scripts.
- `scripts/strix-container-build.sh`, `scripts/strix-container-run.sh`:
  rootless Podman helpers (Docker fallback); the run helper publishes
  127.0.0.1:18081 by default and never touches 18080.
- `.github/workflows/container.yml`: static checks, a base-image inventory job
  (the record this document asks for), the build with its smoke check, and
  publish-on-`workflow_dispatch` with an immutable `sha-<commit>` tag plus a
  digest-verify job that pulls the published digest back and smoke-checks it.
- `tests/test_strix_container.py`: the pins, the ignore files, the dependency
  file (the torch stack may never appear in it), and the generated container
  command. `docs/strix-halo-container.md`: the operator documentation, with the
  pull/run/update/rollback commands and the three test levels kept apart.
- Credits: kyuz0's image and toolbox are in CREDITS.md and the page's Credits.

Not done yet: the GPU validation on the target host — the only level this
environment cannot run. The Cockpit decision is made: the native integration
ships as an experimental, version-pinned patch under `integrations/cockpit/`
(a registered `studio` backend for cockpit@4424ccf, proven by `git am` at the
pinned revision plus its command-policy and catalog tests; no hardware
validation, server maturity `experimental`). The standalone path remains the
supported one until the GPU validation passes.

The original preparation status follows.

---

Repository preparation only. No Containerfile, runtime integration, container build,
image publication, GPU test, or Cockpit implementation has been completed.

The implementation branch is `setup/strix-halo-container-handoff`. It starts at
SMF Works `rocm-round3`, commit `76a653d905bc5fd583486d854fc2f2c84f89d7e5`.
The existing fork `main` was left unchanged. Its documentation commits
`a3fbf68` and `94ca1b6` were cherry-picked onto this branch, preserving the
setup recipe and verification script without replacing the AMD runtime.
Do not reset or force-push `main`, and do not merge the implementation into it.

## Verified findings

- The [SMF Works README](https://github.com/smfworks/Imagination-Studio-by-keys-Wasserman/blob/main/README.md)
  recommends `rocm-round3` at `76a653d`; its default `main` lacks the port.
- `docs/rocm-setup-recipe.md`, retained from the fork's original `main`, recommends
  `rocm-final` at `869b45008df1b9ad8397e0363e65a09b304c1d74` and says its runtime
  matches `rocm-round3`, with updated documentation and an attention-default test.
  This difference is documented rather than silently changing the README's baseline.
- `scripts/app.sh` requires `$PREFIX/venv/bin/python`. When the source has no `.git`,
  it starts `app/server.py` directly; with a Git checkout it normally uses the
  source-updating launcher. Immutable images should use the direct server path.
- `spark/comfy.sh` requires `$PREFIX/ComfyUI`, writes logs and state under `$PREFIX`,
  installs Studio custom nodes at runtime, and owns ComfyUI's memory guard.
  ComfyUI is internal on `127.0.0.1:${SPARK_COMFY_PORT:-8190}`. Do not start
  another ComfyUI server or expose that internal port.
- The ROCm attention default is `--use-pytorch-cross-attention`. Setting
  `SPARK_COMFY_ARGS` replaces that default, so additional flags must retain it.
- The tested Studio ComfyUI pin is
  `b9b290e43f1eb379946dfeb013faf9bbefa1a618`, also in `oneshot-setup-cuda.sh`.
  The later H3-Image pin is not the tested baseline. Do not run CUDA installers.

## Candidate base image

The published stable reference resolved on 10 December 2026 using registry metadata:

```text
docker.io/kyuz0/amd-strix-halo-comfyui@sha256:384aa1fecef6a841832e0d5552949977330308d8c25e212a94f5e8dfcc061cae
```

This is a candidate, not a hardware-validated selection. It has not been pulled,
run, or inspected internally here. Record its actual Python, torch, HIP, ComfyUI,
and package inventory before deciding compatibility.

**Recorded 10 December 2026** (CI `inspect-base` run of that digest; the full
inventory is `container/base-image-inventory.txt`, the GPU-critical subset is
`container/gpu-packages.lock`): Fedora Linux 45; Python 3.13.14 in `/opt/venv`;
torch `2.14.0a0+rocm7.15.0a20260721` with HIP 7.15.0 and an arch list that
includes `gfx1151`; torchvision `0.29.0a0+rocm7.15...`, torchaudio
`2.11.0.2+rocm7.15...`, triton `3.8.0+git4774139f...`; the device scoping
packages `amd-torch-device-gfx1151` and `rocm-sdk-device-gfx1151`; the
inherited ComfyUI at `62b3c94bd45154f6486c7abf1b9efcacee96ea69` (not the
tested pin); ffmpeg 8.1.2 (ffmpeg-free: `libopenh264` and `aac`, no `libx264`).
The base image carries no `pgrep`, `pkill`, `ps`, `find`, `awk` or `diff`.

**Decision:** preserve the inherited optimized GPU packages (the Containerfile
pins them from the image itself, records them in `container/gpu-packages.lock`
and fails on drift); install the tested ComfyUI pin as a separate checkout
sharing the inherited venv; document the Python 3.13 / ROCm 7.15-alpha versus
the recipe's tested Python 3.12 / ROCm 7.2.4 as a difference, not an
equivalence. The derived image adds `procps-ng`, `findutils` and `gawk` for the
Studio's lifecycle, and the build avoids `diff(1)`. GPU validation on the
target host remains the open compatibility gate.

The reference source checkout was
`kyuz0/amd-strix-halo-comfyui-toolboxes@7e77f04c2926153fdb7265752192a1029503149f`.
Its Dockerfile uses Fedora rawhide, Python 3.13 in `/opt/venv`, TheRock multi-arch
torch/torchvision scoped to `device-gfx1151`, and ComfyUI in `/opt/ComfyUI`.
That checkout is not proof that the stable image was built from the same source.
The profile script sets `TORCH_ROCM_AOTRITON_ENABLE_EXPERIMENTAL=1` and
`TORCH_BLAS_PREFER_HIPBLASLT=1`; a non-login container entrypoint must deliberately
handle needed settings. Do not enable PyTorch TunableOp.

Studio's recipe instead tested Python 3.12 and ROCm 7.2.4. Compatibility must be
checked; do not silently treat these environments as equivalent. Prefer preserving
the inherited optimized GPU packages. Constrain every later dependency install
and assert their versions and HIP support remain unchanged.

If inherited ComfyUI differs from the tested pin, either prove compatible reuse
or install a separate pinned ComfyUI checkout sharing the inherited GPU Python
environment. Only the Studio queue may manage the selected instance. Account for
runtime writes, custom-node copies, log rotation, and non-root permissions.

## Cockpit support boundary

Inspected source:
`kyuz0/ai-toolbox-cockpit@4424ccff6a4e0d842315723c731ce259fb883da7`.

The [architecture contract](https://github.com/kyuz0/ai-toolbox-cockpit/blob/4424ccff6a4e0d842315723c731ce259fb883da7/docs/ARCHITECTURE.md)
requires a registered Python backend and catalog/schema changes. Current source
registers backends in `ai_toolbox_cockpit/backends/registry.py`; `__init__.py`
re-exports it lazily. There is no registered Imagination Studio backend and no
documented arbitrary executable JSON or external entry-point plugin hook.
Do not present the existing ComfyUI panel as Studio integration: it launches an
independent server and bypasses Studio scheduling.

Implement standalone Podman first. If native Cockpit support is included, prepare
a version-pinned, reviewable patch under `integrations/cockpit/` with backend-owned
UI, pure command builder, schema/catalog/registry changes, and tests against a
separate Cockpit checkout. Do not mutate the user's installed Cockpit. Keep server
support experimental until real hardware validation, and document installation
and removal. If that cannot be completed, clearly document the unsupported UI
integration and the working standalone path.

## Work to finish

1. Read `AGENTS.md`, `STUDIO-AGENT.md`, this document, and the ROCm recipe.
2. Add a pinned derived Containerfile, `.containerignore`, reproducible dependency
   inputs, build/run scripts, smoke checks, and operator documentation.
3. Support Linux amd64, rootless Podman, `/dev/kfd`, `/dev/dri`, supplementary
   device groups (`--group-add keep-groups` with crun), configurable host/port,
   and persistent models, HF cache, Studio projects/media, logs, and writable
   backend state. Avoid privileged mode, host ROCm, and model weights in images.
   Validate Distrobox separately; preserving a bash CMD may be necessary for its
   lifecycle, with Studio exposed as an explicit command.
4. Handle signals and cleanly stop Studio-owned child processes and guards.
   Preserve access-key protection, memory admission, and runtime floors.
5. Add CI for static checks and image builds. Publish the final Linux amd64 image
   to `ghcr.io/thejustinwalsh/imagination-studio-strix` using GitHub Actions with
   `packages: write`. Support manual dispatch from the feature branch before
   merge, publish immutable commit tags, and record the resulting digest.
   Public anonymous pulls require the GHCR package visibility to be public;
   otherwise document least-privilege read authentication without logging secrets.
6. Check the first build through completion and test pulling the actual published
   digest. Provide exact remote `podman pull` and run instructions using that
   digest, not an assumed `latest`. No image has been published yet.
7. Test command generation, dependency protection, non-root writes, persistence,
   signal cleanup, and access controls. On the target GPU host, verify HIP and
   gfx1151, API startup, and one small render through Studio's job queue. Separate
   CPU/static, image-build, and real GPU results; report failures and unavailable
   checks honestly. Never label upstream measurements as new results.
8. Work on a branch, push reviewable commits, and do not merge. Update credits
   for reused tools as required by the repository instructions.

The target is a Linux MS-S1 MAX with Ryzen AI Max+ 395 / Radeon 8060S (`gfx1151`),
128 GiB unified memory, Ubuntu 26.04, rootless Podman, Distrobox, and Cockpit.
An existing service uses port 18080; leave it untouched. The proposed Studio port
is 18081. GPU memory is shared with other workloads; preserve the queue's checks.

## Verification limits at setup

The setup host is macOS arm64 with no local Podman executable. No Linux container
or GPU workload was started. Registry manifest inspection establishes only that
the candidate image reference resolves. Preparation checks should confirm the
AMD baseline is an ancestor, copied runtime files match that baseline, preserved
documentation matches the original fork, and `main` is unchanged.

For any later local development or verification server, load and follow the
`portless-dev-servers` skill and route it through Portless HTTPS. Do not add
Portless as a required product dependency solely for local agent verification.

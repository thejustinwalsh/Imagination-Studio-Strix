#!/usr/bin/env bash
# Read-only check of an Imagination Studio install on AMD Strix Halo (ROCm, Linux) against
# docs/rocm-setup-recipe.md. It changes nothing: no installs, no jobs queued, no service restarted, no root.
# Each line is PASS, WARN or FAIL; the exit status is 1 when anything FAILs.
#
#   bash scripts/verify-rocm-recipe.sh            # defaults below, as in the recipe
#   PREFIX=... SPARK_MODELS=... STUDIO_URL=... bash scripts/verify-rocm-recipe.sh
set -u
PREFIX="${PREFIX:-$HOME/.local/opt/tensorfold-studio}"
SPARK_MODELS="${SPARK_MODELS:-$HOME/spark-studio-models}"
DRAMA3="${DRAMA3_CUDA_MODEL:-$HOME/models/drama-3}"
STUDIO_URL="${STUDIO_URL:-http://127.0.0.1:7870}"
CLONE="${CLONE:-$(cd "$(dirname "$0")/.." && pwd)}"
COMFY_PIN="b9b290e43f1eb379946dfeb013faf9bbefa1a618"
GTT_MIN=$((96 * 1024 * 1024 * 1024))
PY="$PREFIX/venv/bin/python"
fails=0; warns=0
pass() { printf 'PASS  %s\n' "$*"; }
warn() { printf 'WARN  %s\n' "$*"; warns=$((warns + 1)); }
fail() { printf 'FAIL  %s\n' "$*"; fails=$((fails + 1)); }
section() { printf '\n== %s\n' "$*"; }

section "GPU and ROCm"
if [ -r /opt/rocm/.info/version ]; then
  v=$(cat /opt/rocm/.info/version); case "$v" in 7.2.*) pass "ROCm $v in /opt/rocm";; *) warn "ROCm $v (the recipe was tested on 7.2.4)";; esac
else fail "no /opt/rocm/.info/version: ROCm not installed where the recipe expects it"; fi
if command -v rocminfo >/dev/null 2>&1 || [ -x /opt/rocm/bin/rocminfo ]; then
  r=$( (command -v rocminfo >/dev/null && rocminfo || /opt/rocm/bin/rocminfo) 2>/dev/null)
  if printf '%s' "$r" | grep -q gfx1151; then pass "rocminfo lists gfx1151 ($(printf '%s' "$r" | grep -m1 'Marketing Name' | grep -v -i cpu | sed 's/.*: *//'))"
  elif printf '%s' "$r" | grep -q 'gfx'; then warn "rocminfo lists $(printf '%s' "$r" | grep -o 'gfx[0-9a-f]*' | sort -u | tr '\n' ' '), not gfx1151 (untested)"
  else fail "rocminfo lists no GPU agent"; fi
else fail "rocminfo not found"; fi
if [ -r /dev/kfd ] && [ -w /dev/kfd ]; then pass "/dev/kfd is readable and writable by $(id -un)"; else fail "/dev/kfd not accessible: add $(id -un) to the video and render groups"; fi

section "Kernel memory pool (GTT)"
cmd=$(cat /proc/cmdline)
case " $cmd " in *" amdgpu.gttsize=98304 "*) pass "amdgpu.gttsize=98304 on the kernel command line";; *) warn "amdgpu.gttsize=98304 is not on the kernel command line";; esac
case " $cmd " in *" ttm.pages_limit=25165824 "*) pass "ttm.pages_limit=25165824 on the kernel command line";; *) warn "ttm.pages_limit=25165824 is not on the kernel command line";; esac
gtt=0; vram=0
for d in /sys/class/drm/card*/device; do
  [ -r "$d/mem_info_gtt_total" ] || continue
  g=$(cat "$d/mem_info_gtt_total"); [ "$g" -gt "$gtt" ] && gtt=$g && vram=$(cat "$d/mem_info_vram_total" 2>/dev/null || echo 0)
done
if [ "$gtt" -ge "$GTT_MIN" ]; then pass "GTT $((gtt / 1073741824)) GiB (needs 96); VRAM carve-out $((vram / 1073741824)) GiB"
else fail "GTT $((gtt / 1073741824)) GiB: FastH3 needs about 80 GB; set the kernel parameters above (root, reboot)"; fi

section "Python, torch and ComfyUI"
if [ -x "$PY" ]; then
  t=$("$PY" -c 'import torch,sys; print(torch.__version__, torch.version.hip, torch.cuda.is_available() and torch.cuda.get_device_name(0)); print(sys.version.split()[0])' 2>/dev/null)
  tv=$(printf '%s' "$t" | head -1); pyv=$(printf '%s' "$t" | tail -1)
  case "$pyv" in 3.12.*) pass "venv Python $pyv";; *) warn "venv Python $pyv (the recipe uses 3.12)";; esac
  case "$tv" in *+rocm*" "None*) fail "torch $tv: no HIP version";; *+rocm*False) fail "torch $tv: no GPU visible";; *+rocm*) pass "torch $tv";; *) fail "torch '$tv' is not a ROCm build (a later pip install may have replaced it; see the recipe's constraints file)";; esac
  [ -f "$PREFIX/rocm-constraints.txt" ] && pass "constraints file $PREFIX/rocm-constraints.txt" || warn "no $PREFIX/rocm-constraints.txt: a later install could swap torch for a CUDA or CPU build"
else fail "no venv python at $PY"; fi
if [ -d "$PREFIX/ComfyUI/.git" ]; then
  c=$(git -C "$PREFIX/ComfyUI" rev-parse HEAD 2>/dev/null)
  [ "$c" = "$COMFY_PIN" ] && pass "ComfyUI at the pinned ${COMFY_PIN:0:8}" || warn "ComfyUI at ${c:0:8}, not the pinned ${COMFY_PIN:0:8}"
  y="$PREFIX/ComfyUI/extra_model_paths.yaml"
  if [ -f "$y" ] && grep -q "$SPARK_MODELS" "$y"; then pass "extra_model_paths.yaml points at $SPARK_MODELS"; else fail "extra_model_paths.yaml missing or not pointing at $SPARK_MODELS"; fi
else fail "no ComfyUI checkout at $PREFIX/ComfyUI"; fi

section "Models"
need() { if [ -s "$1" ]; then pass "$2 ($(du -h "$1" | cut -f1))"; else fail "$2 missing: $1"; fi; }
want() { if [ -s "$1" ]; then pass "$2 ($(du -h "$1" | cut -f1))"; else warn "$2 not installed (optional): $1"; fi; }
need "$SPARK_MODELS/FastH3-Comfy/diffusion_models/fastvideo_fasth3_8step_v2_pruned_bf16.safetensors" "FastH3 transformer"
need "$SPARK_MODELS/FastH3-Comfy/text_encoders/qwen3vl_32b_minimax_h3_int8_convrot.safetensors" "FastH3 text encoder"
need "$SPARK_MODELS/FastH3-Comfy/vae/minimax_h3_video_vae_int8_convrot.safetensors" "FastH3 video VAE"
need "$SPARK_MODELS/FastH3-Comfy/vae/minimax_h3_audio_vae_fp32.safetensors" "FastH3 audio VAE"
if ls "$SPARK_MODELS"/Qwen-Image-2.1-Comfy/*/*.safetensors >/dev/null 2>&1; then pass "Qwen-Image 2.1 ($(du -sh "$SPARK_MODELS/Qwen-Image-2.1-Comfy" | cut -f1))"; else fail "Qwen-Image 2.1 missing under $SPARK_MODELS/Qwen-Image-2.1-Comfy"; fi
want "$SPARK_MODELS/MiniMax-Music3-Comfy/diffusion_models/minimax_music3_dit_fp16.safetensors" "MiniMax Music 3 DiT"
want "$DRAMA3/codec.pth" "Fish Audio Drama 3 codec"
if [ -d "$DRAMA3" ] && find "$DRAMA3" -name '*.incomplete' | grep -q .; then fail "Drama 3 has .incomplete files: the download did not finish"; fi

section "Studio clone and service"
if git -C "$CLONE" rev-parse >/dev/null 2>&1; then
  b=$(git -C "$CLONE" rev-parse --abbrev-ref HEAD); h=$(git -C "$CLONE" rev-parse --short HEAD)
  pass "clone $CLONE on $b @ $h"
  [ -z "$(git -C "$CLONE" status --porcelain --untracked-files=no)" ] && pass "clone has no local edits" || warn "clone has local edits"
  for f in spark/studio_rocm/__init__.py; do [ -f "$CLONE/$f" ] && pass "has $f (#314)" || fail "no $f: the ROCm fixes (#314) are not in this clone"; done
  grep -q 'torch.version.hip' "$CLONE/spark/comfy.sh" && pass "comfy.sh picks PyTorch attention on a ROCm torch (#307)" || fail "comfy.sh has no ROCm attention default (#307)"
else fail "$CLONE is not a git clone"; fi
if systemctl --user is-active --quiet imagination-studio.service 2>/dev/null; then pass "imagination-studio.service is active"
else warn "imagination-studio.service is not active (the API checks below will fail)"; fi
envs=$(systemctl --user show imagination-studio.service -p Environment 2>/dev/null)
case "$envs" in *SPARK_COMFY_ARGS*) warn "the unit sets SPARK_COMFY_ARGS: with a ROCm torch leave it unset";; esac
case "$envs" in *PYTORCH_TUNABLEOP*) fail "the unit sets PYTORCH_TUNABLEOP_*: TunableOp changed the picture on this GPU; remove it";; *) pass "no TunableOp in the unit";; esac
cp=$(pgrep -f 'main.py --listen 127.0.0.1 --port 8190' | head -1)
if [ -n "$cp" ]; then
  if tr '\0' '\n' < "/proc/$cp/environ" 2>/dev/null | grep -q '^PYTORCH_TUNABLEOP_ENABLED=1'; then fail "the running ComfyUI (pid $cp) has PYTORCH_TUNABLEOP_ENABLED=1"; else pass "running ComfyUI (pid $cp) has no TunableOp"; fi
  tr '\0' ' ' < "/proc/$cp/cmdline" | grep -q -- '--use-pytorch-cross-attention' && pass "ComfyUI runs with --use-pytorch-cross-attention" || fail "ComfyUI is not using --use-pytorch-cross-attention"
else pass "ComfyUI not running (it starts on demand)"; fi

section "Studio API"
api() { curl -s -m 5 "$STUDIO_URL$1"; }
s=$(api /api/state)
if [ -n "$s" ]; then
  lbl=$(printf '%s' "$s" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("platform_label",""), "|", d.get("engine",""), "|", d.get("version",""))' 2>/dev/null)
  case "$lbl" in ROCM*) pass "/api/state: $lbl";; *) fail "/api/state platform is not ROCm: $lbl";; esac
  v=$(api /api/voice/state | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("backend"), d.get("available"))' 2>/dev/null)
  case "$v" in "rocm True") pass "voice: rocm, available";; *) warn "voice: $v (needs #312 and Drama 3)";; esac
  m=$(api /api/music/state | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("route"), d.get("available"), d.get("label"))' 2>/dev/null)
  case "$m" in "comfy True"*) pass "music: $m";; *) warn "music: $m";; esac
  # the latest finished jobs: their logs must name the ROCm engine, and a clip sparse attention 0.8 (#316, #318)
  jobs_json=$(mktemp); api /api/jobs > "$jobs_json"
  out=$(python3 - "$jobs_json" <<'PYEOF'
import json, sys
jobs = json.load(open(sys.argv[1]))
seen = {}
for j in sorted(jobs, key=lambda j: j.get("finished") or 0, reverse=True):
    if j.get("status") == "done" and j.get("kind") in ("video", "long") and j["kind"] not in seen:
        seen[j["kind"]] = j
if not seen:
    print("WARN  no finished clip in the queue (it starts empty when the service restarts): queue one (recipe section 7) and run this again")
for kind, j in seen.items():
    log = j.get("log") or ""
    ok = "engine: rocm" in log or '"engine": "rocm"' in log
    sparse = "sparse attention 0.8" in log
    print(("PASS" if ok else "FAIL") + f"  latest {kind} {j['id']}: its log names the rocm engine" + ("" if ok else " (#316 missing?)"))
    print(("PASS" if sparse else "WARN") + f"  latest {kind} {j['id']}: sparse attention 0.8" + ("" if sparse else " (dense: drafts come out dark without #318)"))
PYEOF
)
  rm -f "$jobs_json"
  [ -n "$out" ] && printf '%s\n' "$out"
  fails=$((fails + $(printf '%s\n' "$out" | grep -c '^FAIL')))
  warns=$((warns + $(printf '%s\n' "$out" | grep -c '^WARN')))
else fail "no answer from $STUDIO_URL/api/state"; fi

section "Heat and memory now"
edge=""; tctl=""
for h in /sys/class/hwmon/hwmon*; do
  case "$(cat "$h/name" 2>/dev/null)" in
    amdgpu) [ -r "$h/temp1_input" ] && edge=$(( $(cat "$h/temp1_input") / 1000 ));;
    k10temp) [ -r "$h/temp1_input" ] && tctl=$(( $(cat "$h/temp1_input") / 1000 ));;
  esac
done
zone=""; for z in /sys/class/thermal/thermal_zone*; do t=$(( $(cat "$z/temp" 2>/dev/null || echo 0) / 1000 )); [ -z "$zone" ] || [ "$t" -gt "${zone%% *}" ] && zone="$t $(cat "$z/type") ($(basename "$z"))"; done
if [ -n "$edge" ]; then
  if [ "$edge" -ge 85 ]; then warn "GPU edge ${edge} °C: at or over 85, let it cool before a long job"; else pass "GPU edge ${edge} °C"; fi
else warn "no amdgpu edge sensor found"; fi
[ -n "$tctl" ] && { [ "$tctl" -ge 95 ] && warn "Tctl ${tctl} °C" || pass "Tctl ${tctl} °C"; }
[ -n "$zone" ] && pass "hottest ACPI zone ${zone%% *} °C (${zone#* }): the Studio's pre-start wait reads this one"
avail=$(awk '/MemAvailable/ {print int($2/1024)}' /proc/meminfo)
floor=$(awk '/MemTotal/ {print int($2/1024/10)}' /proc/meminfo)
if [ "$avail" -gt $((floor * 6)) ]; then pass "MemAvailable ${avail} MB (floor ${floor} MB; a clip needs about 76 GB)"
elif [ -n "$cp" ]; then pass "MemAvailable ${avail} MB with ComfyUI's models loaded (reused by the next job; bash spark/comfy.sh stop frees them)"
else warn "MemAvailable ${avail} MB with ComfyUI stopped: another program holds memory; a FastH3 clip needs about 76 GB"; fi

printf '\n%s failed, %s warnings\n' "$fails" "$warns"
[ "$fails" -eq 0 ]

#!/usr/bin/env bash
# Verify this machine can run the course exercises, and say which track it is.
#
# Run this before Chapter 1, and again before a module that needs the pre-seeded
# images. It changes nothing: it only reports. It never pulls an image.
#
# Usage:
#   ./scripts/check-environment.sh
#   ./scripts/check-environment.sh --expect-offline
#
# --expect-offline  treat a missing offline environment as a problem instead of a
#                   warning. Module exercises pass it. Run without it when you are
#                   setting up your own machine before the models are pre-seeded.
# -h, --help        show this text
#
# Findings come in two kinds. A problem blocks: the script exits 1. A warning
# informs and the script still exits 0. A TRACK_ID that disagrees with the
# machine is a problem.
#
# What it checks beyond the basics, and why each one is here:
#   The container runtime must be crun. The group preserving flag the rootless GPU
#   recipe needs is not available on runc.
#   Every container image the course pins for your track must already be on the
#   machine. A room of participants pulling the same image in the same minute hits
#   the registry rate limit, so a missing image is reported for you to pre-seed.
#   The GPU must be visible from inside a container. A device query that works on
#   the host does not prove that.
#   HSA_OVERRIDE_GFX_VERSION must be unset. A stale value makes a container report
#   the wrong GPU architecture.
#   Any LLAMA_ARG_ variable in your shell silently overrides the matching flag in
#   an exercise, so each one is reported.
#   Ports 8080 and 9931 must be free. The engine's default port changed to 9931.
#
# Honest status of the Track A path: it was written on 2026-12-27 from the vendor
# documentation as summarised in the project research, and has never been run. No
# NVIDIA machine was available. On Track A no container image is pinned yet, so the
# image and passthrough checks report that and check nothing. Treat that branch as
# unverified.

# How it works, for whoever maintains it.
#
# An empty pinned image list is a finding, never a pass. The generated models.env
# defines the IMAGE_ variables only inside the arm for the matching track, and no
# Track A image is pinned, so on cuda the list is empty and a loop over it would
# finish having checked nothing and look like success. This script reports the
# emptiness instead: a warning on cuda, a problem on strix, where emptiness means
# the generated file is stale or the manifest lost its images. In both cases the
# passthrough check is skipped with that reason, and no image is claimed checked.
#
# The passthrough check tries two forms of the device argument and reports which
# one worked: the whole device directory, then a single render node. The upstream
# documentation and the field notes disagree about which is right, so neither is
# hard coded as correct. The first container that lists a device wins.
#
# The architecture check reads the backend shared library, libggml-hip.so, inside
# a ROCm image. It does NOT read libllama.so.1: that library carries no
# architecture string, so grepping it reports a working image as unsupported.
# Measured on real hardware 2026-12-28: 235 matches for the target in
# libggml-hip.so.1.3.0 and 0 in libllama.so.1 in the same image. The server binary
# is a small shim and would report nothing either. It only runs for ROCm images: a
# Vulkan image carries no GPU architecture string, because the driver compiles for
# the chip. The check reads strings, so it can miss. It is a warning, and the
# passthrough check is the one that decides.
#
# Seams for the test suite. COURSE_SYSROOT prefixes every absolute system path that
# is read (/etc, /proc, /dev, /sys, and the ROCm install under /opt) and defaults
# to empty. COURSE_MODELS_ENV names the generated environment file.
# COURSE_MODEL_CACHE names the cache. Commands are found through PATH.
#
# models.env is sourced in a subshell with TRACK_ID set, never executed: it reads
# TRACK_ID with a set-or-fail expansion and returns, rather than exits, on an
# unknown value.

set -uo pipefail

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

SYSROOT="${COURSE_SYSROOT:-}"
OS_RELEASE="$SYSROOT/etc/os-release"
MEMINFO="$SYSROOT/proc/meminfo"
KFD_NODE="$SYSROOT/dev/kfd"
KFD_CLASS="$SYSROOT/sys/class/kfd"
DEV_DRI="$SYSROOT/dev/dri"
TTM_PAGES="$SYSROOT/sys/module/ttm/parameters/pages_limit"
DRM_CLASS="$SYSROOT/sys/class/drm"
KSM_RUN="$SYSROOT/sys/kernel/mm/ksm/run"
ROCMINFO="$SYSROOT/opt/rocm/bin/rocminfo"
CACHE_DIR="${COURSE_MODEL_CACHE:-/srv/course-models}"
MODELS_ENV="${COURSE_MODELS_ENV:-$REPO_ROOT/models.env}"

EXPECT_OFFLINE=0

usage() { sed -n '2,/^$/p' "$SELF" | sed '$d' | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --expect-offline) EXPECT_OFFLINE=1; shift ;;
    -h|--help)        usage 0 ;;
    *) { echo "unknown argument: $1"; echo; usage 2; } >&2 ;;
  esac
done

ok()   { printf '  \033[32mok\033[0m    %s\n' "$1"; }
warn() { printf '  \033[33mwarn\033[0m  %s\n' "$1"; WARNINGS=$((WARNINGS+1)); }
bad()  { printf '  \033[31mfail\033[0m  %s\n' "$1"; FAILURES=$((FAILURES+1)); }
skip() { printf '  skip  %s\n' "$1"; }

WARNINGS=0
FAILURES=0
DETECTED_TRACK=""

gib() { echo $(( $1 / 1073741824 )); }

echo
echo "Self-Hosted AI on Linux: environment check"
echo "=========================================="
echo
echo "System"

if [ -r "$OS_RELEASE" ]; then
  # shellcheck disable=SC1090
  . "$OS_RELEASE"
  if [ "${ID:-}" = "ubuntu" ] && [ "${VERSION_ID:-}" = "26.04" ]; then
    ok "distribution: $PRETTY_NAME"
  else
    warn "distribution: ${PRETTY_NAME:-unknown}. Exercises were verified on Ubuntu 26.04 LTS."
  fi
else
  warn "cannot read $OS_RELEASE"
fi

KERNEL=$(uname -r)
ok "kernel: $KERNEL"

MEM_KB=$(awk '/MemTotal/ {print $2}' "$MEMINFO" 2>/dev/null)
MEM_KB="${MEM_KB:-0}"
TOTAL_RAM_GB=$(( MEM_KB / 1048576 + (MEM_KB % 1048576 >= 524288 ? 1 : 0) ))
if [ "$TOTAL_RAM_GB" -ge 24 ]; then
  ok "memory: ${TOTAL_RAM_GB} GB"
else
  warn "memory: ${TOTAL_RAM_GB} GB. Some exercises will not fit."
fi

echo
echo "Hardware track"

if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi >/dev/null 2>&1; then
  GPU_NAME=$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -1)
  VRAM_MB=$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null | head -1)
  DETECTED_TRACK="cuda"
  ok "NVIDIA GPU: ${GPU_NAME} (${VRAM_MB} MB VRAM)"
  ok "detected track: cuda (Track A)"
elif [ -e "$KFD_NODE" ] && [ -d "$KFD_CLASS" ]; then
  DETECTED_TRACK="strix"
  GFX=$( { "$ROCMINFO" 2>/dev/null || rocminfo 2>/dev/null; } | awk '/gfx/ {print $2; exit}' )
  ok "AMD GPU present: compute device node${GFX:+, ${GFX}}"
  ok "detected track: strix (Track B)"
else
  bad "no supported GPU found. Expected an NVIDIA GPU (Track A) or an AMD compute device (Track B)."
fi

if [ -n "${TRACK_ID:-}" ]; then
  if [ -n "$DETECTED_TRACK" ] && [ "$TRACK_ID" != "$DETECTED_TRACK" ]; then
    bad "TRACK_ID is set to '$TRACK_ID' but this machine looks like '$DETECTED_TRACK'."
  else
    ok "TRACK_ID=$TRACK_ID"
  fi
else
  warn "TRACK_ID is not set. Run: export TRACK_ID=${DETECTED_TRACK:-cuda}"
fi

# On an APU, GPU memory comes out of system RAM as GTT. The ceiling that matters is
# the GTT ceiling, not a VRAM figure.
if [ "$DETECTED_TRACK" = "strix" ]; then
  echo
  echo "Shared memory (unified memory only)"

  CEILING_BYTES=0
  if [ -r "$TTM_PAGES" ]; then
    PAGES=$(cat "$TTM_PAGES")
    CEILING_BYTES=$(( PAGES * 4096 ))
    ok "GTT ceiling: $(gib "$CEILING_BYTES") GiB"
  else
    warn "cannot read the TTM GTT ceiling. Chapter 2 covers setting it."
  fi

  GTT_TOTAL_FILE=""
  for f in "$DRM_CLASS"/card*/device/mem_info_gtt_total; do
    [ -r "$f" ] && { GTT_TOTAL_FILE="$f"; break; }
  done
  if [ -n "$GTT_TOTAL_FILE" ]; then
    GTT_TOTAL=$(cat "$GTT_TOTAL_FILE")
    GTT_USED=$(cat "${GTT_TOTAL_FILE%total}used" 2>/dev/null || echo 0)
    ok "shared memory in bytes: total $GTT_TOTAL, used $GTT_USED, headroom $(( GTT_TOTAL - GTT_USED )) ($(gib "$GTT_TOTAL") GiB total, $(gib $(( GTT_TOTAL - GTT_USED ))) GiB free)"
    CEILING_BYTES="$GTT_TOTAL"
  else
    warn "cannot read the shared memory totals under the drm device, so headroom was not checked"
  fi

  # A ceiling well below the machine's memory means models sized for the whole
  # machine will not fit. The default sits near half of memory, which is the case
  # worth knowing about before Chapter 2.
  if [ "$CEILING_BYTES" -gt 0 ] && [ "$MEM_KB" -gt 0 ] && [ $(( CEILING_BYTES * 4 )) -lt $(( MEM_KB * 1024 * 3 )) ]; then
    warn "shared memory ceiling is $(gib "$CEILING_BYTES") GiB on a machine with ${TOTAL_RAM_GB} GB of host memory, so the GPU can only use part of it. Read the memory budget table in the course materials and size every context by arithmetic before you load a model."
  fi

  if [ -r "$KSM_RUN" ]; then
    KSMTUNED=""
    if command -v systemctl >/dev/null 2>&1; then
      KSMTUNED=", ksmtuned $(systemctl is-enabled ksmtuned 2>/dev/null || true)"
    fi
    ok "page merging (ksm): run=$(cat "$KSM_RUN")${KSMTUNED}. Reported only."
  else
    ok "page merging (ksm): not available on this kernel"
  fi
fi

echo
echo "Tools"

for tool in python3 git curl; do
  if command -v "$tool" >/dev/null 2>&1; then
    ok "$tool: $(command -v "$tool")"
  else
    bad "$tool not found"
  fi
done

HAVE_PODMAN=0
if command -v podman >/dev/null 2>&1; then
  HAVE_PODMAN=1
  ok "podman: $(podman --version 2>/dev/null)"
elif command -v docker >/dev/null 2>&1; then
  ok "docker: $(docker --version 2>/dev/null)"
else
  bad "neither podman nor docker found. Several chapters need one."
fi

echo
echo "Containers"

# The generated file is sourced in a subshell with TRACK_ID set. Any IMAGE_
# variable already in this shell is cleared first so it cannot be mistaken for a
# pin. One NAME=reference pair per line.
read_images() {
  (
    for v in $(compgen -v IMAGE_); do unset "$v"; done
    TRACK_ID="$1"
    # shellcheck disable=SC1090
    . "$MODELS_ENV" > /dev/null || exit 3
    for v in $(compgen -v IMAGE_); do printf '%s=%s\n' "$v" "${!v}"; done
  )
}

# Try one container run that lists the devices the engine can see. A device line
# in the output is required, because the engine exits 0 with an empty list too.
lists_a_device() {
  local out
  out="$("$@" 2>&1)" || return 1
  printf '%s\n' "$out" | grep -qE '^[[:space:]]+[A-Za-z]'
}

if [ "$HAVE_PODMAN" -eq 0 ]; then
  warn "podman was not found, so the container runtime, the pinned images and device passthrough were not checked"
else
  RUNTIME="$(podman info --format '{{.Host.OCIRuntime.Name}}' 2>/dev/null)"
  case "$RUNTIME" in
    crun) ok "container runtime: crun" ;;
    "")   warn "could not ask podman which container runtime it uses" ;;
    *)    bad "container runtime is $RUNTIME, not crun. The rootless GPU recipe uses --group-add keep-groups, and that flag needs crun. Install crun and make it the runtime before the exercises." ;;
  esac

  IMAGE_PAIRS=""
  IMAGES_OK=0
  if [ -z "$DETECTED_TRACK" ]; then
    skip "pinned images: the track is unknown because no supported GPU was found"
  elif [ ! -r "$MODELS_ENV" ]; then
    bad "cannot read $MODELS_ENV, so the pinned images are unknown"
  elif ! IMAGE_PAIRS="$(read_images "$DETECTED_TRACK")"; then
    bad "could not read the image pins from $MODELS_ENV for track $DETECTED_TRACK"
    IMAGE_PAIRS=""
  else
    N_IMAGES=0
    PRESENT_ROCM=""
    PRESENT_ANY=""
    while IFS= read -r pair; do
      [ -n "$pair" ] || continue
      name="${pair%%=*}"
      ref="${pair#*=}"
      N_IMAGES=$((N_IMAGES + 1))
      if podman image exists "$ref" >/dev/null 2>&1; then
        ok "image present: $ref"
        [ -n "$PRESENT_ANY" ] || PRESENT_ANY="$ref"
        case "$name" in *ROCM*) [ -n "$PRESENT_ROCM" ] || PRESENT_ROCM="$ref" ;; esac
      else
        bad "image missing: $ref. It has to be pre-seeded before the course. This script never pulls."
      fi
    done <<< "$IMAGE_PAIRS"
    if [ "$N_IMAGES" -eq 0 ]; then
      if [ "$DETECTED_TRACK" = "strix" ]; then
        bad "no container image is pinned for track strix. The generated environment file defines no IMAGE_ variable on this track, so it is stale or the manifest lost its images. Regenerate it with scripts/models.py."
      else
        warn "the Track A container image is not pinned yet, so no image was checked. It gets pinned when the NVIDIA 24GB lab image is built, which waits for that hardware."
      fi
    else
      IMAGES_OK=1
    fi
  fi

  # Passthrough, the check a host side query cannot replace.
  if [ "$IMAGES_OK" -eq 0 ]; then
    if [ -n "$DETECTED_TRACK" ]; then
      skip "container passthrough: no image was checked because the image list is empty or unreadable"
    fi
  elif [ -z "${PRESENT_ANY:-}" ]; then
    skip "container passthrough: none of the pinned images is present locally, and this script never pulls"
  else
    PROBE_IMAGE="${PRESENT_ROCM:-$PRESENT_ANY}"
    if [ "$DETECTED_TRACK" = "strix" ]; then
      RENDER_NODE=""
      for n in "$DEV_DRI"/renderD*; do [ -e "$n" ] && { RENDER_NODE="$n"; break; }; done
      if lists_a_device podman run --rm --group-add keep-groups --security-opt seccomp=unconfined --device "$KFD_NODE" --device "$DEV_DRI" "$PROBE_IMAGE" llama-server --list-devices; then
        ok "container passthrough: the engine lists a GPU with the directory form of the device argument"
      elif [ -n "$RENDER_NODE" ] && lists_a_device podman run --rm --group-add keep-groups --security-opt seccomp=unconfined --device "$KFD_NODE" --device "$RENDER_NODE" "$PROBE_IMAGE" llama-server --list-devices; then
        ok "container passthrough: the engine lists a GPU with the render node form of the device argument"
      else
        bad "container passthrough failed: the engine listed no GPU inside $PROBE_IMAGE with the directory form or the render node form of the device argument."
      fi
    else
      if lists_a_device podman run --rm --device nvidia.com/gpu=all "$PROBE_IMAGE" llama-server --list-devices; then
        ok "container passthrough: the engine lists a GPU with the CDI device argument"
      else
        bad "container passthrough failed: the engine listed no GPU inside $PROBE_IMAGE with the CDI device argument."
      fi
    fi
  fi

  # The architecture, read from the shared library and never the server binary.
  if [ "$IMAGES_OK" -eq 1 ] && [ "$DETECTED_TRACK" = "strix" ] && [ -n "${PRESENT_ROCM:-}" ]; then
    TARGET="${GFX:-gfx1151}"
    if podman run --rm --entrypoint sh "$PRESENT_ROCM" -c 'for f in $(find / -xdev -name "libggml-hip.so*" -type f 2>/dev/null); do grep -qa "$1" "$f" && exit 0; done; exit 1' sh "$TARGET" >/dev/null 2>&1; then
      ok "architecture: $TARGET is present in libggml-hip.so inside $PRESENT_ROCM"
    else
      warn "architecture: $TARGET was not found in libggml-hip.so inside $PRESENT_ROCM. This reads strings and can miss, so the passthrough result above decides."
    fi
  fi
fi

echo
echo "Environment"

if [ -n "${HSA_OVERRIDE_GFX_VERSION:-}" ]; then
  bad "HSA_OVERRIDE_GFX_VERSION is set to ${HSA_OVERRIDE_GFX_VERSION}. A stale value makes a container report the wrong architecture. Run: unset HSA_OVERRIDE_GFX_VERSION"
else
  ok "no GPU architecture override is set"
fi

STRAY=0
for v in $(compgen -e LLAMA_ARG_); do
  [ "$v" = "LLAMA_ARG_OFFLINE" ] && continue
  STRAY=1
  warn "$v is set in this shell. It silently overrides the matching flag in every exercise, and the command line you read will not show it. Unset it unless you set it on purpose."
done
[ "$STRAY" -eq 0 ] && ok "no engine variable overrides are set"

OFFLINE_MISSING=""
for pair in HF_HUB_OFFLINE=1 LLAMA_ARG_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1 DO_NOT_TRACK=1 HF_HUB_DISABLE_UPDATE_CHECK=1; do
  name="${pair%%=*}"
  want="${pair#*=}"
  [ "${!name:-}" = "$want" ] || OFFLINE_MISSING="$OFFLINE_MISSING $name"
done
[ -n "${HF_HOME:-}" ] || OFFLINE_MISSING="$OFFLINE_MISSING HF_HOME"
if [ -z "$OFFLINE_MISSING" ]; then
  ok "offline environment is set"
elif [ "$EXPECT_OFFLINE" -eq 1 ]; then
  bad "the offline environment is not set (${OFFLINE_MISSING# }). Run: . scripts/lab-env.sh"
else
  warn "the offline environment is not set (${OFFLINE_MISSING# }). Before the exercises, run: . scripts/lab-env.sh"
fi

echo
echo "Ports"

if command -v ss >/dev/null 2>&1; then
  for port in 8080 9931; do
    line="$(ss -H -ltnp "sport = :$port" 2>/dev/null | awk -v p=":$port" '$4 ~ p "$" { print; exit }')"
    if [ -z "$line" ]; then
      ok "port $port is free"
    else
      pid="$(printf '%s\n' "$line" | sed -n 's/.*pid=\([0-9][0-9]*\).*/\1/p' | head -1)"
      if [ -n "$pid" ]; then
        bad "port $port is in use by process $pid. Stop that process by its process id, or choose another port."
      else
        bad "port $port is in use (the process is not visible to this user)."
      fi
    fi
  done
else
  warn "ss not found, so ports 8080 and 9931 were not checked"
fi

echo
echo "Models"

if [ -d "$CACHE_DIR" ]; then
  COUNT=$(find "$CACHE_DIR" -maxdepth 2 -type d 2>/dev/null | wc -l | tr -d ' ')
  ok "model cache present at $CACHE_DIR (${COUNT} entries)"
else
  warn "no model cache at $CACHE_DIR. On your own machine, run scripts/prefetch.sh before each chapter."
fi

DISK_FREE_GB=$(df -BG --output=avail "$PWD" 2>/dev/null | tail -1 | tr -dc '0-9' || echo 0)
if [ "${DISK_FREE_GB:-0}" -ge 400 ]; then
  ok "free disk: ${DISK_FREE_GB} GB"
elif [ "${DISK_FREE_GB:-0}" -ge 50 ]; then
  warn "free disk: ${DISK_FREE_GB} GB. Enough for early chapters, not for the full model set."
else
  warn "free disk: ${DISK_FREE_GB:-0} GB. This will not be enough."
fi

echo
echo "------------------------------------------"
if [ "$FAILURES" -gt 0 ]; then
  echo "  $FAILURES problem(s), $WARNINGS warning(s). Fix the problems before Chapter 1."
  exit 1
elif [ "$WARNINGS" -gt 0 ]; then
  echo "  Ready, with $WARNINGS warning(s). Read them, then continue."
  exit 0
else
  echo "  Ready."
  exit 0
fi

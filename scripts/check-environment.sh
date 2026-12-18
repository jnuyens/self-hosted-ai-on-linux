#!/usr/bin/env bash
# Verify this machine can run the course exercises, and say which track it is.
#
# Run this before Chapter 1. It changes nothing: it only reports.
#
# Usage: ./scripts/check-environment.sh

set -uo pipefail

ok()   { printf '  \033[32mok\033[0m    %s\n' "$1"; }
warn() { printf '  \033[33mwarn\033[0m  %s\n' "$1"; WARNINGS=$((WARNINGS+1)); }
bad()  { printf '  \033[31mfail\033[0m  %s\n' "$1"; FAILURES=$((FAILURES+1)); }

WARNINGS=0
FAILURES=0
DETECTED_TRACK=""

echo
echo "Self-Hosted AI on Linux: environment check"
echo "=========================================="
echo
echo "System"

if [ -r /etc/os-release ]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  if [ "${ID:-}" = "ubuntu" ] && [ "${VERSION_ID:-}" = "26.04" ]; then
    ok "distribution: $PRETTY_NAME"
  else
    warn "distribution: ${PRETTY_NAME:-unknown}. Exercises were verified on Ubuntu 26.04 LTS."
  fi
else
  warn "cannot read /etc/os-release"
fi

KERNEL=$(uname -r)
ok "kernel: $KERNEL"

TOTAL_RAM_GB=$(awk '/MemTotal/ {printf "%.0f", $2/1048576}' /proc/meminfo 2>/dev/null || echo 0)
if [ "$TOTAL_RAM_GB" -ge 100 ]; then
  ok "memory: ${TOTAL_RAM_GB} GB"
elif [ "$TOTAL_RAM_GB" -ge 24 ]; then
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
elif [ -e /dev/kfd ] && [ -d /sys/class/kfd ]; then
  DETECTED_TRACK="strix"
  GFX=$( { /opt/rocm/bin/rocminfo 2>/dev/null || rocminfo 2>/dev/null; } | awk '/gfx/ {print $2; exit}' )
  ok "AMD GPU present: /dev/kfd${GFX:+, ${GFX}}"
  ok "detected track: strix (Track B)"
  # On an APU, GPU memory comes out of system RAM as GTT. The limit that matters
  # is the GTT ceiling, not a VRAM figure.
  if [ -r /sys/module/ttm/parameters/pages_limit ]; then
    PAGES=$(cat /sys/module/ttm/parameters/pages_limit)
    GTT_GIB=$(( PAGES * 4096 / 1073741824 ))
    ok "GTT ceiling: ${GTT_GIB} GiB"
  else
    warn "cannot read the TTM GTT ceiling. Chapter 2 covers setting it."
  fi
else
  bad "no supported GPU found. Expected an NVIDIA GPU (Track A) or an AMD device at /dev/kfd (Track B)."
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

echo
echo "Tools"

for tool in python3 git curl; do
  if command -v "$tool" >/dev/null 2>&1; then
    ok "$tool: $(command -v "$tool")"
  else
    bad "$tool not found"
  fi
done

if command -v podman >/dev/null 2>&1; then
  ok "podman: $(podman --version 2>/dev/null)"
elif command -v docker >/dev/null 2>&1; then
  ok "docker: $(docker --version 2>/dev/null)"
else
  bad "neither podman nor docker found. Several chapters need one."
fi

echo
echo "Models"

CACHE_DIR="${COURSE_MODEL_CACHE:-/srv/course-models}"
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
  warn "free disk: ${DISK_FREE_GB} GB. This will not be enough."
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

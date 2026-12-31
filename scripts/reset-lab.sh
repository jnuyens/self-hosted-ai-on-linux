#!/usr/bin/env bash
# Return this lab machine to a known state after a module, on either track.
#
# It removes only what the course created and labelled (containers and volumes
# carrying course=shai, user services named course-shai-*, stale download
# temporaries in the model cache). It reports the rest and leaves it alone.
#
# Usage:
#   ./scripts/reset-lab.sh
#   ./scripts/reset-lab.sh --dry-run
#   ./scripts/reset-lab.sh --track strix
#   ./scripts/reset-lab.sh --purge-cache
#   ./scripts/reset-lab.sh --revert-ttm
#
# --dry-run      list what would be removed, with the same wording, and change nothing
# --track NAME   cuda (Track A) or strix (Track B). Without it the track comes from
#                TRACK_ID, then from the machine. A value that disagrees with the
#                machine is refused, so this tool and check-environment.sh cannot
#                disagree about what they are running on.
# --purge-cache  also delete the contents of the model cache. Off by default.
# --revert-ttm   strix only: remove /etc/modprobe.d/ttm.conf. Needs root and a reboot.
#
# What it never does:
#   The model cache is preserved. It is the most expensive thing on the machine,
#   and only --purge-cache deletes it.
#   Your home directory is never touched. The one exception is user service files
#   named course-shai-*.service under ~/.config/systemd/user, which the course made.
#   Pre-seeded container images are never removed or pulled. Their presence is
#   checked by digest, and a missing one is reported so it can be pre-seeded.
#   Unlabelled containers and volumes are never touched. A course container has to
#   be started with --label course=shai or this script cannot see it.
#
# Track specific steps:
#   Two steps exist for unified memory only: the shared memory ceiling in
#   /etc/modprobe.d/ttm.conf and the page merging daemon. On cuda they are skipped
#   and said so. The cuda equivalent is that card memory is dedicated.
#   It is released when the process exits, so there is no persistent ceiling to
#   report.
#
# Honest status of the Track A path: it was written on 2026-12-27 from the vendor
# documentation as summarised in the project research, and has never been run. No
# NVIDIA machine was available. Treat it as unverified.
#
# Exit status: 0 finished cleanly, whether or not there was work to do. 1 a step it
# was asked to do could not be completed. 2 podman is missing or the arguments were
# wrong.

# How it works, for whoever maintains it.
#
# The exit contract differs from the QC gates (0 pass, 1 found, 2 could not run) on
# purpose. A gate reports a problem; this is a participant facing tool whose normal
# finish is a successful reset, and reporting that as exit 1 would read as a
# failure. The proof that a second run did nothing is therefore the printed
# summary, which says "Nothing to do", and not the exit code. This was a
# discretionary call and it is reversible, but do not reopen it without a reason.
#
# Why each refusal exists.
#   No global prune and no wholesale podman reset: the reset deletes the graph
#   root and every image, including the digest pinned pre-seed, and a classroom
#   pulling the same image in the same minute hits the registry rate limit. A
#   volume prune deletes the participant's own unused volumes. Everything here is
#   filtered by the course label instead.
#   The shared memory ceiling is reported and not reverted: putting it back to the
#   kernel default makes the next large model spill in a confusing way instead of
#   failing cleanly. It survives a reboot, so changing it is a host decision.
#   The GPU holder is found by walking each process's open file descriptors under
#   /proc. A match against the process list can match the asking process, and has
#   killed an operator's own shell. This script reports a holder by process id and
#   never stops one.
#   Only *.incomplete files are removed from the model cache. *.part files belong
#   to prefetch.sh and are what lets it resume. Blobs and snapshots stay, and a
#   broken link in a snapshot is reported and kept, because deleting it would hide
#   that the blob behind it is gone.
#   An empty pinned image list is a finding. On cuda no container image is pinned
#   yet, so a loop over the pinned images iterates nothing and would report success
#   having checked nothing. It reports that instead.
#
# Seams for the test suite. COURSE_SYSROOT prefixes every absolute system path that
# is read (/etc, /proc, /dev, /sys) and defaults to empty. COURSE_MODELS_ENV names
# the generated environment file. COURSE_MODEL_CACHE names the cache.
#
# models.env is sourced in a subshell with TRACK_ID set, never executed: it reads
# TRACK_ID with a set-or-fail expansion and returns, rather than exits, on an
# unknown value.

set -uo pipefail

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

SYSROOT="${COURSE_SYSROOT:-}"
CACHE_DIR="${COURSE_MODEL_CACHE:-/srv/course-models}"
MODELS_ENV="${COURSE_MODELS_ENV:-$REPO_ROOT/models.env}"
UNIT_DIR="${XDG_CONFIG_HOME:-${HOME:-}/.config}/systemd/user"
TTM_FILE="$SYSROOT/etc/modprobe.d/ttm.conf"
KSM_RUN="$SYSROOT/sys/kernel/mm/ksm/run"

TRACK="${TRACK_ID:-}"
DRY_RUN=0
PURGE_CACHE=0
REVERT_TTM=0

N_REMOVED=0
N_REPORTED=0
N_NA=0
N_FAILED=0
N_WARNED=0

usage() { sed -n '2,/^$/p' "$SELF" | sed '$d' | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --track)
      if [ $# -lt 2 ]; then echo "error: --track needs cuda or strix" >&2; exit 2; fi
      TRACK="$2"; shift 2 ;;
    --dry-run)     DRY_RUN=1; shift ;;
    --purge-cache) PURGE_CACHE=1; shift ;;
    --revert-ttm)  REVERT_TTM=1; shift ;;
    -h|--help)     usage 0 ;;
    *) { echo "unknown argument: $1"; echo; usage 2; } >&2 ;;
  esac
done

removed() {
  N_REMOVED=$((N_REMOVED + 1))
  if [ "$DRY_RUN" -eq 1 ]; then printf '  would remove  %s\n' "$1"; else printf '  removed  %s\n' "$1"; fi
}
report() { N_REPORTED=$((N_REPORTED + 1)); printf '  report   %s\n' "$1"; }
na()     { N_NA=$((N_NA + 1)); printf '  n/a      %s\n' "$1"; }
warn()   { N_WARNED=$((N_WARNED + 1)); printf '  warn     %s\n' "$1"; }
fail()   { N_FAILED=$((N_FAILED + 1)); printf '  FAIL     %s\n' "$1"; }

if ! command -v podman > /dev/null 2>&1; then
  echo "error: podman is required and was not found on PATH." >&2
  exit 2
fi

# ------------------------------------------------------------------ track

detect_track() {
  if command -v nvidia-smi > /dev/null 2>&1 && nvidia-smi > /dev/null 2>&1; then
    echo cuda
  elif [ -e "$SYSROOT/dev/kfd" ] && [ -d "$SYSROOT/sys/class/kfd" ]; then
    echo strix
  fi
}

DETECTED="$(detect_track)"
if [ -n "$TRACK" ] && [ "$TRACK" != "cuda" ] && [ "$TRACK" != "strix" ]; then
  echo "error: track must be 'cuda' or 'strix', got '$TRACK'" >&2
  exit 2
fi
if [ -n "$TRACK" ] && [ -n "$DETECTED" ] && [ "$TRACK" != "$DETECTED" ]; then
  echo "error: the track is set to '$TRACK' but this machine looks like '$DETECTED'. Fix TRACK_ID or --track." >&2
  exit 2
fi
if [ -z "$TRACK" ]; then
  TRACK="$DETECTED"
fi
if [ -z "$TRACK" ]; then
  echo "error: cannot tell which track this machine is. Pass --track cuda or --track strix." >&2
  exit 2
fi

case "$TRACK" in
  cuda)  TRACK_LABEL="Track A" ;;
  strix) TRACK_LABEL="Track B" ;;
esac

echo
echo "Self-Hosted AI on Linux: reset"
echo "=============================="
echo "track: $TRACK ($TRACK_LABEL)"
if [ "$DRY_RUN" -eq 1 ]; then echo "dry run: nothing will be changed"; fi
if [ "$TRACK" = "cuda" ]; then
  echo "note: the Track A path of this script has never been run on an NVIDIA machine."
fi

# ------------------------------------------------------------------ containers and volumes

echo
echo "Containers (label course=shai)"
if ids="$(podman ps -a --filter label=course=shai --format '{{.ID}}' 2>&1)"; then
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    if [ "$DRY_RUN" -eq 1 ]; then
      removed "container $id"
    elif podman rm -f "$id" > /dev/null 2>&1; then
      removed "container $id"
    else
      fail "could not remove container $id"
    fi
  done <<< "$ids"
else
  fail "could not list containers: $ids"
fi

echo
echo "Volumes (label course=shai)"
if vols="$(podman volume ls --filter label=course=shai -q 2>&1)"; then
  while IFS= read -r vol; do
    [ -n "$vol" ] || continue
    if [ "$DRY_RUN" -eq 1 ]; then
      removed "volume $vol"
    elif podman volume rm "$vol" > /dev/null 2>&1; then
      removed "volume $vol"
    else
      fail "could not remove volume $vol"
    fi
  done <<< "$vols"
else
  fail "could not list volumes: $vols"
fi

# ------------------------------------------------------------------ images

echo
echo "Images (kept, checked by digest)"

# The generated file is sourced in a subshell with TRACK_ID set. Any IMAGE_
# variable already in this shell is cleared first so it cannot be mistaken for a
# pin.
read_images() {
  (
    for v in $(compgen -v IMAGE_); do unset "$v"; done
    TRACK_ID="$TRACK"
    # shellcheck disable=SC1090
    . "$MODELS_ENV" > /dev/null || exit 3
    for v in $(compgen -v IMAGE_); do printf '%s\n' "${!v}"; done
  )
}

if [ ! -r "$MODELS_ENV" ]; then
  fail "cannot read $MODELS_ENV, so the pinned images are unknown"
else
  if images="$(read_images)"; then
    n_images=0
    while IFS= read -r ref; do
      [ -n "$ref" ] || continue
      n_images=$((n_images + 1))
      if podman image exists "$ref" > /dev/null 2>&1; then
        report "image present  $ref"
      else
        fail "image missing: $ref. It has to be pre-seeded before the course. This script never pulls."
      fi
    done <<< "$images"
    if [ "$n_images" -eq 0 ]; then
      if [ "$TRACK" = "strix" ]; then
        fail "no container image is pinned for track strix. The generated environment file defines no IMAGE_ variable on this track, so it is stale or the manifest lost its images. Regenerate it with scripts/models.py."
      else
        warn "the Track A container image is not pinned yet, so no image was checked. It gets pinned when the NVIDIA 24GB lab image is built, which waits for that hardware."
      fi
    fi
  else
    fail "could not read the image pins from $MODELS_ENV for track $TRACK"
  fi
fi

# ------------------------------------------------------------------ model cache

echo
echo "Model cache"

human_size() {
  du -sk "$1" 2> /dev/null | awk '{
    if ($1 >= 1048576) printf "%.1f GiB", $1 / 1048576;
    else if ($1 >= 1024) printf "%.1f MiB", $1 / 1024;
    else printf "%d KiB", $1 }'
}

if [ ! -d "$CACHE_DIR" ]; then
  report "no model cache at $CACHE_DIR"
else
  # Stale temporaries only. Blobs, snapshots and prefetch.sh's *.part files stay.
  while IFS= read -r tmpf; do
    [ -n "$tmpf" ] || continue
    if [ "$DRY_RUN" -eq 1 ]; then
      removed "stale download temporary $tmpf"
    elif rm -f "$tmpf"; then
      removed "stale download temporary $tmpf"
    else
      fail "could not remove $tmpf"
    fi
  done <<< "$(find "$CACHE_DIR" -type f -name '*.incomplete' 2> /dev/null)"

  # A broken link means the blob behind it is gone. Report it, never delete it.
  while IFS= read -r link; do
    [ -n "$link" ] || continue
    if [ ! -e "$link" ]; then
      report "broken link in the cache, the blob behind it is gone: $link"
    fi
  done <<< "$(find "$CACHE_DIR" -type l 2> /dev/null)"

  if [ "$PURGE_CACHE" -eq 1 ]; then
    case "$CACHE_DIR" in
      ""|"/"|"${HOME:-/nonexistent}")
        fail "refusing to purge '$CACHE_DIR'" ;;
      *)
        echo "  PURGE    --purge-cache was given: the contents of $CACHE_DIR ($(human_size "$CACHE_DIR")) are being deleted. They have to be downloaded again."
        if [ "$DRY_RUN" -eq 1 ]; then
          removed "the contents of the model cache at $CACHE_DIR"
        elif find "$CACHE_DIR" -mindepth 1 -maxdepth 1 -exec rm -rf {} +; then
          removed "the contents of the model cache at $CACHE_DIR"
        else
          fail "could not empty $CACHE_DIR"
        fi ;;
    esac
  else
    report "model cache kept at $CACHE_DIR ($(human_size "$CACHE_DIR")). --purge-cache deletes it."
  fi
fi

# ------------------------------------------------------------------ user services

echo
echo "User services (name starts with course-shai-)"
reload=0
for unit_file in "$UNIT_DIR"/course-shai-*.service; do
  [ -f "$unit_file" ] || continue
  unit="$(basename "$unit_file")"
  if [ "$DRY_RUN" -eq 1 ]; then
    removed "user service $unit"
    continue
  fi
  if ! command -v systemctl > /dev/null 2>&1; then
    fail "systemctl not found, so $unit was left in place"
    continue
  fi
  # Disable first, so a restart policy cannot bring it back between the two calls.
  systemctl --user disable "$unit" > /dev/null 2>&1
  systemctl --user stop "$unit" > /dev/null 2>&1
  if rm -f "$unit_file"; then
    removed "user service $unit"
    reload=1
  else
    fail "could not remove $unit_file"
  fi
done
if [ "$reload" -eq 1 ]; then
  systemctl --user daemon-reload > /dev/null 2>&1
fi
if command -v loginctl > /dev/null 2>&1; then
  linger="$(loginctl show-user "${USER:-$(id -un 2> /dev/null)}" -p Linger 2> /dev/null)"
  if [ -n "$linger" ]; then report "user services that outlive logout: $linger (left as it is)"; fi
fi

# ------------------------------------------------------------------ GPU holder

echo
echo "GPU holder"
holders=" "
n_holders=0
for fd in "$SYSROOT"/proc/[0-9]*/fd/*; do
  [ -L "$fd" ] || continue
  target="$(readlink "$fd")"
  match=0
  case "$TRACK:$target" in
    strix:/dev/kfd|strix:/dev/dri/renderD*) match=1 ;;
    cuda:/dev/nvidia*)                      match=1 ;;
  esac
  [ "$match" -eq 1 ] || continue
  pid="${fd#"$SYSROOT"/proc/}"
  pid="${pid%%/*}"
  [ "$pid" = "$$" ] && continue
  case "$holders" in *" $pid "*) continue ;; esac
  holders="$holders$pid "
  n_holders=$((n_holders + 1))
  comm="$(cat "$SYSROOT/proc/$pid/comm" 2> /dev/null)"
  report "process $pid (${comm:-unknown}) holds $target. If it is yours, stop it by its process id."
done
if [ "$n_holders" -eq 0 ]; then
  report "no process holds a GPU device"
fi

# ------------------------------------------------------------------ ports

echo
echo "Ports"
if command -v ss > /dev/null 2>&1; then
  listing="$(ss -ltnp 2> /dev/null)"
  for port in 8080 9931; do
    line="$(printf '%s\n' "$listing" | awk -v p=":$port" '$4 ~ p "$" { print; exit }')"
    if [ -z "$line" ]; then
      report "port $port is free"
    else
      pid="$(printf '%s\n' "$line" | sed -n 's/.*pid=\([0-9][0-9]*\).*/\1/p' | head -1)"
      if [ -n "$pid" ]; then
        report "port $port is in use by process $pid"
      else
        report "port $port is in use (the process is not visible to this user)"
      fi
    fi
  done
else
  warn "ss not found, so ports 8080 and 9931 were not checked"
fi

# ------------------------------------------------------------------ unified memory only

echo
echo "Shared memory (unified memory only)"
if [ "$TRACK" = "strix" ]; then
  if [ -f "$TTM_FILE" ]; then
    ttm_value="$(grep -v '^[[:space:]]*#' "$TTM_FILE" | tr '\n' ' ')"
    if [ "$REVERT_TTM" -eq 1 ]; then
      if [ "$DRY_RUN" -eq 1 ]; then
        removed "shared memory ceiling file $TTM_FILE (it said: $ttm_value)"
      elif rm -f "$TTM_FILE"; then
        removed "shared memory ceiling file $TTM_FILE (it said: $ttm_value)"
        echo "           A reboot is needed for the kernel default to apply."
      else
        fail "could not remove $TTM_FILE (this needs root)"
      fi
    else
      report "shared memory ceiling: $TTM_FILE says: $ttm_value. Left as it is. --revert-ttm removes it."
    fi
  else
    report "shared memory ceiling: no $TTM_FILE, so the kernel default applies"
  fi
  if [ -r "$KSM_RUN" ]; then
    ksm_state="run=$(cat "$KSM_RUN")"
    ksmtuned=""
    if command -v systemctl > /dev/null 2>&1; then
      ksmtuned=", ksmtuned $(systemctl is-enabled ksmtuned 2> /dev/null || true)"
    fi
    report "page merging (ksm): $ksm_state$ksmtuned. Reported only, turning it off is a lab setup decision."
  else
    report "page merging (ksm): not available on this kernel"
  fi
else
  na "shared memory ceiling (ttm.conf): unified memory only. On cuda, card memory is dedicated and is released when the process exits, so there is no persistent ceiling to report."
  na "page merging (ksm): unified memory only in practice. On cuda the large load sits in dedicated card memory, so there is nothing to report here."
  if [ "$REVERT_TTM" -eq 1 ]; then
    na "--revert-ttm was ignored: it applies to unified memory only"
  fi
fi

# ------------------------------------------------------------------ summary

echo
echo "------------------------------------------"
echo "Summary"
if [ "$DRY_RUN" -eq 1 ]; then echo "  would remove: $N_REMOVED"; else echo "  removed: $N_REMOVED"; fi
echo "  reported and left alone: $N_REPORTED"
echo "  not applicable on this track: $N_NA"
echo "  could not be done: $N_FAILED"
echo "  warnings: $N_WARNED"
if [ "$N_FAILED" -gt 0 ]; then
  echo "  Some steps could not be completed. Read the lines marked FAIL above."
  exit 1
fi
if [ "$N_REMOVED" -eq 0 ]; then
  echo "  Nothing to do: the machine was already in the known state."
else
  echo "  Done."
fi
exit 0

#!/usr/bin/env bash
# Set a clean Ubuntu 26.04 machine up for the course exercises, on either track.
#
# This is the scripted half of LAB-SETUP.md. Read that document first: it carries
# the reasons, the measured numbers and the steps a script cannot perform. The
# two are written to be followed together, and the document numbers its steps the
# same way this script does.
#
# Usage:
#   ./scripts/setup-lab.sh
#   ./scripts/setup-lab.sh --dry-run
#   ./scripts/setup-lab.sh --track strix
#   ./scripts/setup-lab.sh --skip-cache
#   ./scripts/setup-lab.sh --ceiling-gb 96
#
# --dry-run             list every step it would perform and change nothing
# --track NAME          cuda (Track A) or strix (Track B). Without it the track
#                       comes from TRACK_ID, then from the machine. A value that
#                       disagrees with the machine is refused, so this tool and
#                       check-environment.sh cannot disagree about what they are
#                       running on.
# --skip-cache          do not seed or verify the model cache. Use it when the
#                       cache is pre-seeded for you, or when you want the rest of
#                       the setup before a long transfer.
# --ceiling-gb N        unified memory only: ask for a shared memory ceiling of N
#                       GiB instead of the computed default.
# --force-ceiling       unified memory only: accept a ceiling below the computed
#                       requirement. It prints what it is giving up.
# --allow-other-distro  run on a distribution this course was not verified
#                       against. It prints which one that was.
# -h, --help            show this text
#
# Every step reports one of four outcomes, and the fourth exists because an empty
# list is not a success:
#   done     it was performed now
#   already  it was in place and nothing was changed
#   skip     it does not apply here, or a flag turned it off, with the reason
#   nothing  there was nothing for it to act on, with the reason
#
# What it never does:
#   It never downloads a model. Seeding is scripts/prefetch.sh's job and this
#   script calls it, so there is one download path in the course and not two.
#   It never pulls a container image by tag. Only the digests in models.env are
#   pulled, and a reference without a digest is refused by name.
#   It never removes anything. scripts/reset-lab.sh is the other half of the pair.
#   It never decides for itself that the machine is ready. The last step runs
#   scripts/check-environment.sh and reports that verdict instead of its own.
#
# Steps that need root run through sudo and are named before the first one is
# attempted, so a password prompt in the middle is never a surprise.
#
# Honest status of the Track A path: it was written on 2026-12-28 from the vendor
# documentation as summarised in the project research, and has never been run. No
# NVIDIA machine was available. Treat it as unverified.
#
# Exit status: 0 every step finished, whether or not there was work to do. 1 a
# step could not be completed, or the preflight reported a problem. 2 the
# arguments were wrong or the machine is not the one the track says it is.

# How it works, for whoever maintains it.
#
# The exit contract matches reset-lab.sh rather than the QC gates: a normal
# finish is a successful setup and reporting that as exit 1 would read as a
# failure. The proof that a second run did nothing is the printed summary, which
# says "Nothing to do", and not the exit code.
#
# Idempotence is per step and is decided by comparing the end state, not by
# remembering what a previous run did. A file step compares the file's content
# with the content it wants, a package step asks the package database, an image
# step asks podman whether the digest is already local, and the cache step asks
# prefetch.sh to verify before it asks it to fetch. There is no marker file and
# no state directory, so a half finished run leaves nothing to clean up.
#
# The shared memory ceiling, and why this writes the file itself.
#   AMD documents amd-debug-tools' amd-ttm for this. It was installed on the
#   Track B machine on 2026-12-28 and measured rather than trusted, and the
#   measurement rules it out of a script:
#     - `amd-ttm --set 24` wrote the file correctly, then asked "Would you like
#       to reboot the system now?" on stdin. With stdin not a terminal it raised
#       EOFError, printed a Python traceback and exited 1, AFTER the write. A
#       script that checks its exit status therefore reads a success as a
#       failure. There is no non-interactive flag.
#     - It pulls 371 MB of dependencies, matplotlib, pandas, seaborn, plotly,
#       numpy and Pillow among them, for one line of configuration.
#   So this script writes that one line itself, byte for byte what the tool
#   writes, which was read off the machine with od:
#       options ttm pages_limit=<pages>\n
#   and mirrors the one other thing the tool does that matters: it regenerates
#   the initramfs, but only when the ttm module is really inside the image.
#   Confirmed on the same machine: ttm is a loadable module there, so a file
#   under /etc/modprobe.d reaches it.
#
#   The ceiling figure is arithmetic over committed measurements, never a probe.
#   The floor below is the largest device footprint measured in campaign B
#   (gpt-oss-20b-MXFP4 at a 32768 context, 13107011584 bytes across both GPU
#   memory pools) grown to the largest context the exercises use, 65536, by the
#   measured cache layout: 12 cached layers of 2048 bytes per token take the key
#   and value cache from 768 to 1536 MiB, so 805306368 bytes are added. That is
#   13912317952 bytes, rounded up to a whole 13 GiB. The default target is 90
#   percent of system memory, which is the fraction amd-ttm itself warns above.
#   On the Track B machine that arithmetic lands on 112 GiB, which is exactly the
#   ceiling that machine already runs.
#
# Why the device access rule and not group membership: see step 3. The choice is
# printed on every run together with its cost, because a reader who copies a
# command without reading the reason is the case the printing is for.
#
# Seams for the test suite. COURSE_SYSROOT prefixes every absolute system path
# that is read or written (/etc, /proc, /dev, /sys, /boot) and defaults to empty.
# COURSE_MODELS_ENV names the generated environment file. COURSE_MODEL_CACHE
# names the cache. COURSE_SUDO replaces the privilege escalation command; set it
# to the empty string to run everything directly. Commands are found through PATH,
# and prefetch.sh, check-environment.sh and lab-env.sh are found beside this file.
#
# models.env is sourced in a subshell with TRACK_ID set, never executed: it reads
# TRACK_ID with a set-or-fail expansion and returns, rather than exits, on an
# unknown value.

set -uo pipefail

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

SYSROOT="${COURSE_SYSROOT:-}"
CACHE_DIR="${COURSE_MODEL_CACHE:-/srv/course-models}"
MODELS_ENV="${COURSE_MODELS_ENV:-$REPO_ROOT/models.env}"
PREFETCH="$SCRIPT_DIR/prefetch.sh"
PREFLIGHT="$SCRIPT_DIR/check-environment.sh"
LAB_ENV="$SCRIPT_DIR/lab-env.sh"

OS_RELEASE="$SYSROOT/etc/os-release"
MEMINFO="$SYSROOT/proc/meminfo"
TTM_FILE="$SYSROOT/etc/modprobe.d/ttm.conf"
UDEV_FILE="$SYSROOT/etc/udev/rules.d/70-amdgpu.rules"
PROFILE_FILE="$SYSROOT/etc/profile.d/course-shai-lab-env.sh"
BOOT_DIR="$SYSROOT/boot"
KFD_NODE="$SYSROOT/dev/kfd"
KFD_CLASS="$SYSROOT/sys/class/kfd"
CDI_FILE="$SYSROOT/etc/cdi/nvidia.yaml"

VERIFIED_DISTRO="Ubuntu 26.04 LTS"
PAGES_PER_GIB=262144
MAX_MEMORY_PERCENT=90
CEILING_FLOOR_GIB=13

TRACK="${TRACK_ID:-}"
DRY_RUN=0
SKIP_CACHE=0
ALLOW_OTHER_DISTRO=0
FORCE_CEILING=0
CEILING_GB=""

N_DONE=0
N_ALREADY=0
N_SKIPPED=0
N_NOTHING=0
N_WARNED=0
N_FAILED=0
REBOOT_NEEDED=0

usage() { sed -n '2,/^$/p' "$SELF" | sed '$d' | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --track)
      if [ $# -lt 2 ]; then echo "error: --track needs cuda or strix" >&2; exit 2; fi
      TRACK="$2"; shift 2 ;;
    --ceiling-gb)
      if [ $# -lt 2 ]; then echo "error: --ceiling-gb needs a whole number of GiB" >&2; exit 2; fi
      CEILING_GB="$2"; shift 2
      case "$CEILING_GB" in
        ''|*[!0-9]*) echo "error: --ceiling-gb needs a whole number of GiB, got '$CEILING_GB'" >&2; exit 2 ;;
        0) echo "error: --ceiling-gb 0 would leave the GPU no memory at all" >&2; exit 2 ;;
      esac ;;
    --dry-run)            DRY_RUN=1; shift ;;
    --skip-cache)         SKIP_CACHE=1; shift ;;
    --allow-other-distro) ALLOW_OTHER_DISTRO=1; shift ;;
    --force-ceiling)      FORCE_CEILING=1; shift ;;
    -h|--help)            usage 0 ;;
    *) { echo "unknown argument: $1"; echo; usage 2; } >&2 ;;
  esac
done

if [ -n "${COURSE_SUDO+set}" ]; then
  SUDO="$COURSE_SUDO"
elif [ "$(id -u 2> /dev/null)" = "0" ]; then
  SUDO=""
else
  SUDO="sudo"
fi

did()     { N_DONE=$((N_DONE + 1)); if [ "$DRY_RUN" -eq 1 ]; then printf '  would    %s\n' "$1"; else printf '  done     %s\n' "$1"; fi; }
already() { N_ALREADY=$((N_ALREADY + 1)); printf '  already  %s\n' "$1"; }
skipped() { N_SKIPPED=$((N_SKIPPED + 1)); printf '  skip     %s\n' "$1"; }
nothing() { N_NOTHING=$((N_NOTHING + 1)); printf '  nothing  %s\n' "$1"; }
warn()    { N_WARNED=$((N_WARNED + 1)); printf '  warn     %s\n' "$1"; }
fail()    { N_FAILED=$((N_FAILED + 1)); printf '  FAIL     %s\n' "$1"; }
note()    { printf '           %s\n' "$1"; }
quote()   { sed 's/^/           | /'; }

# file_is PATH CONTENT: the file exists and holds exactly this content
file_is() { [ -f "$1" ] && [ "$(cat "$1")" = "$2" ]; }

# write_file PATH CONTENT: create the parent and write, through sudo when needed.
# SUDO is deliberately unquoted below: empty means run the command directly.
write_file() {
  local dir; dir="$(dirname "$1")"
  # shellcheck disable=SC2086
  $SUDO mkdir -p "$dir" || return 1
  # shellcheck disable=SC2086
  printf '%s\n' "$2" | $SUDO tee "$1" > /dev/null || return 1
}

# ------------------------------------------------------------------ track

detect_track() {
  if command -v nvidia-smi > /dev/null 2>&1 && nvidia-smi > /dev/null 2>&1; then
    echo cuda
  elif [ -e "$KFD_NODE" ] && [ -d "$KFD_CLASS" ]; then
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
echo "Self-Hosted AI on Linux: lab setup"
echo "================================="
echo "track: $TRACK ($TRACK_LABEL)"
if [ "$DRY_RUN" -eq 1 ]; then echo "dry run: nothing will be changed"; fi
if [ "$TRACK" = "cuda" ]; then
  echo "note: the Track A path of this script has never been run on an NVIDIA machine."
fi
echo
echo "Steps that need root privileges, through sudo, named here so a password"
echo "prompt in the middle of a step is never a surprise:"
echo "  2 packages, 3 GPU access, 4 shared memory ceiling, 5 the cache directory,"
echo "  7 the lab environment. Steps 1, 6 and 8 need no privileges."

# ------------------------------------------------------------------ 1. distribution

echo
echo "1. Distribution"

PRETTY_NAME=""
if [ -r "$OS_RELEASE" ]; then
  # shellcheck disable=SC1090
  . "$OS_RELEASE"
fi
if [ "${ID:-}" = "ubuntu" ] && [ "${VERSION_ID:-}" = "26.04" ]; then
  already "${PRETTY_NAME:-Ubuntu 26.04}, the distribution the exercises were verified against"
elif [ "$ALLOW_OTHER_DISTRO" -eq 1 ]; then
  warn "this is ${PRETTY_NAME:-an unknown distribution}, and the exercises were verified on $VERIFIED_DISTRO. --allow-other-distro was given, so the setup continues. Package names, the GPU access rule and the shared memory mechanism are all distribution specific, so expect to adjust them."
else
  fail "this is ${PRETTY_NAME:-an unknown distribution}. The exercises were verified on $VERIFIED_DISTRO and nothing below has been run anywhere else. Pass --allow-other-distro to continue anyway."
  echo
  echo "------------------------------------------"
  echo "Summary"
  echo "  nothing was changed, because the distribution check stopped the run first."
  exit 1
fi

# ------------------------------------------------------------------ 2. packages

echo
echo "2. Packages"

PACKAGES="podman crun curl ca-certificates git python3-yaml"
case "$TRACK" in
  strix) PACKAGES="$PACKAGES vulkan-tools mesa-vulkan-drivers" ;;
esac

note "python3-yaml comes from the distribution and not from a user site install, because prefetch.sh runs its interpreter with the isolated flag, which ignores user site packages. A module installed with pip --user is reported as missing even though it is there."
note "curl, ca-certificates and git are in this list because each one was absent from a bare Ubuntu 26.04 image and each one broke something: prefetch.sh stopped without curl, and the preflight reported git missing and exited 1 for a reason that had nothing to do with the lab."
note "pipx is deliberately not in this list. The vendor shared memory tool it would carry was measured and rejected, and step 4 says why."

pkg_installed() {
  dpkg-query -W -f '${db:Status-Status}' "$1" 2> /dev/null | grep -qx installed
}

if ! command -v dpkg-query > /dev/null 2>&1; then
  skipped "no dpkg-query on this machine, so the packages were neither checked nor installed. Install these by hand with whatever this distribution uses: $PACKAGES"
else
  MISSING=""
  N_CHECKED=0
  for p in $PACKAGES; do
    N_CHECKED=$((N_CHECKED + 1))
    pkg_installed "$p" || MISSING="$MISSING $p"
  done
  if [ -z "$MISSING" ]; then
    already "all $N_CHECKED required packages are installed: $PACKAGES"
  elif [ "$DRY_RUN" -eq 1 ]; then
    did "install${MISSING}"
  else
    # shellcheck disable=SC2086
    if $SUDO apt-get update > /dev/null 2>&1 && $SUDO apt-get install -y $MISSING > /dev/null 2>&1; then
      did "installed${MISSING}"
    else
      fail "could not install${MISSING}. Run the install by hand and read what apt says."
    fi
  fi
fi

# ------------------------------------------------------------------ 3. GPU access

echo
echo "3. GPU access"

UDEV_RULE='KERNEL=="kfd", GROUP="render", MODE="0666"
SUBSYSTEM=="drm", KERNEL=="renderD*", GROUP="render", MODE="0666"'

if [ "$TRACK" = "strix" ]; then
  note "the lab uses the vendor documented device rule, not group membership. Group membership needs a re-login before it takes effect, which costs real time in a four day course. The cost of the rule is that every local user on this machine can open the GPU, which is accepted on a single seat lab machine and would not be on a shared one."
  if file_is "$UDEV_FILE" "$UDEV_RULE"; then
    already "the device access rule at $UDEV_FILE is the one this course expects"
  elif [ "$DRY_RUN" -eq 1 ]; then
    did "write the device access rule to $UDEV_FILE"
  elif write_file "$UDEV_FILE" "$UDEV_RULE"; then
    if command -v udevadm > /dev/null 2>&1; then
      # shellcheck disable=SC2086
      $SUDO udevadm control --reload-rules > /dev/null 2>&1
      # shellcheck disable=SC2086
      $SUDO udevadm trigger > /dev/null 2>&1
      did "wrote the device access rule to $UDEV_FILE and reloaded the rules, so no re-login is needed"
    else
      REBOOT_NEEDED=1
      did "wrote the device access rule to $UDEV_FILE. There is no udevadm on this machine, so the device nodes keep their old mode until a reboot."
    fi
  else
    fail "could not write $UDEV_FILE. This needs root."
  fi
else
  skipped "the device access rule is for the AMD compute nodes. On Track A the vendor driver and the container toolkit grant access instead, through a generated container device interface specification."
  if command -v nvidia-smi > /dev/null 2>&1; then
    already "the nvidia driver answers on this machine"
  else
    fail "nvidia-smi was not found. Install the vendor driver and nvidia-container-toolkit from the vendor repository before this step, as LAB-SETUP.md step 3 describes."
  fi
  if [ -r "$CDI_FILE" ]; then
    already "a container device interface specification is present at $CDI_FILE"
  else
    fail "no container device interface specification at $CDI_FILE. Generate one with nvidia-ctk cdi generate, as LAB-SETUP.md step 3 describes. Without it a container gets no GPU."
  fi
fi

# ------------------------------------------------------------------ 4. shared memory ceiling

echo
echo "4. Shared memory ceiling (unified memory only)"

if [ "$TRACK" != "strix" ]; then
  skipped "the shared memory ceiling is unified memory only. On Track A the card memory is dedicated, it is not taken from host RAM, and it is released when the process exits, so there is no persistent ceiling to set. The equivalent is the same budget arithmetic against the card's own memory figure instead of against this ceiling."
  if [ "$FORCE_CEILING" -eq 1 ] || [ -n "$CEILING_GB" ]; then
    skipped "--ceiling-gb and --force-ceiling were ignored: they apply to unified memory only"
  fi
else
  MEM_KB="$(awk '/^MemTotal/ {print $2; exit}' "$MEMINFO" 2> /dev/null)"
  MEM_KB="${MEM_KB:-0}"
  if [ "$MEM_KB" -le 0 ]; then
    fail "cannot read MemTotal from $MEMINFO, so the ceiling cannot be computed. It is not guessed."
  else
    MEM_BYTES=$((MEM_KB * 1024))
    MEM_GIB=$((MEM_BYTES / 1073741824))
    DEFAULT_GB=$(((MEM_BYTES * MAX_MEMORY_PERCENT / 100) / 1073741824))
    TARGET_GB="${CEILING_GB:-$DEFAULT_GB}"
    TARGET_PAGES=$((TARGET_GB * PAGES_PER_GIB))
    TTM_BODY="options ttm pages_limit=$TARGET_PAGES"

    note "computed requirement: $CEILING_FLOOR_GIB GiB, which is the largest device footprint measured on this hardware grown to the largest context the exercises use, rounded up to a whole GiB. The arithmetic is in the comment block of this script and the measurements are in measure/budget-raw.csv."
    note "setting: $TARGET_GB GiB ($TARGET_PAGES pages of 4096 bytes) out of $MEM_GIB GiB of system memory."

    if [ "$TARGET_GB" -gt "$MEM_GIB" ]; then
      fail "$TARGET_GB GiB is more than this machine's $MEM_GIB GiB of system memory. A ceiling above system memory is refused with or without --force-ceiling, because the GPU memory on this part comes out of that same memory."
    elif [ "$TARGET_GB" -lt "$CEILING_FLOOR_GIB" ] && [ "$FORCE_CEILING" -eq 0 ]; then
      fail "$TARGET_GB GiB is below the computed requirement of $CEILING_FLOOR_GIB GiB. A ceiling under the demand of a baseline exercise is worse than a generous one on this hardware, because the shortfall becomes spill rather than a clean refusal. Pass --force-ceiling if you mean it."
    else
      if [ "$TARGET_GB" -lt "$CEILING_FLOOR_GIB" ]; then
        warn "--force-ceiling was given, so $TARGET_GB GiB is being set even though the baseline exercises were measured to need $CEILING_FLOOR_GIB GiB. The largest baseline model will not fit, and on this hardware it will spill instead of refusing."
      fi
      if file_is "$TTM_FILE" "$TTM_BODY"; then
        already "$TTM_FILE already says: $TTM_BODY"
      elif [ "$DRY_RUN" -eq 1 ]; then
        did "write $TTM_FILE with: $TTM_BODY"
      elif write_file "$TTM_FILE" "$TTM_BODY"; then
        REBOOT_NEEDED=1
        did "wrote $TTM_FILE with: $TTM_BODY. A reboot is needed before it takes effect."
        # Only regenerate the initramfs when the module is really inside it, which
        # is what the vendor tool does. Regenerating otherwise costs minutes and
        # changes nothing.
        TTM_IN_INITRAMFS=0
        if command -v lsinitramfs > /dev/null 2>&1; then
          for img in "$BOOT_DIR"/initrd.img-* "$BOOT_DIR"/initramfs-*; do
            [ -f "$img" ] || continue
            if lsinitramfs "$img" 2> /dev/null | grep -q 'gpu/drm/ttm/ttm.ko'; then
              TTM_IN_INITRAMFS=1
              break
            fi
          done
        fi
        if [ "$TTM_IN_INITRAMFS" -eq 1 ] && command -v update-initramfs > /dev/null 2>&1; then
          # shellcheck disable=SC2086
          if $SUDO update-initramfs -u > /dev/null 2>&1; then
            did "regenerated the initramfs, because the ttm module is inside it and would otherwise load with the old setting"
          else
            fail "could not regenerate the initramfs. The ttm module is inside it, so the new ceiling would not apply after a reboot."
          fi
        else
          skipped "initramfs regeneration: the ttm module is not inside any image under $BOOT_DIR, so it loads from the root filesystem and reads the file above directly"
        fi
      else
        fail "could not write $TTM_FILE. This needs root."
      fi
    fi
  fi
fi

# ------------------------------------------------------------------ 5. model cache

echo
echo "5. Model cache"

if [ -d "$CACHE_DIR" ]; then
  already "the model cache directory at $CACHE_DIR exists"
elif [ "$DRY_RUN" -eq 1 ]; then
  did "create the model cache directory at $CACHE_DIR"
else
  # shellcheck disable=SC2086
  if $SUDO mkdir -p "$CACHE_DIR" && $SUDO chown "$(id -un):$(id -gn)" "$CACHE_DIR"; then
    did "created the model cache directory at $CACHE_DIR, owned by $(id -un) so the fetch needs no privileges"
  else
    fail "could not create $CACHE_DIR. This needs root."
  fi
fi

if [ "$SKIP_CACHE" -eq 1 ]; then
  skipped "--skip-cache was given, so the model cache was neither seeded nor verified. Run scripts/prefetch.sh --all before the exercises, or the first chapter stops on a missing file."
elif [ ! -x "$PREFETCH" ]; then
  fail "no prefetch.sh beside this script at $PREFETCH, so the cache cannot be seeded. This script never downloads a model itself."
elif [ "$DRY_RUN" -eq 1 ]; then
  did "verify the model cache, and seed it with prefetch.sh if anything is missing"
else
  if TRACK_ID="$TRACK" COURSE_MODEL_CACHE="$CACHE_DIR" "$PREFETCH" --all --track "$TRACK" --verify-only > /dev/null 2>&1; then
    already "every pinned model file is in $CACHE_DIR and matches its checksum"
  else
    FETCH_OUT="$(TRACK_ID="$TRACK" COURSE_MODEL_CACHE="$CACHE_DIR" "$PREFETCH" --all --track "$TRACK" 2>&1)"
    FETCH_RC=$?
    printf '%s\n' "$FETCH_OUT" | quote
    case "$FETCH_OUT" in
      *"cannot import PyYAML"*)
        fail "prefetch.sh could not import the YAML module. Install the distribution package python3-yaml: its interpreter runs with the isolated flag, so a pip --user install is invisible to it." ;;
    esac
    if [ "$FETCH_RC" -ne 0 ]; then
      fail "prefetch.sh exited $FETCH_RC. Partial files are kept, so running the same command again continues from where it stopped."
    fi
    if TRACK_ID="$TRACK" COURSE_MODEL_CACHE="$CACHE_DIR" "$PREFETCH" --all --track "$TRACK" --verify-only > /dev/null 2>&1; then
      did "seeded $CACHE_DIR and verified every pinned file against its checksum"
    else
      fail "the model cache does not verify against the manifest after the fetch. Setup is not finished: run scripts/prefetch.sh --all --verify-only and read which file is missing or mismatched."
    fi
  fi
fi

# ------------------------------------------------------------------ 6. pinned container images

echo
echo "6. Pinned container images"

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
  fail "cannot read $MODELS_ENV, so the pinned images are unknown. Nothing is pulled on a guess."
elif ! command -v podman > /dev/null 2>&1; then
  if [ "$DRY_RUN" -eq 1 ]; then
    did "pull the pinned images once podman is installed by step 2"
  else
    fail "podman was not found, so the pinned images could not be pulled. Step 2 installs it: read what it reported above."
  fi
elif ! IMAGES="$(read_images)"; then
  fail "could not read the image pins from $MODELS_ENV for track $TRACK"
else
  N_IMAGES=0
  while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    N_IMAGES=$((N_IMAGES + 1))
    case "$ref" in
      *@sha256:*) ;;
      *)
        fail "refusing to pull '$ref': it names no digest. Every course image is pinned by digest so the bytes cannot change between the day they were pinned and the day a classroom pulls them. Regenerate models.env with scripts/models.py."
        continue ;;
    esac
    if podman image exists "$ref" > /dev/null 2>&1; then
      already "on this machine by digest: $ref"
    elif [ "$DRY_RUN" -eq 1 ]; then
      did "pull $ref"
    else
      # The engine's own message is printed on a failure. Swallowing it turns
      # every cause, a missing network, a rate limit, a container that cannot
      # nest a user namespace, into the same useless line.
      PULL_RC=0
      PULL_OUT="$(podman pull "$ref" 2>&1)" || PULL_RC=$?
      if [ "$PULL_RC" -eq 0 ]; then
        did "pulled $ref"
      else
        printf '%s\n' "$PULL_OUT" | quote
        fail "could not pull $ref. The engine's own message is above."
      fi
    fi
  done <<< "$IMAGES"
  if [ "$N_IMAGES" -eq 0 ]; then
    if [ "$TRACK" = "strix" ]; then
      fail "no container image is pinned for track strix. The generated environment file defines no IMAGE_ variable on this track, so it is stale or the manifest lost its images. Regenerate it with scripts/models.py and look at models.yaml before running this again."
    else
      nothing "no Track A container image is pinned yet, so there was nothing to pull and nothing was checked. There is no NVIDIA machine to verify an image against, and the manifest does not pin a reference nobody has run. It closes when the Track A lab machine is built, and at the latest at the pin refresh before the 2027-03-15 freeze date recorded in models.yaml. Until then a Track A container step cannot be performed as written, and this is what you have to do by hand instead: run the engine on the host, or choose a CUDA image yourself, resolve it to a digest with podman image inspect and record that digest, knowing the course has not verified it."
    fi
  fi
fi

# ------------------------------------------------------------------ 7. lab environment

echo
echo "7. Lab environment"

PROFILE_BODY="# Self-Hosted AI on Linux: the lab environment, for every login shell.
# Written by scripts/setup-lab.sh. Delete this file to undo it.
if [ -r \"$LAB_ENV\" ]; then
  . \"$LAB_ENV\"
fi"

if [ ! -r "$LAB_ENV" ]; then
  fail "no lab-env.sh beside this script at $LAB_ENV, so there is nothing to install for login shells."
elif file_is "$PROFILE_FILE" "$PROFILE_BODY"; then
  already "$PROFILE_FILE sources $LAB_ENV for every login shell"
elif [ "$DRY_RUN" -eq 1 ]; then
  did "write $PROFILE_FILE so every login shell sources $LAB_ENV"
elif write_file "$PROFILE_FILE" "$PROFILE_BODY"; then
  did "wrote $PROFILE_FILE, which sources $LAB_ENV. Open a new login shell, or source it in this one, before the exercises."
else
  fail "could not write $PROFILE_FILE. This needs root."
fi

# ------------------------------------------------------------------ 8. preflight

echo
echo "8. Preflight"

if [ ! -x "$PREFLIGHT" ]; then
  fail "no check-environment.sh beside this script at $PREFLIGHT, so this setup cannot be checked by the tool that decides."
elif [ "$DRY_RUN" -eq 1 ]; then
  did "run scripts/check-environment.sh and report its verdict"
else
  PREFLIGHT_OUT="$(TRACK_ID="$TRACK" COURSE_MODEL_CACHE="$CACHE_DIR" "$PREFLIGHT" 2>&1)"
  PREFLIGHT_RC=$?
  printf '%s\n' "$PREFLIGHT_OUT" | quote
  if [ "$PREFLIGHT_RC" -eq 0 ]; then
    already "scripts/check-environment.sh reports this machine ready"
  else
    fail "scripts/check-environment.sh reports a problem and exited $PREFLIGHT_RC. Read its lines above: its verdict is this script's verdict, not the other way round."
  fi
fi

# ------------------------------------------------------------------ summary

echo
echo "------------------------------------------"
echo "Summary"
if [ "$DRY_RUN" -eq 1 ]; then echo "  would do: $N_DONE"; else echo "  done: $N_DONE"; fi
echo "  already in place: $N_ALREADY"
echo "  skipped, with a reason: $N_SKIPPED"
echo "  nothing to act on, with a reason: $N_NOTHING"
echo "  warnings: $N_WARNED"
echo "  could not be done: $N_FAILED"
if [ "$REBOOT_NEEDED" -eq 1 ]; then
  echo "  A reboot is required before the steps marked above take effect. Nothing"
  echo "  else in this setup needs one, and no step needs a re-login, which is why"
  echo "  the device access rule was chosen over group membership."
fi
if [ "$N_FAILED" -gt 0 ]; then
  echo "  Some steps could not be completed. Read the lines marked FAIL above."
  exit 1
fi
if [ "$N_DONE" -eq 0 ]; then
  echo "  Nothing to do: this machine was already set up."
else
  echo "  Done. Run scripts/reset-lab.sh --dry-run once now, so the end of a module"
  echo "  is something you have already seen."
fi
exit 0

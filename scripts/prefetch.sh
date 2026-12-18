#!/usr/bin/env bash
# Fetch the models a chapter needs, from the pins in models.yaml.
#
# Downloads are resumable and every file is checksum-verified, so an interrupted
# fetch can simply be run again.
#
# Usage:
#   ./scripts/prefetch.sh --chapter 2
#   ./scripts/prefetch.sh --chapter 2 --track strix
#   ./scripts/prefetch.sh --all
#   ./scripts/prefetch.sh --chapter 2 --dry-run
#
# On a Linux Belgium lab machine the cache is already seeded and this is a no-op.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

MANIFEST="${COURSE_MANIFEST:-$REPO_ROOT/models.yaml}"
CACHE_DIR="${COURSE_MODEL_CACHE:-/srv/course-models}"
CHAPTER=""
TRACK="${TRACK_ID:-}"
ALL=0
DRY_RUN=0

usage() { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --chapter) CHAPTER="${2:?--chapter needs a number}"; shift 2 ;;
    --track)   TRACK="${2:?--track needs cuda or strix}"; shift 2 ;;
    --all)     ALL=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage 0 ;;
    *) echo "unknown argument: $1" >&2; usage 1 ;;
  esac
done

if [ -z "$CHAPTER" ] && [ "$ALL" -eq 0 ]; then
  echo "error: give --chapter N or --all" >&2
  usage 1
fi

if [ ! -r "$MANIFEST" ]; then
  echo "error: no manifest at $MANIFEST" >&2
  exit 1
fi

if [ -n "$TRACK" ] && [ "$TRACK" != "cuda" ] && [ "$TRACK" != "strix" ]; then
  echo "error: track must be 'cuda' or 'strix', got '$TRACK'" >&2
  exit 1
fi

python3 -I - "$MANIFEST" "$CACHE_DIR" "$CHAPTER" "$TRACK" "$ALL" "$DRY_RUN" <<'PYEOF'
import sys, os, subprocess, hashlib

manifest, cache_dir, chapter, track, do_all, dry_run = sys.argv[1:7]
do_all = do_all == "1"
dry_run = dry_run == "1"

try:
    import yaml
except ImportError:
    sys.exit("error: PyYAML is not installed. Run: python3 -m pip install --user pyyaml")

with open(manifest, encoding="utf-8") as fh:
    doc = yaml.safe_load(fh) or {}

models = doc.get("models") or []
if not models:
    print("The manifest has no model pins yet.")
    print("This is expected before the hardware baseline phase fills them in.")
    sys.exit(0)

def wanted(m):
    if not do_all:
        if chapter and int(chapter) not in (m.get("chapters") or []):
            return False
    if track and track not in (m.get("tracks") or ["cuda", "strix"]):
        return False
    return True

selected = [m for m in models if wanted(m)]
if not selected:
    scope = "all chapters" if do_all else f"chapter {chapter}"
    print(f"Nothing to fetch for {scope}" + (f" on track {track}." if track else "."))
    sys.exit(0)

total_gb = sum(f.get("size_gb", 0) for m in selected for f in (m.get("files") or []))
print(f"{len(selected)} model(s), about {total_gb:.1f} GB, into {cache_dir}")
print()

def digest(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for block in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()

failures = 0
for m in selected:
    mid = m["id"]
    target = os.path.join(cache_dir, mid)
    print(f"  {mid}  ({m.get('purpose','')})")
    lic = m.get("licence", "unknown")
    if m.get("commercial_use_eu") is False:
        print(f"    licence: {lic}  NOTE: does not permit commercial use by an EU-domiciled company")
    else:
        print(f"    licence: {lic}")

    for f in (m.get("files") or []):
        name, want = f["name"], f.get("sha256")
        dest = os.path.join(target, name)
        if os.path.exists(dest) and want:
            if digest(dest) == want:
                print(f"    have    {name}")
                continue
            print(f"    REFETCH {name} (checksum mismatch)")
        if dry_run:
            print(f"    would fetch {name} ({f.get('size_gb','?')} GB)")
            continue
        os.makedirs(target, exist_ok=True)
        cmd = ["hf", "download", m["repo"], name,
               "--revision", str(m["revision"]),
               "--local-dir", target]
        print(f"    fetch   {name} ({f.get('size_gb','?')} GB)")
        if subprocess.call(cmd) != 0:
            print(f"    FAILED  {name}")
            failures += 1
            continue
        if want and digest(dest) != want:
            print(f"    FAILED  {name}: checksum does not match the pin")
            failures += 1

print()
if failures:
    print(f"{failures} file(s) failed. Re-run to resume.")
    sys.exit(1)
print("Done." if not dry_run else "Dry run complete, nothing downloaded.")
PYEOF

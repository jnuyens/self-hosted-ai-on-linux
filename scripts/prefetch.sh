#!/usr/bin/env bash
# Fetch the models a chapter needs, from the pins in models.yaml.
#
# A transfer that stops part way continues from the byte it stopped at the next
# time you run this. Every file, fetched now or found already in the cache, is
# then checked against the sha256 pinned in models.yaml.
#
# Usage:
#   ./scripts/prefetch.sh --chapter 2
#   ./scripts/prefetch.sh --chapter 2 --track strix
#   ./scripts/prefetch.sh --all
#   ./scripts/prefetch.sh --chapter 2 --dry-run
#   ./scripts/prefetch.sh --all --verify-only
#
# --dry-run     list what would be fetched, with sizes, and change nothing
# --verify-only hash every pinned file already in the cache and report have,
#               mismatch or missing per file; changes nothing, needs no network,
#               exits 0 only when every pinned file is present and correct
#
# On a Linux Belgium lab machine the cache is already seeded and this is a no-op.
# This script makes its own run online even when the lab environment file has
# set the Hugging Face tools offline: it is the one script in the course whose
# job is to reach the network.

# How it works, for whoever maintains it.
#
# Each file is requested from the revision pinned resolve URL
#   <base>/<repo>/resolve/<40 hex revision>/<file>
# on every run, because the redirect target behind it is presigned and expires.
# curl follows the redirect and continues a partial download with a Range
# request. The bytes land in <file>.part and are moved into place only when the
# size and the sha256 both match the manifest, so a half finished file never
# sits at the real name. The hub's own download command does not do this: it
# writes to a process unique temporary file and deletes it on exit, so an
# interrupted transfer starts again from zero.
#
# No account token is ever read or sent. A manifest entry marked gated is
# refused by name, so there is no token path to get wrong.
#
# The interpreter. The embedded Python runs as "$PYTHON_BIN" -I. The -I flag is
# deliberate: it ignores user site packages and PYTHON* variables, so a
# participant's environment cannot inject a module into a script that parses a
# manifest and builds URLs. Do not remove it to fix a module path problem.
# A side effect is that PyYAML installed with pip --user is invisible here.
#
# PYTHON_BIN defaults to python3 ON PURPOSE. Participants have no virtual
# environment, and the lab image installs PyYAML from the distribution into the
# system site packages, which -I does honour. COURSE_PYTHON exists for the test
# suite and for a build machine whose PyYAML sits in user site packages. Never
# change the default to a virtual environment path: it would break every
# participant.

set -euo pipefail

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

MANIFEST="${COURSE_MANIFEST:-$REPO_ROOT/models.yaml}"
CACHE_DIR="${COURSE_MODEL_CACHE:-/srv/course-models}"
HF_BASE="${COURSE_HF_BASE:-https://huggingface.co}"
PYTHON_BIN="${COURSE_PYTHON:-python3}"
CHAPTER=""
TRACK="${TRACK_ID:-}"
ALL=0
DRY_RUN=0
VERIFY_ONLY=0

# The lab environment sets the Hugging Face tools offline. Fetching is the one
# job that needs the network, so this process is online regardless.
unset HF_HUB_OFFLINE

usage() { sed -n '2,/^$/p' "$SELF" | sed '$d' | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --chapter)     CHAPTER="${2:?--chapter needs a number}"; shift 2 ;;
    --track)       TRACK="${2:?--track needs cuda or strix}"; shift 2 ;;
    --all)         ALL=1; shift ;;
    --dry-run)     DRY_RUN=1; shift ;;
    --verify-only) VERIFY_ONLY=1; shift ;;
    -h|--help)     usage 0 ;;
    *) echo "unknown argument: $1" >&2; usage 1 ;;
  esac
done

if [ -z "$CHAPTER" ] && [ "$ALL" -eq 0 ]; then
  echo "error: give --chapter N or --all" >&2
  usage 1
fi

case "$CHAPTER" in
  ''|*[!0-9]*) if [ -n "$CHAPTER" ]; then echo "error: --chapter needs a number, got '$CHAPTER'" >&2; exit 1; fi ;;
esac

if [ ! -r "$MANIFEST" ]; then
  echo "error: no manifest at $MANIFEST" >&2
  exit 1
fi

if [ -n "$TRACK" ] && [ "$TRACK" != "cuda" ] && [ "$TRACK" != "strix" ]; then
  echo "error: track must be 'cuda' or 'strix', got '$TRACK'" >&2
  exit 1
fi

"$PYTHON_BIN" -I - "$MANIFEST" "$CACHE_DIR" "$CHAPTER" "$TRACK" "$ALL" "$DRY_RUN" "$VERIFY_ONLY" "$HF_BASE" <<'PYEOF'
import sys, os, re, hashlib, shutil, subprocess

manifest, cache_dir, chapter, track, do_all, dry_run, verify_only, hf_base = sys.argv[1:9]
do_all = do_all == "1"
dry_run = dry_run == "1"
verify_only = verify_only == "1"

try:
    import yaml
except ImportError:
    sys.exit(
        "error: this interpreter cannot import PyYAML. The script runs python with -I,\n"
        "which ignores user site packages by design, so 'pip install --user' cannot\n"
        "help. Install the distribution package (Ubuntu: sudo apt install python3-yaml),\n"
        "or set COURSE_PYTHON to a virtual environment's python3 that has PyYAML."
    )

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

# Manifest values become a path and a URL, so they are checked before anything
# is requested. One error line per bad value.
ID_RE = re.compile(r"^[a-z0-9-]+$")
PART_RE = re.compile(r"^[A-Za-z0-9._-]+$")
REV_RE = re.compile(r"^[0-9a-f]{40}$")
SHA_RE = re.compile(r"^[0-9a-f]{64}$")

def plain(s):
    return bool(PART_RE.match(s)) and s not in (".", "..")

problems = []
for m in selected:
    mid = str(m.get("id", ""))
    who = f"model {mid or '(no id)'}"
    if not ID_RE.match(mid):
        problems.append(f"error: {who}: id '{mid}' must be lowercase letters, digits and hyphens")
    if m.get("gated"):
        problems.append(
            f"error: {who}: gated repositories need an account and are out of scope for "
            "the pre-seed, so this script never handles a token. Remove the entry or fetch it by hand"
        )
    repo = str(m.get("repo", ""))
    parts = repo.split("/")
    if len(parts) != 2 or not all(plain(p) for p in parts):
        problems.append(f"error: {who}: repository '{repo}' must be owner/name of letters, digits, dot, underscore and hyphen")
    rev = str(m.get("revision", ""))
    if not REV_RE.match(rev):
        problems.append(f"error: {who}: revision '{rev}' must be exactly 40 lowercase hex characters")
    for f in (m.get("files") or []):
        name = str(f.get("name", ""))
        sha = str(f.get("sha256", ""))
        if not plain(name):
            problems.append(f"error: {who}: file name '{name}' must be a flat name with no slash and no parent directory reference")
        if not SHA_RE.match(sha):
            problems.append(f"error: {who}: sha256 '{sha}' for {name} must be exactly 64 lowercase hex characters")
if problems:
    for line in problems:
        print(line)
    sys.exit(1)

def size_bytes(f):
    if f.get("size_bytes") is not None:
        return int(f["size_bytes"])
    if f.get("size_gb") is not None:
        return int(float(f["size_gb"]) * 1e9)
    return 0

total = sum(size_bytes(f) for m in selected for f in (m.get("files") or []))
print(f"{len(selected)} model(s), about {total / 1e9:.1f} GB, into {cache_dir}")
print()

def digest(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for block in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()

def describe(f):
    if f.get("size_bytes") is not None:
        return f"{int(f['size_bytes'])} bytes"
    if f.get("size_gb") is not None:
        return f"about {f['size_gb']} GB"
    return "size unknown"

def expected_size(url):
    """Size from the hub's own header, falling back to content-length, else None."""
    r = subprocess.run(
        ["curl", "-s", "-I", "-L", "--fail", "--max-time", "60", "--retry", "2", url],
        capture_output=True, text=True,
    )
    if r.returncode != 0:
        return None
    blocks = [b for b in re.split(r"\r?\n\r?\n", r.stdout) if b.strip()]
    for b in blocks:
        m = re.search(r"^x-linked-size:\s*(\d+)", b, re.I | re.M)
        if m:
            return int(m.group(1))
    if blocks:
        m = re.search(r"^content-length:\s*(\d+)", blocks[-1], re.I | re.M)
        if m:
            return int(m.group(1))
    return None

if verify_only:
    counts = {"have": 0, "mismatch": 0, "missing": 0}
    for m in selected:
        print(f"  {m['id']}")
        for f in (m.get("files") or []):
            name, want = f["name"], f["sha256"]
            dest = os.path.join(cache_dir, m["id"], name)
            if not os.path.isfile(dest):
                state = "missing"
            elif digest(dest) == want:
                state = "have"
            else:
                state = "mismatch"
            counts[state] += 1
            print(f"    {state:<8}{name}")
    print()
    print(f"verify: {counts['have']} have, {counts['mismatch']} mismatch, {counts['missing']} missing")
    sys.exit(0 if counts["mismatch"] == 0 and counts["missing"] == 0 else 1)

if not dry_run and shutil.which("curl") is None:
    sys.exit("error: curl is required to fetch models and was not found on PATH")

quiet = "--progress-bar" if sys.stderr.isatty() else "-sS"
curl_flags = f"-L -C - --fail --retry 5 --retry-all-errors --retry-delay 2 {quiet}".split()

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
        name, want = f["name"], f["sha256"]
        dest = os.path.join(target, name)
        part = dest + ".part"
        if os.path.isfile(dest):
            if digest(dest) == want:
                print(f"    have    {name}")
                continue
            print(f"    REFETCH {name} (checksum mismatch)")
        if dry_run:
            print(f"    would fetch {name} ({describe(f)})")
            continue
        os.makedirs(target, exist_ok=True)
        url = f"{hf_base.rstrip('/')}/{m['repo']}/resolve/{m['revision']}/{name}"
        size = expected_size(url)
        have = os.path.getsize(part) if os.path.isfile(part) else 0
        if size is not None and have > size:
            os.remove(part)
            have = 0
        if have:
            print(f"    resume  {name} from byte {have}")
        else:
            print(f"    fetch   {name} ({describe(f)})")
        if size is None or have != size:
            rc = subprocess.call(["curl", *curl_flags, "--output", part, url])
            if rc != 0:
                print(f"    FAILED  {name}: curl exit {rc}; the partial file is kept, run again to continue")
                failures += 1
                continue
        if not os.path.isfile(part):
            print(f"    FAILED  {name}: the fetch reported success but left no file at {part}")
            failures += 1
            continue
        got = os.path.getsize(part)
        if size is not None and got < size:
            print(f"    FAILED  {name}: incomplete, {got} of {size} bytes; run again to continue")
            failures += 1
            continue
        if size is not None and got > size:
            os.remove(part)
            print(f"    FAILED  {name}: {got} bytes is more than the expected {size}; discarded, run again")
            failures += 1
            continue
        if digest(part) != want:
            os.remove(part)
            print(f"    FAILED  {name}: checksum does not match the pin; discarded, run again")
            failures += 1
            continue
        os.replace(part, dest)
        print(f"    ok      {name}")

print()
if failures:
    print(f"{failures} file(s) failed. Run the same command again: partial files are kept and continue from where they stopped.")
    sys.exit(1)
print("Done." if not dry_run else "Dry run complete, nothing downloaded.")
PYEOF

#!/usr/bin/env bash
# whats_new.sh: release notes for a Siren build.
#
# Writes:
#   docs/app-store/what-to-test.txt  TestFlight's "What to Test": the commits since the last upload's tag
#   docs/app-store/whats-new.txt     the App Store's "What's New": the changelog's [Unreleased] section, or the
#                                    commits since the last release tag (v<version>) when that section is empty
# `claude -p` rewrites each into short bullets. Without claude, or when its answer doesn't parse, the changelog lines or
# commit subjects are used as they are, so a deploy never waits on the AI. Dependabot bumps are left out.
#
# Usage: whats_new.sh [tag-prefix]   (build, the default, or build/tv)
# Env:   WHATS_NEW_MODEL   claude model (default: sonnet)
#        WHATS_NEW_AI=0    use the commit subjects and changelog lines as they are

set -euo pipefail

PREFIX="${1:-build}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
MODEL="${WHATS_NEW_MODEL:-sonnet}"
TEST_PATH="docs/app-store/what-to-test.txt"
NEW_PATH="docs/app-store/whats-new.txt"
mkdir -p docs/app-store

BUILD_SINCE="$(git describe --tags --abbrev=0 --match "$PREFIX/[0-9]*" 2>/dev/null || true)"
RELEASE_SINCE="$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || true)"
range() { [ -n "$1" ] && echo "$1..HEAD" || echo "-20"; }
subjects() { git log --no-merges --format='- %s' $(range "$1") | grep -v -E '^- Bump ' || true; }
UNRELEASED="$(awk '/^## \[Unreleased\]/{on=1; next} /^## \[/{on=0} on' CHANGELOG.md | sed '/^[[:space:]]*$/d')"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# polish <out.json> <source> <instructions>: a JSON array of bullets, or [] to fall back to the source lines.
polish() {
  printf '[]' >"$1"
  if [ "${WHATS_NEW_AI:-1}" = "0" ]; then echo "whats_new: AI off (WHATS_NEW_AI=0)."; return; fi
  if ! command -v claude >/dev/null 2>&1; then echo "whats_new: claude not on PATH; using the source lines."; return; fi
  if [ -z "${2//[[:space:]]/}" ]; then return; fi
  printf '%s\n\n=== source ===\n%s' "$3" "$2" | claude -p --model "$MODEL" 2>/dev/null | sed '/^```/d' >"$1.raw" || true
  if python3 -c "import json,sys; assert isinstance(json.load(open(sys.argv[1])), list)" "$1.raw" 2>/dev/null; then
    mv "$1.raw" "$1"
  else
    echo "whats_new: claude's answer didn't parse; using the source lines."
  fi
}

ABOUT="Siren is an Audiobookshelf client for iPhone, iPad and Apple Watch, for a household that shares one server: it
plays, downloads and syncs books, requests books you don't have, sends a book to someone in your house and suggests what
to listen to next (some of that with Siren Pro)."
RULES="Rules:
- Each bullet is one plain sentence in the present tense. No version or build numbers, no jargon, no metaphors.
- Merge related lines into one bullet. Drop internal work (refactors, tooling, docs, screenshots, tests, dependencies).
- Never invent anything that isn't in the source.
- Output ONLY a JSON array of strings. No preamble, no code fences."

TEST_SOURCE="$(subjects "$BUILD_SINCE")"
if [ -n "$UNRELEASED" ]; then NEW_SOURCE="$UNRELEASED"; else NEW_SOURCE="$(subjects "$RELEASE_SINCE")"; fi
echo "whats_new: What to Test since ${BUILD_SINCE:-the last 20 commits}, What's New from $([ -n "$UNRELEASED" ] && echo "the changelog" || echo "the commits since ${RELEASE_SINCE:-the last 20}") ($MODEL)"

polish "$TMP/test.json" "$TEST_SOURCE" "You are writing TestFlight's 'What to Test' note for a new beta build of Siren.
$ABOUT Below are the commits since the last build.

Write 1-5 short bullets: what changed in this build and what a tester should try. If nothing changed that a tester can
see, return [\"Fixes behind the scenes; nothing new to try.\"].
$RULES"

polish "$TMP/new.json" "$NEW_SOURCE" "You are writing the App Store 'What's New' notes for a release of Siren.
$ABOUT Below is what changed since the last release.

Write 2-6 short bullets about what someone with an Audiobookshelf server gets from this release, most important first.
If nothing is user-facing, return [\"Fixes and improvements.\"].
$RULES"

TEST_SOURCE="$TEST_SOURCE" NEW_SOURCE="$NEW_SOURCE" TMP="$TMP" TEST_PATH="$TEST_PATH" NEW_PATH="$NEW_PATH" python3 - <<'PY'
import json, os, re
from pathlib import Path

def bullets(name, source, fallback):
    items = json.loads(Path(os.environ["TMP"], name).read_text() or "[]")
    if not items:
        items = [re.sub(r"^[-*]\s*", "", l).strip() for l in source.splitlines() if l.strip().startswith(("-", "*"))]
    return items or [fallback]

# TestFlight's What to Test and the App Store's What's New both stop at 4000 characters.
for name, source, path, fallback in [
    ("test.json", os.environ["TEST_SOURCE"], os.environ["TEST_PATH"], "Fixes behind the scenes; nothing new to try."),
    ("new.json", os.environ["NEW_SOURCE"], os.environ["NEW_PATH"], "Fixes and improvements."),
]:
    body = "\n".join(f"- {b}" for b in bullets(name, source, fallback))[:3999]
    Path(path).write_text(body + "\n")
    print(f"whats_new: wrote {path}")
PY

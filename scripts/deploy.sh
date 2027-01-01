#!/bin/bash
set -e

# Siren deployment: bump the version, write the notes, archive and upload, then TestFlight or App Store review.
# Usage: ./scripts/deploy.sh [prod|beta] [--tv] [-y] | --preflight
#   prod  App Store (default): TestFlight as below, then submitted for review, released automatically on approval,
#         the changelog's [Unreleased] section becomes this version's, and the release is tagged v<version>. Asks
#         before it starts unless -y. Also: production, release.
#   beta  TestFlight only: upload, set "What to Test", the internal group gets it. Also: testflight.
#   --tv  the Apple TV app instead of the iPhone app (with the Watch app and widgets). Apple TV has no App Store
#         version yet, so prod --tv only attaches the build; submit it from the version page.
#   --preflight  run the release checks and exit; archives and uploads nothing.
#
# Preflight (refuses to continue): a clean git tree, the App Store Connect key, the App Store Connect app record
# and passing unit tests (scripts/test.sh).
# A menu bumps MARKETING_VERSION (patch, minor or major) in the project; the app, Watch app, widgets and TV app share
# it. The build number is a timestamp: the iOS target's "Set Build Number" phase sets it for the app, Watch app and
# widgets, and this script passes one to the TV build. Signing goes through the Apple account signed in to Xcode: with
# the API key flags, Xcode gets a 401 when it registers Siren's IDs (2026-11-24). The key in .asc.local is for
# scripts/asc.mjs. Every upload is tagged build/<n> (build/tv/<n>); scripts/whats_new.sh writes "What to Test" from the
# commits since the last one, and the App Store's What's New from the changelog's [Unreleased] section. A production
# release ends with scripts/close-shipped-issues.sh, which comments on and closes the issues it fixes.
# Env: SIREN_SKIP_WHATS_NEW=1 keeps the existing notes; WHATS_NEW_MODEL picks claude's model (default sonnet).

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; CYAN='\033[0;36m'; NC='\033[0m'

PROJECT="Siren/Siren.xcodeproj/project.xcproj"
NOTES="docs/app-store/what-to-test.txt"
WHATS_NEW="docs/app-store/whats-new.txt"

# release_preflight: runs every check, prints each failure, returns non-zero if any failed.
release_preflight() {
    local fail=0 tool KEY_PATH
    for tool in xcodebuild node git python3 jq; do
        command -v $tool >/dev/null 2>&1 || { echo -e "${RED}✗ $tool not found${NC}"; fail=1; }
    done
    if [ ! -f .asc.local ]; then
        echo -e "${RED}✗ .asc.local not found (the App Store Connect key flags)${NC}"; fail=1
    else
        KEY_PATH=$(sed -n 's/.*-authenticationKeyPath \([^ ]*\).*/\1/p' .asc.local); KEY_PATH="${KEY_PATH/#\~/$HOME}"
        [ -f "$KEY_PATH" ] || { echo -e "${RED}✗ API key not found at $KEY_PATH${NC}"; fail=1; }
    fi
    if [ -n "$(git status --porcelain)" ]; then
        echo -e "${RED}✗ The git tree is dirty; commit or stash first:${NC}"; git status --short | sed 's/^/    /'; fail=1
    else
        echo -e "${GREEN}✓ git tree clean${NC}"
    fi
    command -v node >/dev/null 2>&1 && { node scripts/asc.mjs check || fail=1; }
    scripts/test.sh || fail=1
    return $fail
}

LANE="release"; ASSUME_YES=0; TV=0
for arg in "$@"; do
    case "$arg" in
        --preflight) release_preflight && echo -e "${GREEN}✓ Preflight passed${NC}"; exit $? ;;
        beta|testflight) LANE="beta" ;;
        prod|production|release) LANE="release" ;;
        --tv) TV=1 ;;
        -y|--yes) ASSUME_YES=1 ;;
        *) echo -e "${RED}Usage: $0 [prod|beta] [--tv] [-y] | --preflight${NC}"; exit 1 ;;
    esac
done
if [ "$TV" = "1" ]; then
    SCHEME="Siren TV"; DESTINATION="generic/platform=tvOS"; PLATFORM="TV_OS"; TAG="build/tv"; DEVICE="Apple TV"
    EXTRA=(CURRENT_PROJECT_VERSION="$(date -u +%s)")
else
    SCHEME="Siren"; DESTINATION="generic/platform=iOS"; PLATFORM="IOS"; TAG="build"; DEVICE="iPhone, iPad and Watch"
    EXTRA=()
fi
LANE_LABEL="TestFlight"
[ "$LANE" = "release" ] && LANE_LABEL="App Store (production)"

echo ""
echo -e "${CYAN}════════════════════════════════════════════════════════════${NC}"
echo -e "${CYAN}      SIREN DEPLOYMENT → ${LANE_LABEL} (${DEVICE})${NC}"
echo -e "${CYAN}════════════════════════════════════════════════════════════${NC}"
echo ""

echo -e "${BLUE}Pre-flight checks...${NC}"
release_preflight || { echo -e "${RED}Preflight failed; nothing was archived${NC}"; exit 1; }
echo -e "${GREEN}✓ Pre-flight checks passed${NC}"
echo ""

# ─── Version ─────────────────────────────────────────────────────────
CURRENT_VERSION=$(grep -m1 '"MARKETING_VERSION":' "$PROJECT" | sed 's/.*: *"//;s/".*//')
MAJOR=$(echo "$CURRENT_VERSION" | cut -d. -f1); MINOR=$(echo "$CURRENT_VERSION" | cut -d. -f2); PATCH=$(echo "$CURRENT_VERSION" | cut -d. -f3)
[ -z "$MINOR" ] && MINOR=0
[ -z "$PATCH" ] && PATCH=0
echo -e "Current version: ${YELLOW}${CURRENT_VERSION}${NC}"
LAST_RELEASE=$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || true)
[ "$LAST_RELEASE" = "v${CURRENT_VERSION}" ] \
    && echo -e "${YELLOW}${CURRENT_VERSION} is already released (${LAST_RELEASE}); App Store Connect won't take new builds for it. Bump it.${NC}"
echo ""
echo -e "${BLUE}Bump version?${NC}"
echo "  1) Keep               -> ${CURRENT_VERSION}"
echo "  2) Patch (bug fix)    -> ${MAJOR}.${MINOR}.$(( PATCH + 1 ))"
echo "  3) Minor (new feature)-> ${MAJOR}.$(( MINOR + 1 )).0"
echo "  4) Major              -> $(( MAJOR + 1 )).0.0"
echo ""
# From /dev/tty: without a terminal (or with -y) it's option 1, or option 2 if this version is already released.
bump_choice=""
[ "$LAST_RELEASE" = "v${CURRENT_VERSION}" ] && bump_choice=2
[ "$ASSUME_YES" = "0" ] && { read -r -p "Enter choice [1-4] (default: ${bump_choice:-1}): " c </dev/tty && [ -n "$c" ] && bump_choice=$c; }
VERSION="$CURRENT_VERSION"
case "$bump_choice" in
    2) VERSION="${MAJOR}.${MINOR}.$(( PATCH + 1 ))" ;;
    3) VERSION="${MAJOR}.$(( MINOR + 1 )).0" ;;
    4) VERSION="$(( MAJOR + 1 )).0.0" ;;
esac
echo -e "Version: ${GREEN}${VERSION}${NC}"

# The tree was clean, so a failure before the upload puts the bump and the changelog back; after an upload the
# version is spent and stays.
SPENT=0
revert_on_failure() {
    local status=$?
    if [ $status -ne 0 ] && [ $SPENT -eq 0 ]; then
        git checkout -- "$PROJECT" CHANGELOG.md 2>/dev/null || true
        echo -e "${YELLOW}Reverted the version bump${NC}"
    fi
}
trap revert_on_failure EXIT
sed -i '' "s/\"MARKETING_VERSION\": \"[^\"]*\"/\"MARKETING_VERSION\": \"${VERSION}\"/" "$PROJECT"
echo ""

# ─── Notes ───────────────────────────────────────────────────────────
echo -e "${BLUE}[1/4] Writing What to Test and What's New...${NC}"
mkdir -p docs/app-store
if [ "${SIREN_SKIP_WHATS_NEW:-0}" = "1" ]; then
    echo -e "${YELLOW}Keeping the existing notes (SIREN_SKIP_WHATS_NEW=1)${NC}"
else
    scripts/whats_new.sh "$TAG" || echo -e "${YELLOW}⚠ Notes failed; continuing with the existing ones${NC}"
fi
[ -f "$NOTES" ] || echo "- Fixes behind the scenes; nothing new to try." >"$NOTES"
[ -f "$WHATS_NEW" ] || echo "- Fixes and improvements." >"$WHATS_NEW"
echo -e "${GREEN}What to Test:${NC}"; sed 's/^/    /' "$NOTES"
if [ "$LANE" = "release" ]; then echo -e "${GREEN}What's New:${NC}"; sed 's/^/    /' "$WHATS_NEW"; fi
echo ""

# The changelog's [Unreleased] section becomes this version's, under a new empty [Unreleased].
if [ "$LANE" = "release" ]; then
    VERSION="$VERSION" python3 - <<'PY'
import os, re
from datetime import date
from pathlib import Path

path, version = Path("CHANGELOG.md"), os.environ["VERSION"]
text = path.read_text()
if not re.search(rf"^## \[{re.escape(version)}\]", text, flags=re.M):
    text = text.replace("## [Unreleased]\n", f"## [Unreleased]\n\n## [{version}] - {date.today().isoformat()}\n", 1)
    path.write_text(text)
PY
fi

# Production submits for review and releases on approval, so confirm first. Read from /dev/tty: claude can drain the
# inherited stdin, and a read that hits EOF would end the script under set -e before the check.
if [ "$LANE" = "release" ] && [ "$ASSUME_YES" = "0" ]; then
    echo -e "${YELLOW}This uploads ${VERSION} (${DEVICE}) and submits it to App Review, released on approval.${NC}"
    confirm=""
    read -r -p "Continue? (y/N): " confirm </dev/tty || confirm=""
    [[ "$confirm" =~ ^[Yy]$ ]] || { echo -e "${RED}Aborted${NC}"; exit 1; }
    echo ""
fi

# ─── Archive ─────────────────────────────────────────────────────────
LOG="build/deploy.log"; mkdir -p build; : >"$LOG"
ARCHIVE="build/$SCHEME.xcarchive"
rm -rf "$ARCHIVE" build/export
echo -e "${BLUE}[2/4] Archiving ${SCHEME} (log: ${LOG})...${NC}"
xcodebuild -project Siren/Siren.xcodeproj -scheme "$SCHEME" -configuration Release -destination "$DESTINATION" \
    -archivePath "$ARCHIVE" -allowProvisioningUpdates ${EXTRA[@]+"${EXTRA[@]}"} archive >>"$LOG" 2>&1 \
    || { grep -E "error:" "$LOG" | sort -u | head -20; echo -e "${RED}Archive failed; see $LOG${NC}"; exit 1; }
BUILD=$(/usr/libexec/PlistBuddy -c "Print :ApplicationProperties:CFBundleVersion" "$ARCHIVE/Info.plist")
echo -e "${GREEN}✓ Archived ${VERSION} (build ${BUILD})${NC}"
echo ""

# ─── Upload ──────────────────────────────────────────────────────────
echo -e "${BLUE}[3/4] Uploading to App Store Connect...${NC}"
SPENT=1
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist scripts/ExportOptions.plist \
    -exportPath build/export -allowProvisioningUpdates >>"$LOG" 2>&1 \
    || { grep -E "error" "$LOG" | sort -u | tail -20; echo -e "${RED}Upload failed; see $LOG${NC}"; exit 1; }
echo -e "${GREEN}✓ Uploaded build ${BUILD}${NC}"
echo ""

# ─── Commit and tag ──────────────────────────────────────────────────
# What shipped: the version and the changelog. Only these paths, so other work stays unstaged.
# The notes in docs/app-store/ are gitignored and stay local.
echo -e "${BLUE}Committing the release files...${NC}"
git add "$PROJECT" CHANGELOG.md
if git diff --cached --quiet; then
    echo -e "${YELLOW}Nothing new to commit${NC}"
elif [ "$LANE" = "release" ]; then
    git commit -q -m "Release ${VERSION} (build ${BUILD})"
else
    git commit -q -m "TestFlight ${VERSION} (build ${BUILD})"
fi
git tag -f "${TAG}/${BUILD}" >/dev/null
[ "$LANE" = "release" ] && [ "$TV" = "0" ] && ! git rev-parse -q --verify "refs/tags/v${VERSION}" >/dev/null \
    && git tag -a "v${VERSION}" -m "Release ${VERSION} (build ${BUILD})"
git push -q && git push -q --tags 2>/dev/null && echo -e "${GREEN}✓ Committed, tagged ${TAG}/${BUILD} and pushed${NC}" \
    || echo -e "${YELLOW}⚠ Push failed; run git push && git push --tags${NC}"
echo ""

# ─── App Store Connect ───────────────────────────────────────────────
echo -e "${BLUE}[4/4] TestFlight${NC}"
ASC_PLATFORMS="$PLATFORM" node scripts/asc.mjs testflight "$BUILD" "$NOTES"
if [ "$LANE" = "release" ]; then
    echo -e "${BLUE}App Store review${NC}"
    # 3: the first version, left for the version page. 4: another version is still in review.
    set +e; ASC_PLATFORMS="$PLATFORM" node scripts/asc.mjs release "$VERSION" "$BUILD" "$WHATS_NEW"; status=$?; set -e
    [ $status -eq 0 ] || [ $status -eq 3 ] || [ $status -eq 4 ] || exit $status
    # Tell the reporters: comment on the issues this release fixes ("Fixes #N" in a commit), with the version, and
    # close the open ones. Not for Apple TV, which isn't on the App Store yet.
    if [ "$TV" = "0" ]; then
        echo -e "${BLUE}Issues fixed in ${VERSION}${NC}"
        WHERE="It's on TestFlight now and reaches the App Store once Apple approves it."
        [ $status -eq 4 ] && WHERE="It's on TestFlight now. It hasn't been submitted to the App Store yet."
        BUILD="$BUILD" scripts/close-shipped-issues.sh "$VERSION" "$WHERE"
    fi
fi

echo ""
echo -e "${GREEN}════════════════════════════════════════════════════════════${NC}"
echo -e "${GREEN}            SIREN DEPLOYMENT COMPLETE${NC}"
echo -e "${GREEN}════════════════════════════════════════════════════════════${NC}"
echo -e "Version: ${CYAN}${VERSION} (build ${BUILD})${NC} → ${CYAN}${LANE_LABEL}${NC}"
echo ""

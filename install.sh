#!/bin/bash
#
# One-line installer for MacGesture:
#
#   curl -fsSL https://raw.githubusercontent.com/is-harshul/mac-gesture/main/install.sh | bash
#
# Downloads the latest release DMG from GitHub, copies MacGesture.app into
# /Applications (replacing an older copy) and opens it.
#
# Why this skips the "app is damaged" warning: macOS only checks apps that
# carry the quarantine flag, which browsers add to downloads. curl doesn't add
# it, so the app opens without the manual `xattr -cr` step. The script still
# clears any leftover attributes from an older copy.
#
# Environment (mostly for testing):
#   MACGESTURE_INSTALL_DIR  install somewhere other than /Applications
#   MACGESTURE_NO_OPEN=1    don't open the app afterwards

set -euo pipefail

REPO="is-harshul/mac-gesture"
APP="MacGesture.app"
INSTALL_DIR="${MACGESTURE_INSTALL_DIR:-/Applications}"
TARGET="${INSTALL_DIR}/${APP}"

say()  { printf '\033[1m%s\033[0m\n' "$*"; }
fail() { printf '\033[31mError:\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "MacGesture is a macOS app."
if [ "$(uname -m)" != "arm64" ]; then
    fail "The release is built for Apple silicon. On an Intel Mac, build it from source: https://github.com/${REPO}#build-from-source"
fi

WORK="$(mktemp -d)"
MOUNT="${WORK}/mount"
cleanup() {
    hdiutil detach "$MOUNT" -quiet 2>/dev/null || true
    rm -rf "$WORK"
}
trap cleanup EXIT

say "Finding the latest MacGesture release…"
# github.com/<repo>/releases/latest redirects to the newest tag's page. Reading
# the tag from that redirect avoids the GitHub API, whose 60-requests-an-hour
# limit per IP is easy to hit on a shared office network.
LATEST="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/${REPO}/releases/latest")" || true
TAG="${LATEST##*/}"
case "$TAG" in
    v[0-9]*) ;;
    *) fail "Couldn't find the latest release. Download it by hand: https://github.com/${REPO}/releases/latest" ;;
esac
# Release assets are named MacGesture-<version>.dmg (see release.yml).
DMG_URL="https://github.com/${REPO}/releases/download/${TAG}/MacGesture-${TAG#v}.dmg"

say "Downloading ${DMG_URL##*/}…"
curl -fL --progress-bar "$DMG_URL" -o "${WORK}/MacGesture.dmg"

mkdir -p "$MOUNT"
hdiutil attach "${WORK}/MacGesture.dmg" -nobrowse -readonly -quiet -mountpoint "$MOUNT"
[ -d "${MOUNT}/${APP}" ] || fail "The DMG doesn't contain ${APP}."

# Quit a running copy before replacing it, so the new one starts clean.
if [ "$INSTALL_DIR" = "/Applications" ] && pgrep -x MacGesture >/dev/null 2>&1; then
    say "Quitting the running MacGesture…"
    osascript -e 'quit app "MacGesture"' >/dev/null 2>&1 || pkill -x MacGesture || true
    sleep 1
fi

say "Installing to ${INSTALL_DIR}…"
mkdir -p "$INSTALL_DIR"
# /Applications is writable for admin users; fall back to sudo otherwise.
SUDO=""
[ -w "$INSTALL_DIR" ] || SUDO="sudo"
$SUDO rm -rf "$TARGET"
$SUDO ditto "${MOUNT}/${APP}" "$TARGET"
$SUDO xattr -cr "$TARGET"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "${TARGET}/Contents/Info.plist" 2>/dev/null || echo "?")"
say "MacGesture ${VERSION} is installed."

if [ "${MACGESTURE_NO_OPEN:-0}" != "1" ]; then
    open "$TARGET"
    echo
    echo "Next: allow Accessibility when asked (System Settings → Privacy & Security → Accessibility)."
    echo "Updating from an older version? If it says it still needs access, click"
    echo "\"Allow Accessibility access…\" in the menu bar popover to refresh the permission."
    echo "Then open Settings → Edges & corners → Try your gestures."
fi

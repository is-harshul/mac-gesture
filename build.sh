#!/bin/bash
# ============================================================================
# MacGesture — Build Script
# ============================================================================
# Generates the app icon, compiles Swift, and packages into a .app bundle.
#
# Usage:
#   chmod +x build.sh
#   ./build.sh
#
# Requirements:
#   macOS 12+, Xcode Command Line Tools (xcode-select --install)
#   Optional: brew install librsvg (for SVG icon generation)
# ============================================================================

set -e

APP_NAME="MacGesture"
BUILD_DIR="./build"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS="${CONTENTS}/MacOS"
RESOURCES="${CONTENTS}/Resources"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "========================================"
echo "  Building ${APP_NAME}"
echo "========================================"
echo ""

# ── Clean ──
rm -rf "${BUILD_DIR}"
mkdir -p "${MACOS}" "${RESOURCES}"

# ==========================================
# Step 1: Generate Icon
# ==========================================
echo "🎨 Step 1: Generating app icon..."
ICNS_FILE="${SCRIPT_DIR}/AppIcon.icns"
SVG_FILE="${SCRIPT_DIR}/icon.svg"
PNG_1024="${SCRIPT_DIR}/_icon_1024.png"
ICONSET="${SCRIPT_DIR}/_AppIcon.iconset"

if [ -f "$ICNS_FILE" ]; then
    echo "   Using existing AppIcon.icns"
else
    if command -v rsvg-convert &>/dev/null; then
        rsvg-convert -w 1024 -h 1024 "$SVG_FILE" -o "$PNG_1024"
    elif command -v /usr/bin/qlmanage &>/dev/null; then
        /usr/bin/qlmanage -t -s 1024 -o "${SCRIPT_DIR}" "$SVG_FILE" 2>/dev/null
        mv "${SCRIPT_DIR}/icon.svg.png" "$PNG_1024" 2>/dev/null || true
    else
        echo "   ⚠️  No SVG converter. Install: brew install librsvg"
        PNG_1024=""
    fi

    if [ -n "$PNG_1024" ] && [ -f "$PNG_1024" ]; then
        rm -rf "$ICONSET" && mkdir -p "$ICONSET"
        for size in 16 32 64 128 256 512 1024; do
            sips -z "$size" "$size" "$PNG_1024" --out "${ICONSET}/icon_${size}x${size}.png" >/dev/null 2>&1
        done
        cp "${ICONSET}/icon_32x32.png"     "${ICONSET}/icon_16x16@2x.png"
        cp "${ICONSET}/icon_64x64.png"     "${ICONSET}/icon_32x32@2x.png"
        cp "${ICONSET}/icon_256x256.png"   "${ICONSET}/icon_128x128@2x.png"
        cp "${ICONSET}/icon_512x512.png"   "${ICONSET}/icon_256x256@2x.png"
        cp "${ICONSET}/icon_1024x1024.png" "${ICONSET}/icon_512x512@2x.png"
        rm -f "${ICONSET}/icon_64x64.png" "${ICONSET}/icon_1024x1024.png"
        iconutil -c icns "$ICONSET" -o "$ICNS_FILE"
        rm -rf "$ICONSET" "$PNG_1024"
        echo "   ✅ AppIcon.icns generated"
    fi
fi

[ -f "$ICNS_FILE" ] && cp "$ICNS_FILE" "${RESOURCES}/AppIcon.icns"

# ==========================================
# Step 2: Compile
# ==========================================
echo ""
echo "📦 Step 2: Compiling Swift..."

ARCH=$(uname -m)
echo "   Architecture: ${ARCH}"

swiftc \
    -O \
    -framework Cocoa \
    -framework ApplicationServices \
    -framework Carbon \
    -framework ServiceManagement \
    -framework CoreAudio \
    -framework IOKit \
    -o "${MACOS}/${APP_NAME}" \
    Sources/*.swift

echo "   ✅ Compiled successfully"

# ==========================================
# Step 3: Bundle
# ==========================================
echo ""
echo "📁 Step 3: Packaging app bundle..."

cp Info.plist "${CONTENTS}/Info.plist"
chmod +x "${MACOS}/${APP_NAME}"

# Read version
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "${CONTENTS}/Info.plist" 2>/dev/null || echo "unknown")

echo "   ✅ ${APP_BUNDLE}"

# ==========================================
# Step 4: Ad-hoc Code Sign
# ==========================================
echo ""
echo "🔏 Step 4: Ad-hoc code signing..."

# Accessibility permission is tied to the signature. An ad-hoc signature changes
# with every build, so macOS forgets the permission each time. Local builds use a
# stable identity when one exists (MACGESTURE_SIGN_IDENTITY, or the first Apple
# Development certificate); CI and releases stay ad-hoc.
IDENTITY="${MACGESTURE_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ] && [ -z "${CI:-}" ]; then
    IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')
fi
if [ -n "$IDENTITY" ] && codesign --force --deep --sign "$IDENTITY" "${APP_BUNDLE}" 2>/dev/null; then
    echo "   ✅ Signed with \"${IDENTITY}\" (permission survives rebuilds)"
elif codesign --force --deep --sign - "${APP_BUNDLE}" 2>/dev/null; then
    echo "   ✅ Signed (ad-hoc)"
else
    echo "   ⚠️  Signing skipped (codesign not available)"
fi
echo ""
echo "========================================"
echo "  ✅ Build successful! (v${VERSION})"
echo "========================================"
echo ""
echo "  Install:    cp -r ${APP_BUNDLE} /Applications/"
echo "  Run:        open /Applications/${APP_NAME}.app"
echo "  Create DMG: ./package_dmg.sh"
echo ""

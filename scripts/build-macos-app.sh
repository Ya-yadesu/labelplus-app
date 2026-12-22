#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
MACOS_DIR="$ROOT_DIR/macos"
DIST_DIR="$ROOT_DIR/dist"
APP_NAME="LabelPlus"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"

CONFIG="release"
SKIP_ENGINE=0
CREATE_DMG=0
ALLOW_SAME_VERSION=0

for arg in "$@"; do
    case "$arg" in
        --debug) CONFIG="debug" ;;
        --release) CONFIG="release" ;;
        --skip-engine) SKIP_ENGINE=1 ;;
        --dmg) CREATE_DMG=1 ;;
        --allow-same-version) ALLOW_SAME_VERSION=1 ;;
        -h|--help)
            echo "Usage: $0 [--debug|--release] [--skip-engine] [--dmg] [--allow-same-version]"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            echo "Usage: $0 [--debug|--release] [--skip-engine] [--dmg] [--allow-same-version]" >&2
            exit 1
            ;;
    esac
done

APP_VERSION="$(bash "$SCRIPT_DIR/sync-version.sh" --print-version)"
BUILD_NUMBER="$(bash "$SCRIPT_DIR/sync-version.sh" --print-build)"
bash "$SCRIPT_DIR/sync-version.sh" --check

if [[ "$CONFIG" == "release" && "$ALLOW_SAME_VERSION" -eq 0 ]]; then
    bash "$SCRIPT_DIR/sync-version.sh" --check-release-tag
fi

# Non-blocking heads-up if an older dist/LabelPlus.app already exists for the exact same VERSION
# with an older build number (helpful even before a git tag has been created).
if [[ "$CONFIG" == "release" && -f "$APP_BUNDLE/Contents/Info.plist" ]]; then
    PREV_VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null || true)"
    PREV_BUILD="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$PREV_VERSION" == "$APP_VERSION" && "$PREV_BUILD" =~ ^[0-9]+$ && "$BUILD_NUMBER" =~ ^[0-9]+$ && "$PREV_BUILD" -lt "$BUILD_NUMBER" ]]; then
        echo "Warning: existing $APP_BUNDLE is already v${PREV_VERSION} (build ${PREV_BUILD}), now rebuilding v${APP_VERSION} (build ${BUILD_NUMBER})." >&2
        echo "         If v${APP_VERSION} was already distributed, run './scripts/sync-version.sh --bump patch' first." >&2
    fi
fi

if [[ "$SKIP_ENGINE" -eq 0 ]]; then
    echo "==> Building Rust engine XCFramework ($CONFIG)..."
    bash "$SCRIPT_DIR/build-macos-engine.sh" "--$CONFIG" --host-only
else
    EXISTING_FW="$(find "$MACOS_DIR/Packages/LabelPlusEngine/Artifacts/labelplus_engineFFI.xcframework" -name "labelplus_engineFFI.framework" -type d 2>/dev/null | head -n 1 || true)"
    if [[ -z "$EXISTING_FW" ]]; then
        echo "Error: --skip-engine specified, but prebuilt labelplus_engineFFI.framework was not found. Re-run without --skip-engine." >&2
        exit 1
    fi
    EXISTING_FW_PLIST="$EXISTING_FW/Versions/A/Resources/Info.plist"
    if [[ ! -f "$EXISTING_FW_PLIST" ]]; then
        EXISTING_FW_PLIST="$EXISTING_FW/Resources/Info.plist"
    fi
    if [[ ! -f "$EXISTING_FW_PLIST" ]]; then
        echo "Error: --skip-engine specified, but Info.plist is missing from prebuilt $EXISTING_FW" >&2
        exit 1
    fi
    EXISTING_FW_VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$EXISTING_FW_PLIST" 2>/dev/null || true)"
    if [[ "$EXISTING_FW_VERSION" != "$APP_VERSION" ]]; then
        echo "Error: prebuilt labelplus_engineFFI.framework version ('$EXISTING_FW_VERSION') does not match VERSION ('$APP_VERSION'). Re-run without --skip-engine." >&2
        exit 1
    fi
fi

echo "==> Building macOS Swift executable ($CONFIG)..."
swift build --package-path "$MACOS_DIR" -c "$CONFIG" --product LabelPlusApp
BIN_DIR="$(swift build --package-path "$MACOS_DIR" -c "$CONFIG" --show-bin-path)"
BIN_PATH="$BIN_DIR/LabelPlusApp"

if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: built executable not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" \
         "$APP_BUNDLE/Contents/Frameworks" \
         "$APP_BUNDLE/Contents/Resources"

cp "$MACOS_DIR/Sources/LabelPlusApp/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP_BUNDLE/Contents/Info.plist"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/LabelPlusApp"

if [[ -f "$MACOS_DIR/Sources/LabelPlusApp/Resources/AppIcon.icns" ]]; then
    cp "$MACOS_DIR/Sources/LabelPlusApp/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

# Embed localized .lproj directories directly in Contents/Resources so macOS natively localizes
# system menus, standard panels, and app metadata for zh-Hans, zh-Hant, and en.
for lproj in "$MACOS_DIR/Sources/LabelPlusApp/Resources"/*.lproj; do
    if [[ -d "$lproj" ]]; then
        cp -R "$lproj" "$APP_BUNDLE/Contents/Resources/"
    fi
done

# Copy SwiftPM resource bundle if generated
for bundle in "$BIN_DIR"/*.bundle; do
    if [[ -d "$bundle" ]]; then
        cp -R "$bundle" "$APP_BUNDLE/Contents/Resources/"
    fi
done

# Embed dynamic Rust FFI framework and ensure @executable_path/../Frameworks rpath
FRAMEWORK_SRC="$(find "$MACOS_DIR/Packages/LabelPlusEngine/Artifacts/labelplus_engineFFI.xcframework" -name "labelplus_engineFFI.framework" -type d | head -n 1)"
if [[ -z "$FRAMEWORK_SRC" ]]; then
    echo "Error: labelplus_engineFFI.framework not found inside XCFramework" >&2
    exit 1
fi
cp -R "$FRAMEWORK_SRC" "$APP_BUNDLE/Contents/Frameworks/"

if ! otool -l "$APP_BUNDLE/Contents/MacOS/LabelPlusApp" | grep -q "@executable_path/../Frameworks"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP_BUNDLE/Contents/MacOS/LabelPlusApp"
fi

echo "==> Ad-hoc signing $APP_BUNDLE..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "Done! macOS app bundle ready at: $APP_BUNDLE (v${APP_VERSION}, build ${BUILD_NUMBER})"

if [[ "$CREATE_DMG" -eq 1 ]]; then
    ARCH="$(uname -m)"
    DMG_PATH="$DIST_DIR/${APP_NAME}-${APP_VERSION}-${ARCH}.dmg"
    DMG_STAGE="$(mktemp -d)"
    trap 'rm -rf "$DMG_STAGE"' EXIT
    echo "==> Staging and creating $DMG_PATH..."
    ditto "$APP_BUNDLE" "$DMG_STAGE/${APP_NAME}.app"
    ln -s /Applications "$DMG_STAGE/Applications"
    hdiutil create -volname "${APP_NAME} ${APP_VERSION}" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH"
    hdiutil verify "$DMG_PATH"
    DMG_SHA256="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"
    echo "Done! DMG ready at: $DMG_PATH"
    echo "SHA-256: $DMG_SHA256"
fi

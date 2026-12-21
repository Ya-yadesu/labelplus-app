#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ENGINE_DIR="$ROOT_DIR/engine"
PKG_DIR="$ROOT_DIR/macos/Packages/LabelPlusEngine"
GENERATED_DIR="$PKG_DIR/Sources/LabelPlusEngine/Generated"
ARTIFACTS_DIR="$PKG_DIR/Artifacts"
OUT_XCFRAMEWORK="$ARTIFACTS_DIR/labelplus_engineFFI.xcframework"

PROFILE="debug"
UNIVERSAL=0

for arg in "$@"; do
    case "$arg" in
        --release) PROFILE="release" ;;
        --debug) PROFILE="debug" ;;
        --universal) UNIVERSAL=1 ;;
        --host-only) UNIVERSAL=0 ;;
        *)
            echo "Unknown option: $arg" >&2
            echo "Usage: $0 [--debug|--release] [--host-only|--universal]" >&2
            exit 1
            ;;
    esac
done

CARGO_PROFILE_FLAG=()
if [[ "$PROFILE" == "release" ]]; then
    CARGO_PROFILE_FLAG=(--release)
fi

HOST_ARCH="$(uname -m)"
if [[ "$HOST_ARCH" == "arm64" ]]; then
    HOST_TRIPLE="aarch64-apple-darwin"
else
    HOST_TRIPLE="x86_64-apple-darwin"
fi

APP_VERSION="$(bash "$SCRIPT_DIR/sync-version.sh" --print-version)"
BUILD_NUMBER="$(bash "$SCRIPT_DIR/sync-version.sh" --print-build)"
bash "$SCRIPT_DIR/sync-version.sh" --check

echo "==> Building labelplus-engine v${APP_VERSION} (build ${BUILD_NUMBER}, $PROFILE, universal=$UNIVERSAL)..."
if [[ "$UNIVERSAL" -eq 1 ]]; then
    cargo build --manifest-path "$ENGINE_DIR/Cargo.toml" --lib ${CARGO_PROFILE_FLAG[@]+"${CARGO_PROFILE_FLAG[@]}"} --target aarch64-apple-darwin
    cargo build --manifest-path "$ENGINE_DIR/Cargo.toml" --lib ${CARGO_PROFILE_FLAG[@]+"${CARGO_PROFILE_FLAG[@]}"} --target x86_64-apple-darwin
    DYLIB_ARM64="$ENGINE_DIR/target/aarch64-apple-darwin/$PROFILE/liblabelplus_engine.dylib"
    DYLIB_X64="$ENGINE_DIR/target/x86_64-apple-darwin/$PROFILE/liblabelplus_engine.dylib"
    BINDGEN_LIB="$DYLIB_ARM64"
else
    cargo build --manifest-path "$ENGINE_DIR/Cargo.toml" --lib ${CARGO_PROFILE_FLAG[@]+"${CARGO_PROFILE_FLAG[@]}"} --target "$HOST_TRIPLE"
    DYLIB_HOST="$ENGINE_DIR/target/$HOST_TRIPLE/$PROFILE/liblabelplus_engine.dylib"
    BINDGEN_LIB="$DYLIB_HOST"
fi

STAGING_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGING_DIR"' EXIT

echo "==> Generating Swift bindings via UniFFI..."
BINDINGS_DIR="$STAGING_DIR/bindings"
mkdir -p "$BINDINGS_DIR"
(
    cd "$ENGINE_DIR"
    cargo run --features bindgen-cli --bin uniffi-bindgen -- \
        generate \
        --library "$BINDGEN_LIB" \
        --language swift \
        --out-dir "$BINDINGS_DIR"
)

mkdir -p "$GENERATED_DIR" "$ARTIFACTS_DIR"
cp "$BINDINGS_DIR/labelplus_engine.swift" "$GENERATED_DIR/labelplus_engine.swift"

echo "==> Packaging dynamic labelplus_engineFFI.framework..."
FRAMEWORK_DIR="$STAGING_DIR/labelplus_engineFFI.framework"
VERSION_DIR="$FRAMEWORK_DIR/Versions/A"
mkdir -p "$VERSION_DIR/Headers" "$VERSION_DIR/Modules" "$VERSION_DIR/Resources"

if [[ "$UNIVERSAL" -eq 1 ]]; then
    lipo -create "$DYLIB_ARM64" "$DYLIB_X64" -output "$VERSION_DIR/labelplus_engineFFI"
else
    cp "$DYLIB_HOST" "$VERSION_DIR/labelplus_engineFFI"
fi

install_name_tool -id "@rpath/labelplus_engineFFI.framework/Versions/A/labelplus_engineFFI" \
    "$VERSION_DIR/labelplus_engineFFI"

cp "$BINDINGS_DIR/labelplus_engineFFI.h" "$VERSION_DIR/Headers/labelplus_engineFFI.h"

cat > "$VERSION_DIR/Modules/module.modulemap" <<'EOF'
framework module labelplus_engineFFI {
    umbrella header "labelplus_engineFFI.h"
    export *
}
EOF

cat > "$VERSION_DIR/Resources/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>labelplus_engineFFI</string>
    <key>CFBundleIdentifier</key>
    <string>com.labelplus.engine.ffi</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>labelplus_engineFFI</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
</dict>
</plist>
EOF

ln -s A "$FRAMEWORK_DIR/Versions/Current"
ln -s Versions/Current/Headers "$FRAMEWORK_DIR/Headers"
ln -s Versions/Current/Modules "$FRAMEWORK_DIR/Modules"
ln -s Versions/Current/Resources "$FRAMEWORK_DIR/Resources"
ln -s Versions/Current/labelplus_engineFFI "$FRAMEWORK_DIR/labelplus_engineFFI"

codesign --force --sign - "$FRAMEWORK_DIR"

echo "==> Creating dynamic XCFramework..."
rm -rf "$OUT_XCFRAMEWORK"
xcodebuild -create-xcframework \
    -framework "$FRAMEWORK_DIR" \
    -output "$OUT_XCFRAMEWORK"

echo "Done! Dynamic framework ready at: $OUT_XCFRAMEWORK"

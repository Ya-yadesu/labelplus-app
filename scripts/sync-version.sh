#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

VERSION_FILE="$ROOT_DIR/VERSION"
CARGO_TOML="$ROOT_DIR/engine/Cargo.toml"
INFO_PLIST="$ROOT_DIR/macos/Sources/LabelPlusApp/Info.plist"
UPDATE_CHECKER="$ROOT_DIR/macos/Sources/LabelPlusApp/Services/UpdateCheckerService.swift"

SEMVER_REGEX='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)(\.(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?$'

usage() {
    cat <<'EOF'
Usage:
  ./scripts/sync-version.sh [NEW_VERSION] [--build-number N]
  ./scripts/sync-version.sh --check
  ./scripts/sync-version.sh --print-version
  ./scripts/sync-version.sh --print-build

Options:
  NEW_VERSION       Optional SemVer 2.0.0 string (e.g. 2.0.0-beta.1, 2.0.0).
                    If provided, writes NEW_VERSION into root VERSION first.
  --build-number N  Override CFBundleVersion (defaults to LABELPLUS_BUILD_NUMBER
                    or `git rev-list --count HEAD`).
  --check           Verify Cargo.toml, Info.plist, and UpdateCheckerService.swift
                    match root VERSION without modifying files.
  --print-version   Print validated version from root VERSION and exit.
  --print-build     Print resolved integer build number and exit.
  -h, --help        Show this help message.
EOF
}

validate_semver() {
    local v="$1"
    if [[ ! "$v" =~ $SEMVER_REGEX ]]; then
        echo "Error: invalid SemVer version '$v' (expected MAJOR.MINOR.PATCH[-prerelease], e.g. 2.0.0-beta.1)" >&2
        exit 1
    fi
}

validate_build_number() {
    local b="$1"
    if [[ ! "$b" =~ ^[1-9][0-9]*$ ]]; then
        echo "Error: invalid build number '$b' (expected positive integer)" >&2
        exit 1
    fi
}

read_version_file() {
    if [[ ! -f "$VERSION_FILE" ]]; then
        echo "Error: VERSION file not found at $VERSION_FILE" >&2
        exit 1
    fi
    local raw
    raw="$(tr -d '[:space:]' < "$VERSION_FILE")"
    raw="${raw#v}"
    raw="${raw#V}"
    validate_semver "$raw"
    printf '%s' "$raw"
}

resolve_build_number() {
    local override="${1:-}"
    if [[ -n "$override" ]]; then
        validate_build_number "$override"
        printf '%s' "$override"
        return
    fi
    if [[ -n "${LABELPLUS_BUILD_NUMBER:-}" ]]; then
        validate_build_number "$LABELPLUS_BUILD_NUMBER"
        printf '%s' "$LABELPLUS_BUILD_NUMBER"
        return
    fi
    if git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        local count
        count="$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo "")"
        if [[ "$count" =~ ^[1-9][0-9]*$ ]]; then
            printf '%s' "$count"
            return
        fi
    fi
    printf '1'
}

MODE="apply"
NEW_VERSION=""
BUILD_OVERRIDE=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --check)
            MODE="check"
            shift
            ;;
        --print-version)
            MODE="print-version"
            shift
            ;;
        --print-build)
            MODE="print-build"
            shift
            ;;
        --build-number)
            if [[ $# -lt 2 ]]; then
                echo "Error: --build-number requires an integer argument" >&2
                exit 1
            fi
            BUILD_OVERRIDE="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
        *)
            if [[ -n "$NEW_VERSION" ]]; then
                echo "Error: unexpected extra argument '$1'" >&2
                usage >&2
                exit 1
            fi
            NEW_VERSION="${1#v}"
            NEW_VERSION="${NEW_VERSION#V}"
            shift
            ;;
    esac
done

case "$MODE" in
    print-version)
        read_version_file
        printf '\n'
        exit 0
        ;;
    print-build)
        resolve_build_number "$BUILD_OVERRIDE"
        printf '\n'
        exit 0
        ;;
esac

if [[ "$MODE" == "apply" && -n "$NEW_VERSION" ]]; then
    validate_semver "$NEW_VERSION"
    printf '%s\n' "$NEW_VERSION" > "$VERSION_FILE"
fi

VERSION="$(read_version_file)"
BUILD_NUMBER="$(resolve_build_number "$BUILD_OVERRIDE")"

python3 - "$MODE" "$VERSION" "$BUILD_NUMBER" "$CARGO_TOML" "$INFO_PLIST" "$UPDATE_CHECKER" <<'PY'
import pathlib
import re
import sys

mode, version, build_number, cargo_path, plist_path, checker_path = sys.argv[1:7]

def check_or_update(path_str: str, pattern: str, replacement: str, label: str, flags: int = 0) -> bool:
    path = pathlib.Path(path_str)
    text = path.read_text(encoding="utf-8")
    updated, count = re.subn(pattern, replacement, text, count=1, flags=flags)
    if count != 1:
        print(f"Error: could not locate {label} in {path}", file=sys.stderr)
        sys.exit(2)
    if updated == text:
        return True
    if mode == "check":
        print(f"Mismatch in {path} ({label}): expected {version}", file=sys.stderr)
        return False
    path.write_text(updated, encoding="utf-8")
    return True

ok = True

# 1. engine/Cargo.toml: [package] version = "..."
ok &= check_or_update(
    cargo_path,
    r'(\[package\](?:\n(?!\[)[^\n]*)*\nversion\s*=\s*")([^"]+)(")',
    rf'\g<1>{version}\g<3>',
    "[package].version",
)

# 2. macos/Sources/LabelPlusApp/Info.plist: CFBundleShortVersionString
ok &= check_or_update(
    plist_path,
    r'(<key>CFBundleShortVersionString</key>\s*<string>)([^<]+)(</string>)',
    rf'\g<1>{version}\g<3>',
    "CFBundleShortVersionString",
)

# 3. macos/Sources/LabelPlusApp/Info.plist: CFBundleVersion (only stamped on apply)
if mode == "apply":
    ok &= check_or_update(
        plist_path,
        r'(<key>CFBundleVersion</key>\s*<string>)([^<]+)(</string>)',
        rf'\g<1>{build_number}\g<3>',
        "CFBundleVersion",
    )
else:
    plist_text = pathlib.Path(plist_path).read_text(encoding="utf-8")
    m = re.search(r'<key>CFBundleVersion</key>\s*<string>([^<]+)</string>', plist_text)
    if not m or not re.fullmatch(r'[1-9][0-9]*', m.group(1)):
        print(f"Invalid CFBundleVersion in {plist_path}: {m.group(1) if m else 'missing'}", file=sys.stderr)
        ok = False

# 4. UpdateCheckerService.swift: currentAppVersionString
ok &= check_or_update(
    checker_path,
    r'(static let currentAppVersionString\s*=\s*")([^"]+)(")',
    rf'\g<1>{version}\g<3>',
    "currentAppVersionString",
)

if not ok:
    print("Run ./scripts/sync-version.sh to synchronize versions.", file=sys.stderr)
    sys.exit(1)
PY

if [[ "$MODE" == "check" ]]; then
    echo "Version check passed: $VERSION (current git build: $BUILD_NUMBER)"
else
    echo "Synced version $VERSION (build $BUILD_NUMBER) across:"
    echo "  - VERSION"
    echo "  - engine/Cargo.toml"
    echo "  - macos/Sources/LabelPlusApp/Info.plist"
    echo "  - macos/Sources/LabelPlusApp/Services/UpdateCheckerService.swift"
fi

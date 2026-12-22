#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

VERSION_FILE="$ROOT_DIR/VERSION"
CARGO_TOML="$ROOT_DIR/engine/Cargo.toml"
CARGO_LOCK="$ROOT_DIR/engine/Cargo.lock"
INFO_PLIST="$ROOT_DIR/macos/Sources/LabelPlusApp/Info.plist"
UPDATE_CHECKER="$ROOT_DIR/macos/Sources/LabelPlusApp/Services/UpdateCheckerService.swift"

SEMVER_REGEX='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)(\.(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?$'

usage() {
    cat <<'EOF'
Usage:
  ./scripts/sync-version.sh [NEW_VERSION] [--build-number N]
  ./scripts/sync-version.sh --bump <patch|minor|major|release> [--build-number N]
  ./scripts/sync-version.sh --check
  ./scripts/sync-version.sh --check-release-tag
  ./scripts/sync-version.sh --print-version
  ./scripts/sync-version.sh --print-build [--build-number N]

Options:
  NEW_VERSION          Optional SemVer 2.0.0 string (e.g. 2.0.0-beta.1, 2.0.0).
                       If provided, writes NEW_VERSION into root VERSION first.
  --bump LEVEL         Automatically bump root VERSION and synchronize all files:
                       patch (2.0.0 -> 2.0.1; graduates prerelease 2.0.0-beta.1 -> 2.0.0),
                       minor (2.0.1 -> 2.1.0), major (2.1.0 -> 3.0.0),
                       release (strips prerelease suffix, e.g. 2.0.0-beta.1 -> 2.0.0).
  --build-number N     Override CFBundleVersion (defaults to LABELPLUS_BUILD_NUMBER
                       or `git rev-list --count HEAD`).
  --check              Verify Cargo.toml, Cargo.lock, Info.plist, and
                       UpdateCheckerService.swift match root VERSION without modifying files.
  --check-release-tag  Fail if git tag v<VERSION> already exists on a different commit than HEAD
                       (prevents accidentally releasing new commits without bumping VERSION).
  --print-version      Print validated version from root VERSION and exit.
  --print-build        Print resolved integer build number and exit.
  -h, --help           Show this help message.
EOF
}

trim_whitespace() {
    local value="$1"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    printf '%s' "$value"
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
    raw="$(cat "$VERSION_FILE")"
    raw="$(trim_whitespace "$raw")"
    raw="${raw#[vV]}"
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
        local is_shallow
        is_shallow="$(git -C "$ROOT_DIR" rev-parse --is-shallow-repository 2>/dev/null || echo "false")"
        if [[ "$is_shallow" == "true" ]]; then
            echo "Error: shallow git clone detected; cannot compute monotonic CFBundleVersion from git rev-list. Pass --build-number N, set LABELPLUS_BUILD_NUMBER, or fetch full history." >&2
            exit 1
        fi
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
MODE_EXPLICIT=0
NEW_VERSION=""
BUMP_LEVEL=""
BUILD_OVERRIDE=""

compute_bumped_version() {
    local current="$1"
    local level="$2"
    local core="${current%%-*}"
    local prerelease=""
    if [[ "$current" == *-* ]]; then
        prerelease="${current#*-}"
    fi
    IFS='.' read -r major minor patch <<< "$core"
    case "$level" in
        major)
            printf '%d.0.0' "$((major + 1))"
            ;;
        minor)
            printf '%d.%d.0' "$major" "$((minor + 1))"
            ;;
        patch)
            if [[ -n "$prerelease" ]]; then
                printf '%d.%d.%d' "$major" "$minor" "$patch"
            else
                printf '%d.%d.%d' "$major" "$minor" "$((patch + 1))"
            fi
            ;;
        release)
            if [[ -z "$prerelease" ]]; then
                echo "Error: current version '$current' is already a stable release (no prerelease suffix to strip)" >&2
                exit 1
            fi
            printf '%d.%d.%d' "$major" "$minor" "$patch"
            ;;
        *)
            echo "Error: invalid --bump level '$level' (expected patch, minor, major, or release)" >&2
            exit 1
            ;;
    esac
}

check_release_tag() {
    local version="$1"
    local tag="v${version}"
    if ! git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        echo "Release tag check skipped: not inside a git work tree."
        return 0
    fi
    if ! git -C "$ROOT_DIR" rev-parse -q --verify "refs/tags/${tag}" >/dev/null 2>&1; then
        echo "Release tag check passed: tag ${tag} does not exist yet."
        return 0
    fi
    local tag_commit head_commit
    tag_commit="$(git -C "$ROOT_DIR" rev-list -n 1 "refs/tags/${tag}")"
    head_commit="$(git -C "$ROOT_DIR" rev-parse HEAD)"
    if [[ "$tag_commit" == "$head_commit" ]]; then
        echo "Release tag check passed: HEAD matches existing tag ${tag}."
        return 0
    fi
    local ahead_count short_tag
    ahead_count="$(git -C "$ROOT_DIR" rev-list --count "${tag_commit}..HEAD" 2>/dev/null || echo "unknown")"
    short_tag="$(git -C "$ROOT_DIR" rev-parse --short "$tag_commit" 2>/dev/null || printf '%s' "$tag_commit")"
    echo "Error: release tag '${tag}' already exists at ${short_tag}, and HEAD is ${ahead_count} commit(s) ahead." >&2
    echo "Did you forget to bump VERSION before releasing?" >&2
    echo "Run: ./scripts/sync-version.sh --bump patch" >&2
    echo "(Or pass --allow-same-version to build-macos-app.sh if intentionally rebuilding ${tag}.)" >&2
    exit 1
}

set_mode() {
    local next_mode="$1"
    if [[ "$MODE_EXPLICIT" -eq 1 && "$MODE" != "$next_mode" ]]; then
        echo "Error: conflicting mode flags (--$MODE and --$next_mode)" >&2
        usage >&2
        exit 1
    fi
    MODE="$next_mode"
    MODE_EXPLICIT=1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --check)
            set_mode "check"
            shift
            ;;
        --check-release-tag)
            set_mode "check-release-tag"
            shift
            ;;
        --print-version)
            set_mode "print-version"
            shift
            ;;
        --print-build)
            set_mode "print-build"
            shift
            ;;
        --bump)
            if [[ $# -lt 2 ]]; then
                echo "Error: --bump requires a level (patch, minor, major, or release)" >&2
                exit 1
            fi
            if [[ -n "$BUMP_LEVEL" ]]; then
                echo "Error: --bump specified more than once" >&2
                exit 1
            fi
            BUMP_LEVEL="$(trim_whitespace "$2")"
            shift 2
            ;;
        --build-number)
            if [[ $# -lt 2 ]]; then
                echo "Error: --build-number requires an integer argument" >&2
                exit 1
            fi
            if [[ -n "$BUILD_OVERRIDE" ]]; then
                echo "Error: --build-number specified more than once" >&2
                exit 1
            fi
            BUILD_OVERRIDE="$(trim_whitespace "$2")"
            validate_build_number "$BUILD_OVERRIDE"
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
            local_arg="$(trim_whitespace "$1")"
            NEW_VERSION="${local_arg#[vV]}"
            shift
            ;;
    esac
done

if [[ -n "$BUMP_LEVEL" && -n "$NEW_VERSION" ]]; then
    echo "Error: --bump ('$BUMP_LEVEL') cannot be combined with explicit NEW_VERSION ('$NEW_VERSION')" >&2
    usage >&2
    exit 1
fi

if [[ -n "$BUMP_LEVEL" && "$MODE" != "apply" ]]; then
    echo "Error: --bump ('$BUMP_LEVEL') cannot be combined with --$MODE" >&2
    usage >&2
    exit 1
fi

if [[ -n "$NEW_VERSION" && "$MODE" != "apply" ]]; then
    echo "Error: NEW_VERSION ('$NEW_VERSION') cannot be combined with --$MODE" >&2
    usage >&2
    exit 1
fi

if [[ -n "$BUILD_OVERRIDE" && ( "$MODE" == "check" || "$MODE" == "check-release-tag" || "$MODE" == "print-version" ) ]]; then
    echo "Error: --build-number cannot be combined with --$MODE" >&2
    usage >&2
    exit 1
fi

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
    check-release-tag)
        check_release_tag "$(read_version_file)"
        exit 0
        ;;
esac

if [[ "$MODE" == "apply" && -n "$BUMP_LEVEL" ]]; then
    CURRENT_VERSION="$(read_version_file)"
    VERSION="$(compute_bumped_version "$CURRENT_VERSION" "$BUMP_LEVEL")"
    validate_semver "$VERSION"
    WRITE_VERSION_FILE="1"
elif [[ "$MODE" == "apply" && -n "$NEW_VERSION" ]]; then
    validate_semver "$NEW_VERSION"
    VERSION="$NEW_VERSION"
    WRITE_VERSION_FILE="1"
else
    VERSION="$(read_version_file)"
    WRITE_VERSION_FILE="0"
fi

BUILD_NUMBER="$(resolve_build_number "$BUILD_OVERRIDE")"

python3 - "$MODE" "$VERSION" "$BUILD_NUMBER" "$WRITE_VERSION_FILE" "$VERSION_FILE" "$CARGO_TOML" "$CARGO_LOCK" "$INFO_PLIST" "$UPDATE_CHECKER" <<'PY'
import os
import pathlib
import re
import sys
import tempfile

(
    mode,
    version,
    build_number,
    write_version_file,
    version_path_str,
    cargo_path,
    cargo_lock_path,
    plist_path,
    checker_path,
) = sys.argv[1:10]

planned: dict[pathlib.Path, str] = {}

def current_text(path: pathlib.Path) -> str:
    if path in planned:
        return planned[path]
    return path.read_text(encoding="utf-8")

def plan_update(path_str: str, pattern: str, replacement: str, label: str, flags: int = re.MULTILINE) -> bool:
    path = pathlib.Path(path_str)
    text = current_text(path)
    updated, count = re.subn(pattern, replacement, text, count=1, flags=flags)
    if count != 1:
        print(f"Error: could not locate {label} in {path}", file=sys.stderr)
        sys.exit(2)
    if updated == text:
        return True
    if mode == "check":
        print(f"Mismatch in {path} ({label}): expected {version}", file=sys.stderr)
        return False
    planned[path] = updated
    return True

def atomic_write(path: pathlib.Path, content: str) -> None:
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=str(path.parent))
    tmp_path = pathlib.Path(tmp_name)
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="") as handle:
            handle.write(content)
            handle.flush()
            os.fsync(handle.fileno())
        if path.exists():
            os.chmod(tmp_path, path.stat().st_mode)
        os.replace(tmp_path, path)
    except Exception:
        try:
            tmp_path.unlink(missing_ok=True)
        except OSError:
            pass
        raise

ok = True

if mode == "apply" and write_version_file == "1":
    version_path = pathlib.Path(version_path_str)
    desired_version_text = f"{version}\n"
    if not version_path.exists() or version_path.read_text(encoding="utf-8") != desired_version_text:
        planned[version_path] = desired_version_text

# 1. engine/Cargo.toml: [package] version = "..."
ok &= plan_update(
    cargo_path,
    r'^(\[package\](?:\n(?!\[)[^\n]*)*\nversion\s*=\s*")([^"]+)(")',
    rf'\g<1>{version}\g<3>',
    "[package].version",
)

# 2. engine/Cargo.lock: labelplus-engine package version = "..."
ok &= plan_update(
    cargo_lock_path,
    r'^(\[\[package\]\]\nname\s*=\s*"labelplus-engine"\nversion\s*=\s*")([^"]+)(")',
    rf'\g<1>{version}\g<3>',
    "Cargo.lock labelplus-engine.version",
)

# 3. macos/Sources/LabelPlusApp/Info.plist: CFBundleShortVersionString
ok &= plan_update(
    plist_path,
    r'(^[ \t]*<key>CFBundleShortVersionString</key>\s*<string>)([^<]+)(</string>)',
    rf'\g<1>{version}\g<3>',
    "CFBundleShortVersionString",
)

# 4. macos/Sources/LabelPlusApp/Info.plist: CFBundleVersion (only stamped on apply)
if mode == "apply":
    ok &= plan_update(
        plist_path,
        r'(^[ \t]*<key>CFBundleVersion</key>\s*<string>)([^<]+)(</string>)',
        rf'\g<1>{build_number}\g<3>',
        "CFBundleVersion",
    )
else:
    plist_text = pathlib.Path(plist_path).read_text(encoding="utf-8")
    m = re.search(r'(?m)^[ \t]*<key>CFBundleVersion</key>\s*<string>([^<]+)</string>', plist_text)
    if not m or not re.fullmatch(r'[1-9][0-9]*', m.group(1)):
        print(f"Invalid CFBundleVersion in {plist_path}: {m.group(1) if m else 'missing'}", file=sys.stderr)
        ok = False

# 5. UpdateCheckerService.swift: currentAppVersionString
ok &= plan_update(
    checker_path,
    r'(^[ \t]*static let currentAppVersionString\s*=\s*")([^"]+)(")',
    rf'\g<1>{version}\g<3>',
    "currentAppVersionString",
)

if not ok:
    print("Run ./scripts/sync-version.sh to synchronize versions.", file=sys.stderr)
    sys.exit(1)

if mode == "apply":
    for path, content in planned.items():
        atomic_write(path, content)
PY

if [[ "$MODE" == "check" ]]; then
    echo "Version check passed: $VERSION (current git build: $BUILD_NUMBER)"
else
    echo "Synced version $VERSION (build $BUILD_NUMBER) across:"
    echo "  - VERSION"
    echo "  - engine/Cargo.toml"
    echo "  - engine/Cargo.lock"
    echo "  - macos/Sources/LabelPlusApp/Info.plist"
    echo "  - macos/Sources/LabelPlusApp/Services/UpdateCheckerService.swift"
fi

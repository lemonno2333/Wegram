#!/bin/bash
# Copies genuine vendor symbols and uses dsymutil for verified, code-free SPM
# framework stubs. Never disguise a dylib as a DWARF companion.
# Usage: bash Scripts/add-archive-dsyms.sh [Archive.xcarchive]
# Xcode's archive-only build phase invokes this with --build.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [ "${1:-}" = --build ]; then
    [ "${ACTION:-}" = install ] && [ "${PLATFORM_NAME:-}" = iphoneos ] || exit 0
    APP="${TARGET_BUILD_DIR:?}/${WRAPPER_NAME:?}"
    OUT="${DWARF_DSYM_FOLDER_PATH:?}"
else
    ARCHIVE="${1:-}"
    if [ -z "$ARCHIVE" ]; then
        ARCHIVE="$(ls -td "$HOME/Library/Developer/Xcode/Archives"/*/Wegram*.xcarchive 2>/dev/null | head -1 || true)"
    fi
    if [ -z "$ARCHIVE" ] || [ ! -d "$ARCHIVE" ]; then
        echo "usage: bash $0 [path/to/Archive.xcarchive]" >&2
        exit 1
    fi
    APP="$ARCHIVE/Products/Applications/Wegram.app"
    OUT="$ARCHIVE/dSYMs"
fi
[ -d "$APP" ] || { echo "error: app not found: $APP" >&2; exit 1; }
mkdir -p "$OUT"
WORK="$(mktemp -d "$OUT/.wegram-dsyms.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# Compare every architecture, not just the first UUID of a universal binary.
uuids_of() {
    xcrun dwarfdump --uuid "$1" | awk '$1 == "UUID:" { print $2, $3 }' | sort
}
valid_dsym() {
    local dwarf="$1/Contents/Resources/DWARF/$2" expected="$3" actual
    [ -f "$dwarf" ] || return 1
    xcrun otool -hv "$dwarf" | awk '
        $1 ~ /^MH_MAGIC/ { count++; if ($5 != "DSYM") bad = 1 }
        END { exit !(count > 0 && !bad) }
    ' || return 1
    actual="$(uuids_of "$dwarf")" || return 1
    [ -n "$actual" ] && [ "$actual" = "$expected" ]
}
empty_stub() {
    # Only accept binaries with sections, all zero-sized, and no symbols.
    # A stripped real dylib still has code/data sections and must be rejected.
    xcrun otool -l "$1" | awk '
        $1 == "sectname" { sections++ }
        $1 == "size" && $2 !~ /^0x0+$/ { nonempty = 1 }
        $1 == "nsyms" { symtabs++; if ($2 != 0) nonempty = 1 }
        END { exit !(sections > 0 && symtabs > 0 && !nonempty) }
    '
}

for name in TgVoipFramework TDLibFramework RecaptchaEnterpriseSDK; do
    bin="$APP/Frameworks/$name.framework/$name"
    [ -f "$bin" ] || continue
    expected="$(uuids_of "$bin")"
    [ -n "$expected" ] || { echo "error: missing UUID: $bin" >&2; exit 1; }
    destination="$OUT/$name.framework.dSYM"
    if valid_dsym "$destination" "$name" "$expected"; then
        echo "= $name: matching dSYM already present"
        continue
    fi
    staged="$WORK/$name.framework.dSYM"
    if [ "$name" = TgVoipFramework ]; then
        source="$ROOT/Vendor/TgVoipDynamic/TgVoipFramework.framework.dSYM"
        if [ ! -d "$source" ]; then
            echo "warning: optional TgVoip dSYM is not bundled; archive has no source symbols for this prebuilt framework" >&2
            continue
        fi
        if ! valid_dsym "$source" "$name" "$expected"; then
            echo "error: TgVoip dSYM is missing or has a different UUID; regenerate it with Scripts/build-tgvoip-dynamic.sh" >&2
            exit 1
        fi
        cp -R "$source" "$staged"
    else
        if ! empty_stub "$bin"; then
            echo "error: $name contains code/data; obtain its matching dSYM from the SDK provider" >&2
            exit 1
        fi
        # These SPM binaries are static libraries; their embedded frameworks are
        # code-free dylib stubs. dsymutil emits a proper MH_DSYM for the stub UUID.
        # It cannot recover source debug info for the SDK's statically linked code.
        xcrun dsymutil "$bin" -o "$staged"
    fi
    if ! valid_dsym "$staged" "$name" "$expected"; then
        echo "error: invalid or UUID-mismatched dSYM: $name" >&2
        exit 1
    fi
    rm -rf "$destination"
    mv "$staged" "$destination"
    echo "+ $name: added matching dSYM ($expected)"
done

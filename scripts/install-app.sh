#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
trap '' HUP

check_only=0
for arg in "$@"; do
    case "$arg" in
        --check)
            check_only=1
            ;;
        *)
            echo "Usage: $0 [--check]" >&2
            exit 2
            ;;
    esac
done

folder="${DESTINATION:-/Applications}"
source_app="build/tvBar.app"
installed_app="$folder/tvBar.app"
staged="$folder/.tvBar-new.app"

if [[ "$check_only" -eq 1 ]]; then
    ok=0
    echo "Check mode (no changes will be made)"
    echo "Destination: $installed_app"

    if [[ -d "$source_app" ]]; then
        src_ver="$(plutil -extract CFBundleShortVersionString raw "$source_app/Contents/Info.plist" 2>/dev/null || echo unknown)"
        src_commit="$(plutil -extract TVBarSourceCommit raw "$source_app/Contents/Info.plist" 2>/dev/null || echo unknown)"
        echo "Source bundle: $source_app (version=$src_ver commit=${src_commit:0:7})"
        if codesign --verify --strict --deep "$source_app" 2>/dev/null; then
            echo "Source signature: valid"
        else
            echo "Source signature: INVALID" >&2
            ok=1
        fi
    else
        echo "Source bundle: MISSING ($source_app)" >&2
        ok=1
    fi

    if [[ -d "$installed_app" ]]; then
        dst_ver="$(plutil -extract CFBundleShortVersionString raw "$installed_app/Contents/Info.plist" 2>/dev/null || echo unknown)"
        dst_commit="$(plutil -extract TVBarSourceCommit raw "$installed_app/Contents/Info.plist" 2>/dev/null || echo unknown)"
        echo "Installed bundle: $installed_app (version=$dst_ver commit=${dst_commit:0:7})"
        if codesign --verify --strict --deep "$installed_app" 2>/dev/null; then
            echo "Installed signature: valid"
        else
            echo "Installed signature: invalid or unsigned"
        fi
    else
        echo "Installed bundle: not installed"
    fi

    if pids="$(pgrep -ax tvBar 2>/dev/null)"; then
        echo "Running processes:"
        echo "$pids"
    else
        echo "Running processes: none"
    fi

    exit "$ok"
fi

rm -rf "$staged"
ditto "$source_app" "$staged"
pkill -ax tvBar || true
for _ in {1..50}; do
    pgrep -ax tvBar > /dev/null || break
    sleep 0.1
done
rm -rf "$installed_app"
mv "$staged" "$installed_app"
open "$installed_app"

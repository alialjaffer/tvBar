#!/usr/bin/env bash
set -euo pipefail

repo="https://github.com/alialjaffer/tvBar"
dir="${TVBAR_DIR:-$HOME/tvBar}"

fail() {
    printf 'tvBar: %s\n' "$1" >&2
    exit 1
}

use_latest_release() {
    local tag
    git -C "$dir" fetch --quiet --tags --force < /dev/null || return 1
    tag="$(git -C "$dir" describe --tags --abbrev=0 --match 'v[0-9]*' '@{upstream}' 2> /dev/null)" || return 1
    git -C "$dir" "$@" "$tag" < /dev/null || return 1
    printf 'Using tvBar %s.\n' "$tag"
}

main() {
    export GIT_TERMINAL_PROMPT=0

    if [[ "$(uname -s)" != "Darwin" ]]; then
        fail "tvBar requires macOS 14 or later."
    fi

    local version major
    version="$(sw_vers -productVersion)"
    major="${version%%.*}"
    if [[ ! "$major" =~ ^[0-9]+$ ]] || (( major < 14 )); then
        fail "tvBar requires macOS 14 or later (found ${version:-unknown})."
    fi

    if ! xcode-select -p > /dev/null 2>&1; then
        fail "Xcode Command Line Tools are required. Run 'xcode-select --install', wait for it to finish, then run this script again."
    fi

    if [[ -e "$dir" || -L "$dir" ]]; then
        if [[ ! -d "$dir" || ! -e "$dir/.git" ]]; then
            fail "$dir already exists and is not a git repository. Move it or set TVBAR_DIR to another folder."
        fi
        local status
        status="$(git -C "$dir" status --porcelain < /dev/null)" || fail "Could not check git status in $dir."
        if [[ -n "$status" ]]; then
            fail "$dir has uncommitted changes. Commit or stash them, or set TVBAR_DIR to another folder."
        fi
        printf 'Updating %s...\n' "$dir"
        use_latest_release merge --quiet --ff-only || fail "Could not fast-forward $dir."
    else
        printf 'Cloning tvBar into %s...\n' "$dir"
        git clone "$repo" "$dir" < /dev/null
        use_latest_release reset --quiet --hard || fail "Could not find a released version in $dir."
    fi

    printf 'Building and installing tvBar...\n'
    cd "$dir"
    make icon < /dev/null
    make install < /dev/null
    printf 'tvBar is installed in /Applications and running. Keep %s so tvBar can update itself.\n' "$dir"
}

main "$@"

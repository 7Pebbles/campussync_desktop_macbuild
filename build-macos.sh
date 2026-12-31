#!/bin/bash
set -euo pipefail

readonly release_tag="v0.1.22"
readonly repository="https://git2.qutaha.in/CampusSync/campussync_desktop.git"

fail() {
    printf 'Error: %s\n' "$1" >&2
    exit 1
}

if [[ "${1:-}" == "--help" ]]; then
    printf 'Usage: bash %s [--universal] [path-to-campussync_desktop]\n' "${0##*/}"
    printf 'Without a checkout path, clones CampusSync %s into a new folder here.\n' "$release_tag"
    printf 'Use --universal to build one installer for Apple Silicon and Intel Macs.\n'
    exit 0
fi

universal=false
if [[ "${1:-}" == "--universal" ]]; then
    universal=true
    shift
fi

[[ $# -le 1 ]] || fail "Pass at most one argument: the path to a CampusSync Desktop checkout."
[[ "$(uname -s)" == "Darwin" ]] || fail "Run this script on a Mac."

# Rust installed through rustup may not yet be on PATH in this Terminal.
export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:$PATH"
xcode-select -p >/dev/null 2>&1 || fail "Install Xcode Command Line Tools: xcode-select --install"
xcrun --find clang >/dev/null 2>&1 || fail "Xcode's compiler is unavailable. Check your Xcode Command Line Tools installation."

for tool in node npm cargo rustc; do
    command -v "$tool" >/dev/null 2>&1 || fail "Missing $tool. Install Node.js 22 LTS and current stable Rust, then reopen Terminal."
done

if ! node -e 'const [major, minor] = process.versions.node.split(".").map(Number); process.exit((major === 22 && minor >= 13) || major >= 24 ? 0 : 1)'; then
    fail "Use Node.js 22.13 or newer in the 22 series, or Node.js 24 LTS."
fi

if [[ $# -eq 1 ]]; then
    cd "$1" || fail "Cannot open the checkout: $1"
else
    command -v git >/dev/null 2>&1 || fail "Git is required to download CampusSync."
    checkout="$(mktemp -d "$PWD/campussync-macos.XXXXXX")"
    printf 'Downloading CampusSync %s into %s\n' "$release_tag" "$checkout"
    git clone --depth 1 --branch "$release_tag" "$repository" "$checkout" ||
        fail "Could not download the source. Check your Forgejo access, or pass the path to an existing checkout."
    cd "$checkout"
fi

[[ -f package-lock.json && -f src-tauri/tauri.conf.json ]] ||
    fail "This directory is not a CampusSync Desktop checkout."

# Use a known output directory and keep this build separate from other builds.
export CARGO_TARGET_DIR="$PWD/src-tauri/target/macos-stakeholder"
bundle_root="$CARGO_TARGET_DIR"
build_args=(--bundles dmg --config '{"bundle":{"createUpdaterArtifacts":false}}')
if [[ "$universal" == true ]]; then
    command -v rustup >/dev/null 2>&1 || fail "Universal builds require Rust installed through rustup."
    rustup target add aarch64-apple-darwin x86_64-apple-darwin
    build_args+=(--target universal-apple-darwin)
    bundle_root="$bundle_root/universal-apple-darwin"
fi

printf '\nInstalling frontend dependencies...\n'
if [[ $# -eq 0 && "$release_tag" == v0.1.20 ]]; then
    # The v0.1.20 npm lockfile resolves newer Tauri minors than Cargo.lock.
    # Correct the disposable checkout before npm ci installs from that lockfile.
    npm install --package-lock-only --save-exact --ignore-scripts --no-audit \
        @tauri-apps/api@2.10.1 \
        @tauri-apps/plugin-dialog@2.6.0 \
        @tauri-apps/plugin-updater@2.10.1
fi
npm ci --include=dev

printf '\nBuilding the macOS installer...\n'
npm run tauri:build -- "${build_args[@]}"

installers=("$bundle_root"/release/bundle/dmg/*.dmg)
[[ -f "${installers[0]}" ]] || fail "The build finished, but no DMG was found."
printf '\nInstaller:\n'
printf '  %s\n' "${installers[@]}"

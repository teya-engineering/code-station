#!/bin/bash
set -euo pipefail

case "${1:-}" in
    build|test|run) ACTION="$1"; shift ;;
    *) echo "Usage: $0 {build|test|run} [options]" >&2; exit 2 ;;
esac

SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"

# The package has two executables, so a bare `run` would make SwiftPM refuse to
# choose. Run the app unless the caller named a product, which is the first word
# that is neither an option nor the value of an option that takes one.
if [ "$ACTION" = run ]; then
    PRODUCT=""
    EXPECT_VALUE=0
    for ARG in "$@"; do
        if [ "$EXPECT_VALUE" = 1 ]; then EXPECT_VALUE=0; continue; fi
        case "$ARG" in
            -c|-j|-X*|-debug-info-format|--configuration|--jobs|--package-path|\
            --cache-path|--config-path|--security-path|--scratch-path|--build-path|\
            --swift-sdks-path|--toolset|--pkg-config-path|--manifest-cache|--netrc-file|\
            --resolver-fingerprint-checking|--resolver-signing-entity-checking|\
            --default-registry-url|--triple|--sdk|--toolchain|--swift-sdk|--arch|\
            --sanitize|--explicit-target-dependency-import-check|--build-system|\
            --experimental-codesize-profile-output-dir|--traits)
                EXPECT_VALUE=1 ;;
            -*) ;;
            *) PRODUCT="$ARG"; break ;;
        esac
    done
    if [ -z "$PRODUCT" ]; then set -- "$@" MenuBarApp; fi
fi

# AppKit uses the linked SDK version to choose behaviour such as sheet resizing.
# Keep the deployment target aligned with Package.swift; applying it to dependencies
# too keeps their link steps from receiving conflicting minimum versions.
# A fresh checkout gives every file a new timestamp. Comparing file contents
# instead lets a restored build recompile only the files that really changed.
exec swift "$ACTION" \
    --triple "$(uname -m)-apple-macosx15.0" \
    -Xlinker -platform_version -Xlinker macos -Xlinker 15.0 -Xlinker "$SDK_VERSION" \
    -Xswiftc -enable-incremental-file-hashing \
    "$@"

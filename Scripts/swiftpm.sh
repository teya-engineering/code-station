#!/bin/bash
set -euo pipefail

case "${1:-}" in
    build|test|run) ACTION="$1"; shift ;;
    *) echo "Usage: $0 {build|test|run} [options]" >&2; exit 2 ;;
esac

SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"

# The package has more than one executable, so a bare `run` would make SwiftPM
# refuse to choose. Run the app unless the caller named a product.
if [ "$ACTION" = run ]; then
    case " $* " in
        *" MenuBarApp "*|*" station-engine "*) ;;
        *) set -- "$@" MenuBarApp ;;
    esac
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

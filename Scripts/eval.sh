#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p docs
export CLANG_MODULE_CACHE_PATH=/tmp/swift-module-cache
export SWIFT_MODULE_CACHE_PATH=/tmp/swift-module-cache
export TMPDIR=/tmp
swiftc -swift-version 5 -target arm64-apple-macos14.0 -framework Cocoa \
  Sources/Coordination.swift \
  Sources/CollaborationStore.swift \
  Sources/CollaborationDispatch.swift \
  Sources/CollaborationReview.swift \
  Sources/CollaborationAutopilot.swift \
  Sources/CollaborationWorktree.swift \
  Tests/eval/EvalRunner.swift \
  -o /tmp/collab-eval-runner
/tmp/collab-eval-runner

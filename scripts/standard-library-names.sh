#!/bin/bash
# Prints the public top-level type names of the Swift standard library, _Concurrency and _StringProcessing, which
# every Swift file imports implicitly, as the toolchain on PATH declares them, for
# Generator/Sources/Internal/StandardLibrary.swift. When a Swift version is added to the supported ones, run it in
# each supported swift:6.x Docker image and put the union of the names in that file's `types`.
#
# With module names as arguments, it prints theirs instead: FoundationEssentials, FoundationInternationalization
# and Foundation, each on its own, for Generator/Sources/Internal/FoundationNames.swift.
set -euo pipefail

modules=("$@")
if [ ${#modules[@]} -eq 0 ]; then
    modules=(Swift _Concurrency _StringProcessing)
fi

target=$(swiftc -print-target-info | sed -n 's/.*"triple": "\(.*\)".*/\1/p' | head -1)
for module in "${modules[@]}"; do
    swift-synthesize-interface -module-name "$module" -target "$target" 2>/dev/null
done \
    | grep -oE "^((@[A-Za-z_]+(\([^)]*\))?|public|open|final|nonisolated|indirect|distributed) )*(struct|class|enum|protocol|actor|typealias) [A-Z][A-Za-z0-9_]*" \
    | awk '{ print $NF }' \
    | sort -u

#!/bin/bash
# Prints the public top-level type names of the Swift standard library, _Concurrency and _StringProcessing, which
# every Swift file imports implicitly, as the toolchain on PATH declares them, for Generator/Sources/Internal/StandardLibrary.swift.
# Run it with each supported toolchain (the swift:6.x Docker images) and keep every name any of them prints.
set -euo pipefail

target=$(swiftc -print-target-info | sed -n 's/.*"triple": "\(.*\)".*/\1/p' | head -1)
for module in Swift _Concurrency _StringProcessing; do
    swift-synthesize-interface -module-name "$module" -target "$target" 2>/dev/null
done \
    | grep -oE "^(@[A-Za-z_]+(\([^)]*\))? )*(public )?(@frozen |@_fixed_layout |final |nonisolated |indirect |@available\([^)]*\) )*(struct|class|enum|protocol|actor|typealias) [A-Z][A-Za-z0-9]*" \
    | awk '{ print $NF }' \
    | sort -u

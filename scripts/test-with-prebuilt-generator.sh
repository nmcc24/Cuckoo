#!/usr/bin/env bash
# Runs `swift test` on the runtime's tests with a prebuilt generator bundle instead of the generator built from
# source, so a sanitized build doesn't also build and instrument the generator and swift-syntax.
#
#   scripts/test-with-prebuilt-generator.sh <bundle> [swift test arguments...]
#
# <bundle> is a `CuckooGenerator.artifactbundle` directory or its zip, as `scripts/build-artifactbundle.sh` makes
# them; it's copied to `.build/test-generator/` inside the package, where SwiftPM accepts a local binary target.
# The generator's own tests aren't declared then. For example, the CI job running the Thread Sanitizer:
#
#   scripts/test-with-prebuilt-generator.sh bundle/CuckooGenerator.artifactbundle.zip --sanitize=thread --filter CuckooTests
set -euo pipefail

[[ $# -ge 1 ]] || { echo "usage: $0 <bundle directory or zip> [swift test arguments...]" >&2; exit 2; }
bundle="$1"
shift
[[ -e "$bundle" ]] || { echo "No bundle at $bundle" >&2; exit 1; }
bundle="$(cd "$(dirname "$bundle")" && pwd)/$(basename "$bundle")"

cd "$(dirname "$0")/.."
destination=.build/test-generator
rm -rf "$destination"
mkdir -p "$destination"
if [[ "$bundle" == *.zip ]]; then
    unzip -q "$bundle" -d "$destination"
else
    cp -R "$bundle" "$destination/"
fi
[[ -d "$destination/CuckooGenerator.artifactbundle" ]] || { echo "$bundle holds no CuckooGenerator.artifactbundle" >&2; exit 1; }

CUCKOO_TEST_PREBUILT_GENERATOR="$destination/CuckooGenerator.artifactbundle" swift test "$@"

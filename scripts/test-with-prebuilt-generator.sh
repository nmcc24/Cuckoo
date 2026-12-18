#!/usr/bin/env bash
# Runs `swift test` on the runtime's tests with a prebuilt generator bundle instead of the generator built from
# source, so a sanitized build doesn't also build and instrument the generator and swift-syntax.
#
#   scripts/test-with-prebuilt-generator.sh <bundle> [swift test arguments...]
#
# <bundle> is a `CuckooGenerator.artifactbundle` directory or its zip (which needs `unzip`, missing from the Swift
# images), as `scripts/build-artifactbundle.sh` makes them; it's copied to `.build/test-generator/` inside the package,
# where SwiftPM accepts a local binary target. Build it from the same commit: a bundle from before a generator change
# generates the old mocks, and every bundle carries the same version. The generator's own tests aren't declared then,
# nor its dependencies, so SwiftPM drops `Package.resolved`, which the script puts back. For example, the CI job
# running the Thread Sanitizer:
#
#   scripts/test-with-prebuilt-generator.sh bundle/CuckooGenerator.artifactbundle --sanitize=thread --filter CuckooTests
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
    command -v unzip >/dev/null || { echo "Unzip $bundle first: there's no unzip here" >&2; exit 1; }
    unzip -q "$bundle" -d "$destination"
else
    cp -R "$bundle" "$destination/"
fi
[[ -d "$destination/CuckooGenerator.artifactbundle" ]] || { echo "$bundle holds no CuckooGenerator.artifactbundle" >&2; exit 1; }

# Without the generator's dependencies, SwiftPM removes the lockfile: keep a copy and put it back.
resolved="$(mktemp)"
cp Package.resolved "$resolved"
trap 'cp "$resolved" Package.resolved; rm -f "$resolved"' EXIT

CUCKOO_TEST_PREBUILT_GENERATOR="$destination/CuckooGenerator.artifactbundle" swift test "$@"

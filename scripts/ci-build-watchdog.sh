#!/usr/bin/env bash
# Records what a stalled xcodebuild is doing, for CI on macOS. Run it in the background before the xcodebuild steps,
# which tee their raw output into LOG_DIR:
#
#   scripts/ci-build-watchdog.sh LOG_DIR OUT_DIR &
#
# When no log in LOG_DIR has grown for STALL_SECONDS (default 360: a passing build is silent for at most about four
# and a half minutes, while xcodebuild resolves the package or a large target compiles, and the shortest step timeout
# is 10 minutes), it writes the process list and a five-second `sample` of every build process into OUT_DIR, once per
# stall. A step timeout or a cancelled job kills those processes, so this snapshot, taken while they still hang, is
# what shows which one is stuck. `sample` runs with sudo: Apple's hardened build tools refuse it otherwise.
set -uo pipefail

log_dir="$1"
out_dir="$2"
stall_seconds="${STALL_SECONDS:-360}"
mkdir -p "$log_dir" "$out_dir"

newest_change() {
    # The newest modification time, in seconds, of any log; 0 before the first one exists.
    stat -f %m "$log_dir"/*.log 2>/dev/null | sort -n | tail -1 || true
}

snapshot=0
recorded_for=""
while sleep 30; do
    changed="$(newest_change)"
    [[ -z "$changed" || "$changed" == 0 ]] && continue
    [[ "$changed" == "$recorded_for" ]] && continue
    (( $(date +%s) - changed < stall_seconds )) && continue
    recorded_for="$changed"
    snapshot=$((snapshot + 1))
    dir="$out_dir/stall-$snapshot"
    mkdir -p "$dir"
    ps -axww -o pid,ppid,etime,time,%cpu,stat,command > "$dir/processes.txt"
    # pgrep matches the first 16 characters of a process's name, so swift-plugin-server is swift-plugin-ser.
    for pid in $(pgrep -x 'xcodebuild|xcbeautify|SWBBuildService|XCBBuildService|swift-frontend|swift-driver|clang|ld|swift-plugin-ser|CuckooGenerator|xctest|XCTestRunner'); do
        name="$(ps -o comm= -p "$pid" | xargs basename)"
        sudo -n sample "$pid" 5 -file "$dir/sample-$pid-$name.txt" > /dev/null 2> "$dir/sample-$pid-$name.err" &
    done
    wait
done

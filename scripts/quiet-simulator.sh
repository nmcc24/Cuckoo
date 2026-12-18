#!/usr/bin/env bash
# Quiets a freshly booted iOS simulator before tests run on it, for CI on macOS:
#
#   scripts/quiet-simulator.sh SIMULATOR_ID
#
# A booted iOS 27 simulator runs background daemons that can spin on most of a hosted runner's three cores for more
# than ten minutes, which starved xcodebuild until it gave up finding the simulator, or froze the runner (2026-12-18).
# None of them takes part in a unit test run, so this pauses them with SIGSTOP (launchd restarts a daemon that exits,
# not one that is stopped), including any that start while it waits. It waits until the simulator's processes together
# use less than BUSY_PERCENT percent of one core for three samples in a row, giving up after MAX_SECONDS, and prints
# their CPU use at every sample, so a slow run's log shows what was still busy.
#
# A process calling a paused daemon synchronously waits until the call times out: if the test step ever stalls after
# this, look for XPC waits in the xctest sample first. Shutting the simulator down ends the paused daemons, after
# launchd_sim's exit timeout (a stopped process doesn't act on SIGTERM).
set -uo pipefail

simulator_id="$1"
busy_percent="${BUSY_PERCENT:-100}"
max_seconds="${MAX_SECONDS:-600}"
# Process names, as pgrep sees them (the first 16 characters), of the daemons seen spinning on CI.
noisy='locationd|homed|rapportd|apsd|dasd|financed|siriknowledged|biomed'

# The simulator's processes are the children of its launchd_sim, whose command line names the simulator's directory.
launchd_sim="$(pgrep -f "launchd_sim .*/Devices/$simulator_id/" | head -1)"
if [[ -z "$launchd_sim" ]]; then
    echo "::warning title=Simulator::No launchd_sim for $simulator_id; testing without quieting it."
    exit 0
fi

seen=","
pause_noisy() {
    local pid
    for pid in $(pgrep -P "$launchd_sim" -x "$noisy"); do
        [[ "$seen" == *",$pid,"* ]] && continue
        seen="$seen$pid,"
        kill -STOP "$pid" && echo "Paused $(ps -o comm= -p "$pid" | sed 's|.*/||') ($pid)"
    done
}

busiest=""
quiet=0
start=$(date +%s)
pause_noisy
while (( $(date +%s) - start < max_seconds )); do
    sleep 10
    pause_noisy
    # ps reports a decaying average, so a daemon just paused still counts for a few samples. A command may contain
    # spaces (the runtime's path does), so a process's name is whatever follows the last slash of fields 3 on.
    read -r usage busiest < <(ps -axo ppid=,%cpu=,comm= | awk -v parent="$launchd_sim" '
        $1 == parent {
            total += $2
            if ($2 >= 10) {
                name = $3
                for (i = 4; i <= NF; i++) name = name " " $i
                sub(/.*\//, "", name)
                list = list sprintf("%s %s%%, ", name, $2)
            }
        }
        END { printf "%d %s\n", total, list }')
    echo "$(date -u +%H:%M:%S) simulator CPU ${usage}%: ${busiest%,}"
    if (( usage < busy_percent )); then
        quiet=$((quiet + 1))
        (( quiet >= 3 )) && exit 0
    else
        quiet=0
    fi
done
echo "::warning title=Simulator::Still busy after $max_seconds seconds (${busiest%,}); testing anyway."

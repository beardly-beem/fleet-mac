#!/bin/zsh
# Measure the web board against a sandbox copy of the board server and print the median and
# 95th percentile of each metric. Takes about 12 minutes, most of it waiting on the page's
# 20 second poll for the new-card metric. Options go to fleet-bench, for example --runs 5.
set -euo pipefail
cd "${0:A:h}/.."
swift build -c release --product fleet-bench -Xswiftc -warnings-as-errors
"$(swift build -c release --show-bin-path)/fleet-bench" "$@"

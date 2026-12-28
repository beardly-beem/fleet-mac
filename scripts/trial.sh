#!/bin/zsh
# Platform trial: notifications, a Touch ID key, the global hotkey and the menu bar item,
# all under the ad hoc signature. Each run's results are added to TRIAL-RESULTS.md.
#
#   scripts/trial.sh          the user's run: build, first run, rebuild, run again (about 2 minutes)
#   scripts/trial.sh quiet    no prompts: build, quiet run, rebuild, quiet run
set -euo pipefail
cd "${0:A:h}/.."

app="$HOME/Applications/Chloe.app"
reports="$HOME/Library/Application Support/com.example.chloe/trial"
quiet=$([[ "${1:-}" == "quiet" ]] && echo 1 || echo 0)

run() {  # run <mode>: launch the trial and wait for it to quit, then record its report
  rm -f "$reports/latest.json"
  open -W -n "$app" --args --trial "$1"
  if [[ ! -f "$reports/latest.json" ]]; then
    echo "The $1 run saved no report. Did the app quit early?" >&2
    exit 1
  fi
  python3 -B scripts/trial_note.py "$reports/latest.json" TRIAL-RESULTS.md
}

scripts/bundle.sh
if (( quiet )); then
  run quiet
  scripts/bundle.sh
  run quiet
  exit 0
fi

cat <<'MSG'

First run. A window opens with four checks.
  1. Click Allow when macOS asks about notifications.
  2. Touch the Touch ID sensor when asked.
  3. Switch to any other app and press Control+Option+Space.
The window closes by itself when all four are done.
MSG
run first

echo "\nRebuilding, so the next run is a new signed build."
scripts/bundle.sh
cat <<'MSG'

Second run, after the rebuild. Touch the Touch ID sensor once.
There should be no notification prompt this time.
MSG
run rebuild
echo "\nDone. The results are in TRIAL-RESULTS.md."

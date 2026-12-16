"""Add one trial report (JSON) to the results note as a short table."""

import json
import sys

report_path, note_path = sys.argv[1], sys.argv[2]
report = json.load(open(report_path))
lines = [
    "",
    f"### {report['mode']} run, build {report['build']}, {report['at']}",
    "",
    "| Check | Result | Detail |",
    "|---|---|---|",
]
for check in report["checks"]:
    detail = check["detail"].replace("|", "\\|")
    lines.append(f"| {check['name']} | {check['result']} | {detail} |")
with open(note_path, "a") as note:
    note.write("\n".join(lines) + "\n")
print("\n".join(lines))

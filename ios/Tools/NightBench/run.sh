#!/bin/sh
# Builds the bench, fetches the public photographs (once) and scores Silver's night rendering.
#   Tools/NightBench/run.sh [work_dir]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=${1:-"$here/work"}
python3 -m pip install --quiet numpy pillow pyarrow
(cd "$here" && swift build -c release)
[ -d "$work/sets/street" ] || python3 -I "$here/fetch_data.py" "$work"
python3 -I "$here/bench.py" "$work/sets" "$work/report"
cat "$work/report/report.md"

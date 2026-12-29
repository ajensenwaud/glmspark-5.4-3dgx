#!/usr/bin/env bash
# Update to the newest version of this recipe: its scripts, the engine image and the weights. Run it on the first Spark.
# Your settings in scripts/local.sh stay. A running server keeps running until you restart it.
set -euo pipefail
cd "$(dirname "$0")"
old=$(git rev-parse HEAD)
git pull --ff-only
new=$(git rev-parse HEAD)
if [[ "$old" == "$new" ]]; then echo "already the newest version; checking the image and the weights"; else git --no-pager log --oneline "$old..$new"; fi
scripts/prepare.sh image copy key
scripts/fetch_pack.sh
echo "updated; to use it: ./stop.sh && ./start.sh"

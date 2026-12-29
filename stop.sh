#!/usr/bin/env bash
# Stop all three Sparks: save each one's log in logs/ and remove its container.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
source "$ROOT/scripts/config.sh"
need_ranks
ts=$(date +%Y%m%d-%H%M%S)
mkdir -p "$LOG_DIR"
for (( r = 0; r < WORLD; r++ )); do
  c="$CONTAINER-r$r"; g=/tmp/$CONTAINER-memguard-r$r
  if on_rank "$r" "docker ps -a --format '{{.Names}}'" | grep -qx "$c"; then
    on_rank "$r" "docker stop -t 30 $c >/dev/null; docker logs $c 2>&1" > "$LOG_DIR/$c-$ts.log"
    on_rank "$r" "docker rm -f $c >/dev/null" && echo "rank $r ($(where "$r")) stopped: logs/$c-$ts.log"
  fi
  on_rank "$r" "cat $g.log 2>/dev/null; rm -f $g.log $g.sh" > "$LOG_DIR/memguard-r$r-$ts.log"
  [[ -s "$LOG_DIR/memguard-r$r-$ts.log" ]] || rm -f "$LOG_DIR/memguard-r$r-$ts.log"
done

#!/usr/bin/env bash
# Serve GLM-5.4 on three Sparks. Run it on the first; the API answers there on PORT. Extra arguments go to the server.
#   DRY_RUN=1 ./start.sh prints each Spark's command and starts nothing.
# Settings: scripts/config.sh, with yours in scripts/local.sh. Stop with ./stop.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
source "$ROOT/scripts/config.sh"
need_ranks
log() { echo "[start $(date +%H:%M:%S)] $*"; }
die() { echo "[start] $*" >&2; exit 1; }
API="http://$([[ "$HOST" == 0.0.0.0 ]] && echo 127.0.0.1 || echo "$HOST"):$PORT"
[[ "$HOST" == 127.0.0.1 || -n "$API_KEY_FILE" ]] || die "HOST=$HOST needs API_KEY_FILE"
AUTH=(); [[ -n "$API_KEY_FILE" ]] && AUTH=(-H "Authorization: Bearer $(cat "$API_KEY_FILE")")

# 1. The cables: each rank's port to each neighbour, and the first Spark's address as each one reaches it.
eval "$(python3 "$ROOT/scripts/mesh.py" "${RANK_HOSTS[@]}" | tr ' ' '\n')" || die "cannot read the cables (scripts/mesh.py)"
val() { local v="R${1}_$2"; echo "${!v}"; }
MASTER=$(ip -j -4 addr show dev "$BOOT_IF" | python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["addr_info"][0]["local"])') || die "no address on BOOT_IF=$BOOT_IF"

# 2. Each rank's docker command
mapfile -t ENGINE < <(engine_env)
rank_cmd() { # rank, then the server's extra arguments
  local r=$1 x; shift
  local a=(-d --name "$CONTAINER-r$r" --gpus all --network host --ipc host --ulimit memlock=-1 --cap-add IPC_LOCK
    --device /dev/infiniband --log-opt max-size=100m --log-opt max-file=3 --user "$(on_rank "$r" 'echo $(id -u):$(id -g)')" -e HOME=/state
    -v "$PACK_DIR:/pack:ro" -v "$RANK_KEY:/key/rank.key:ro" -v "$STATE_ROOT/home:/state") # what the server measures at its first start
  for x in "${ENGINE[@]}" TF_TP_ROCE_HCA="$(val "$r" HCA)" TF_TP_MASTER="$(val "$r" MASTER)"; do a+=(-e "$x"); done
  (( r )) || a+=(-e TF_TP_LISTEN=0.0.0.0)
  local s=(serve /pack --tp "$WORLD" --rank "$r" --master "$MASTER" --master-port "$MASTER_PORT" --rank-secret /key/rank.key
    --host "$HOST" --port "$PORT" --name "$SERVED_NAME" --context "$CONTEXT" --parallel "$PARALLEL")
  [[ "$DRAFTER" == 1 ]] && { a+=(-v "$DRAFT_DIR:/drafter:ro"); s+=(--drafter /drafter); } || s+=(--no-drafts)
  [[ "$VISION" == 1 ]] && s+=(--vision --vision-max-images "$VISION_IMAGES" --vision-image-tokens "$VISION_IMAGE_TOKENS")
  [[ -n "$API_KEY_FILE" ]] && { (( r )) || a+=(-v "$API_KEY_FILE:/key/api.key:ro"); (( r )) || s+=(--api-key-file /key/api.key); }
  printf '%q ' docker run "${a[@]}" "$IMAGE" tensorfold-native "${s[@]}" "$@"
}
CMD=(); for (( r = 0; r < WORLD; r++ )); do CMD[r]=$(rank_cmd "$r" "$@"); done
if [[ "${DRY_RUN:-0}" == 1 ]]; then
  for (( r = 0; r < WORLD; r++ )); do printf 'rank %s %s:\n  %s\n\n' "$r" "$(where "$r")" "${CMD[r]}"; done
  exit 0
fi

# 3. Checks on every Spark, all three at once. The model's files still in memory would slow the server, so they go first.
ss -Hltn "( sport = :$PORT )" | grep -q . && die "port $PORT is taken"
check() { # rank
  on_rank "$1" "bash -s -- '$CONTAINER-r$1' '$IMAGE' '$RANK_KEY' '$MODELS_ROOT' '$PACK_DIR' $([[ $DRAFTER == 1 ]] && printf '%q' "$DRAFT_DIR")" <<'CHECK'
c=$1 img=$2 key=$3 root=$4; shift 4
docker ps -a --format '{{.Names}}' | grep -qx "$c" && { echo "a $c container exists: ./stop.sh first"; exit 1; }
[ -z "$(nvidia-smi --query-compute-apps=pid --format=csv,noheader)" ] || { echo "the GPU is in use"; exit 1; }
docker image inspect "$img" >/dev/null 2>&1 || { echo "no image: run scripts/prepare.sh"; exit 1; }
mkdir -p "${key%/*}/home"
[ -s "$key" ] || { echo "no shared secret: run scripts/prepare.sh"; exit 1; }
for d in "$@"; do [ -s "$d/config.json" ] || { echo "nothing in $d: run scripts/fetch_pack.sh"; exit 1; }; done
python3 - "$root" "$@" <<'PY'
import os, sys
for root in sys.argv[1:]:
    for d, _, fs in os.walk(root):
        for f in fs:
            try:
                fd = os.open(os.path.join(d, f), os.O_RDONLY); os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED); os.close(fd)
            except OSError: pass
PY
awk '/MemAvailable/ {print int($2 / 1048576)}' /proc/meminfo
CHECK
}
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT; pids=()
for (( r = 0; r < WORLD; r++ )); do check "$r" > "$out/$r" 2>&1 & pids[r]=$!; done
for (( r = 0; r < WORLD; r++ )); do
  wait "${pids[r]}" || die "rank $r ($(where "$r")): $(cat "$out/$r")"
  m=$(tail -1 "$out/$r")
  log "rank $r ($(where "$r")): $m GiB of memory free"
  (( m >= MIN_AVAIL_GIB )) || die "rank $r has less than $MIN_AVAIL_GIB GiB free"
done

# 4. Start the others first, then the API here
for (( r = WORLD - 1; r >= 0; r-- )); do on_rank "$r" "${CMD[r]}" >/dev/null || die "rank $r did not start: ./stop.sh"; done
if [[ "$MEMGUARD_GIB" != 0 ]]; then
  for (( r = 0; r < WORLD; r++ )); do
    g=/tmp/$CONTAINER-memguard-r$r
    on_rank "$r" "cat > $g.sh && { setsid nohup bash $g.sh $CONTAINER-r$r $MEMGUARD_GIB $MEMGUARD_HOLD_S $MEMGUARD_HARD_GIB > $g.log 2>&1 < /dev/null & }" < "$ROOT/scripts/memguard.sh"
  done
fi
log "loading: about two minutes, three the first time"
t0=$SECONDS
until curl -sf --max-time 5 "${AUTH[@]}" "$API/v1/models" >/dev/null; do
  for (( r = 0; r < WORLD; r++ )); do
    on_rank "$r" "docker ps --format '{{.Names}}'" | grep -qx "$CONTAINER-r$r" ||
      { on_rank "$r" "docker logs --tail 30 $CONTAINER-r$r" 2>&1; die "rank $r stopped: ./stop.sh saves every log"; }
  done
  (( SECONDS - t0 < ${READY_TIMEOUT_S:-1800} )) || die "not ready after ${READY_TIMEOUT_S:-1800} s"
  sleep 5
done
body='{"model":"'"$SERVED_NAME"'","messages":[{"role":"user","content":"What is 17 * 23? Answer with the number only."}],"max_tokens":1024,"temperature":0}'
reply=$(curl -sf --max-time 600 "${AUTH[@]}" -H 'Content-Type: application/json' -d "$body" "$API/v1/chat/completions") || die "the first request failed: ./stop.sh saves every log"
log "17 * 23 = $(python3 -c 'import json,sys; print(json.load(sys.stdin)["choices"][0]["message"]["content"].strip())' <<< "$reply")"
if [[ -z "${AGAIN:-}" ]] && docker logs "$CONTAINER-r0" 2>&1 | grep -q "expert form (timed)"; then
  log "the server has measured its steps, which it does once; starting again, as it runs 3% faster and loads in half the time after that"
  "$ROOT/stop.sh" >/dev/null; rm -rf "$out"; AGAIN=1 exec "$ROOT/start.sh" "$@"
fi
log "ready after $((SECONDS - t0)) s: $API/v1, model $SERVED_NAME"

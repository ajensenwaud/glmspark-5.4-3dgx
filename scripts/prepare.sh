#!/usr/bin/env bash
# Prepare all three Sparks; run it on the first. Steps (default: all, in order; name one or more to run only those):
#   image   build the engine image here, unless it exists
#   copy    copy the image to the other two and compare its layers
#   key     the Sparks' shared secret, made once here and copied
#   check   the image, the secret and the weights on every Spark
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/config.sh"
need_ranks
log() { echo "[prepare $(date +%H:%M:%S)] $*"; }
die() { echo "[prepare] $*" >&2; exit 1; }

step_image() {
  if docker image inspect "$IMAGE" >/dev/null 2>&1; then log "image $IMAGE exists"; return; fi
  if ! docker image inspect "$BUILD_BASE" >/dev/null 2>&1; then
    log "building the base image $BUILD_BASE"
    DOCKER_BUILDKIT=1 docker build -f "$ROOT/docker/Dockerfile.base" -t "$BUILD_BASE" --progress=plain \
      --build-arg BASE_IMAGE="$BASE_IMAGE" "$ROOT/docker"
  fi
  log "building $IMAGE: TensorFold ${TF_COMMIT:0:12} and $(ls "$ROOT"/patches-zig/*.patch | wc -l) patches"
  DOCKER_BUILDKIT=1 docker build -f "$ROOT/docker/Dockerfile" -t "$IMAGE" --progress=plain \
    --build-arg BUILD_BASE="$BUILD_BASE" --build-arg TF_REPO="$TF_REPO" --build-arg TF_COMMIT="$TF_COMMIT" \
    --build-arg TF_TREE="$TF_TREE" --build-arg OPTIMIZE="$OPTIMIZE" "$ROOT"
  log "built: $(docker run --rm "$IMAGE" cat /opt/tensorfold/COMMIT)"
}

layers() { echo "docker image inspect --format '{{json .RootFS.Layers}}' $IMAGE"; }
step_copy() {
  local r mine; mine=$(bash -c "$(layers)") || die "no image here: run scripts/prepare.sh image"
  for (( r = 1; r < WORLD; r++ )); do
    if [[ "$(on_rank "$r" "$(layers)" 2>/dev/null)" == "$mine" ]]; then log "rank $r has the image"; continue; fi
    log "copying the image to rank $r ($(where "$r"))"
    docker save "$IMAGE" | on_rank "$r" "docker load" >/dev/null
    [[ "$(on_rank "$r" "$(layers)")" == "$mine" ]] || die "the image differs on rank $r"
  done
}

step_key() {
  mkdir -p "$(dirname "$RANK_KEY")"
  [[ -s "$RANK_KEY" ]] || (umask 077; head -c 32 /dev/urandom | base64 > "$RANK_KEY")
  chmod 600 "$RANK_KEY"
  local r
  for (( r = 1; r < WORLD; r++ )); do
    on_rank "$r" "mkdir -p '$(dirname "$RANK_KEY")' && umask 077 && cat > '$RANK_KEY' && chmod 600 '$RANK_KEY'" < "$RANK_KEY"
  done
  log "the shared secret is on every Spark"
}

step_check() {
  local r
  for (( r = 0; r < WORLD; r++ )); do
    log "rank $r ($(where "$r")): $(on_rank "$r" "docker image inspect '$IMAGE' >/dev/null 2>&1 && echo image ok || echo NO IMAGE
      test -s '$RANK_KEY' && echo secret ok || echo NO SECRET
      test -s '$PACK_DIR/config.json' && echo model ok || echo 'NO MODEL (scripts/fetch_pack.sh)'
      test -s '$DRAFT_DIR/model.safetensors' && echo drafter ok || echo 'NO DRAFTER (scripts/fetch_pack.sh)'
      df -h --output=avail / | tail -1 | tr -d ' ' | sed 's/\$/ of disk free/'" 2>&1 | paste -sd, | sed 's/,/, /g')"
  done
}

mkdir -p "$LOG_DIR"
steps=("$@"); (( ${#steps[@]} )) || steps=(image copy key check)
for s in "${steps[@]}"; do
  declare -F "step_$s" >/dev/null || die "unknown step $s (image copy key check)"
  "step_$s"
done

#!/usr/bin/env bash
# Download the model and its drafter at pinned revisions, copy them to the other two Sparks, and check every copy.
# Uses curl only. After an interruption, run it again and it carries on.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/config.sh"
need_ranks
log() { echo "[fetch $(date +%H:%M:%S)] $*"; }
die() { echo "[fetch] $*" >&2; exit 1; }
[[ "$PACK_REV" =~ ^[0-9a-f]{40}$ && "$DRAFT_REV" =~ ^[0-9a-f]{40}$ ]] || die "PACK_REV and DRAFT_REV must be full revisions in scripts/config.sh"
eval "$(python3 "$ROOT/scripts/mesh.py" "${RANK_HOSTS[@]}" | tr ' ' '\n')"
link_of() { local v="R${1}_TO${2}"; echo "${!v}"; }   # rank p's address on the cable from rank r

get() { # repo revision folder files
  local pass
  log "$1 at ${2:0:12} to $3"
  for pass in 1 2 3; do
    INCLUDE=$4 "$ROOT/scripts/fetch_hf_pinned.sh" "$1" "$2" "$3" | tail -1 && return
  done
  die "the download did not complete: run scripts/fetch_pack.sh again"
}
get "$PACK_ID" "$PACK_REV" "$PACK_DIR" .
get "$DRAFT_ID" "$DRAFT_REV" "$DRAFT_DIR" '^(config\.json|model\.safetensors|LICENSE)$'

for (( r = 0; r < WORLD; r++ )); do
  d="$ROOT/scripts"
  if (( r )); then
    u=${RANK_HOSTS[r]}; [[ "$u" == *@* ]] && u=${u%%@*} || u=$(on_rank "$r" whoami)
    d=$STATE_ROOT; to="$u@$(link_of 0 "$r")"
    log "copying to rank $r ($(where "$r"))"
    on_rank "$r" "mkdir -p '$PACK_DIR' '$DRAFT_DIR' '$d'"
    rsync -a --partial --exclude '.*' "$PACK_DIR/" "$to:$PACK_DIR/"
    rsync -a --partial --exclude '.*' "$DRAFT_DIR/" "$to:$DRAFT_DIR/"
    rsync -a "$ROOT/scripts/pack_manifest.py" "$ROOT"/scripts/*-manifest.json "$to:$d/"
  fi
  for what in "$PACK_DIR pack" "$DRAFT_DIR drafter"; do
    out=$(on_rank "$r" "python3 '$d/pack_manifest.py' check '${what% *}' '$d/${what##* }-manifest.json' 2>&1") || die "rank $r: the ${what##* } is damaged: $(tail -3 <<< "$out")"
    log "rank $r ($(where "$r")): ${what##* } $(tail -1 <<< "$out")"
  done
done
log "done; next: ./start.sh"

# Every pin and default of the recipe. Your own hosts go in scripts/local.sh (gitignored), never here.
# shellcheck shell=bash disable=SC2034
HERE_CFG="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# The Sparks: set in scripts/local.sh. RANK_HOSTS[r] is rank r's ssh target; rank 0, the API, is this host ('-').
RANK_HOSTS=("-")
BOOT_IF="${BOOT_IF:-}"   # the network interface all three Sparks reach each other on, such as their LAN port
[[ -f "$HERE_CFG/local.sh" ]] && source "$HERE_CFG/local.sh"
WORLD=${#RANK_HOSTS[@]}

need_ranks() {
  (( WORLD == 3 )) || { echo "set RANK_HOSTS in scripts/local.sh to three hosts, e.g. RANK_HOSTS=(- user@spark2 user@spark3)" >&2; exit 2; }
  [[ "${RANK_HOSTS[0]}" == - ]] || { echo "rank 0 runs on this host: RANK_HOSTS[0] must be '-'" >&2; exit 2; }
  [[ -n "$BOOT_IF" ]] || { echo "set BOOT_IF in scripts/local.sh to the interface the Sparks share, e.g. enP7s7" >&2; exit 2; }
}
on_rank() { # rank command...: run a shell command on that rank's Spark
  local h=${RANK_HOSTS[$1]}; shift
  if [[ "$h" == - ]]; then bash -c "$*"; else ssh -o BatchMode=yes "$h" "$*"; fi
}
where() { [[ "${RANK_HOSTS[$1]}" == - ]] && echo "here" || echo "on ${RANK_HOSTS[$1]}"; }

# Engine: TensorFold main at a pinned commit plus patches-zig/. TF_TREE is the patched tree every build must reach.
TF_REPO="${TF_REPO:-https://github.com/ashhart/TensorFold.git}"
TF_COMMIT="${TF_COMMIT:-dd6030b8ac1e11df7fc6aca51d301611412689d9}"
TF_TREE="${TF_TREE:-f3d63add721320ab4cb31e52591602d75e6bc276}"
OPTIMIZE="${OPTIMIZE:-ReleaseFast}"
BUILD_BASE="${BUILD_BASE:-qwen4spark-zig:0.17.0}"   # Zig 0.17.0 and nvcc 13.3.73; built from docker/Dockerfile.base when missing
BASE_IMAGE="${BASE_IMAGE:-ghcr.io/miaai-lab/glm-5.3-flash-exl3-2x-dgx-sparks-tensorfold@sha256:14f15591eae5d6a540f09218d3852068962fe5381371bbfefe0e9194cd834529}"
image_hash() { # the image's tag follows its inputs
  (cd "$HERE_CFG/.." && cat docker/Dockerfile patches-zig/*.patch; echo "$TF_COMMIT $OPTIMIZE $BUILD_BASE") | sha256sum | cut -c1-12
}
IMAGE="${IMAGE:-glmspark-5.4:${TF_COMMIT:0:8}-$(image_hash)}"

# Weights, at the same path on every Spark
MODELS_ROOT="${MODELS_ROOT:-$HOME/models}"
PACK_ID="${PACK_ID:-ajensenwaud/GLM-5.4-FITQ2-2.20bpw}"
PACK_REV="${PACK_REV:-50f10737b3ed023fe94a35e3663654328fe5b9ee}"
PACK_DIR="${PACK_DIR:-$MODELS_ROOT/GLM-5.4-FITQ2-2.20bpw}"
DRAFT_ID="${DRAFT_ID:-Inferact/GLM-5.4-DFlash2}"
DRAFT_REV="${DRAFT_REV:-395bae955efe3bb37d8ad810dc7c2faf61abc1bb}"
DRAFT_DIR="${DRAFT_DIR:-$MODELS_ROOT/GLM-5.4-DFlash2}"

# Serve
PORT="${PORT:-8888}"
HOST="${HOST:-127.0.0.1}"              # another address needs API_KEY_FILE
API_KEY_FILE="${API_KEY_FILE:-}"       # a file holding the API key
SERVED_NAME="${SERVED_NAME:-GLM-5.4}"
CONTEXT="${CONTEXT:-131072}"           # the longest conversation, in tokens
PARALLEL="${PARALLEL:-1}"              # conversations at once
DRAFTER="${DRAFTER:-1}"                # 1: DFlash2 drafts; 0: one token at a time
VISION="${VISION:-1}"                  # 1: pictures and video; 0: text only, 2 GiB less on the first Spark
VISION_IMAGES="${VISION_IMAGES:-16}"   # the most pictures in a request, a conversation's earlier ones included
VISION_IMAGE_TOKENS="${VISION_IMAGE_TOKENS:-16384}" # what they may take together; a 1920 x 1080 picture is about 2,700
ATTENTION_8BIT="${ATTENTION_8BIT:-1}"  # 1: kv_a, kv_b and the indexer rounded to 8 bits while loading, 3% faster; 0: as in the pack
CONTAINER="${CONTAINER:-glmspark-5.4}" # -r<rank> on each Spark
STATE_ROOT="${STATE_ROOT:-$HOME/.cache/glmspark-5.4}"
RANK_KEY="$STATE_ROOT/rank.key"   # the Sparks' shared secret, made by scripts/prepare.sh
LOG_DIR="${LOG_DIR:-$HERE_CFG/../logs}"
MASTER_PORT="${MASTER_PORT:-29583}"    # between the Sparks, with the port after it
WIRE_PORT="${WIRE_PORT:-29601}"        # between the Sparks, with the seven ports after it
MIN_AVAIL_GIB="${MIN_AVAIL_GIB:-100}"  # refuse to start with less free memory than this on any Spark
MEMGUARD_GIB="${MEMGUARD_GIB:-2.5}"    # stop a rank whose Spark stays under this for MEMGUARD_HOLD_S seconds; 0: off
MEMGUARD_HOLD_S="${MEMGUARD_HOLD_S:-4}"
MEMGUARD_HARD_GIB="${MEMGUARD_HARD_GIB:-1}"

engine_env() { # the same on every rank
  local e=(TF_GLM_DRAFT_NOISE=1 TF_GLM_DRAFT_BETA=1 TF_GLM_DRAFT_SPLIT=1 TF_GLM_ROCE_MULTI=1
    TF_TP_ROCE_FALLBACK=error TF_TP_ROCE_FAST=1 TF_TP_MAILBOX_MAX_KB=1024
    TF_TP_KERNEL_IMAGE=/opt/tensorfold/lib/tp_mailbox.fatbin TF_TP_PORT="$WIRE_PORT" TF_RANK_SECRET_FILE=/key/rank.key
    NCCL_SOCKET_IFNAME="$BOOT_IF" NCCL_IB_SUBNET_AWARE_ROUTING=1 NCCL_IB_SUBNET_PREFIX_LEN=24 NCCL_CUMEM_ENABLE=1
    NCCL_RUNTIME_CONNECT=1 NCCL_ALGO=Ring NCCL_DEBUG=WARN)
  [[ "$ATTENTION_8BIT" == 1 ]] && e+=(TF_GLM_DENSE_BITS=8)
  printf '%s\n' "${e[@]}"
}

# The engine image: TensorFold at a pinned commit plus patches-zig/, compiled for GB10. Nothing is installed on the host.
# scripts/prepare.sh passes every pin as a build argument; the build context is the recipe's root.
ARG BUILD_BASE=qwen4spark-zig:0.17.0
FROM ${BUILD_BASE}
ARG TF_REPO TF_COMMIT TF_TREE
ARG OPTIMIZE=ReleaseFast
ARG SM=121
ARG ZIG_JOBS=12
ARG XGRAMMAR_TAG=v0.2.8
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
ENV ZIG_GLOBAL_CACHE_DIR=/tmp/zig-global

# 1. The source; the patched tree must equal TF_TREE.
COPY patches-zig/ /opt/recipe-patches/
RUN git init -q /opt/tensorfold/src && cd /opt/tensorfold/src \
    && git fetch -q --depth=1 "$TF_REPO" "$TF_COMMIT" && git -c advice.detachedHead=false checkout -q FETCH_HEAD \
    && test "$(git rev-parse HEAD)" = "$TF_COMMIT" \
    && for p in /opt/recipe-patches/*.patch; do git apply --index --whitespace=nowarn "$p" || { echo "$p does not apply" >&2; exit 1; }; done \
    && tree=$(git write-tree) && echo "$TF_COMMIT $tree" > /opt/tensorfold/COMMIT \
    && { [ "$tree" = "$TF_TREE" ] || { echo "patched tree $tree, expected $TF_TREE" >&2; exit 1; }; }

# 2. The server, and the kernel it loads from a file for the links between the Sparks.
RUN --mount=type=cache,target=/tmp/zig-global cd /opt/tensorfold/src \
    && zig build native -j"$ZIG_JOBS" -Doptimize="$OPTIMIZE" -Dsm="$SM" -Dnvcc=/usr/local/cuda/bin/nvcc --prefix /opt/tensorfold \
    && mkdir -p /opt/tensorfold/lib && cd zig/src/fabric/tp \
    && /usr/local/cuda/bin/nvcc -fatbin -O3 -std=c++17 -gencode=arch=compute_${SM},code=sm_${SM} \
       -o /opt/tensorfold/lib/tp_mailbox.fatbin mailbox.cu \
    && rm -rf /opt/tensorfold/src/.zig-cache

# 3. Structured output and required tool calls (xgrammar).
RUN --mount=type=cache,target=/tmp/zig-global git -c advice.detachedHead=false clone -q --depth=1 \
       --branch "$XGRAMMAR_TAG" --recurse-submodules --shallow-submodules https://github.com/mlc-ai/xgrammar /opt/xgrammar \
    && cd /opt/tensorfold/src && zig build grammar -j"$ZIG_JOBS" -Dxgrammar=/opt/xgrammar --prefix /opt/tensorfold \
    && test -s /opt/tensorfold/native/lib/libtfgrammar.so && rm -rf /opt/xgrammar /opt/tensorfold/src/.zig-cache

# 4. Video: a static, decode-only FFmpeg at TensorFold's own pin, linked into libtfvideo.so.
RUN --mount=type=cache,target=/tmp/zig-global cd /opt/tensorfold/src && tools/zig/build_ffmpeg.sh /opt/ffmpeg >/dev/null \
    && zig build video -j"$ZIG_JOBS" -Dffmpeg=/opt/ffmpeg -Doptimize="$OPTIMIZE" -Dsm="$SM" -Dnvcc=/usr/local/cuda/bin/nvcc \
       --prefix /opt/tensorfold \
    && test -s /opt/tensorfold/native/lib/libtfvideo.so && mkdir -p /opt/tensorfold/licenses/ffmpeg \
    && cp /opt/ffmpeg/src/ffmpeg-*/{COPYING.LGPLv2.1,LICENSE.md} /opt/tensorfold/licenses/ffmpeg/ \
    && rm -rf /opt/ffmpeg /opt/tensorfold/src/.zig-cache

ENV PATH=/opt/tensorfold/native/bin:$PATH
WORKDIR /tmp
ENTRYPOINT []

# GLM-5.4 on 3x DGX Spark (GB10) with TensorFold

Z.ai's GLM-5.4 (754 billion parameters, 28 of its 78 layers run twice) served across three DGX Sparks, from a FITQ 2.0
pack at 2.2 bits a weight, on TensorFold, with the DFlash2 drafter.

Default settings: 128K context, one conversation at a time, drafter on, with pictures and video.

## Running it

What you need:
- Three GB10 DGX Sparks, each joined to the other two by a CX7 cable (a ring, no switch)
- Docker with the NVIDIA runtime on all three
- SSH keys from the first Spark to the other two, also over the cables
- About 260 GB of free disk on each

Ports: 8888 (API, on the first Spark). Between the Sparks, allow all traffic: they use 29583, 29584 and 29601 to 29608,
and NCCL picks more ports itself.

Copy `scripts/local.sh.example` to `scripts/local.sh` and set `RANK_HOSTS` and `BOOT_IF`. Then, on the first Spark:
```bash
scripts/prepare.sh        # the engine image, built here and copied to the other two
scripts/fetch_pack.sh     # the model (217 GB) and the drafter (4 GB), pinned and checked on every Spark
./start.sh                # OpenAI API on :8888, model id GLM-5.4
./stop.sh
./update.sh               # later: the newest version of the recipe, the image and the model
```

The model: [ajensenwaud/GLM-5.4-FITQ2-2.20bpw](https://huggingface.co/ajensenwaud/GLM-5.4-FITQ2-2.20bpw).

Settings in `scripts/config.sh` (override in `scripts/local.sh`): `CONTEXT`, `PARALLEL`, `DRAFTER=1|0`, `VISION=1|0` and
`ATTENTION_8BIT=1|0`, which rounds three small attention matrices to 8 bits while loading. A request takes up to 16
pictures and 2 videos, sent as `image_url` and `video_url` parts. The API listens on the first
Spark only; set `HOST` and `API_KEY_FILE` to serve your network.

## Model

| | |
|---|---|
| Size | 217 GB, about 83 GiB of weights on each Spark |
| Experts | 2 bits (gate and up) and 2.5 bits (down) |
| Other dense layers | 4 bits |
| Output head | 8 bits |
| Embeddings, vision, `kv_a`, `kv_b`, indexer | BF16, as in the original |
| Drafter | Inferact's DFlash2, as released |

## Quality

Settings: this serve against the BF16 original, token by token.

| Text | Same top token | Loss, original | Loss, this pack |
|---|---|---|---|
| Code | 93.0% | 1.047 | 1.064 |
| Technical text | 87.3% | 2.074 | 2.089 |
| Japanese | 87.8% | 1.436 | 1.462 |
| Wikipedia | 86.2% | 0.248 | 0.515 |

## Speed

Settings: one conversation, temperature 1.0, top-p 0.95. Mixed is eight prompts, five on code and three on prose.

| Prompts | With the drafter | Without |
|---|---|---|
| Mixed | 29.5 tok/s | 16.4 tok/s |
| Mixed, after 32,000 tokens | 27.6 tok/s | |
| Mixed, after 64,000 tokens | 26.9 tok/s | |
| Mixed, after 124,000 tokens | 25.7 tok/s | |
| GSM8K | 46.4 tok/s | |
| Mixed, temperature 0 | 30.6 tok/s | 16.4 tok/s |

Reading a prompt for the first time:

| Prompt | Speed |
|---|---|
| 2,000 tokens | 320 tok/s |
| 8,000 tokens | 286 tok/s |
| 32,000 tokens | 284 tok/s |
| 64,000 tokens | 281 tok/s |

Follow-up questions read only what is new.

## Credits and licence

Thanks to Z.ai for GLM-5.4; Ash Hart for [TensorFold](https://github.com/ashhart/TensorFold); Bizuayeu for patches 0023
to 0027 and the reference answers; Morrowmake for [FITQ](https://github.com/Morrowmake/fitq); Inferact for the DFlash2
drafter; Mia's AI Lab for the CUDA base image. Full list in `CREDITS.md`.

Recipe code: BSD 3-Clause. `patches-zig/` keep TensorFold's Apache-2.0. The model and the drafter are under the GLM-5.4
License. It requires a security review by Z.ai before commercial use by companies that sell access to models and have
revenue above 1 billion US dollars.

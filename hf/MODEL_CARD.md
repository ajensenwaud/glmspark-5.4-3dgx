---
license: other
license_name: glm-5.4
license_link: LICENSE
base_model: zai-org/GLM-5.4-BF16
base_model_relation: quantized
pipeline_tag: image-text-to-text
tags: [fitq, quantized, dgx-spark]
---

# GLM-5.4, FITQ 2.0, 2.20 bits per weight

This is Z.ai's GLM-5.4, packed to 217 GB so that it runs on three
NVIDIA DGX Sparks. It was made with FITQ 2.0 from the BF16 release.

It needs a build of TensorFold with GLM-5.4 support. This recipe builds
and starts it: https://github.com/ajensenwaud/glmspark-5.4-3dgx.

## Speed

Settings: three DGX Sparks, one request at a time, 128K context,
temperature 1.0, a separate DFlash2 drafter, kv_a, kv_b and the
indexer loaded at 8 bits.

| Prompts | Tokens a second |
|---|---|
| Mixed set | 29.5 |
| Mixed set after 124,000 tokens | 25.7 |
| GSM8K | 46.4 |

## Quality

Settings: same serve, compared with the BF16 original token by token.

| Text | Same top token | Loss, original | Loss, this pack |
|---|---|---|---|
| Code | 93.0% | 1.047 | 1.064 |
| Technical text | 87.3% | 2.074 | 2.089 |
| Japanese | 87.8% | 1.436 | 1.462 |
| Wikipedia | 86.2% | 0.248 | 0.515 |

It reads pictures and video. Contexts above 128K are not tested yet.

## Bits

| Part | Bits |
|---|---|
| Experts, gate and up | 2 |
| Experts, down | 2.5 |
| Dense layers and MTP layer | 4 |
| Output head | 8 |
| Embeddings, vision, kv_a, kv_b, indexer | as in the original |

## Licence and credits

- **Model.** GLM-5.4 is by Z.ai. Its licence is in LICENSE and
  applies to this pack.
- **Format.** FITQ 2.0 is at https://github.com/Morrowmake/fitq.
- **Reference answers.** Bizuayeu supplied the original model's
  answers for the Japanese and Wikipedia texts.

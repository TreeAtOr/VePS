# Training, selection and model provenance

There are two distinct experiments. The **reference model** in assets is the one used for the proof fixtures. The **public recipe** trains the same architecture from scratch and produces another model, with its own digest and verification key. The public recipe makes the method runnable without access to the original data. It does not reconstruct the private training history.

## Reference model

The archived training manifest contained 20,703 training records, 2,588 validation records and 2,588 test records. It was a mixed content-moderation corpus with drawings and sensitive material, including adult and graphic imagery. Its files, paths and individual identifiers are excluded from this repository. Assertions about identity grouping are limited by the annotations. Visually related images can have different IDs. This corpus is not representative of the open web.

1. The 2,048-output teacher used the architecture below. The lab notes describe a 32-epoch continuation from an earlier checkpoint, with view-pair contrastive training, binary-space penalties and mined negatives. Epoch 31 was selected on validation. The upstream checkpoint and full run configuration are unavailable. We cannot substantiate a bit-exact replay of that stage.
2. Training views ranked output rows. The extractor retained all 1,024 channels in its last layer. Only the final matrix shrank, from 2,048 to 512 rows. The archived [selected row indices and validation summaries](../assets/lineage.json) are zero-based.
3. Starting from the ranked projection, the run cached two training views and tuned the dense layer for six epochs. It used batch size 128, seed 42, AdamW with learning rate 0.000003, zero weight decay and gradient norm clipping at 1. The first epoch attained the highest validation mean transformed recall at a shared distance threshold of 140. The separate whole-network continuation and quantization-aware pilot are outside this model's lineage.
4. The selected FP32 checkpoint was quantized once using [export.py](../training/export.py). The archived checkpoint hash and the resulting binary hash are in lineage.json. The Python exporter reproduced the bundled bytes. The exact integer network and its range bounds can be checked without that checkpoint.

The original FP32 evaluation used 2,048 records per evaluation split. At threshold 140, the archived FP32 test summary recorded mean transformed recall 90.15%, worst-level pair false-positive rate 0.0001016 and clean query-any false-positive rate 14.75%. The pair target was exceeded. Four directed cross-group clean pairs had distance zero. **These historical measurements are not performance estimates for the quantized circuit or the public synthetic model.** We do not recommend threshold 140 for deployment.

## Public experiment

Use the repository root and a fresh output directory. The reference environment was Linux x86-64, Python 3.13, PyTorch 2.6.0+cu124 running on CPU, Pillow 13.0.0 and NumPy 2.2.6.

```sh
python3.13 -m venv .venv
. .venv/bin/activate
python -m pip install -r training/requirements.txt
make training-test
make train
make trained-demo
```

The last target audits the new weights, builds separate native binaries pinned to their SHA-256, performs a fresh local setup and proves the first test pattern. The bundled VK is specific to the original model and setup. Never reuse it for another model. To replay from scratch in the same checkout:

```sh
make train TRAIN_DIR=build/replay
cmp build/training/model.bin build/replay/model.bin
cmp build/training/run.json build/replay/run.json
```

Two runs in the reference environment produced SHA-256 `8bcca82f557bf38099c3e1c17bc0889b5a29fb53a3b9eb7ff45a6659f4f30969` for model.bin and selected head epoch 3. The checkpoint container, keys and proofs need not have identical bytes. Numerical libraries, image codecs, CPU instruction sets and GPU kernels can change training results. The script sets explicit seeds, single-threaded CPU math and deterministic PyTorch algorithms. The dependency list pins direct packages only.

The default data generator makes 64 deterministic images from random 8×8 color grids, resized to 128×128. There are 32 train, 16 validation and 16 test identities. This small experiment exercises each stage, including the proof interface. Sixteen validation identities give only 240 directed negative pairs. At the chosen pair budget, even one false match is too many. Do not use these numbers to estimate real-world accuracy.

### Own data

From the repository root with the Python environment activated, use a folder containing at least six distinct source groups.

```sh
./veps prepare ./images
./veps train --from-scratch
./veps export --backend gnark
build/training/bin/hash build/training/model.bin testdata/0/input.chw
```

Preparation reads images recursively using Pillow, applies EXIF orientation, converts to RGB and removes duplicates with identical dimensions and decoded RGB bytes. By default each remaining image is a source. For copies, crops and edits of one source, put each family in its own directory and use `--group-by-parent`. Identical images in two groups cause an error. Class folders are only appropriate when each class represents one identity. The split uses a deterministic shuffle of groups, with 10% rounded down for each of validation and test, at least two groups each, and the rest for training. Check `build/manifest.json` before training. Files and run directories must be fresh. Change paths with `prepare --out`, `train --manifest`, `train --out` and `export --run`.

To adapt the included model on the same data, skip the teacher and row selection.

```sh
./veps train --finetune --head-epochs 6 --out build/tuned
./veps export --backend gnark --run build/tuned
build/tuned/bin/prove build/tuned/model.bin build/tuned/proofs testdata/0/input.chw
```

`--finetune` starts with the shipped integer model by default. An optional path selects a compatible integer `.bin` or a trusted FP32 `.pt` from a 512-output run. Decoding divides weights by their layer scales and signed biases by the preactivation scales. The FP32 initialization round-trips to the shipped model bytes. The original FP32 values and optimizer state cannot be recovered. Only the final layer is updated. The run log records the starting digest. Export audits the selected checkpoint and builds a new hash tool, witness generator, prover and verifier. A new model needs its own setup. The npm build uses the bundled profile.

For manual splits supply a JSON manifest with a `records` array. Each record has a path relative to the manifest, a stable image ID, an identity group and a split. For example, one record could be

```json
{"path":"images/17.png","id":"17-crop","group":"17","split":"train"}
```

Use at least two groups in each of train, val and test. Assign all derivatives of a source to one group before splitting. The loader rejects IDs and groups crossing splits, but cannot detect duplicates hidden behind inconsistent labels. Use images you are authorized to train on. Preserve the manifest order and source bytes for replication.

```sh
sh tools/train.sh --manifest data/manifest.json --epochs 32 --batch 128 --out build/local
make trained-demo TRAIN_DIR=build/local
```

Use `--device cuda` if available. Cached features alone take 128 KiB per training pair. Mining compares all training identities in blocks and takes quadratic time. The exporter rejects unsafe coefficients or integer bounds. Do not bypass these checks.

### Optimization

The [model](../training/model.py) uses convolutions with kernel/stride 4/4, 3/2 and 4/4 and the polynomial u²+u. Its final spatial tensor has shape 1024×4×4. A dense layer emits one logit per coordinate. Zero maps to one. In training the centered bit values are −1 and +1, so normalized Hamming distance is (1−mean(a·b))/2.

**Teacher.** Initialize linear and convolutional weights with fan-in scaling. Use a first training batch to center and scale preactivations. Restrict Conv1 weights to ±127/256 after calibration and each update. AdamW uses learning rate 0.00003 with zero weight decay. The default three epochs progress through mild, medium and hard view distributions. [View generation](../training/data.py) seeds each sample by seed, epoch and image ID. It mixes crops, mirrors, rotations, perspective changes, color shifts, compression, blur, overlays and noise. The first view remains canonical with probability 0.8.

The public teacher loss uses group-supervised contrastive cross-entropy at temperature 0.12 on logits and on tanh(2z), with weights 1 and 0.7. It adds view alignment (0.25), magnitude regularization toward one (0.15), squared bit imbalance (0.1) and squared hinge losses on the nearest other-group distance below 0.35 (8) and the paired distance above 0.05 (2). The forward pass uses signs for the distance terms. Their surrogate gradients come from tanh(2z). This is a reduced teacher recipe, with in-batch mining only.

**Pruning.** On up to 1,024 training images, compute four views per identity. For each view take up to four nearest other-group examples per query, then the closest 1,024 nonzero-distance pairs. A tied pair with zero distance has no separating coordinate. Pair weights are 1/√max(distance/width, 0.02). The [ranking](../training/selection.py) uses weighted separation minus 0.5 times positive flip rate minus 0.1 times absolute mean sign. Scale priority to [0.05,1] and multiply by 1−0.5ρ², where ρ is the largest absolute correlation with a selected coordinate. Repeat greedily for 512 rows and restore their source order. This heuristic does not establish that 512 bits are sufficient.

**Head.** Freeze all convolutional features. Cache a training pair (epoch seed 11) and mine the nearest different-group neighbor using the first view's initial signs. For logits a, b and neighbor c, let p=d(a,b) and n=min(d(a,c),d(b,c)). Use signs with tanh(3z) gradients. With [x]₊=max(0,x), the [head loss](../training/model.py) is

```text
mean( [p−0.12]₊² + 4[0.36−n]₊² + 2[0.10+p−n]₊² ) + 0.2 MSE(a, a_initial)
```

**Evaluation.** The clean gallery and each query view have matching row order. Positives are diagonal pairs. Exclude all same-group examples from negatives. On validation select the largest integer threshold satisfying empirical directed pair FPR ≤ 10⁻⁴ at every level. A threshold of −1 rejects all. Rank epochs 1–6 by mean recall across mild, medium and hard, keeping the earliest tie. Epoch zero is a baseline. Freeze the threshold before evaluating test. Report query-any errors separately because each query has many chances to produce a false match. These metrics use floating-point logits. [The independent integer oracle](../training/reference.py) checks exported codes against the two proof fixtures.

## Reviewing the binary

```sh
python -m training.export assets/model.bin
python -m training.export build/training/selected.pt --out build/reexport
cmp build/training/model.bin build/reexport/model.bin
```

Only load trusted local checkpoints. The exporter accepts a state dictionary or an archive with an ema field. Details of the fixed-point scales, bit order and proof statement are in [PROTOCOL.md](PROTOCOL.md).

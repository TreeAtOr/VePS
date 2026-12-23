# VePS · Verifiable perceptual hashing

VePS lets you verify an image hash without seeing the pixels or running the neural network yourself. It is a research prototype built with Go, gnark and WebAssembly.

A *perceptual hash* is a compact description of an image. The goal is for a resized or recompressed copy to have a code close to the original. VePS maps a 128 × 128 RGB image to 512 bits. The number of bits that differ between two codes is their **Hamming distance**.

Suppose you maintain a catalogue of reference images. You hash each reference once. A contributor sends a proof and public inputs totalling **424 bytes**. With a trusted verification key, you can check the proof once and compare the contributor’s 64-byte code against the whole catalogue. You can change the matching threshold later without requesting another proof.

**What if the contributor also sends a JPEG?** The proof alone cannot tell you whether the contributor used the pixels from that file. If you have the JPEG and want to check its code, decode it and compute the hash locally.

[Run the example](#run-the-example) · [Verify in JavaScript](#verify-in-javascript) · [How it works](#how-it-works) · [Training](#training-and-reproducibility) · [Protocol](docs/PROTOCOL.md) · [What Lean proves](docs/FORMAL.md) · [Что доказывает Lean](docs/FORMAL.ru.md)

## Run the example

The two [public test images](testdata/README.md) are synthetic patterns. Use the first as your reference and the second, a checkerboard, as the contributor’s image. Each comes with a proof.

From the repository root, build the command-line tools with Go 1.26.8 and Make. If you extracted `veps-linux-amd64.tar.gz`, the tools are already in `build/` and you can skip `make all`.

```sh
make all
build/hash assets/model.bin testdata/0/input.chw testdata/1/input.chw
build/verify testdata/vk.bin testdata/1 testdata/1/hash.bin
```

The hash command prints each 64-byte code in hexadecimal, its distance from the first code and the input path. The table shows just the first eight bytes of each code.

| Image | First 8 bytes of the code | Bits different from the reference |
|---|---|---:|
| `testdata/0/input.chw` | `615bc07a308b0b04` | 0 |
| `testdata/1/input.chw` | `45f4e2e323cba256` | 159 |

The verifier prints `verified`. Now keep the same proof and change only the expected code.

```sh
build/verify testdata/vk.bin testdata/1 testdata/0/hash.bin
```

The command exits with status 1 and prints `unexpected pHash`. The checkerboard proof is still valid, but the command requires an exact match and the codes differ in 159 positions. Your application can make a separate decision based on distance.

## What the verifier learns

Under the [assumptions of the formal statement](docs/FORMAL.md), verification gives the following conclusion.

> There exists a 128 × 128 RGB image whose hash under the agreed model equals the public code. Packing those same pixels into polynomial coefficients and evaluating the polynomial at the public point `r` gives the public value `Y`.

The prover sends `proof.bin` and `public.bin`. The verifier obtains the key independently for the intended circuit and setup.

| File | Size | What it contains |
|---|---:|---|
| `proof.bin` | 196 bytes | A compressed Groth16 proof including one commitment |
| `public.bin` | 228 bytes | Seven field elements encoding `Y`, four 128-bit hash words and two challenges, `r` and `β` |
| `vk.bin` | 720 bytes | The verification key, reusable across proofs from the same setup |

The separate `hash.bin` is a copy of the public code. If a particular code is required, supply your own expected value. Reading the expected code from the same sender only checks consistency.

**Privacy.** The pixel array is the private input to the zero-knowledge proof. The hash and the pair `(r, Y)` are deliberately public. Someone with a short list of candidate images can use them to test guesses.

**Similarity.** Even a distance of zero means only that the codes are equal. Different images can share a code. This release implements the hash-only profile (`no_cert`) and offers no guarantee that a given edit will preserve the code.

**Identity.** A valid proof can be forwarded. Verification alone does not establish who created it, who owns the image or when the computation took place.

**Trust.** A key chosen by the prover could describe a different computation. The bundled key comes from a local test setup and is intended only for the examples. The combined protocol has neither an independent audit nor an end-to-end security proof.

### What Lean checks

Could a prover fill in the circuit variables a different way and get an incorrect output? [The circuit theorem](formal/VePS/Statement.lean) covers **every assignment satisfying the equations**. It proves that the 512 bits and `Y` come from the same byte array, with one possible exception. The batched byte check could accept an out-of-range value. For any one fixed set of committed values, [Lean bounds this exception](formal/VePS/Bound.lean) by 65,279 distinct challenges `β`. That count alone gives no error probability for the full protocol.

The critical assumption is that an accepted Groth16 proof corresponds to a solution of these equations with the same public and committed values. Lean takes that connection as a premise. The [formal guide](docs/FORMAL.md) explains the roles of the key, the transcript and the field arithmetic, and what the result implies for Hamming distance.

Run `make formal` from source with Go 1.26.8 and Lean 4.36.0. The Lean kernel checks the general theorems. A compiled Lean program then reads the weights independently, compares all 235,883 rows extracted from gnark and the order of all 65,281 committed variables, and checks a concrete solution on the first test image. Run `make lean-recheck` to replay the proofs in a fresh kernel environment.

## Verify in JavaScript

Here the verifier reads only the reference pixels. The checkerboard’s code comes from the verified public inputs. Use Node.js 24 and choose one way to get the runtime and test files.

- **From source**, run `make browser-test` with TinyGo 0.45.0, Go 1.26.8, Make and gzip installed. Node resolves `veps-phash` from the repository’s own `package.json`.
- **From the release**, extract `veps-web.tar.gz` into an empty directory for the test files. Place the npm archive there and run `npm install --prefix . ./veps-phash-0.1.0.tgz`. The package includes TypeScript declarations and the model. It supplies no trusted key.

Save this as `compare.mjs` next to `testdata/` and run `node compare.mjs`.

```js
import { readFile } from 'node:fs/promises'
import { createHasher, verifier } from 'veps-phash'

const hash = await createHasher()
const reference = hash(await readFile('testdata/0/input.chw'))

const verify = await verifier(await readFile('testdata/vk.bin'))
const proof = await readFile('testdata/1/proof.bin')
const signals = await readFile('testdata/1/public.bin')

console.log(verify.distance(proof, signals, reference)) // 159
```

Reuse the initialized functions across images. Choose one verification method per proof.

| Task | Call | Result |
|---|---|---|
| Require a particular code | `verify(proof, signals, expected)` | Boolean |
| Compare with one reference | `verify.distance(proof, signals, reference)` | Integer from 0 to 512, throws on rejection |
| Compare with many references | `verify.verifiedHash(proof, signals)` | 64 bytes on success, `null` on rejection |

For many references, import `hamming` from `veps-phash`. Call `verify.verifiedHash(proof, signals)` once. If it returns `null`, reject the proof. Otherwise, compare the returned code with each cached reference using `hamming(code, reference)`. The comparison runs locally in JavaScript. Recompute your catalogue whenever the model changes.

### Browser deployment

To try the browser demo, serve the extracted web archive or a checkout after `make browser-test`.

```sh
python3 -m http.server 8080 --bind 127.0.0.1
```

Open [the demo](http://127.0.0.1:8080/web/). It runs in a Web Worker and checks both codes, their distance, proof rejection and witness digests. The [JavaScript module](web/veps.mjs) loads each component on demand.

| Operation | Files loaded in addition to the JS runtime |
|---|---|
| Compute a code | `hash.wasm` (~290 kB) and `model.bin.gz` (12.43 MB) |
| Verify a proof | `verify.wasm` (~2 MB) |
| Generate a private debugging witness | `witness.wasm` (~345 kB) and `model.bin.gz` |

Verification alone requires neither model weights nor a constraint file. To serve ES modules directly, keep the relative layout of `web/` and `build/`.

<details>
<summary>Serving assets with a bundler</summary>

Copy the required WASM files and weights from `node_modules/veps-phash/build/` to a static directory. Pass its absolute URL with a trailing slash to `createHasher(base)`, `verifier(key, base)` or `witnessGenerator(base)`. Serve `model.bin.gz` without the HTTP `Content-Encoding: gzip` header. The loader decompresses it.

</details>

## Generate a proof for your own image

### Prepare the pixels

The input is a headerless `.chw` file in the native tools or a `Uint8Array` in JavaScript. Both contain 49,152 bytes in three consecutive planes, red, green and blue. Each plane holds 128 × 128 samples in row order, starting at the top left.

This example uses Pillow and NumPy to apply EXIF orientation and resize a JPEG to a square using bilinear interpolation. It stretches non-square images.

```sh
python - <<'PY'
from PIL import Image, ImageOps
import numpy as np

with Image.open('photo.jpg') as source:
    rgb = ImageOps.exif_transpose(source).convert('RGB')
    square = rgb.resize((128, 128), Image.Resampling.BILINEAR)
    np.asarray(square).transpose(2, 0, 1).tofile('photo.chw')
PY
```

In a browser, `rgbaToCHW(imageData.data)` rearranges an already resized 128 × 128 RGBA buffer and discards alpha. Agree on decoding, orientation, transparency and resizing before comparing results across clients. These choices happen outside the circuit.

### Run the native prover

Proof generation currently runs in the native tool. Allow several GiB of RAM. Use a fresh output directory for each invocation.

```sh
build/prove assets/model.bin build/photos photo.chw
build/verify build/photos/vk.bin build/photos/0 build/photos/0/hash.bin
```

The second command checks the proof against the code written by the prover. For an independent check, replace the last argument with a trusted 64-byte code.

Pass several `.chw` paths to one `build/prove` invocation to share the circuit and setup. The tool writes one numbered directory per image and keeps the proving key in memory. Each new invocation generates a new key even if the weights stay the same.

For a complete run using only the two bundled images, use `make prove`. The default output is `build/demo/`. Choose a different path with `make prove OUT=build/another`.

**Keep witnesses private.** A witness contains the input pixels and intermediate values. The prover builds its own witness with fresh randomness. For debugging, `build/witness assets/model.bin photo.chw build/private-witness` and the function returned by `await witnessGenerator()` produce a deterministic witness. Never send the resulting `.wtns` file to the verifier.

## How it works

### Why 512 bits?

The choice trades storage against the ability to distinguish images. The [training code](training/train.py) starts with 2,048 outputs. It rewards agreement between two views of one image, such as an original and a compressed crop, and penalizes close matches between different sources.

The [selection step](training/selection.py) favours bits that separate otherwise similar codes from different sources, rarely flip under edits and have a balanced mix of zeros and ones across the dataset. It penalizes bits that repeat information already selected. Training then updates only the 512 retained rows of the final layer.

This cuts storage from 256 to 64 bytes per image. All three convolutions still run. The experiment leaves open whether a shorter code would work as well.

### How do the implementations agree on every bit?

Each of the three convolutional layers uses the activation `u² + u`. A final linear layer produces 512 numbers. Negative values map to 0 and all other values map to 1. The first output becomes the most significant bit of the first byte. At export, the first layer’s weights become signed 8-bit integers and the remaining weights become signed 16-bit integers.

The polynomial activation lets the implementation carry an exact scale through the network. If `u = z / S`, then `u² + u = z(z + S) / S²`. The circuit computes the numerator and tracks the scale as a known constant. This avoids division and intermediate rounding. The [exporter](training/export.py) checks conservative bounds for every layer so that field arithmetic preserves the intended signed results for byte inputs. The [bounds for the bundled weights](assets/bounds.json) apply to that model only.

### What does the circuit check?

The [Go implementation](network.go) uses the same layer definitions to compute intermediate values and to generate the equations a valid computation must satisfy. The circuit checks that each pixel sample is a byte, enforces the network arithmetic and ties each public bit to the sign of its corresponding output.

Why can a network with 10,564,288 parameters fit in 235,883 constraints? The weights are fixed. Each weighted sum can appear as a linear expression in a constraint, so the circuit does not need a separate multiplication constraint for every weight. Long expressions still cost memory and time during proving.

Pixel samples and the low bytes of the shifted outputs share a single lookup table for values 0 through 255. The prover commits to the lookup data before deriving the Fiat–Shamir challenges. The [verifier](verify/verify.go) recomputes those challenges and checks the Groth16 proof over BN254. The [constraint breakdown](docs/PROTOCOL.md#constraint-accounting) lists 235,881 rows for the base computation and two for the gnark adapter.

When you only need the code, the [forward implementation](forward.go) skips witness construction. It processes four output channels together and chooses the integer digit width from the weights of each layer. The [forward tests](forward_test.go) compare its codes with those computed during witness generation. The [Python integer implementation](training/reference.py) independently checks the published examples.

## Training and reproducibility

The reference builds pin the SHA-256 digest of `assets/model.bin`. The [model history](assets/lineage.json) records the source checkpoint digest and the 512 selected rows. The original corpus and earlier training checkpoint are unavailable for redistribution. You can reproduce inference and check the published proofs. Training with the public recipe produces a different model.

To reproduce the public experiment, run the following in a fresh checkout. The 64 procedurally generated images exercise training, bit selection, export and proving. This small dataset cannot establish a real-world false-positive rate.

```sh
python3.13 -m venv .venv
. .venv/bin/activate
python -m pip install -r training/requirements.txt
make training-test train
make trained-demo
```

For [your own data](docs/TRAINING.md#own-data), use the same Python environment and at least six source groups. Keep all versions of the same original in one group. By default, preparation treats distinct decoded images as separate sources. Use `--group-by-parent` if each directory holds variants of one source.

```sh
./veps prepare ./images
./veps train --from-scratch --out build/local
./veps export --backend gnark --run build/local
```

To adapt the bundled model, use `./veps train --finetune --out build/tuned` and `./veps export --backend gnark --run build/tuned`. Only the final projection changes. Export builds native tools pinned to the new weights. Use a fresh setup for that model. The distributed npm package still targets the bundled weights.

### Choosing a distance threshold

A catalogue search makes many comparisons for each query. A low error rate per pair can still mean that people regularly see unrelated results.

In the archived experiment, two codes from the **floating-point model** counted as a match when they differed in at most 140 bits. The threshold was selected on validation data. The test compared each of 2,048 unmodified images with the other 2,047 and counted matches across source groups as errors.

| Question | Observed on the same test images |
|---|---:|
| How often did a comparison with another group pass? | 426 of 4,192,256 directed comparisons (0.0102%) |
| How often did a query return at least one match from another group? | 302 of 2,048 queries (14.75%) |

Four of the 426 cross-group matches had distance zero. Group labels can miss related images. The [training guide](docs/TRAINING.md) describes the source data and the limits of this evaluation.

**There is no validated threshold for the shipped integer model.** Choose one on separate validation data using the exact exported weights, preprocessing and catalogue size you plan to use. Report both error rates on held-out images.

## Measurements and checks

These local measurements cover two test images on a Ryzen 5 2600.

| Operation | Observed time | Scope |
|---|---:|---|
| Native circuit construction | 6.31 s | Once per prover invocation |
| Native local setup | 22.15 s | Shared by both proofs |
| Native Groth16 proving | 2.11 s per image | Timed `g.Prove` call only |
| Chrome Worker forward pass | 285 ms first, 190–205 ms subsequent | Four calls |
| Chrome Worker verification and distance | 56 ms first, 24 ms second | Two calls |

The proving timer excludes network evaluation, commitment preparation, setup and file I/O. Browser timings exclude asset loading, model initialization and image decoding. To measure your environment, run `make prove` in a fresh output directory and `node web/test.mjs hash` after building the WASM modules, or open the browser demo.

<details>
<summary>Tests, release builds and publication</summary>

- `make test` runs Go vet and tests, evaluates every base constraint against a witness and checks rejection of modified proofs and public inputs.
- `make package` builds the WASM modules, runs the test vectors, then installs and tests the npm archive offline in a clean directory. The [TinyGo build script](tools/build-verify.sh) renames a private gnark serializer in a temporary copy to avoid a compiler name conflict.
- `make release` on Linux amd64 writes native, web and npm archives with SHA-256 checksums to `build/release/`. The [build workflow](.github/workflows/check.yml) also repeats training and compares the exported model and run log. A matching version tag creates a GitHub Release after the checks pass.
- The [manual npm workflow](.github/workflows/npm.yml) verifies the released package name, version and checksum before publication. It uses the `npm` environment and its `NPM_TOKEN` secret.

</details>

## License

[MIT](LICENSE) © 2026 VePS contributors. The repository includes model parameters and procedural test fixtures. Dependencies retain their own licenses.

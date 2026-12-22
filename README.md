# VePS · Verifiable perceptual hashing

VePS is a research prototype for proving that a fixed neural network produced a 512-bit perceptual code from a private 128×128 RGB image. It combines a polynomial CNN, exact integer inference and a Groth16 proof over BN254. The same Go implementation drives native witness generation and a TinyGo WebAssembly build.

**The claim is about computation.** Given a trusted key and an expected code, the verifier checks a proof for a private pixel array consistent with that code and a public evaluation of the pixels. It does not authenticate a particular file, establish visual similarity or guarantee collision resistance. The public signals can help identify candidate images. The protocol is unaudited. Read [the statement and assumptions](docs/PROTOCOL.md) before integrating it.

## Compare a reference with a proof

Install the release archive with `npm install ./veps-phash-0.1.0.tgz`. The ESM package ships typed declarations, three independently loaded WASM modules and one compressed model. In Node.js 24 and in a browser Worker, reuse the hasher and verifier across requests.

```js
import { createHasher, hamming, verifier } from 'veps-phash';

const hash = await createHasher();
const reference = hash(referenceCHW);
const verify = await verifier(trustedKey);

// Each call verifies one proof. An invalid proof throws before comparison.
const distance = verify.distance(proof, publicSignals, reference);

// For two local images no verification key is needed.
const localDistance = hamming(reference, hash(otherCHW));
```

All inputs are `Uint8Array`. A CHW image is 128×128 RGB8 in three consecutive channel planes. For canvas data use `rgbaToCHW(imageData.data)` after orienting and resizing to 128×128. It drops alpha. The choice of decoder, alpha compositing and resizing belongs to the application. Matching requires consistent preprocessing.

| Operation | Result |
|---|---|
| `hash(rgbCHW)` | 64 fresh bytes from one exact forward pass |
| `hamming(a, b)` | Number of differing bits, 0 through 512 |
| `verify(proof, signals, expected)` | Boolean for the exact expected code |
| `verify.verifiedHash(proof, signals)` | Verified code or `null` on rejection |
| `verify.distance(proof, signals, reference)` | Bit distance, throws on rejection |

For many references call `verifiedHash` once, reject `null`, then compare with cached codes using `hamming`. Choose a threshold using independent validation data for this model and your workload. The comparison runs locally outside the proof. A successful proof only establishes consistency with some private image. Obtain the 720-byte verification key independently for the intended setup. The package supplies no trusted key.

The [forward path](forward.go) validates the weights at initialization, packs four filters together and sizes integer digits from each layer's maximum absolute row sum. It reconstructs the exact field result and returns only the sign bits. This skips generating witness wires, lookup tables and the WTNS. The native equivalent is `build/hash assets/model.bin reference.chw candidate.chw`. Its columns are hex code, distance from the first input and filename.

## Verify the bundled examples

Run from the repository root with Go 1.26.8 and Make. The two examples use [procedural test images](testdata/README.md). No training data, Python, downloaded proving key or R1CS file is required.

```sh
make all test
build/verify testdata/vk.bin testdata/0 testdata/0/hash.bin
build/verify testdata/vk.bin testdata/1 testdata/1/hash.bin
```

Each invocation should print `verified`. Substituting the other image's hash must fail. The tests also evaluate all 235,881 base constraints against a witness and reject modified proof bytes and public signals.

## Generate a proof

```sh
make prove
build/verify build/demo/vk.bin build/demo/0 testdata/0/hash.bin
```

This runs one **local test setup** and proves both inputs. Use `make prove OUT=build/another` for a new run. The prover requires a fresh directory, keeps the proving key in memory and writes a verification key and numbered result directories. For your own inputs:

```sh
build/prove assets/model.bin build/my-run image.chw
build/witness assets/model.bin image.chw build/private-witness
```

An input is exactly 49,152 bytes, first all red samples, then green, then blue, with rows in raster order and no header. The witness command produces hash.bin and a deterministic **private** hash.wtns for debugging. The prover computes a fresh commitment-dependent witness. Keep the WTNS local. A relying party must obtain the verification key and expected code independently of an untrusted prover.

| Bundled profile | Value |
|---|---:|
| Trainable parameters before quantization | 10,564,288 |
| R1CS rows including gnark adapter | 235,883 |
| Compressed proof | 196 bytes |
| Serialized public signals | 228 bytes |
| Test verification key | 720 bytes |

One CPU run on a Ryzen 5 2600 took 6.51 s to construct the circuit and 21.15 s for setup. The two Groth16 proving calls took 2.00 s and 2.13 s. Those calls exclude input processing, network evaluation, phase-one commitment preparation, setup and file I/O. Allow several GiB of RAM for native proving. These are local observations, not throughput guarantees.

## Reproduce training

The [training guide](docs/TRAINING.md) separates the history of the included model from a runnable public experiment. The historical corpus and earlier teacher checkpoint are unavailable for redistribution. The public experiment trains a new teacher, ranks and retains 512 outputs, tunes them, exports bounded integer weights and proves a sample using a fresh setup. It requires no private data.

```sh
python3.13 -m venv .venv
. .venv/bin/activate
python -m pip install -r training/requirements.txt
make training-test train
make trained-demo
```

For a directory of your own images, use the [dataset instructions](docs/TRAINING.md#own-data) in a fresh run directory.

```sh
./veps prepare ./images
./veps train --from-scratch
./veps export --backend gnark
```

To adapt the included model, use `./veps train --finetune --out build/tuned` followed by `./veps export --backend gnark --run build/tuned`. This updates the final 512-output projection only.

To audit the shipped model without training, run `python -m training.export assets/model.bin` with NumPy installed. Compare the output to [bounds.json](assets/bounds.json). The training tests also check the shipped codes with an independent Python integer implementation.

## Browser and releases

Extract `veps-web.tar.gz` into an empty directory and serve it over HTTP. For a build from source use Go 1.26.8, TinyGo 0.45.0, Make, gzip and Node.js 24.

```sh
make browser-test
python3 -m http.server 8080 --bind 127.0.0.1
```

Open [the local demo](http://127.0.0.1:8080/web/) to run the vectors in a Web Worker. The module at [web/veps.mjs](web/veps.mjs) can be imported directly from that server. Preserve the relative layout of `web/` and `build/`. With a bundler, copy the required WASM files and weights from `node_modules/veps-phash/build/` to a static directory. Pass its absolute URL with a trailing slash to `createHasher(base)`, `verifier(key, base)` or `witnessGenerator(base)`. Serve `model.bin.gz` as a gzip file without HTTP content decoding.

| Operation | Runtime assets beyond the JS loader |
|---|---|
| Hamming distance only | None |
| Forward | hash.wasm (~290 kB) and model.bin.gz (12.43 MB) |
| Proof verification | verify.wasm (~2 MB) |
| Private audit witness | witness.wasm (~345 kB) and model.bin.gz |

Verification downloads no weights or R1CS. `const generate = await witnessGenerator()` gives a synchronous `generate(rgbCHW)` function that returns private WTNS data. Proof generation is native only. The build [renames one private serializer](tools/build-verify.sh) in a temporary copy of gnark to work around a TinyGo method-name conflict.

On a Ryzen 5 2600 in a local headless Chrome Worker, the first forward took 284 ms and three subsequent calls took 186–194 ms. Verification with distance took 57 and 24 ms on two fixtures. These timings exclude module loading, weight preparation and image decoding. Run `node web/test.mjs hash` for local forward timings.

`make package` installs the tarball into an empty consumer directory offline and tests the public API. `make release` on Linux amd64 adds the native and web archives and SHA-256 checksums in `build/release/`. GitHub Actions tests commits and pull requests. A matching version tag such as `v0.1.0` creates a GitHub Release after all jobs pass. The separate manual npm workflow takes a release tag, checks the package checksum, name and version and publishes the same tarball. Configure the `npm` environment with a scoped `NPM_TOKEN` before using it.

## Review map

| Question | Entry point |
|---|---|
| How were the outputs selected? | [Training and provenance](docs/TRAINING.md), [ranking](training/selection.py) |
| What does the verifier accept? | [Protocol](docs/PROTOCOL.md), [verifier](verify/verify.go), [transcript](transcript.go) |
| Which arithmetic becomes a constraint? | [Network](network.go), [lookup and packing](trace.go), [gnark adapter](cmd/prove/circuit.go) |
| Do implementations agree? | [Integer oracle](training/reference.py), [row tests](trace_test.go), [browser tests](web/test.mjs) |

## License

[MIT](LICENSE), copyright 2026 VePS contributors. This repository includes the model parameters and procedural test fixtures. External dependencies retain their respective licenses. The original training corpus is not distributed.

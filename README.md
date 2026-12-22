# VePS · Verifiable perceptual hashing

VePS is a research prototype for proving that a fixed neural network produced a 512-bit perceptual code from a private 128×128 RGB image. It combines a polynomial CNN, exact integer inference and a Groth16 proof over BN254. The same Go implementation drives native witness generation and a TinyGo WebAssembly build.

**The claim is about computation.** Given a trusted key and an expected code, the verifier checks a proof for a private pixel array consistent with that code and a public evaluation of the pixels. It does not authenticate a particular file, establish visual similarity or guarantee collision resistance. The public signals can help identify candidate images. The protocol is unaudited. Read [the statement and assumptions](docs/PROTOCOL.md) before integrating it.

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

To audit the shipped model without training, run `python -m training.export assets/model.bin` with NumPy installed. Compare the output to [bounds.json](assets/bounds.json). The training tests also check the shipped codes with an independent Python integer implementation.

## Browser

With TinyGo 0.45.0, Go 1.26.8, gzip and Node.js 24:

```sh
make browser-test
python3 -m http.server 8080 --bind 127.0.0.1
```

Open [the local demo](http://127.0.0.1:8080/web/) to run the same vectors in a Web Worker. The [browser API](web/veps.mjs) loads the verifier and generator independently. Verification requires no model or R1CS. Witness generation streams 12.43 MB of compressed weights into WASM. Serve model.bin.gz as a gzip file without HTTP content decoding. Proof generation is native only.

```js
import { verifier, witnessGenerator } from './web/veps.mjs';

const check = await verifier(trustedKey);
const valid = check(proof, publicSignals, expectedHash);

const generate = await witnessGenerator();
const privateWTNS = generate(rgbCHW);
```

All buffers are Uint8Array instances. The build [renames one private serializer](tools/build-verify.sh) in a temporary copy of gnark to work around a TinyGo method-name conflict. The module cache and verification logic remain unchanged.

## Review map

| Question | Entry point |
|---|---|
| How were the outputs selected? | [Training and provenance](docs/TRAINING.md), [ranking](training/selection.py) |
| What does the verifier accept? | [Protocol](docs/PROTOCOL.md), [verifier](verify/verify.go), [transcript](transcript.go) |
| Which arithmetic becomes a constraint? | [Network](network.go), [lookup and packing](trace.go), [gnark adapter](cmd/prove/circuit.go) |
| Do implementations agree? | [Integer oracle](training/reference.py), [row tests](trace_test.go), [browser tests](web/test.mjs) |

## License

[MIT](LICENSE), copyright 2026 VePS contributors. This repository includes the model parameters and procedural test fixtures. External dependencies retain their respective licenses. The original training corpus is not distributed.

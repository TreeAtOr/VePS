![Header](docs/images/Header.png)
---
# VePS - Verifiable portable Perceptual hashing System
VePS combines a lightweight Convolutional Neural Network (CNN) with Groth16 zkML circuits to compute perceptual hashes (pHash) over private images. It allows a prover to mathematically guarantee that a hash matches an image—and remains robust against resizing, cropping, or JPEG compression—without ever revealing the raw pixels.

The long-term goal of this project is to build a privacy-preserving, trust-minimized perceptual hashing layer for the open web - enabling cryptographically proven statements to stay bound to an image even as it survives compression, resizing, and re-uploads across the rough environment of the internet.

> This project is currently an early stage research prototype with **no stable API, external audit and trustworthy key setup**, focused mainly on architecture and proof-of-concept.

Some parts of the project are formally verified using Lean (you can read about proven theorems, assumptions and limitations [here](docs/FORMAL.md)).

Current dataset is heavily oriented on explicit content detection and moderation and needs to be enlarged to better represent internet traffic ([here](docs/TRAINING.md) you can find the training pipeline and guide on fine-tuning VePS for your own data).


![Augmentation resistance demonstration](docs/images/Augmentations.png)
## Quick start 
Build repository by running following comands with TinyGo 0.45.0, Go 1.26.8, Make and gzip installed.
```sh
make all
build/hash assets/model.bin testdata/0/input.chw testdata/1/input.chw
build/verify testdata/vk.bin testdata/1 testdata/1/hash.bin
```

Use this snippet to verify build is valid as `compare.mjs` next to `testdata/`  and run `node compare.mjs`.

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

### Browser deployment

To try the browser demo, serve the extracted web archive or a checkout after `make browser-test`.

```sh
python3 -m http.server 8080 --bind 127.0.0.1
```
It runs in a Web Worker and checks both codes, their distance, proof rejection and witness digests. The [JavaScript module](web/veps.mjs) loads each component on demand.

Verification alone requires neither model weights nor a constraint file. To serve ES modules directly, keep the relative layout of `web/` and `build/`.

**For more detailed guide please follow [Full Description](FULL_DESCRIPTION.md)**
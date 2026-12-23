# What a VePS proof checks

[Formal guarantees and assumptions](FORMAL.md) · [Что доказывает Lean](FORMAL.ru.md)

## Statement and trust boundary

A verifier starts with a **trusted verification key for one model and circuit**, and an expected 64-byte code H. The intended statement is knowledge of a vector x of 49,152 bytes for which the specified quantized network returns H and the public polynomial evaluation Y is consistent with x. The prover supplies a Groth16 proof with one commitment and seven public field elements. The verifier also checks the Fiat–Shamir transcript.

| Public signals in order | Meaning |
|---|---|
| Y | One evaluation of the packed input polynomial |
| H₀, H₁, H₂, H₃ | Four unsigned 128-bit words, each most significant bit first |
| r, β | Evaluation point and byte lookup challenge |

The [verifier](../verify/verify.go) exposes two operations. `VerifiedCode` parses the fixed profile, recomputes r and β from the proof commitment, and invokes [gnark's Groth16 verifier](https://github.com/Consensys-Incorporated/gnark/blob/master/backend/groth16/bn254/verify.go). It releases the 64 bytes of H only after verification. `Check` additionally requires H to equal a caller-supplied code. The dependency version is pinned in [go.mod](../go.mod). Checking only the pairings would leave the external transcript unchecked.

The relation begins at planar RGB8 pixels, with channels R, G, B and row-major order inside a channel. It makes no statement about a JPEG, an uploaded file, EXIF, resizing, provenance, image meaning, a matching threshold, or robustness to edits. There can be many preimages of H. A verifier that wants to bind a particular external image needs a separate authenticated relation to that image. Accepting the sender's key or letting the sender choose the expected digest changes the statement.

**Privacy boundary.** H, Y, r, β and the commitment are visible. A party can test candidate images by evaluating the polynomial at r. Do not promise anonymity, resistance to dictionary searches, or secrecy of low-entropy inputs. A WTNS contains the entire image. Keep it private. The included keys were generated locally without a production ceremony. The composition of this adapter, commitment and transcript has no independent audit or end-to-end security proof here.

### Local distance policy

A relying party may compute H_ref from a known reference image once, verify a proof for H and evaluate popcount(H XOR H_ref) locally. This accepts a different statement from exact equality if the chosen distance threshold is positive. H is public. Neither the comparison nor the threshold is part of the proof. A successful comparison cannot authenticate the file that the sender presents next to the proof.

## Exact inference

The scalar field is BN254 Fr, with modulus

```text
21888242871839275222246405745257275088548364400416034343698204186575808495617
```

[network.go](../network.go) uses the same layer schedule to compute witnesses and emit constraints. Initially a byte p represents (2p−255)/255. For a layer with input denominator D and weight exponent e, write

```text
S = D · 2ᵉ
q = round_even(w · 2ᵉ)
B = round_even(b · S)
z = Σ qᵢ xᵢ + B
```

Here xᵢ are integer numerators. Each hidden layer outputs z(z+S) with denominator S², representing u²+u for u=z/S. The head uses the sign of z. There is no inference-time division or intermediate rounding. Round-to-nearest-even is done once at export. The first convolution has no padding, so the emitter uses 2q and B−255Σq directly on bytes. Padding in layer two contributes zero.

| Layer | Filters, kernel, stride, padding | Output | e | Max pre/post bit lengths |
|---|---|---|---:|---:|
| Conv1 | 64, 4×4, 4, 0 | 64×32×32 | 8 | 19 / 38 |
| Conv2 | 128, 3×3, 2, 1 | 128×16×16 | 9 | 51 / 102 |
| Conv3 | 1,024, 4×4, 4, 0 | 1,024×4×4 | 9 | 118 / 235 |
| Dense | 512 rows, CHW flatten | 512 | 13 | 252 / 252 |

The last column comes from [the bundled model's bounds](../assets/bounds.json). For each output channel, propagate |B| + Σ |qᵢ| boundᵢ and, for hidden layers, A(A+S) for a preactivation bound A. Start at 255. The [exporter](../training/export.py) checks strict bounds below 2²⁵² using arbitrary precision integers. This supports a unique signed interpretation **provided the input byte checks hold**. It is an offline argument for fixed weights, not a row proving a bound for arbitrary parameters. Recompute it for each new model.

Each final z+2²⁵² uses 31 little-endian bytes and five Boolean high bits. A single linear equality reconstructs the value. Since 2²⁵³ is below the modulus, the encoding is injective within that range. The highest bit is one iff z ≥ 0. Output row zero supplies the most significant bit of H.

The weight file starts with ASCII VEPSBN01 and bytes 8, 9, 9, 13. Each layer stores contiguous output-major weights (signed int8 for Conv1, signed little-endian int16 otherwise), followed by one canonical 32-byte little-endian Fr bias per output. The SHA-256 of the entire file is pinned when compiling the binary. The digest check alone does not establish that a VK was generated from those bytes.

## Lookup and transcript

The emitter fixes a phase-one list of 49,152 input bytes, 512 × 31 logit bytes, and 256 histogram entries. [The gnark adapter](../cmd/prove/circuit.go) adds a fresh private mask. The prover commits to these 65,281 values **before** deriving r and β. It checks that the backend returned the same commitment C that it precomputed. The mask and gnark's internal commitment hash each participate in a square constraint. Neither square derives the external challenges. That check belongs to the verifier.

For each query xᵢ and table entry j in 0…255 with multiplicity mⱼ, [trace.go](../trace.go) emits

```text
(β − xᵢ) uᵢ = 1             (β − j) vⱼ = mⱼ
Σ uᵢ = Σ vⱼ                 Σ mⱼ = 65,024
```

This is the logarithmic derivative identity from [Haböck's lookup argument](https://eprint.iacr.org/2022/1530). For fixed queries outside the table, the rational difference has a pole with nonzero multiplicity since the query count is below the characteristic. Clearing denominators gives a nonzero polynomial of degree at most 65,279. For one uniform β outside the table the corresponding fixed-instance bound is 65,279/(p−256). This calculation does not account for adaptive transcript searches or prove security of the full construction. It requires the commitments to bind the actual lookup wires and the multiplicities before β. Checking the sums with freely chosen multiplicities would be insufficient.

[Lean proves the count](../formal/VePS/Bound.lean) directly for the rational identity, including repeated queries. [`wrong_acceptance_count`](../formal/VePS.lean) applies it to accepted statements under the extraction premise, holding the committed vector fixed.

The binding below is SHA-256 of gnark's uncompressed C.Marshal(). Strings are ASCII, concatenated with no separators. LE32 is an unsigned four-byte counter. FrLE encodes 32 bytes. H is the concatenation of four 16-byte big-endian words.

```text
seed = SHA256("pHash" || H || "no_cert")
ctx  = SHA256("VePS/LogUp/phase/v1" || 0x01 || 0x00 || zero[32] || binding)
D    = "VePS/BN254/v2/RGB8-CHW/31LE/brightness1/edge-mild95"
r    = sample(D || SHA256(model.bin) || ctx || seed || LE32(0))
β    = sample("VePS/LogUp/beta/v1" || FrLE(r))
```

[transcript.go](../transcript.go) appends LE32(counter) starting at zero, hashes with SHA-256, interprets the digest little-endian and retries until 1 < r < p−1 or 256 ≤ β < p, respectively. The legacy domain string is fixed for vector compatibility. Its suffix confers no brightness or edge guarantee. The CLI witness command instead binds an opening digest for deterministic cross-implementation tests. Those WTNS files are not proof messages.

For Y, pack x into 1,586 little-endian chunks of at most 31 bytes. Chunk zero is the constant coefficient. Evaluate by Horner's rule. A single evaluation is not a binding commitment.

## Constraint accounting

| Rows | Count |
|---|---:|
| Pack RGB and evaluate Y | 1,586 + 1,585 |
| Conv1 with activation in the same row | 65,536 |
| Conv2 and Conv3 with separate affine rows | 65,536 + 32,768 |
| Dense, Boolean high bits and reconstruction | 512 × 7 |
| Pack H | 4 |
| Queries, histogram and sums | 65,024 + 256 + 2 |
| **Base relation** | **235,881** |
| **With two backend rows** | **235,883** |

Conv1 duplicates a short affine expression in both factors. Later layers materialize it once to reduce coefficient storage. [The row test](../trace_test.go) evaluates every base row directly against the witness. The proof demo additionally exercises the two backend rows and the [commitment mechanism](https://eprint.iacr.org/2022/1072) used by gnark. See also [Groth's pairing-based argument](https://eprint.iacr.org/2016/260). These references describe building blocks. The custom composition and its assumptions are part of the review scope.

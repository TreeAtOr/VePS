# Which VePS claims does Lean check?

[Объяснение на русском](FORMAL.ru.md) · [Protocol](PROTOCOL.md) · [Theorem statements](../formal/VePS/Statement.lean)

## The conclusion

For the audited matrix, take **any assignment of field elements satisfying all its equations**. Read the public inputs in order and use a lookup challenge outside the byte table. Under the field hypothesis below, [`circuit_sound`](../formal/VePS/Statement.lean) gives two possibilities.

1. The input wires are 49,152 bytes. Running the specified integer network on those bytes produces **all 512 public bits**. Packing the very same bytes into little-endian groups of up to 31 and evaluating the resulting polynomial at `r` gives the public `Y` modulo the scalar field.
2. The byte lookup accepted an out-of-range value at an exceptional challenge `β`.

The proof works for arbitrary satisfying assignments, including ones produced independently of the Go witness generator. It does not assume the pixels are bytes or the hash is correct.

For any **one fixed vector committed before the challenge**, [`exceptional_count`](../formal/VePS/Bound.lean) bounds the second case by **65,279 distinct field values** of `β`. There is a separate step from an actual verifier returning success to an assignment satisfying the equations. That step requires cryptographic assumptions.

## How to read the premises

| Premise | Why it is present | What is checked here |
|---|---|---|
| `audit a m b = true` | The theorem must refer to the matrix actually used and a concrete model with safe numerical bounds. | A compiled Lean program compares every imported row against the specification and validates the bound certificate. The kernel proves what a successful comparison implies for any decoded inputs. |
| `Inverses inv` | Cancellation and the Boolean equations require field arithmetic. | The modulus is a fixed integer in [Rows](../formal/VePS/Rows.lean) and is compared to the exported gnark modulus. The hypothesis says every nonzero residue has a multiplicative inverse. It follows from primality of the BN254 scalar modulus. This project does not reprove primality. |
| `Satisfies`, `Binds`, `Opens` | The constant wire must equal one, all equations must hold, and the public inputs and committed vector must come from those same wires. | The circuit theorem takes these as premises and derives the image relation. Wire values use canonical integer representatives. The commitment includes the mask. |
| `Accepted e` | The external verifier must accept the proof, check both recomputed challenges and require `β ≥ 256`. | This is an abstract predicate. [Go](../verify/verify.go) handles parsing, [transcript hashing](../transcript.go), point operations and the gnark call. Lean takes the recomputed values and backend decision as inputs. |
| `Extracts a e` | An accepted backend proof must yield a satisfying assignment with those public and committed values. | This is the main cryptographic assumption, conditional on correct key provenance, setup, Groth16 knowledge soundness and commitment binding to these wires. The predicate assumes existence for the event. It does not implement a knowledge extractor or prove its security. |
| `¬ Exceptional inv e.phase e.expectedBeta` | The lookup check is probabilistic. | The count above is proved. A single uniform challenge outside the table, independent of fixed data, gives the counting ratio `65279 / (P − 256)`. No distribution or adaptive Fiat–Shamir security theorem is assumed by the count itself. |
| Correct decoding of the four words | Hamming distance is computed outside the proof. | Lean proves that a binary decoding of the four 128-bit words is unique, that the distance is at most 512, and that zero means bitwise equality. Correct execution of the Go and JavaScript decoders and popcount remains an implementation obligation. |

With these premises [`verified_claim`](../formal/VePS/Statement.lean) concludes that **there exists** an image satisfying both public equations. Knowledge of a witness is a backend assumption. Uniqueness, the origin of a supplied JPEG, the sender’s identity and the time of generation are absent from the conclusion.

[`wrong_acceptance_count`](../formal/VePS.lean) removes the nonexceptional-challenge premise and bounds the number of different challenge values admitting false statements with the **same phase** and successful extraction. Changing the phase changes the set being counted. The ratio for one fixed phase is not a security estimate for the whole protocol.

## What connects the proof to gnark?

Run from the repository root with Go 1.26.8, Make and Lean 4.36.0 available through elan. The Lean project uses the standard library only. Allow about 520 MiB for the extracted data in `build/`.

```sh
make formal
```

1. [The test-only exporter](../cmd/prove/extract_test.go) calls the production `compileCircuit`. It reads the resulting gnark object through `GetR1CIterator`, including both adapter rows. It exports field coefficients in canonical form and the ordered private commitment indices from gnark.
2. [The Lean executable](../formal/Main.lean) independently reads `assets/model.bin`, reconstructs CHW convolution indices, padding, signed weights and biases, and computes candidate per-neuron bounds. The checker validates all input indices and bounds. It compares all three linear expressions of every row, including each wire ID and coefficient. Only zero coefficients and field representatives are normalized.
3. [`Spec.transfer`](../formal/VePS/Rows.lean) proves that a successful comparison transfers satisfaction from the imported rows to the specified gates. [`checked_profile`](../formal/VePS.lean) covers the exact counts, the commitment output index and all 65,281 committed indices in order. Public wire 0 is the constant, 1 is `Y`, 2–5 are the four hash words, 6 is `r` and 7 is `β`.
4. The exporter verifies the first bundled proof and recomputes all seven public values from its test input and challenges. Lean checks a concrete assignment against all 235,883 rows. For the two auxiliary square equations it fills the four adapter wires with zeros. This demonstrates satisfiability of the arithmetic relation. It does not recover the original proof mask or demonstrate a commitment opening for that proof. [`replay_correct`](../formal/VePS/Replay.lean) uses a direct byte check for this public example.
5. Negative controls check that the corresponding predicates reject a rerouted hash output, an altered commitment index, a changed hash word and a changed `Y`.

**Trust boundary.** The kernel checks the general theorems. The comparison of the roughly 510 MiB matrix is a native execution of the proved predicate. Its result depends on faithful extraction, binary decoding, compilation and execution. There is no kernel proof about a literal embedded 510 MiB file. A successful comparison also cannot authenticate a pre-existing verification key. Establish which setup generated that key independently.

## Claim index

| Question | Lean result |
|---|---|
| Why is the first convolution’s folded normalization correct? | [`affineTerms`, `dense_agrees`](../formal/VePS/Inference.lean) |
| Could modular reduction change the final sign? | [`logits_bounded`](../formal/VePS/Network.lean) gives `abs(z) < 2^252`. [`signed_bit`, `top_correct`](../formal/VePS/Signs.lean) prove the sign rule, including zero. |
| Are the public words and polynomial tied to the same input? | [`outputs`, `y_correct`](../formal/VePS/Outputs.lean), then [`circuit_sound`](../formal/VePS/Statement.lean) |
| Why does the lookup count hold even with repeated queries? | [`lookup_identity`](../formal/VePS/Lookup.lean) derives the equality from the rows. [`split_value`](../formal/VePS/Bound.lean) collects equal queries and [`root_count`](../formal/VePS/Roots.lean) bounds the roots by elimination. |
| What follows from comparing one proof to a reference, or two proofs? | [`verified_distance`, `distance_zero`](../formal/VePS/Statement.lean), [`verified_pair`, `exact_match`](../formal/VePS.lean) |

## Logical axioms and reproducibility

`make lean-proof` builds the theorems and prints the transitive axiom dependencies of the public claims. [Axioms.lean](../formal/Axioms.lean) checks every declaration in the VePS namespace against an allowlist of three standard Lean foundations, propositional extensionality (`propext`), classical choice (`Classical.choice`) and quotient soundness (`Quot.sound`). A proof using `sorryAx`, an additional user axiom or a native decision oracle fails this check. The premises in the table are explicit arguments or trust boundaries, separate from those logical axioms.

`make lean-recheck` replays the library and its imports in a fresh Lean kernel environment. This uses the same kernel implementation.

Training accuracy, image similarity, robustness to edits, collision resistance, end-to-end privacy, implementation timing and memory consumption are outside these theorems. The [training guide](TRAINING.md) and [protocol](PROTOCOL.md) describe their scope.

# Public test vectors

The inputs are procedural patterns. For channel c in 0…2 and (x, y) in 0…127, write the following bytes at c·16384 + y·128 + x, using integer division.

```text
0/input.chw = (x·(2+c) + y + (x//23 + y//37)·53) mod 256
1/input.chw = ((x//16 + y//16 + c) mod 2)·255
```

Each directory contains the expected 64-byte hash, a gnark proof and its public field vector. Both proofs use the same local setup. The VK SHA-256 is `c0e76368fd212643c804d5ac292525b18f88158872e02290edc100d6c89b9211`. This is a fixture, not a production trust root.

The WTNS checksums in trace_test.go and web/test.mjs came from an independent Rust implementation using the fixed opening transcript. No Rust runtime is needed. The Python integer oracle recomputes both codes. To regenerate proofs use `make prove`. The masks, proving randomness and keys change on every local setup. Compare hash.bin and verify each proof with its matching VK instead of comparing proof bytes.

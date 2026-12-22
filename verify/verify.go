// Package verify checks the complete no_cert statement, including Fiat-Shamir.
package verify

import (
	"bytes"
	"crypto/sha256"
	"errors"

	"github.com/consensys/gnark-crypto/ecc/bn254/fr"
	g "github.com/consensys/gnark/backend/groth16/bn254"
	"veps"
)

// Check requires a trusted verification key and the expected 64-byte pHash.
// Accept only the fixed compressed v9 layout, before any variable-length reads.
func Check(key, proof, signals, expected []byte) error {
	bad := errors.New("invalid VePS proof or statement")
	if len(key) != 720 || len(proof) != 196 || len(signals) != 228 || len(expected) != 64 ||
		!bytes.Equal(proof[128:132], []byte{0, 0, 0, 1}) || !bytes.Equal(signals[:4], []byte{0, 0, 0, 7}) {
		return bad
	}
	// Do not let an uncompressed point shift the variable-length commitment prefix.
	for _, offset := range []int{0, 32, 96, 132, 164} {
		if proof[offset]&0xc0 == 0 {
			return bad
		}
	}
	var vk g.VerifyingKey
	var p g.Proof
	var pub fr.Vector
	if n, e := vk.ReadFrom(bytes.NewReader(key)); e != nil || n != 720 {
		return bad
	}
	if n, e := p.ReadFrom(bytes.NewReader(proof)); e != nil || n != 196 || len(p.Commitments) != 1 {
		return bad
	}
	if n, e := pub.ReadFrom(bytes.NewReader(signals)); e != nil || n != 228 {
		return bad
	}
	code, e := veps.Code(pub[1:5])
	if e != nil || !bytes.Equal(code[:], expected) {
		return bad
	}
	r, b := veps.Challenges(code, sha256.Sum256(p.Commitments[0].Marshal()))
	if pub[5] != r || pub[6] != b {
		return bad
	}
	return g.Verify(&p, &vk, pub)
}

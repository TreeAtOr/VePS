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
func Check(key, proof, signals, expected []byte) error {
	if len(expected) != 64 {
		return errors.New("expected a 64-byte pHash")
	}
	code, err := VerifiedCode(key, proof, signals)
	if err != nil {
		return err
	}
	if !bytes.Equal(code[:], expected) {
		return errors.New("unexpected pHash")
	}
	return nil
}

// VerifiedCode returns the public code only after checking the entire statement.
func VerifiedCode(key, proof, signals []byte) ([64]byte, error) {
	// Check the fixed compressed layout before any variable-length reads.
	bad := errors.New("invalid VePS proof or statement")
	if len(key) != 720 || len(proof) != 196 || len(signals) != 228 ||
		!bytes.Equal(proof[128:132], []byte{0, 0, 0, 1}) || !bytes.Equal(signals[:4], []byte{0, 0, 0, 7}) {
		return [64]byte{}, bad
	}
	// Do not let an uncompressed point shift the variable-length commitment prefix.
	for _, offset := range []int{0, 32, 96, 132, 164} {
		if proof[offset]&0xc0 == 0 {
			return [64]byte{}, bad
		}
	}
	var vk g.VerifyingKey
	var p g.Proof
	var pub fr.Vector
	if n, e := vk.ReadFrom(bytes.NewReader(key)); e != nil || n != 720 {
		return [64]byte{}, bad
	}
	if n, e := p.ReadFrom(bytes.NewReader(proof)); e != nil || n != 196 || len(p.Commitments) != 1 {
		return [64]byte{}, bad
	}
	if n, e := pub.ReadFrom(bytes.NewReader(signals)); e != nil || n != 228 {
		return [64]byte{}, bad
	}
	code, e := veps.Code(pub[1:5])
	if e != nil {
		return [64]byte{}, bad
	}
	r, b := veps.Challenges(code, sha256.Sum256(p.Commitments[0].Marshal()))
	if pub[5] != r || pub[6] != b {
		return [64]byte{}, bad
	}
	if err := g.Verify(&p, &vk, pub); err != nil {
		return [64]byte{}, err
	}
	return code, nil
}

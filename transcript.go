// Package veps implements the fixed 512-bit VePS v8 light profile.
package veps

import (
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"errors"

	"github.com/consensys/gnark-crypto/ecc/bn254/fr"
)

type F = fr.Element

var le = binary.LittleEndian

func little(x F) (b [32]byte) { fr.LittleEndian.PutElement(&b, x); return }

func digest(parts ...[]byte) (out [32]byte) {
	h := sha256.New()
	for _, x := range parts {
		h.Write(x)
	}
	h.Sum(out[:0])
	return
}

func sample(msg []byte, min uint64) F {
	for i := uint32(0); ; i++ {
		b := digest(msg, le.AppendUint32(nil, i))
		x, e := fr.LittleEndian.Element(&b)
		var neg F
		neg.Neg(&x)
		if e == nil && (!x.IsUint64() || x.Uint64() >= min) && !(min == 2 && neg.IsOne()) {
			return x
		}
	}
}

func Code(words []F) (out [64]byte, err error) {
	if len(words) != 4 {
		return out, errors.New("expected four pHash words")
	}
	for i, x := range words {
		b := x.Bytes()
		for _, v := range b[:16] {
			if v != 0 {
				return out, errors.New("pHash word exceeds 128 bits")
			}
		}
		copy(out[i*16:], b[16:])
	}
	return
}

// Challenges binds the hash-only profile, the model and the commitment.
// The outer 32-byte prior and the RLC round index are both fixed to zero.
func Challenges(code [64]byte, binding [32]byte) (F, F) {
	seed := digest([]byte("pHash"), code[:], []byte("no_cert"))
	ctx := digest([]byte("VePS/LogUp/phase/v1"), []byte{1, 0}, make([]byte, 32), binding[:])
	msg := append([]byte("VePS/BN254/v2/RGB8-CHW/31LE/brightness1/edge-mild95"), modelID[:]...)
	msg = append(append(append(msg, ctx[:]...), seed[:]...), 0, 0, 0, 0)
	r := sample(msg, 2)
	b := little(r)
	return r, sample(append([]byte("VePS/LogUp/beta/v1"), b[:]...), 256)
}

// A new training run uses a separate build with a different pinned digest
// and requires a fresh setup. Never take the digest from an untrusted proof.
var modelSHA256 = "efd8339698b35eb092ab17d327e363f2dd336dc465c222fad1b23840f7b9fb29"

var modelID = func() [32]byte {
	b, err := hex.DecodeString(modelSHA256)
	if err != nil || len(b) != 32 {
		panic("invalid pinned model digest")
	}
	return [32]byte(b)
}()

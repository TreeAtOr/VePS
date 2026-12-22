package main

import (
	"fmt"

	"github.com/consensys/gnark-crypto/ecc/bn254/fr"
	c "github.com/consensys/gnark/constraint"
	cs "github.com/consensys/gnark/constraint/bn254"
	"github.com/consensys/gnark/constraint/solver"
	fcs "github.com/consensys/gnark/frontend/cs"
	"veps"
)

type LC = c.LinearExpression

const n = veps.HashWires

// The first eight wires are ONE and the seven public signals. We supply
// the remaining trace as secret inputs, in exactly the order used by EmitHash.
func compileCircuit(model []byte, phase []int) *cs.R1CS {
	ids := append(append([]int(nil), phase...), n)
	s := cs.NewR1CS(235883)
	// The bundled model has 66,369,905 nonzero terms, two words per term plus row headers and hints.
	// Reserve the fixed profile once, avoiding concurrent copies during slice growth.
	s.CallData = make([]uint32, 0, 134_000_000)
	for i := 0; i < 8; i++ {
		s.AddPublicVariable(fmt.Sprint(i))
	}
	for i := 8; i < n+2; i++ {
		s.AddSecretVariable("")
	}
	gate := s.AddBlueprint(&c.BlueprintGenericR1C{})
	wire := func(i int) LC { return LC{s.MakeTerm(s.FromInterface(fr.One()), i)} }
	// Fresh private mask with a constrained square; never disclose either.
	s.AddR1C(c.R1C{L: wire(n), R: wire(n), O: wire(n + 1)}, gate)
	inputs := []LC{{s.MakeTerm(c.U64{}, 0)}}
	for _, i := range ids {
		inputs = append(inputs, wire(i))
	}
	hint := fcs.Bsb22CommitmentComputePlaceholder
	out, e := s.AddSolverHint(hint, solver.GetHintID(hint), inputs, 1)
	must(e)
	must(s.AddCommitment(c.Groth16Commitment{PrivateCommitted: ids, CommitmentIndex: out[0]}))
	// Use the native commitment challenge in the relation via
	// a constrained internal square. The verifier derives r and beta from the point.
	sq := s.AddInternalVariable()
	s.AddR1C(c.R1C{L: wire(out[0]), R: wire(out[0]), O: wire(sq)}, gate)

	// Convert directly into gnark's interned coefficient representation.
	lc := func(dst LC, terms veps.LC) LC {
		dst = dst[:0]
		if cap(dst) < len(terms) {
			dst = make(LC, 0, len(terms))
		}
		for _, v := range terms {
			if v.K.IsZero() {
				continue
			}
			var k c.U64
			copy(k[:], v.K[:])
			dst = append(dst, s.MakeTerm(k, v.ID))
		}
		return dst
	}
	// AddR1C copies the terms into CallData before returning.
	var row c.R1C
	must(veps.EmitHash(model, func(a, b, d veps.LC) {
		row.L = lc(row.L, a)
		row.R = lc(row.R, b)
		row.O = lc(row.O, d)
		s.AddR1C(row, gate)
	}))
	fmt.Printf("gnark rows=%d calldata=%d bytes\n", s.GetNbConstraints(), 4*len(s.CallData))
	if s.GetNbConstraints() != 235883 {
		panic("unexpected circuit layout")
	}
	return s
}

package main

import (
	"bufio"
	"bytes"
	"encoding/binary"
	"os"
	"slices"
	"strconv"
	"testing"

	"github.com/consensys/gnark-crypto/ecc/bn254/fr"
	"github.com/consensys/gnark/constraint"
	"veps"
	"veps/verify"
)

// TestExtract is the transport boundary for Lean. Read the actual compiled
// system through gnark's iterator, including the two adapter constraints.
// The production prover and its build have no dependency on this exporter.
func TestExtract(t *testing.T) {
	path := os.Getenv("VEPS_EXTRACT")
	if path == "" {
		t.Skip("run make formal to extract the circuit")
	}
	model, err := os.ReadFile("../../assets/model.bin")
	if err != nil {
		t.Fatal(err)
	}
	// Use only the public procedural fixture. No user witness is exported.
	fixture := func(file string) []byte {
		data, err := os.ReadFile("../../testdata/" + file)
		if err != nil {
			t.Fatal(err)
		}
		return data
	}
	pub := fixture("0/public.bin")
	code := fixture("0/hash.bin")
	if err := verify.Check(fixture("vk.bin"), fixture("0/proof.bin"), pub, code); err != nil {
		t.Fatal(err)
	}
	var signals fr.Vector
	if _, err := signals.ReadFrom(bytes.NewReader(pub)); err != nil {
		t.Fatal(err)
	}
	trace, err := veps.Prepare(model, fixture("0/input.chw"))
	if err != nil {
		t.Fatal(err)
	}
	if err := trace.Finish(signals[5], signals[6]); err != nil {
		t.Fatal(err)
	}
	for i, x := range signals {
		if x != trace.Values[i+1] {
			t.Fatalf("public value %d differs from proof", i)
		}
	}
	// The two adapter squares are checked at zero in the arithmetic replay.
	// No claim is made about recovering the proof's original private mask.
	sample := make([]byte, 32*(veps.HashWires+4))
	for i, x := range trace.Values {
		fr.LittleEndian.PutElement((*[32]byte)(sample[i*32:]), x)
	}
	if err := os.WriteFile(path+".sample", sample, 0600); err != nil {
		t.Fatal(err)
	}
	s := compileCircuit(model, trace.Phase)
	if s.Field().Cmp(fr.Modulus()) != 0 {
		t.Fatal("unexpected scalar field")
	}
	for i, name := range s.Public {
		if name != strconv.Itoa(i) {
			t.Fatal("public order", i, name)
		}
	}
	commitments := s.GetCommitments().(constraint.Groth16Commitments)
	if len(commitments) != 1 || commitments[0].NbPublicCommitted != 0 || len(commitments[0].PublicAndCommitmentCommitted) != 0 {
		t.Fatal("unexpected commitment policy")
	}
	c := commitments[0]
	f, err := os.Create(path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = f.Close() })
	b := bufio.NewWriterSize(f, 1<<20)
	word := func(n int) {
		if int(uint32(n)) != n {
			t.Fatal("not uint32", n)
		}
		buf := binary.LittleEndian.AppendUint32(b.AvailableBuffer(), uint32(n))
		if _, e := b.Write(buf); e != nil {
			t.Fatal(e)
		}
	}
	word(1)
	word(s.GetNbPublicVariables())
	word(s.GetNbSecretVariables())
	word(s.GetNbInternalVariables())
	word(s.GetNbConstraints())
	word(c.CommitmentIndex)
	word(len(c.PrivateCommitted))
	word(len(s.Coefficients))
	// Export the modulus from the concrete R1CS, not a local copy of the integer.
	modulus := s.Field().FillBytes(make([]byte, 32))
	slices.Reverse(modulus)
	if _, err := b.Write(modulus); err != nil {
		t.Fatal(err)
	}
	for _, id := range c.PrivateCommitted {
		word(id)
	}
	for _, k := range s.Coefficients {
		var coeff [32]byte
		fr.LittleEndian.PutElement(&coeff, k)
		if _, err := b.Write(coeff[:]); err != nil {
			t.Fatal(err)
		}
	}
	it := s.GetR1CIterator()
	n := 0
	for r := it.Next(); r != nil; r = it.Next() {
		for _, lc := range []constraint.LinearExpression{r.L, r.R, r.O} {
			word(len(lc))
			for _, term := range lc {
				word(term.WireID())
				word(term.CoeffID())
			}
		}
		n++
	}
	if n != s.GetNbConstraints() {
		t.Fatal("row count", n)
	}
	if err := b.Flush(); err != nil {
		t.Fatal(err)
	}
	t.Logf("%d constraints, %d private committed wires", n, len(c.PrivateCommitted))
}

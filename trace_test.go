package veps

import (
	"bytes"
	"crypto/sha256"
	"fmt"
	"os"
	"testing"
)

func read(t *testing.T, p string) []byte {
	t.Helper()
	b, e := os.ReadFile(p)
	if e != nil {
		t.Fatal(e)
	}
	return b
}

func check(t *testing.T, w *Trace, want string) {
	t.Helper()
	if got := fmt.Sprintf("%x", sha256.Sum256(w.WTNS())); got != want {
		t.Fatalf("WTNS digest %s, expected %s", got, want)
	}
}

func TestRustParity(t *testing.T) {
	m := read(t, "assets/model.bin")
	for i, want := range []string{"a3e8e23eed62ef32edbb64c83574a1e45148749efbf61dfd347fbb0a8e8c858a", "7784a25057844dd5816649fb33d46c891b735339843166fc4394ea730b11d268"} {
		dir := fmt.Sprintf("testdata/%d/", i)
		h, e := Prepare(m, read(t, dir+"input.chw"))
		if e != nil {
			t.Fatal(e)
		}
		code := h.Code()
		if !bytes.Equal(code[:], read(t, dir+"hash.bin")) {
			t.Fatal("pHash")
		}
		if e = h.FinishAudit(); e != nil {
			t.Fatal(e)
		}
		check(t, h, want)
	}
}

// Evaluate every emitted row independently of gnark's solver and setup.
// This catches wire ordering errors even if total budgets stay unchanged.
func TestRows(t *testing.T) {
	if testing.Short() {
		t.Skip("full matrix walk")
	}
	model := read(t, "assets/model.bin")
	trace, err := Prepare(model, read(t, "testdata/0/input.chw"))
	if err != nil {
		t.Fatal(err)
	}
	if err := trace.FinishAudit(); err != nil {
		t.Fatal(err)
	}
	if len(trace.Phase) != QueryCount+256 {
		t.Fatal("wrong number of committed wires")
	}
	rows := 0
	eval := func(terms LC) F {
		var sum F
		for _, term := range terms {
			sum = add(sum, mul(trace.Values[term.ID], term.K))
		}
		return sum
	}
	err = EmitHash(model, func(a, b, c LC) {
		if mul(eval(a), eval(b)) != eval(c) {
			t.Fatalf("unsatisfied row %d", rows)
		}
		rows++
	})
	if err != nil {
		t.Fatal(err)
	}
	if rows != 235881 {
		t.Fatalf("got %d rows", rows)
	}
}

func TestSignedLogit(t *testing.T) {
	for _, test := range []struct{ value, bit F }{
		{neg(pow(252)), num(0)}, {num(-1), num(0)}, {num(0), one}, {add(pow(252), num(-1)), one},
	} {
		tr := &Trace{Values: []F{one, test.value}}
		id := tr.sign(1)
		if tr.Values[id] != test.bit {
			t.Fatal("wrong sign")
		}
	}
}

func TestRejectInvalidInputs(t *testing.T) {
	model := read(t, "assets/model.bin")
	if _, err := Prepare(model, nil); err == nil {
		t.Fatal("accepted empty image")
	}
	model[len(model)-1] ^= 1
	if _, err := Prepare(model, make([]byte, Pixels)); err == nil {
		t.Fatal("accepted model substitution")
	}
}

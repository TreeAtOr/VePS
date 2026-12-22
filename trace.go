package veps

import (
	"crypto/sha256"
	"errors"

	"github.com/consensys/gnark-crypto/ecc/bn254/fr"
)

const (
	Pixels        = 3 * 128 * 128
	HashWires     = 300650
	PublicSignals = 7
	QueryCount    = Pixels + 512*31
)

type Term struct {
	ID int
	K  F
}
type LC []Term

// Emit consumes a row synchronously. The slices may be reused on return.
type Emit func(a, b, c LC)
type Trace struct {
	Values []F
	Phase  []int // byte queries followed by the 256 multiplicities

	packed []int
	emit   Emit
}

var one = fr.One()

func num(x int) (a F) { a.SetInt64(int64(x)); return }

func add(a, b F) F { return *a.Add(&a, &b) }

func mul(a, b F) F { return *a.Mul(&a, &b) }

func neg(a F) F { return *a.Neg(&a) }

func pow(i int) F {
	var b [32]byte
	b[i/8] = 1 << (i % 8)
	x, _ := fr.LittleEndian.Element(&b)
	return x
}

func wire(id int) LC { return LC{{id, one}} }

func (t *Trace) push(x F) int { i := len(t.Values); t.Values = append(t.Values, x); return i }

func (t *Trace) equal(id int, terms LC) {
	if t.emit != nil {
		t.emit(terms, wire(0), wire(id))
	}
}

func (t *Trace) linear(terms LC) int {
	var sum F
	for _, a := range terms {
		sum = add(sum, mul(t.Values[a.ID], a.K))
	}
	id := t.push(sum)
	t.equal(id, terms)
	return id
}

func (t *Trace) boolean(bit byte) int {
	id := t.push(num(int(bit)))
	if t.emit != nil {
		t.emit(wire(id), LC{{id, one}, {0, neg(one)}}, nil)
	}
	return id
}

func (t *Trace) query(x byte) int {
	id := t.push(num(int(x)))
	t.Phase = append(t.Phase, id)
	return id
}

func start(rgb []byte, emit Emit) *Trace {
	t := &Trace{Values: make([]F, PublicSignals+1, HashWires), emit: emit, Phase: make([]int, 0, QueryCount+256)}
	t.Values[0] = one
	for _, x := range rgb {
		t.query(x)
	}
	for i := 0; i < Pixels; i += 31 {
		var terms [31]Term
		size := min(31, Pixels-i)
		for j := 0; j < size; j++ {
			terms[j] = Term{PublicSignals + 1 + i + j, pow(8 * j)}
		}
		t.packed = append(t.packed, t.linear(terms[:size]))
	}
	return t
}

func (t *Trace) histogram() {
	var m [256]int
	for _, id := range t.Phase {
		m[t.Values[id].Uint64()]++
	}
	for _, count := range m {
		t.Phase = append(t.Phase, t.push(num(count)))
	}
}

func (t *Trace) Code() [64]byte {
	code, err := Code(t.Values[2:6])
	if err != nil {
		panic(err)
	}
	return code
}

// AuditDigest is only for local parity tests with fully disclosed WTNS.
func (t *Trace) AuditDigest() (out [32]byte) {
	h := sha256.New()
	h.Write([]byte("VePS/LogUp/open/v1"))
	h.Write([]byte{1})
	var idbuf [4]byte
	put := func(i int) { le.PutUint32(idbuf[:], uint32(i)); h.Write(idbuf[:]) }
	put(PublicSignals)
	put(len(t.Phase) - 256)
	for _, id := range t.Phase {
		put(id)
		b := little(t.Values[id])
		h.Write(b[:])
	}
	h.Sum(out[:0])
	return
}

// FinishAudit matches the disclosed WTNS test vectors. A Groth16 prover
// uses the commitment supplied by the backend instead.
func (t *Trace) FinishAudit() error {
	return t.Finish(Challenges(t.Code(), t.AuditDigest()))
}

// Finish appends the LogUp and RLC wires after phase one is bound.
// It may be repeated with a different transcript.
func (t *Trace) Finish(r, beta F) error {
	if beta.IsUint64() && beta.Uint64() < 256 {
		return errors.New("LogUp pole")
	}
	t.Values = t.Values[:t.Phase[len(t.Phase)-1]+1]
	t.Values[6], t.Values[PublicSignals] = r, beta
	t.lookup(beta)
	t.combine(r)
	if len(t.Values) != HashWires {
		return errors.New("unexpected trace length")
	}
	return nil
}

// One inverse constraint per query, one per alphabet entry, two sum checks.
func (t *Trace) lookup(beta F) {
	inv := make([]F, 256)
	for j := range inv {
		inv[j] = add(beta, num(-j))
	}
	inv = fr.BatchInvert(inv)
	q := len(t.Phase) - 256
	var sum, total LC
	if t.emit != nil {
		sum = make(LC, 0, len(t.Phase))
		total = LC{{0, num(-q)}}
	}
	for _, x := range t.Phase[:q] {
		u := t.push(inv[t.Values[x].Uint64()])
		if t.emit != nil {
			t.emit(LC{{PublicSignals, one}, {x, num(-1)}}, wire(u), wire(0))
			sum = append(sum, Term{u, one})
		}
	}
	for j, m := range t.Phase[q:] {
		v := t.push(mul(t.Values[m], inv[j]))
		if t.emit != nil {
			t.emit(LC{{PublicSignals, one}, {0, num(-j)}}, wire(v), wire(m))
			sum = append(sum, Term{v, num(-1)})
			total = append(total, Term{m, one})
		}
	}
	if t.emit != nil {
		t.emit(sum, wire(0), nil)
		t.emit(total, wire(0), nil)
	}
}

// Horner evaluation over little-endian 31-byte chunks, lowest degree first.
func (t *Trace) combine(r F) {
	acc := t.packed[len(t.packed)-1]
	for i := len(t.packed) - 2; i >= 0; i-- {
		x := t.packed[i]
		v := add(mul(t.Values[acc], r), t.Values[x])
		next := 1
		if i == 0 {
			t.Values[1] = v
		} else {
			next = t.push(v)
		}
		if t.emit != nil {
			t.emit(wire(acc), wire(6), LC{{next, one}, {x, num(-1)}})
		}
		acc = next
	}
}

// WTNS serializes private data. Never send this in place of a proof.
func (t *Trace) WTNS() []byte {
	n := len(t.Values)
	if n != HashWires {
		panic("unfinished trace")
	}
	b := make([]byte, 0, 76+32*n)
	b = append(b, "wtns"...)
	for _, v := range []uint32{2, 2, 1} {
		b = le.AppendUint32(b, v)
	}
	b = le.AppendUint64(b, 40)
	b = le.AppendUint32(b, 32)
	mod := little(neg(one))
	mod[0]++
	b = append(b, mod[:]...)
	b = le.AppendUint32(b, uint32(n))
	b = le.AppendUint32(b, 2)
	b = le.AppendUint64(b, uint64(n)*32)
	for _, v := range t.Values {
		x := little(v)
		b = append(b, x[:]...)
	}
	return b
}

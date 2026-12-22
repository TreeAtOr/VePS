package veps

import (
	"crypto/sha256"
	"errors"

	"github.com/consensys/gnark-crypto/ecc/bn254/fr"
)

const ModelBytes = 21177356

type layer struct{ out, in, k, stride, pad, exp int }

// Output channels, input channels, kernel, stride, padding, weight exponent.
// A 4x4 filter over the full last feature map implements the dense head.
var layers = [...]layer{
	{64, 3, 4, 4, 0, 8},
	{128, 64, 3, 2, 1, 9},
	{1024, 128, 4, 4, 0, 9},
	{512, 1024, 4, 4, 0, 13},
}

// Prepare computes all pre-challenge wires.
// The digest pins the architecture, tensor sizes and quantized parameters.
func Prepare(model, rgb []byte) (*Trace, error) {
	return prepare(model, rgb, nil)
}

// EmitHash walks the fixed circuit without computing the expensive dot products.
// Dummy values are internal and never returned as a witness.
func EmitHash(model []byte, emit Emit) error {
	if emit == nil {
		return errors.New("missing row consumer")
	}
	t, e := prepare(model, make([]byte, Pixels), emit)
	if e != nil {
		return e
	}
	return t.Finish(one, num(256))
}

func prepare(model, rgb []byte, emit Emit) (*Trace, error) {
	if len(model) != ModelBytes || sha256.Sum256(model) != modelID {
		return nil, errors.New("wrong model")
	}
	if len(rgb) != Pixels {
		return nil, errors.New("expected 128x128 RGB8 CHW")
	}
	t := start(rgb, emit)
	bits := t.network(model)
	for i := 0; i < 4; i++ {
		var terms LC
		var word F
		for j, id := range bits[128*i : 128*i+128] {
			word = add(add(word, word), t.Values[id])
			terms = append(terms, Term{id, pow(127 - j)})
		}
		t.Values[i+2] = word
		t.equal(i+2, terms)
	}
	t.histogram()
	return t, nil
}

// A signed logit is encoded as 31 bytes plus five Boolean wires after
// adding 2^252. The final wire is one exactly when z >= 0.
func (t *Trace) sign(z int) int {
	b := little(add(t.Values[z], pow(252)))
	terms := LC{{z, num(-1)}, {0, neg(pow(252))}}
	for i, v := range b[:31] {
		id := t.query(v)
		terms = append(terms, Term{id, pow(8 * i)})
	}
	var id int
	for i := 0; i < 5; i++ {
		id = t.boolean((b[31] >> i) & 1)
		terms = append(terms, Term{id, pow(248 + i)})
	}
	if t.emit != nil {
		t.emit(terms, wire(0), nil)
	}
	return id
}

// Accumulate the signed dot product in radix 2^32. With at most 16384
// inputs and int16 weights each limb sum fits in a signed 64-bit integer.
type limbs [8]uint32

func dot(x []limbs, w []int16) F {
	var s [8]int64
	for i, k := range w {
		a := &x[i]
		for j := 0; j < 8; j++ {
			s[j] += int64(a[j]) * int64(k)
		}
	}
	var v, tmp F
	radix := pow(32)
	for j := 7; j >= 0; j-- {
		v.Mul(&v, &radix)
		tmp.SetInt64(s[j])
		v.Add(&v, &tmp)
	}
	return v
}

// source returns the CHW offset for patch p and kernel column j, or -1 for padding.
func (d layer) source(side, out, p, j int) int {
	y := (p/out)*d.stride + (j/d.k)%d.k - d.pad
	x := (p%out)*d.stride + j%d.k - d.pad
	if y < 0 || x < 0 || x >= side || y >= side {
		return -1
	}
	return (j/(d.k*d.k)*side+y)*side + x
}

// Each patch follows CHW order. Padding has no terms in the affine row.
func (t *Trace) patches(prev []int, side, out int, d layer) ([]int, []limbs) {
	fan := d.in * d.k * d.k
	ids := make([]int, out*out*fan)
	var cols []limbs
	if t.emit == nil {
		cols = make([]limbs, len(ids))
	}
	for p := 0; p < out*out; p++ {
		for j := 0; j < fan; j++ {
			src := d.source(side, out, p, j)
			if src < 0 {
				continue
			}
			id := prev[src]
			idx := p*fan + j
			ids[idx] = id
			if t.emit == nil {
				for k, v := range t.Values[id].Bits() {
					cols[idx][2*k] = uint32(v)
					cols[idx][2*k+1] = uint32(v >> 32)
				}
			}
		}
	}

	return ids, cols
}

// Conv1 is short enough to duplicate its affine expression in both factors.
// Later layers materialize it once to keep the matrices sparse.
func (t *Trace) neuron(layer int, value, scale F, terms LC) int {
	if layer == 0 {
		id := t.push(mul(value, add(value, scale)))
		if t.emit != nil {
			second := append(LC(nil), terms...)
			second[0].K = add(second[0].K, scale)
			t.emit(terms, second, wire(id))
		}
		return id
	}
	z := t.push(value)
	t.equal(z, terms)
	if layer == len(layers)-1 {
		return t.sign(z)
	}
	id := t.push(mul(value, add(value, scale)))
	if t.emit != nil {
		t.emit(wire(z), LC{{z, one}, {0, scale}}, wire(id))
	}
	return id
}

type parameters struct {
	weights, bias []byte
	first         bool
}

func (d layer) read(data []byte) (parameters, []byte) {
	fan := d.in * d.k * d.k
	width := 2
	if d == layers[0] {
		width = 1
	}
	end := fan * d.out * width
	weights, bias := data[:end], data[end:end+32*d.out]
	return parameters{weights, bias, width == 1}, data[end+32*d.out:]
}

func (params parameters) row(o int, w []int16) F {
	fan := len(w)
	b, _ := fr.LittleEndian.Element((*[32]byte)(params.bias[o*32:]))
	for j := range w {
		idx := o*fan + j
		if params.first {
			w[j] = int16(int8(params.weights[idx]))
			// Fold the unpadded input normalization 2p-255 into Conv1.
			b = add(b, num(-255*int(w[j])))
			w[j] *= 2
		} else {
			w[j] = int16(le.Uint16(params.weights[2*idx:]))
		}
	}

	return b
}

func (t *Trace) network(model []byte) []int {
	data := model[12:]
	prev := t.Phase[:Pixels]
	side := 128
	den := num(255)
	for l, d := range layers {
		fan := d.in * d.k * d.k
		out := (side+2*d.pad-d.k)/d.stride + 1
		params, rest := d.read(data)
		data = rest
		den = mul(den, pow(d.exp))
		ids, cols := t.patches(prev, side, out, d)
		next := make([]int, 0, d.out*out*out)
		w := make([]int16, fan)
		var terms LC
		if t.emit != nil {
			terms = make(LC, 0, fan+1)
		}
		for o := 0; o < d.out; o++ {
			b := params.row(o, w)
			for p := 0; p < out*out; p++ {
				v := b
				if t.emit == nil {
					v = add(v, dot(cols[p*fan:(p+1)*fan], w))
				} else {
					// Emission is independent of the witness. The same row order is used by gnark.
					terms = append(terms[:0], Term{0, b})
					for j, id := range ids[p*fan : (p+1)*fan] {
						if id != 0 && w[j] != 0 {
							terms = append(terms, Term{id, num(int(w[j]))})
						}
					}
				}
				id := t.neuron(l, v, den, terms)
				next = append(next, id)
			}
		}
		prev = next
		side = out
		den = mul(den, den)
	}
	return prev
}

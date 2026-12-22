package veps

import (
	"crypto/sha256"
	"errors"
	"math/bits"
)

// Hasher owns a validated model. Forward calls need no witness or proof state.
type Hasher struct {
	blocks [len(layers)][]filters
	width  [len(layers)]int
}

// Four adjacent output channels share each input load.
type filters struct {
	weights [][4]int16
	bias    [4]F
}

// NewHasher validates the model digest once and packs its weights for reuse.
func NewHasher(model []byte) (*Hasher, error) {
	if len(model) != ModelBytes || sha256.Sum256(model) != modelID {
		return nil, errors.New("wrong model")
	}
	h := new(Hasher)
	data := model[12:]
	for i, d := range layers {
		params, rest := d.read(data)
		data = rest
		fan := d.in * d.k * d.k
		w := make([]int16, fan)
		h.blocks[i] = make([]filters, d.out/4)
		packed := make([][4]int16, d.out/4*fan)
		var maxL1 uint64
		for j := range h.blocks[i] {
			block := &h.blocks[i][j]
			block.weights = packed[j*fan : (j+1)*fan]
			for k := range block.bias {
				block.bias[k] = params.row(4*j+k, w)
				var norm uint64
				for t, v := range w {
					norm += uint64(max(int(v), -int(v)))
					block.weights[t][k] = v
				}
				maxL1 = max(maxL1, norm)
			}
		}
		// A digit times any partial row has magnitude at most (2^width - 1) * maxL1 < 2^63.
		h.width[i] = min(62, bits.LeadingZeros64(maxL1))
	}
	return h, nil
}

// Signed magnitudes keep negative activations from filling high planes.
// The radix adapts to the maximum absolute row sum of each layer.
func columns(prev []F, side, out int, d layer, width int) [][]int64 {
	mask := (uint64(1) << width) - 1
	fan := d.in * d.k * d.k
	var planes [][]int64
	for p := 0; p < out*out; p++ {
		for j := 0; j < fan; j++ {
			src := d.source(side, out, p, j)
			if src < 0 {
				continue
			}
			v := prev[src]
			sign := int64(1)
			if v.LexicographicallyLargest() {
				v.Neg(&v)
				sign = -1
			}
			words := v.Bits()
			for shift := 0; shift < 256; shift += width {
				index, offset := shift/64, shift%64
				digit := words[index] >> offset
				if offset+width > 64 && index+1 < len(words) {
					digit |= words[index+1] << (64 - offset)
				}
				digit &= mask
				if digit == 0 {
					continue
				}
				plane := shift / width
				for len(planes) <= plane {
					planes = append(planes, make([]int64, out*out*fan))
				}
				planes[plane][p*fan+j] = int64(digit) * sign
			}
		}
	}
	return planes
}

func planeDot(x []int64, w [][4]int16) [4]int64 {
	var a, b, c, d int64
	for i, v := range x {
		k := &w[i]
		a += v * int64(k[0])
		b += v * int64(k[1])
		c += v * int64(k[2])
		d += v * int64(k[3])
	}
	return [4]int64{a, b, c, d}
}

// Recombine the signed plane sums in the scalar field, high digits first.
func patchDot(planes [][]int64, start int, w [][4]int16, radix F) [4]F {
	var z [4]F
	for i := len(planes) - 1; i >= 0; i-- {
		sums := planeDot(planes[i][start:start+len(w)], w)
		for k, sum := range sums {
			var term F
			term.SetInt64(sum)
			if i != len(planes)-1 {
				z[k].Mul(&z[k], &radix)
			}
			z[k].Add(&z[k], &term)
		}
	}
	return z
}

// Forward returns the 512 output signs in the public signal order.
func (h *Hasher) Forward(rgb []byte) (code [64]byte, err error) {
	if h == nil || h.width[0] == 0 {
		return code, errors.New("uninitialized hasher")
	}
	if len(rgb) != Pixels {
		return code, errors.New("expected 128x128 RGB8 CHW")
	}
	prev := make([]F, Pixels)
	for i, b := range rgb {
		prev[i] = num(int(b))
	}
	side := 128
	scale, offset := num(255), pow(252)
	for l, d := range layers {
		scale = mul(scale, pow(d.exp))
		out := (side+2*d.pad-d.k)/d.stride + 1
		radix := pow(h.width[l])
		planes := columns(prev, side, out, d, h.width[l])
		next := make([]F, d.out*out*out)
		fan := d.in * d.k * d.k
		for j, block := range h.blocks[l] {
			for p := 0; p < out*out; p++ {
				z := patchDot(planes, p*fan, block.weights, radix)
				for k, v := range z {
					o := 4*j + k
					v.Add(&v, &block.bias[k])
					if l == len(layers)-1 {
						v.Add(&v, &offset)
						code[o/8] |= byte((v.Bits()[3]>>60)&1) << (7 - o%8)
					} else {
						next[o*out*out+p] = mul(v, add(v, scale))
					}
				}
			}
		}
		prev, side = next, out
		scale = mul(scale, scale)
	}
	return code, nil
}

// Hamming counts differing bits, from 0 to 512.
func Hamming(a, b [64]byte) int {
	n := 0
	for i, v := range a {
		n += bits.OnesCount8(v ^ b[i])
	}
	return n
}

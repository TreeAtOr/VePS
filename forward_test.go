package veps

import (
	"bytes"
	"math/rand"
	"testing"
)

func TestForward(t *testing.T) {
	model := read(t, "assets/model.bin")
	h, err := NewHasher(model)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = h.Forward(nil); err == nil {
		t.Fatal("missing pixels accepted")
	}
	noise := make([]byte, Pixels)
	rand.New(rand.NewSource(42)).Read(noise)
	for _, input := range [][]byte{make([]byte, Pixels), bytes.Repeat([]byte{255}, Pixels), noise} {
		tr, err := Prepare(model, input)
		if err != nil {
			t.Fatal(err)
		}
		code, err := h.Forward(input)
		if err != nil || code != tr.Code() {
			t.Fatal("forward differs from witness", err)
		}
	}
	model[12] ^= 1
	if _, err := NewHasher(model); err == nil {
		t.Fatal("wrong model accepted")
	}
}

func TestHamming(t *testing.T) {
	var a, b [64]byte
	for i := range b {
		b[i] = 255
	}
	if Hamming(a, b) != 512 || Hamming(b, b) != 0 {
		t.Fatal("Hamming endpoints")
	}
	copy(a[:], read(t, "testdata/0/hash.bin"))
	copy(b[:], read(t, "testdata/1/hash.bin"))
	if Hamming(a, b) != 159 || Hamming(b, a) != 159 {
		t.Fatal("fixture distance")
	}
}

func TestUninitializedHasher(t *testing.T) {
	if _, err := new(Hasher).Forward(make([]byte, Pixels)); err == nil {
		t.Fatal("uninitialized hasher accepted")
	}
}

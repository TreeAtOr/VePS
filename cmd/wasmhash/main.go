package main

import (
	"unsafe"
	"veps"
)

var model []byte
var rgb [veps.Pixels]byte
var result [64]byte
var hasher *veps.Hasher

//go:wasmexport input
func input() uint32 {
	model = make([]byte, veps.ModelBytes)
	return uint32(uintptr(unsafe.Pointer(&model[0])))
}

//go:wasmexport prepare
func prepare() uint32 {
	var err error
	hasher, err = veps.NewHasher(model)
	model = nil
	if err != nil {
		return 0
	}
	return uint32(uintptr(unsafe.Pointer(&rgb[0])))
}

//go:wasmexport hash
func hash() uint32 {
	if hasher == nil {
		return 0
	}
	var err error
	result, err = hasher.Forward(rgb[:])
	if err != nil {
		return 0
	}
	return uint32(uintptr(unsafe.Pointer(&result[0])))
}

func main() {}

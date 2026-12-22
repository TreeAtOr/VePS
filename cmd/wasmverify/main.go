package main

import (
	"unsafe"

	"veps/verify"
)

var data [720 + 196 + 228 + 64]byte

//go:wasmexport input
func input() uint32 { return uint32(uintptr(unsafe.Pointer(&data[0]))) }

//go:wasmexport check
func check() uint32 {
	if verify.Check(data[:720], data[720:916], data[916:1144], data[1144:]) != nil {
		return 0
	}
	return 1
}

func main() {}

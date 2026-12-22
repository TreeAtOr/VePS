package main

import (
	"unsafe"

	"github.com/consensys/gnark/logger"
	"veps/verify"
)

func init() { logger.Disable() }

var data [720 + 196 + 228 + 64]byte

//go:wasmexport input
func input() uint32 { return uint32(uintptr(unsafe.Pointer(&data[0]))) }

//go:wasmexport check
func check() uint32 {
	code, err := verify.VerifiedCode(data[:720], data[720:916], data[916:1144])
	if err != nil {
		return 0
	}
	copy(data[1144:], code[:])
	return 1
}

func main() {}

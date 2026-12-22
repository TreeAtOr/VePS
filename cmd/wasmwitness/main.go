package main

import (
	"unsafe"

	"veps"
)

const modelSize = veps.ModelBytes
const endRGB = modelSize + veps.Pixels

var data, hashWTNS []byte

//go:wasmexport input
func input() uint32 {
	if data == nil {
		data = make([]byte, endRGB)
	}
	return uint32(uintptr(unsafe.Pointer(&data[0])))
}

//go:wasmexport witness
func witness() uint32 {
	hashWTNS = nil
	if data == nil {
		return 0
	}
	model, rgb := data[:modelSize], data[modelSize:endRGB]
	h, e := veps.Prepare(model, rgb)
	if e != nil {
		return 0
	}
	if h.FinishAudit() != nil {
		return 0
	}
	hashWTNS = h.WTNS()
	return uint32(uintptr(unsafe.Pointer(&hashWTNS[0])))
}

func main() {}

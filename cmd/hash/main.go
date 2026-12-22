// Command hash prints a hex pHash per image and distances from the first image.
package main

import (
	"fmt"
	"log"
	"os"
	"veps"
)

func read(path string) []byte {
	b, err := os.ReadFile(path)
	if err != nil {
		log.Fatal(err)
	}
	return b
}

func main() {
	if len(os.Args) < 3 {
		log.Fatal("usage: hash model.bin reference.chw [candidate.chw ...]")
	}
	h, err := veps.NewHasher(read(os.Args[1]))
	if err != nil {
		log.Fatal(err)
	}
	var reference [64]byte
	for i, path := range os.Args[2:] {
		code, err := h.Forward(read(path))
		if err != nil {
			log.Fatal(err)
		}
		if i == 0 {
			reference = code
		}
		fmt.Printf("%x\t%d\t%s\n", code, veps.Hamming(reference, code), path)
	}
}

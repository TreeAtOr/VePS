package main

import (
	"fmt"
	"log"
	"os"

	"veps/verify"
)

func read(path string) []byte {
	b, e := os.ReadFile(path)
	if e != nil {
		log.Fatal(e)
	}
	return b
}

func main() {
	log.SetFlags(0)
	if len(os.Args) != 4 {
		log.Fatal("usage: verify VK FILE_DIR EXPECTED_HASH")
	}
	dir := os.Args[2]
	if e := verify.Check(read(os.Args[1]), read(dir+"/proof.bin"), read(dir+"/public.bin"), read(os.Args[3])); e != nil {
		fmt.Fprintln(os.Stderr, e)
		os.Exit(1)
	}
	fmt.Println("verified")
}

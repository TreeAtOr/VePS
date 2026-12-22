package main

import (
	"log"
	"os"

	"veps"
)

func must(e error) {
	if e != nil {
		log.Fatal(e)
	}
}

func read(p string) []byte {
	data, err := os.ReadFile(p)
	must(err)
	return data
}

func main() {
	log.SetFlags(0)
	if len(os.Args) != 4 {
		log.Fatal("usage: witness MODEL RGB.CHW OUT")
	}
	model, rgb, dir := read(os.Args[1]), read(os.Args[2]), os.Args[3]
	h, e := veps.Prepare(model, rgb)
	must(e)
	must(h.FinishAudit())
	must(os.Mkdir(dir, 0700))
	code := h.Code()
	must(os.WriteFile(dir+"/hash.bin", code[:], 0600))
	must(os.WriteFile(dir+"/hash.wtns", h.WTNS(), 0600))
}

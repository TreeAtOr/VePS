// Local setup and proving for the fixed VePS hash circuit.
package main

import (
	"crypto/sha256"
	"fmt"
	"io"
	"log"
	"os"
	"time"

	"github.com/consensys/gnark-crypto/ecc/bn254/fr"
	g "github.com/consensys/gnark/backend/groth16/bn254"
	"github.com/consensys/gnark/backend/witness"
	cs "github.com/consensys/gnark/constraint/bn254"
	"veps"
	"veps/verify"
)

func must(err error) {
	if err != nil {
		log.Fatal(err)
	}
}

func read(path string) []byte {
	data, err := os.ReadFile(path)
	must(err)
	return data
}

func save(p string, x io.WriterTo) {
	f, e := os.Create(p)
	must(e)
	n, e := x.WriteTo(f)
	must(e)
	must(f.Close())
	fmt.Println(p, n, "bytes")
}

// Commit to all byte queries and multiplicities before deriving either
// challenge. The mask is the last committed wire in compileCircuit.
func prove(s *cs.R1CS, pk *g.ProvingKey, h *veps.Trace, d string) {
	must(os.Mkdir(d, 0700))
	var mask fr.Element
	_, e := mask.SetRandom()
	must(e)
	vals := make(fr.Vector, len(h.Phase)+1)
	for j, id := range h.Phase {
		vals[j] = h.Values[id]
	}
	vals[len(h.Phase)] = mask
	point, e := pk.CommitmentKeys[0].Commit(vals)
	must(e)
	code := h.Code()
	must(h.Finish(veps.Challenges(code, sha256.Sum256(point.Marshal()))))
	var sq fr.Element
	sq.Square(&mask)
	w := append(h.Values, mask, sq)
	must(os.WriteFile(d+"/hash.bin", code[:], 0644))
	wit, e := witness.New(fr.Modulus())
	must(e)
	ch := make(chan any, 128)
	go func() {
		for _, x := range w[1:] {
			ch <- x
		}
		close(ch)
	}()
	must(wit.Fill(7, len(w)-8, ch))
	t := time.Now()
	p, e := g.Prove(s, pk, wit)
	must(e)
	fmt.Println("prove", time.Since(t))
	if !p.Commitments[0].Equal(&point) {
		panic("phase commitment mismatch")
	}
	save(d+"/proof.bin", p)
	pub := fr.Vector(w[1:8])
	save(d+"/public.bin", &pub)
}

func main() {
	log.SetFlags(0)
	if len(os.Args) < 4 {
		log.Fatal("usage: prove MODEL NEW_DIR RGB.CHW ...")
	}
	model, dir := read(os.Args[1]), os.Args[2]
	must(os.Mkdir(dir, 0700))
	var pk g.ProvingKey
	var vk g.VerifyingKey
	var s *cs.R1CS
	for i, path := range os.Args[3:] {
		h, err := veps.Prepare(model, read(path))
		must(err)
		if i == 0 {
			t := time.Now()
			s = compileCircuit(model, h.Phase)
			fmt.Println("compile", time.Since(t))
			t = time.Now()
			must(g.Setup(s, &pk, &vk))
			fmt.Println("setup", time.Since(t))
			save(dir+"/vk.bin", &vk)
		}
		d := fmt.Sprintf("%s/%d", dir, i)
		prove(s, &pk, h, d)
		must(verify.Check(read(dir+"/vk.bin"), read(d+"/proof.bin"), read(d+"/public.bin"), read(d+"/hash.bin")))
		fmt.Println("verified", path)
	}
}

package verify

import (
	"os"
	"testing"
)

func TestProof(t *testing.T) {
	read := func(p string) []byte {
		v, e := os.ReadFile("../testdata/" + p)
		if e != nil {
			t.Fatal(e)
		}
		return v
	}
	k := read("vk.bin")
	for _, dir := range []string{"0/", "1/"} {
		p, w, h := read(dir+"proof.bin"), read(dir+"public.bin"), read(dir+"hash.bin")
		if e := Check(k, p, w, h); e != nil {
			t.Fatal(e)
		}
		for _, item := range [][]byte{p[4:], p[128:], p[132:], w[4:], w[196:], h} {
			item[0] ^= 1
			if Check(k, p, w, h) == nil {
				t.Fatal("tampering accepted")
			}
			item[0] ^= 1
		}
	}
}

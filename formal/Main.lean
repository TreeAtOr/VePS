import VePS.Layout
import VePS.Replay

open VePS

/-! Native replay. This file decodes the model, matrix and sample and runs the same
    Boolean predicate used by the transfer theorem. No native_decide. -/

@[inline] def u32 (d : ByteArray) (i : Nat) :=
  d[i]!.toNat + (d[i+1]!.toNat <<< 8) + (d[i+2]!.toNat <<< 16) + (d[i+3]!.toNat <<< 24)

def scalar (d : ByteArray) (i : Nat) : Int := Id.run do
  let mut x := 0
  for j in [0:32] do
    x := x*256 + d[i+(31-j)]!.toNat
  return Int.ofNat x

def need (p : Bool) (msg : String) : IO Unit := do
  unless p do throw (IO.userError msg)

-- Scan the framing once. Keep byte offsets rather than allocating all 66M terms.
def matrix (d : ByteArray) : IO Matrix := do
  need (d.size ≥ 64 && u32 d 0 == 1) "invalid export version"
  need (scalar d 32 == P) "wrong R1CS field"
  let n := u32 d 16
  let nc := u32 d 24
  let nk := u32 d 28
  let base := 64 + nc*4
  let mut pos := base + nk*32
  need (n == 235883 && nc == 65281 && pos ≤ d.size) "invalid header"
  let mut coeff := Array.emptyWithCapacity nk
  for i in [0:nk] do
    let x := scalar d (base+32*i)
    need (x < P) "noncanonical coefficient"
    coeff := coeff.push x
  let mut offsets := Array.emptyWithCapacity (3*n)
  for _ in [0:3*n] do
    need (pos+4 ≤ d.size) "truncated linear combination"
    offsets := offsets.push pos
    pos := pos + 4 + 8*u32 d pos
  need (pos == d.size) "truncated matrix or trailing bytes"
  let decode := fun i =>
    let p := offsets[i]!
    (List.range (u32 d p)).map fun j =>
      let k := u32 d (p+8+8*j)
      -- Out-of-range IDs cannot match any canonical coefficient.
      (u32 d (p+4+8*j), coeff[k]?.getD (-1))
  return {
    count := n, publicCount := u32 d 4, secretCount := u32 d 8
    internalCount := u32 d 12, commitment := u32 d 20, phaseCount := nc
    phase := fun i => u32 d (64+4*i)
    rows := fun i => ⟨decode (3*i),decode (3*i+1),decode (3*i+2)⟩
  }

structure Conv where
  input : Nat
  output : Nat
  side : Nat
  kernel : Nat
  stride : Nat
  pad : Nat
  width : Nat

def convolution (d : ByteArray) (start : Nat) (c : Conv) : IO (Layer × Nat) := do
  let area := c.kernel*c.kernel
  let fan := c.input*area
  let side := (c.side+2*c.pad-c.kernel)/c.stride+1
  let biasStart := start + c.width*fan*c.output
  let mut biases := Array.emptyWithCapacity c.output
  for i in [0:c.output] do
    let b := scalar d (biasStart+32*i)
    need (b < P) "noncanonical bias"
    biases := biases.push (if 2*b > P then b-P else b)
  let layer : Layer := fun i =>
    let ch := i/(side*side)
    let y := i/side%side*c.stride
    let x := i%side*c.stride
    let ts := (List.range fan).filterMap fun j =>
      let u := x+j%c.kernel
      let v := y+j%area/c.kernel
      if u < c.pad || v < c.pad || u ≥ c.side+c.pad || v ≥ c.side+c.pad then none
      else
        let src := (j/area*c.side + (v-c.pad))*c.side + (u-c.pad)
        let p := start + (ch*fan+j)*c.width
        let a := d[p]!.toNat
        let raw := if c.width == 1 then a else a+256*d[p+1]!.toNat
        let radix := if c.width == 1 then 256 else 65536
        let k : Int := if 2*raw < radix then raw else (raw : Int) - radix
        some (src,k)
    ⟨biases[ch]!,ts⟩
  return (layer,biasStart+32*c.output)

def network (d : ByteArray) : IO Net := do
  need (d.size == 21177356 && d.extract 0 12 ==
    ("VEPSBN01".toUTF8 ++ ByteArray.mk #[8,9,9,13])) "unexpected model"
  let (l₁,p) ← convolution d 12 ⟨3,64,128,4,4,0,1⟩
  let (l₂,p) ← convolution d p ⟨64,128,32,3,2,1,2⟩
  let (l₃,p) ← convolution d p ⟨128,1024,16,4,4,0,2⟩
  let (l₄,p) ← convolution d p ⟨1024,512,4,4,4,0,2⟩
  need (p == d.size) "wrong tensor sizes"
  return ⟨l₁,l₂,l₃,l₄⟩

-- Compute candidate upper bounds once per spatial location. The verified
-- boundsOK predicate subsequently validates them, including all fan-in indices.
def limitsFor (n : Nat) (l : Layer) (s : Int) (b : Bound) : Array Nat :=
  ((List.range n).map fun i => postBound s (magnitude b (l i))).toArray

def limits (m : Net) : Limits :=
  let a := limitsFor 65536 m.first s₁ initial
  let b := limitsFor 32768 m.second s₂ fun i => a[i]!
  let c := limitsFor 16384 m.third s₃ fun i => b[i]!
  ⟨fun i => a[i]!, fun i => b[i]!, fun i => c[i]!⟩

def main (args : List String) : IO Unit := do
  let [modelFile, rowFile] := args | throw (IO.userError "usage: audit MODEL ROWS")
  let m ← network (← IO.FS.readBinFile modelFile)
  let a ← matrix (← IO.FS.readBinFile rowFile)
  need (profileOK a) "wrong public/secret/internal layout or phase commitment"
  IO.println "Decoded gnark matrix. Checking all fan-ins, signed bounds and rows."
  let b := limits m
  need (audit a m b) "matrix or bounds disagree with the Lean specification"
  IO.println "PASS: 235883 rows, 65281 committed wires, 512 bounded signed logits."
  let sample ← IO.FS.readBinFile (rowFile ++ ".sample")
  need (sample.size == 300654*32) "unexpected sample length"
  let values := ((List.range 300654).map fun i => scalar sample (32*i)).toArray
  need (replay a values) "the extracted system rejects the public test assignment"
  IO.println "PASS: replayed all constraints on the public test input."
  -- Negative controls exercise the exact subpredicates used in audit and replay.
  let start := a.count - horner.size - lookup.size - publicHash.size
  let altered := fun i =>
    if i == start then { a.rows i with c := wire 3 } else a.rows i
  need (!(publicHash.check altered start)) "accepted a shifted pHash output wire"
  need (!(profileOK { a with phase := fun i => if i == 0 then 9 else a.phase i }))
    "accepted a changed commitment index"
  let w := sampleWires values
  let change := fun k i => if i == k then w i + 1 else w i
  need (!(rowOK (change 2) (a.rows start))) "accepted a changed first pHash word"
  need (!(rowOK (change 1) (a.rows (a.count-1)))) "accepted a changed Y"
  IO.println "PASS: rejected changed hash wiring, commitment order, hash value and Y."

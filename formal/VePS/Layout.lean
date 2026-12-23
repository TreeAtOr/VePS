import VePS.Network

namespace VePS

def digits (start n : Nat) (base factor : Int) : LC :=
  (List.range n).map fun j => (start+j, factor * base^j)

def byteCount (i : Nat) := min 31 (49152-31*i)
def packing := Spec.block 1586 fun i =>
  assign (chunk i) (digits (pixel (31*i)) (byteCount i) 256 1)

def reconstruction (i : Nat) : LC :=
  [(lastZ i,-1),(0,-(2^252))] ++ digits (firstByte i) 31 256 1 ++
    digits (firstBit i) 4 2 (2^248) ++ [(top i,2^252)]

def bitRow (v : Nat) : Row := ⟨wire v, [(v,1),(0,-1)], []⟩
def head (m : Net) := grouped 512 7 fun i j =>
  if j = 0 then assign (lastZ i) (form false out₃ (m.dense i))
  else if j ≤ 5 then bitRow (firstBit i + (j-1))
  else ⟨reconstruction i,wire 0,[]⟩

def hashTerms (u : Nat) : LC :=
  (List.range 128).map fun i => (top (128*u+i),2^(127-i))
def publicHash := Spec.block 4 fun u => assign (2+u) (hashTerms u)

def query (i : Nat) :=
  if i < 49152 then pixel i else firstByte ((i-49152)/31) + (i-49152)%31
def histogram (i : Nat) := 233530+i
def invWire (i : Nat) := 233786+i
def tableWire (i : Nat) := 298810+i
def committed (i : Nat) :=
  if i < 65024 then query i else if i < 65280 then histogram (i-65024) else 300650

def invRows := Spec.block 65024 fun i =>
  ⟨[(7,1),(query i,-1)],wire (invWire i),wire 0⟩
def tableRows := Spec.block 256 fun j =>
  ⟨[(7,1),(0,-(j : Int))],wire (tableWire j),wire (histogram j)⟩
def sumTerms (n : Nat) (id : Nat → Nat) (k : Int) : LC :=
  (List.range n).map fun i => (id i,k)
def sumRow : Row :=
  ⟨sumTerms 65024 invWire 1 ++ sumTerms 256 tableWire (-1),wire 0,[]⟩
def totalRow : Row := ⟨(0,-65024) :: sumTerms 256 histogram 1,wire 0,[]⟩
def single (r : Row) := Spec.block 1 fun _ => r
def lookup := invRows ++ₛ tableRows ++ₛ single sumRow ++ₛ single totalRow

def acc : Nat → Nat
  | 0 => chunk 1585
  | i+1 => if i = 1584 then 1 else 299066+i
def horner := Spec.block 1585 fun i =>
  ⟨wire (acc i),wire 6,[(acc (i+1),1),(chunk (1584-i),-1)]⟩

def squares := Spec.block 2 fun i =>
  let id := 300650 + 2*i
  ⟨wire id, wire id, wire (id+1)⟩

def circuit (m : Net) :=
  squares ++ₛ packing ++ₛ convOne m ++ₛ
  convPair 32768 s₂ out₁ pre₂ out₂ m.second ++ₛ
  convPair 16384 s₃ out₂ pre₃ out₃ m.third ++ₛ
  head m ++ₛ publicHash ++ₛ lookup ++ₛ horner

structure Matrix where
  rows : Nat → Row
  count : Nat
  phase : Nat → Nat
  phaseCount : Nat
  publicCount : Nat
  secretCount : Nat
  internalCount : Nat
  commitment : Nat

def profileOK (a : Matrix) :=
  a.publicCount == 8 && a.secretCount == 300644 && a.internalCount == 2 &&
  a.commitment == 300652 && a.count == 235883 && a.phaseCount == 65281 &&
  (List.range 65281).all fun i => a.phase i == committed i

def audit (a : Matrix) (m : Net) (b : Limits) :=
  ((circuit m).size == a.count) && profileOK a && boundsOK m b && (circuit m).check a.rows 0

def Satisfies (a : Matrix) (w : W) :=
  Canonical w ∧ w 0 = 1 ∧ ∀ i, i < a.count → (a.rows i).holds w

theorem transfer {a : Matrix} {m : Net} {b : Limits} {w : W}
    (checked : audit a m b = true) (sat : Satisfies a w) :
    (circuit m).holds w ∧ boundsOK m b = true ∧
    (∀ i, i < 65281 → a.phase i = committed i) := by
  simp only [audit, profileOK, Bool.and_eq_true, beq_iff_eq,
    List.all_eq_true, List.mem_range] at checked
  refine ⟨Spec.transfer _ 0 checked.2 ?_, checked.1.2, checked.1.1.2.2⟩
  intro i hi
  rw [checked.1.1.1] at hi
  rw [Nat.zero_add]
  exact sat.2.2 i hi

end VePS

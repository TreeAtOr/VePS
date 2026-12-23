import VePS.Rows

namespace VePS

-- One output neuron. Tap indices address the preceding CHW tensor.
structure Affine where
  bias : Int
  taps : LC

abbrev Layer := Nat → Affine
structure Net where
  first : Layer
  second : Layer
  third : Layer
  dense : Layer

def s₁ : Int := 255 * 2^8
def s₂ : Int := s₁ * s₁ * 2^9
def s₃ : Int := s₂ * s₂ * 2^9

def center (first : Bool) (x : Int) := if first then 2*x-255 else x
def dot (first : Bool) (x : W) (a : Affine) :=
  a.bias + ev (fun j => center first (x j)) a.taps
def hidden (first : Bool) (s : Int) (l : Layer) (x : W) (i : Nat) :=
  let z := dot first x (l i)
  z * (z+s)
def layer₁ (m : Net) (x : W) := hidden true s₁ m.first x
def layer₂ (m : Net) (x : W) := hidden false s₂ m.second (layer₁ m x)
def layer₃ (m : Net) (x : W) := hidden false s₃ m.third (layer₂ m x)
def logit (m : Net) (x : W) (i : Nat) := dot false (layer₃ m x) (m.dense i)
def sign (z : Int) : Int := if 0 ≤ z then 1 else 0
def bit (m : Net) (x : W) (i : Nat) := sign (logit m x i)

-- In the first affine expression, 2p-255 is folded into weights and bias.
def offset (first : Bool) (ts : LC) : Int :=
  if first then ev (fun _ => -255) ts else 0
def form (first : Bool) (src : Nat → Nat) (a : Affine) (shift : Int := 0) : LC :=
  (0, a.bias + offset first a.taps + shift) ::
    a.taps.map fun (j,k) => (src j, if first then 2*k else k)

def pixel (i : Nat) := 8+i
def pixelVal (w : W) (i : Nat) := w (pixel i)
def chunk (i : Nat) := 49160+i
def out₁ (i : Nat) := 50746+i
def pre₂ (i : Nat) := 116282+2*i
def out₂ (i : Nat) := pre₂ i + 1
def pre₃ (i : Nat) := 181818+2*i
def out₃ (i : Nat) := pre₃ i + 1
def lastZ (i : Nat) := 214586+37*i
def firstByte (i : Nat) := lastZ i + 1
def firstBit (i : Nat) := lastZ i + 32
def top (i : Nat) := firstBit i + 4

def grouped (n d : Nat) (f : Nat → Nat → Row) :=
  Spec.block (n*d) fun i => f (i/d) (i%d)

theorem atGroup {n d : Nat} {w : W} {f : Nat → Nat → Row}
    (h : (grouped n d f).holds w) (i j : Nat) (hi : i < n) (hj : j < d) :
    (f i j).holds w := by
  have hd : 0 < d := by omega
  have lt : i*d+j < n*d := by
    have := Nat.mul_le_mul_right d hi
    rw [Nat.succ_mul] at this
    omega
  have e := h (i*d+j) lt
  simpa [Nat.mul_add_div hd, Nat.div_eq_of_lt hj, Nat.mod_eq_of_lt hj,
    Nat.mul_add_mod, Nat.mul_comm i d] using e

def convOne (m : Net) := Spec.block 65536 fun i =>
  ⟨form true pixel (m.first i), form true pixel (m.first i) s₁, wire (out₁ i)⟩
def convPair (n : Nat) (s : Int) (src pre out : Nat → Nat) (l : Layer) :=
  grouped n 2 fun i j =>
    if j = 0 then assign (pre i) (form false src (l i))
    else ⟨wire (pre i), [(pre i,1),(0,s)], wire (out i)⟩

-- Bounds are checked per neuron. Every tap must address the preceding tensor.
abbrev Bound := Nat → Nat
structure Limits where
  a : Bound
  b : Bound
  c : Bound

def tapsBound (b : Bound) (ts : LC) : Nat :=
  ts.foldr (fun t v => t.2.natAbs * b t.1 + v) 0
def magnitude (b : Bound) (a : Affine) := a.bias.natAbs + tapsBound b a.taps
def postBound (s : Int) (v : Nat) := v * (v + s.natAbs)
def fanOK (n : Nat) (a : Affine) := a.taps.all fun t => decide (t.1 < n)
def initial : Bound := fun _ => 255
def layerOK (prev n : Nat) (l : Layer) (s : Int) (b next : Bound) :=
  (List.range n).all fun i =>
    fanOK prev (l i) && decide (postBound s (magnitude b (l i)) ≤ next i)

def boundsOK (m : Net) (b : Limits) :=
  layerOK 49152 65536 m.first s₁ initial b.a &&
  layerOK 65536 32768 m.second s₂ b.a b.b &&
  layerOK 32768 16384 m.third s₃ b.b b.c &&
  (List.range 512).all fun i =>
    fanOK 16384 (m.dense i) && decide (magnitude b.c (m.dense i) < 2^252)

-- Each stage is also valid for arbitrary weights satisfying the same checks.
theorem tapBound {ts : LC} {x : W} {b : Bound}
    (h : ∀ t ∈ ts, (x t.1).natAbs ≤ b t.1) :
    (ev x ts).natAbs ≤ tapsBound b ts := by
  induction ts with
  | nil => exact Nat.le_refl _
  | cons t ts ih =>
    obtain ⟨i,k⟩ := t
    rw [ev_cons]
    refine Nat.le_trans (Int.natAbs_add_le _ _) ?_
    rw [Int.natAbs_mul]
    exact Nat.add_le_add (Nat.mul_le_mul_left _ (h (i,k) (by simp)))
      (ih fun t ht => h t (List.mem_cons_of_mem _ ht))

theorem dotBound {a : Affine} {x : W} {b : Bound} {n : Nat} {first : Bool}
    (ok : fanOK n a = true)
    (hx : ∀ j, j < n → (center first (x j)).natAbs ≤ b j) :
    (dot first x a).natAbs ≤ magnitude b a := by
  simp only [fanOK, List.all_eq_true, decide_eq_true_eq] at ok
  exact Nat.le_trans (Int.natAbs_add_le _ _)
    (Nat.add_le_add_left (tapBound fun t ht => hx _ (ok t ht)) _)

theorem hiddenBound {l : Layer} {prev n : Nat} {s : Int} {x : W}
    {first : Bool} {b next : Bound} (ok : layerOK prev n l s b next = true)
    (hx : ∀ j, j < prev → (center first (x j)).natAbs ≤ b j) :
    ∀ i, i < n → (hidden first s l x i).natAbs ≤ next i := by
  simp only [layerOK, List.all_eq_true, List.mem_range, Bool.and_eq_true, decide_eq_true_eq] at ok
  intro i hi
  have v := dotBound (ok i hi).1 hx
  unfold hidden
  rw [Int.natAbs_mul]
  exact Nat.le_trans (Nat.mul_le_mul v (Nat.le_trans (Int.natAbs_add_le _ _)
    (Nat.add_le_add_right v _))) (ok i hi).2

theorem logits_bounded {m : Net} {b : Limits} {x : W} (ok : boundsOK m b = true)
    (hx : ∀ j, j < 49152 → Byte (x j)) :
    ∀ i, i < 512 → (logit m x i).natAbs < 2^252 := by
  simp only [boundsOK, Bool.and_eq_true, List.all_eq_true, List.mem_range, decide_eq_true_eq] at ok
  have h₁ : ∀ i, i < 65536 → (layer₁ m x i).natAbs ≤ b.a i := by
    apply hiddenBound ok.1.1.1
    intro j hj
    have h := hx j hj
    simp [center, initial]
    unfold Byte at h
    omega
  have h₂ : ∀ i, i < 32768 → (layer₂ m x i).natAbs ≤ b.b i :=
    hiddenBound (first := false) ok.1.1.2 h₁
  have h₃ : ∀ i, i < 16384 → (layer₃ m x i).natAbs ≤ b.c i :=
    hiddenBound (first := false) ok.1.2 h₂
  intro i hi
  exact Nat.lt_of_le_of_lt (dotBound (first := false) (ok.2 i hi).1 h₃) (ok.2 i hi).2

end VePS

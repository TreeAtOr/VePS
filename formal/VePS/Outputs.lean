import VePS.Signs

namespace VePS

-- Most significant bit comes first. This definition has no wire indices.
def packBits (b : W) (k : Nat) : Nat → Int
  | 0 => 0
  | n+1 => 2^n * b k + packBits b (k+1) n

def hashWord (m : Net) (x : W) (u : Nat) := packBits (bit m x) (128*u) 128

def Binary (b : W) := ∀ i, b i = 0 ∨ b i = 1

theorem bit_binary (m : Net) (x : W) : Binary (bit m x) := by
  intro i
  simp only [bit, sign]
  split <;> simp

theorem pack_range {b : W} (h : Binary b) (k n : Nat) :
    0 ≤ packBits b k n ∧ packBits b k n < 2^n := by
  induction n generalizing k with
  | zero => simp [packBits]
  | succ n ih =>
    have := ih (k+1)
    rw [packBits, Int.pow_succ]
    rcases h k with v|v <;> rw [v] <;> simp only [Int.mul_zero, Int.mul_one] <;> omega

theorem pack_injective {a b : W} (ha : Binary a) (hb : Binary b)
    {k n : Nat} (e : packBits a k n = packBits b k n) :
    ∀ i, i < n → a (k+i) = b (k+i) := by
  induction n generalizing k with
  | zero => omega
  | succ n ih =>
    rw [packBits, packBits] at e
    have ra := pack_range ha (k+1) n
    have rb := pack_range hb (k+1) n
    have h : a k = b k := by
      rcases ha k with x|x <;> rcases hb k with y|y <;>
        rw [x,y] at e <;> simp only [Int.mul_one, Int.mul_zero] at e <;> omega
    rw [h] at e
    intro i hi
    cases i with
    | zero => exact h
    | succ i =>
      rw [show k+i.succ = k+1+i by omega]
      exact ih (Int.add_left_cancel e) i (by omega)

theorem words_determine_bits {a b : W} (ha : Binary a) (hb : Binary b)
    (e : ∀ u, u < 4 → packBits a (128*u) 128 = packBits b (128*u) 128) :
    ∀ i, i < 512 → a i = b i := by
  intro i hi
  have v := pack_injective ha hb (e (i/128) (by omega)) (i%128) (by omega)
  rwa [Nat.div_add_mod] at v

theorem eval_bits (w : W) (k n : Nat) :
    ev w ((List.range n).map fun i => (top (k+i), (2:Int)^(n-1-i))) =
      packBits (fun j => w (top j)) k n := by
  induction n generalizing k with
  | zero => rfl
  | succ n ih =>
    rw [List.range_succ_eq_map, List.map_cons, ev_cons, packBits, List.map_map]
    simp only [Function.comp_def, Nat.add_sub_cancel, Nat.sub_zero, Nat.add_zero]
    rw [← ih]
    cases n with
    | zero => rfl
    | succ n =>
      congr 2
      apply List.map_congr_left
      intro i _
      simp only [show k + i.succ = k+1+i by omega, Nat.succ_sub_succ_eq_sub, Nat.sub_zero]

theorem pack_agrees {a b : W} {k n : Nat} (agree : ∀ i, i < 512 → a i = b i)
    (hk : k+n ≤ 512) : packBits a k n = packBits b k n := by
  induction n generalizing k with
  | zero => rfl
  | succ n ih =>
    rw [packBits, packBits, agree k (by omega), ih (k := k+1) (by omega)]

theorem outputs {w : W} {m : Net} {x : W}
    (can : Canonical w) (one : w 0 = 1) (rows : publicHash.holds w)
    (signs : ∀ i, i < 512 → w (top i) = bit m x i) :
    ∀ u, u < 4 → w (2+u) = hashWord m x u := by
  intro u hu
  have h := (assignment one).mp (rows u hu)
  have e : ev w (hashTerms u) = packBits (fun i => w (top i)) (128*u) 128 :=
    eval_bits w (128*u) 128
  rw [e, pack_agrees signs (by omega)] at h
  have r := pack_range (bit_binary m x) (128*u) 128
  have : (2:Int)^128 < P := by decide
  exact h.exactOfBounds (can _) (by omega)

-- Independent little-endian definition of the public polynomial.
def coefficient (x : W) (i : Nat) :=
  sumAt (byteCount i) fun j => 256^j * x (31*i+j)

def polynomial (x : W) (r : Int) : Nat → Int
  | 0 => coefficient x 1585
  | n+1 => polynomial x r n * r + coefficient x (1584-n)

def publicY (x : W) (r : Int) := polynomial x r 1585 % P

theorem chunk_value (w : W) (i : Nat) :
    ev w (digits (pixel (31*i)) (byteCount i) 256 1) = coefficient (pixelVal w) i := by
  unfold digits coefficient sumAt
  generalize List.range (byteCount i) = l
  induction l with
  | nil => rfl
  | cons j l ih =>
    rw [List.map_cons, ev_cons, ih, List.map_cons, List.sum_cons, Int.one_mul]
    simp [pixelVal,pixel,Nat.add_assoc]

theorem y_correct {w : W} (can : Canonical w) (one : w 0 = 1)
    (chunks : packing.holds w) (steps : horner.holds w) :
    w 1 = publicY (pixelVal w) (w 6) := by
  have c : ∀ i, i < 1586 → w (chunk i) ≡ₚ coefficient (pixelVal w) i := by
    intro i hi
    have h := (assignment one).mp (chunks i hi)
    rwa [chunk_value] at h
  have run : ∀ n, n ≤ 1585 → w (acc n) ≡ₚ polynomial (pixelVal w) (w 6) n := by
    intro n hn
    induction n with
    | zero => exact c 1585 (by decide)
    | succ n ih =>
      have h := steps n hn
      simp only [Row.holds,ev_wire,ev_cons,ev_nil,Int.one_mul,Int.neg_one_mul,
        Int.add_zero,← Int.sub_eq_add_neg] at h
      have t := h.symm.add (ModEq.refl (w (chunk (1584-n))))
      rw [Int.sub_add_cancel] at t
      rw [polynomial]
      exact t.trans (((ih (by omega)).mul (.refl _)).add (c _ (by omega)))
  have v : w 1 ≡ₚ polynomial (pixelVal w) (w 6) 1585 := run 1585 (by decide)
  unfold ModEq at v
  rwa [Int.emod_eq_of_lt (can 1).1 (can 1).2] at v

end VePS

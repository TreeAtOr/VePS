import VePS.Inference
import VePS.Lookup

namespace VePS

theorem digits_bound {w : W} {start n : Nat} {base f : Int}
    (hb : 0 < base) (hf : 0 < f)
    (h : ∀ i, i < n → 0 ≤ w (start+i) ∧ w (start+i) < base) :
    0 ≤ ev w (digits start n base f) ∧ ev w (digits start n base f) ≤ f*base^n - f := by
  induction n with
  | zero => simp [digits]
  | succ n ih =>
    have prev := ih fun i hi => h i (by omega)
    have v := h n (by omega)
    have pos : 0 < f * base^n := Int.mul_pos hf (Int.pow_pos hb)
    have lo := Int.mul_nonneg (Int.le_of_lt pos) v.1
    have hi := Int.mul_le_mul_of_nonneg_left (show w (start+n)+1 ≤ base by omega)
      (Int.le_of_lt pos)
    rw [Int.mul_add,Int.mul_one] at hi
    have e : digits start (n+1) base f = digits start n base f ++ [(start+n,f*base^n)] :=
      by simp [digits, List.range_succ]
    rw [e,ev_append,ev_cons,ev_nil,Int.pow_succ,← Int.mul_assoc]
    omega

theorem query_for_byte {i j : Nat} (hi : i < 512) (hj : j < 31) :
    query (49152 + 31*i+j) = firstByte i+j := by
  unfold query
  rw [ite_eq_right (by omega), show 49152+31*i+j-49152 = 31*i+j by omega,
      Nat.mul_add_div (by decide : 0 < 31), Nat.div_eq_of_lt hj, Nat.add_zero,
      Nat.mul_add_mod, Nat.mod_eq_of_lt hj]

theorem signed_bit {z lo hi t : Int}
    (range : z.natAbs < 2^252)
    (low : 0 ≤ lo ∧ lo ≤ 256^31 - 1)
    (high : 0 ≤ hi ∧ hi ≤ 2^248 * 2^4 - 2^248)
    (bt : t = 0 ∨ t = 1)
    (eq : lo + hi + 2^252 * t ≡ₚ z + 2^252) :
    t = sign z := by
  have ep : (2:Int)^253 < P := by decide
  have e := eq.exactOfBounds (by omega) (by omega)
  unfold sign
  split <;> omega

theorem top_correct {inv : Int → Int} (field : Inverses inv)
    {w : W} {m : Net} (one : w 0 = 1) (can : Canonical w)
    (rows : (head m).holds w) (bytes : ∀ i, i < 65024 → Byte (queries w i))
    {i : Nat} (hi : i < 512) {z : Int} (hz : w (lastZ i) ≡ₚ z)
    (bound : z.natAbs < 2^252) :
    w (top i) = sign z := by
  have bits : ∀ k, k < 5 → w (firstBit i+k) = 0 ∨ w (firstBit i+k) = 1 := by
    intro k hk
    have h := atGroup (f := fun i j =>
      if j = 0 then assign (lastZ i) (form false out₃ (m.dense i))
      else if j ≤ 5 then bitRow (firstBit i + (j-1))
      else ⟨reconstruction i,wire 0,[]⟩) (n := 512) (d := 7) rows i (k+1) hi (by omega)
    simp only [Nat.succ_ne_zero, ite_false, show k+1 ≤ 5 by omega, ite_true,
      Nat.add_sub_cancel] at h
    exact boolean field can one h
  have low := digits_bound (w := w) (start := firstByte i) (n := 31)
    (by decide : (0:Int) < 256) (by decide : (0:Int) < 1) (by
      intro j hj
      have h := bytes (49152+31*i+j) (by omega)
      rwa [queries,query_for_byte hi hj] at h)
  rw [Int.one_mul] at low
  have high := digits_bound (w := w) (start := firstBit i) (n := 4)
    (by decide : (0:Int) < 2) (by decide : (0:Int) < 2^248) (by
      intro k hk
      have := bits k (by omega)
      omega)
  have row : (Row.mk (reconstruction i) (wire 0) []).holds w :=
    atGroup (n := 512) (d := 7) (f := _) rows i 6 hi (by decide)
  simp only [Row.holds, reconstruction, ev_append, ev_cons, ev_nil, ev_wire, one,
    Int.mul_one, Int.add_zero, Int.neg_one_mul] at row
  apply signed_bit bound low high (bits 4 (by decide))
  have eq := row.add (ModEq.refl (w (lastZ i) + 2^252))
  rw [Int.zero_add] at eq
  apply ModEq.trans _ (hz.add (ModEq.refl _))
  apply ModEq.trans _ eq
  apply congrArg (fun z : Int => z % P)
  unfold top
  omega

end VePS

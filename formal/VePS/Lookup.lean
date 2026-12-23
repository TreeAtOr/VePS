import VePS.Layout

namespace VePS

theorem ev_append (w : W) (a b : LC) : ev w (a ++ b) = ev w a + ev w b := by
  induction a with
  | nil => simp
  | cons t ts ih =>
    obtain ⟨i,k⟩ := t
    rw [List.cons_append,ev_cons,ih,ev_cons,Int.add_assoc]

theorem cancel {inv : Int → Int} (field : Inverses inv) {a x y : Int}
    (nz : ¬ a ≡ₚ 0) (h : a * x ≡ₚ y) : x ≡ₚ y * inv a := by
  have e := (field a nz).mul (ModEq.refl x)
  rw [Int.one_mul, Int.mul_right_comm] at e
  exact e.symm.trans (h.mul (.refl _))

theorem boolean {inv : Int → Int} (field : Inverses inv)
    {w : W} (can : Canonical w) (one : w 0 = 1) {v : Nat}
    (h : (bitRow v).holds w) : w v = 0 ∨ w v = 1 := by
  have : 1 < P := by decide
  simp [bitRow, Row.holds,one,← Int.sub_eq_add_neg] at h
  by_cases z : w v ≡ₚ 0
  · exact Or.inl (z.exactOfBounds (can _) (by omega))
  · have e := cancel field z h
    rw [Int.zero_mul] at e
    have e' := e.add (ModEq.refl 1)
    rw [Int.sub_add_cancel, Int.zero_add] at e'
    exact Or.inr (e'.exactOfBounds (can _) (by omega))

def sumAt (n : Nat) (f : W) : Int := ((List.range n).map f).sum

theorem sum_mod {n : Nat} {w f : W} {id : Nat → Nat}
    (h : ∀ i, i < n → w (id i) ≡ₚ f i) (k : Int) :
    ev w (sumTerms n id k) ≡ₚ k * sumAt n f := by
  unfold sumTerms sumAt
  have aux (l : List Nat) (hh : ∀ i ∈ l, w (id i) ≡ₚ f i) :
      ev w (l.map fun i => (id i,k)) ≡ₚ k * (l.map f).sum := by
    induction l with
    | nil => simp; rfl
    | cons i l ih =>
      rw [List.map_cons, ev_cons, List.map_cons, List.sum_cons, Int.mul_add]
      exact ((ModEq.refl k).mul (hh i (by simp))).add
        (ih fun j hj => hh _ (List.mem_cons_of_mem _ hj))
  exact aux _ fun i hi => h i (List.mem_range.mp hi)

-- This equation involves only phase-one data and the challenge. No inverse
-- witnesses or post-challenge wires occur here.
def FractionMatch (inv : Int → Int) (q m : W) (beta : Int) : Prop :=
  sumAt 65024 (fun i => inv (beta - q i)) ≡ₚ
    sumAt 256 (fun j => m j * inv (beta - j))

def FalsePass (inv : Int → Int) (q m : W) (beta : Int) : Prop :=
  FractionMatch inv q m beta ∧ ∃ i, i < 65024 ∧ ¬ Byte (q i)

def queries (w : W) : W := fun i => w (query i)
def counts (w : W) : W := fun i => w (histogram i)

theorem lookup_identity {inv : Int → Int} (field : Inverses inv)
    {w : W} (one : w 0 = 1) (can : Canonical w) (beta : 256 ≤ w 7)
    (sat : lookup.holds w) :
    FractionMatch inv (queries w) (counts w) (w 7) ∧ sumAt 256 (counts w) ≡ₚ 65024 := by
  obtain ⟨qs,ms,eq,total⟩ := sat
  have hq : ∀ i, i < 65024 → w (invWire i) ≡ₚ inv (w 7 - queries w i) := by
    intro i hi
    have h := qs i hi
    simp [Row.holds,one,← Int.sub_eq_add_neg] at h
    have nz : ¬ (w 7 - w (query i)) ≡ₚ 0 := by
      intro z
      have e := (z.mul (ModEq.refl (w (invWire i)))).symm.trans h
      rw [Int.zero_mul] at e
      exact (by unfold ModEq; decide : ¬ (0 : Int) ≡ₚ 1) e
    simpa [queries] using cancel field nz h
  have hm : ∀ j, j < 256 →
      w (tableWire j) ≡ₚ counts w j * inv (w 7 - j) := by
    intro j hj
    have h := ms j hj
    simp [Row.holds,one,← Int.sub_eq_add_neg] at h
    have nz : ¬ (w 7 - j) ≡ₚ 0 := by
      have h7 := can 7
      intro z
      have := z.exactOfBounds (by omega) (by omega)
      omega
    exact cancel field nz h
  have balance : (sumRow.holds w) := eq 0 (by decide)
  have size : (totalRow.holds w) := total 0 (by decide)
  simp only [sumRow,totalRow,Row.holds,ev_append,ev_cons,ev_wire,ev_nil,one,
    Int.mul_one] at balance size
  have sums := (sum_mod hq 1).add (sum_mod hm (-1))
  rw [Int.one_mul, Int.neg_one_mul, ← Int.sub_eq_add_neg] at sums
  have hist := sum_mod (w := w) (id := histogram) (f := counts w) (n := 256)
    (fun _ _ => ModEq.refl _) 1
  rw [Int.one_mul] at hist
  constructor
  · apply Int.emod_eq_emod_iff_emod_sub_eq_zero.mpr
    simpa only [ModEq, Int.zero_emod] using sums.symm.trans balance
  · apply hist.symm.trans
    have h := size.add (ModEq.refl 65024)
    rw [Int.zero_add] at h
    rw [show (-65024 : Int) + ev w (sumTerms 256 histogram 1) + 65024 =
      ev w (sumTerms 256 histogram 1) by omega] at h
    exact h

theorem query_bytes {inv : Int → Int} (field : Inverses inv) {w : W}
    (one : w 0 = 1) (can : Canonical w) (beta : 256 ≤ w 7) (sat : lookup.holds w)
    (good : ¬ FalsePass inv (queries w) (counts w) (w 7)) :
    ∀ i, i < 65024 → Byte (queries w i) := by
  intro i hi
  apply Classical.byContradiction
  intro bad
  exact good ⟨(lookup_identity field one can beta sat).1,i,hi,bad⟩

end VePS

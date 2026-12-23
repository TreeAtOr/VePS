import VePS.Lookup

/-! A finite root bound for a logarithmic derivative, using elimination
rather than a polynomial library. All poles except one may repeat. -/
namespace VePS

theorem diff_ne {x y : Int} (h : ¬ x ≡ₚ y) : ¬ (x-y) ≡ₚ 0 := by
  intro e
  apply h
  exact Int.emod_eq_emod_iff_emod_sub_eq_zero.mpr (by simpa only [ModEq, Int.zero_emod] using e)

theorem nonzero_mul {inv : Int → Int} (field : Inverses inv) {x y : Int}
    (hx : ¬ x ≡ₚ 0) (hy : ¬ y ≡ₚ 0) : ¬ (x*y) ≡ₚ 0 := by
  intro h
  have e := cancel field hx h
  rw [Int.zero_mul] at e
  exact hy e

theorem nonzero_inv {inv : Int → Int} (field : Inverses inv) {x : Int}
    (hx : ¬ x ≡ₚ 0) : ¬ inv x ≡ₚ 0 := by
  intro h
  have v := ((ModEq.refl x).mul h).symm.trans (field x hx)
  rw [Int.mul_zero] at v
  exact (by unfold ModEq; decide : ¬ (0:Int) ≡ₚ 1) v

abbrev Fraction := Int × Int
def evaluate (inv : Int → Int) (b : Int) (ts : List Fraction) : Int :=
  (ts.map fun (x,k) => k * inv (b-x)).sum
def Regular (b : Int) (ts : List Fraction) :=
  ∀ t ∈ ts, ¬ b ≡ₚ t.1
def Roots (inv : Int → Int) (ts : List Fraction) (bs : List Int) :=
  ∀ b ∈ bs, Regular b ts ∧ evaluate inv b ts ≡ₚ 0
def Distinct (bs : List Int) := bs.Pairwise fun b z => ¬ b ≡ₚ z

def eliminate (inv : Int → Int) (p z : Int) (t : Fraction) : Fraction :=
  (t.1, t.2 * (p-t.1) * inv (z-t.1))

-- Subtract evaluations at b and z after multiplying by their distances
-- from p. Every pole equal to p disappears, even in the presence of ties.
theorem eliminate_one {inv : Int → Int} (field : Inverses inv)
    (p z b x k : Int) (hz : ¬ z ≡ₚ x) (hb : ¬ b ≡ₚ x) :
    (b-p)*(k*inv (b-x)) - (z-p)*(k*inv (z-x)) ≡ₚ
      (b-z)*(k*(p-x)*inv (z-x)*inv (b-x)) := by
  have left := (ModEq.refl ((b-p)*(k*inv (b-x)))).mul (field _ (diff_ne hz))
  have right := (ModEq.refl ((z-p)*(k*inv (z-x)))).mul (field _ (diff_ne hb))
  rw [Int.mul_one] at left right
  apply (left.sub right).symm.trans
  apply congrArg (fun v : Int => v % P)
  grind

theorem eliminate_list {inv : Int → Int} (field : Inverses inv)
    (p z b : Int) (ts : List Fraction) (hz : Regular z ts) (hb : Regular b ts) :
    (b-p)*evaluate inv b ts - (z-p)*evaluate inv z ts ≡ₚ
      (b-z)*evaluate inv b (ts.map (eliminate inv p z)) := by
  induction ts with
  | nil => simp [evaluate]; rfl
  | cons t ts ih =>
    obtain ⟨x,k⟩ := t
    have e := eliminate_one field p z b x k (hz (x,k) (by simp)) (hb (x,k) (by simp))
    have v := ih (fun i hi => hz i (List.mem_cons_of_mem _ hi))
      (fun i hi => hb i (List.mem_cons_of_mem _ hi))
    have a := e.add v
    rw [← Int.mul_add] at a
    simp only [evaluate,List.map_cons,List.sum_cons,eliminate] at a ⊢
    apply ModEq.trans _ a
    apply congrArg (fun v : Int => v % P)
    grind

theorem root_count {inv : Int → Int} (field : Inverses inv)
    (ts : List Fraction) (a c : Int)
    (isolated : Regular a ts) (nonzero : ¬ c ≡ₚ 0)
    (bs : List Int) (diff : Distinct bs) (roots : Roots inv ((a,c)::ts) bs) :
    bs.length ≤ ts.length := by
  suffices aux : ∀ n : Nat, ∀ l : List Fraction, l.length = n → Regular a l → ∀ v, ¬ v ≡ₚ 0 →
      ∀ zs, Distinct zs → Roots inv ((a,v)::l) zs → zs.length ≤ n from
    aux _ ts rfl isolated c nonzero bs diff roots
  clear roots diff bs nonzero isolated ts c
  intro n
  induction n with
  | zero =>
    intro ts len isolated c nonzero bs diff roots
    have ht : ts = [] := by simpa using len
    subst ts
    cases bs with
    | nil => exact Nat.le_refl _
    | cons b bs =>
      have h := roots b (by simp)
      have v := nonzero_inv field (diff_ne (h.1 (a,c) (by simp)))
      exact False.elim (nonzero_mul field nonzero v (by simpa [evaluate] using h.2))
  | succ n ih =>
    intro tail len isolated c nonzero bs diff roots
    cases tail with
    | nil => simp at len
    | cons t ts =>
      have len' : ts.length = n := by simpa using len
      obtain ⟨p,k⟩ := t
      cases bs with
      | nil => simp
      | cons z bs =>
        obtain ⟨fresh,rest⟩ := List.pairwise_cons.mp diff
        obtain ⟨rz,ez⟩ := roots z (by simp)
        have nextC := nonzero_mul field
          (nonzero_mul field nonzero (diff_ne (fun h => isolated (p,k) (by simp) h.symm)))
          (nonzero_inv field (diff_ne (rz (a,c) (by simp))))
        let more := ts.map (eliminate inv p z)
        have sep : Regular a more := by
          intro u hu
          obtain ⟨v,hv,rfl⟩ := List.mem_map.mp hu
          exact isolated v (by simp [hv])
        have rs : Roots inv ((a,c*(p-a)*inv (z-a))::more) bs := by
          intro b hb
          obtain ⟨rb,eb⟩ := roots b (List.mem_cons_of_mem _ hb)
          constructor
          · intro u hu
            rcases List.mem_cons.mp hu with rfl | hu
            · exact rb (a,c) (by simp)
            obtain ⟨v,hv,rfl⟩ := List.mem_map.mp hu
            exact rb v (by simp [hv])
          · have e := eliminate_list field p z b _ rz rb
            have zero := e.symm.trans (((ModEq.refl _).mul eb).sub ((ModEq.refl _).mul ez))
            rw [Int.mul_zero,Int.mul_zero,Int.sub_zero] at zero
            have nz : ¬ b ≡ₚ z := fun h => fresh b hb h.symm
            have reduced := cancel field (diff_ne nz) zero
            simpa [evaluate,eliminate,more] using reduced
        have count := ih more (by simp [more,len']) sep _ nextC bs rest rs
        exact Nat.succ_le_succ count

end VePS

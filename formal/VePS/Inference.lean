import VePS.Layout

namespace VePS

-- Each stage is related modulo P to an unbounded integer evaluation.
def Agrees (n : Nat) (w : W) (src : Nat → Nat) (x : W) :=
  ∀ i, i < n → w (src i) ≡ₚ x i

theorem affineTerms {n : Nat} {w x : W} {src : Nat → Nat}
    (hx : Agrees n w src x) (first : Bool) (ts : LC)
    (bound : ∀ t ∈ ts, t.1 < n) :
    offset first ts + ev w (ts.map fun (j,k) => (src j, if first then 2*k else k))
      ≡ₚ ev (fun j => center first (x j)) ts := by
  induction ts with
  | nil => cases first <;> simp [offset]
           all_goals rfl
  | cons t ts ih =>
    obtain ⟨i,k⟩ := t
    have e := ih fun u hu => bound u (List.mem_cons_of_mem _ hu)
    have v := hx i (bound (i,k) (by simp))
    cases first
    · simpa [offset,center] using ((ModEq.refl k).mul v).add e
    · have h := ((((ModEq.refl 2).mul v).sub (ModEq.refl 255)))
      have a := ((ModEq.refl k).mul h).add e
      simp only [offset, ite_true, List.map_cons, ev_cons, center] at a ⊢
      refine ModEq.trans (b := _) ?_ a
      apply congrArg (fun z : Int => z % P)
      grind

theorem form_eq {n : Nat} {w x : W} {src : Nat → Nat} {a : Affine}
    (one : w 0 = 1) (hx : Agrees n w src x) (ok : fanOK n a = true)
    (first : Bool) (s : Int) :
    ev w (form first src a s) ≡ₚ dot first x a + s := by
  simp only [fanOK, List.all_eq_true, decide_eq_true_eq] at ok
  have e := ((ModEq.refl a.bias).add (affineTerms hx first a.taps ok)).add (ModEq.refl s)
  simp only [form, ev_cons, one, Int.mul_one, dot] at e ⊢
  refine ModEq.trans (b := _) ?_ e
  apply congrArg (fun z : Int => z % P)
  omega

theorem first_agrees {w : W} {m : Net} {b : Bound}
    (one : w 0 = 1) (rows : (convOne m).holds w)
    (ok : layerOK 49152 65536 m.first s₁ initial b = true) :
    Agrees 65536 w out₁ (layer₁ m (pixelVal w)) := by
  simp only [layerOK, List.all_eq_true, List.mem_range, Bool.and_eq_true] at ok
  intro i hi
  have hx : Agrees 49152 w pixel (pixelVal w) := fun _ _ => ModEq.refl _
  have f := form_eq one hx (ok i hi).1 true
  have v := rows i hi
  simp only [Row.holds,ev_wire] at v
  apply v.symm.trans
  simpa only [Int.add_zero,layer₁,hidden] using (f 0).mul (f s₁)

theorem next_agrees {w x : W} {src pre out : Nat → Nat}
    {l : Layer} {prev n : Nat} {s : Int} {b next : Bound}
    (one : w 0 = 1) (hx : Agrees prev w src x)
    (rows : (convPair n s src pre out l).holds w)
    (ok : layerOK prev n l s b next = true) :
    Agrees n w out (hidden false s l x) := by
  simp only [layerOK, List.all_eq_true, List.mem_range, Bool.and_eq_true] at ok
  intro i hi
  have z : w (pre i) ≡ₚ dot false x (l i) := by
    have row : (assign (pre i) (form false src (l i))).holds w :=
      atGroup rows i 0 hi (by decide)
    apply ((assignment one).mp row).trans
    simpa only [Int.add_zero] using form_eq one hx (ok i hi).1 false 0
  have a : (Row.mk (wire (pre i)) [(pre i,1),(0,s)] (wire (out i))).holds w :=
    atGroup rows i 1 hi (by decide)
  simp [Row.holds, one] at a
  exact a.symm.trans (z.mul (z.add (.refl s)))

theorem dense_agrees {w : W} {m : Net} {b : Limits}
    (one : w 0 = 1) (rows : (circuit m).holds w)
    (ok : boundsOK m b = true) :
    Agrees 512 w lastZ (logit m (pixelVal w)) := by
  simp only [boundsOK, Bool.and_eq_true, List.all_eq_true, List.mem_range] at ok
  obtain ⟨_,_,a,b',c,d,_⟩ := rows
  have ha := first_agrees (m := m) one a ok.1.1.1
  have hb := next_agrees one ha b' ok.1.1.2
  have hc := next_agrees one hb c ok.1.2
  intro i hi
  have row : (assign (lastZ i) (form false out₃ (m.dense i))).holds w :=
    atGroup d i 0 hi (by decide)
  apply ((assignment one).mp row).trans
  simpa only [Int.add_zero,logit,layer₃,layer₂,hidden] using form_eq one hc (ok.2 i hi).1 false 0

end VePS

import VePS.Statement
import VePS.Roots

namespace VePS

-- Combine every occurrence of an out-of-table value into one fraction.
-- Repetitions cannot cancel: its multiplicity is strictly between 0 and P.
def other (q : W) (x : Int) (l : List Nat) : List Fraction :=
  (l.filter (fun i => q i != x)).map fun i => (q i,1)
def hits (q : W) (x : Int) (l : List Nat) :=
  (l.filter (fun i => q i == x)).length
def table (m : W) (l : List Nat) : List Fraction :=
  l.map fun (j : Nat) => ((j : Int),-m j)

theorem split_length (q : W) (x : Int) (l : List Nat) :
    hits q x l + (other q x l).length = l.length := by
  induction l with
  | nil => rfl
  | cons i l ih =>
    unfold hits other at *
    by_cases h : q i = x <;> simp [h] at ih ⊢ <;> omega

theorem split_value (inv : Int → Int) (q : W) (x b : Int) (l : List Nat) :
    (l.map (fun i => inv (b-q i))).sum =
    (hits q x l : Int) * inv (b-x) + evaluate inv b (other q x l) := by
  induction l with
  | nil => simp [hits,other,evaluate]
  | cons i l ih =>
    rw [List.map_cons,List.sum_cons,ih]
    unfold hits other evaluate
    by_cases h : q i = x <;> simp [h] <;> grind

theorem table_value (inv : Int → Int) (m : W) (b : Int) (l : List Nat) :
    evaluate inv b (table m l) = -(l.map fun j => m j * inv (b-j)).sum := by
  induction l with
  | nil => simp [table,evaluate]
  | cons i l ih =>
    unfold table evaluate at *
    rw [List.map_cons,List.map_cons,List.sum_cons,ih,List.map_cons,List.sum_cons]
    simp [Int.neg_mul]; omega

theorem isolate {inv : Int → Int} {q m : W} {b x : Int}
    (eq : FractionMatch inv q m b) :
    evaluate inv b ((x,hits q x (List.range 65024)) ::
      (other q x (List.range 65024) ++ table m (List.range 256))) ≡ₚ 0 := by
  unfold FractionMatch sumAt at eq
  rw [split_value inv q x] at eq
  have v := eq.sub (ModEq.refl ((List.range 256).map fun j => m j * inv (b-j)).sum)
  rw [Int.sub_self,Int.sub_eq_add_neg,← table_value,Int.add_assoc] at v
  simpa only [evaluate,List.map_cons,List.map_append,List.sum_cons,List.sum_append] using v

theorem regular_other {b x : Int} {q : W}
    (h : ∀ i, i < 65024 → ¬ b ≡ₚ q i)
    (t : Fraction) (ht : t ∈ other q x (List.range 65024)) :
    ¬ b ≡ₚ t.1 := by
  obtain ⟨i,hi,rfl⟩ := List.mem_map.mp ht
  exact h i (List.mem_range.mp (List.mem_filter.mp hi).1)

theorem regular_table {b : Int} {m : W} (lo : 256 ≤ b) (hi : b < P)
    (t : Fraction) (ht : t ∈ table m (List.range 256)) :
    ¬ b ≡ₚ t.1 := by
  obtain ⟨j,hj,rfl⟩ := List.mem_map.mp ht
  have := List.mem_range.mp hj
  intro e
  have bad : b = (j : Int) := e.exactOfBounds (by omega) (by omega)
  omega

-- This is a count for one fixed phase vector, not a bound for an adaptive
-- prover making multiple transcript queries. Distinctness is modulo P.
theorem exceptional_count {inv : Int → Int} (field : Inverses inv)
    (phase : W) (bs : List Int) (diff : Distinct bs)
    (bad : ∀ b ∈ bs, Exceptional inv phase b) :
    bs.length ≤ 65279 := by
  cases bs with
  | nil => simp
  | cons b bs =>
    obtain ⟨⟨_,i,hi,out⟩,can,_⟩ := bad b (by simp)
    let x := phase i
    have xpos : 256 ≤ x := by
      have := (can i hi).1
      unfold Byte at out
      unfold x
      omega
    have xmax : x < P := (can i hi).2.1
    let m : W := fun j => phase (65024+j)
    let c := hits phase x (List.range 65024)
    let ts := other phase x (List.range 65024) ++ table m (List.range 256)
    have pos : 0 < c := by
      apply List.length_pos_of_mem (a := i)
      exact List.mem_filter.mpr ⟨List.mem_range.mpr hi, by simp [x]⟩
    have len : c + ts.length = 65280 := by
      have l := split_length phase x (List.range 65024)
      rw [List.length_range] at l
      unfold ts c
      rw [List.length_append,table,List.length_map,List.length_range]
      omega
    have nz : ¬ (c : Int) ≡ₚ 0 := by
      intro e
      have : (65280 : Int) < P := by decide
      have := e.exactOfBounds (by omega) (by omega)
      omega
    have sep : Regular x ts := by
      intro t ht
      rcases List.mem_append.mp ht with h|h
      · obtain ⟨j,hj,rfl⟩ := List.mem_map.mp h
        obtain ⟨r,n⟩ := List.mem_filter.mp hj
        have v := can j (List.mem_range.mp r)
        intro e
        have eq : x = phase j := e.exactOfBounds (by omega) ⟨v.1,v.2.1⟩
        simp [eq] at n
      · exact regular_table xpos xmax _ h
    have rs : Roots inv ((x,c)::ts) (b::bs) := by
      intro z hz
      obtain ⟨⟨eq,_⟩,safe,lo,hi'⟩ := bad z hz
      refine ⟨?_,isolate (x := x) eq⟩
      intro t ht
      rcases List.mem_cons.mp ht with rfl|ht
      · exact (safe i hi).2.2
      rcases List.mem_append.mp ht with h|h
      · exact regular_other (fun j hj => (safe j hj).2.2) _ h
      · exact regular_table lo hi' _ h
    exact Nat.le_trans (root_count field ts x c sep nz _ diff rs) (by omega)

end VePS

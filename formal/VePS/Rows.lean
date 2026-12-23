import Std

/-! R1CS semantics. Wires are represented by integers, equations by congruences.
The only field property used beyond modular arithmetic is named explicitly. -/
namespace VePS

def P : Int := 21888242871839275222246405745257275088548364400416034343698204186575808495617
def ModEq (a b : Int) : Prop := a % P = b % P
infix:50 " ≡ₚ " => ModEq

namespace ModEq
variable {a b c d : Int}
@[refl] theorem refl (x : Int) : x ≡ₚ x := rfl
@[symm] theorem symm (h : a ≡ₚ b) : b ≡ₚ a := Eq.symm h
theorem trans (h : a ≡ₚ b) (g : b ≡ₚ c) : a ≡ₚ c := Eq.trans h g
theorem add (h : a ≡ₚ b) (g : c ≡ₚ d) : a + c ≡ₚ b + d := by
  unfold ModEq at *
  rw [Int.add_emod, h, g, ← Int.add_emod]
theorem mul (h : a ≡ₚ b) (g : c ≡ₚ d) : a * c ≡ₚ b * d := by
  unfold ModEq at *
  rw [Int.mul_emod, h, g, ← Int.mul_emod]
theorem sub (h : a ≡ₚ b) (g : c ≡ₚ d) : a - c ≡ₚ b - d := by
  unfold ModEq at *
  rw [Int.sub_emod, h, g, ← Int.sub_emod]
theorem unmod (x : Int) : x % P ≡ₚ x := Int.emod_emod _ _
theorem exactOfBounds (h : a ≡ₚ b) (ha : 0 ≤ a ∧ a < P) (hb : 0 ≤ b ∧ b < P) :
    a = b := by
  unfold ModEq at h
  rwa [Int.emod_eq_of_lt ha.1 ha.2, Int.emod_eq_of_lt hb.1 hb.2] at h
end ModEq

abbrev W := Nat → Int
def Canonical (w : W) := ∀ i, 0 ≤ w i ∧ w i < P
def Byte (x : Int) := 0 ≤ x ∧ x < 256
def Inverses (inv : Int → Int) := ∀ a, ¬ (a ≡ₚ 0) → a * inv a ≡ₚ 1

abbrev LC := List (Nat × Int)
def wire (i : Nat) : LC := [(i, 1)]
def ev (w : W) (l : LC) : Int := l.foldr (fun t v => t.2 * w t.1 + v) 0
@[simp] theorem ev_nil (w : W) : ev w [] = 0 := rfl
@[simp] theorem ev_cons (w : W) (i : Nat) (k : Int) (ts : LC) :
    ev w ((i,k) :: ts) = k * w i + ev w ts := rfl
@[simp] theorem ev_wire (w : W) (i : Nat) : ev w (wire i) = w i := by simp [wire]

structure Row where
  a : LC
  b : LC
  c : LC
  deriving BEq, ReflBEq, LawfulBEq, Inhabited

def Row.holds (w : W) (r : Row) := ev w r.a * ev w r.b ≡ₚ ev w r.c
def assign (v : Nat) (e : LC) : Row := ⟨e, wire 0, wire v⟩
theorem assignment {w : W} (one : w 0 = 1) {v : Nat} {e : LC} :
    (assign v e).holds w ↔ w v ≡ₚ ev w e := by
  simp only [assign, Row.holds, ev_wire, one, Int.mul_one]
  exact ⟨ModEq.symm, ModEq.symm⟩

-- gnark omits zero coefficients and stores the other coefficients as residues.
def clean (l : LC) : LC := l.filterMap fun (i,k) =>
  if k % P = 0 then none else some (i,k % P)
def Row.cleanRow (r : Row) : Row := ⟨clean r.a, clean r.b, clean r.c⟩

theorem clean_ok (w : W) (l : LC) : ev w (clean l) ≡ₚ ev w l := by
  induction l with
  | nil => rfl
  | cons t ts ih =>
    obtain ⟨i,k⟩ := t
    have e := ((ModEq.unmod k).mul (ModEq.refl (w i))).add ih
    by_cases h : k % P = 0
    · simp [clean, h] at e ⊢
      exact e
    · simpa [clean, h] using e

theorem clean_sound (w : W) (r : Row) (h : r.cleanRow.holds w) : r.holds w :=
  ((clean_ok w r.a).mul (clean_ok w r.b)).symm.trans (h.trans (clean_ok w r.c))

inductive Spec where
  | block (n : Nat) (row : Nat → Row)
  | seq (l r : Spec)
infixr:60 " ++ₛ " => Spec.seq

def Spec.size : Spec → Nat
  | .block n _ => n
  | .seq l r => l.size + r.size

def Spec.holds (w : W) : Spec → Prop
  | .block n f => ∀ i, i < n → (f i).holds w
  | .seq l r => l.holds w ∧ r.holds w

def Spec.check (rows : Nat → Row) (start : Nat) : Spec → Bool
  | .block n f => (List.range n).all fun i => rows (start+i) == (f i).cleanRow
  | .seq l r => l.check rows start && r.check rows (start+l.size)

-- This is the very comparison executed on the decoded gnark matrix.
theorem Spec.transfer {rows : Nat → Row} {w : W} (s : Spec) (start : Nat)
    (ok : s.check rows start = true)
    (sat : ∀ i, i < s.size → (rows (start+i)).holds w) : s.holds w := by
  induction s generalizing start with
  | block n f =>
    simp only [check, List.all_eq_true, List.mem_range, beq_iff_eq] at ok
    intro i hi
    have e := sat i hi
    rw [ok i hi] at e
    exact clean_sound _ _ e
  | seq l r ih jh =>
    simp only [check, Bool.and_eq_true] at ok
    simp only [size] at sat
    refine ⟨ih start ok.1 (fun i hi => sat i (by omega)), jh _ ok.2 ?_⟩
    intro i hi
    rw [Nat.add_assoc]
    exact sat _ (by omega)

end VePS

import VePS.Outputs

namespace VePS

-- One wire is constant. These are the seven remaining public field elements.
structure Public where
  y : Int
  word : W
  r : Int
  beta : Int

def Binds (s : Public) (w : W) :=
  s.y = w 1 ∧ (∀ i, i < 4 → s.word i = w (2+i)) ∧ s.r = w 6 ∧ s.beta = w 7

def Image (x : W) := ∀ i, i < 49152 → Byte (x i)
def Computes (m : Net) (s : Public) (x : W) :=
  Image x ∧ (∀ i, i < 4 → s.word i = hashWord m x i) ∧ s.y = publicY x s.r

def Opens (a : Matrix) (w phase : W) :=
  ∀ i, i < 65281 → w (a.phase i) = phase i

-- Only pre-challenge values appear in this predicate.
def Exceptional (inv : Int → Int) (phase : W) (beta : Int) :=
  FalsePass inv phase (fun j => phase (65024+j)) beta ∧
  (∀ i, i < 65024 → 0 ≤ phase i ∧ phase i < P ∧ ¬ beta ≡ₚ phase i) ∧
  256 ≤ beta ∧ beta < P

theorem phase_identity {inv : Int → Int} {w phase : W} {a : Matrix}
    (layout : ∀ i, i < 65281 → a.phase i = committed i)
    (link : Opens a w phase) (one : w 0 = 1) (can : Canonical w)
    (beta : 256 ≤ w 7) (look : lookup.holds w)
    (bad : FalsePass inv (queries w) (counts w) (w 7)) :
    Exceptional inv phase (w 7) := by
  have q : ∀ i, i < 65024 → queries w i = phase i := by
    intro i hi
    have e := link i (by omega)
    rw [layout i (by omega)] at e
    simpa [committed,hi,queries] using e
  have m : ∀ j, j < 256 → counts w j = phase (65024+j) := by
    intro j hj
    have e := link (65024+j) (by omega)
    rw [layout _ (by omega)] at e
    simpa [committed,show ¬ 65024+j < 65024 by omega,
      show 65024+j < 65280 by omega,counts] using e
  obtain ⟨eq,i,hi,fail⟩ := bad
  refine ⟨⟨?_,i,hi,by rwa [← q i hi]⟩,?_,beta,(can 7).2⟩
  case refine_2 =>
    intro j hj
    rw [← q j hj]
    refine ⟨(can _).1,(can _).2,?_⟩
    intro same
    have e : (w 7 - w (query j)) * w (invWire j) ≡ₚ 1 := by
      have h := look.1 j hj
      simpa [Row.holds,one,← Int.sub_eq_add_neg] using h
    have eqw : w 7 = w (query j) := same.exactOfBounds (can _) (can _)
    rw [eqw,Int.sub_self,Int.zero_mul] at e
    exact (by unfold ModEq; decide : ¬ (0:Int) ≡ₚ 1) e
  have left : sumAt 65024 (fun i => inv (w 7 - queries w i)) =
      sumAt 65024 (fun i => inv (w 7 - phase i)) := by
    unfold sumAt
    apply congrArg List.sum
    exact List.map_congr_left fun j hj => by rw [q j (List.mem_range.mp hj)]
  have right : sumAt 256 (fun j => counts w j * inv (w 7 - j)) =
      sumAt 256 (fun j => phase (65024+j) * inv (w 7 - j)) := by
    unfold sumAt
    apply congrArg List.sum
    exact List.map_congr_left fun j hj => by rw [m j (List.mem_range.mp hj)]
  unfold FractionMatch at eq
  rwa [left,right] at eq

-- Universal over all assignments, not just witnesses returned by Prepare.
theorem circuit_sound {a : Matrix} {m : Net} {b : Limits} {w phase : W}
    {s : Public} {inv : Int → Int}
    (checked : audit a m b = true) (field : Inverses inv)
    (sat : Satisfies a w) (pub : Binds s w) (link : Opens a w phase)
    (beta : 256 ≤ s.beta) :
    Computes m s (pixelVal w) ∨ Exceptional inv phase s.beta := by
  obtain ⟨rows,limits,layout⟩ := transfer checked sat
  obtain ⟨can,one,_⟩ := sat
  obtain ⟨sy,sh,sr,sb⟩ := pub
  rw [sb] at beta ⊢
  have dense := dense_agrees one rows limits
  obtain ⟨_,chunks,_,_,_,last,pack,look,poly⟩ := rows
  by_cases bad : FalsePass inv (queries w) (counts w) (w 7)
  · exact Or.inr (phase_identity layout link one can beta look bad)
  left
  have bytes := query_bytes field one can beta look bad
  have pixels : Image (pixelVal w) := by
    intro i hi
    have h := bytes i (by omega)
    simpa [queries,query,hi,pixelVal] using h
  have bounds := logits_bounded limits pixels
  have signs : ∀ i, i < 512 → w (top i) = bit m (pixelVal w) i :=
    fun i hi => top_correct field one can last bytes hi (dense i hi) (bounds i hi)
  have words := outputs can one pack signs
  exact ⟨pixels, fun i hi => (sh i hi).trans (words i hi),
    by rw [sy,sr]; exact y_correct can one chunks poly⟩

-- Model one verification event. The executable verifier implements the
-- parser, transcript and backend outside Lean. Extraction is a hypothesis.
structure Event where
  statement : Public
  phase : W
  expectedR : Int
  expectedBeta : Int
  backendAccepted : Prop

def Accepted (e : Event) :=
  e.backendAccepted ∧ e.statement.r = e.expectedR ∧
  e.statement.beta = e.expectedBeta ∧ 256 ≤ e.expectedBeta

def Extracts (a : Matrix) (e : Event) :=
  e.backendAccepted → ∃ w, Satisfies a w ∧ Binds e.statement w ∧ Opens a w e.phase

theorem verified_claim {a : Matrix} {m : Net} {b : Limits} {e : Event} {inv : Int → Int}
    (checked : audit a m b = true) (field : Inverses inv)
    (backend : Extracts a e) (accepted : Accepted e)
    (ordinary : ¬ Exceptional inv e.phase e.expectedBeta) :
    ∃ x, Computes m e.statement x := by
  obtain ⟨w,sat,pub,link⟩ := backend accepted.1
  have eq := accepted.2.2.1
  have beta := accepted.2.2.2
  refine ⟨pixelVal w, ?_⟩
  exact (circuit_sound checked field sat pub link (eq.symm ▸ beta)).resolve_right
    (by rw [eq]; exact ordinary)

-- Distance is a local count, outside the proof. Only the first 512 bits matter.
def distance (a b : W) (n : Nat := 512) : Nat :=
  ((List.range n).filter fun i => a i != b i).length

theorem distance_range (a b : W) : distance a b ≤ 512 := by
  unfold distance
  exact Nat.le_trans (List.length_filter_le _ _) (by simp)

theorem distance_zero (a b : W) :
    distance a b = 0 ↔ ∀ i, i < 512 → a i = b i := by
  simp [distance,List.filter_eq_nil_iff]

theorem verified_distance {a : Matrix} {m : Net} {b : Limits} {e : Event} {inv : Int → Int}
    (checked : audit a m b = true) (field : Inverses inv)
    (backend : Extracts a e) (accepted : Accepted e)
    (ordinary : ¬ Exceptional inv e.phase e.expectedBeta)
    (reported reference : W) (binary : Binary reported)
    (decode : ∀ i, i < 4 → packBits reported (128*i) 128 = e.statement.word i) :
    ∃ x, Computes m e.statement x ∧
      distance reported reference = distance (bit m x) reference := by
  obtain ⟨x,h⟩ := verified_claim checked field backend accepted ordinary
  have agree := words_determine_bits binary (bit_binary m x)
    (fun i hi => (decode i hi).trans (h.2.1 i hi))
  refine ⟨x,h,?_⟩
  unfold distance
  apply congrArg List.length
  exact List.filter_congr fun i hi => by rw [agree i (List.mem_range.mp hi)]

end VePS

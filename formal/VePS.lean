import VePS.Bound
import VePS.Replay

namespace VePS

-- One phase held fixed across the list. No hypothesis that a lookup succeeds
-- or that the submitted pixels are bytes. No distribution on beta required.
theorem wrong_acceptance_count {a : Matrix} {m : Net} {b : Limits}
    {inv : Int → Int} (checked : audit a m b = true) (field : Inverses inv)
    (phase : W) (bs : List Int) (distinct : Distinct bs)
    (wrong : ∀ beta ∈ bs, ∃ e : Event,
      e.phase = phase ∧ e.expectedBeta = beta ∧ Extracts a e ∧ Accepted e ∧
      ¬ ∃ x, Computes m e.statement x) :
    bs.length ≤ 65279 := by
  apply exceptional_count field phase bs distinct
  intro beta hb
  obtain ⟨e,ep,eb,extract,ok,fail⟩ := wrong beta hb
  rw [← ep,← eb]
  exact Classical.byContradiction fun good =>
    fail (verified_claim checked field extract ok good)

-- Equality against an independently supplied code means equality of the
-- 512 output bits of this witness. It says nothing about image identity.
theorem exact_match {m : Net} {x expected : W} {s : Public}
    (correct : Computes m s x) (hb : Binary expected)
    (equalWords : ∀ i, i < 4 → packBits expected (128*i) 128 = s.word i) :
    ∀ i, i < 512 → expected i = bit m x i :=
  words_determine_bits hb (bit_binary m x)
    (fun i hi => (equalWords i hi).trans (correct.2.1 i hi))

-- A public reference may itself be the result of a second verified proof.
theorem verified_pair {a : Matrix} {m : Net} {b : Limits} {e f : Event}
    {inv : Int → Int} (checked : audit a m b = true) (field : Inverses inv)
    (leftBackend : Extracts a e) (leftAccepted : Accepted e)
    (leftGood : ¬ Exceptional inv e.phase e.expectedBeta)
    (rightBackend : Extracts a f) (rightAccepted : Accepted f)
    (rightGood : ¬ Exceptional inv f.phase f.expectedBeta)
    {u v : W} (hu : Binary u) (hv : Binary v)
    (du : ∀ i, i < 4 → packBits u (128*i) 128 = e.statement.word i)
    (dv : ∀ i, i < 4 → packBits v (128*i) 128 = f.statement.word i) :
    ∃ x y, Computes m e.statement x ∧ Computes m f.statement y ∧
      distance u v = distance (bit m x) (bit m y) := by
  obtain ⟨x,hx⟩ := verified_claim checked field leftBackend leftAccepted leftGood
  obtain ⟨y,hy⟩ := verified_claim checked field rightBackend rightAccepted rightGood
  refine ⟨x,y,hx,hy,?_⟩
  apply congrArg List.length
  apply List.filter_congr
  intro i hi
  have lt := List.mem_range.mp hi
  rw [exact_match hx hu du i lt,exact_match hy hv dv i lt]

theorem checked_profile {a : Matrix} {m : Net} {b : Limits}
    (checked : audit a m b = true) :
    (circuit m).size = 235883 ∧ a.count = 235883 ∧ a.publicCount = 8 ∧
    a.secretCount = 300644 ∧ a.internalCount = 2 ∧ a.commitment = 300652 ∧
    a.phaseCount = 65281 ∧ ∀ i, i < 65281 → a.phase i = committed i := by
  simp only [audit, profileOK, Bool.and_eq_true, beq_iff_eq,
    List.all_eq_true, List.mem_range] at checked
  obtain ⟨⟨⟨size,⟨⟨⟨⟨⟨⟨pub,secret⟩,internal⟩,point⟩,count⟩,num⟩,phase⟩⟩,_⟩,_⟩ := checked
  exact ⟨size.trans count,count,pub,secret,internal,point,num,phase⟩

end VePS

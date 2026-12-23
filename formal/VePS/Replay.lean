import VePS.Statement

/-! A concrete satisfying assignment is a separate check from universal soundness.
    The verifier checks the public test proof in Go. Only the arithmetic relation
    is replayed here, including both square equations with zero fillers. -/
namespace VePS

def sampleWires (values : Array Int) : W := fun i => values[i]?.getD 0 % P

def samplePublic (w : W) : Public := ⟨w 1, fun i => w (2+i), w 6, w 7⟩

def rowOK (w : W) (r : Row) :=
  (ev w r.a * ev w r.b) % P == ev w r.c % P

def replay (a : Matrix) (values : Array Int) :=
  let w := sampleWires values
  w 0 == 1 && decide (256 ≤ w 7) &&
  ((List.range 65024).all fun i => decide (queries w i < 256)) &&
  (List.range a.count).all fun i => rowOK w (a.rows i)

theorem replay_satisfies {a : Matrix} {v : Array Int} (ok : replay a v = true) :
    Satisfies a (sampleWires v) := by
  simp only [replay,Bool.and_eq_true,beq_iff_eq,List.all_eq_true,List.mem_range,rowOK] at ok
  refine ⟨?_,ok.1.1.1,ok.2⟩
  intro i
  exact ⟨Int.emod_nonneg _ (by decide : P ≠ 0), Int.emod_lt_of_pos _ (by decide : 0 < P)⟩

theorem replay_correct {a : Matrix} {v : Array Int} {m : Net} {b : Limits}
    {inv : Int → Int} (field : Inverses inv) (checked : audit a m b = true)
    (ok : replay a v = true) :
    Computes m (samplePublic (sampleWires v)) (pixelVal (sampleWires v)) := by
  let w := sampleWires v
  have sat := replay_satisfies ok
  have layout := (transfer checked sat).2.2
  simp only [replay,Bool.and_eq_true,beq_iff_eq,List.all_eq_true,List.mem_range,
    decide_eq_true_eq] at ok
  have binds : Binds (samplePublic w) w := ⟨rfl,fun _ _ => rfl,rfl,rfl⟩
  have link : Opens a w (fun i => w (a.phase i)) := fun _ _ => rfl
  apply (circuit_sound checked field sat binds link ok.1.1.2).resolve_right
  intro bad
  obtain ⟨i,hi,invalid⟩ := bad.1.2
  apply invalid
  change Byte (w (a.phase i))
  rw [layout i (by omega)]
  simp only [committed,hi,ite_true]
  exact ⟨(sat.1 _).1, ok.1.2 i hi⟩

end VePS

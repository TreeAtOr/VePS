import VePS
import Lean
#print axioms VePS.transfer
#print axioms VePS.logits_bounded
#print axioms VePS.lookup_identity
#print axioms VePS.circuit_sound
#print axioms VePS.exceptional_count
#print axioms VePS.wrong_acceptance_count
#print axioms VePS.verified_claim
#print axioms VePS.verified_distance
#print axioms VePS.verified_pair
#print axioms VePS.checked_profile
#print axioms VePS.exact_match
#print axioms VePS.distance_zero
#print axioms VePS.distance_range
#print axioms VePS.replay_satisfies
#print axioms VePS.replay_correct

-- Check the transitive dependencies of every VePS declaration, including
-- helpers which are not listed in the public report above.
open Lean in
run_cmd do
  let env ← getEnv
  let allow := [``propext, ``Classical.choice, ``Quot.sound]
  for (name, _) in env.constants.toList do
    if `VePS |>.isPrefixOf name then
      for ax in ← Lean.collectAxioms name do
        unless allow.contains ax do
          throwError "Unexpected axiom {ax} in {name}"

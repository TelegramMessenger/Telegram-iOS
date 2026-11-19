import Model.ChannelCost

/-! At most this many quiescent steps from a world (the liveness theorems', `Proofs/World/Liveness.lean`). -/

namespace Model

/-- The account's measure with its latent unit is at most `acctBound + 1`, and every account step adds at most `delta`
to the channel measure, which every channel step lowers: `(delta + 1) * (acctBound + 1) + chMeasure`. -/
def World.bound (w : World) : Nat := (w.delta + 1) * (w.acctBound + 1) + w.chMeasure

end Model

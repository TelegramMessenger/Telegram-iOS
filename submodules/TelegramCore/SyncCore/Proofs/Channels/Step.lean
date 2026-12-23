import SyncCore.Channels.Step

/-! The channel machine's token theorems: a result whose token no channel waits for changes nothing. -/

namespace SyncCore.Channels

/-- No channel waits for `t`. -/
def State.unknown (s : State H) (t : Token) : Prop := ∀ p ∈ s.channels, p.2.awaits t = false

theorem awaiting_none (s : State H) (t : Token) (h : s.unknown t) : s.awaiting t = none := by
  unfold State.awaiting
  rw [List.find?_eq_none]
  intro p hp
  simp [h p hp]

theorem answered_unknown (s : State H) (t : Token) (r : Request) (a : Answer H) (h : s.unknown t) :
    s.step (.answered t r a) = Stepped.none s := by
  simp [State.step, awaiting_none s t h]

theorem stateRead_unknown (s : State H) (t : Token) (st : Option ChannelState) (h : s.unknown t) :
    s.step (.stateRead t st) = Stepped.none s := by
  simp [State.step, awaiting_none s t h]

theorem committed_unknown (s : State H) (t : Token) (r : CommitResult) (h : s.unknown t) :
    s.step (.committed t r) = Stepped.none s := by
  simp [State.step, awaiting_none s t h]

theorem timerFired_unknown (s : State H) (t : Token) (h : s.unknown t) :
    s.step (.timerFired t) = Stepped.none s := by
  simp [State.step, awaiting_none s t h]

end SyncCore.Channels

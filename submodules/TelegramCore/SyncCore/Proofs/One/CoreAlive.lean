import Proofs.One.Records

/-! The app's core stops only on a kill (phase C4b.3b-2): history's machine runs only while it does. -/
open Model SyncCore
namespace Proofs
theorem feed_core (w : World) (x : Account.Input Unit) : (w.feed x).core.isSome = w.core.isSome := by
  unfold World.feed; split <;> simp_all
theorem chFeed_core (w : World) (x : Channels.Input Unit) : (w.chFeed x).core = w.core := by
  unfold World.chFeed; split <;> rfl
theorem extFeed_core (w : World) (x : Account.Input Unit) : (w.extFeed x).core = w.core := by
  unfold World.extFeed; split <;> rfl
theorem channelsStarted_core (w : World) : w.channelsStarted.core = w.core := by
  unfold World.channelsStarted; simp only; split <;> simp [chFeed_core]
theorem withChannelsOf_core (w v : World) : (w.withChannelsOf v).core = w.core := rfl
theorem performEffect_core (w : World) (e : Account.Effect Unit) : (w.performEffect e).core.isSome = w.core.isSome := by
  unfold World.performEffect; split <;> (try split) <;> simp_all [feed_core, chFeed_core, World.withChannelsOf]
theorem extPerformEffect_core (w : World) (e : Account.Effect Unit) : (w.extPerformEffect e).core = w.core := by
  unfold World.extPerformEffect; split <;> simp_all [extFeed_core, chFeed_core, withChannelsOf_core]
theorem chPerformEffect_core (w : World) (e : Channels.Effect Unit) :
    (w.chPerformEffect e).core.isSome = w.core.isSome := by
  unfold World.chPerformEffect; split <;> simp_all [feed_core]
theorem mutated_core (w : World) (m : Mutation) : (w.mutated m).core = w.core := by
  simp only [World.mutated]; split <;> (try split) <;> rfl
theorem foldl_core {α : Type} (f : World → α → World) (hf : ∀ w a, (f w a).core = w.core) :
    ∀ (l : List α) (x : World), (l.foldl f x).core = x.core
  | [], _ => rfl
  | a :: l, x => by simp only [List.foldl_cons]; rw [foldl_core f hf l, hf]

theorem core_next {v v' : World} {c : Choice} (hn : v.next c = some v') (hk : c ≠ .kill) (h : v.core.isSome = true) :
    v'.core.isSome = true := by
  have fc : ∀ (l : List (Nat × Nat × ResetTop)) (x : World) (g : Nat → Option Channels.ChannelState) , (l.foldl (fun w d =>
      if d.2.2.listed = true then w.chFeed (.storeChanged ⟨d.1⟩ (g d.1)) else w) x).core = x.core :=
    fun l x g => foldl_core _ (fun w d => by split <;> simp [chFeed_core]) l x
  cases c <;> simp only [World.next] at hn
  all_goals (try simp only [h, ↓reduceIte, Bool.true_and] at hn)
  all_goals (try simp only [Option.map_eq_some_iff, Option.bind_eq_some_iff] at hn)
  case deliverReset =>
    split at hn
    · cases hn; rw [feed_core]; exact h
    · cases hn
  case commitAccountReset =>
    obtain ⟨_, _, rfl⟩ := hn
    split
    · rw [fc]; exact h
    · exact h
  case commitFirstLaunch =>
    obtain ⟨_, _, rfl⟩ := hn
    split
    · rw [fc]; split
      · exact h
      · rw [channelsStarted_core]; exact h
    · exact h
  all_goals clear fc
  all_goals (try (obtain ⟨_, rfl⟩ := hn; first | exact h | (rw [extFeed_core]; exact h)))
  all_goals (try (obtain ⟨_, _, rfl⟩ := hn; rw [feed_core]; exact h))
  all_goals (try (obtain ⟨_, rfl⟩ := hn; rw [feed_core]; exact h))
  all_goals (try (split at hn
                  · obtain ⟨x, _, rfl⟩ := Option.map_eq_some_iff.mp hn
                    split <;> exact h
                  · cases hn))
  all_goals (try obtain ⟨_, _, rfl⟩ := hn)
  all_goals (try simp_all [feed_core, chFeed_core, extFeed_core, channelsStarted_core, World.withChannelsOf,
    performEffect_core, extPerformEffect_core, chPerformEffect_core, mutated_core, World.extKilled, World.launched])
  case extKill => obtain ⟨_, rfl⟩ := hn; exact h
  case extLaunch => obtain ⟨_, rfl⟩ := hn; rw [extFeed_core]; exact h
  case extDeliver => obtain ⟨_, _, _, rfl⟩ := hn; rw [extFeed_core]; exact h
  case extAnswer =>
    split at hn
    · obtain ⟨_, _, rfl⟩ := Option.map_eq_some_iff.mp hn; exact h
    · cases hn
  case observe =>
    obtain ⟨_, hn⟩ := hn
    split at hn
    · split at hn
      · cases hn; rw [chFeed_core]; exact h
      · cases hn
    · cases hn
  case removeBarrier => obtain ⟨_, rfl⟩ := hn; rw [feed_core]; exact h
  all_goals (try (split at hn <;> (try cases hn)))
  all_goals (try simp only [Option.map_eq_some_iff, Option.bind_eq_some_iff] at hn)
  all_goals (try (obtain ⟨_, _, _, _, rfl⟩ := hn))
  all_goals (try (obtain ⟨_, _, _, rfl⟩ := hn))
  all_goals (try (obtain ⟨_, _, rfl⟩ := hn))
  all_goals (try (obtain ⟨_, rfl⟩ := hn))
  all_goals (try simp only [chFeed_core, extFeed_core, feed_core, chPerformEffect_core, World.withChannelsOf])
  all_goals (try exact h)

end Proofs

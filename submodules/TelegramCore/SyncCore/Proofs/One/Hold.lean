import Proofs.One.Machine
import Proofs.Priority.Machine

/-!
The hold is real (phase B, Task 9): what the hold keeps (`Kept`) is never lost. Each step leaves every kept item kept,
withdrawn by the input (`withdraws`: a history `unwanted` of its source and entry, an outbox `removed` of its slot, a refs
`dropped` of its key), or given in the step's effects (`offered`: a reoffer, or the kept channel effect itself). A held
input posted is buffered and reaches no machine (`hold_buffers`); machines take only the inbox's next input
(`one_feeds_from_inbox`); a release gives everything kept (`hold_delivered`).
-/

namespace SyncCore.One

variable {H : Type}

/-- One item the hold keeps. -/
inductive KeptItem (H : Type) where
  | history (source : History.Source) (entry : History.Entry)
  | readState (key : ReadState.Key)
  | refs (key : Refs.Key)
  | outbox (entry : Outbox.Entry) (pull : Bool)
  | waiting (entry : Outbox.Entry) (pull : Bool)
  | channel (effect : Channels.Effect H)
  deriving DecidableEq

/-- A kept channel effect as an item: the hold keeps only reset reads (`holdsChannelEffect`), never a timer start, which
the step keeps as a timer instead (so it is counted as no item, kept or given). -/
def keptChannel : Channels.Effect H → List (KeptItem H)
  | .startTimer _ _ => []
  | e => [.channel e]

/-- Every kept item. -/
def Kept.items (k : Kept H) : List (KeptItem H) :=
  k.history.map (fun x => .history x.1 x.2) ++ k.readStates.map .readState ++ k.refs.map .refs ++
    k.outbox.map (fun x => .outbox x.1 x.2) ++ k.waitingForIdle.map (fun x => .waiting x.1 x.2) ++
    k.channelEffects.flatMap keptChannel

/-- What an effect gives of what the hold kept. -/
def offeredOf : Effect H → List (KeptItem H)
  | .reoffer (.history source entry) => [.history source entry]
  | .reoffer (.readState key) => [.readState key]
  | .reoffer (.refs key) => [.refs key]
  | .reoffer (.outbox entry pull) => [.outbox entry pull, .waiting entry pull]
  | .machine (.channels e) => keptChannel e
  | _ => []

def offered (effects : Array (Effect H)) : List (KeptItem H) := effects.toList.flatMap offeredOf

/-- A posted input that withdraws a kept item. -/
def withdrawsX : Sync.Input H → KeptItem H → Bool
  | .history (.unwanted source entry), .history source' entry' => source == source' && entry == entry'
  | .outbox (.removed slot), .outbox entry _ => entry.slot == slot
  | .outbox (.removed slot), .waiting entry _ => entry.slot == slot
  | .refs (.dropped key), .refs key' => key == key'
  | _, _ => false

def withdraws : Input H → KeptItem H → Bool
  | .post x _, k => withdrawsX x k
  | _, _ => false

/-- `t` keeps or gives (in `effects`) every item `s` kept. -/
def Gives (s : State H) (t : State H) (effects : Array (Effect H)) : Prop :=
  ∀ k ∈ s.glue.kept.items, k ∈ t.glue.kept.items ∨ k ∈ offered effects

theorem offered_append (a b : Array (Effect H)) : offered (a ++ b) = offered a ++ offered b := by
  simp [offered, List.flatMap_append]

theorem Gives.refl (s : State H) (effects : Array (Effect H)) : Gives s s effects := fun _ hk => .inl hk

theorem Gives.ofKept {s t : State H} (h : t.glue.kept = s.glue.kept) (effects : Array (Effect H)) : Gives s t effects :=
  fun _ hk => .inl (by rw [h]; exact hk)

theorem Gives.then {s : State H} {a : Stepped H} {b : State H → Stepped H} (ha : Gives s a.state a.effects)
    (hb : ∀ t, Gives t (b t).state (b t).effects) : Gives s (a.then b).state (a.then b).effects := by
  intro k hk
  simp only [Stepped.then, offered_append, List.mem_append]
  rcases ha k hk with h | h
  · rcases hb a.state k h with h' | h'
    · exact .inl h'
    · exact .inr (.inr h')
  · exact .inr (.inl h)

/-! ### What leaves the kept items alone -/

theorem gate_kept (s : State H) (x : Sync.Input H) (tag : Option H) : (s.gate x tag).state.glue.kept = s.glue.kept := by
  unfold State.gate; split
  · rfl
  · split <;> rfl

theorem holdPost_timer (s : State H) (d : Domain) (t : Token) : s.holdPost (timerInput d t) = .pass s := by
  cases d <;> rfl

theorem fireOne_kept (s : State H) (t : Timer) : (s.fireOne t).state.glue.kept = s.glue.kept := by
  unfold State.fireOne State.post; rw [holdPost_timer]; simp only; rw [gate_kept]; rfl

theorem then_kept (a : Stepped H) (b : State H → Stepped H) (hb : ∀ t, (b t).state.glue.kept = t.glue.kept) :
    (a.then b).state.glue.kept = a.state.glue.kept := by
  simp only [Stepped.then]; exact hb _

theorem foldl_kept {α : Type} (l : List α) (g : Stepped H → α → Stepped H)
    (hg : ∀ acc a, (g acc a).state.glue.kept = acc.state.glue.kept) (init : Stepped H) :
    (l.foldl g init).state.glue.kept = init.state.glue.kept := by
  induction l generalizing init with
  | nil => rfl
  | cons a l ih => simp only [List.foldl]; rw [ih, hg]

theorem arrayFoldl_kept {α : Type} (l : Array α) (g : Stepped H → α → Stepped H)
    (hg : ∀ acc a, (g acc a).state.glue.kept = acc.state.glue.kept) (init : Stepped H) :
    (l.foldl g init).state.glue.kept = init.state.glue.kept := by
  rw [← Array.foldl_toList]; exact foldl_kept _ g hg init

theorem fireAll_kept (s : State H) (ts : List Timer) : (s.fireAll ts).state.glue.kept = s.glue.kept := by
  unfold State.fireAll
  exact foldl_kept _ _ (fun acc t => then_kept _ _ (fun u => fireOne_kept u t)) _

theorem post_refresh_kept (s : State H) (y : Refresh.Input) (tag : Option H) :
    (s.post (.refresh y) tag).state.glue.kept = s.glue.kept := by
  unfold State.post; simp only [State.holdPost]; rw [gate_kept]

theorem fireResume_kept (s : State H) : s.fireResume.state.glue.kept = s.glue.kept := by
  unfold State.fireResume
  split
  · split
    · dsimp only
      split
      · rw [post_refresh_kept]
      · rfl
    · rfl
  · rfl

theorem fire_kept (s : State H) : s.fire.state.glue.kept = s.glue.kept := by
  unfold State.fire; rw [then_kept _ _ fireResume_kept, fireAll_kept]

theorem absorbOne_kept (s : State H) (ran : Option (Sync.Input H)) (sends : List Token) (d : Domain) (t : Token)
    (ms : Nat) : (s.absorbOne ran sends d t ms).glue.kept = s.glue.kept := by
  unfold State.absorbOne
  split
  · rfl
  · split <;> rfl
  · split <;> rfl
  · rfl

theorem absorb_kept (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) :
    (s.absorb ran effects).state.glue.kept = s.glue.kept := by
  unfold State.absorb
  rw [arrayFoldl_kept]
  intro acc e
  split
  · split
    · exact absorbOne_kept _ _ _ _ _ _
    · rfl
  · rfl

theorem withWake_kept (st : Stepped H) : st.withWake.state.glue.kept = st.state.glue.kept := by
  unfold Stepped.withWake; dsimp only; split <;> rfl

theorem offeredOf_timer (e : Effect H) (m : MachineEffect H) (he : e = .machine m) (hm : m.timer?.isSome = true) :
    offeredOf e = [] := by
  subst he
  cases m with
  | channels c => cases c <;> simp_all [MachineEffect.timer?, offeredOf, keptChannel]
  | _ => rfl

theorem foldl_offered (l : List (Effect H)) (g : Stepped H → Effect H → Stepped H)
    (hg : ∀ acc e, offered (g acc e).effects = offered acc.effects ++ offeredOf e) (init : Stepped H) :
    offered (l.foldl g init).effects = offered init.effects ++ l.flatMap offeredOf := by
  induction l generalizing init with
  | nil => simp
  | cons e l ih => simp only [List.foldl]; rw [ih, hg]; simp

theorem offered_push (a : Array (Effect H)) (e : Effect H) : offered (a.push e) = offered a ++ offeredOf e := by
  simp [offered]

/-- `absorb` takes out only timer starts (the account's it keeps reporting), which give nothing kept. -/
theorem absorb_offered (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) :
    offered (s.absorb ran effects).effects = offered effects := by
  unfold State.absorb
  rw [← Array.foldl_toList]
  refine (foldl_offered _ _ ?_ _).trans ?_
  · intro acc e
    split
    · rename_i m
      split
      · rename_i d t ms hm
        have ht := offeredOf_timer (.machine m) m rfl (by rw [hm]; rfl)
        rw [ht]
        split
        · rw [offered_push, ht]
        · simp
      · exact offered_push _ _
    · exact offered_push _ _
  · simp [offered]

/-! ### Kept items, list by list -/

def isStart : Channels.Effect H → Bool
  | .startTimer _ _ => true
  | _ => false

/-- Where each item lives in `Kept`. -/
def Kept.has (k : Kept H) : KeptItem H → Prop
  | .history source entry => (source, entry) ∈ k.history
  | .readState key => key ∈ k.readStates
  | .refs key => key ∈ k.refs
  | .outbox entry pull => (entry, pull) ∈ k.outbox
  | .waiting entry pull => (entry, pull) ∈ k.waitingForIdle
  | .channel e => e ∈ k.channelEffects ∧ isStart e = false

theorem mem_keptChannel (e e' : Channels.Effect H) : KeptItem.channel e ∈ keptChannel e' ↔ e = e' ∧ isStart e = false := by
  cases e' <;> simp [keptChannel, isStart] <;> (try constructor) <;> (intro h; subst h; rfl)

theorem mem_keptChannel_iff (i : KeptItem H) (x : Channels.Effect H) :
    i ∈ keptChannel x ↔ i = .channel x ∧ isStart x = false := by
  cases x <;> simp [keptChannel, isStart]

theorem mem_items (k : Kept H) (i : KeptItem H) : i ∈ k.items ↔ k.has i := by
  cases i with
  | channel e =>
    simp only [Kept.items, Kept.has, List.mem_append, List.mem_map, List.mem_flatMap, mem_keptChannel]
    constructor
    · intro h
      rcases h with ((((⟨_, _, h⟩ | ⟨_, _, h⟩) | ⟨_, _, h⟩) | ⟨_, _, h⟩) | ⟨_, _, h⟩) | ⟨e', he', heq, hs⟩
      all_goals first | cases h | (subst heq; exact ⟨he', hs⟩)
    · intro ⟨he, hs⟩; exact .inr ⟨e, he, rfl, hs⟩
  | _ => simp [Kept.items, Kept.has, mem_keptChannel_iff]

theorem mem_erase_or {α : Type} [BEq α] [LawfulBEq α] (l : List α) (a b : α) (h : a ∈ l) : a ∈ l.erase b ∨ b = a := by
  by_cases hab : b = a
  · exact .inr hab
  · exact .inl ((List.mem_erase_of_ne (Ne.symm hab)).mpr h)

/-- A post's hold keeps every kept item, but the one the input withdraws. -/
theorem holdPost_has (s : State H) (x : Sync.Input H) (k : KeptItem H) (hk : s.glue.kept.has k) :
    (s.holdPost x).state.glue.kept.has k ∨ withdrawsX x k = true := by
  unfold State.holdPost
  split <;> (try split) <;> (try split) <;> cases k <;>
    simp_all [HoldRule.state, State.withKept, Kept.has, withdrawsX, List.mem_filter]
  all_goals first
    | (split <;> simp_all)
    | (apply (mem_erase_or _ _ _ hk).imp id; intro h; simp only [Prod.mk.injEq] at h; exact h)
    | exact mem_erase_or _ _ _ hk
    | exact (Classical.em _).symm

/-! ### Giving through the glue -/

theorem Gives.trans {s t u : State H} {E F : Array (Effect H)} (h1 : Gives s t E) (h2 : Gives t u F) :
    Gives s u (E ++ F) := by
  intro k hk
  rw [offered_append, List.mem_append]
  rcases h1 k hk with h | h
  · rcases h2 k h with h' | h'
    · exact .inl h'
    · exact .inr (.inr h')
  · exact .inr (.inl h)

theorem Gives.more {s t : State H} {E F : Array (Effect H)} (h : Gives s t F) : Gives s t (E ++ F) := by
  intro k hk
  rw [offered_append, List.mem_append]
  rcases h k hk with h | h
  · exact .inl h
  · exact .inr (.inr h)

theorem Gives.moreRight {s t : State H} {E F : Array (Effect H)} (h : Gives s t E) : Gives s t (E ++ F) := by
  intro k hk
  rw [offered_append, List.mem_append]
  rcases h k hk with h | h
  · exact .inl h
  · exact .inr (.inl h)

theorem has_iff {k : Kept H} {i : KeptItem H} : i ∈ k.items ↔ k.has i := mem_items k i

theorem handBack_gives (s : State H) : Gives s s.handBack.state s.handBack.effects := by
  intro k hk
  rw [has_iff] at hk
  cases k with
  | channel e =>
    obtain ⟨he, hs⟩ := hk
    by_cases hh : s.holdsChannelEffect e = true
    · left; rw [has_iff]; exact ⟨List.mem_filter.mpr ⟨he, hh⟩, hs⟩
    · right
      simp only [State.handBack, offered, List.flatMap_map, List.mem_flatMap]
      refine ⟨e, List.mem_filter.mpr ⟨he, by simpa using hh⟩, ?_⟩
      simp [offeredOf, mem_keptChannel_iff, hs]
  | _ => left; rw [has_iff]; exact hk

/-- The release's offers of what `k` keeps (`State.release`'s, in its order: Task 7's `releaseOrder`). -/
def releaseOffers (k : Kept H) : Array (Effect H) :=
  (k.history.map fun (x : History.Source × History.Entry) => Effect.reoffer (.history x.1 x.2)).toArray ++
    ((k.readStates.mergeSort readStateKeyLt).map fun key => Effect.reoffer (.readState key)).toArray ++
    ((k.refs.mergeSort refsKeyLt).map fun key => Effect.reoffer (.refs key)).toArray ++
    (k.outbox.map fun (x : Outbox.Entry × Bool) => Effect.reoffer (.outbox x.1 x.2)).toArray

theorem release_effects (s : State H) (capped : Bool) :
    (s.release capped).effects =
      ({ s with glue := { s.glue with launchHold := false } }.handBack.effects ++
        releaseOffers { s with glue := { s.glue with launchHold := false } }.handBack.state.glue.kept) ++
        (s.release capped).state.refreshHeldEffect ++ #[.released capped] := rfl

theorem mem_offered_of {e : Effect H} {l : List (Effect H)} {i : KeptItem H} (he : e ∈ l) (hi : i ∈ offeredOf e) :
    i ∈ offered l.toArray := by
  simp only [offered, List.mem_flatMap]; exact ⟨e, by simpa using he, hi⟩

theorem mem_releaseOffers (k : Kept H) (i : KeptItem H) (hi : k.has i)
    (hw : ∀ e p, i ≠ .waiting e p) (hc : ∀ e, i ≠ .channel e) : i ∈ offered (releaseOffers k) := by
  simp only [releaseOffers, offered_append, List.mem_append]
  cases i with
  | history source entry =>
    left; left; left
    exact mem_offered_of (List.mem_map.mpr ⟨(source, entry), hi, rfl⟩) (by simp [offeredOf])
  | readState key =>
    left; left; right
    exact mem_offered_of (List.mem_map.mpr ⟨key, List.mem_mergeSort.mpr hi, rfl⟩) (by simp [offeredOf])
  | refs key =>
    left; right
    exact mem_offered_of (List.mem_map.mpr ⟨key, List.mem_mergeSort.mpr hi, rfl⟩) (by simp [offeredOf])
  | outbox entry pull =>
    right
    exact mem_offered_of (List.mem_map.mpr ⟨(entry, pull), hi, rfl⟩) (by simp [offeredOf])
  | waiting e p => exact absurd rfl (hw e p)
  | channel e => exact absurd rfl (hc e)

theorem release_gives (s : State H) (capped : Bool) : Gives s (s.release capped).state (s.release capped).effects := by
  intro k hk
  have hb := handBack_gives { s with glue := { s.glue with launchHold := false } } k hk
  rw [release_effects, offered_append, offered_append, offered_append, List.mem_append, List.mem_append,
    List.mem_append]
  rcases hb with hb | hb
  · cases k with
    | waiting entry pull => left; rw [has_iff] at hb ⊢; exact hb
    | channel e => left; rw [has_iff] at hb ⊢; exact hb
    | _ =>
      right; left; left; right
      exact mem_releaseOffers _ _ ((has_iff).mp hb) (by intros; simp) (by intros; simp)
  · right; left; left; left; exact hb

/-- `b` keeps or gives every item `a` kept, and gives everything `a` gave. -/
def Grows (a b : Stepped H) : Prop :=
  (∀ k ∈ a.state.glue.kept.items, k ∈ b.state.glue.kept.items ∨ k ∈ offered b.effects) ∧
    ∀ k ∈ offered a.effects, k ∈ offered b.effects

theorem Grows.refl (a : Stepped H) : Grows a a := ⟨fun _ h => .inl h, fun _ h => h⟩

theorem Grows.trans {a b c : Stepped H} (h1 : Grows a b) (h2 : Grows b c) : Grows a c := by
  refine ⟨fun k hk => ?_, fun k hk => h2.2 k (h1.2 k hk)⟩
  rcases h1.1 k hk with h | h
  · exact h2.1 k h
  · exact .inr (h2.2 k h)

theorem Grows.ofGives {t u : State H} (E F : Array (Effect H)) (h : Gives t u F) :
    Grows { state := t, effects := E } { state := u, effects := E ++ F } := by
  refine ⟨fun k hk => ?_, fun k hk => ?_⟩
  · exact (Gives.more h) k hk
  · simp only [offered_append, List.mem_append]; exact .inl hk

theorem foldl_grows {α : Type} (l : List α) (g : Stepped H → α → Stepped H) (hg : ∀ acc a, Grows acc (g acc a))
    (init : Stepped H) : Grows init (l.foldl g init) := by
  induction l generalizing init with
  | nil => exact Grows.refl _
  | cons a l ih => exact Grows.trans (hg init a) (ih _)

theorem arrayFoldl_grows {α : Type} (l : Array α) (g : Stepped H → α → Stepped H) (hg : ∀ acc a, Grows acc (g acc a))
    (init : Stepped H) : Grows init (l.foldl g init) := by
  rw [← Array.foldl_toList]; exact foldl_grows _ g hg init

/-- A function that gives, folded over a list with its effects accumulated, gives. -/
theorem foldGives {α : Type} (l : Array α) (f : State H → α → Stepped H)
    (hf : ∀ t a, Gives t (f t a).state (f t a).effects) (s : State H) :
    Gives s (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects })
      ({ state := s, effects := #[] } : Stepped H)).state
      (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects })
      ({ state := s, effects := #[] } : Stepped H)).effects :=
  (arrayFoldl_grows l _ (fun acc a => Grows.ofGives acc.effects _ (hf acc.state a)) { state := s, effects := #[] }).1

theorem Gives.congr_left {s s' t : State H} {E : Array (Effect H)} (h : s'.glue.kept = s.glue.kept)
    (g : Gives s' t E) : Gives s t E := fun k hk => g k (by rw [h]; exact hk)

theorem priorityGlue_gives (s : State H) (e : Priority.Effect) :
    Gives s (s.priorityGlue e).state (s.priorityGlue e).effects := by
  unfold State.priorityGlue
  split
  · exact Gives.refl _ _
  · exact Gives.more (release_gives _ _)
  · exact Gives.refl _ _

theorem stepPriority_gives (s : State H) (x : Priority.Input) :
    Gives s (s.stepPriority x).state (s.stepPriority x).effects := by
  unfold State.stepPriority; dsimp only
  exact Gives.congr_left rfl (foldGives (s.sync.priority.step x).effects (fun t e => t.priorityGlue e) priorityGlue_gives
    { s with sync := { s.sync with priority := (s.sync.priority.step x).state } })

theorem withPage_gives (s : State H) (page : Page) (x : Priority.Input) :
    Gives s ((s.withPage page).stepPriority x).state ((s.withPage page).stepPriority x).effects :=
  Gives.congr_left rfl (stepPriority_gives (s.withPage page) x)

theorem refreshPending_gives (s : State H) (force : Bool) :
    Gives s (s.refreshPending force).state (s.refreshPending force).effects := by
  unfold State.refreshPending; split
  · exact Gives.refl _ _
  · dsimp only; split
    · exact withPage_gives _ _ _
    · exact Gives.refl _ _

theorem rerank_gives (s : State H) (page : Page) (x : Priority.Input) :
    Gives s ((s.withPage page).rerank.stepPriority x).state ((s.withPage page).rerank.stepPriority x).effects :=
  Gives.congr_left rfl (stepPriority_gives (s.withPage page).rerank x)

theorem startChain_gives (s : State H) : Gives s s.startChain.state s.startChain.effects := by
  unfold State.startChain; dsimp only
  exact Gives.moreRight (Gives.more (rerank_gives s
    { s.glue.page with inChain := true, generation := s.glue.page.generation + 1, named := [], tops := [] } .chainStarted))

theorem preScan_gives (s : State H) (e : Account.Effect H) : Gives s (s.preScan e).state (s.preScan e).effects := by
  unfold State.preScan; split
  · exact stepPriority_gives _ _
  · split
    · exact Gives.refl _ _
    · exact startChain_gives _
  · exact Gives.ofKept rfl _
  · exact Gives.refl _ _

theorem preScanAll_gives (s : State H) (effects : Array (Account.Effect H)) :
    Gives s (s.preScanAll effects).state (s.preScanAll effects).effects := by
  unfold State.preScanAll
  exact foldGives effects (fun t e => t.preScan e) preScan_gives s

theorem statusGlue_gives (s : State H) (st : SyncStatus) : Gives s (s.statusGlue st).state (s.statusGlue st).effects := by
  unfold State.statusGlue
  split
  · exact Gives.ofKept rfl _
  · intro k hk
    rw [has_iff] at hk
    cases k with
    | waiting entry pull =>
      right
      rw [offered_append, List.mem_append]
      right
      exact mem_offered_of (List.mem_map.mpr ⟨(entry, pull), hk, rfl⟩) (by simp [offeredOf])
    | _ => left; rw [has_iff]; exact hk

theorem keepChannel_gives (s : State H) (ce : Channels.Effect H) (E : Array (Effect H)) :
    Gives s (s.withKept { s.glue.kept with channelEffects := s.glue.kept.channelEffects ++ [ce] }) E := by
  intro k hk
  left
  rw [has_iff] at hk ⊢
  cases k with
  | channel e => exact ⟨List.mem_append_left _ hk.1, hk.2⟩
  | _ => exact hk

theorem glueOne_gives (s : State H) (e : Sync.Effect H) : Gives s (s.glueOne e).state (s.glueOne e).effects := by
  unfold State.glueOne; split
  · split
    · exact keepChannel_gives _ _ _
    · exact Gives.refl _ _
  · exact priorityGlue_gives _ _
  · exact statusGlue_gives _ _
  · exact Gives.refl _ _

theorem beforeRun_gives (s : State H) (x : Sync.Input H) : Gives s (s.beforeRun x).state (s.beforeRun x).effects := by
  unfold State.beforeRun; split
  · exact refreshPending_gives _ _
  · exact Gives.refl _ _

theorem preRun_gives (s : State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) :
    Gives s (s.preRun x effects).state (s.preRun x effects).effects := by
  unfold State.preRun; split
  · split
    · exact preScanAll_gives _ _
    · exact Gives.refl _ _
  · exact Gives.refl _ _

theorem afterRun_gives (s : State H) (x : Sync.Input H) : Gives s (s.afterRun x).state (s.afterRun x).effects := by
  unfold State.afterRun; split
  · exact refreshPending_gives _ _
  · exact handBack_gives _
  · exact Gives.refl _ _

theorem stepNow_gives (s : State H) (x : Sync.Input H) : Gives s (s.stepNow x).state (s.stepNow x).effects := by
  have g1 := beforeRun_gives s x
  have g3 := preRun_gives { (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state } x
    ((s.beforeRun x).state.stepMachine x).effects
  have g4 := foldGives ((s.beforeRun x).state.stepMachine x).effects (fun t e => t.glueOne e) glueOne_gives
    ({ (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state }.preRun x
      ((s.beforeRun x).state.stepMachine x).effects).state
  have g5 := afterRun_gives (((s.beforeRun x).state.stepMachine x).effects.foldl
    (fun acc a => { state := (acc.state.glueOne a).state, effects := acc.effects ++ (acc.state.glueOne a).effects })
    ({ state := ({ (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state }.preRun x
      ((s.beforeRun x).state.stepMachine x).effects).state, effects := #[] } : Stepped H)).state x
  unfold State.stepNow
  exact ((g1.trans (Gives.congr_left rfl g3)).trans g4).trans g5

theorem fire_gives (s : State H) : Gives s s.fire.state s.fire.effects := Gives.ofKept (fire_kept s) _

theorem asRun_kept (s : State H) (x : Sync.Input H) : (s.asRun x).1.glue.kept = s.glue.kept := by
  unfold State.asRun; split <;> rfl

theorem dropNext_kept (s : State H) : s.dropNext.glue.kept = s.glue.kept := by
  unfold State.dropNext; split
  · rfl
  · split <;> rfl

theorem run_gives (s : State H) : Gives s s.run.state s.run.effects := by
  unfold State.run
  split
  · exact Gives.ofKept (by rw [then_kept _ _ (fun _ => rfl), fire_kept]) _
  · rename_i p _
    refine Gives.moreRight (Gives.more ?_)
    exact Gives.congr_left (by rw [asRun_kept, fire_kept, dropNext_kept]) (stepNow_gives _ _)

theorem post_pass_kept (s : State H) (x : Sync.Input H) (tag : Option H) (h : s.holdPost x = .pass s) :
    (s.post x tag).state.glue.kept = s.glue.kept := by
  unfold State.post; rw [h]; simp only; rw [gate_kept]

theorem rearmByWall_kept (s : State H) : s.rearmByWall.state.glue.kept = s.glue.kept := by
  unfold State.rearmByWall
  apply foldl_kept
  intro acc t
  split
  · split
    · exact then_kept _ _ (fun u => fireOne_kept u t)
    · rfl
  · rfl

theorem flush_kept (s : State H) (slots : List Outbox.Slot) : (s.flush slots).state.glue.kept = s.glue.kept := by
  unfold State.flush
  apply foldl_kept
  intro acc x
  split
  · exact then_kept _ _ (fun u => fireOne_kept u _)
  · rfl

theorem launchRefresh_kept (s : State H) : s.launchRefresh.state.glue.kept = s.glue.kept := by
  unfold State.launchRefresh; split <;> rfl

theorem pace_kept (s : State H) (p : Posted H) : (s.pace p).state.glue.kept = s.glue.kept := by
  unfold State.pace; split
  · rfl
  · split <;> rfl

theorem ite_name_kept (b : Bool) (s : State H) (channels : List ChannelId) (tops : List ChannelTop) :
    (if b = true then s.name channels tops else s).glue.kept = s.glue.kept := by
  split
  · unfold State.name; dsimp only; split <;> rfl
  · rfl

theorem onStoredStateRead_kept (s : State H) (b : Bool) (holes : Option (Array ChatList.Hole)) :
    (s.onStoredStateRead b holes).state.glue.kept = s.glue.kept := by
  unfold State.onStoredStateRead; split <;> rfl

/-- The host's inputs keep what the hold keeps as it is: they post only inputs the hold lets pass. -/
theorem onHost_kept (s : State H) (x : HostInput H) : (s.onHost x).state.glue.kept = s.glue.kept := by
  cases x with
  | launched =>
    unfold State.onHost; dsimp only
    rw [launchRefresh_kept, post_pass_kept _ _ _ rfl]
    cases hl : s.glue.launched
    · simp only [hl, Bool.not_false, if_true, Bool.true_and]
      split
      · rw [post_pass_kept _ _ _ rfl]
      · rfl
    · simp only [hl, Bool.not_true, Bool.false_eq_true, if_false, Bool.false_and]
      rfl
  | storedStateRead b holes => exact onStoredStateRead_kept _ _ _
  | namedResets channels tops fromAccount =>
    unfold State.onHost; dsimp only
    split <;> split <;> first | exact ite_name_kept _ _ _ _ | (rw [post_pass_kept _ _ _ rfl]; exact ite_name_kept _ _ _ _)
  | owedResets channels =>
    unfold State.onHost; dsimp only
    split
    · rfl
    · rw [post_pass_kept _ _ _ rfl]
  | pageCommitted commit tag positions =>
    unfold State.onHost; dsimp only
    exact foldl_kept (g := fun acc p => { state := (acc.state.pace p).state, effects := acc.effects ++ (acc.state.pace p).effects })
      _ (fun acc p => pace_kept acc.state p) _
  | firstPage entries holeAbove =>
    unfold State.onHost; dsimp only
    split
    · rfl
    · rw [post_pass_kept _ _ _ rfl]; rfl
  | firstPageChainEnd chain =>
    unfold State.onHost; dsimp only
    split
    · rw [post_pass_kept _ _ _ rfl]
    · rfl
  | refreshEnabled => unfold State.onHost; rw [launchRefresh_kept]
  | foreground =>
    unfold State.onHost; dsimp only
    rw [then_kept _ _ rearmByWall_kept]; split
    · rw [post_pass_kept _ _ _ rfl]
    · rfl
  | wake => rfl
  | connected on => rfl
  | outboxFlush slots => exact flush_kept _ _

theorem post_has (s : State H) (x : Sync.Input H) (tag : Option H) (k : KeptItem H) (hk : s.glue.kept.has k) :
    (s.post x tag).state.glue.kept.has k ∨ withdrawsX x k = true := by
  have h := holdPost_has s x k hk
  unfold State.post
  revert h
  cases s.holdPost x with
  | consumed s' => intro h; exact h
  | pass s' => intro h; simp only [HoldRule.state] at h; rw [gate_kept]; exact h

theorem withWake_effects (st : Stepped H) : ∀ k ∈ offered st.effects, k ∈ offered st.withWake.effects := by
  intro k hk
  unfold Stepped.withWake; dsimp only
  split
  · exact hk
  · rw [offered_push, List.mem_append]; exact .inl hk

/-- hold_real, 3: nothing kept is lost. After any step every item the hold kept is still kept, withdrawn by the step's
input, or given in the step's effects (a release's offers, the reset reads handed back, the outbox entries that waited
for the account's idle). -/
theorem hold_keeps (s : State H) (c : Clock) (i : Input H) :
    ∀ k ∈ s.glue.kept.items, k ∈ (s.step c i).state.glue.kept.items ∨ withdraws i k = true ∨
      k ∈ offered (s.step c i).effects := by
  intro k hk
  unfold State.step
  dsimp only
  rw [withWake_kept, absorb_kept]
  have hw : ∀ st : Stepped H, k ∈ offered st.effects →
      k ∈ offered ((st.state.absorb (match i with | .run => (s.takeClock c).next.map (·.input) | _ => none) st.effects).withWake).effects :=
    fun st h => withWake_effects _ k (by rw [absorb_offered]; exact h)
  cases i with
  | post x tag =>
    simp only [State.stepInput]
    rw [then_kept _ _ fire_kept]
    rw [has_iff] at hk
    rcases post_has (s.takeClock c) x (some tag) k hk with h | h
    · left; rw [has_iff]; exact h
    · right; left; exact h
  | host x =>
    simp only [State.stepInput]
    rw [then_kept _ _ fire_kept, onHost_kept]
    left; exact hk
  | run =>
    simp only [State.stepInput]
    rcases run_gives (s.takeClock c) k hk with h | h
    · left; exact h
    · right; right; exact hw _ h

/-! ### A held input is buffered; machines take only the inbox -/

/-- The item the hold keeps of a posted input, if it keeps it (`holdPost`'s keeping arms). -/
def keepsItem (s : State H) : Sync.Input H → Option (KeptItem H)
  | .history (.wanted source entry) =>
    if s.held && Priority.historyClass source == .background then some (.history source entry) else none
  | .readState (.validate key _) => if s.backgroundHeld then some (.readState key) else none
  | .outbox (.added entry pull) =>
    if s.backgroundHeld && Priority.outboxEntryHeld entry.slot.tag pull then some (.outbox entry pull)
    else if s.glue.accountCatchingUp && tagWaitsForIdle entry.slot.tag then some (.waiting entry pull)
    else none
  | _ => none

theorem holdPost_keepsItem (s : State H) (x : Sync.Input H) (k : KeptItem H) (hx : keepsItem s x = some k) :
    ∃ s', s.holdPost x = .consumed s' ∧ s'.glue.kept.has k := by
  cases x with
  | history y =>
    cases y with
    | wanted source entry =>
      simp only [keepsItem] at hx
      split at hx
      · cases hx
        refine ⟨_, by simp only [State.holdPost]; rw [if_pos (by assumption)], ?_⟩
        simp only [State.withKept, Kept.has]
        split <;> simp_all
      · cases hx
    | _ => simp [keepsItem] at hx
  | readState y =>
    cases y with
    | validate key mark =>
      simp only [keepsItem] at hx
      split at hx
      · cases hx
        refine ⟨_, by simp only [State.holdPost]; rw [if_pos (by assumption)], ?_⟩
        simp only [State.withKept, Kept.has]
        split <;> simp_all
      · cases hx
    | _ => simp [keepsItem] at hx
  | outbox y =>
    cases y with
    | added entry pull =>
      simp only [keepsItem] at hx
      split at hx
      · cases hx
        refine ⟨_, by simp only [State.holdPost]; rw [if_pos (by assumption)], ?_⟩
        simp [State.withKept, Kept.has]
      · split at hx
        · cases hx
          refine ⟨_, by simp only [State.holdPost]; rw [if_neg (by assumption), if_pos (by assumption)], ?_⟩
          simp [State.withKept, Kept.has]
        · cases hx
    | _ => simp [keepsItem] at hx
  | _ => simp [keepsItem] at hx

/-- hold_real, 1: a held input is buffered and reaches no machine: the post leaves every machine as it was and the hold
keeps the input's item. -/
theorem hold_buffers (s : State H) (c : Clock) (x : Sync.Input H) (tag : H) (k : KeptItem H)
    (hx : keepsItem (s.takeClock c) x = some k) :
    (s.step c (.post x tag)).state.sync = s.sync ∧ (s.step c (.post x tag)).state.glue.kept.has k := by
  obtain ⟨s', hc, hk⟩ := holdPost_keepsItem _ x k hx
  refine ⟨?_, ?_⟩
  · unfold State.step; dsimp only
    rw [withWake_sync, absorb_sync]; simp only [State.stepInput]
    rw [then_sync _ _ fire_sync, post_sync, takeClock_sync]
  · unfold State.step; dsimp only
    rw [withWake_kept, absorb_kept]; simp only [State.stepInput]
    rw [then_kept _ _ fire_kept]
    unfold State.post; rw [hc]; exact hk

/-- hold_real, 2: a step's machines take only the inbox's next input (`fedOne`; the glue's own priority steps aside,
`one_step_moves`), so a kept item reaches no machine until the host posts it again (a release's offer). -/
theorem one_feeds_from_inbox (s : State H) (i : Input H) (x : Sync.Input H) (hx : fedOne s i = some x) :
    i = .run ∧ ∃ p, s.next = some p ∧ p.input = x ∧ p ∈ s.glue.pending ++ s.glue.beforeStart ++ s.glue.paced := by
  cases i with
  | run =>
    refine ⟨rfl, ?_⟩
    simp only [fedOne] at hx
    cases hn : s.next with
    | none => rw [hn] at hx; cases hx
    | some p =>
      rw [hn] at hx
      simp only [Option.map_some, Option.some.injEq] at hx
      refine ⟨p, rfl, hx, ?_⟩
      unfold State.next at hn
      simp only [List.mem_append]
      split at hn
      · rename_i q rest h; cases hn; left; left; rw [h]; exact List.mem_cons_self
      · split at hn
        · cases hn
        · split at hn
          · rename_i q rest h; cases hn; left; right; rw [h]; exact List.mem_cons_self
          · right; exact List.mem_of_mem_head? hn
  | _ => simp [fedOne] at hx

/-! ### The release ends the hold with nothing held kept -/

theorem release_has_release (q : Priority.State) (c : Bool) (h : q.held = true) :
    Priority.Effect.release .background c ∈ (q.release c).2 := by
  rw [Priority.release_snd, if_pos h]; simp

theorem release_keeps_held (q : Priority.State) (c : Bool) (h : q.held = false) : (q.release c).1.held = false :=
  (Priority.release_fields q c).1

theorem release_held_of (q : Priority.State) (c : Bool) (h : q.held = true) : (q.release c).1.held = false :=
  (Priority.release_fields q c).1

theorem settle_release (q : Priority.State) (h0 : q.held = true) (h1 : q.settle.state.held = false) :
    ∃ c capped, Priority.Effect.release c capped ∈ q.settle.effects := by
  rw [Priority.settle_eq] at h1 ⊢
  split at h1
  · rename_i hc
    rw [if_pos hc]
    exact ⟨.background, false, by simp only [Array.mem_append]; right; exact release_has_release _ _ h0⟩
  · rename_i hc
    rw [if_neg hc]
    simp_all [Priority.Stepped.none]

theorem priority_release_of_unheld (p : Priority.State) (y : Priority.Input) (h0 : p.held = true)
    (h1 : (p.step y).state.held = false) : ∃ c capped, Priority.Effect.release c capped ∈ (p.step y).effects := by
  unfold Priority.State.step at h1 ⊢
  split at h1
  · cases y with
    | chainStarted =>
      simp only [Priority.State.stepMain, Priority.State.onChainStarted] at h1
      simp_all
      split at h1 <;> simp_all
    | chainEnded => exact settle_release _ h0 h1
    | firstPage channels holeAbove pending => exact settle_release _ h0 h1
    | pending channels => exact settle_release _ h0 h1
    | idle =>
      simp only [Priority.State.stepMain, Priority.State.onIdle] at h1 ⊢
      split at h1
      · exact ⟨.background, false, by simp only [Array.mem_append]; right; exact release_has_release _ _ (by simp_all)⟩
      · exact ⟨.background, false, by simp only [Array.mem_append]; right; exact release_has_release _ _ (by simp_all)⟩
    | timerFired t =>
      simp only [Priority.State.stepMain, Priority.State.onTimerFired] at h1 ⊢
      split at h1
      · rename_i hc
        rw [if_pos hc]
        exact ⟨.background, true, release_has_release _ _ h0⟩
      · rename_i hc
        rw [if_neg hc]
        simp_all [Priority.Stepped.none]
  · simp_all [Priority.Stepped.none]

/-- Nothing held is kept (what waits for the account's idle aside). -/
def Kept.Clear (k : Kept H) : Prop :=
  k.history = [] ∧ k.readStates = [] ∧ k.refs = [] ∧ k.outbox = [] ∧ k.channelEffects = []

/-- Held, or nothing held kept. -/
def HeldOrClear (t : State H) : Prop := t.held = true ∨ t.glue.kept.Clear

theorem release_clear (s : State H) (capped : Bool) : HeldOrClear (s.release capped).state := by
  by_cases hp : s.sync.priority.held = true
  · left; simp [State.release, State.handBack, State.withKept, State.held, hp]
  · right
    have hp' : s.sync.priority.held = false := by simpa using hp
    simp only [State.release, State.handBack, State.withKept, Kept.Clear, true_and]
    apply List.filter_eq_nil_iff.mpr
    intro e _
    simp [State.holdsChannelEffect, State.held, hp']
    split <;> simp

theorem HeldOrClear.ofSame {s t : State H} (h : HeldOrClear s) (hh : t.held = s.held) (hk : t.glue.kept = s.glue.kept) :
    HeldOrClear t := by
  rcases h with h | h
  · left; rw [hh]; exact h
  · right; rw [hk]; exact h

theorem priorityGlue_clear (s : State H) (e : Priority.Effect)
    (h : HeldOrClear s ∨ ∃ c cap, e = Priority.Effect.release c cap) : HeldOrClear (s.priorityGlue e).state := by
  cases e with
  | release c cap => exact release_clear s cap
  | _ =>
    rcases h with h | ⟨_, _, h⟩
    · exact h
    · cases h

theorem priorityFold_clear (l : List Priority.Effect) (acc : Stepped H)
    (h : HeldOrClear acc.state ∨ ∃ c cap, Priority.Effect.release c cap ∈ l) :
    HeldOrClear (l.foldl (fun acc e => { state := (acc.state.priorityGlue e).state, effects := acc.effects ++ (acc.state.priorityGlue e).effects })
      acc).state := by
  induction l generalizing acc with
  | nil =>
    rcases h with h | ⟨_, _, h⟩
    · exact h
    · cases h
  | cons e l ih =>
    simp only [List.foldl]
    apply ih
    by_cases he : ∃ c cap, e = .release c cap
    · left; exact priorityGlue_clear _ _ (.inr he)
    · rcases h with h | ⟨c, cap, hm⟩
      · left; exact priorityGlue_clear _ _ (.inl h)
      · rcases List.mem_cons.mp hm with h' | h'
        · exact absurd ⟨c, cap, h'.symm⟩ he
        · right; exact ⟨c, cap, h'⟩

/-- After the priority machine steps, held, nothing held kept, or a release among its effects. -/
theorem priorityStep_clear (s : State H) (y : Priority.Input) (h : HeldOrClear s) :
    HeldOrClear { s with sync := { s.sync with priority := (s.sync.priority.step y).state } } ∨
      ∃ c cap, Priority.Effect.release c cap ∈ (s.sync.priority.step y).effects := by
  by_cases hq : (s.sync.priority.step y).state.held = true
  · left; left; simp [State.held, hq]
  · by_cases hp : s.sync.priority.held = true
    · right; exact priority_release_of_unheld _ _ hp (by simpa using hq)
    · left
      have hq' : (s.sync.priority.step y).state.held = false := by simpa using hq
      have hp' : s.sync.priority.held = false := by simpa using hp
      exact HeldOrClear.ofSame h (by simp [State.held, hq', hp']) rfl

theorem stepPriority_clear (s : State H) (y : Priority.Input) (h : HeldOrClear s) :
    HeldOrClear (s.stepPriority y).state := by
  unfold State.stepPriority; dsimp only
  rw [← Array.foldl_toList]
  apply priorityFold_clear
  rcases priorityStep_clear s y h with h | ⟨c, cap, hm⟩
  · left; exact h
  · right; exact ⟨c, cap, by simpa using hm⟩

theorem withPage_clear (s : State H) (page : Page) (y : Priority.Input) (h : HeldOrClear s) :
    HeldOrClear ((s.withPage page).stepPriority y).state :=
  stepPriority_clear _ y (HeldOrClear.ofSame h rfl rfl)

theorem refreshPending_clear (s : State H) (force : Bool) (h : HeldOrClear s) :
    HeldOrClear (s.refreshPending force).state := by
  unfold State.refreshPending; split
  · exact h
  · dsimp only; split
    · exact withPage_clear _ _ _ h
    · exact h

theorem startChain_clear (s : State H) (h : HeldOrClear s) : HeldOrClear s.startChain.state := by
  unfold State.startChain; dsimp only
  exact stepPriority_clear _ _ (HeldOrClear.ofSame h rfl rfl)

theorem preScan_clear (s : State H) (e : Account.Effect H) (h : HeldOrClear s) : HeldOrClear (s.preScan e).state := by
  unfold State.preScan; split
  · exact stepPriority_clear _ _ h
  · split
    · exact h
    · exact startChain_clear _ h
  · exact HeldOrClear.ofSame h rfl rfl
  · exact h

theorem foldClear {α : Type} (l : List α) (f : State H → α → Stepped H)
    (hf : ∀ t a, HeldOrClear t → HeldOrClear (f t a).state) (acc : Stepped H) (h : HeldOrClear acc.state) :
    HeldOrClear (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).state := by
  induction l generalizing acc with
  | nil => exact h
  | cons a l ih => exact ih _ (hf _ a h)

theorem preScanAll_clear (s : State H) (effects : Array (Account.Effect H)) (h : HeldOrClear s) :
    HeldOrClear (s.preScanAll effects).state := by
  unfold State.preScanAll
  rw [← Array.foldl_toList]
  exact foldClear _ (fun t e => t.preScan e) (fun t e ht => preScan_clear t e ht) _ h

theorem beforeRun_clear (s : State H) (x : Sync.Input H) (h : HeldOrClear s) : HeldOrClear (s.beforeRun x).state := by
  unfold State.beforeRun; split
  · exact refreshPending_clear _ _ h
  · exact h

theorem preRun_clear (s : State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) (h : HeldOrClear s) :
    HeldOrClear (s.preRun x effects).state := by
  unfold State.preRun; split
  · split
    · exact preScanAll_clear _ _ h
    · exact h
  · exact h

theorem handBack_clear (s : State H) (h : HeldOrClear s) : HeldOrClear s.handBack.state := by
  rcases h with h | ⟨h1, h2, h3, h4, h5⟩
  · left; exact h
  · right
    simp only [State.handBack, State.withKept, Kept.Clear]
    exact ⟨h1, h2, h3, h4, by rw [h5]; rfl⟩

theorem afterRun_clear (s : State H) (x : Sync.Input H) (h : HeldOrClear s) : HeldOrClear (s.afterRun x).state := by
  unfold State.afterRun; split
  · exact refreshPending_clear _ _ h
  · exact handBack_clear _ h
  · exact h

theorem statusGlue_clear (s : State H) (st : SyncStatus) (h : HeldOrClear s) : HeldOrClear (s.statusGlue st).state := by
  unfold State.statusGlue; split
  · exact HeldOrClear.ofSame h rfl rfl
  · rcases h with h | ⟨h1, h2, h3, h4, h5⟩
    · left; exact h
    · right; exact ⟨h1, h2, h3, h4, h5⟩

theorem glueOne_clear (s : State H) (e : Sync.Effect H)
    (h : HeldOrClear s ∨ ∃ c cap, e = Sync.Effect.priority (.release c cap)) : HeldOrClear (s.glueOne e).state := by
  cases e with
  | priority pe =>
    simp only [State.glueOne]
    rcases h with h | ⟨c, cap, h⟩
    · exact priorityGlue_clear _ _ (.inl h)
    · cases h; exact priorityGlue_clear _ _ (.inr ⟨c, cap, rfl⟩)
  | channels ce =>
    rcases h with h | ⟨_, _, h⟩
    · simp only [State.glueOne]
      split
      · rename_i hh
        left
        simp only [State.holdsChannelEffect] at hh
        split at hh
        · simp only [Bool.and_eq_true] at hh; exact hh.1.1
        · cases hh
      · exact h
    · cases h
  | account ae =>
    rcases h with h | ⟨_, _, h⟩
    · cases ae with
      | status st => exact statusGlue_clear s st h
      | _ => exact h
    · cases h
  | _ =>
    rcases h with h | ⟨_, _, h⟩
    · exact h
    · cases h

theorem glueFold_clear (l : List (Sync.Effect H)) (acc : Stepped H)
    (h : HeldOrClear acc.state ∨ ∃ c cap, Sync.Effect.priority (.release c cap) ∈ l) :
    HeldOrClear (l.foldl (fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects })
      acc).state := by
  induction l generalizing acc with
  | nil =>
    rcases h with h | ⟨_, _, h⟩
    · exact h
    · cases h
  | cons e l ih =>
    simp only [List.foldl]
    apply ih
    by_cases he : ∃ c cap, e = Sync.Effect.priority (.release c cap)
    · left; exact glueOne_clear _ _ (.inr he)
    · rcases h with h | ⟨c, cap, hm⟩
      · left; exact glueOne_clear _ _ (.inl h)
      · rcases List.mem_cons.mp hm with h' | h'
        · exact absurd ⟨c, cap, h'.symm⟩ he
        · right; exact ⟨c, cap, h'⟩

theorem stepWith_priority (h : Bool) (a : Sync.State H) (x : Sync.Input H) (hx : isPriority x = false) :
    (stepWith h a x).priority = a.priority := by
  cases x <;> first | rfl | simp [isPriority] at hx

theorem stepNow_clear (s : State H) (x : Sync.Input H) (h : HeldOrClear s) : HeldOrClear (s.stepNow x).state := by
  have hb := beforeRun_clear s x h
  unfold State.stepNow
  dsimp only
  apply afterRun_clear
  rw [← Array.foldl_toList]
  apply glueFold_clear
  cases hp : isPriority x with
  | false =>
    left
    apply preRun_clear
    rw [beforeRun_other s x hp]
    exact HeldOrClear.ofSame h (by simp only [State.unchanged, State.held]; rw [stepMachine_state, stepWith_priority _ _ _ hp]) rfl
  | true =>
    cases x with
    | priority y =>
      rcases priorityStep_clear (s.beforeRun (.priority y)).state y hb with h' | ⟨c, cap, hm⟩
      · left; exact h'
      · right
        refine ⟨c, cap, ?_⟩
        simp only [State.stepMachine, Sync.State.step, Array.toList_map, List.mem_map]
        exact ⟨_, by simpa using hm, rfl⟩
    | _ => simp [isPriority] at hp

theorem held_of {s t : State H} (h1 : t.sync = s.sync) (h2 : t.glue.launchHold = s.glue.launchHold) : t.held = s.held := by
  unfold State.held; rw [h1, h2]

theorem gate_launchHold (s : State H) (x : Sync.Input H) (tag : Option H) :
    (s.gate x tag).state.glue.launchHold = s.glue.launchHold := by
  unfold State.gate; split
  · rfl
  · split <;> rfl

theorem holdPost_launchHold (s : State H) (x : Sync.Input H) : (s.holdPost x).state.glue.launchHold = s.glue.launchHold := by
  unfold State.holdPost
  split <;> (try split) <;> (try split) <;> rfl

theorem post_launchHold (s : State H) (x : Sync.Input H) (tag : Option H) :
    (s.post x tag).state.glue.launchHold = s.glue.launchHold := by
  unfold State.post
  have h := holdPost_launchHold s x
  revert h
  cases s.holdPost x with
  | consumed s' => intro h; exact h
  | pass s' => intro h; simp only [HoldRule.state] at h; rw [gate_launchHold]; exact h

theorem fire_launchHold (s : State H) : s.fire.state.glue.launchHold = s.glue.launchHold := by
  unfold State.fire
  simp only [Stepped.then]
  have hr : ∀ t : State H, t.fireResume.state.glue.launchHold = t.glue.launchHold := by
    intro t; unfold State.fireResume
    split
    · split
      · dsimp only; split
        · rw [post_launchHold]
        · rfl
      · rfl
    · rfl
  rw [hr]
  unfold State.fireAll
  suffices ∀ (l : List Timer) (acc : Stepped H), (l.foldl (fun acc t => acc.then (·.fireOne t)) acc).state.glue.launchHold =
      acc.state.glue.launchHold from this _ _
  intro l
  induction l with
  | nil => intro acc; rfl
  | cons t l ih =>
    intro acc; simp only [List.foldl]; rw [ih]; simp only [Stepped.then, State.fireOne]; rw [post_launchHold]; rfl

theorem dropNext_launchHold (s : State H) : s.dropNext.glue.launchHold = s.glue.launchHold := by
  unfold State.dropNext; split
  · rfl
  · split <;> rfl

theorem asRun_launchHold (s : State H) (x : Sync.Input H) : (s.asRun x).1.glue.launchHold = s.glue.launchHold := by
  unfold State.asRun; split <;> rfl

theorem run_clear (s : State H) (h : HeldOrClear s) : HeldOrClear s.run.state := by
  unfold State.run
  split
  · exact HeldOrClear.ofSame h (held_of (by rw [then_sync _ _ (fun _ => rfl), fire_sync])
      (by simp only [Stepped.then]; exact fire_launchHold s)) (by rw [then_kept _ _ (fun _ => rfl), fire_kept])
  · apply stepNow_clear
    exact HeldOrClear.ofSame h (held_of (by rw [asRun_sync, fire_sync, dropNext_sync])
      (by rw [asRun_launchHold, fire_launchHold, dropNext_launchHold])) (by rw [asRun_kept, fire_kept, dropNext_kept])

theorem foldl_field {α β : Type} (P : State H → β) (l : List α) (g : Stepped H → α → Stepped H)
    (hg : ∀ acc a, P (g acc a).state = P acc.state) (init : Stepped H) : P (l.foldl g init).state = P init.state := by
  induction l generalizing init with
  | nil => rfl
  | cons a l ih => simp only [List.foldl]; rw [ih, hg]

theorem arrayFoldl_field {α β : Type} (P : State H → β) (l : Array α) (g : Stepped H → α → Stepped H)
    (hg : ∀ acc a, P (g acc a).state = P acc.state) (init : Stepped H) : P (l.foldl g init).state = P init.state := by
  rw [← Array.foldl_toList]; exact foldl_field P _ g hg init

theorem absorb_launchHold (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) :
    (s.absorb ran effects).state.glue.launchHold = s.glue.launchHold := by
  unfold State.absorb
  apply arrayFoldl_field (fun t : State H => t.glue.launchHold)
  intro acc e
  split
  · split
    · unfold State.absorbOne
      split
      · rfl
      · split <;> rfl
      · split <;> rfl
      · rfl
    · rfl
  · rfl

theorem withWake_launchHold (st : Stepped H) : st.withWake.state.glue.launchHold = st.state.glue.launchHold := by
  unfold Stepped.withWake; dsimp only; split <;> rfl

theorem step_run_clear (s : State H) (c : Clock) (h : HeldOrClear s) : HeldOrClear (s.step c .run).state := by
  unfold State.step
  dsimp only
  have hr := run_clear (s.takeClock c) (HeldOrClear.ofSame h rfl rfl)
  exact HeldOrClear.ofSame hr (held_of (by rw [withWake_sync, absorb_sync]; rfl)
    (by rw [withWake_launchHold, absorb_launchHold]; rfl)) (by rw [withWake_kept, absorb_kept]; rfl)

/-- hold_real, 3: at the release everything kept is given. A run that ends the hold gives, in its effects, every item
the hold kept (what waits for the account's idle aside, which the idle gives), and leaves nothing held kept. The
release's own order is `releaseOffers` (Task 7's: the kept reads first, then history, the validations by slot, refs by
kind and peer, the outbox as kept; `release_effects`). -/
theorem hold_delivered (s : State H) (c : Clock) (h0 : s.held = true) (h1 : (s.step c .run).state.held = false) :
    (∀ k ∈ s.glue.kept.items, (∀ e p, k ≠ .waiting e p) → k ∈ offered (s.step c .run).effects) ∧
      (s.step c .run).state.glue.kept.Clear := by
  have hc : (s.step c .run).state.glue.kept.Clear := by
    rcases step_run_clear s c (.inl h0) with h | h
    · rw [h1] at h; cases h
    · exact h
  refine ⟨fun k hk hw => ?_, hc⟩
  rcases hold_keeps s c .run k hk with h | h | h
  · exfalso
    rw [has_iff] at h
    obtain ⟨e1, e2, e3, e4, e5⟩ := hc
    cases k with
    | history src e => simp [Kept.has, e1] at h
    | readState key => simp [Kept.has, e2] at h
    | refs key => simp [Kept.has, e3] at h
    | outbox e p => simp [Kept.has, e4] at h
    | waiting e p => exact hw e p rfl
    | channel e => simp [Kept.has, e5] at h
  · simp [withdraws] at h
  · exact h

/-! ### What the hold lets pass joins the inbox -/

theorem gate_pending (s : State H) (x : Sync.Input H) (tag : Option H) (q : Posted H) (hq : q ∈ s.glue.pending) :
    q ∈ (s.gate x tag).state.glue.pending := by
  unfold State.gate; split
  · simp [State.enqueue, hq]
  · split
    · simp [State.enqueue, hq]
    · exact hq
    · exact hq

theorem holdPost_pending (s : State H) (x : Sync.Input H) : (s.holdPost x).state.glue.pending = s.glue.pending := by
  unfold State.holdPost
  split <;> (try split) <;> (try split) <;> rfl

theorem post_pending (s : State H) (x : Sync.Input H) (tag : Option H) (q : Posted H) (hq : q ∈ s.glue.pending) :
    q ∈ (s.post x tag).state.glue.pending := by
  unfold State.post
  have h := holdPost_pending s x
  revert h
  cases s.holdPost x with
  | consumed s' => intro h; simp only [HoldRule.state] at h; rw [h]; exact hq
  | pass s' => intro h; simp only [HoldRule.state] at h; exact gate_pending _ _ _ _ (by rw [h]; exact hq)

theorem fire_pending (s : State H) (q : Posted H) (hq : q ∈ s.glue.pending) : q ∈ s.fire.state.glue.pending := by
  unfold State.fire
  simp only [Stepped.then]
  have hr : ∀ t : State H, q ∈ t.glue.pending → q ∈ t.fireResume.state.glue.pending := by
    intro t ht; unfold State.fireResume
    split
    · split
      · dsimp only; split
        · exact post_pending _ _ _ _ ht
        · exact ht
      · exact ht
    · exact ht
  apply hr
  unfold State.fireAll
  suffices ∀ (l : List Timer) (acc : Stepped H), q ∈ acc.state.glue.pending →
      q ∈ (l.foldl (fun acc t => acc.then (·.fireOne t)) acc).state.glue.pending from this _ _ hq
  intro l
  induction l with
  | nil => intro acc h; exact h
  | cons t l ih =>
    intro acc h; simp only [List.foldl]; apply ih
    simp only [Stepped.then, State.fireOne]; exact post_pending _ _ _ _ h

theorem absorb_pending (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) :
    (s.absorb ran effects).state.glue.pending = s.glue.pending := by
  unfold State.absorb
  apply arrayFoldl_field (fun t : State H => t.glue.pending)
  intro acc e
  split
  · split
    · unfold State.absorbOne
      split
      · rfl
      · split <;> rfl
      · split <;> rfl
      · rfl
    · rfl
  · rfl

theorem withWake_pending (st : Stepped H) : st.withWake.state.glue.pending = st.state.glue.pending := by
  unfold Stepped.withWake; dsimp only; split <;> rfl

/-- The converse (`edits_not_held`, `visible_never_held`, for the composition): once the others run, an input the hold
lets pass joins the inbox, with the host's tag, and so reaches its machine in order. -/
theorem visible_not_kept (s : State H) (c : Clock) (x : Sync.Input H) (tag : H) (s' : State H)
    (hx : (s.takeClock c).holdPost x = .pass s') (hs : s'.glue.started = true) :
    { input := x, tag := some tag } ∈ (s.step c (.post x tag)).state.glue.pending := by
  unfold State.step
  dsimp only
  rw [withWake_pending, absorb_pending]
  simp only [State.stepInput, Stepped.then]
  apply fire_pending
  unfold State.post
  rw [hx]
  simp only [State.gate, hs, if_true, State.enqueue, List.mem_append, List.mem_singleton, or_true]

end SyncCore.One

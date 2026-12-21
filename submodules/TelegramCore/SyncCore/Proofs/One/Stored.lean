import Proofs.One.RStore
import Proofs.History.Safety

/-! Every message the finer store dates lies in its chat's history (phase C4b.3a): `sw_stored_always`, every reachable
one world's `rstore` keeps `RStore.StoredOk`, which `RStore.storedB` checked on the runs until now. Each write stores in
a chat's history what it dates there: in-order delivery and the too-long write through the proved composites
(`deliverAll`, `tooLongStoreAll`), the resets' tops through theirs. Two writes date a message they did not store in that
write: an account edit, in the chat the store has the message in (the edit's record names that chat, `RecordTrue`, and
the store's message is in its id's chat, `PeersTrue`), and an account reset's top, in its own chat (`resetTop_message`).
-/

namespace Proofs

open Model SyncCore

variable {mp : Nat → List Space}

/-! ### The histories' stored ids after each write -/

theorem deliverAll_stored_mem {s : HStore} {m : Nat → List Space} {xs : List Nat} {i : Nat}
    (h : i ∈ s.stored ∨ i ∈ xs) : i ∈ (s.deliverAll m xs).stored := by
  rw [(deliverAll_mainEq s m xs).stored]; exact deliverInOrder_stored i |>.mpr h

theorem tooLongStoreAll_marks_n (m : Nat → List Space) (s : HStore) (server : List Nat) (n : Nat) :
    (tooLongStoreAll m s server n).marks = s.marks := by
  have h0 : (tooLongStore s server n).marks = s.marks := by
    unfold tooLongStore; split
    · rw [clearAboveIf_marks]; rfl
    · rfl
  unfold tooLongStoreAll; dsimp only
  split
  · rw [addIn_marks, addOthersEvery_marks]
    split
    · rw [clearTagsAboveIf_marks, foldl_field (·.marks) _ (fun t _ => addFanAllIn_marks t _ _ _) _ _, h0]
    · rw [foldl_field (·.marks) _ (fun t _ => addFanAllIn_marks t _ _ _) _ _, h0]
  · split
    · rw [clearTagsAboveIf_marks, foldl_field (·.marks) _ (fun t _ => addFanAllIn_marks t _ _ _) _ _, h0]
    · rw [foldl_field (·.marks) _ (fun t _ => addFanAllIn_marks t _ _ _) _ _, h0]

/-- `tooLongStoreAll_mainEq` for any count of stored messages. -/
theorem tooLongStoreAll_mainEq_n (m : Nat → List Space) (s : HStore) (server : List Nat) (n : Nat) :
    MainEq (tooLongStoreAll m s server n) (tooLongStore s server n) := by
  unfold tooLongStoreAll; dsimp only
  have h1 := foldl_mainEq (fun t id => t.addFanAllIn ((m id).filter (· != Space.main)) (s.anchor + 1) (id - 1))
    ((server.reverse.take n).filter fun i => !s.stored.contains i)
    (fun t _ _ => addFanAllIn_mainEq t (filter_ne_main _) _ _) (tooLongStore s server n)
  have h2 : ∀ x : HStore, MainEq x (List.foldl (fun t id => t.addFanAllIn ((m id).filter (· != Space.main)) (s.anchor + 1)
      (id - 1)) (tooLongStore s server n) ((server.reverse.take n).filter fun i => !s.stored.contains i)) →
      MainEq x (tooLongStore s server n) := fun x hx => hx.trans h1
  split
  · refine (addIn_mainEq _ pinnedSpace_ne _ _).trans ((addOthersEvery_mainEq _ _ _).trans ?_)
    split
    · exact h2 _ (clearTagsAboveIf_mainEq _ _ _)
    · exact h1
  · split
    · exact h2 _ (clearTagsAboveIf_mainEq _ _ _)
    · exact h1

theorem tooLongStoreAll_stored_mem {m : Nat → List Space} {s : HStore} {server : List Nat} {i : Nat} {n : Nat}
    (hn : server.length ≤ n) (h : i ∈ s.stored ∨ i ∈ server) : i ∈ (tooLongStoreAll m s server n).stored := by
  rw [(tooLongStoreAll_mainEq_n m s server n).stored]
  have hb : i ∈ (tooLongBase s server n).stored := by
    unfold tooLongBase
    simp only [List.mem_append, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not]
    by_cases hs : i ∈ s.stored
    · exact Or.inl hs
    · rcases h with h | h
      · exact absurd h hs
      · refine Or.inr ⟨?_, hs⟩
        rw [List.take_of_length_le (by rw [List.length_reverse]; exact hn)]; exact List.mem_reverse.mpr h
  unfold tooLongStore
  split
  · rw [clearAboveIf_stored]; exact hb
  · exact hb

theorem channelResetWrite_stored_mem (m : Nat → List Space) (s : HStore) (how : ChannelResetHow) {i : Nat}
    (h : i ∈ s.stored) : i ∈ (channelResetWrite m s how false).stored := by
  rw [(channelResetWrite_mainEq m s how false).stored]; exact channelResetStoreAll_stored_mem m s how i h

/-- A way with a top stores it. -/
theorem channelResetWrite_top_mem (m : Nat → List Space) (s : HStore) {how : ChannelResetHow} {top : Nat}
    (h : how = .past top ∨ how = .atAnswer top ∨ how = .ahead top ∨ how = .fresh top) :
    top ∈ (channelResetWrite m s how false).stored := by
  rw [(channelResetWrite_mainEq m s how false).stored]
  have hb : ∀ c, top ∈ (chTopClear m (channelResetHoles s) c top).stored := fun c =>
    ((chTopClear_facts m (channelResetHoles s) c top).1 top).mpr (Or.inr rfl)
  rcases h with rfl | rfl | rfl | rfl
  · rw [channelResetStoreAll_past]; exact hb _
  · rw [channelResetStoreAll_atAnswer]; split <;> exact hb _
  · rw [channelResetStoreAll_ahead]; exact hb _
  · rw [channelResetStoreAll_fresh]; exact hb _

/-! ### A chat whose dated ids lie in its history -/

/-- Every id `c` dates lies in its history, or is excused by `g` (a history fill found it gone before the store heard). -/
def _root_.Model.RChat.Ok (c : RChat) (g : Nat → Prop) : Prop :=
  ∀ id, (c.dates.lookup id).isSome = true → id ∈ c.history.stored ∨ g id

theorem rchatOk_empty {g : Nat → Prop} : RChat.Ok {} g := fun _ h => by simp [List.lookup] at h

theorem _root_.Model.RChat.Ok.putDate {c : RChat} {g : Nat → Prop} (h : c.Ok g) {id : Nat} (hi : id ∈ c.history.stored ∨ g id) (m : StoredMessage) :
    (c.putDate id m).Ok g := by
  intro j hj
  rw [putDate_lookup] at hj
  show j ∈ c.history.stored ∨ g j
  by_cases e : j = id
  · subst e; exact hi
  · rw [if_neg e] at hj; exact h j hj

theorem _root_.Model.RChat.Ok.eraseDate {c : RChat} {g : Nat → Prop} (h : c.Ok g) (id : Nat) : (c.eraseDate id).Ok g := by
  intro j hj
  rw [eraseDate_lookup] at hj
  show j ∈ c.history.stored ∨ g j
  by_cases e : j = id
  · rw [if_pos e] at hj; cases hj
  · rw [if_neg e] at hj; exact h j hj

theorem _root_.Model.RChat.Ok.withHistory {c : RChat} {g : Nat → Prop} {h : HStore}
    (hs : ∀ id, (c.dates.lookup id).isSome = true → id ∈ h.stored ∨ g id) :
    (c.withHistory h).Ok g := by
  intro j hj
  show j ∈ h.raised.stored ∨ g j
  rw [raised_stored]; exact hs j hj

theorem putDates_history (ms : List (Nat × StoredMessage)) : ∀ (c : RChat),
    (ms.foldl (fun c x => c.putDate x.1 x.2) c).history = c.history := by
  induction ms with
  | nil => intro c; rfl
  | cons x rest ih => intro c; simp only [List.foldl_cons]; rw [ih]; rfl

theorem putDates_dated (ms : List (Nat × StoredMessage)) : ∀ (c : RChat) (id : Nat),
    ((ms.foldl (fun c x => c.putDate x.1 x.2) c).dates.lookup id).isSome = true →
      (c.dates.lookup id).isSome = true ∨ id ∈ ms.map (·.1) := by
  induction ms with
  | nil => intro c id h; exact .inl h
  | cons x rest ih =>
    intro c id h
    simp only [List.foldl_cons] at h
    rcases ih _ id h with h1 | h1
    · rw [putDate_lookup] at h1
      by_cases e : id = x.1
      · exact .inr (by simp [e])
      · rw [if_neg e] at h1; exact .inl h1
    · exact .inr (List.mem_cons_of_mem _ h1)

theorem _root_.Model.RChat.Ok.deliver {c : RChat} {g : Nat → Prop} (h : c.Ok g) (ms : List (Nat × StoredMessage)) : (c.deliver mp ms).Ok g := by
  unfold RChat.deliver
  apply RChat.Ok.withHistory
  intro id hd
  rcases putDates_dated ms c id hd with h1 | h1
  · exact (h id h1).imp_left fun h => deliverAll_stored_mem (.inl h)
  · exact .inl (deliverAll_stored_mem (.inr (mem_idsOnce.mpr h1)))

theorem _root_.Model.RChat.Ok.deliverHistory {c : RChat} {g : Nat → Prop} (h : c.Ok g) (ids : List Nat) : (c.deliverHistory mp ids).Ok g := by
  unfold RChat.deliverHistory
  exact RChat.Ok.withHistory fun id hd => (h id hd).imp_left fun h => deliverAll_stored_mem (.inl h)

theorem _root_.Model.RChat.deliverHistory_stored_mem {c : RChat} {ids : List Nat} {i : Nat} (hi : i ∈ c.history.stored ∨ i ∈ ids) :
    i ∈ (c.deliverHistory mp ids).history.stored := by
  show i ∈ (c.history.deliverAll mp (idsOnce ids)).raised.stored
  rw [raised_stored]; exact deliverAll_stored_mem (hi.imp_right mem_idsOnce.mpr)

theorem _root_.Model.RChat.Ok.edit {c : RChat} {g : Nat → Prop} (h : c.Ok g) (id : Nat) (m : StoredMessage) : (c.edit id m).Ok g := by
  unfold RChat.edit
  split
  · rename_i hd; exact h.putDate (h id hd) m
  · exact h

theorem _root_.Model.RChat.Ok.delete {c : RChat} {g : Nat → Prop} (h : c.Ok g) (id : Nat) : (c.delete id).Ok g := by
  intro j hj
  have hj' : ((c.eraseDate id).dates.lookup j).isSome = true := hj
  rw [eraseDate_lookup] at hj'
  show j ∈ c.history.stored.filter (· != id) ∨ g j
  by_cases e : j = id
  · rw [if_pos e] at hj'; cases hj'
  · rw [if_neg e] at hj'
    exact (h j hj').imp_left fun h => List.mem_filter.mpr ⟨h, by simpa using e⟩

theorem _root_.Model.RChat.Ok.tooLong {c : RChat} {g : Nat → Prop} (h : c.Ok g) (ms : List (Nat × StoredMessage)) : (c.tooLong mp ms).Ok g := by
  unfold RChat.tooLong
  apply RChat.Ok.withHistory
  intro id hd
  have hl : (idsOnce (ms.map (·.1))).length ≤ ms.length := Nat.le_trans (idsOnce_length_le _) (Nat.le_of_eq (List.length_map _))
  rcases putDates_dated ms c id hd with h1 | h1
  · exact (h id h1).imp_left fun h => tooLongStoreAll_stored_mem hl (.inl h)
  · exact .inl (tooLongStoreAll_stored_mem hl (.inr (mem_idsOnce.mpr h1)))

theorem _root_.Model.RChat.tooLong_history (c : RChat) (ms : List (Nat × StoredMessage)) :
    (c.tooLong mp ms).history = (tooLongStoreAll mp c.history (idsOnce (ms.map (·.1))) ms.length).raised := rfl

theorem _root_.Model.RChat.accountReset_history_top (c : RChat) {t : ResetTop} {top : Nat} (hl : t.listed = true)
    (ht : t.top = some top) (past : Bool) :
    (c.accountReset mp t past).history = (if past then accountResetPastStoreAll mp c.history top
      else accountResetStoreAll mp c.history [top]).raised := by
  obtain ⟨peer, top', message, listed⟩ := t
  simp only at hl ht; subst hl; subst ht; rfl

theorem _root_.Model.RChat.accountReset_history_other (c : RChat) {t : ResetTop} (h : ∀ top, t.listed = true → t.top ≠ some top)
    (past : Bool) :
    (c.accountReset mp t past).history = (if t.listed && past then accountResetPastNoTopAll c.history
      else accountResetStoreAll mp c.history []).raised := by
  obtain ⟨peer, top', message, listed⟩ := t
  cases listed <;> cases top' <;> try rfl
  exact absurd rfl (h _ rfl)

/-- A chat's account reset keeps its dated ids in its history, and stores a listed top. -/
theorem _root_.Model.RChat.Ok.accountReset {c : RChat} {g : Nat → Prop} (h : c.Ok g) (t : ResetTop) (past : Bool) :
    (c.accountReset mp t past).Ok g ∧
      ∀ top, t.listed = true → t.top = some top → top ∈ (c.accountReset mp t past).history.stored := by
  have hd : ∀ id, ((c.accountReset mp t past).dates.lookup id).isSome = true →
      (c.dates.lookup id).isSome = true ∧ (t.listed = true → past = false → ∃ top, t.top = some top ∧ id ≤ top) := by
    intro id hid
    rw [accountReset_dates] at hid
    by_cases hc : (t.listed && !past) = true
    · have e : (c.dates.filter fun x => !t.top.all (· < x.1)).lookup id =
          if (!t.top.all (· < id)) = true then c.dates.lookup id else none :=
        lookup_filter_key c.dates (fun k => !t.top.all (· < k)) id
      rw [if_pos hc, e] at hid
      split at hid
      · rename_i hq
        refine ⟨hid, fun _ _ => ?_⟩
        cases ht : t.top with
        | none => rw [ht] at hq; simp at hq
        | some top => rw [ht] at hq; refine ⟨top, rfl, ?_⟩; simp at hq; omega
      · cases hid
    · rw [if_neg hc] at hid
      refine ⟨hid, fun hl hp => absurd (by rw [hl, hp]; rfl) hc⟩
  refine ⟨fun id hid => ?_, fun top hl ht => ?_⟩
  · obtain ⟨hc, hcond⟩ := hd id hid
    rcases h id hc with hi | hi
    case inr => exact .inr hi
    refine .inl ?_
    by_cases hlt : ∃ top, t.listed = true ∧ t.top = some top
    · obtain ⟨top, hl, ht⟩ := hlt
      rw [RChat.accountReset_history_top c hl ht, raised_stored]
      cases past with
      | true => exact ((accountResetPast_facts mp c.history top).1 id).mpr (.inl hi)
      | false =>
        obtain ⟨top', ht', hle⟩ := hcond hl rfl
        rw [ht] at ht'; cases ht'
        exact ((accountReset_some mp c.history (server := [top]) rfl).1 id).mpr ⟨.inl hi, hle⟩
    · rw [RChat.accountReset_history_other c (fun top hl ht => hlt ⟨top, hl, ht⟩), raised_stored]
      cases t.listed && past with
      | true =>
        show id ∈ (accountResetPastNoTopAll c.history).stored
        rw [(accountResetPastNoTop_facts c.history).1]; exact hi
      | false =>
        show id ∈ (accountResetStoreAll mp c.history []).stored
        rw [(accountReset_none mp c.history (server := []) rfl).1]; exact hi
  · rw [RChat.accountReset_history_top c hl ht, raised_stored]
    cases past with
    | true => exact ((accountResetPast_facts mp c.history top).1 top).mpr (.inr rfl)
    | false =>
      exact ((accountReset_some mp c.history (server := [top]) rfl).1 top).mpr ⟨.inr rfl, Nat.le_refl _⟩

/-! ### The store -/

/-- Every id a chat or a channel of `r` dates lies in its history, or a history fill found it gone before the store heard
(`RStore.gone`): `RStore.storedB`'s clauses. -/
def _root_.Model.RStore.StoredOk (r : RStore) : Prop :=
  (∀ p, (r.chat p).Ok fun id => (p, id) ∈ r.gone) ∧ ∀ ch, (r.channel ch).Ok fun id => (.channel ⟨ch⟩, id) ∈ r.gone

theorem storedOk_ofStore (s : Store) : (RStore.ofStore s).StoredOk :=
  ⟨fun _ => by unfold RStore.chat RStore.ofStore; exact rchatOk_empty,
   fun _ => by unfold RStore.channel RStore.ofStore; exact rchatOk_empty⟩

theorem storedOk_congr {r r' : RStore} (hc : r'.chats = r.chats) (hch : r'.channels = r.channels) (hg : r'.gone = r.gone)
    (h : r.StoredOk) : r'.StoredOk :=
  ⟨fun p => by rw [chat_eq_of_chats hc, hg]; exact h.1 p, fun ch => by rw [channel_eq_of_channels hch, hg]; exact h.2 ch⟩

theorem storedOk_fold {α : Type} (f : RStore → α → RStore) (hf : ∀ r x, r.StoredOk → (f r x).StoredOk) :
    ∀ (l : List α) (r : RStore), r.StoredOk → (l.foldl f r).StoredOk
  | [], _, h => h
  | x :: xs, r, h => storedOk_fold f hf xs (f r x) (hf r x h)

theorem storedOk_setChat {r : RStore} (h : r.StoredOk) (p : PeerId) {c : RChat}
    (hc : c.Ok fun id => (p, id) ∈ r.gone) : (r.setChat p c).StoredOk :=
  ⟨fun q => by rw [chat_setChat]; split; (rename_i e; subst e; exact hc); exact h.1 q, fun ch => h.2 ch⟩

theorem storedOk_setChannel {r : RStore} (h : r.StoredOk) (ch : Nat) {c : RChat}
    (hc : c.Ok fun id => (.channel ⟨ch⟩, id) ∈ r.gone) :
    (r.setChannel ch c).StoredOk :=
  ⟨fun p => h.1 p, fun q => by rw [channel_setChannel]; split; (rename_i e; subst e; exact hc); exact h.2 q⟩

theorem storedOk_keep {r : RStore} (h : r.StoredOk) (ch id : Nat) : (r.keep ch id).StoredOk := by
  unfold RStore.keep; split; exact h; exact h

theorem storedOk_unkeep {r : RStore} (h : r.StoredOk) (ch id : Nat) : (r.unkeep ch id).StoredOk := h

theorem storedOk_keepAbove {r : RStore} (h : r.StoredOk) (cs : ChannelStore) (ch : Nat) (top : Option Nat) :
    (r.keepAbove cs ch top).StoredOk := by
  rw [← keepAbove_eq]; exact storedOk_fold _ (fun r id h => storedOk_keep h ch id) _ _ h

theorem keepAbove_channel (r : RStore) (cs : ChannelStore) (ch : Nat) (top : Option Nat) (q : Nat) :
    (r.keepAbove cs ch top).channel q = r.channel q := by
  rw [← keepAbove_eq]; exact keepAll_channel ch q _ r

theorem storedOk_eraseAccount {r : RStore} (h : r.StoredOk) (id : Nat) : (r.eraseAccount id).StoredOk :=
  ⟨fun q => by rw [chat_eraseAccount]; exact (h.1 q).eraseDate id, fun ch => h.2 ch⟩

theorem eraseAccount_history (r : RStore) (id : Nat) (q : PeerId) :
    ((r.eraseAccount id).chat q).history = (r.chat q).history := by
  rw [chat_eraseAccount]; rfl

/-- An account message dated in its chat, which stores it. -/
theorem storedOk_putAccount {r : RStore} (h : r.StoredOk) {id : Nat} {m : StoredMessage}
    (hi : id ∈ (r.chat m.peer).history.stored ∨ (m.peer, id) ∈ r.gone) : (r.putAccount id m).StoredOk := by
  unfold RStore.putAccount
  refine storedOk_setChat (storedOk_eraseAccount h id) _ ((storedOk_eraseAccount h id).1 m.peer |>.putDate ?_ m)
  rw [eraseAccount_history]; exact hi

theorem putAccount_history (r : RStore) (id : Nat) (m : StoredMessage) (q : PeerId) :
    ((r.putAccount id m).chat q).history = (r.chat q).history := by
  unfold RStore.putAccount
  rw [chat_setChat]
  split
  · rename_i e; subst e; show ((r.eraseAccount id).chat m.peer).history = _; rw [eraseAccount_history]
  · rw [eraseAccount_history]

theorem storedOk_deleteAll {r : RStore} (h : r.StoredOk) (id : Nat) :
    ({ r with chats := r.chats.map fun x => (x.1, x.2.delete id) } : RStore).StoredOk :=
  ⟨fun q => by rw [chat_deleteAll]; exact (h.1 q).delete id, fun ch => h.2 ch⟩

/-! ### A channel's writes -/

theorem storedOk_applyChannelUpdate {r : RStore} (h : r.StoredOk) (ch : Nat) (u : UpdateRecord Unit) :
    (r.applyChannelUpdate ch u).StoredOk := by
  unfold RStore.applyChannelUpdate
  cases u.kind with
  | newMessage m => exact storedOk_setChannel h ch ((h.2 ch).deliver _)
  | edit m => exact storedOk_setChannel h ch ((h.2 ch).edit _ _)
  | delete ids =>
    simp only; rw [← Array.foldl_toList]
    exact storedOk_fold _ (fun r id h => storedOk_unkeep (storedOk_setChannel h ch ((h.2 ch).delete id)) ch id) _ _ h
  | webPage => exact h
  | other => exact h

theorem storedOk_channelContent {r : RStore} (h : r.StoredOk) (cs : ChannelStore) (plan : Channels.WritePlan Unit) :
    (r.channelContent cs plan).StoredOk := by
  unfold RStore.channelContent
  cases plan.hole with
  | some top =>
    have hk := storedOk_keepAbove h cs plan.channel.id top
    exact storedOk_fold _ (fun r x h => storedOk_unkeep h _ _) _ _
      (storedOk_setChannel hk _ ((hk.2 _).tooLong _))
  | none =>
    exact storedOk_fold _ (fun r x h => storedOk_unkeep h _ _) _ _ (storedOk_setChannel h _ ((h.2 _).deliver _))

theorem storedOk_setChannelState {r : RStore} (h : r.StoredOk) (ch : Nat) (st : Channels.ChannelState) :
    (r.setChannelState ch st).StoredOk := h

theorem storedOk_commitChannel {r : RStore} (h : r.StoredOk) (cs : ChannelStore) (plan : Channels.WritePlan Unit) :
    (r.commitChannel cs plan).StoredOk := by
  unfold RStore.commitChannel
  have hw : ((plan.updates.foldl (fun (r : RStore) u => r.applyChannelUpdate plan.channel.id u)
      (r.channelContent cs plan)).setChannelState plan.channel.id plan.state).StoredOk := by
    rw [← Array.foldl_toList]
    exact storedOk_fold _ (fun r u h => storedOk_applyChannelUpdate h _ u) _ _ (storedOk_channelContent h cs plan)
  split
  · exact hw
  · exact hw

theorem storedOk_resetHistory {r : RStore} (h : r.StoredOk) (ch : Nat) (how : ChannelResetHow) :
    (r.resetHistory ch how).StoredOk :=
  storedOk_setChannel h ch (RChat.Ok.withHistory fun id hd => (h.2 ch id hd).imp_left (channelResetWrite_stored_mem _ _ how))

theorem resetHistory_top_mem (r : RStore) (ch : Nat) {how : ChannelResetHow} {top : Nat}
    (hh : how = .past top ∨ how = .atAnswer top ∨ how = .ahead top ∨ how = .fresh top) :
    top ∈ ((r.resetHistory ch how).channel ch).history.stored := by
  unfold RStore.resetHistory
  rw [channel_setChannel, if_pos rfl]
  show top ∈ (channelResetWrite r.spacesOf (r.channel ch).history how false).raised.stored
  rw [raised_stored]; exact channelResetWrite_top_mem _ _ hh

/-- A reset's top dated in a channel that stores it. -/
theorem storedOk_putTopDate {r : RStore} (h : r.StoredOk) (ch : Nat) {top : Option Nat}
    (ht : ∀ id, top = some id → id ∈ (r.channel ch).history.stored) (msg : Option StoredMessage) :
    (r.putTopDate ch top msg).StoredOk := by
  unfold RStore.putTopDate
  split
  · rename_i id m
    exact storedOk_unkeep (storedOk_setChannel h ch ((h.2 ch).putDate (.inl (ht id rfl)) m)) ch id
  · exact h

theorem storedOk_resetChannelOf {r : RStore} (h : r.StoredOk) (cs : ChannelStore) (server : Server)
    (d : Nat × Nat × ResetTop) : (r.resetChannelOf cs server d).StoredOk := by
  obtain ⟨ch, pts, t⟩ := d
  unfold RStore.resetChannelOf
  dsimp only
  -- the history reset with `how`, then the top dated (after the kept posts, or not): `how` stores the top
  have P : ∀ how : ChannelResetHow,
      (∀ id, t.top = some id → how = .past id ∨ how = .atAnswer id ∨ how = .ahead id ∨ how = .fresh id) →
      ((r.resetHistory ch how).putTopDate ch t.top t.message).StoredOk ∧
      (((r.resetHistory ch how).keepAbove cs ch t.top).putTopDate ch t.top t.message).StoredOk := by
    intro how hh
    refine ⟨storedOk_putTopDate (storedOk_resetHistory h ch how) ch (fun id e => resetHistory_top_mem r ch (hh id e)) _,
      storedOk_putTopDate (storedOk_keepAbove (storedOk_resetHistory h ch how) _ _ _) ch (fun id e => ?_) _⟩
    rw [keepAbove_channel]; exact resetHistory_top_mem r ch (hh id e)
  split
  · split
    · rename_i current _
      split
      · split
        · exact storedOk_resetHistory h ch _
        · exact (P _ (fun id e => by rw [e]; exact .inl rfl)).1
      · split
        · exact (P _ (fun id e => by rw [e]; dsimp only; first | (split <;> simp) | simp)).2
        · exact storedOk_setChannelState (P _ (fun id e => by rw [e]; dsimp only; first | (split <;> simp) | simp)).2 _ _
    · exact storedOk_setChannelState (P _ (fun id e => by rw [e]; exact .inr (.inr (.inr rfl)))).2 _ _
  · exact storedOk_resetHistory h ch _

theorem storedOk_resetChannels (server : Server) : ∀ (ds : List (Nat × Nat × ResetTop)) {r : RStore} (cs : ChannelStore),
    r.StoredOk → (r.resetChannels cs server ds).StoredOk
  | [], _, _, h => h
  | d :: ds, r, cs, h => storedOk_resetChannels server ds _ (storedOk_resetChannelOf h cs server d)

/-! ### The account's writes -/

theorem peersTrue_put {s : Store} {srv : Server} (hp : PeersTrue s srv) {m : MessageRecord Unit} (hr : RecordTrue srv m) :
    PeersTrue (s.put m) srv := by
  intro id v hv
  rw [message_put] at hv
  split at hv
  · rename_i e; cases hv; obtain ⟨c, hc, hpeer⟩ := hr; exact ⟨c, e ▸ hc, hpeer⟩
  · exact hp id v hv

theorem peersTrue_eraseAll {s : Store} {srv : Server} (hp : PeersTrue s srv) (ids : List Nat) :
    PeersTrue (ids.foldl Store.erase s) srv := by
  intro id v hv
  rw [message_eraseAll] at hv
  split at hv
  · cases hv
  · exact hp id v hv

theorem peersTrue_applyUpdate {s : Store} {srv : Server} (hp : PeersTrue s srv) {u : UpdateRecord Unit}
    (hr : ∀ x, (u.kind = .newMessage x ∨ u.kind = .edit x) → RecordTrue srv x) : PeersTrue (s.applyUpdate u) srv := by
  unfold Store.applyUpdate
  cases hk : u.kind with
  | newMessage x => exact peersTrue_put hp (hr x (.inl hk))
  | edit x =>
    show PeersTrue (s.edit x) srv
    unfold Store.edit; split
    · exact peersTrue_put hp (hr x (.inr hk))
    · exact hp
  | delete ids => simp only; rw [← Array.foldl_toList]; exact peersTrue_eraseAll hp _
  | webPage => exact hp
  | other => exact hp

/-- An account update: a new message stored in its chat's history and dated there; an edit dated in the chat that dates
the message, which is the edit's (both the id's chat, `PeersTrue`, `RecordTrue`); a deletion out of every chat. -/
theorem storedOk_applyAccountUpdate {r : RStore} {s : Store} {srv : Server} (h : r.StoredOk) (a : AcctRef r s)
    (hp : PeersTrue s srv) {u : UpdateRecord Unit} (hr : ∀ x, (u.kind = .newMessage x ∨ u.kind = .edit x) → RecordTrue srv x) :
    (r.applyAccountUpdate u).StoredOk := by
  unfold RStore.applyAccountUpdate
  cases hk : u.kind with
  | newMessage m =>
    simp only
    have h1 := storedOk_setChat h m.key.peer ((h.1 m.key.peer).deliverHistory (mp := r.spacesOf) [m.key.id])
    refine storedOk_putAccount h1 (.inl ?_)
    show m.key.id ∈ ((r.setChat m.key.peer _).chat m.key.peer).history.stored
    rw [chat_setChat, if_pos rfl]
    exact RChat.deliverHistory_stored_mem (.inr (List.mem_singleton_self _))
  | edit m =>
    simp only
    split
    · rename_i hd
      rw [datesAccount_eq a] at hd
      obtain ⟨v, hv⟩ := Option.isSome_iff_exists.mp hd
      have hdate := a v.peer m.key.id
      rw [hv, filter_peer_eq] at hdate
      have hin := (h.1 v.peer) m.key.id (by rw [hdate]; rfl)
      obtain ⟨c, hc, hcp⟩ := hp m.key.id v hv
      obtain ⟨c', hc', hcp'⟩ := hr m (.inr hk)
      rw [hc] at hc'; cases hc'
      refine storedOk_putAccount h ?_
      show m.key.id ∈ (r.chat m.key.peer).history.stored ∨ (m.key.peer, m.key.id) ∈ r.gone
      rw [← hcp', hcp]; exact hin
    · exact h
  | delete ids =>
    simp only; rw [← Array.foldl_toList]
    exact storedOk_fold _ (fun r id h => storedOk_deleteAll h id) _ _ h
  | webPage => exact h
  | other => exact h

theorem storedOk_updateAll {srv : Server} : ∀ (us : List (UpdateRecord Unit)) {r : RStore} {s : Store},
    r.StoredOk → AcctRef r s → PeersTrue s srv →
    (∀ u ∈ us, ∀ x, (u.kind = .newMessage x ∨ u.kind = .edit x) → RecordTrue srv x) →
    (us.foldl RStore.applyAccountUpdate r).StoredOk
  | [], _, _, h, _, _, _ => h
  | u :: rest, r, s, h, a, hp, hr => by
    simp only [List.foldl_cons]
    exact storedOk_updateAll rest (storedOk_applyAccountUpdate h a hp (hr u (List.mem_cons_self ..)))
      (acct_applyUpdate a u) (peersTrue_applyUpdate hp (hr u (List.mem_cons_self ..)))
      (fun u' hu' => hr u' (List.mem_cons_of_mem _ hu'))

theorem storedOk_putAll : ∀ (ms : List (MessageRecord Unit)) (r : RStore), r.StoredOk →
    (∀ m ∈ ms, m.key.id ∈ (r.chat m.key.peer).history.stored) →
    (ms.foldl (fun r m => r.putAccount m.key.id (StoredMessage.ofRecord m)) r).StoredOk
  | [], _, h, _ => h
  | m :: rest, r, h, hin => by
    simp only [List.foldl_cons]
    refine storedOk_putAll rest _ (storedOk_putAccount h (.inl (hin m (List.mem_cons_self ..)))) (fun m' hm' => ?_)
    rw [putAccount_history]; exact hin m' (List.mem_cons_of_mem _ hm')

/-- The plan's messages delivered in order, a batch per chat: every chat keeps what it stored, and each message's chat
stores it. -/
theorem delivered_fold (ms : List (MessageRecord Unit)) : ∀ (peers : List PeerId) (r : RStore), r.StoredOk →
    let d := peers.foldl (fun r p => r.setChat p ((r.chat p).deliverHistory mp ((ms.filter (·.key.peer == p)).map (·.key.id)))) r
    d.StoredOk ∧ (∀ q, ∀ i ∈ (r.chat q).history.stored, i ∈ (d.chat q).history.stored) ∧
      ∀ m ∈ ms, m.key.peer ∈ peers → m.key.id ∈ (d.chat m.key.peer).history.stored
  | [], r, h => ⟨h, fun _ _ hi => hi, fun _ _ hp => by cases hp⟩
  | p :: rest, r, h => by
    intro d
    let r1 := r.setChat p ((r.chat p).deliverHistory mp ((ms.filter (·.key.peer == p)).map (·.key.id)))
    have h1 : r1.StoredOk := storedOk_setChat h p ((h.1 p).deliverHistory _)
    have hgrow1 : ∀ q, ∀ i ∈ (r.chat q).history.stored, i ∈ (r1.chat q).history.stored := by
      intro q i hi
      show i ∈ ((r.setChat p _).chat q).history.stored
      rw [chat_setChat]; split
      · rename_i e; subst e; exact RChat.deliverHistory_stored_mem (.inl hi)
      · exact hi
    obtain ⟨hd, hgrow, hms⟩ := delivered_fold ms rest r1 h1
    refine ⟨hd, fun q i hi => hgrow q i (hgrow1 q i hi), fun m hm hpm => ?_⟩
    by_cases hmp : m.key.peer = p
    · apply hgrow
      show m.key.id ∈ ((r.setChat p _).chat m.key.peer).history.stored
      rw [chat_setChat, if_pos hmp]
      refine RChat.deliverHistory_stored_mem (.inr ?_)
      exact List.mem_map.mpr ⟨m, List.mem_filter.mpr ⟨hm, by simpa using hmp⟩, rfl⟩
    · exact hms m hm (by rcases List.mem_cons.mp hpm with e | e; exact absurd e hmp; exact e)

/-- An account plan's commit: its messages delivered and dated in their chats, its updates as above. -/
theorem storedOk_commitAccount {r : RStore} {s : Store} {srv : Server} (h : r.StoredOk) (a : AcctRef r s)
    (hp : PeersTrue s srv) {plan : Account.WritePlan Unit} (hr : RecordsTrue srv plan) :
    (r.commitAccount plan).StoredOk := by
  obtain ⟨hd, -, hms⟩ := delivered_fold (mp := r.spacesOf) plan.messages.toList ((plan.messages.toList.map (·.key.peer)).eraseDups) r h
  have hdated := storedOk_putAll plan.messages.toList _ hd
    (fun m hm => hms m hm (List.mem_eraseDups.mpr (List.mem_map.mpr ⟨m, hm, rfl⟩)))
  have ha := acct_putAll (acctRef_congr (chat_histories r.spacesOf r plan.messages.toList
    ((plan.messages.toList.map (·.key.peer)).eraseDups)) a) plan.messages.toList
  have hpp : PeersTrue (plan.messages.toList.foldl Store.put s) srv := by
    have : ∀ (ms : List (MessageRecord Unit)) (s : Store), PeersTrue s srv → (∀ m ∈ ms, RecordTrue srv m) →
        PeersTrue (ms.foldl Store.put s) srv := by
      intro ms; induction ms with
      | nil => intro s hs _; exact hs
      | cons m rest ih =>
        intro s hs hm; simp only [List.foldl_cons]
        exact ih _ (peersTrue_put hs (hm m (List.mem_cons_self ..))) (fun m' hm' => hm m' (List.mem_cons_of_mem _ hm'))
    exact this _ s hp hr.1
  have hc := storedOk_updateAll plan.updates.toList hdated ha hpp hr.2
  unfold RStore.commitAccount
  simp only [← Array.foldl_toList]
  split
  · exact storedOk_congr rfl rfl rfl hc
  · exact hc

/-! ### The account reset's chats -/

/-- A chat's account reset: its history reset and its listed top's message dated in its chat (`hm`: the message is the
chat's). -/
theorem storedOk_resetChat {r : RStore} (h : r.StoredOk) (t : ResetTop) (past : Bool)
    (hm : ∀ m, t.message = some m → m.peer = t.peer) : (r.resetChat t past).StoredOk := by
  obtain ⟨hok, htop⟩ := (h.1 t.peer).accountReset (mp := r.spacesOf) t past
  have h1 := storedOk_setChat h t.peer hok
  unfold RStore.resetChat
  split
  · rename_i id m hl ht hmsg
    refine storedOk_putAccount h1 (.inl ?_)
    rw [hm m hmsg, chat_setChat, if_pos rfl]; exact htop id hl ht
  · exact storedOk_eraseAccount h1 _
  · exact h1

theorem storedOk_resetChats (past : Bool) : ∀ (tops : List ResetTop) {r : RStore}, r.StoredOk →
    (∀ t ∈ tops, ∀ m, t.message = some m → m.peer = t.peer) →
    (tops.foldl (fun r t => r.resetChat t past) r).StoredOk
  | [], _, h, _ => h
  | t :: rest, r, h, hm => by
    simp only [List.foldl_cons]
    exact storedOk_resetChats past rest (storedOk_resetChat h t past (hm t (List.mem_cons_self ..)))
      (fun t' ht' => hm t' (List.mem_cons_of_mem _ ht'))

theorem storedOk_accountReset {r : RStore} (h : r.StoredOk) (v : World) (answer : Token × Nat × List ResetTop)
    (dialogs : List (Nat × Nat × ResetTop)) (hm : ∀ t ∈ answer.2.2, ∀ m, t.message = some m → m.peer = t.peer) :
    (r.accountReset v answer dialogs).StoredOk := by
  unfold RStore.accountReset
  dsimp only
  apply storedOk_resetChannels
  have hc := storedOk_resetChats (decide (answer.2.1 < v.store.pts)) answer.2.2 h hm
  split
  · exact hc
  · exact storedOk_congr rfl rfl rfl hc

theorem storedOk_firstLaunch {r : RStore} (h : r.StoredOk) (v : World) (answer : Token × AccountState × List ResetTop)
    (dialogs : List (Nat × Nat × ResetTop)) (hm : ∀ t ∈ answer.2.2, ∀ m, t.message = some m → m.peer = t.peer) :
    (r.firstLaunch v answer dialogs).StoredOk := by
  unfold RStore.firstLaunch
  exact storedOk_resetChannels _ _ _ (storedOk_congr rfl rfl rfl (storedOk_resetChats false answer.2.2 h hm))

/-- A page's tops: each top's message is its chat's (`resetTop_message`). -/
theorem pageTops_message_peer {shape : Shape} {sa : Server} (hnd : shape.chats.Nodup) (ha : ServerReachable shape sa)
    (listed : Peer → Bool) : ∀ t ∈ pageTops sa listed, ∀ m, t.message = some m → m.peer = t.peer := by
  intro t ht m hm
  unfold pageTops at ht
  obtain ⟨st, hst, rfl⟩ := List.mem_map.mp ht
  exact resetTop_message hnd ha hst hm

/-! ### Every M3 move, every reachable one world -/

/-- A plan the store can take carries records of their ids' chats. -/
theorem recordsTrue_of_planOk {shape : Shape} {s : Server} (h : ServerReachable shape s) {limits : Limits}
    {p : Account.WritePlan Unit} (hp : PlanOk s limits p) : RecordsTrue s p := by
  rcases hp with ⟨st, gs, src, rfl, hg⟩ | ⟨basis, limit, a, hpl, ha⟩
  · exact recordsTrue_batch h hg
  · have hq : ∃ q, Account.differencePlan basis a = some q ∧ q.messages = p.messages ∧ q.updates = p.updates := by
      rcases hpl with hpl | hpl
      · exact ⟨p, hpl, rfl, rfl⟩
      · obtain ⟨q, hq, rfl⟩ := extensionDifferencePlan_eq hpl; exact ⟨q, hq, rfl, rfl⟩
    obtain ⟨q, hq, hm, hu⟩ := hq
    have hrq : RecordsTrue s q := by
      rcases ha with (⟨e, rfl⟩ | ⟨_, rfl⟩) | ⟨shape0, s₀, hr0, hext, hans⟩
      · simp [Account.differencePlan] at hq
      · simp [Account.differencePlan] at hq
      · exact recordsTrue_difference hr0 hext (difference_limit_free hans hq) hq
    unfold RecordsTrue at hrq ⊢; rw [← hm, ← hu]; exact hrq

/-- A commit effect of a core the world runs carries a plan the store can take. -/
theorem proc_commit_planOk {s : Server} {limits : Limits} {core : Option (Account.State Unit)} {E : List (Account.Effect Unit)}
    {R I T} (pr : Proc s limits core E R I T) {i : Nat} {t : Token} {plan : Account.WritePlan Unit}
    (he : E[i]? = some (.commit t plan)) : PlanOk s limits plan := by
  have hmem := List.mem_of_getElem? he
  cases hc : core with
  | none => rw [(pr.idle hc).1] at hmem; cases hmem
  | some c => exact ((pr.inv c hc).commitHead t plan hmem).2

/-- Every M3 move's write keeps the finer store's dated ids in its histories. -/
theorem storedOk_afterMain {v v' : World} (inv : Inv v) {r : RStore} (hr : RStore.Refines r v.store) (h : r.StoredOk)
    (c : Choice) : (r.afterMain v c v').StoredOk := by
  obtain ⟨shape, hnd, hsr⟩ := inv.shape
  have hp := inv.store.peers
  unfold RStore.afterMain
  split
  · exact h
  · cases c with
    | perform i =>
      dsimp only
      refine storedOk_congr rfl rfl rfl ?_
      split
      · rename_i t plan he
        exact storedOk_commitAccount h hr.account hp (recordsTrue_of_planOk hsr (proc_commit_planOk inv.app he))
      · exact h
    | extPerform i =>
      dsimp only
      split
      · rename_i t plan he
        exact storedOk_commitAccount h hr.account hp (recordsTrue_of_planOk hsr (proc_commit_planOk inv.ext he))
      · exact h
    | chPerform i =>
      dsimp only
      refine storedOk_congr rfl rfl rfl ?_
      split
      · exact storedOk_commitChannel h _ _
      · exact h
    | commitAccountReset i =>
      dsimp only
      split
      · rename_i answer hx
        obtain ⟨shape', sa, hnd', hra, -, -, -, listed, hl⟩ := inv.resets.answersOk answer (List.mem_of_getElem? hx)
        exact storedOk_accountReset h v answer _ (by rw [hl]; exact pageTops_message_peer hnd' hra listed)
      · exact h
    | commitFirstLaunch i =>
      dsimp only
      split
      · rename_i answer hx
        obtain ⟨shape', sa, hnd', hra, -, -, -, listed, hl⟩ := inv.resets.firstAnswersOk answer (List.mem_of_getElem? hx)
        exact storedOk_firstLaunch h v answer _ (by rw [hl]; exact pageTops_message_peer hnd' hra listed)
      · exact h
    | _ => exact h

/-! ### History's machine (phase C4b.3b-2) -/

theorem mem_keys_of_lookup {β : Type} {id : Nat} : ∀ (l : List (Nat × β)), (l.lookup id).isSome = true → id ∈ l.map (·.1)
  | [], h => by simp [List.lookup] at h
  | x :: xs, h => by
    by_cases e : id = x.1
    · exact List.mem_cons.mpr (.inl e)
    · refine List.mem_cons_of_mem _ (mem_keys_of_lookup xs ?_)
      rwa [List.lookup_cons, show (id == x.1) = false by simpa using e] at h

/-- A chat's history written over: an id it no longer stores and still dates is excused. -/
theorem _root_.Model.RChat.Ok.adopt {c : RChat} {g' : Nat → Prop} {s : HStore}
    (hg : ∀ id ∈ c.dates.map (·.1), id ∉ s.stored → g' id) : ({ c with history := s } : RChat).Ok g' := by
  intro id hd
  by_cases hs : id ∈ s.stored
  · exact .inl hs
  · refine .inr (hg id ?_ hs)
    exact mem_keys_of_lookup c.dates hd

theorem mem_lost {g : List (PeerId × Nat)} {p : PeerId} {dates : List Nat} {s : HStore} {id : Nat} (hd : id ∈ dates)
    (hs : id ∉ s.stored) :
    (p, id) ∈ g ++ (dates.filter fun i => !s.stored.contains i && !g.contains (p, i)).map (p, ·) := by
  by_cases hg : (p, id) ∈ g
  · exact List.mem_append_left _ hg
  · exact List.mem_append_right _ (List.mem_map.mpr ⟨id, List.mem_filter.mpr ⟨hd, by simp [hs, hg]⟩, rfl⟩)

theorem storedOk_adoptHistory {r : RStore} (h : r.StoredOk) (c : OneChat) (s : HStore) : (r.adoptHistory c s).StoredOk := by
  have up {x : RChat} {p : PeerId} {l : List (PeerId × Nat)} (hx : x.Ok fun id => (p, id) ∈ r.gone) :
      x.Ok fun id => (p, id) ∈ r.gone ++ l := fun id hd => (hx id hd).imp_right (List.mem_append_left _)
  have account (p : PeerId) : ({ r.setChat p { r.chat p with history := s } with
      gone := r.gone ++ (((r.chat p).dates.map (·.1)).filter fun i => !s.stored.contains i && !r.gone.contains (p, i)).map
        (p, ·) } : RStore).StoredOk := by
    refine ⟨fun q => ?_, fun ch => up (h.2 ch)⟩
    show ((r.setChat p _).chat q).Ok _
    rw [chat_setChat]; split
    · rename_i e; subst e; exact RChat.Ok.adopt fun id hd hs => mem_lost hd hs
    · exact up (h.1 q)
  unfold RStore.adoptHistory
  split
  · exact h
  · dsimp only
    split
    · rename_i i hp
      rw [hp]
      refine ⟨fun p => up (h.1 p), fun q => ?_⟩
      show ((r.setChannel i.id _).channel q).Ok _
      rw [channel_setChannel]; split
      · rename_i e; subst e; exact RChat.Ok.adopt fun id hd hs => mem_lost hd hs
      · exact up (h.2 q)
    · exact account _

theorem storedOk_adoptHistories (w : HistoryWorld) : ∀ (chats : List OneChat) {r : RStore}, r.StoredOk →
    (r.adoptHistories chats w).StoredOk
  | [], _, h => h
  | c :: cs, _, h => storedOk_adoptHistories w cs (storedOk_adoptHistory h c _)

theorem sw_hist_stored {w w' : SyncWorld} {d : HChoice} (hn : w.next (.hs d) = some w') (h : w.rstore.StoredOk) :
    w'.rstore.StoredOk := by
  simp only [SyncWorld.next] at hn
  obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hn
  unfold OneHistory.next at hx
  split at hx
  · dsimp only at hx
    split at hx
    · cases hx; exact h
    · obtain ⟨_, -, rfl⟩ := Option.map_eq_some_iff.mp hx
      exact storedOk_adoptHistories _ _ h
  · cases hx

/-- Every reachable one world's finer store dates only ids its chats' histories store, or a history fill found gone
before the store heard of their deletion (`RStore.gone`): `RStore.storedB`'s clauses (phases C4b.3a, C4b.3b-2). -/
theorem sw_stored_always {w : SyncWorld} (h : SReachable w) : w.rstore.StoredOk := by
  induction h with
  | initial => exact storedOk_ofStore _
  | fresh => exact storedOk_ofStore _
  | step hr s ih =>
    rcases sw_rstore_moves s with ⟨c, -, hrs⟩ | ⟨hrs, -⟩ | ⟨⟨d, hd⟩, -⟩
    · rw [hrs]; exact storedOk_afterMain (sw_inv hr).inv (sw_refines_always hr) ih c
    · rw [hrs]; exact ih
    · exact sw_hist_stored hd ih

end Proofs

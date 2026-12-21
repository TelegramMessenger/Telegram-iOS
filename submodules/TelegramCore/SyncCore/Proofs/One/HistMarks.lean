import Proofs.One.HistWellStore
import Proofs.One.HistWrite

/-!
The thread fill marks across an M3 move (phase C4k): no write of M3 adds a mark to a history (`marksSub_afterMain`), so
every mark stays below its chat's next id as the logs grow (`MarksOk`, a clause of `MachOk`). Only a thread fill's commit
raises a mark, to an id of its page.
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- Every mark of `t` is one of `s`. -/
def HSub (t s : HStore) : Prop := ∀ e ∈ t.marks, e ∈ s.marks

/-- Every mark of the store `r'` is one `r` has, chat by chat. -/
def MarksSub (r' r : RStore) : Prop :=
  (∀ p, HSub (r'.chat p).history (r.chat p).history) ∧ ∀ ch, HSub (r'.channel ch).history (r.channel ch).history

theorem MarksSub.refl (r : RStore) : MarksSub r r := ⟨fun _ _ h => h, fun _ _ h => h⟩

theorem MarksSub.trans {r r' r'' : RStore} (h2 : MarksSub r'' r') (h1 : MarksSub r' r) : MarksSub r'' r :=
  ⟨fun p e he => h1.1 p e (h2.1 p e he), fun ch e he => h1.2 ch e (h2.2 ch e he)⟩

theorem marksSub_hist {r r' : RStore} (hc : ∀ p, (r'.chat p).history = (r.chat p).history)
    (hch : ∀ ch, (r'.channel ch).history = (r.channel ch).history) : MarksSub r' r :=
  ⟨fun p e he => by rw [hc] at he; exact he, fun ch e he => by rw [hch] at he; exact he⟩

theorem marksSub_congr {r r' : RStore} (hc : r'.chats = r.chats) (hch : r'.channels = r.channels) : MarksSub r' r :=
  marksSub_hist (fun p => by rw [chat_eq_of_chats hc]) (fun ch => by rw [channel_eq_of_channels hch])

theorem marksSub_fold {α : Type} (f : RStore → α → RStore) (hf : ∀ r x, MarksSub (f r x) r) :
    ∀ (l : List α) (r : RStore), MarksSub (l.foldl f r) r
  | [], r => MarksSub.refl r
  | x :: xs, r => (marksSub_fold f hf xs (f r x)).trans (hf r x)

theorem marksSub_setChat (r : RStore) (p : PeerId) {c : RChat} (hc : HSub c.history (r.chat p).history) :
    MarksSub (r.setChat p c) r :=
  ⟨fun q e he => by
    rw [chat_setChat] at he
    split at he
    · rename_i h; subst h; exact hc e he
    · exact he, fun _ _ h => h⟩

theorem marksSub_setChannel (r : RStore) (ch : Nat) {c : RChat} (hc : HSub c.history (r.channel ch).history) :
    MarksSub (r.setChannel ch c) r :=
  ⟨fun _ _ h => h, fun q e he => by
    rw [channel_setChannel] at he
    split at he
    · rename_i h; subst h; exact hc e he
    · exact he⟩

theorem marksSub_keep (r : RStore) (ch id : Nat) : MarksSub (r.keep ch id) r := by
  unfold RStore.keep; split
  · exact MarksSub.refl r
  · exact marksSub_congr rfl rfl

theorem marksSub_unkeep (r : RStore) (ch id : Nat) : MarksSub (r.unkeep ch id) r := marksSub_congr rfl rfl

theorem marksSub_keepAbove (r : RStore) (cs : ChannelStore) (ch : Nat) (top : Option Nat) :
    MarksSub (r.keepAbove cs ch top) r := by
  rw [← keepAbove_eq]; exact marksSub_fold _ (fun r id => marksSub_keep r ch id) _ _

theorem marksSub_eraseAccount (r : RStore) (id : Nat) : MarksSub (r.eraseAccount id) r :=
  marksSub_hist (fun q => eraseAccount_history r id q) (fun _ => rfl)

theorem marksSub_putAccount (r : RStore) (id : Nat) (m : StoredMessage) : MarksSub (r.putAccount id m) r :=
  marksSub_hist (fun q => putAccount_history r id m q) (fun _ => rfl)

theorem marksSub_deleteAll (r : RStore) (id : Nat) :
    MarksSub ({ r with chats := r.chats.map fun x => (x.1, x.2.delete id) } : RStore) r :=
  ⟨fun q e he => by rw [chat_deleteAll] at he; exact he, fun _ _ h => h⟩

theorem marksSub_setChannelState (r : RStore) (ch : Nat) (st : Channels.ChannelState) :
    MarksSub (r.setChannelState ch st) r := marksSub_congr rfl rfl

/-! ### A chat's writes -/

theorem hsub_raised (s : HStore) : HSub s.raised s := fun e he => by simpa using he

theorem hsub_deliverAll (s : HStore) (m : Nat → List Space) (xs : List Nat) : HSub (s.deliverAll m xs) s :=
  fun e he => by simpa using he

theorem RChat.hsub_deliver (m : Nat → List Space) (c : RChat) (ms : List (Nat × StoredMessage)) :
    HSub (c.deliver m ms).history c.history := fun e he => by
  unfold RChat.deliver RChat.withHistory at he
  exact hsub_deliverAll _ _ _ e (hsub_raised _ e he)

theorem RChat.hsub_deliverHistory (m : Nat → List Space) (c : RChat) (ids : List Nat) :
    HSub (c.deliverHistory m ids).history c.history := fun e he => by
  unfold RChat.deliverHistory RChat.withHistory at he
  exact hsub_deliverAll _ _ _ e (hsub_raised _ e he)

theorem RChat.hsub_edit (c : RChat) (id : Nat) (m : StoredMessage) : HSub (c.edit id m).history c.history := by
  unfold RChat.edit RChat.putDate; split <;> exact fun _ h => h

theorem RChat.hsub_delete (c : RChat) (id : Nat) : HSub (c.delete id).history c.history := fun _ h => h

theorem RChat.hsub_putDate (c : RChat) (id : Nat) (m : StoredMessage) : HSub (c.putDate id m).history c.history :=
  fun _ h => h

theorem RChat.hsub_tooLong (m : Nat → List Space) (c : RChat) (ms : List (Nat × StoredMessage)) :
    HSub (c.tooLong m ms).history c.history := fun e he => by
  unfold RChat.tooLong RChat.withHistory at he
  have := hsub_raised _ e he
  rw [tooLongStoreAll_marks_n] at this; exact this

theorem RChat.hsub_accountReset (m : Nat → List Space) (c : RChat) (t : ResetTop) (past : Bool) :
    HSub (c.accountReset m t past).history c.history := fun e he => by
  unfold RChat.accountReset at he
  dsimp only at he
  split at he <;> unfold RChat.withHistory at he <;> have he := hsub_raised _ e he <;> (try split at he) <;>
    simpa using he

theorem hsub_channelReset (m : Nat → List Space) (s : HStore) (how : ChannelResetHow) :
    HSub (channelResetWrite m s how false) s := fun e he => by simpa using he

/-! ### The store's writes -/

theorem marksSub_applyAccountUpdate (r : RStore) (u : UpdateRecord Unit) : MarksSub (r.applyAccountUpdate u) r := by
  unfold RStore.applyAccountUpdate
  cases hk : u.kind with
  | newMessage m =>
    exact (marksSub_putAccount _ _ _).trans (marksSub_setChat _ _ (RChat.hsub_deliverHistory _ _ _))
  | edit m =>
    simp only; split
    · exact marksSub_putAccount _ _ _
    · exact MarksSub.refl r
  | delete ids =>
    simp only; rw [← Array.foldl_toList]
    exact marksSub_fold _ (fun r id => marksSub_deleteAll r id) _ _
  | webPage => exact MarksSub.refl r
  | other => exact MarksSub.refl r

theorem marksSub_commitAccount (r : RStore) (plan : Account.WritePlan Unit) : MarksSub (r.commitAccount plan) r := by
  have hd := marksSub_fold (fun r1 p => r1.setChat p ((r1.chat p).deliverHistory r.spacesOf
        ((plan.messages.toList.filter (·.key.peer == p)).map (·.key.id))))
    (fun r1 p => marksSub_setChat r1 p (RChat.hsub_deliverHistory _ _ _))
    (plan.messages.toList.map (·.key.peer)).eraseDups r
  have hdated := (marksSub_fold (fun (r : RStore) (m : MessageRecord Unit) =>
      r.putAccount m.key.id (StoredMessage.ofRecord m)) (fun r m => marksSub_putAccount r _ _) plan.messages.toList _).trans hd
  have hw := (marksSub_fold RStore.applyAccountUpdate marksSub_applyAccountUpdate plan.updates.toList _).trans hdated
  unfold RStore.commitAccount
  simp only [← Array.foldl_toList]
  split
  · exact (marksSub_congr rfl rfl).trans hw
  · exact hw

theorem marksSub_resetChat (r : RStore) (t : ResetTop) (past : Bool) : MarksSub (r.resetChat t past) r := by
  have h1 := marksSub_setChat r t.peer (RChat.hsub_accountReset r.spacesOf (r.chat t.peer) t past)
  unfold RStore.resetChat
  split
  · exact (marksSub_putAccount _ _ _).trans h1
  · exact (marksSub_eraseAccount _ _).trans h1
  · exact h1

theorem marksSub_applyChannelUpdate (r : RStore) (ch : Nat) (u : UpdateRecord Unit) :
    MarksSub (r.applyChannelUpdate ch u) r := by
  unfold RStore.applyChannelUpdate
  cases hk : u.kind with
  | newMessage m =>
    exact (marksSub_unkeep _ _ _).trans (marksSub_setChannel _ _ (RChat.hsub_deliver _ _ _))
  | edit m => exact marksSub_setChannel _ _ (RChat.hsub_edit _ _ _)
  | delete ids =>
    simp only; rw [← Array.foldl_toList]
    exact marksSub_fold _ (fun r id => (marksSub_unkeep _ _ _).trans (marksSub_setChannel _ _ (RChat.hsub_delete _ _))) _ _
  | webPage => exact MarksSub.refl r
  | other => exact MarksSub.refl r

theorem marksSub_unkeeps (r : RStore) (ch : Nat) (ms : List (Nat × StoredMessage)) :
    MarksSub (ms.foldl (fun (r : RStore) x => r.unkeep ch x.1) r) r :=
  marksSub_fold (fun (r : RStore) (x : Nat × StoredMessage) => r.unkeep ch x.1) (fun r x => marksSub_unkeep r ch x.1) _ _

theorem marksSub_channelContent (r : RStore) (cs : ChannelStore) (plan : Channels.WritePlan Unit) :
    MarksSub (r.channelContent cs plan) r := by
  unfold RStore.channelContent
  cases plan.hole with
  | some top =>
    exact (marksSub_unkeeps _ _ _).trans ((marksSub_setChannel _ _ (RChat.hsub_tooLong _ _ _)).trans
      (marksSub_keepAbove _ _ _ _))
  | none => exact (marksSub_unkeeps _ _ _).trans (marksSub_setChannel _ _ (RChat.hsub_deliver _ _ _))

theorem marksSub_commitChannel (r : RStore) (cs : ChannelStore) (plan : Channels.WritePlan Unit) :
    MarksSub (r.commitChannel cs plan) r := by
  have hw := (marksSub_setChannelState _ plan.channel.id plan.state).trans
    ((marksSub_fold (fun (r : RStore) u => r.applyChannelUpdate plan.channel.id u)
      (fun r u => marksSub_applyChannelUpdate r _ u) plan.updates.toList _).trans (marksSub_channelContent r cs plan))
  unfold RStore.commitChannel
  simp only [← Array.foldl_toList]
  split
  · exact hw
  · exact hw

theorem marksSub_resetHistory (r : RStore) (ch : Nat) (how : ChannelResetHow) : MarksSub (r.resetHistory ch how) r :=
  marksSub_setChannel _ _ fun e he => hsub_channelReset _ _ _ e (hsub_raised _ e he)

theorem marksSub_putTopDate (r : RStore) (ch : Nat) (top : Option Nat) (msg : Option StoredMessage) :
    MarksSub (r.putTopDate ch top msg) r := by
  unfold RStore.putTopDate
  split
  · exact (marksSub_unkeep _ _ _).trans (marksSub_setChannel _ _ (RChat.hsub_putDate _ _ _))
  · exact MarksSub.refl r

theorem marksSub_resetChannelOf (r : RStore) (cs : ChannelStore) (server : Server) (d : Nat × Nat × ResetTop) :
    MarksSub (r.resetChannelOf cs server d) r := by
  have T : ∀ how top msg, MarksSub ((r.resetHistory d.1 how).putTopDate d.1 top msg) r := fun how top msg =>
    (marksSub_putTopDate _ _ _ _).trans (marksSub_resetHistory _ _ _)
  have K : ∀ how top msg, MarksSub (((r.resetHistory d.1 how).keepAbove cs d.1 top).putTopDate d.1 top msg) r :=
    fun how top msg => (marksSub_putTopDate _ _ _ _).trans ((marksSub_keepAbove _ _ _ _).trans (marksSub_resetHistory _ _ _))
  unfold RStore.resetChannelOf
  dsimp only
  split
  · split
    · split
      · split
        · exact marksSub_resetHistory _ _ _
        · exact T _ _ _
      · split
        · exact K _ _ _
        · exact (marksSub_setChannelState _ _ _).trans (K _ _ _)
    · exact (marksSub_setChannelState _ _ _).trans (K _ _ _)
  · exact marksSub_resetHistory _ _ _

theorem marksSub_resetChannels (server : Server) :
    ∀ (ds : List (Nat × Nat × ResetTop)) (r : RStore) (cs : ChannelStore), MarksSub (r.resetChannels cs server ds) r
  | [], r, _ => MarksSub.refl r
  | d :: ds, r, cs => (marksSub_resetChannels server ds _ _).trans (marksSub_resetChannelOf r cs server d)

theorem marksSub_resetChats (past : Bool) :
    ∀ (tops : List ResetTop) (r : RStore), MarksSub (tops.foldl (fun r t => r.resetChat t past) r) r :=
  marksSub_fold _ (fun r t => marksSub_resetChat r t past)

/-- No M3 write adds a thread fill mark. -/
theorem marksSub_afterMain (r : RStore) (v : World) (c : Choice) (v' : World) : MarksSub (r.afterMain v c v') r := by
  unfold RStore.afterMain
  split
  · exact MarksSub.refl r
  · cases c with
    | perform i =>
      dsimp only
      refine (marksSub_congr rfl rfl).trans ?_
      split
      · exact marksSub_commitAccount _ _
      · exact MarksSub.refl r
    | extPerform i =>
      dsimp only
      split
      · exact marksSub_commitAccount _ _
      · exact MarksSub.refl r
    | chPerform i =>
      dsimp only
      refine (marksSub_congr rfl rfl).trans ?_
      split
      · exact marksSub_commitChannel _ _ _
      · exact MarksSub.refl r
    | commitAccountReset i =>
      dsimp only
      split
      · unfold RStore.accountReset
        dsimp only
        refine (marksSub_resetChannels _ _ _ _).trans ?_
        split
        · exact marksSub_resetChats _ _ _
        · exact (marksSub_congr rfl rfl).trans (marksSub_resetChats _ _ _)
      · exact MarksSub.refl r
    | commitFirstLaunch i =>
      dsimp only
      split
      · unfold RStore.firstLaunch
        exact (marksSub_resetChannels _ _ _ _).trans ((marksSub_congr rfl rfl).trans (marksSub_resetChats _ _ _))
      · exact MarksSub.refl r
    | _ => exact MarksSub.refl r


/-! ### History's own moves -/

theorem dialogTopAll_marks (s : HStore) (m : Nat → List Space) (cf ns : Bool) (top : Nat) :
    (s.dialogTopAll m cf ns top).marks = s.marks := by
  unfold HStore.dialogTopAll
  dsimp only
  split <;> split <;> (try split) <;> simp <;> split <;> simp

theorem seedIn_marks (s : HStore) (sp : Space) : (s.seedIn sp).marks = s.marks := by
  unfold HStore.seedIn; split
  · rfl
  · unfold HStore.withHolesIn; split <;> rfl

/-- A commit's marks: the store's, or one at an id of its page. -/
theorem commitKind_marks {w : HistoryWorld} {a : PageRec} {closed : Nat × Nat} {X : HStore} (K : CommitKind w a closed X) :
    ∀ e ∈ X.raised.marks, e ∈ (w.store a.entry.key.peer).marks ∨ e.2 ∈ a.ids := by
  intro e he
  rw [raised_marks] at he
  cases K with
  | validate _ => rw [validateStoreAll_marks] at he; exact .inl he
  | stale _ _ => rw [fillToTop_marks] at he; exact staleStoreIn_marks _ _ _ _ _ _ _ _ _ e he
  | fresh _ _ => rw [fillToTop_marks, reholeAfter_marks] at he; exact commitStoreIn_marks _ _ _ _ _ _ _ _ _ e he

/-- The histories a move of history's machine writes back: each chat's marks below its next id. -/
theorem marksOk_adopt {v : World} {r : RStore} (mk : MarksOk v r) {W : HistoryWorld}
    (hW : ∀ c ∈ oneChats r v.server, ∀ e ∈ (W.store c.chat.peer).marks, e.2 < c.next) :
    MarksOk v (r.adoptHistories (oneChats r v.server) W) := by
  have found : ∀ q c, (oneChats r v.server).find? (·.peer == q) = some c →
      c ∈ oneChats r v.server ∧ c.peer = q := fun q c hf =>
    ⟨List.mem_of_find?_eq_some hf, by simpa using List.find?_some hf⟩
  refine ⟨fun p e he => ?_, fun ch e he => ?_⟩
  · by_cases hpc : ∃ i, p = .channel i
    · obtain ⟨i, rfl⟩ := hpc
      rw [adopt_chat_channel] at he; exact mk.1 _ e he
    have hnc : ∀ i, p ≠ .channel i := fun i h => hpc ⟨i, h⟩
    rw [← histOf_notChannel _ hnc, adopt_histOf] at he
    split at he
    · rename_i c hf
      obtain ⟨hc, hq⟩ := found p c hf
      have := hW c hc e he
      rcases oneChats_cases hc with ⟨_, p', _, rfl⟩ | ⟨ch', _, _, rfl⟩
      · exact this
      · exact absurd hq.symm (hnc ⟨ch'⟩)
    · rw [histOf_notChannel _ hnc] at he; exact mk.1 p e he
  · change e ∈ (histOf (r.adoptHistories (oneChats r v.server) W) (.channel ⟨ch⟩)).marks at he
    rw [adopt_histOf] at he
    split at he
    · rename_i c hf
      obtain ⟨hc, hq⟩ := found _ c hf
      have := hW c hc e he
      rcases oneChats_cases hc with ⟨_, p', hp', rfl⟩ | ⟨ch', _, _, rfl⟩
      · exact absurd hq (account_notChannel hp' ⟨ch⟩)
      · simp only [channelChat, PeerId.channel.injEq, ChannelId.mk.injEq] at hq
        subst hq; exact this
    · exact mk.2 ch e he

/-- Every move of history's machine keeps every mark below its chat's next id. -/
theorem marksOk_hs {v : World} (hv : Reachable v) (f : Fits v.server) {o o' : OneHistory} {r r' : RStore}
    {left : List Nat} {d : HChoice} (g : GInv v r) (H : HeardOk v o r) (M : MachOk v o r) (K : RecordsOk v o r)
    (hn : o.next r v.server left d = some (o', r')) : MarksOk v r' := by
  obtain ⟨hmach, _, hcase⟩ := oneNext_cases hn
  rcases hcase with ⟨_, rfl⟩ | ⟨W, hW, rfl, rfl⟩
  · exact M.marks
  suffices h : MarksOk v (r.adoptHistories (oneChats r v.server) W) from ⟨h.1, h.2⟩
  refine marksOk_adopt M.marks fun c hc => ?_
  have h0 := M.marks.chat hc
  have hs0 := project_store (o := o) hc
  rcases stores_next hmach hW with hst | ⟨i, t, plan, rfl, _, hWe⟩ | ⟨peer, c', top, rfl, _, _, rfl⟩ |
      ⟨peer, sp, rfl, _, _, rfl⟩ | ⟨peer, id, e, rfl, _, rfl⟩
  · rw [store_congr hst.1, hs0]; exact h0
  · subst hWe
    generalize hw1 : ({ ((o.at r).project (oneChats r v.server)) with
      effects := ((o.at r).project (oneChats r v.server)).effects.eraseIdx i } : HistoryWorld) = w1
    have hs1 : w1.store c.chat.peer = c.history := by rw [← hw1]; exact hs0
    rcases commit_cases w1 t plan with hst | ⟨a, ha, X, kind, hst⟩
    · rw [store_congr hst, hs1]; exact h0
    rw [store_congr hst, HistoryWorld.writeStore, store_setStore]
    split
    · rename_i hk
      have ha' : a ∈ o.world.answered := by rw [← hw1] at ha; exact ha
      intro e he
      rcases commitKind_marks kind e he with h1 | h1
      · rw [← hk, hs1] at h1; exact h0 e h1
      · obtain ⟨c1, hc1, hk1, _, log, cur, mine, cl, P, conf, x, R⟩ := recCtx hv f g H M K ha'
        have : c1 = c := oneChats_uniq hc1 hc (hk1.trans hk.symm)
        subst this
        rw [x.next]; exact Nat.lt_of_lt_of_le (R.below _ h1) R.next
    · rw [hs1]; exact h0
  · rw [HistoryWorld.writeStore, store_setStore]
    split
    · rename_i hk
      intro e he
      rw [raised_marks, dialogTopAll_marks, ← hk, hs0] at he; exact h0 e he
    · rw [hs0]; exact h0
  · rw [store_setStore]
    split
    · rename_i hk
      intro e he
      rw [seedIn_marks, ← hk, hs0] at he; exact h0 e he
    · rw [hs0]; exact h0
  · show ∀ e ∈ ((((o.at r).project (oneChats r v.server)).writeStore peer _).store c.chat.peer).marks, e.2 < c.next
    rw [HistoryWorld.writeStore, store_setStore]
    split
    · rename_i hk
      intro e he
      rw [raised_marks, HStore.joinSpaces, addFanAllIn_marks, ← hk, hs0] at he; exact h0 e he
    · rw [hs0]; exact h0

end Proofs

import Proofs.One.HistWell
import Proofs.One.GKept

/-!
Every history of the finer store well formed (phase C4d, Task 3): `RStore.Well`, each account chat's history and each
server channel's `HWell`, kept by every M3 write (`well_afterMain`). The writes' ids lie within the holes' range: each
id the server's logs made does (`Fits`), and each write's ids are ids a log made (an account record names its id's chat,
`RecordTrue`; a channel plan's posts are its channel's, `ChPlanOk`; a reset's tops are their chats', `resetTop_chat`,
`DialogOk`).
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- Every account chat's history and each channel `K` names well formed. -/
def _root_.Model.RStore.Well (K : Nat → Prop) (r : RStore) : Prop :=
  (∀ p, HWell (r.chat p).history) ∧ ∀ ch, K ch → HWell (r.channel ch).history

variable {K : Nat → Prop}

theorem well_ofStore (s : Store) : (RStore.ofStore s).Well K :=
  ⟨fun _ => by unfold RStore.chat RStore.ofStore; exact hwell_empty,
   fun _ _ => by unfold RStore.channel RStore.ofStore; exact hwell_empty⟩

theorem well_hist {r r' : RStore} (hc : ∀ p, (r'.chat p).history = (r.chat p).history)
    (hch : ∀ ch, (r'.channel ch).history = (r.channel ch).history) (h : r.Well K) : r'.Well K :=
  ⟨fun p => by rw [hc]; exact h.1 p, fun ch k => by rw [hch]; exact h.2 ch k⟩

theorem well_congr {r r' : RStore} (hc : r'.chats = r.chats) (hch : r'.channels = r.channels) (h : r.Well K) :
    r'.Well K :=
  well_hist (fun p => by rw [chat_eq_of_chats hc]) (fun ch => by rw [channel_eq_of_channels hch]) h

theorem well_fold {α : Type} (f : RStore → α → RStore) (hf : ∀ r x, r.Well K → (f r x).Well K) :
    ∀ (l : List α) (r : RStore), r.Well K → (l.foldl f r).Well K
  | [], _, h => h
  | x :: xs, r, h => well_fold f hf xs (f r x) (hf r x h)

theorem well_setChat {r : RStore} (h : r.Well K) (p : PeerId) {c : RChat} (hc : HWell c.history) :
    (r.setChat p c).Well K :=
  ⟨fun q => by rw [chat_setChat]; split; exact hc; exact h.1 q, h.2⟩

theorem well_setChannel {r : RStore} (h : r.Well K) (ch : Nat) {c : RChat} (hc : K ch → HWell c.history) :
    (r.setChannel ch c).Well K :=
  ⟨h.1, fun q k => by rw [channel_setChannel]; split; (rename_i e; subst e; exact hc k); exact h.2 q k⟩

theorem well_keep {r : RStore} (h : r.Well K) (ch id : Nat) : (r.keep ch id).Well K := by
  unfold RStore.keep; split; exact h; exact h

theorem well_unkeep {r : RStore} (h : r.Well K) (ch id : Nat) : (r.unkeep ch id).Well K := h

theorem well_keepAbove {r : RStore} (h : r.Well K) (cs : ChannelStore) (ch : Nat) (top : Option Nat) :
    (r.keepAbove cs ch top).Well K := by
  rw [← keepAbove_eq]; exact well_fold _ (fun r id h => well_keep h ch id) _ _ h

theorem well_eraseAccount {r : RStore} (h : r.Well K) (id : Nat) : (r.eraseAccount id).Well K :=
  well_hist (fun q => eraseAccount_history r id q) (fun _ => rfl) h

theorem well_putAccount {r : RStore} (h : r.Well K) (id : Nat) (m : StoredMessage) : (r.putAccount id m).Well K :=
  well_hist (fun q => putAccount_history r id m q) (fun _ => rfl) h

theorem well_deleteAll {r : RStore} (h : r.Well K) (id : Nat) :
    ({ r with chats := r.chats.map fun x => (x.1, x.2.delete id) } : RStore).Well K :=
  ⟨fun q => by rw [chat_deleteAll]; exact RChat.well_delete (h.1 q) id, h.2⟩

theorem well_setChannelState {r : RStore} (h : r.Well K) (ch : Nat) (st : Channels.ChannelState) :
    (r.setChannelState ch st).Well K := h

/-! ### The account's writes -/

theorem recordTrue_top {s : Server} (fit : LogFits s.accountLog) {m : MessageRecord Unit} (hr : RecordTrue s m) :
    m.key.id ≤ topId := by
  obtain ⟨c, hc, _⟩ := hr
  obtain ⟨e, he, hcr, _⟩ := creation_entry hc
  exact fit _ ⟨e, he, hcr⟩

theorem well_applyAccountUpdate {r : RStore} (h : r.Well K) {u : UpdateRecord Unit}
    (ht : ∀ m, u.kind = .newMessage m → m.key.id ≤ topId) : (r.applyAccountUpdate u).Well K := by
  unfold RStore.applyAccountUpdate
  cases hk : u.kind with
  | newMessage m =>
    exact well_putAccount (well_setChat h _ (RChat.well_deliverHistory (h.1 _) (by simpa using ht m hk))) _ _
  | edit m => simp only; split; exact well_putAccount h _ _; exact h
  | delete ids =>
    simp only; rw [← Array.foldl_toList]
    exact well_fold _ (fun r id h => well_deleteAll h id) _ _ h
  | webPage => exact h
  | other => exact h

theorem well_commitAccount {r : RStore} (h : r.Well K) {plan : Account.WritePlan Unit}
    (hm : ∀ m ∈ plan.messages.toList, m.key.id ≤ topId)
    (hu : ∀ u ∈ plan.updates.toList, ∀ m, u.kind = .newMessage m → m.key.id ≤ topId) :
    (r.commitAccount plan).Well K := by
  have hd : (((plan.messages.toList.map (·.key.peer)).eraseDups.foldl
      (fun r1 p => r1.setChat p ((r1.chat p).deliverHistory r.spacesOf
        ((plan.messages.toList.filter (·.key.peer == p)).map (·.key.id)))) r)).Well K :=
    well_fold _ (fun r p h => well_setChat h p (RChat.well_deliverHistory (h.1 p) fun i hi => by
      obtain ⟨m, hm', rfl⟩ := List.mem_map.mp hi
      exact hm m (List.mem_filter.mp hm').1)) _ _ h
  have hdated := well_fold (fun (r : RStore) (m : MessageRecord Unit) => r.putAccount m.key.id (StoredMessage.ofRecord m))
    (fun r m h => well_putAccount h m.key.id (StoredMessage.ofRecord m)) plan.messages.toList _ hd
  have hc : ∀ (us : List (UpdateRecord Unit)) (r : RStore), r.Well K →
      (∀ u ∈ us, ∀ m, u.kind = .newMessage m → m.key.id ≤ topId) → (us.foldl RStore.applyAccountUpdate r).Well K := by
    intro us; induction us with
    | nil => intro r h _; exact h
    | cons u rest ih =>
      intro r h hu'
      exact ih _ (well_applyAccountUpdate h (hu' u (List.mem_cons_self ..)))
        fun u' hu'' => hu' u' (List.mem_cons_of_mem _ hu'')
  have hw := hc plan.updates.toList _ hdated hu
  unfold RStore.commitAccount
  simp only [← Array.foldl_toList]
  split
  · exact well_congr rfl rfl hw
  · exact hw

theorem well_commitAccount_of {r : RStore} {s : Server} (h : r.Well K) (fit : LogFits s.accountLog)
    {plan : Account.WritePlan Unit} (hr : RecordsTrue s plan) : (r.commitAccount plan).Well K :=
  well_commitAccount h (fun m hm => recordTrue_top fit (hr.1 m hm))
    fun u hu m hk => recordTrue_top fit (hr.2 u hu m (.inl hk))

/-- A chat's account reset, its top within the range. -/
theorem well_resetChat {r : RStore} (h : r.Well K) (t : ResetTop) (past : Bool)
    (ht : ∀ top, t.top = some top → top ≤ topId) : (r.resetChat t past).Well K := by
  have h1 := well_setChat h t.peer (RChat.well_accountReset (mp := r.spacesOf) (h.1 t.peer) t past ht)
  unfold RStore.resetChat
  split
  · exact well_putAccount h1 _ _
  · exact well_eraseAccount h1 _
  · exact h1

theorem well_resetChats (past : Bool) : ∀ (tops : List ResetTop) {r : RStore}, r.Well K →
    (∀ t ∈ tops, ∀ top, t.top = some top → top ≤ topId) → (tops.foldl (fun r t => r.resetChat t past) r).Well K
  | [], _, h, _ => h
  | t :: rest, r, h, ht => by
    simp only [List.foldl_cons]
    exact well_resetChats past rest (well_resetChat h t past (ht t (List.mem_cons_self ..)))
      (fun t' ht' => ht t' (List.mem_cons_of_mem _ ht'))

/-- A page's tops: ids the answer's server made. -/
theorem pageTops_top {shape : Model.Shape} {sa : Server} (hnd : shape.chats.Nodup) (ha : ServerReachable shape sa)
    (fit : LogFits sa.accountLog) (listed : Peer → Bool) :
    ∀ t ∈ pageTops sa listed, ∀ top, t.top = some top → top ≤ topId := by
  intro t ht top htop
  unfold pageTops at ht
  obtain ⟨st, hst, rfl⟩ := List.mem_map.mp ht
  obtain ⟨e, he, hcr, _⟩ := creation_entry (resetTop_chat hnd ha hst htop)
  exact fit _ ⟨e, he, hcr⟩

/-! ### A channel's writes -/

theorem well_applyChannelUpdate {r : RStore} (h : r.Well K) (ch : Nat) {u : UpdateRecord Unit}
    (ht : K ch → ∀ m, u.kind = .newMessage m → m.key.id ≤ topId) : (r.applyChannelUpdate ch u).Well K := by
  unfold RStore.applyChannelUpdate
  cases hk : u.kind with
  | newMessage m =>
    exact well_unkeep (well_setChannel h ch fun k => RChat.well_deliver (h.2 ch k) _ (by
      intro x hx; simp only [List.mem_singleton] at hx; subst hx; exact ht k m hk)) _ _
  | edit m => exact well_setChannel h ch fun k => RChat.well_edit (h.2 ch k) _ _
  | delete ids =>
    simp only; rw [← Array.foldl_toList]
    exact well_fold _ (fun r id h => well_unkeep (well_setChannel h ch fun k => RChat.well_delete (h.2 ch k) id) ch id) _ _ h
  | webPage => exact h
  | other => exact h

theorem well_unkeeps {r : RStore} (h : r.Well K) (ch : Nat) (ms : List (Nat × StoredMessage)) :
    (ms.foldl (fun (r : RStore) x => r.unkeep ch x.1) r).Well K :=
  well_fold (fun (r : RStore) (x : Nat × StoredMessage) => r.unkeep ch x.1) (fun _ x h => well_unkeep h ch x.1) _ _ h

theorem well_channelContent {r : RStore} (h : r.Well K) (cs : ChannelStore) {plan : Channels.WritePlan Unit}
    (hm : K plan.channel.id → ∀ m ∈ plan.messages.toList, m.key.id ≤ topId) : (r.channelContent cs plan).Well K := by
  have hx : K plan.channel.id → ∀ x ∈ plan.messages.toList.map recordEntry, x.1 ≤ topId := fun k x hx => by
    obtain ⟨m, hm', rfl⟩ := List.mem_map.mp hx
    exact hm k m hm'
  unfold RStore.channelContent
  cases plan.hole with
  | some top =>
    have hk := well_keepAbove h cs plan.channel.id top
    exact well_unkeeps (well_setChannel hk _ fun k => RChat.well_tooLong (hk.2 _ k) _ (hx k)) _ _
  | none => exact well_unkeeps (well_setChannel h _ fun k => RChat.well_deliver (h.2 _ k) _ (hx k)) _ _

theorem well_commitChannel {r : RStore} (h : r.Well K) (cs : ChannelStore) {plan : Channels.WritePlan Unit}
    (hm : K plan.channel.id → ∀ m ∈ plan.messages.toList, m.key.id ≤ topId)
    (hu : K plan.channel.id → ∀ u ∈ plan.updates.toList, ∀ m, u.kind = .newMessage m → m.key.id ≤ topId) :
    (r.commitChannel cs plan).Well K := by
  have hc : ∀ (us : List (UpdateRecord Unit)) (r : RStore), r.Well K →
      (K plan.channel.id → ∀ u ∈ us, ∀ m, u.kind = .newMessage m → m.key.id ≤ topId) →
      (us.foldl (fun (r : RStore) u => r.applyChannelUpdate plan.channel.id u) r).Well K := by
    intro us; induction us with
    | nil => intro r h _; exact h
    | cons u rest ih =>
      intro r h hu'
      exact ih _ (well_applyChannelUpdate h _ fun k => hu' k u (List.mem_cons_self ..))
        fun k u' hu'' => hu' k u' (List.mem_cons_of_mem _ hu'')
  have hw := well_setChannelState (hc plan.updates.toList _ (well_channelContent h cs hm) hu) plan.channel.id plan.state
  unfold RStore.commitChannel
  simp only [← Array.foldl_toList]
  split
  · exact hw
  · exact hw

theorem well_resetHistory {r : RStore} (h : r.Well K) (ch : Nat) {how : ChannelResetHow}
    (ht : K ch → ∀ top, (how = .past top ∨ how = .atAnswer top ∨ how = .ahead top ∨ how = .fresh top) → top ≤ topId) :
    (r.resetHistory ch how).Well K :=
  well_setChannel h ch fun k => (HWell.channelReset (h.2 ch k) r.spacesOf (ht k)).raised

theorem well_putTopDate {r : RStore} (h : r.Well K) (ch : Nat) (top : Option Nat) (msg : Option StoredMessage) :
    (r.putTopDate ch top msg).Well K := by
  unfold RStore.putTopDate
  split
  · exact well_unkeep (well_setChannel h ch fun k => RChat.well_putDate (h.2 ch k) _ _) _ _
  · exact h

theorem well_resetChannelOf {r : RStore} (h : r.Well K) (cs : ChannelStore) (server : Server)
    (d : Nat × Nat × ResetTop) (ht : K d.1 → ∀ top, d.2.2.top = some top → top ≤ topId) :
    (r.resetChannelOf cs server d).Well K := by
  obtain ⟨ch, pts, t⟩ := d
  unfold RStore.resetChannelOf
  dsimp only
  have P : ∀ how : ChannelResetHow,
      (∀ id, (how = .past id ∨ how = .atAnswer id ∨ how = .ahead id ∨ how = .fresh id) → t.top = some id) →
      (r.resetHistory ch how).Well K := fun how hh =>
    well_resetHistory h ch fun k id e => ht k id (hh id e)
  have Q : ∀ how : ChannelResetHow, (∀ x, how = .past x ∨ how = .atAnswer x ∨ how = .ahead x ∨ how = .fresh x →
      t.top = some x) → (r.resetHistory ch how).Well K := P
  cases htop : t.top with
  | none =>
    have N : ∀ how : ChannelResetHow, how = .unlisted ∨ how = .dropAnchor → (r.resetHistory ch how).Well K := by
      rintro how (rfl | rfl) <;> exact Q _ fun x e => by rcases e with e | e | e | e <;> cases e
    dsimp only
    split
    · split
      · rename_i current _
        split
        · split
          · exact N _ (.inl rfl)
          · exact well_putTopDate (N _ (.inl rfl)) _ _ _
        · split
          · exact well_putTopDate (well_keepAbove (N _ (by first | simp | (split <;> simp) | simp_all)) _ _ _) _ _ _
          · exact well_setChannelState (well_putTopDate (well_keepAbove (N _ (by first | simp | (split <;> simp) | simp_all)) _ _ _) _ _ _) _ _
      · exact well_setChannelState (well_putTopDate (well_keepAbove (N _ (.inr rfl)) _ _ _) _ _ _) _ _
    · exact N _ (.inl rfl)
  | some top =>
    have S : ∀ how : ChannelResetHow, (how = .past top ∨ how = .atAnswer top ∨ how = .ahead top ∨ how = .fresh top ∨
        how = .unlisted) → (r.resetHistory ch how).Well K := by
      intro how hw
      refine Q how fun x e => ?_
      rcases hw with rfl | rfl | rfl | rfl | rfl <;> rcases e with e | e | e | e <;> cases e <;> exact htop
    dsimp only
    split
    · split
      · rename_i current _
        split
        · split
          · exact S _ (by simp)
          · exact well_putTopDate (S _ (by simp)) _ _ _
        · split
          · exact well_putTopDate (well_keepAbove (S _ (by first | simp | (split <;> simp) | simp_all)) _ _ _) _ _ _
          · exact well_setChannelState (well_putTopDate (well_keepAbove (S _ (by first | simp | (split <;> simp) | simp_all)) _ _ _) _ _ _) _ _
      · exact well_setChannelState (well_putTopDate (well_keepAbove (S _ (by simp)) _ _ _) _ _ _) _ _
    · exact S _ (by simp)

theorem well_resetChannels (server : Server) : ∀ (ds : List (Nat × Nat × ResetTop)) {r : RStore} (cs : ChannelStore),
    r.Well K → (∀ d ∈ ds, K d.1 → ∀ top, d.2.2.top = some top → top ≤ topId) → (r.resetChannels cs server ds).Well K
  | [], _, _, h, _ => h
  | d :: ds, r, cs, h, ht => well_resetChannels server ds _ (well_resetChannelOf h cs server d (ht d (List.mem_cons_self ..)))
      fun d' hd' => ht d' (List.mem_cons_of_mem _ hd')

/-! ### The writes' ids, from the server -/

/-- A channel of the server. -/
def ChanK (s : Server) (ch : Nat) : Prop := ∃ c ∈ s.channels, c.id = ch

theorem made_append {log more : List LogEntry} {i : Nat} (h : Made log i) : Made (log ++ more) i :=
  let ⟨e, he, hc⟩ := h; ⟨e, List.mem_append_left _ he, hc⟩

theorem entry_made {log : List LogEntry} {e : LogEntry} (he : e ∈ log) {m : MessageRecord Unit}
    (hk : e.update.kind = .newMessage m) : Made log m.key.id := by
  cases hev : e.event with
  | newMessage x =>
    simp [LogEntry.update, LogEvent.kind, hev] at hk
    subst hk
    exact ⟨e, he, by simp [LogEntry.creates, hev]; rfl⟩
  | edit x => simp [LogEntry.update, LogEvent.kind, hev] at hk
  | delete c ids => simp [LogEntry.update, LogEvent.kind, hev] at hk

theorem kept_sub : ∀ (l : List (UpdateRecord Unit)) (sq : Channels.Sequenced Unit),
    ∀ u ∈ (l.foldl Channels.Sequenced.add sq).kept.toList, u ∈ sq.kept.toList ∨ u ∈ l
  | [], _, _, hu => .inl hu
  | x :: rest, sq, u, hu => by
    simp only [List.foldl_cons] at hu
    rcases kept_sub rest _ u hu with h | h
    · unfold Channels.Sequenced.add at h
      split at h
      · split at h
        · exact .inl h
        · rw [Array.toList_push, List.mem_append, List.mem_singleton] at h
          rcases h with h | h
          · exact .inl h
          · exact .inr (h ▸ List.mem_cons_self ..)
        · exact .inl h
      · exact .inl h
    · exact .inr (List.mem_cons_of_mem _ h)

theorem sequenceRecords_kept {P : Nat} {recs : Array (UpdateRecord Unit)} {u : UpdateRecord Unit}
    (hu : u ∈ (Channels.sequenceRecords P recs).kept.toList) : u ∈ recs.toList := by
  unfold Channels.sequenceRecords at hu
  rcases kept_sub _ _ u hu with h | h
  · simp only [Array.toList_filter, List.mem_filter] at h; exact h.1
  · exact (List.mem_filter.mp (List.mem_mergeSort.mp h)).1

/-- A channel plan's posts and new posts: ids its channel's log made. -/
theorem chPlan_top {s : Server} (S : ChanServer s) {p : Channels.WritePlan Unit} (hp : ChPlanOk s p)
    {c : ChannelState} (hc : c ∈ s.channels) (hid : c.id = p.channel.id) :
    (∀ m ∈ p.messages.toList, m.key.id ≤ topId) ∧
      ∀ u ∈ p.updates.toList, ∀ m, u.kind = .newMessage m → m.key.id ≤ topId := by
  have fit := S.fits c hc
  rcases hp c hc hid with ⟨_, hm, g', recs, _, hrecs, hu, _⟩ | ⟨_, c₀, k, hE, _, hdiff⟩ |
      ⟨hu, c₀, top, hE, _, hhole⟩
  · refine ⟨by rw [hm]; simp, fun u hu' m hk => ?_⟩
    rw [hu] at hu'
    obtain ⟨e, he, rfl⟩ := hrecs u (Array.mem_toList_iff.mp (sequenceRecords_kept hu'))
    exact fit _ (entry_made he hk)
  · obtain ⟨gc₀, _, more, hmore⟩ := hE
    rcases hdiff with ⟨_, _, hmsgs, hupd⟩ | ⟨_, _, hm0, hu0⟩
    · refine ⟨fun m hm' => ?_, fun u hu' m hk => ?_⟩
      · rw [hmsgs] at hm'
        obtain ⟨_, _, _, e, he, hcr⟩ := puts_for_idL (lawful_asServer gc₀) hm' rfl
        refine fit _ ⟨e, ?_, hcr⟩
        rw [hmore]
        exact List.mem_append_left _ (List.mem_filter.mp (List.mem_of_mem_take he)).1
      · rw [hupd] at hu'
        simp only [Array.toList_map, List.mem_map] at hu'
        obtain ⟨wu, hwu, rfl⟩ := hu'
        rcases mem_other c₀.asServer.accountMessage? (T := takenFrom c₀ _ k) (g := Gathered.empty)
            (by unfold gatheredOf at hwu; exact Array.mem_toList_iff.mp hwu) with hwu | ⟨e, he, m', now, hev, hcur, rfl⟩ |
            ⟨e, he, c', ids, hev, rfl⟩
        · simp [Gathered.empty] at hwu
        · simp [WireUpdate.record] at hk
        · simp [WireUpdate.record] at hk
    · rw [hm0, hu0]; simp
  · obtain ⟨gc₀, _, more, hmore⟩ := hE
    have L₀ := chanLog_earlier gc₀ hmore (S.ordered c hc) fit
    refine ⟨fun r hr => ?_, by rw [hu]; simp⟩
    obtain ⟨m, hm, rfl⟩ := hhole.2.1 r (Array.mem_toList_iff.mp hr)
    have := (L₀.curMade m.id ⟨m, hm, rfl⟩).2
    exact fit _ (by rw [hmore]; exact made_append this)

/-- An account reset's channel row: its top an id of its channel's log. -/
theorem dialog_top {s : Server} (S : ChanServer s) {d : Nat × Nat × ResetTop} (hd : DialogOk s d) :
    ChanK s d.1 → ∀ top, d.2.2.top = some top → top ≤ topId := by
  rintro ⟨c, hc, hid⟩ top htop
  obtain ⟨c₀, ⟨gc₀, _, more, hmore⟩, _, ht, _⟩ := hd c hc hid
  have fit := S.fits c hc
  have L₀ := chanLog_earlier gc₀ hmore (S.ordered c hc) fit
  rw [htop] at ht
  obtain ⟨m, hl, hmt⟩ := Option.map_eq_some_iff.mp ht.symm
  have := (L₀.curMade m.id ⟨m, List.mem_of_getLast? hl, rfl⟩).2
  rw [← hmt]
  exact fit _ (by rw [hmore]; exact made_append this)

/-! ### Every M3 move -/

theorem well_accountReset {r : RStore} (h : r.Well K) (v : World) (answer : Token × Nat × List ResetTop)
    (dialogs : List (Nat × Nat × ResetTop)) (ht : ∀ t ∈ answer.2.2, ∀ top, t.top = some top → top ≤ topId)
    (hd : ∀ d ∈ dialogs, K d.1 → ∀ top, d.2.2.top = some top → top ≤ topId) :
    (r.accountReset v answer dialogs).Well K := by
  unfold RStore.accountReset
  dsimp only
  refine well_resetChannels _ _ _ ?_ hd
  have hc := well_resetChats (decide (answer.2.1 < v.store.pts)) answer.2.2 h ht
  split
  · exact hc
  · exact well_congr rfl rfl hc

theorem well_firstLaunch {r : RStore} (h : r.Well K) (v : World) (answer : Token × AccountState × List ResetTop)
    (dialogs : List (Nat × Nat × ResetTop)) (ht : ∀ t ∈ answer.2.2, ∀ top, t.top = some top → top ≤ topId)
    (hd : ∀ d ∈ dialogs, K d.1 → ∀ top, d.2.2.top = some top → top ≤ topId) :
    (r.firstLaunch v answer dialogs).Well K := by
  unfold RStore.firstLaunch
  exact well_resetChannels _ _ _ (well_congr rfl rfl (well_resetChats false answer.2.2 h ht)) hd

/-- Every M3 move's write keeps the finer store's histories well formed. -/
theorem well_afterMain {v v' : World} (h : Reachable v) {r : RStore} (w : r.Well (ChanK v.server)) {c : Choice}
    (hn : v.next c = some v') (f : Fits v'.server) : (r.afterMain v c v').Well (ChanK v.server) := by
  have inv := inv_of_reachable h
  have ch := chInv_of_reachable h
  have fv := fits_next inv hn f
  have S := chanServer_of inv fv
  obtain ⟨shape, hnd, hsr⟩ := inv.shape
  have dl : ∀ t : Token, ∀ d ∈ ((v.chan.resetDialogs.find? (·.1 == t)).map (·.2)).getD [],
      ChanK v.server d.1 → ∀ top, d.2.2.top = some top → top ≤ topId := fun t d hd => dialog_top S (dialogsOk_of ch t d hd)
  unfold RStore.afterMain
  split
  · exact w
  · cases c with
    | perform i =>
      dsimp only
      refine well_congr rfl rfl ?_
      split
      · rename_i t plan he
        exact well_commitAccount_of w fv.1 (recordsTrue_of_planOk hsr (proc_commit_planOk inv.app he))
      · exact w
    | extPerform i =>
      dsimp only
      split
      · rename_i t plan he
        exact well_commitAccount_of w fv.1 (recordsTrue_of_planOk hsr (proc_commit_planOk inv.ext he))
      · exact w
    | chPerform i =>
      dsimp only
      refine well_congr rfl rfl ?_
      split
      · rename_i t plan he
        have hp := ch.plans t plan (List.mem_of_getElem? he)
        exact well_commitChannel w _ (fun ⟨c, hc, hid⟩ => (chPlan_top S hp hc hid).1)
          (fun ⟨c, hc, hid⟩ => (chPlan_top S hp hc hid).2)
      · exact w
    | commitAccountReset i =>
      dsimp only
      split
      · rename_i answer hx
        obtain ⟨shape', sa, hnd', hra, -, hext, -, listed, hl⟩ := inv.resets.answersOk answer (List.mem_of_getElem? hx)
        exact well_accountReset w v answer _
          (by rw [hl]; exact pageTops_top hnd' hra (logFits_of_extends hext fv.1) listed) (dl _)
      · exact w
    | commitFirstLaunch i =>
      dsimp only
      split
      · rename_i answer hx
        obtain ⟨shape', sa, hnd', hra, -, hext, -, listed, hl⟩ := inv.resets.firstAnswersOk answer (List.mem_of_getElem? hx)
        exact well_firstLaunch w v answer _
          (by rw [hl]; exact pageTops_top hnd' hra (logFits_of_extends hext fv.1) listed) (dl _)
      · exact w
    | _ => exact w

/-- The server's channels, by id, stay the same. -/
theorem chanK_next {s s' : Server} (g : ChanGrows s s') (ch : Nat) : ChanK s' ch ↔ ChanK s ch := by
  constructor
  · rintro ⟨c', hc', rfl⟩
    obtain ⟨c, hc, hid, _⟩ := g.1 c' hc'
    exact ⟨c, hc, hid⟩
  · rintro ⟨c, hc, rfl⟩
    obtain ⟨c', hc', hid, _⟩ := g.2 c hc
    exact ⟨c', hc', hid⟩

theorem well_chanK {s s' : Server} (g : ChanGrows s s') {r : RStore} (w : r.Well (ChanK s)) : r.Well (ChanK s') :=
  ⟨w.1, fun ch k => w.2 ch ((chanK_next g ch).mp k)⟩

end Proofs

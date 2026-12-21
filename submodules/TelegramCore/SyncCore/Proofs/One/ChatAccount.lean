import Proofs.One.ChatServer

/-!
G's invariant of every account chat of the finer store, kept by an account plan's commit (phase C4b.3b): a pushed
batch's run, entry by entry, and a difference's answer, one batch per chat (`acctG_commit`).
-/

namespace Proofs

open Model SyncCore SyncCore.Account
open SyncCore.History (topId)

variable {mp : Nat → List Space}

/-! ### A run of entries as a batch -/

theorem LogChain.same {p q : Nat} {log : List LogEntry} (h : LogChain p log q) {e x : LogEntry}
    (he : e ∈ log) (hx : x ∈ log) (hp : x.pts = e.pts) : x = e := by
  have pw := h.pairwise
  clear h
  induction pw with
  | nil => cases he
  | cons hlt _ ih =>
    rcases List.mem_cons.mp he with rfl | he' <;> rcases List.mem_cons.mp hx with rfl | hx'
    · rfl
    · have := hlt _ hx'; omega
    · have := hlt _ he'; omega
    · exact ih he' hx'

theorem LogChain.count_pos {p q : Nat} {log : List LogEntry} (h : LogChain p log q) {e : LogEntry} (he : e ∈ log) :
    0 < e.ptsCount := by
  induction h with
  | nil => cases he
  | cons hc _ _ ih => rcases List.mem_cons.mp he with rfl | he; exact hc; exact ih he

section
variable {log : List LogEntry} {cur mine cl : Nat → Prop} {h t : HStore} {P Q : Nat}

/-- The entries `T` of the log in `(P, Q]`, as a batch: `xs` the ids of the chat they made that the server still has, at
least, and `D` the ids they deleted. -/
theorem batch_of (L : ChatLog log cur mine) (hle : P ≤ Q) {T : List LogEntry}
    (hT : ∀ e, e ∈ T ↔ e ∈ log ∧ P < e.pts ∧ e.pts ≤ Q) {xs D : List Nat}
    (hxs : ∀ i ∈ xs, mine i ∧ ∃ e ∈ T, e.creates i = true) (hall : ∀ i, cur i → (∃ e ∈ T, e.creates i = true) → i ∈ xs)
    (hD : ∀ i ∈ D, ∃ e ∈ T, e.deletes i = true) (hDall : ∀ e ∈ T, ∀ i, e.deletes i = true → i ∈ D) :
    Batch log cur mine P Q xs D := by
  refine ⟨hle, ?_, ?_, ?_, ?_, fun i hi => ?_⟩
  rotate_left 4
  · obtain ⟨e, he, hd⟩ := hD i hi
    obtain ⟨he', h1, h2⟩ := (hT e).mp he
    exact ⟨e, he', h1, h2, hd⟩
  · intro i hi
    obtain ⟨hm, e, he, hc⟩ := hxs i hi
    obtain ⟨he', h1, h2⟩ := (hT e).mp he
    refine ⟨hm, ⟨e, he', h2, hc⟩, ?_⟩
    rintro ⟨e', he'', hp, hc'⟩
    have := L.createdFirst e he' e' he'' i hc (by omega)
    rw [creates_touches hc'] at this; cases this
  · rintro i hc ⟨e, he, hp, hcr⟩
    by_cases hP : e.pts ≤ P
    · exact .inl ⟨e, he, hP, hcr⟩
    · exact .inr (hall i hc ⟨e, (hT e).mpr ⟨he, by omega, hp⟩, hcr⟩)
  · intro i hi
    obtain ⟨e, he, hd⟩ := hD i hi
    exact L.deleted e ((hT e).mp he).1 i hd
  · exact fun e he h1 h2 i hd _ => hDall e ((hT e).mpr ⟨he, h1, h2⟩) i hd

theorem ChatG.congr_cl {cl' : Nat → Prop} (g : ChatG log cur mine cl P h) (hc : ∀ i, cl i ↔ cl' i) :
    ChatG log cur mine cl' P h := by
  have : cl = cl' := funext fun i => propext (hc i)
  subst this; exact g

/-- A batch with nothing for the chat moves only its pts. -/
theorem ChatG.pass (g : ChatG log cur mine cl P h) (L : ChatLog log cur mine) {D : List Nat}
    (B : Batch log cur mine P Q [] D) : ChatG log cur mine (fun i => cl i ∨ i ∈ D) Q h := by
  have := ChatG.deliverRaw g L B mainOnly
  rwa [show h.deliverAll mainOnly [] = h from rfl] at this

/-- A batch `xs` delivered as the finer store does (nothing written for an empty one), then its deletions. -/
theorem ChatG.batch (g : ChatG log cur mine cl P h) (L : ChatLog log cur mine) {xs D : List Nat}
    (B : Batch log cur mine P Q xs D) {d : HStore} (hd : d = (h.deliverAll mp xs).raised ∨ (xs = [] ∧ d = h))
    (hst : ∀ i, i ∈ t.stored ↔ i ∈ d.stored ∧ i ∉ D) (hun : ∀ i, i ∈ t.unverified ↔ i ∈ d.unverified ∧ i ∉ D)
    (hho : t.holes = d.holes) (hsy : t.synced = d.synced) : ChatG log cur mine cl Q t := by
  refine ChatG.drop ?_ B.gone hst hun hho hsy
  rcases hd with rfl | ⟨rfl, rfl⟩
  · exact g.deliver L B mp
  · exact g.pass L B

/-- Every server id of a chat made in `(F, P]` is stored: what a reset that may still write the store down to pts `F`
keeps (`F` the world's floor). -/
def Owed (log : List LogEntry) (cur : Nat → Prop) (F P : Nat) (h : HStore) : Prop :=
  ∀ i, cur i → MadeBy log P i → ¬ MadeBy log F i → i ∈ h.stored

/-- A chat's invariant with what is owed above `F`. -/
def ChatGO (log : List LogEntry) (cur mine cl : Nat → Prop) (F P : Nat) (h : HStore) : Prop :=
  ChatG log cur mine cl P h ∧ Owed log cur F P h

theorem Owed.mono {F F' : Nat} (o : Owed log cur F P h) (hF : F ≤ F') : Owed log cur F' P h :=
  fun i hc hm hn => o i hc hm fun hF' => hn (hF'.mono hF)

theorem owed_of_le {F : Nat} (hF : P ≤ F) : Owed log cur F P h := fun _ _ hm hn => absurd (hm.mono hF) hn

/-- A batch written keeps both. -/
theorem ChatGO.batch {F : Nat} (g : ChatGO log cur mine cl F P h) (L : ChatLog log cur mine) {xs D : List Nat}
    (B : Batch log cur mine P Q xs D) {d : HStore} (hd : d = (h.deliverAll mp xs).raised ∨ (xs = [] ∧ d = h))
    (hst : ∀ i, i ∈ t.stored ↔ i ∈ d.stored ∧ i ∉ D) (hun : ∀ i, i ∈ t.unverified ↔ i ∈ d.unverified ∧ i ∉ D)
    (hho : t.holes = d.holes) (hsy : t.synced = d.synced) : ChatGO log cur mine cl F Q t := by
  refine ⟨ChatG.batch g.1 L B hd hst hun hho hsy, fun i hc hm hn => (hst i).mpr ⟨?_, fun hD => B.gone i hD hc⟩⟩
  have hin : i ∈ h.stored ∨ i ∈ xs := (B.all i hc hm).imp (fun hP => g.2 i hc hP hn) id
  rcases hd with rfl | ⟨rfl, rfl⟩
  · rw [raised_stored]; exact deliverAll_stored_mem hin
  · exact hin.resolve_right (by simp)

end

/-! ### The finer store's account writes, chat by chat -/

/-- The ids an update deletes. -/
def delIds (u : UpdateRecord Unit) : List Nat :=
  match u.kind with
  | .delete ids => ids.toList
  | _ => []

/-- `t` is `d` without the ids `D`. -/
structure Dropped (d t : HStore) (D : List Nat) : Prop where
  stored : ∀ i, i ∈ t.stored ↔ i ∈ d.stored ∧ i ∉ D
  unverified : ∀ i, i ∈ t.unverified ↔ i ∈ d.unverified ∧ i ∉ D
  holes : t.holes = d.holes
  synced : t.synced = d.synced
  /-- What P outside the main history reads beside the stored ids (phase C4k). -/
  marks : t.marks = d.marks
  spaceHoles : t.spaceHoles = d.spaceHoles

theorem Dropped.refl (d : HStore) : Dropped d d [] := ⟨by simp, by simp, rfl, rfl, rfl, rfl⟩

theorem Dropped.trans {a b c : HStore} {D D' : List Nat} (h1 : Dropped a b D) (h2 : Dropped b c D') :
    Dropped a c (D ++ D') :=
  ⟨fun i => by rw [h2.stored, h1.stored, List.mem_append]; grind,
    fun i => by rw [h2.unverified, h1.unverified, List.mem_append]; grind,
    h2.holes.trans h1.holes, h2.synced.trans h1.synced, h2.marks.trans h1.marks, h2.spaceHoles.trans h1.spaceHoles⟩

/-- `t` is `h` after a batch that took its chat from pts `P` to `Q`: delivered in order by the spaces map `m` (phase
C4k), then the ids `D` deleted. -/
def Writes (m : Nat → List Space) (log : List LogEntry) (cur mine : Nat → Prop) (P Q : Nat) (h t : HStore)
    (D : List Nat) : Prop :=
  ∃ xs d, Batch log cur mine P Q xs D ∧ (d = (h.deliverAll m xs).raised ∨ (xs = [] ∧ d = h)) ∧
    Dropped d t D

theorem ChatGO.writes {m : Nat → List Space} {log : List LogEntry} {cur mine cl : Nat → Prop} {F P Q : Nat} {h t : HStore} {D : List Nat}
    (g : ChatGO log cur mine cl F P h) (L : ChatLog log cur mine) (W : Writes m log cur mine P Q h t D) :
    ChatGO log cur mine cl F Q t :=
  let ⟨_, _, B, hd, D'⟩ := W
  ChatGO.batch g L B hd D'.stored D'.unverified D'.holes D'.synced

theorem dropped_deletes (q : PeerId) : ∀ (ids : List Nat) (r : RStore), Dropped (r.chat q).history
    ((ids.foldl (fun (r : RStore) id => { r with chats := r.chats.map fun x => (x.1, x.2.delete id) }) r).chat q).history ids
  | [], r => Dropped.refl _
  | id :: rest, r => by
    simp only [List.foldl_cons]
    have h1 : Dropped (r.chat q).history
        (({ r with chats := r.chats.map fun x => (x.1, x.2.delete id) } : RStore).chat q).history [id] := by
      rw [chat_deleteAll]
      exact ⟨fun i => by simp [RChat.delete], fun i => by simp [RChat.delete], rfl, rfl, rfl, rfl⟩
    exact h1.trans (dropped_deletes q rest _)

/-- An update that delivers nothing drops what it deletes. -/
theorem dropped_update (q : PeerId) (r : RStore) {u : UpdateRecord Unit} (hn : ∀ m, u.kind ≠ .newMessage m) :
    Dropped (r.chat q).history ((r.applyAccountUpdate u).chat q).history (delIds u) := by
  unfold RStore.applyAccountUpdate delIds
  cases hk : u.kind with
  | newMessage m => exact absurd hk (hn m)
  | edit m =>
    simp only []
    split
    · rw [putAccount_history]; exact Dropped.refl _
    · exact Dropped.refl _
  | delete ids => simp only []; rw [← Array.foldl_toList]; exact dropped_deletes q ids.toList r
  | webPage => exact Dropped.refl _
  | other => exact Dropped.refl _

theorem dropped_updates (q : PeerId) : ∀ (us : List (UpdateRecord Unit)) (r : RStore),
    (∀ u ∈ us, ∀ m, u.kind ≠ .newMessage m) →
    Dropped (r.chat q).history ((us.foldl RStore.applyAccountUpdate r).chat q).history (us.flatMap delIds)
  | [], _, _ => Dropped.refl _
  | u :: rest, r, hn => by
    simp only [List.foldl_cons, List.flatMap_cons]
    exact (dropped_update q r (hn u (List.mem_cons_self ..))).trans
      (dropped_updates q rest _ fun v hv => hn v (List.mem_cons_of_mem _ hv))

/-- A plan's messages of the chat `q`. -/
def chatIds (ms : List (MessageRecord Unit)) (q : PeerId) : List Nat := (ms.filter (·.key.peer == q)).map (·.key.id)

/-- The delivery of a plan's messages, chat by chat. -/
theorem delivered_chat (ms : List (MessageRecord Unit)) (q : PeerId) : ∀ (peers : List PeerId) (r : RStore), peers.Nodup →
    ((peers.foldl (fun r p => r.setChat p ((r.chat p).deliverHistory mp ((ms.filter (·.key.peer == p)).map (·.key.id)))) r).chat q) =
      if q ∈ peers then (r.chat q).deliverHistory mp (chatIds ms q) else r.chat q
  | [], r, _ => by simp
  | p :: rest, r, hn => by
    obtain ⟨h1, h2⟩ := List.nodup_cons.mp hn
    simp only [List.foldl_cons]
    rw [delivered_chat ms q rest _ h2, chat_setChat]
    by_cases hq : q = p
    · subst hq; simp [h1, chatIds]
    · simp [hq]

theorem putAll_history (q : PeerId) : ∀ (ms : List (MessageRecord Unit)) (r : RStore),
    ((ms.foldl (fun r m => r.putAccount m.key.id (StoredMessage.ofRecord m)) r).chat q).history = (r.chat q).history
  | [], _ => rfl
  | m :: rest, r => by simp only [List.foldl_cons]; rw [putAll_history q rest, putAccount_history]

/-- An account plan's write of the chat `q`: its messages there in order, then its deletions, whatever its updates edit. -/
theorem commitAccount_chat (r : RStore) (p : WritePlan Unit) (q : PeerId)
    (hn : ∀ u ∈ p.updates.toList, ∀ m, u.kind ≠ .newMessage m) :
    ∃ d : HStore, (d = ((r.chat q).history.deliverAll r.spacesOf (idsOnce (chatIds p.messages.toList q))).raised ∨
        (chatIds p.messages.toList q = [] ∧ d = (r.chat q).history)) ∧
      Dropped d ((r.commitAccount p).chat q).history (p.updates.toList.flatMap delIds) := by
  let ms := p.messages.toList
  let delivered := (ms.map (·.key.peer)).eraseDups.foldl
    (fun r1 p => r1.setChat p ((r1.chat p).deliverHistory r.spacesOf ((ms.filter (·.key.peer == p)).map (·.key.id)))) r
  let dated := ms.foldl (fun r m => r.putAccount m.key.id (StoredMessage.ofRecord m)) delivered
  have hc : (r.commitAccount p).chat q = (p.updates.toList.foldl RStore.applyAccountUpdate dated).chat q := by
    unfold RStore.commitAccount
    simp only [← Array.foldl_toList]
    cases p.state <;> rfl
  refine ⟨(delivered.chat q).history, ?_, ?_⟩
  · show ((ms.map (·.key.peer)).eraseDups.foldl _ r |>.chat q).history = _ ∨ _
    rw [delivered_chat ms q _ r (nodup_eraseDups_gen _)]
    split
    · exact .inl rfl
    · rename_i hq
      refine .inr ⟨?_, rfl⟩
      unfold chatIds
      rw [List.map_eq_nil_iff, List.filter_eq_nil_iff]
      intro m hm hp
      exact hq (List.mem_eraseDups.mpr (List.mem_map.mpr ⟨m, hm, by simpa using hp⟩))
  · rw [hc, ← putAll_history q ms delivered]
    exact dropped_updates q _ _ hn

/-! ### Every account chat's invariant -/

/-- G's invariant of every account chat, at the stored pts `P`, with what is owed above `F`. -/
def AcctG (s : Server) (r : RStore) (F P : Nat) : Prop :=
  ∀ p, ChatGO s.accountLog (AcctCur s p) (AcctMine s p) (AcctCleared s p) F P (r.chat p).history

theorem acctG_congr {s : Server} {r r' : RStore} {F P : Nat} (hc : ∀ p, (r'.chat p).history = (r.chat p).history)
    (g : AcctG s r F P) : AcctG s r' F P := fun p => by rw [hc p]; exact g p

theorem mine_iff {s : Server} {p q : PeerId} {i : Nat} (h : AcctMine s p i) : AcctMine s q i ↔ p = q := by
  obtain ⟨c, hc, rfl⟩ := h
  constructor
  · rintro ⟨c', hc', rfl⟩; rw [hc] at hc'; cases hc'; rfl
  · rintro rfl; exact ⟨c, hc, rfl⟩

/-- One log entry, the next after the stored pts, as each chat's batch. -/
theorem acct_entry_writes {shape : Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog)
    (r : RStore) {P : Nat} {e : LogEntry} (he : e ∈ s.accountLog) (hP : P + e.ptsCount = e.pts) (p : PeerId) :
    Writes r.spacesOf s.accountLog (AcctCur s p) (AcctMine s p) P e.pts (r.chat p).history
      ((r.applyAccountUpdate e.update).chat p).history (delIds e.update) := by
  have L := chatLog_account h fit p
  have hch := (good_of_reachable h).chain
  have hT : ∀ x, x ∈ [e] ↔ x ∈ s.accountLog ∧ P < x.pts ∧ x.pts ≤ e.pts := by
    intro x
    rw [List.mem_singleton]
    constructor
    · rintro rfl; exact ⟨he, by have := hch.count_pos he; omega, Nat.le_refl _⟩
    · rintro ⟨hx, h1, h2⟩
      by_cases hlt : x.pts < e.pts
      · have := hch.gap he hx hlt; omega
      · exact hch.same he hx (by omega)
  have hle : P ≤ e.pts := by omega
  cases hev : e.event with
  | newMessage m =>
    have hk : e.update.kind = .newMessage m.wire.record := by simp [LogEntry.update, LogEvent.kind, hev]
    have hm : AcctMine s m.chat.toPeerId m.id :=
      ⟨_, logChats_of_reachable h e he m (by simp [LogEntry.message?, hev]), rfl⟩
    have hcr : ∀ i, e.creates i = true ↔ m.id = i := fun i => by simp [LogEntry.creates, hev]
    have hdl : ∀ i, ¬ e.deletes i = true := fun i => by simp [LogEntry.deletes, hev]
    have B : Batch s.accountLog (AcctCur s p) (AcctMine s p) P e.pts (if p = m.chat.toPeerId then [m.id] else []) [] := by
      refine batch_of L hle hT ?_ ?_ (by simp) ?_
      · intro i hi
        split at hi
        · rename_i hp; subst hp; rw [List.mem_singleton] at hi; subst hi
          exact ⟨hm, e, List.mem_singleton.mpr rfl, (hcr _).mpr rfl⟩
        · cases hi
      · rintro i hc ⟨x, hx, hxc⟩
        rw [List.mem_singleton] at hx; subst hx
        have := (hcr i).mp hxc; subst this
        rw [ite_eq_left ((mine_iff hm).mp (L.curMade _ hc).1).symm]; exact List.mem_singleton.mpr rfl
      · intro x hx i hd
        rw [List.mem_singleton] at hx; subst hx; exact absurd hd (hdl i)
    have hc : ((r.applyAccountUpdate e.update).chat p).history =
        if p = m.chat.toPeerId then ((r.chat p).history.deliverAll r.spacesOf [m.id]).raised else (r.chat p).history := by
      unfold RStore.applyAccountUpdate; rw [hk]
      simp only []
      rw [putAccount_history, chat_setChat]
      by_cases hp : p = m.chat.toPeerId
      · subst hp; simp only [WireMessage.record, Message.wire, ↓reduceIte]; rfl
      · rw [ite_eq_right (show ¬ p = m.wire.record.key.peer from hp), ite_eq_right hp]
    have hd : delIds e.update = [] := by simp [delIds, hk]
    rw [hd]
    refine ⟨_, ((r.applyAccountUpdate e.update).chat p).history, B, ?_, Dropped.refl _⟩
    rw [hc]; split
    · exact .inl rfl
    · exact .inr ⟨rfl, rfl⟩
  | edit m =>
    have hk : ∀ x, e.update.kind ≠ .newMessage x := fun x => by simp [LogEntry.update, LogEvent.kind, hev]
    have hd : delIds e.update = [] := by simp [delIds, LogEntry.update, LogEvent.kind, hev]
    have D := dropped_update p r hk
    rw [hd] at D
    rw [hd]
    refine ⟨[], _, batch_of (xs := []) (D := []) L hle hT (by simp) ?_ (by simp) ?_, .inr ⟨rfl, rfl⟩, D⟩
    · rintro i _ ⟨x, hx, hxc⟩
      rw [List.mem_singleton] at hx; subst hx; simp [LogEntry.creates, hev] at hxc
    · intro x hx i hxd
      rw [List.mem_singleton] at hx; subst hx; simp [LogEntry.deletes, hev] at hxd
  | delete c ids =>
    have hk : ∀ x, e.update.kind ≠ .newMessage x := fun x => by simp [LogEntry.update, LogEvent.kind, hev]
    have hd : delIds e.update = ids.toList := by simp [delIds, LogEntry.update, LogEvent.kind, hev]
    have D := dropped_update p r hk
    rw [hd] at D
    rw [hd]
    refine ⟨[], _, batch_of (xs := []) (D := ids.toList) L hle hT (by simp) ?_ ?_ ?_, .inr ⟨rfl, rfl⟩, D⟩
    · rintro i _ ⟨x, hx, hxc⟩
      rw [List.mem_singleton] at hx; subst hx; simp [LogEntry.creates, hev] at hxc
    · intro i hi
      exact ⟨e, List.mem_singleton.mpr rfl, by simpa [LogEntry.deletes, hev] using hi⟩
    · intro x hx i hxd
      rw [List.mem_singleton] at hx; subst hx; simpa [LogEntry.deletes, hev] using hxd

/-- One log entry, the next after the stored pts, applied. -/
theorem acctG_entry {shape : Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog) {r : RStore} {F : Nat}
    {P : Nat} (g : AcctG s r F P) {e : LogEntry} (he : e ∈ s.accountLog) (hP : P + e.ptsCount = e.pts) :
    AcctG s (r.applyAccountUpdate e.update) F e.pts :=
  fun p => (g p).writes (chatLog_account h fit p) (acct_entry_writes h fit r he hP p)

/-- The run so far keeps every chat's invariant at its value. -/
theorem acctG_run {shape : Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog) {r : RStore} {F : Nat} :
    ∀ (l : List (Spanned Unit)), (∀ x ∈ l, GenuineSpanned s x) → ∀ run : Run Unit,
      AcctG s (run.collected.toList.foldl RStore.applyAccountUpdate r) F run.value →
      AcctG s ((l.foldl Run.ptsStep run).collected.toList.foldl RStore.applyAccountUpdate r) F (l.foldl Run.ptsStep run).value
  | [], _, _, g => g
  | x :: rest, hl, run, g => by
    simp only [List.foldl_cons]
    refine acctG_run h fit rest (fun y hy => hl y (List.mem_cons_of_mem _ hy)) _ ?_
    obtain ⟨e, he, hspan, hup⟩ := hl x (List.mem_cons_self ..)
    unfold Run.ptsStep
    rw [hspan, hup]
    match hcl : classify run.value run.afterHole ⟨e.pts, e.ptsCount⟩ with
    | .alreadyApplied =>
      simp only [keptWhenApplied, update_not_webPage, Bool.false_eq_true, ↓reduceIte, Array.append_empty]
      exact g
    | .apply =>
      have happly := classify_apply_spec hcl
      simp only [Run.applySpan, Option.toArray_some, Array.toList_append, List.foldl_append, List.foldl_cons, List.foldl_nil]
      exact acctG_entry h fit g he happly
    | .gap => exact g

/-- A pushed batch's commit, its run advanced. -/
theorem acctG_batch {shape : Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog) {r : RStore} {F : Nat}
    {st : AccountState} {gs : Array (UpdateGroup Unit)} {src : Array Unit} (hg : Genuine s gs) (g : AcctG s r F st.pts) :
    AcctG s (r.commitAccount (batchPlan st gs src)) F (ptsRun st gs).value := by
  have hrun := acctG_run h fit (r := r) (ptsSpans gs) (ptsSpans_genuine hg) (Run.start st.pts st.date) g
  refine acctG_congr (fun p => ?_) hrun
  have hplan : batchPlan st gs src =
      { origin := .batch, guard := if (ptsRun st gs).advanced then .state st else .unguarded, sources := src,
        merges := (ptsRun st gs).merged, messages := #[], updates := (ptsRun st gs).collected,
        updatesDate := none,
        state := if (ptsRun st gs).advanced then some { st with pts := (ptsRun st gs).value } else none } := by
    unfold batchPlan; rw [sequence_genuine hg]
  rw [hplan]
  unfold RStore.commitAccount
  simp only [← Array.foldl_toList]
  split <;> rfl

/-- A difference's plan is a gathering over exactly the entries between its basis and the pts it leaves. -/
theorem difference_run {shape : Shape} {s : Server} (h : ServerReachable shape s) {limits : Limits} {st : AccountState}
    {a : Answer Unit} {plan : WritePlan Unit} (hle : st.pts ≤ s.pts)
    (hans : (s.difference limits st.pts none).toAnswer = some a) (hplan : differencePlan st a = some plan) :
    ∃ (T : List LogEntry) (st' : AccountState), plan.state = some st' ∧ st.pts ≤ st'.pts ∧ st'.pts ≤ s.pts ∧
      (∀ e, e ∈ T ↔ e ∈ s.accountLog ∧ st.pts < e.pts ∧ e.pts ≤ st'.pts) ∧
      plan.messages = (gatheredOf s T).newMessages.map WireMessage.record ∧
      plan.updates = (gatheredOf s T).otherUpdates.map WireUpdate.record := by
  have g := good_of_reachable h
  have hsorted := g.chain.pairwise
  unfold Server.difference at hans
  by_cases hge : st.pts ≥ s.pts
  · rw [ite_true_of hge] at hans
    simp only [WireAnswer.toAnswer, Option.some.injEq] at hans
    subst hans
    simp only [differencePlan, Option.some.injEq] at hplan
    subst hplan
    refine ⟨[], _, rfl, Nat.le_refl _, hle, fun e => ?_, by simp [gatheredOf, Gathered.empty],
      by simp [gatheredOf, Gathered.empty]⟩
    simp only [List.not_mem_nil, false_iff]; rintro ⟨_, h1, h2⟩; omega
  · rw [ite_false_of hge] at hans
    simp only [isTooLong, Bool.false_eq_true, ↓reduceIte] at hans
    generalize hE : s.accountLog.filter (fun x => decide (x.pts > st.pts)) = E at hans
    generalize hTk : E.take limits.differenceSlice = T at hans
    have inE : ∀ e, e ∈ E ↔ e ∈ s.accountLog ∧ st.pts < e.pts := by
      intro e; rw [← hE]; simp [List.mem_filter]
    have hsortedE : E.Pairwise (fun a b => a.pts < b.pts) := hE ▸ hsorted.filter _
    have inT : ∀ e ∈ T, e ∈ E := fun e he => by rw [← hTk] at he; exact List.mem_of_mem_take he
    have hsortedT : T.Pairwise (fun a b => a.pts < b.pts) := hTk ▸ hsortedE.sublist (List.take_sublist _ _)
    by_cases hlt : T.length < E.length
    · rw [ite_true_of hlt] at hans
      simp only [WireAnswer.toAnswer, accountUpdates_difference, Option.some.injEq] at hans
      subst hans
      simp only [differencePlan, Option.some.injEq] at hplan
      subst hplan
      obtain htl | ⟨y, htl⟩ : T.getLast? = none ∨ ∃ y, T.getLast? = some y := by cases T.getLast? <;> simp
      · have hnil := List.getLast?_eq_none_iff.mp htl
        refine ⟨T, _, rfl, ?_, ?_, fun e => ?_, rfl, rfl⟩
        · simp [WireState.toState, htl]
        · simpa [WireState.toState, htl] using hle
        · rw [hnil]; simp [WireState.toState]
      · have hyE := (inE y).mp (inT y (List.mem_of_getLast? htl))
        have hp : ({ s.state with pts := (T.getLast?.map (·.pts)).getD st.pts } : WireState).toState.pts = y.pts := by
          rw [htl]; rfl
        refine ⟨T, _, rfl, ?_, ?_, fun e => ?_, rfl, rfl⟩
        · rw [hp]; omega
        · rw [hp]; exact (g.chain.bounds.2 y hyE.1).2
        · rw [hp]
          constructor
          · exact fun he => ⟨((inE e).mp (inT e he)).1, ((inE e).mp (inT e he)).2, le_last hsortedT he htl⟩
          · rintro ⟨he, h1, h2⟩
            rw [← hTk]
            exact mem_take_of_le_last hsortedE ((inE e).mpr ⟨he, h1⟩) (by rw [hTk]; exact htl) h2
    · rw [ite_false_of hlt] at hans
      simp only [WireAnswer.toAnswer, accountUpdates_difference, Option.some.injEq] at hans
      subst hans
      simp only [differencePlan, Option.some.injEq] at hplan
      subst hplan
      have htake : T = E := by
        rw [← hTk]; exact List.take_of_length_le (by rw [← hTk] at hlt; simp only [List.length_take] at hlt; omega)
      refine ⟨T, _, rfl, hle, Nat.le_refl _, fun e => ?_, rfl, rfl⟩
      rw [htake, inE e]
      exact ⟨fun ⟨h1, h2⟩ => ⟨h1, h2, (g.chain.bounds.2 e h1).2⟩, fun ⟨h1, h2, _⟩ => ⟨h1, h2⟩⟩

/-- A difference's plan, as each chat's batch. -/
theorem acct_difference_writes {shape₀ shape : Shape} {s₀ s : Server} (h₀ : ServerReachable shape₀ s₀)
    (h : ServerReachable shape s) (hext : Extends s₀ s) (fit : LogFits s.accountLog) (r : RStore) {limits : Limits}
    {st : AccountState} {a : Answer Unit} {plan : WritePlan Unit} (hle : st.pts ≤ s₀.pts)
    (hans : (s₀.difference limits st.pts none).toAnswer = some a) (hplan : differencePlan st a = some plan) :
    ∃ st', plan.state = some st' ∧ ∀ p, Writes r.spacesOf s.accountLog (AcctCur s p) (AcctMine s p) st.pts st'.pts (r.chat p).history
      ((r.commitAccount plan).chat p).history (plan.updates.toList.flatMap delIds) := by
  obtain ⟨T, st', hst', hle', hle₀, hT₀, hm, hu⟩ := difference_run h₀ hle hans hplan
  refine ⟨st', hst', fun p => ?_⟩
  have L := chatLog_account h fit p
  have hrec := recordsTrue_difference h₀ hext hans hplan
  obtain ⟨more, hmore⟩ := hext
  have above := more_above h₀ h hmore
  have g₀ := good_of_reachable h₀
  have hT : ∀ e, e ∈ T ↔ e ∈ s.accountLog ∧ st.pts < e.pts ∧ e.pts ≤ st'.pts := by
    intro e
    rw [hT₀ e, hmore, List.mem_append]
    constructor
    · exact fun ⟨h1, h2⟩ => ⟨.inl h1, h2⟩
    · rintro ⟨h1 | h1, h2⟩
      · exact ⟨h1, h2⟩
      · have := above e h1; omega
  have hup : ∀ u ∈ plan.updates.toList, (∀ m, u.kind ≠ .newMessage m) ∧
      ∀ i ∈ delIds u, ∃ e ∈ T, e.deletes i = true := by
    intro u hu'
    rw [hu] at hu'
    simp only [Array.toList_map, List.mem_map] at hu'
    obtain ⟨wu, hwu, rfl⟩ := hu'
    rcases mem_other s₀.accountMessage? (T := T) (g := Gathered.empty)
        (by unfold gatheredOf at hwu; exact Array.mem_toList_iff.mp hwu) with hwu | ⟨e, he, m, now, hev, hcur, rfl⟩ |
        ⟨e, he, c, ids, hev, rfl⟩
    · simp [Gathered.empty] at hwu
    · exact ⟨fun m => by simp [WireUpdate.record], fun i hi => by simp [delIds, WireUpdate.record] at hi⟩
    · refine ⟨fun m => by simp [WireUpdate.record], fun i hi => ⟨e, he, ?_⟩⟩
      have : i ∈ ids := by simpa [delIds, WireUpdate.record] using hi
      simpa [LogEntry.deletes, hev] using this
  have hputs : ∀ i, i ∈ chatIds plan.messages.toList p → AcctMine s p i ∧ ∃ e ∈ T, e.creates i = true := by
    intro i hi
    obtain ⟨m, hm', rfl⟩ := List.mem_map.mp hi
    obtain ⟨hmem, hp⟩ := List.mem_filter.mp hm'
    obtain ⟨c, hc1, hc2⟩ := hrec.1 m hmem
    refine ⟨⟨c, hc1, by rw [hc2]; simpa using hp⟩, ?_⟩
    rw [hm] at hmem
    obtain ⟨_, _, _, he⟩ := puts_for_id g₀ hmem rfl
    exact he
  have B : Batch s.accountLog (AcctCur s p) (AcctMine s p) st.pts st'.pts (chatIds plan.messages.toList p)
      (plan.updates.toList.flatMap delIds) := by
    refine batch_of L hle' hT hputs ?_ ?_ ?_
    · rintro i hc ⟨e, he, hcr⟩
      obtain ⟨⟨c, hc1, hc2⟩, _⟩ := L.curMade i hc
      cases hev : e.event with
      | edit m => simp [LogEntry.creates, hev] at hcr
      | delete c ids => simp [LogEntry.creates, hev] at hcr
      | newMessage m =>
        have hid : m.id = i := by simpa [LogEntry.creates, hev] using hcr
        subst hid
        have hel := (hT₀ e).mp he
        have hne : s₀.accountMessage? m.id ≠ none := by
          intro hn
          rw [g₀.record] at hn
          obtain ⟨d, hd, hdd⟩ := deleted_of_lastMessage_none hn ⟨e, hel.1, creates_touches hcr⟩
          exact L.deleted d (by rw [hmore]; exact List.mem_append_left _ hd) _ hdd hc
        obtain ⟨now, hnow⟩ := Option.ne_none_iff_exists'.mp hne
        have hnid := accountMessage?_id g₀ hnow
        have hmem : now.wire.record ∈ plan.messages.toList := by
          rw [hm, Array.toList_map]
          exact List.mem_map.mpr ⟨_, Array.mem_toList_iff.mpr (new_complete _ he hev hnow _), rfl⟩
        obtain ⟨c', hc1', hc2'⟩ := hrec.1 _ hmem
        refine List.mem_map.mpr ⟨now.wire.record, List.mem_filter.mpr ⟨hmem, ?_⟩, hnid⟩
        have : now.wire.record.key.id = m.id := hnid
        rw [this, hc1] at hc1'; cases hc1'
        simp [← hc2', hc2]
    · intro i hi
      obtain ⟨u, hu', hi⟩ := List.mem_flatMap.mp hi
      exact (hup u hu').2 i hi
    · intro e he i hd
      cases hev : e.event with
      | newMessage m => simp [LogEntry.deletes, hev] at hd
      | edit m => simp [LogEntry.deletes, hev] at hd
      | delete c ids =>
        refine List.mem_flatMap.mpr ⟨(WireUpdate.deleteMessages ids e.pts e.ptsCount).record, ?_, ?_⟩
        · rw [hu, Array.toList_map]
          exact List.mem_map.mpr ⟨_, Array.mem_toList_iff.mpr (delete_complete _ he hev _), rfl⟩
        · simpa [delIds, WireUpdate.record, LogEntry.deletes, hev] using hd
  obtain ⟨d, hd, D⟩ := commitAccount_chat r plan p fun u hu' => (hup u hu').1
  exact ⟨_, d, B.once, hd.imp_right fun ⟨h1, h2⟩ => ⟨by rw [h1]; rfl, h2⟩, D⟩

/-- A difference's answer, of a server the current one extends, committed. -/
theorem acctG_difference {shape₀ shape : Shape} {s₀ s : Server} (h₀ : ServerReachable shape₀ s₀)
    (h : ServerReachable shape s) (hext : Extends s₀ s) (fit : LogFits s.accountLog) {r : RStore} {F : Nat} {limits : Limits}
    {st : AccountState} {a : Answer Unit} {plan : WritePlan Unit} (g : AcctG s r F st.pts) (hle : st.pts ≤ s₀.pts)
    (hans : (s₀.difference limits st.pts none).toAnswer = some a) (hplan : differencePlan st a = some plan) :
    ∃ st', plan.state = some st' ∧ AcctG s (r.commitAccount plan) F st'.pts :=
  let ⟨st', hs, W⟩ := acct_difference_writes h₀ h hext fit r hle hans hplan
  ⟨st', hs, fun p => (g p).writes (chatLog_account h fit p) (W p)⟩

/-- An account plan's commit, its guard holding: every chat's invariant at the pts M3's store then has. -/
theorem acctG_commit {shape : Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog)
    {store : Store} {limits : Limits} {p : WritePlan Unit} (hp : PlanOk s limits p)
    (hh : p.guard.holds store.state = true) {r : RStore} {F : Nat} (g : AcctG s r F store.pts) :
    AcctG s (r.commitAccount p) F (store.apply p).pts := by
  rcases hp with ⟨st, gs, src, rfl, hg⟩ | ⟨basis, limit, a, hpl, ha⟩
  · have hshape := ptsRun_shape (st := st) hg
    have hplanEq : batchPlan st gs src =
        { origin := .batch, guard := if (ptsRun st gs).advanced then .state st else .unguarded, sources := src,
          merges := (ptsRun st gs).merged, messages := #[], updates := (ptsRun st gs).collected, updatesDate := none,
          state := if (ptsRun st gs).advanced then some { st with pts := (ptsRun st gs).value } else none } := by
      unfold batchPlan; rw [sequence_genuine hg]
    cases hadv : (ptsRun st gs).advanced
    · have hcol := hshape.2 hadv
      rw [apply_same (by rw [hplanEq]) (by rw [hplanEq, hcol]) (by rw [hplanEq, hadv]; rfl)]
      refine acctG_congr (fun q => ?_) g
      rw [hplanEq, hcol, hadv]; rfl
    · have hst : store.state = some st := by
        rw [hplanEq, hadv] at hh; simpa [StateGuard.holds] using hh
      have hpts : (store.apply (batchPlan st gs src)).pts = (ptsRun st gs).value := by
        unfold Store.pts; rw [apply_state, hplanEq, hadv]; rfl
      rw [hpts]
      exact acctG_batch h fit hg (by rw [← pts_of_state hst]; exact g)
  · have hq : ∃ q, differencePlan basis a = some q ∧ p.messages = q.messages ∧ p.updates = q.updates ∧
        (∀ st', q.state = some st' → (store.apply p).pts = st'.pts) ∧ q.guard = p.guard := by
      rcases hpl with hpl | hpl
      · exact ⟨p, hpl, rfl, rfl, fun st' hs => by unfold Store.pts; rw [apply_state, hs]; rfl, rfl⟩
      · obtain ⟨q, hq, rfl⟩ := extensionDifferencePlan_eq hpl
        refine ⟨q, hq, rfl, rfl, fun st' hs => ?_, rfl⟩
        rw [(apply_redate store q basis.date basis.seq).2.1]
        unfold Store.pts; rw [apply_state, hs]; rfl
    obtain ⟨q, hq, hqm, hqu, hqp, hqg⟩ := hq
    have hst : store.state = some basis := by
      rw [← hqg, differencePlan_guard hq] at hh; simpa [StateGuard.holds] using hh
    have hcong : ∀ c, ((r.commitAccount p).chat c).history = ((r.commitAccount q).chat c).history := by
      intro c
      unfold RStore.commitAccount
      rw [hqm, hqu]
      cases p.state <;> cases q.state <;> rfl
    rw [pts_of_state hst] at g
    rcases ha with (⟨e, rfl⟩ | ⟨_, rfl⟩) | ⟨shape0, s₀, hr0, hext, hans⟩
    · simp [differencePlan] at hq
    · simp [differencePlan] at hq
    · have hans := difference_limit_free hans hq
      by_cases hle : basis.pts ≤ s₀.pts
      · obtain ⟨st', hs, hg⟩ := acctG_difference hr0 h hext fit g hle hans hq
        rw [hqp st' hs]
        exact acctG_congr hcong hg
      · have ha : a = .differenceEmpty s₀.date s₀.seq () := by
          unfold Server.difference at hans
          rw [ite_true_of (by omega)] at hans
          simp [WireAnswer.toAnswer] at hans; exact hans.symm
        subst ha
        simp only [differencePlan, Option.some.injEq] at hq
        subst hq
        rw [hqp _ rfl]
        exact acctG_congr hcong g

end Proofs

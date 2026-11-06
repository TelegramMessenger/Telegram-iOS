import Proofs.World.ChannelLaws
import Proofs.World.Holes

/-! What a channel commit does to the channel's agreement (M3). The account's commit lemmas are reused one message id
at a time: a channel record is a lawful server (`ChannelState.asServer`), and for one id the channel store reads as an
account store that agrees with that server everywhere else (`vstore`), so `agreesAt_entryL` and `gathered_agreesAtL`
carry the id's clauses through a pushed prefix or a difference. -/

namespace Proofs

open Model SyncCore

/-! ### A channel as a lawful server -/

/-- A channel's messages as an account chat's (the peer only has to be an account chat's). -/
def _root_.Model.ChannelState.asChat (c : ChannelState) : ChatState :=
  { peer := .user 0, messages := c.messages, clearedTop := none, historyClearIds := [] }

/-- One channel as a server: its log, pts and next id, and its messages as the one account chat's. -/
def _root_.Model.ChannelState.asServer (c : ChannelState) : Server :=
  { (default : Server) with accountLog := c.log, pts := c.pts, nextAccountId := c.nextId, chats := [c.asChat] }

theorem asServer_message (c : ChannelState) (id : Nat) : c.asServer.accountMessage? id = c.find id := by
  simp [ChannelState.asServer, ChannelState.asChat, Server.accountMessage?, Peer.isChannel, ChannelState.find]

theorem asServer_record (c : ChannelState) (id : Nat) : c.asServer.record id = (c.find id).map StoredMessage.ofMessage := by
  unfold Server.record; rw [asServer_message]

theorem lawful_asServer {c : ChannelState} (gc : GoodChan c) : LawfulLog c.asServer :=
  { toGoodLog := ⟨gc.logFresh, gc.chain, gc.createdFirst, gc.deletedLast, gc.created⟩
    record := fun id => by rw [asServer_message]; exact gc.record id
    idOk := fun id v h => by
      rw [asServer_message] at h
      simpa using List.find?_some h }

/-! ### One id's clauses -/

/-- Agrees' two clauses for one id at pts `P`, against the channel `c`'s record. -/
def Clause (msg : Option StoredMessage) (c : ChannelState) (P id : Nat) : Prop :=
  ((∀ e ∈ c.log, P < e.pts → e.touches id = false) → msg = (c.find id).map StoredMessage.ofMessage) ∧
  (((c.find id).isSome) → (∃ e ∈ c.log, e.pts ≤ P ∧ e.creates id = true) → msg.isSome)

/-- The account store standing for channel `c` at one id: the id holds `v`, every other id the record's value. -/
def vstore (c : ChannelState) (id : Nat) (v : Option StoredMessage) (P : Nat) : Store :=
  { state := some { pts := P, qts := 0, date := 0, seq := 0 },
    messages := (v.map fun x => [(id, x)]).getD [] ++
      (c.messages.filter (fun (m : Message) => m.id != id)).map fun m => (m.id, StoredMessage.ofMessage m) }

theorem find_map_filter (l : List Message) (id x : Nat) (hx : x ≠ id) :
    (((l.filter (fun (m : Message) => m.id != id)).map fun m => (m.id, StoredMessage.ofMessage m)).find?
      (·.1 == x)).map (·.2) = (l.find? (·.id == x)).map StoredMessage.ofMessage := by
  induction l with
  | nil => rfl
  | cons m rest ih =>
    by_cases hm : m.id = id
    · have hne : (m.id == x) = false := by simp; omega
      have hf : (m.id != id) = false := by simp [hm]
      rw [List.filter_cons]; simp only [hf, Bool.false_eq_true, ↓reduceIte]
      rw [ih, List.find?_cons, hne]
    · have hm' : (m.id != id) = true := by simpa using hm
      rw [List.filter_cons]; simp only [hm', ↓reduceIte]
      rw [List.map_cons, List.find?_cons, List.find?_cons]
      by_cases hmx : m.id = x
      · simp [hmx]
      · have : (m.id == x) = false := by simpa using hmx
        simp only [this]; exact ih

theorem vstore_message (c : ChannelState) (id : Nat) (v : Option StoredMessage) (P x : Nat) :
    (vstore c id v P).message x = if x = id then v else (c.find x).map StoredMessage.ofMessage := by
  unfold vstore Store.message
  by_cases hx : x = id
  · subst hx
    cases v with
    | none =>
      simp only [Option.map_none, Option.getD_none, List.nil_append, ↓reduceIte]
      rw [List.find?_eq_none.mpr]; · rfl
      intro p hp
      simp only [List.mem_map, List.mem_filter] at hp
      obtain ⟨m, ⟨_, hm⟩, rfl⟩ := hp
      simpa using hm
    | some w => simp
  · simp only [hx, ↓reduceIte]
    cases v with
    | none => simp only [Option.map_none, Option.getD_none, List.nil_append]; exact find_map_filter _ _ _ hx
    | some w =>
      simp only [Option.map_some, Option.getD_some, List.singleton_append, List.find?_cons]
      have : (id == x) = false := by simpa using (Ne.symm hx)
      simp only [this]; exact find_map_filter _ _ _ hx

/-- The virtual store agrees with the channel wherever the id does. -/
theorem vstore_agrees {c : ChannelState} {id : Nat} {v : Option StoredMessage} {P : Nat} (h : Clause v c P id) :
    AgreesAt (vstore c id v P) P c.asServer := by
  refine ⟨fun x hun => ?_, fun x hsome hcr => ?_⟩
  · rw [vstore_message, asServer_record]
    split
    · rename_i hx; subst hx; exact h.1 hun
    · rfl
  · rw [vstore_message]
    rw [asServer_record] at hsome
    split
    · rename_i hx; subst hx; exact h.2 (by simpa using hsome) hcr
    · simpa using hsome

/-- What an agreeing account store says of one id is the id's clause. -/
theorem clause_of_agrees {store : Store} {c : ChannelState} {P : Nat} (h : AgreesAt store P c.asServer) (id : Nat) :
    Clause (store.message id) c P id :=
  ⟨fun hun => by rw [← asServer_record]; exact h.1 id hun,
   fun hsome hcr => h.2 id (by rw [asServer_record]; simpa using hsome) hcr⟩

/-! ### The channel store, one id at a time -/

theorem cs_message_erase (cs : ChannelStore) (c id c' x : Nat) :
    (cs.erase c id).message c' x = if (c, id) = (c', x) then none else cs.message c' x := by
  unfold ChannelStore.erase ChannelStore.message
  by_cases h : (c, id) = (c', x)
  · rw [if_pos h]
    rw [List.find?_eq_none.mpr]; · rfl
    intro p hp
    have := (List.mem_filter.mp hp).2
    simp only [bne_iff_ne, ne_eq] at this
    intro heq
    have : p.1 = (c', x) := by simpa using heq
    exact absurd (h.trans this.symm) (by intro e; exact (by simpa [e] using ‹¬p.1 = (c, id)›))
  · rw [if_neg h, List.find?_filter]
    congr 2
    funext p
    by_cases hp : p.1 = (c', x)
    · have : p.1 ≠ (c, id) := by rw [hp]; exact Ne.symm h
      simp only [hp, beq_self_eq_true, bne_iff_ne, ne_eq, decide_eq_true_eq]
      exact ⟨fun e => this (hp.trans e), trivial⟩
    · simp [hp]

theorem cs_message_put (cs : ChannelStore) (c c' x : Nat) (r : MessageRecord Unit) :
    (cs.put c r).message c' x =
      if (c, r.key.id) = (c', x) then some (StoredMessage.ofRecord r) else cs.message c' x := by
  unfold ChannelStore.put
  show ((((c, r.key.id), StoredMessage.ofRecord r) :: (cs.erase c r.key.id).messages).find? (·.1 == (c', x))).map (·.2) = _
  rw [List.find?_cons]
  by_cases h : (c, r.key.id) = (c', x)
  · simp [h]
  · have : ((c, r.key.id) == (c', x)) = false := by simpa using h
    simp only [this, if_neg h]
    have := cs_message_erase cs c r.key.id c' x
    rw [if_neg h] at this
    exact this

theorem cs_message_eraseAll (ids : List Nat) (c c' x : Nat) :
    ∀ cs : ChannelStore, (ids.foldl (fun cs id => cs.erase c id) cs).message c' x =
      if c = c' ∧ x ∈ ids then none else cs.message c' x := by
  induction ids with
  | nil => intro cs; simp
  | cons i rest ih =>
    intro cs
    simp only [List.foldl_cons]
    rw [ih, cs_message_erase]
    by_cases hc : c = c'
    · by_cases hx : x ∈ rest
      · simp [hc, hx]
      · by_cases hi : i = x
        · simp [hc, hi]
        · simp [hc, hx, hi, Ne.symm hi]
    · simp [hc]

theorem cs_applyUpdate_message (cs : ChannelStore) (c c' x : Nat) (u : UpdateRecord Unit) :
    (cs.applyUpdate c u).message c' x = if c = c' then stepU x (cs.message c' x) u else cs.message c' x := by
  unfold ChannelStore.applyUpdate stepU
  by_cases hc : c = c'
  · subst hc
    simp only [↓reduceIte]
    cases hk : u.kind with
    | newMessage r => dsimp only; rw [cs_message_put]; by_cases h : r.key.id = x <;> simp [h]
    | edit r =>
      dsimp only
      unfold ChannelStore.edit
      by_cases h : r.key.id = x
      · subst h
        cases hm : cs.message c r.key.id with
        | none => simp [hm]
        | some v => simp [cs_message_put]
      · split
        · rw [cs_message_put]; simp [h]
        · simp [h]
    | delete ids => dsimp only; rw [← Array.foldl_toList, cs_message_eraseAll]; by_cases h : x ∈ ids.toList <;> simp [h]
    | webPage => rfl
    | other => rfl
  · simp only [hc, ↓reduceIte]
    cases hk : u.kind with
    | newMessage r => dsimp only; rw [cs_message_put]; simp [hc]
    | edit r =>
      dsimp only
      unfold ChannelStore.edit
      split
      · rw [cs_message_put]; simp [hc]
      · rfl
    | delete ids => dsimp only; rw [← Array.foldl_toList, cs_message_eraseAll]; simp [hc]
    | webPage => rfl
    | other => rfl

theorem cs_put_fold (rs : List (MessageRecord Unit)) (c x : Nat) :
    ∀ cs : ChannelStore, (rs.foldl (fun cs r => cs.put c r) cs).message c x =
      rs.foldl (fun acc r => if r.key.id = x then some (StoredMessage.ofRecord r) else acc) (cs.message c x) := by
  induction rs with
  | nil => intro cs; rfl
  | cons r rest ih => intro cs; simp only [List.foldl_cons]; rw [ih, cs_message_put]; simp

theorem cs_update_fold (us : List (UpdateRecord Unit)) (c x : Nat) :
    ∀ cs : ChannelStore, (us.foldl (fun cs u => cs.applyUpdate c u) cs).message c x = us.foldl (stepU x) (cs.message c x) := by
  induction us with
  | nil => intro cs; rfl
  | cons u rest ih => intro cs; simp only [List.foldl_cons]; rw [ih, cs_applyUpdate_message]; simp

/-- A plan without a hole: its puts, then its updates, on the id's stored value. -/
theorem cs_apply_message (cs : ChannelStore) (plan : Channels.WritePlan Unit) (hh : plan.hole = none) (x : Nat) :
    (cs.apply plan).message plan.channel.id x = plan.updates.toList.foldl (stepU x)
      (plan.messages.toList.foldl (fun acc r => if r.key.id = x then some (StoredMessage.ofRecord r) else acc)
        (cs.message plan.channel.id x)) := by
  unfold ChannelStore.apply
  rw [hh]
  dsimp only
  split <;>
  · show (plan.updates.foldl (fun cs u => cs.applyUpdate plan.channel.id u)
        (plan.messages.foldl (fun cs r => cs.put plan.channel.id r) cs)).message plan.channel.id x = _
    rw [← Array.foldl_toList, cs_update_fold, ← Array.foldl_toList, cs_put_fold]

/-- The plan's channel's state after it applied. -/
theorem cs_apply_state (cs : ChannelStore) (plan : Channels.WritePlan Unit) :
    (cs.apply plan).state plan.channel.id = some plan.state := by
  unfold ChannelStore.apply
  dsimp only
  have : ∀ y : ChannelStore, (y.setState plan.channel.id plan.state).state plan.channel.id = some plan.state := by
    intro y; simp [ChannelStore.setState, ChannelStore.state]
  split <;> exact this _

/-! ### A clause survives the channel growing -/

theorem clause_extend {c c' : ChannelState} (gc : GoodChan c) (gc' : GoodChan c') {more : List LogEntry}
    (hmore : c'.log = c.log ++ more) {P : Nat} (hP : P ≤ c.pts) {msg : Option StoredMessage} {id : Nat}
    (h : Clause msg c P id) : Clause msg c' P id := by
  have ha : AgreesStrict (vstore c id msg P) c.asServer := ⟨rfl, vstore_agrees h⟩
  have hext := agrees_extendL (lawful_asServer gc) (lawful_asServer gc') ha hP ⟨more, hmore⟩
  have hc := clause_of_agrees hext.2 id
  simp only [vstore_message, ↓reduceIte] at hc
  exact hc

/-! ### A pushed prefix -/

/-- The pushed records so far applied the channel's log entries consecutively from `P`. -/
def SeqOk (s : Server) (store : Store) (P : Nat) (r : Channels.Sequenced Unit) : Prop :=
  P ≤ r.pts ∧ r.pts ≤ s.pts ∧ AgreesAt (r.kept.foldl Store.applyUpdate store) r.pts s ∧
    ∀ u ∈ r.kept, ∃ e ∈ s.accountLog, u = e.update

theorem seqOk_add {s : Server} (L : LawfulLog s) {store : Store} {P : Nat} {r : Channels.Sequenced Unit}
    (ok : SeqOk s store P r) {e : LogEntry} (he : e ∈ s.accountLog) : SeqOk s store P (r.add e.update) := by
  obtain ⟨hle, hles, hagree, hkept⟩ := ok
  unfold Channels.Sequenced.add
  simp only [LogEntry.update]
  match hcl : classify r.pts r.afterHole ⟨e.pts, e.ptsCount⟩ with
  | .alreadyApplied => exact ⟨hle, hles, hagree, hkept⟩
  | .apply =>
    have happly := classify_apply_spec hcl
    refine ⟨by simp at happly ⊢; omega, (L.chain.bounds.2 e he).2, ?_, ?_⟩
    · rw [Array.foldl_push]
      exact agreesAt_entryL L hagree he happly
    · intro u hu
      rcases Array.mem_push.mp hu with hu | rfl
      · exact hkept u hu
      · exact ⟨e, he, rfl⟩
  | .gap => exact ⟨hle, hles, hagree, hkept⟩

theorem seqOk_fold {s : Server} (L : LawfulLog s) {store : Store} {P : Nat} {l : List (UpdateRecord Unit)}
    (hl : ∀ u ∈ l, ∃ e ∈ s.accountLog, u = e.update) :
    ∀ r, SeqOk s store P r → SeqOk s store P (l.foldl Channels.Sequenced.add r) := by
  induction l with
  | nil => intro r ok; exact ok
  | cons u rest ih =>
    intro r ok
    obtain ⟨e, he, rfl⟩ := hl u (List.mem_cons_self ..)
    exact ih (fun v hv => hl v (List.mem_cons_of_mem _ hv)) _ (seqOk_add L ok he)

/-- A pushed prefix of genuine records, on a store whose id agrees at `P`, leaves it agreeing at the pts it reached. -/
theorem push_clause {c : ChannelState} (gc : GoodChan c) {P : Nat} (hPc : P ≤ c.pts)
    {recs : Array (UpdateRecord Unit)}
    (hrecs : ∀ u ∈ recs, ∃ e ∈ c.log, u = e.update) {v : Option StoredMessage} {id : Nat} (h : Clause v c P id) :
    P ≤ (Channels.sequenceRecords P recs).pts ∧ (Channels.sequenceRecords P recs).pts ≤ c.pts ∧
      Clause ((Channels.sequenceRecords P recs).kept.toList.foldl (stepU id) v) c
        (Channels.sequenceRecords P recs).pts id ∧
      ∀ u ∈ (Channels.sequenceRecords P recs).kept, ∃ e ∈ c.log, u = e.update := by
  have hnone : recs.filter (·.span.isNone) = #[] := by
    apply Array.filter_eq_empty_iff.mpr
    intro u hu
    obtain ⟨e, _, rfl⟩ := hrecs u hu
    simp [LogEntry.update]
  have start : SeqOk c.asServer (vstore c id v P) P { pts := P, afterHole := false, kept := #[] } :=
    ⟨Nat.le_refl _, hPc, vstore_agrees h, by simp⟩
  have hl : ∀ u ∈ (recs.toList.filter (·.span.isSome)).mergeSort
      (fun a b => decide (Channels.spanEnd a ≤ Channels.spanEnd b)), ∃ e ∈ c.asServer.accountLog, u = e.update := by
    intro u hu
    have := (List.mem_mergeSort.mp hu)
    exact hrecs u (Array.mem_toList_iff.mp (List.mem_filter.mp this).1)
  have done := seqOk_fold (lawful_asServer gc) hl _ start
  unfold Channels.sequenceRecords
  rw [hnone]
  obtain ⟨hle, hles, hagree, hkept⟩ := done
  refine ⟨hle, hles, ?_, hkept⟩
  have hc := clause_of_agrees hagree id
  rw [← Array.foldl_toList, update_fold, vstore_message, if_pos rfl] at hc
  exact hc

/-! ### A write with a hole: a too-long answer, a reset, the account reset's channel write -/

theorem cs_writeHole_message (cs : ChannelStore) (ch : Nat) (top : Option Nat) (x : Nat) :
    (cs.writeHole ch top).message ch x = if top.all (· < x) then none else cs.message ch x := by
  unfold ChannelStore.writeHole ChannelStore.message
  dsimp only
  split
  · rename_i h
    rw [List.find?_eq_none.mpr]; · rfl
    intro p hp heq
    have hk := (List.mem_filter.mp hp).2
    have : p.1 = (ch, x) := by simpa using heq
    rw [this] at hk; simp [h] at hk
  · rename_i h
    rw [List.find?_filter]
    congr 2
    funext p
    by_cases hp : p.1 = (ch, x)
    · simp [hp, h]
    · simp [hp]

theorem cs_writeHole_inHole (cs : ChannelStore) (ch : Nat) (top : Option Nat) (x : Nat) :
    (cs.writeHole ch top).inHole ch x = (cs.inHole ch x || top.all (x < ·)) := by
  unfold ChannelStore.writeHole ChannelStore.inHole
  simp [List.any_append]

/-- A put-fold whose matching entries all hold `v`, one of them at least, ends at `v`. -/
theorem fold_put_pairs (puts : List (Nat × StoredMessage)) (x : Nat) (v : StoredMessage)
    (hall : ∀ p ∈ puts, p.1 = x → p.2 = v) : ∀ acc, (∃ p ∈ puts, p.1 = x) ∨ acc = some v →
      puts.foldl (fun acc p => if p.1 = x then some p.2 else acc) acc = some v := by
  induction puts with
  | nil =>
    intro acc h
    rcases h with ⟨_, hp, _⟩ | h
    · cases hp
    · exact h
  | cons p rest ih =>
    intro acc h
    simp only [List.foldl_cons]
    apply ih (fun q hq => hall q (List.mem_cons_of_mem _ hq))
    by_cases hpx : p.1 = x
    · right; simp [hpx, hall p (List.mem_cons_self ..) hpx]
    · rcases h with ⟨q, hq, hqx⟩ | h
      · rcases List.mem_cons.mp hq with rfl | hq
        · exact absurd hqx hpx
        · exact .inl ⟨q, hq, hqx⟩
      · right; simp [hpx, h]

theorem fold_put_none (puts : List (Nat × StoredMessage)) (x : Nat) (h : ∀ p ∈ puts, p.1 ≠ x) :
    ∀ acc, puts.foldl (fun acc p => if p.1 = x then some p.2 else acc) acc = acc := by
  induction puts with
  | nil => intro acc; rfl
  | cons p rest ih =>
    intro acc
    simp only [List.foldl_cons, h p (List.mem_cons_self ..), ↓reduceIte]
    exact ih (fun q hq => h q (List.mem_cons_of_mem _ hq)) acc

theorem sorted_le_last {l : List Message} (hs : l.Pairwise (fun a b => a.id < b.id)) {lm : Message}
    (hl : l.getLast? = some lm) : ∀ m ∈ l, m.id ≤ lm.id := by
  intro m hm
  have hlm : lm ∈ l := List.mem_of_getLast? hl
  obtain ⟨pre, hpre⟩ : ∃ pre, l = pre ++ [lm] := by
    have := List.getLast?_eq_some_iff.mp hl; exact this
  rw [hpre] at hs hm
  rcases List.mem_append.mp hm with hm | hm
  · exact Nat.le_of_lt ((List.pairwise_append.mp hs).2.2 m hm lm (by simp))
  · simp at hm; rw [hm]; exact Nat.le_refl _

theorem sorted_unique {l : List Message} (hs : l.Pairwise (fun a b => a.id < b.id)) {a b : Message} (ha : a ∈ l)
    (hb : b ∈ l) (hid : a.id = b.id) : a = b := by
  induction l with
  | nil => cases ha
  | cons x rest ih =>
    rw [List.pairwise_cons] at hs
    rcases List.mem_cons.mp ha with ha' | ha' <;> rcases List.mem_cons.mp hb with hb' | hb'
    · rw [ha', hb']
    · have := hs.1 b hb'; rw [ha'] at hid; omega
    · have := hs.1 a ha'; rw [hb'] at hid; omega
    · exact ih hs.2 ha' hb'

/-- Writing a hole at the channel's top, then some of the channel's own messages, its top among them: every id is in
the hole or agrees at the channel's pts. -/
theorem holeWrite_clause {c₀ : ChannelState} (gc : GoodChan c₀) (cs : ChannelStore) (ch : Nat) (top : Option Nat)
    (puts : List (Nat × StoredMessage))
    (hput : ∀ p ∈ puts, ∃ m ∈ c₀.messages, p = (m.id, StoredMessage.ofMessage m))
    (htop : ∀ t, top = some t → c₀.messages.getLast?.map (·.id) = some t ∧ ∃ p ∈ puts, p.1 = t)
    (id : Nat) (hnot : (cs.writeHole ch top).inHole ch id = false) :
    Clause (puts.foldl (fun acc p => if p.1 = id then some p.2 else acc) ((cs.writeHole ch top).message ch id)) c₀
      c₀.pts id := by
  rw [cs_writeHole_inHole] at hnot
  simp only [Bool.or_eq_false_iff] at hnot
  obtain ⟨t, rfl, hge⟩ : ∃ t, top = some t ∧ ¬ id < t := by
    cases top with
    | none => simp at hnot
    | some t => exact ⟨t, rfl, by simpa using hnot.2⟩
  obtain ⟨hlast, p0, hp0, hp0t⟩ := htop t rfl
  obtain ⟨lm, hlm, hlmt⟩ : ∃ lm, c₀.messages.getLast? = some lm ∧ lm.id = t := by
    cases h : c₀.messages.getLast? with
    | none => rw [h] at hlast; cases hlast
    | some lm => rw [h] at hlast; exact ⟨lm, rfl, by simpa using hlast⟩
  have hmax := sorted_le_last gc.sorted hlm
  have hlmem : lm ∈ c₀.messages := List.mem_of_getLast? hlm
  -- every put of id `x` holds the channel's message `x`
  have putVal : ∀ p ∈ puts, ∀ m ∈ c₀.messages, p.1 = m.id → p.2 = StoredMessage.ofMessage m := by
    intro p hp m hm hpm
    obtain ⟨m', hm', rfl⟩ := hput p hp
    rw [sorted_unique gc.sorted hm' hm hpm]
  refine ⟨fun _ => ?_, fun hsome _ => ?_⟩
  · by_cases hid : id = t
    · subst hid
      have hfind : c₀.find lm.id = some lm := by
        unfold ChannelState.find
        cases h : c₀.messages.find? (·.id == lm.id) with
        | none => exact absurd (List.find?_eq_none.mp h lm hlmem) (by simp)
        | some m =>
          have hm := List.mem_of_find?_eq_some h
          have : m.id = lm.id := by simpa using List.find?_some h
          rw [sorted_unique gc.sorted hm hlmem this]
      rw [← hlmt] at hp0t ⊢
      rw [hfind, fold_put_pairs puts _ (StoredMessage.ofMessage lm)
        (fun p hp hpx => putVal p hp lm hlmem hpx) _ (.inl ⟨p0, hp0, hp0t⟩)]
      rfl
    · have hgt : t < id := by omega
      rw [cs_writeHole_message, if_pos (by simpa using hgt)]
      rw [fold_put_none puts id (fun p hp hpx => by
        obtain ⟨m, hm, rfl⟩ := hput p hp
        have := hmax m hm; simp at hpx; omega)]
      unfold ChannelState.find
      rw [List.find?_eq_none.mpr (fun m hm => by have := hmax m hm; simp; omega)]
      rfl
  · -- the id exists in the channel: it is the top
    have hfind : (c₀.find id).isSome := hsome
    obtain ⟨m, hm⟩ := Option.isSome_iff_exists.mp hfind
    have hmem := List.mem_of_find?_eq_some hm
    have hmid : m.id = id := by simpa using List.find?_some hm
    have hle := hmax m hmem
    have hid : id = t := by omega
    subst hid
    rw [← hlmt] at hp0t
    rw [fold_put_pairs puts _ (StoredMessage.ofMessage lm) (fun p hp hpx => putVal p hp lm hlmem (by rw [hpx, hlmt]))
      _ (.inl ⟨p0, hp0, by rw [hp0t, hlmt]⟩)]
    rfl

/-! ### A channel difference -/

/-- A channel's difference gathers what the account's gathering does, with the channel's update constructors. -/
theorem channelGathered (cur : Nat → Option Message) (cid : Nat) (T : List LogEntry) :
    (Gathered.ofEntries cur .editChannelMessage (.deleteChannelMessages cid) T).newMessages =
      (T.foldl (addD cur) Gathered.empty).newMessages ∧
    (Gathered.ofEntries cur .editChannelMessage (.deleteChannelMessages cid) T).otherUpdates.map
        WireUpdate.channelRecord = (T.foldl (addD cur) Gathered.empty).otherUpdates.map WireUpdate.record := by
  unfold Gathered.ofEntries
  suffices ∀ g₁ g₂ : Gathered, g₁.created = g₂.created → g₁.newMessages = g₂.newMessages →
      g₁.otherUpdates.map WireUpdate.channelRecord = g₂.otherUpdates.map WireUpdate.record →
      (T.foldl (Gathered.add cur .editChannelMessage (.deleteChannelMessages cid)) g₁).created =
        (T.foldl (addD cur) g₂).created ∧
      (T.foldl (Gathered.add cur .editChannelMessage (.deleteChannelMessages cid)) g₁).newMessages =
        (T.foldl (addD cur) g₂).newMessages ∧
      (T.foldl (Gathered.add cur .editChannelMessage (.deleteChannelMessages cid)) g₁).otherUpdates.map
        WireUpdate.channelRecord = (T.foldl (addD cur) g₂).otherUpdates.map WireUpdate.record by
    have := this Gathered.empty Gathered.empty rfl rfl (by simp [Gathered.empty])
    exact ⟨this.2.1, this.2.2⟩
  induction T with
  | nil => intro g₁ g₂ h1 h2 h3; exact ⟨h1, h2, h3⟩
  | cons e rest ih =>
    intro g₁ g₂ h1 h2 h3
    simp only [List.foldl_cons]
    apply ih <;> unfold addD Gathered.add <;> cases hev : e.event with
      | newMessage m => all_goals (simp only [hev]; cases cur m.id <;> simp [h1, h2, h3])
      | edit m =>
        all_goals (simp only [hev, h1]; split)
        all_goals first
          | (simp [h1, h2, h3]; done)
          | (cases cur m.id <;> simp [h1, h2, h3, Array.map_push, WireUpdate.channelRecord, WireUpdate.record])
      | delete c ids =>
        all_goals (simp only [hev]; simp [h1, h2, h3, Array.map_push, WireUpdate.channelRecord, WireUpdate.record])

theorem find_extend_untouched {c c' : ChannelState} (gc : GoodChan c) (gc' : GoodChan c') {more : List LogEntry}
    (hmore : c'.log = c.log ++ more) {id : Nat} (hun : ∀ x ∈ more, x.touches id = false) : c'.find id = c.find id := by
  rw [gc'.record id, gc.record id, hmore, lastMessage_append_untouched _ _ _ hun]

theorem find_none_extend {c c' : ChannelState} (gc : GoodChan c) (gc' : GoodChan c') {more : List LogEntry}
    (hmore : c'.log = c.log ++ more) {id : Nat} (hnone : c.find id = none) (hcr : ∃ e ∈ c.log, e.creates id = true) :
    c'.find id = none := by
  obtain ⟨cr, hcOld, hccr⟩ := hcr
  have hs : c.log.Pairwise (fun a b => a.pts < b.pts) := gc.chain.pairwise
  obtain ⟨d, hd, hdt, hlast⟩ := exists_last_touch hs ⟨cr, hcOld, creates_touches hccr⟩
  obtain ⟨pre, post, split⟩ := List.append_of_mem hd
  have hch : LogChain 1 c.log c.pts := gc.chain
  have hpost : ∀ y ∈ post, y.touches id = false := fun y hy =>
    hlast y (by rw [split]; simp [hy]) ((split ▸ hch).split.2 y hy)
  have hlm := lastMessage_split pre post d id hdt hpost
  have hln : lastMessage c.log id = none := by rw [← gc.record id]; exact hnone
  rw [← split, hln] at hlm
  have hdel : d.deletes id = true := by
    unfold LogEntry.message? at hlm
    cases hev : d.event with
    | newMessage m => simp [hev] at hlm
    | edit m => simp [hev] at hlm
    | delete ch ids => simpa [LogEntry.deletes, LogEntry.touches, LogEntry.ids, hev] using hdt
  have := record_none_of_deletesL (lawful_asServer gc') (e := d) (by show d ∈ c'.log; rw [hmore]; simp [hd]) hdel
  rw [asServer_record] at this
  simpa using this

theorem putFold_isSome (rs : List (MessageRecord Unit)) (id : Nat) : ∀ a b : Option StoredMessage, a.isSome = b.isSome →
    (rs.foldl (fun acc r => if r.key.id = id then some (StoredMessage.ofRecord r) else acc) a).isSome =
      (rs.foldl (fun acc r => if r.key.id = id then some (StoredMessage.ofRecord r) else acc) b).isSome := by
  induction rs with
  | nil => intro a b h; exact h
  | cons r rest ih => intro a b h; simp only [List.foldl_cons]; apply ih; split <;> simp_all

theorem updFold_isSome (us : List (UpdateRecord Unit)) (id : Nat) : ∀ a b : Option StoredMessage, a.isSome = b.isSome →
    (us.foldl (stepU id) a).isSome = (us.foldl (stepU id) b).isSome := by
  induction us with
  | nil => intro a b h; exact h
  | cons u rest ih =>
    intro a b h; simp only [List.foldl_cons]; apply ih
    unfold stepU
    cases hk : u.kind with
    | newMessage r => simp only; split <;> simp_all
    | edit r =>
      simp only
      by_cases hp : r.key.id = id <;> cases ha : a.isSome <;> cases hb : b.isSome <;> simp_all
    | delete ids => simp only; split <;> simp_all
    | webPage => exact h
    | other => exact h

/-- A channel difference: the entries after `P` the answering record `c₀` took (`k` at most), gathered and applied to
the id's value, which agrees at `P` with the current record `c`: the id agrees at the pts the entries reached. -/
theorem difference_clause {c₀ c : ChannelState} (gc₀ : GoodChan c₀) (gc : GoodChan c) {more : List LogEntry}
    (hmore : c.log = c₀.log ++ more) {P : Nat} (hP : P ≤ c₀.pts) (k : Nat) {v : Option StoredMessage} {id : Nat}
    (h : Clause v c P id) :
    Clause (((gatheredOf c₀.asServer ((c₀.log.filter (fun x => decide (x.pts > P))).take k)).otherUpdates.map
        WireUpdate.record).toList.foldl (stepU id)
      (((gatheredOf c₀.asServer ((c₀.log.filter (fun x => decide (x.pts > P))).take k)).newMessages.map
        WireMessage.record).toList.foldl (fun acc r => if r.key.id = id then some (StoredMessage.ofRecord r) else acc) v))
      c ((((c₀.log.filter (fun x => decide (x.pts > P))).take k).getLast?.map (·.pts)).getD P) id := by
  generalize hE : c₀.log.filter (fun x => decide (x.pts > P)) = E
  generalize hT : E.take k = T
  generalize hP' : (T.getLast?.map (·.pts)).getD P = P'
  have hsorted : c₀.log.Pairwise (fun a b => a.pts < b.pts) := gc₀.chain.pairwise
  have hch₀ : LogChain 1 c₀.log c₀.pts := gc₀.chain
  have inE : ∀ e, e ∈ E ↔ e ∈ c₀.log ∧ P < e.pts := by intro e; rw [← hE]; simp [List.mem_filter]
  have hsortedE : E.Pairwise (fun a b => a.pts < b.pts) := hE ▸ hsorted.filter _
  have inT : ∀ e ∈ T, e ∈ E := fun e he => by rw [← hT] at he; exact List.mem_of_mem_take he
  have hsortedT : T.Pairwise (fun a b => a.pts < b.pts) := hT ▸ hsortedE.sublist (List.take_sublist _ _)
  have hT1 : ∀ e ∈ T, e ∈ c₀.asServer.accountLog ∧ P < e.pts ∧ e.pts ≤ P' := by
    intro e he
    obtain ⟨he0, hlt⟩ := (inE e).mp (inT e he)
    refine ⟨he0, hlt, ?_⟩
    cases hl : T.getLast? with
    | none => simp [List.getLast?_eq_none_iff.mp hl] at he
    | some y => rw [← hP', hl]; exact le_last hsortedT he hl
  have hT2 : ∀ e ∈ c₀.asServer.accountLog, P < e.pts → e.pts ≤ P' → e ∈ T := by
    intro e he hlt hle
    cases hl : T.getLast? with
    | none => rw [← hP', hl] at hle; simp at hle; omega
    | some y =>
      rw [← hP', hl] at hle
      rw [← hT]
      exact mem_take_of_le_last hsortedE ((inE e).mpr ⟨he, hlt⟩) (by rw [hT]; exact hl) hle
  have hP'le : P' ≤ c₀.pts := by
    cases hl : T.getLast? with
    | none => rw [← hP', hl]; exact hP
    | some y =>
      rw [← hP', hl]
      exact (hch₀.bounds.2 y ((inE y).mp (inT y (List.mem_of_getLast? hl))).1).2
  have above := more_aboveL (lawful_asServer gc₀) (lawful_asServer gc) hmore
  -- the final value of the id, from a value that agrees at `P` with `c₀`
  have run : ∀ w, Clause w c₀ P id → Clause (((gatheredOf c₀.asServer T).otherUpdates.map WireUpdate.record).toList.foldl
      (stepU id) (((gatheredOf c₀.asServer T).newMessages.map WireMessage.record).toList.foldl
        (fun acc r => if r.key.id = id then some (StoredMessage.ofRecord r) else acc) w)) c₀ P' id := by
    intro w hw
    have ha := gathered_agreesAtL (lawful_asServer gc₀) (vstore_agrees hw) hT1 hT2
    have hc := clause_of_agrees ha id
    rw [← Array.foldl_toList, update_fold, ← Array.foldl_toList, put_fold, vstore_message, if_pos rfl] at hc
    exact hc
  by_cases hun : ∀ x ∈ more, x.touches id = false
  · have hfind := find_extend_untouched gc₀ gc hmore hun
    have h0 : Clause v c₀ P id := by
      refine ⟨fun hun0 => ?_, fun hs hcr => ?_⟩
      · rw [← hfind]
        apply h.1
        intro e he hlt
        rw [hmore] at he
        rcases List.mem_append.mp he with he | he
        · exact hun0 e he hlt
        · exact hun e he
      · obtain ⟨e, he, hle, hcr⟩ := hcr
        exact h.2 (by rw [hfind]; exact hs) ⟨e, by rw [hmore]; simp [he], hle, hcr⟩
    exact clause_extend gc₀ gc hmore hP'le (run v h0)
  · obtain ⟨x, hx, hxt⟩ : ∃ x ∈ more, x.touches id = true := by
      apply Classical.byContradiction; intro hn; apply hun; intro x hx
      cases h' : x.touches id
      · rfl
      · exact absurd ⟨x, hx, h'⟩ hn
    refine ⟨fun hun' => ?_, fun hs hcr => ?_⟩
    · exfalso
      have hab : c₀.pts < x.pts := above x hx
      have := hun' x (by rw [hmore]; simp [hx]) (by omega)
      rw [hxt] at this; cases this
    · obtain ⟨e, he, hle, hcr⟩ := hcr
      have he0 : e ∈ c₀.log := by
        rw [hmore] at he
        rcases List.mem_append.mp he with he | he
        · exact he
        · have hab : c₀.pts < e.pts := above e he; omega
      have hs0 : (c₀.find id).isSome := by
        cases hf : c₀.find id with
        | some _ => rfl
        | none => rw [find_none_extend gc₀ gc hmore hf ⟨e, he0, hcr⟩] at hs; cases hs
      by_cases hcP : e.pts ≤ P
      · have hv : v.isSome := h.2 hs ⟨e, he, hcP, hcr⟩
        have hw0 : Clause ((c₀.find id).map StoredMessage.ofMessage) c₀ P id :=
          ⟨fun _ => rfl, fun _ _ => by simpa using hs0⟩
        have hw := (run _ hw0).2 hs0 ⟨e, he0, hle, hcr⟩
        have hvw : v.isSome = ((c₀.find id).map StoredMessage.ofMessage).isSome := by simp [hv, hs0]
        rw [updFold_isSome _ id _ _ (putFold_isSome _ id v _ hvw)]
        exact hw
      · have hv0 : Clause v c₀ P id := by
          refine ⟨fun hun0 => ?_, fun _ ⟨e', he', hle', hcr'⟩ => ?_⟩
          · have := hun0 e he0 (by omega); rw [creates_touches hcr] at this; cases this
          · have := creation_unique (s := c₀.asLog) gc₀.toGoodLog he' he0 hcr' hcr; omega
        exact (run v hv0).2 hs0 ⟨e, he0, hle, hcr⟩

end Proofs

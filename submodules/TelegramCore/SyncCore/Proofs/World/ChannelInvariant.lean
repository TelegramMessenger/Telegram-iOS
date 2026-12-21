import Proofs.World.ChannelCommit
import Proofs.World.Invariant
import Proofs.Channels.Plans

/-! The world's channel invariant (M3): every channel of the server agrees with the store's channel part outside its
holes, at the store's pts for it; what is on its way to a commit says where it came from. Part 1: what a channel answer
says of the channel's record when the server answered (`AnswerFrom`), and that the model's channel answers say it. -/

namespace Proofs

open Model SyncCore

/-- `c₀` is an earlier record of the channel `c` is now: lawful, the same id, its log a prefix. -/
def Earlier (c₀ c : ChannelState) : Prop := GoodChan c₀ ∧ c₀.id = c.id ∧ ∃ more, c.log = c₀.log ++ more

/-- A hole answer from `c₀`: its pts, its top (the channel's newest id; none for no top, when the channel holds nothing
but an id 0) and messages of the channel's own, the top's among them. -/
def HoleFrom (c₀ : ChannelState) (pts : Nat) (top : Option Nat) (msgs : Array (MessageRecord Unit)) : Prop :=
  pts = c₀.pts ∧ (∀ r ∈ msgs, ∃ m ∈ c₀.messages, r = m.wire.record) ∧
  (∀ t, top = some t → c₀.messages.getLast?.map (·.id) = some t ∧ ∃ r ∈ msgs, r.key.id = t) ∧
  (top = none → ∀ m, c₀.messages.getLast? = some m → m.id = 0)

/-- The entries a channel difference from `P` took. -/
def takenFrom (c₀ : ChannelState) (P k : Nat) : List LogEntry := (c₀.log.filter (fun x => decide (x.pts > P))).take k

/-- A channel difference from `P` answered by `c₀`: the entries it took, gathered, and the pts they reach; or, from at
or past `c₀`'s pts, nothing (no message, no update) at `c₀`'s pts. -/
def DiffFrom (c₀ : ChannelState) (P k pts : Nat) (msgs : Array (MessageRecord Unit)) (upd : Array (UpdateRecord Unit)) :
    Prop :=
  (P < c₀.pts ∧ pts = ((takenFrom c₀ P k).getLast?.map (·.pts)).getD P ∧
    msgs = (gatheredOf c₀.asServer (takenFrom c₀ P k)).newMessages.map WireMessage.record ∧
    upd = (gatheredOf c₀.asServer (takenFrom c₀ P k)).otherUpdates.map WireUpdate.record) ∨
  (c₀.pts ≤ P ∧ pts = c₀.pts ∧ msgs = #[] ∧ upd = #[])

/-- What a channel answer to `req` says, from the channel's record `c₀` when the server answered. -/
def AnswerFrom (c₀ : ChannelState) (req : Channels.Request) (a : Channels.Answer Unit) : Prop :=
  (∀ pts final timeout msgs upd content, a = .difference pts final timeout msgs upd content →
     ∃ P lim, req = .difference ⟨c₀.id⟩ P lim ∧ DiffFrom c₀ P (max 1 lim) pts msgs upd) ∧
  (∀ pts top timeout msgs content, a = .tooLong (some pts) top timeout msgs content → HoleFrom c₀ pts top msgs) ∧
  (∀ pts top msgs content, a = .dialog (some pts) top msgs content → HoleFrom c₀ pts top msgs)

theorem answerFrom_vacuous {c₀ : ChannelState} {req : Channels.Request} {a : Channels.Answer Unit}
    (h1 : ∀ pts final timeout msgs upd content, a ≠ .difference pts final timeout msgs upd content)
    (h2 : ∀ pts top timeout msgs content, a ≠ .tooLong (some pts) top timeout msgs content)
    (h3 : ∀ pts top msgs content, a ≠ .dialog (some pts) top msgs content) : AnswerFrom c₀ req a :=
  ⟨fun _ _ _ _ _ _ h => absurd h (h1 _ _ _ _ _ _), fun _ _ _ _ _ h => absurd h (h2 _ _ _ _ _),
    fun _ _ _ _ h => absurd h (h3 _ _ _ _)⟩

/-! ### The model's channel answers -/

theorem channelPts?_of {s : Server} {c : ChannelState} (h : s.channel? c.id = some c) : s.channelPts? c.id = some c.pts := by
  simp [Server.channelPts?, h]

theorem messagesOf_channel {s : Server} {c : ChannelState} (h : s.channel? c.id = some c) :
    s.messagesOf (.channel c.id) = c.messages := by
  simp [Server.messagesOf, Server.chat?, h, ChannelState.chat]

theorem message?_channel_fun {s : Server} {c : ChannelState} (h : s.channel? c.id = some c) :
    s.message? (.channel c.id) = c.find := by
  funext id; exact message?_channel h

theorem asServer_message_fun (c : ChannelState) : c.asServer.accountMessage? = c.find := by
  funext id; exact asServer_message c id

/-- The newest messages a too-long answer carries hold the channel's top. -/
theorem newest_has_top (l : List Message) (k : Nat) (hk : 0 < k) {m : Message} (hm : l.getLast? = some m) :
    m ∈ (l.drop (l.length - k)).reverse := by
  obtain ⟨pre, rfl⟩ := List.getLast?_eq_some_iff.mp hm
  rw [List.mem_reverse]
  have : (pre ++ [m]).length - k ≤ pre.length := by simp; omega
  rw [List.drop_append_of_le_length this]
  simp

theorem answerFrom_channelDifference {s : Server} {c : ChannelState} (hch : s.channel? c.id = some c) (limits : Limits)
    (hlim : 0 < limits.channelTooLongMessages) (P lim : Nat) :
    AnswerFrom c (.difference ⟨c.id⟩ P lim)
      (((s.channelDifference limits c.id P lim).answer.toChannelAnswer c.id).getD (.unavailable)) := by
  have hpts := channelPts?_of hch
  have hmsgs := messagesOf_channel hch
  unfold Server.channelDifference
  simp only [hpts, Option.getD_some]
  split
  · rename_i hge
    simp only [WireAnswer.toChannelAnswer, Option.getD_some]
    refine ⟨?_, ?_, ?_⟩
    · intro pts final timeout msgs upd content h
      simp only [Channels.Answer.difference.injEq] at h
      obtain ⟨rfl, -, -, rfl, rfl, -⟩ := h
      exact ⟨P, lim, rfl, .inr ⟨hge, rfl, rfl, rfl⟩⟩
    · intro _ _ _ _ _ h; cases h
    · intro _ _ _ _ h; cases h
  · rename_i hlt
    split
    · dsimp only
      simp only [WireAnswer.toChannelAnswer, Option.getD_some]
      refine ⟨?_, ?_, ?_⟩
      · intro _ _ _ _ _ _ h; cases h
      rotate_left
      · intro _ _ _ _ h; cases h
      intro pts top timeout msgs content h
      simp only [Channels.Answer.tooLong.injEq] at h
      obtain ⟨hp, htop, -, rfl, -⟩ := h
      rw [hmsgs] at htop ⊢
      refine ⟨?_, ?_, ?_, ?_⟩
      · simp only [Server.dialog, hpts] at hp; simpa using hp.symm
      · intro r hr
        simp only [Array.mem_map, List.mem_toArray, List.mem_map] at hr
        obtain ⟨w, ⟨m, hm, rfl⟩, rfl⟩ := hr
        exact ⟨m, List.mem_of_mem_drop (List.mem_reverse.mp hm), rfl⟩
      · intro t ht
        simp only [Server.dialog] at htop
        rw [← htop] at ht
        cases hl : c.messages.getLast? with
        | none => simp [hl] at ht
        | some m =>
          simp only [hl, Option.map_some, Option.getD_some] at ht
          split at ht
          · cases ht
          · cases ht
            refine ⟨by simp, m.wire.record, ?_, rfl⟩
            simp only [Array.mem_map, List.mem_toArray, List.mem_map]
            exact ⟨m.wire, ⟨m, newest_has_top _ _ hlim hl, rfl⟩, rfl⟩
      · intro ht m hl
        simp only [Server.dialog] at htop
        rw [← htop] at ht
        simp only [hl, Option.map_some, Option.getD_some] at ht
        split at ht
        · rename_i h0; simpa using h0
        · cases ht
    · dsimp only
      simp only [WireAnswer.toChannelAnswer, Option.getD_some]
      refine ⟨?_, ?_, ?_⟩
      rotate_left
      · intro _ _ _ _ _ h; cases h
      · intro _ _ _ _ h; cases h
      intro pts final timeout msgs upd content h
      simp only [Channels.Answer.difference.injEq] at h
      obtain ⟨rfl, -, -, rfl, rfl, -⟩ := h
      refine ⟨P, lim, rfl, .inl ⟨by omega, ?_, ?_, ?_⟩⟩
      · simp [takenFrom, hch]
      · rw [message?_channel_fun hch, (channelGathered _ _ _).1]
        simp [gatheredOf, takenFrom, hch, asServer_message_fun]
      · rw [message?_channel_fun hch, (channelGathered _ _ _).2]
        simp [gatheredOf, takenFrom, hch, asServer_message_fun]

theorem holeFrom_empty {c : ChannelState} (hl : c.messages.getLast? = none) : HoleFrom c c.pts none #[] := by
  refine ⟨rfl, fun _ h => by simp at h, ?_, ?_⟩
  · intro _ h; cases h
  · intro _ m hm; rw [hl] at hm; cases hm

/-- A channel answer of the world (`chAnswerOf`) says what `AnswerFrom` says of the channel's record when it answered. -/
theorem answerFrom_chAnswerOf {w : World} (hg : GoodChannels w.server) (hlim : 0 < w.limits.channelTooLongMessages)
    {req : Channels.Request} {s' : Server} {a : Channels.Answer Unit} (h : w.chAnswerOf req = some (s', a))
    {c : ChannelState} (hc : c ∈ w.server.channels) (hid : c.id = req.channel.id) : AnswerFrom c req a := by
  have hch := channel?_of_mem hg hc
  unfold World.chAnswerOf at h
  dsimp only at h
  split at h
  · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨-, rfl⟩ := h
    exact answerFrom_vacuous (fun _ _ _ _ _ _ h => by cases h) (fun _ _ _ _ _ h => by cases h)
      (fun _ _ _ _ h => by cases h)
  · cases req with
    | difference cid P lim =>
      obtain ⟨cid⟩ := cid
      simp only [Channels.Request.channel] at hid
      subst hid
      have hA := answerFrom_channelDifference hch w.limits hlim P lim
      simp only [Channels.Request.wire, Channels.Request.channel, Server.answer, answered, Option.bind_some] at h
      cases hta : (w.server.channelDifference w.limits c.id P lim).answer.toChannelAnswer c.id with
      | some ans =>
        rw [hta] at h hA
        simp only [Option.some.injEq, Prod.mk.injEq] at h
        obtain ⟨-, rfl⟩ := h
        exact hA
      | none => rw [hta] at h; simp at h
    | dialog cid =>
      obtain ⟨cid⟩ := cid
      simp only [Channels.Request.channel] at hid
      subst hid
      have hmsgs := messagesOf_channel hch
      simp only [Channels.Request.wire, Channels.Request.channel, Server.answer] at h
      cases hl : c.messages.getLast? with
      | some m =>
        have htop : w.server.top? (.channel c.id) = some { id := m.id, date := m.date, message := .message m.wire } := by
          simp [Server.top?, hmsgs, hl]
        simp [Server.dialogsOf, Dialogs.add, htop, Server.dialog, channelPts?_of hch, WireAnswer.toChannelAnswer,
          TopMessage.record?] at h
        obtain ⟨-, rfl⟩ := h
        refine ⟨?_, ?_, ?_⟩
        · intro _ _ _ _ _ _ h; cases h
        · intro _ _ _ _ _ h; cases h
        intro pts top msgs content h
        simp only [Channels.Answer.dialog.injEq] at h
        obtain ⟨hp, ht, hm, -⟩ := h
        simp only [Option.some.injEq] at hp
        subst hp ht hm
        refine ⟨rfl, ?_, ?_, fun h => by cases h⟩
        · intro r hr
          simp at hr
          exact ⟨m, List.mem_of_getLast? hl, hr.1⟩
        · intro t ht
          simp only [Option.some.injEq] at ht
          subst ht
          exact ⟨by simp [hl], m.wire.record, by simp [WireMessage.record, Message.wire], rfl⟩
      | none =>
        have htop : w.server.top? (.channel c.id) = none := by
          simp [Server.top?, hmsgs, hl, Server.clearedTop, Server.chat?, hch, ChannelState.chat]
        simp [Server.dialogsOf, Dialogs.add, htop, WireAnswer.toChannelAnswer, channelPts?_of hch] at h
        obtain ⟨-, rfl⟩ := h
        refine ⟨?_, ?_, ?_⟩
        · intro _ _ _ _ _ _ h; cases h
        · intro _ _ _ _ _ h; cases h
        intro pts top msgs content h
        simp only [Channels.Answer.dialog.injEq] at h
        obtain ⟨hp, ht, hm, -⟩ := h
        simp only [Option.some.injEq] at hp
        subst hp ht hm
        exact holeFrom_empty hl

/-! ### The invariant's clauses -/

/-- Every channel of the server has no state in the store and no message there (a first launch's channel its page left
out, M8a), or a state at or below its pts, every id agreeing there outside the store's holes. -/
def StoreOk (s : Server) (cs : ChannelStore) : Prop :=
  ∀ c ∈ s.channels, (cs.state c.id = none ∧ ∀ id, cs.message c.id id = none) ∨
    ∃ st, cs.state c.id = some st ∧ st.pts ≤ c.pts ∧
      ∀ id, cs.inHole c.id id = true ∨ Clause (cs.message c.id id) c st.pts id

/-- What a channel plan writes, for the channel's record `c` now: a pushed prefix of its log entries; a difference an
earlier record answered from the plan's guard's pts (1 without one: `pollChannel` of a channel without a state, M8a),
moving it forward; or a hole write from an earlier record. -/
def PlanFor (c : ChannelState) (p : Channels.WritePlan Unit) : Prop :=
  (p.hole = none ∧ p.messages = #[] ∧ ∃ g recs, p.guard = some g ∧ (∀ u ∈ recs, ∃ e ∈ c.log, u = e.update) ∧
     p.updates = (Channels.sequenceRecords g.pts recs).kept ∧ p.state.pts = (Channels.sequenceRecords g.pts recs).pts) ∨
  (p.hole = none ∧ ∃ c₀ k, Earlier c₀ c ∧ (p.guard.map (·.pts)).getD 0 < p.state.pts ∧
     DiffFrom c₀ ((p.guard.map (·.pts)).getD 1) k p.state.pts p.messages p.updates) ∨
  (p.updates = #[] ∧ ∃ c₀ top, Earlier c₀ c ∧ p.hole = some top ∧ HoleFrom c₀ p.state.pts top p.messages)

/-- A plan on its way: one of the forms above for the server's record of its channel. -/
def ChPlanOk (s : Server) (p : Channels.WritePlan Unit) : Prop :=
  ∀ c ∈ s.channels, c.id = p.channel.id → PlanFor c p

def ChAnswerOk (s : Server) (req : Channels.Request) (a : Channels.Answer Unit) : Prop :=
  ∀ c ∈ s.channels, c.id = req.channel.id → ∃ c₀, Earlier c₀ c ∧ AnswerFrom c₀ req a

/-- An account reset's channel dialog: the channel's pts, top and top message of an earlier record. -/
def DialogOk (s : Server) (d : Nat × Nat × ResetTop) : Prop :=
  ∀ c ∈ s.channels, c.id = d.1 → ∃ c₀, Earlier c₀ c ∧ d.2.1 = c₀.pts ∧
    d.2.2.top = c₀.messages.getLast?.map (·.id) ∧ d.2.2.message = c₀.messages.getLast?.map StoredMessage.ofMessage

/-- A record a channel was pushed: one of its log's entries. -/
def Pushed (s : Server) (id : ChannelId) (u : UpdateRecord Unit) : Prop :=
  ∃ c ∈ s.channels, c.id = id.id ∧ ∃ e ∈ c.log, u = e.update

/-! ### The channel store's frame -/

theorem cs_apply_other_message (cs : ChannelStore) (p : Channels.WritePlan Unit) {c x : Nat} (hc : c ≠ p.channel.id) :
    (cs.apply p).message c x = cs.message c x := by
  unfold ChannelStore.apply
  dsimp only
  have hput : ∀ (rs : List (MessageRecord Unit)) (y : ChannelStore),
      (rs.foldl (fun cs r => cs.put p.channel.id r) y).message c x = y.message c x := by
    intro rs; induction rs with
    | nil => intro y; rfl
    | cons r rest ih => intro y; simp only [List.foldl_cons]; rw [ih, cs_message_put]; simp [Ne.symm hc]
  have hupd : ∀ (us : List (UpdateRecord Unit)) (y : ChannelStore),
      (us.foldl (fun cs u => cs.applyUpdate p.channel.id u) y).message c x = y.message c x := by
    intro us; induction us with
    | nil => intro y; rfl
    | cons u rest ih => intro y; simp only [List.foldl_cons]; rw [ih, cs_applyUpdate_message]; simp [Ne.symm hc]
  have hhole : ∀ (top : Option Nat), (cs.writeHole p.channel.id top).message c x = cs.message c x := by
    intro top
    unfold ChannelStore.writeHole ChannelStore.message
    dsimp only
    rw [List.find?_filter]
    congr 2
    funext q
    by_cases hq : q.1 = (c, x)
    · have h1 : q.1.1 = c := by rw [hq]
      simp [hq]; exact Or.inl hc
    · simp [hq]
  split <;>
  · show (p.updates.foldl (fun (cs : ChannelStore) u => cs.applyUpdate p.channel.id u)
        (p.messages.foldl (fun (cs : ChannelStore) r => cs.put p.channel.id r) _)).message c x = _
    rw [← Array.foldl_toList, hupd, ← Array.foldl_toList, hput]
    split
    · exact hhole _
    · rfl

theorem cs_apply_other_state (cs : ChannelStore) (p : Channels.WritePlan Unit) {c : Nat} (hc : c ≠ p.channel.id) :
    (cs.apply p).state c = cs.state c := by
  have hset : ∀ y : ChannelStore, (y.setState p.channel.id p.state).state c = y.state c := by
    intro y
    unfold ChannelStore.setState ChannelStore.state
    simp only [List.lookup_cons]
    have : (c == p.channel.id) = false := by simpa using hc
    simp only [this, Bool.false_eq_true, ↓reduceIte]
    induction y.states with
    | nil => rfl
    | cons q rest ih =>
      obtain ⟨k, v⟩ := q
      simp only [List.filter_cons]
      by_cases hk : k = p.channel.id
      · subst hk; simp [List.lookup_cons, this, ih]
      · have hk' : (k != p.channel.id) = true := by simpa using hk
        simp only [hk', ↓reduceIte, List.lookup_cons]
        split <;> simp_all
  unfold ChannelStore.apply
  dsimp only
  split <;>
  · show (ChannelStore.setState _ p.channel.id p.state).state c = _
    rw [hset]
    show (p.updates.foldl (fun (cs : ChannelStore) u => cs.applyUpdate p.channel.id u)
      (p.messages.foldl (fun (cs : ChannelStore) r => cs.put p.channel.id r) _)).state c = _
    have hput : ∀ (rs : List (MessageRecord Unit)) (y : ChannelStore),
        (rs.foldl (fun (cs : ChannelStore) r => cs.put p.channel.id r) y).state c = y.state c := by
      intro rs; induction rs with
      | nil => intro y; rfl
      | cons r rest ih => intro y; simp only [List.foldl_cons]; rw [ih]; rfl
    have hupd : ∀ (us : List (UpdateRecord Unit)) (y : ChannelStore),
        (us.foldl (fun (cs : ChannelStore) u => cs.applyUpdate p.channel.id u) y).state c = y.state c := by
      intro us; induction us with
      | nil => intro y; rfl
      | cons u rest ih =>
        intro y; simp only [List.foldl_cons]; rw [ih]
        unfold ChannelStore.applyUpdate
        split
        · rfl
        · unfold ChannelStore.edit; split <;> rfl
        · rw [← Array.foldl_toList]
          generalize (‹Array Nat›).toList = l
          induction l generalizing y with
          | nil => rfl
          | cons i rest ih' => simp only [List.foldl_cons]; rw [ih']; rfl
        · rfl
        · rfl
    rw [← Array.foldl_toList, hupd, ← Array.foldl_toList, hput]
    split <;> rfl

theorem cs_holes_puts_updates (cs : ChannelStore) (p : Channels.WritePlan Unit) :
    (p.updates.foldl (fun (cs : ChannelStore) u => cs.applyUpdate p.channel.id u)
      (p.messages.foldl (fun (cs : ChannelStore) r => cs.put p.channel.id r) cs)).holes = cs.holes := by
  have hput : ∀ (rs : List (MessageRecord Unit)) (y : ChannelStore),
      (rs.foldl (fun (cs : ChannelStore) r => cs.put p.channel.id r) y).holes = y.holes := by
    intro rs; induction rs with
    | nil => intro y; rfl
    | cons r rest ih => intro y; simp only [List.foldl_cons]; rw [ih]; rfl
  have hupd : ∀ (us : List (UpdateRecord Unit)) (y : ChannelStore),
      (us.foldl (fun (cs : ChannelStore) u => cs.applyUpdate p.channel.id u) y).holes = y.holes := by
    intro us; induction us with
    | nil => intro y; rfl
    | cons u rest ih =>
      intro y; simp only [List.foldl_cons]; rw [ih]
      unfold ChannelStore.applyUpdate
      split
      · rfl
      · unfold ChannelStore.edit; split <;> rfl
      · rw [← Array.foldl_toList]
        generalize (‹Array Nat›).toList = l
        induction l generalizing y with
        | nil => rfl
        | cons i rest ih' => simp only [List.foldl_cons]; rw [ih']; rfl
      · rfl
      · rfl
  rw [← Array.foldl_toList, hupd, ← Array.foldl_toList, hput]

theorem cs_apply_inHole_none (cs : ChannelStore) (p : Channels.WritePlan Unit) (hh : p.hole = none) (c x : Nat) :
    (cs.apply p).inHole c x = cs.inHole c x := by
  unfold ChannelStore.apply ChannelStore.inHole
  rw [hh]
  dsimp only
  split <;>
  · show (p.updates.foldl (fun (cs : ChannelStore) u => cs.applyUpdate p.channel.id u)
        (p.messages.foldl (fun (cs : ChannelStore) r => cs.put p.channel.id r) cs)).holes.any _ = _
    rw [cs_holes_puts_updates]

theorem cs_apply_inHole_some (cs : ChannelStore) (p : Channels.WritePlan Unit) {top : Option Nat}
    (hh : p.hole = some top) (c x : Nat) : (cs.apply p).inHole c x = (cs.writeHole p.channel.id top).inHole c x := by
  unfold ChannelStore.apply ChannelStore.inHole
  rw [hh]
  dsimp only
  split <;>
  · show (p.updates.foldl (fun (cs : ChannelStore) u => cs.applyUpdate p.channel.id u)
        (p.messages.foldl (fun (cs : ChannelStore) r => cs.put p.channel.id r) _)).holes.any _ = _
    rw [cs_holes_puts_updates]

theorem cs_writeHole_other_inHole (cs : ChannelStore) {ch c : Nat} (hc : c ≠ ch) (top : Option Nat) (x : Nat) :
    (cs.writeHole ch top).inHole c x = cs.inHole c x := by
  unfold ChannelStore.writeHole ChannelStore.inHole
  have : (ch == c) = false := by simpa using Ne.symm hc
  simp [List.any_append, this]

theorem Earlier.pts_le {c₀ c : ChannelState} (he : Earlier c₀ c) (gc : GoodChan c) : c₀.pts ≤ c.pts := by
  obtain ⟨gc₀, _, more, hmore⟩ := he
  have h : LogChain 1 c.log c.pts := gc.chain
  have h₀ : LogChain 1 c₀.log c₀.pts := gc₀.chain
  rw [hmore] at h
  obtain ⟨q1, h1, h2⟩ := h.split_append
  rw [h1.end_unique h₀] at h2
  exact h2.bounds.1

theorem cs_apply_message_hole (cs : ChannelStore) (p : Channels.WritePlan Unit) {top : Option Nat}
    (hh : p.hole = some top) (hu : p.updates = #[]) (x : Nat) :
    (cs.apply p).message p.channel.id x =
      (p.messages.toList.map fun r => (r.key.id, StoredMessage.ofRecord r)).foldl
        (fun acc q => if q.1 = x then some q.2 else acc) ((cs.writeHole p.channel.id top).message p.channel.id x) := by
  unfold ChannelStore.apply
  rw [hh, hu]
  dsimp only
  rw [List.foldl_map]
  split <;>
  · show ((#[] : Array (UpdateRecord Unit)).foldl (fun (cs : ChannelStore) u => cs.applyUpdate p.channel.id u)
        (p.messages.foldl (fun (cs : ChannelStore) r => cs.put p.channel.id r) _)).message p.channel.id x = _
    rw [Array.foldl_empty, ← Array.foldl_toList, cs_put_fold]

theorem clause_record (c : ChannelState) (P id : Nat) : Clause ((c.find id).map StoredMessage.ofMessage) c P id :=
  ⟨fun _ => rfl, fun hs _ => by simpa using hs⟩

/-- The pts a difference's entries reach is at most the answering record's. -/
theorem diffFrom_pts_le {c₀ : ChannelState} (gc₀ : GoodChan c₀) {P k : Nat} (hP : P < c₀.pts) :
    (((takenFrom c₀ P k).getLast?.map (·.pts)).getD P) ≤ c₀.pts := by
  cases hl : (takenFrom c₀ P k).getLast? with
  | none => simp; omega
  | some y =>
    have hy : y ∈ c₀.log := by
      have := List.mem_of_getLast? hl
      unfold takenFrom at this
      exact (List.mem_filter.mp (List.mem_of_mem_take this)).1
    have h₀ : LogChain 1 c₀.log c₀.pts := gc₀.chain
    simpa using (h₀.bounds.2 y hy).2

/-- A channel the store has no state for holds nothing, which is what a store at pts 1 (or below) holds: the model's
channel logs start above 1 (M8a). -/
theorem clause_none {c : ChannelState} (gc : GoodChan c) {P : Nat} (hP : P ≤ 1) (id : Nat) : Clause none c P id := by
  have hb := (gc.chain : LogChain 1 c.log c.pts).bounds.2
  refine ⟨fun hnt => ?_, fun _ ⟨e, he, hle, _⟩ => ?_⟩
  · have hf : c.find id = none := by
      rw [gc.record id]
      have h := lastMessage_append_untouched [] c.log id (fun x hx => hnt x hx (by have := (hb x hx).1; omega))
      rw [List.nil_append] at h
      exact h.trans rfl
    rw [hf]; rfl
  · have := (hb e he).1; omega

/-- Every channel of the server agrees outside the store's holes at its stored pts, 1 without a state. -/
theorem storeOk_clause {s : Server} (hg : GoodChannels s) {cs : ChannelStore} (hs : StoreOk s cs) {c : ChannelState}
    (hc : c ∈ s.channels) (id : Nat) :
    cs.inHole c.id id = true ∨ Clause (cs.message c.id id) c (((cs.state c.id).map (·.pts)).getD 1) id := by
  rcases hs c hc with ⟨hn, hm⟩ | ⟨st, hst, _, hagree⟩
  · right; rw [hn, hm id]; exact clause_none (hg.each c hc) (Nat.le_refl 1) id
  · rw [hst]; exact hagree id

theorem storeOk_le {s : Server} (hg : GoodChannels s) {cs : ChannelStore} (hs : StoreOk s cs) {c : ChannelState}
    (hc : c ∈ s.channels) : ((cs.state c.id).map (·.pts)).getD 1 ≤ c.pts := by
  rcases hs c hc with ⟨hn, _⟩ | ⟨st, hst, hle, _⟩
  · rw [hn]; exact ((hg.each c hc).chain : LogChain 1 c.log c.pts).bounds.1
  · rw [hst]; exact hle

/-- A commit of a plan whose provenance `ChPlanOk` states keeps every channel of the server agreeing; the plan's channel
agrees at its stored pts, 1 without a state (M8a: the machine polls such a channel from 1, unguarded). -/
theorem commit_storeOk {s : Server} (hg : GoodChannels s) {cs : ChannelStore} (hs : StoreOk s cs)
    {p : Channels.WritePlan Unit} (hp : ChPlanOk s p) : StoreOk s (cs.commit p).1 := by
  unfold ChannelStore.commit
  split
  · rename_i hguard
    have hguard : cs.state p.channel.id = p.guard := by simpa using hguard
    intro c hc
    have gc := hg.each c hc
    by_cases hcid : c.id = p.channel.id
    · have hagree := storeOk_clause hg hs hc
      have hle := storeOk_le hg hs hc
      rw [hcid, hguard] at hagree hle
      refine .inr ⟨p.state, by rw [hcid]; exact cs_apply_state cs p, ?_⟩
      rcases hp c hc hcid with ⟨hh, hm, g, recs, hgd, hrecs, hu, hpts⟩ | ⟨hh, c₀, k, hE, hlt, hdiff⟩ |
          ⟨hu, c₀, top, hE, hh, hhole⟩
      · -- a pushed prefix
        rw [hgd] at hagree hle
        change g.pts ≤ c.pts at hle
        refine ⟨by rw [hpts]; exact (push_clause gc hle hrecs (clause_record c g.pts 0)).2.1, fun id => ?_⟩
        rw [hcid, cs_apply_inHole_none cs p hh]
        rcases hagree id with hin | hcl
        · exact .inl hin
        · right
          change Clause (cs.message p.channel.id id) c g.pts id at hcl
          rw [cs_apply_message cs p hh, hm, hu, hpts]
          exact (push_clause gc hle hrecs hcl).2.2.1
      · -- a difference, from the stored pts (1 without a state)
        obtain ⟨gc₀, hid0, more, hmore⟩ := hE
        rcases hdiff with ⟨hlt0, hpts', hmsgs, hupd⟩ | ⟨hle0, hpts0, hm0, hu0⟩
        · refine ⟨by rw [hpts']; exact Nat.le_trans (diffFrom_pts_le gc₀ hlt0) (Earlier.pts_le ⟨gc₀, hid0, more, hmore⟩ gc),
            fun id => ?_⟩
          rw [hcid, cs_apply_inHole_none cs p hh]
          rcases hagree id with hin | hcl
          · exact .inl hin
          · right
            rw [cs_apply_message cs p hh, hmsgs, hupd, hpts']
            exact difference_clause gc₀ gc hmore (Nat.le_of_lt hlt0) k hcl
        · -- nothing new: only a channel without a state gets here, at pts 1
          have h1 : 1 ≤ c₀.pts := (gc₀.chain : LogChain 1 c₀.log c₀.pts).bounds.1
          have hP : (p.guard.map (·.pts)).getD 1 = p.state.pts := by
            cases hgd : p.guard with
            | none =>
              rw [hgd] at hle0
              change c₀.pts ≤ 1 at hle0
              show 1 = p.state.pts
              omega
            | some g =>
              rw [hgd] at hlt hle0
              change g.pts < p.state.pts at hlt
              change c₀.pts ≤ g.pts at hle0
              omega
          refine ⟨by rw [hpts0]; exact Earlier.pts_le ⟨gc₀, hid0, more, hmore⟩ gc, fun id => ?_⟩
          rw [hcid, cs_apply_inHole_none cs p hh]
          rcases hagree id with hin | hcl
          · exact .inl hin
          · right
            rw [cs_apply_message cs p hh, hm0, hu0, ← hP]
            exact hcl
      · -- a hole write
        obtain ⟨gc₀, hid0, more, hmore⟩ := hE
        obtain ⟨hpts, hmsgs, htop, _⟩ := hhole
        refine ⟨by rw [hpts]; exact Earlier.pts_le ⟨gc₀, hid0, more, hmore⟩ gc, fun id => ?_⟩
        rw [hcid, cs_apply_inHole_some cs p hh]
        cases hin : (cs.writeHole p.channel.id top).inHole p.channel.id id
        · right
          rw [cs_apply_message_hole cs p hh hu, hpts]
          refine clause_extend gc₀ gc hmore (Nat.le_refl _) (holeWrite_clause gc₀ cs p.channel.id top _ ?_ ?_ id hin)
          · intro q hq
            simp only [List.mem_map, Array.mem_toList_iff] at hq
            obtain ⟨r, hr, rfl⟩ := hq
            obtain ⟨m, hm, rfl⟩ := hmsgs r hr
            exact ⟨m, hm, rfl⟩
          · intro t ht
            obtain ⟨hl, r, hr, hrt⟩ := htop t ht
            exact ⟨hl, (r.key.id, StoredMessage.ofRecord r), List.mem_map.mpr ⟨r, Array.mem_toList_iff.mpr hr, rfl⟩, hrt⟩
        · exact .inl rfl
    · -- another channel: untouched
      rcases hs c hc with ⟨hn, hm⟩ | ⟨st, hst, hle, hagree⟩
      · refine .inl ⟨by rw [cs_apply_other_state cs p hcid]; exact hn, fun id => ?_⟩
        rw [cs_apply_other_message cs p hcid]; exact hm id
      refine .inr ⟨st, by rw [cs_apply_other_state cs p hcid]; exact hst, hle, fun id => ?_⟩
      rw [cs_apply_other_message cs p hcid]
      have hin : (cs.apply p).inHole c.id id = cs.inHole c.id id := by
        cases hh : p.hole with
        | none => exact cs_apply_inHole_none cs p hh _ _
        | some top => rw [cs_apply_inHole_some cs p hh]; exact cs_writeHole_other_inHole cs hcid top id
      rw [hin]
      exact hagree id
  · exact hs

/-! ### The server grows -/

/-- Every channel record of `s'` extends `s`'s with its id, and every record of `s` has one in `s'`. -/
def ChanGrows (s s' : Server) : Prop :=
  (∀ c' ∈ s'.channels, ∃ c ∈ s.channels, c.id = c'.id ∧ ∃ more, c'.log = c.log ++ more) ∧
  (∀ c ∈ s.channels, ∃ c' ∈ s'.channels, c'.id = c.id ∧ ∃ more, c'.log = c.log ++ more)

theorem ChanGrows.refl (s : Server) : ChanGrows s s :=
  ⟨fun c hc => ⟨c, hc, rfl, [], by simp⟩, fun c hc => ⟨c, hc, rfl, [], by simp⟩⟩

theorem ChanGrows.trans {a b c : Server} (h1 : ChanGrows a b) (h2 : ChanGrows b c) : ChanGrows a c := by
  refine ⟨fun z hz => ?_, fun x hx => ?_⟩
  · obtain ⟨y, hy, hyz, m2, hm2⟩ := h2.1 z hz
    obtain ⟨x, hx, hxy, m1, hm1⟩ := h1.1 y hy
    exact ⟨x, hx, hxy.trans hyz, m1 ++ m2, by rw [hm2, hm1, List.append_assoc]⟩
  · obtain ⟨y, hy, hyx, m1, hm1⟩ := h1.2 x hx
    obtain ⟨z, hz, hzy, m2, hm2⟩ := h2.2 y hy
    exact ⟨z, hz, hzy.trans hyx, m1 ++ m2, by rw [hm2, hm1, List.append_assoc]⟩

theorem chanGrows_same {s s' : Server} (h : s'.channels = s.channels) : ChanGrows s s' := by
  rw [ChanGrows, h]; exact ChanGrows.refl s

/-- A map of the channel records that keeps ids and only extends logs. -/
theorem chanGrows_onChannel {s s' : Server} (id : Nat) (F : ChannelState → ChannelState)
    (hF : ∀ c, (F c).id = c.id ∧ ∃ more, (F c).log = c.log ++ more) (hcs : s'.channels = onChannel id F s.channels) :
    ChanGrows s s' := by
  have each : ∀ c, (if c.id == id then F c else c).id = c.id ∧
      ∃ more, (if c.id == id then F c else c).log = c.log ++ more := by
    intro c; split
    · exact hF c
    · exact ⟨rfl, [], by simp⟩
  refine ⟨fun c' hc' => ?_, fun c hc => ?_⟩
  · rw [hcs] at hc'
    obtain ⟨c, hc, rfl⟩ := List.mem_map.mp hc'
    obtain ⟨hid, more, hm⟩ := each c
    exact ⟨c, hc, hid.symm, more, hm⟩
  · obtain ⟨hid, more, hm⟩ := each c
    exact ⟨_, by rw [hcs]; exact List.mem_map.mpr ⟨c, hc, rfl⟩, hid, more, hm⟩

theorem chanGrows_delivered (s : Server) (c : Nat) (f : ChannelState → Nat) :
    ChanGrows s (s.updateChannel c fun st => { st with delivered := f st }) :=
  chanGrows_onChannel c (fun st => { st with delivered := f st }) (fun _ => ⟨rfl, [], by simp⟩) rfl

theorem chanGrows_setDelivered (s : Server) (c p : Nat) : ChanGrows s (s.setDelivered c p) :=
  chanGrows_delivered s c (fun _ => p)

theorem chanGrows_noteDelivered (s : Server) (c p : Nat) : ChanGrows s (s.noteDelivered c p) :=
  chanGrows_delivered s c (fun st => max st.delivered p)

theorem chanGrows_mutate (s : Server) (m : Mutation) : ChanGrows s (s.mutate m).1 := by
  cases hmc : m.isChannel
  · exact chanGrows_same (mutate_channels_account s hmc)
  · have addCase : ∀ (cid : Nat) (a : Option Nat) (o : Bool), ChanGrows s (s.addMessage (.channel cid) a o).1 :=
      fun cid a o => chanGrows_onChannel cid (addF s cid a o) (fun _ => ⟨rfl, _, rfl⟩) (addMessage_channel s cid a o)
    cases m with
    | receive c u =>
      cases c with
      | channel cid =>
        show ChanGrows s (s.receive (.channel cid) u).1
        unfold Server.receive
        split
        · exact ChanGrows.refl s
        · exact addCase cid _ _
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | sendFromOtherDevice c =>
      cases c with
      | channel cid =>
        show ChanGrows s (s.sendFromOtherDevice (.channel cid)).1
        unfold Server.sendFromOtherDevice
        split
        · exact ChanGrows.refl s
        · split
          · unfold Server.receive
            split
            · exact ChanGrows.refl s
            · exact addCase cid _ _
          · exact addCase cid _ _
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | edit c mid =>
      cases c with
      | channel cid =>
        show ChanGrows s (s.edit (.channel cid) mid).1
        cases hm : s.message? (.channel cid) mid with
        | none => unfold Server.edit; rw [hm]; exact ChanGrows.refl s
        | some message =>
          exact chanGrows_onChannel cid (editF s cid mid message) (fun _ => ⟨rfl, _, rfl⟩)
            (edit_channel s cid mid message hm)
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | delete c ids =>
      cases c with
      | channel cid =>
        show ChanGrows s (s.delete (.channel cid) ids).1
        cases hr : deleteRefused s (.channel cid) ids
        · exact chanGrows_onChannel cid (deleteF s cid ids) (fun _ => ⟨rfl, _, rfl⟩) (delete_channel s cid ids hr)
        · rw [delete_refused s _ ids hr]; exact ChanGrows.refl s
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | clearHistory c =>
      cases c with
      | channel cid => show ChanGrows s (s.clearHistory (.channel cid)).1; unfold Server.clearHistory; exact ChanGrows.refl s
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | holdClock _ => simp [Mutation.isChannel, Mutation.chat?] at hmc

theorem chanGrows_dialog (s : Server) (chat : Peer) (top : Nat) : ChanGrows s (s.dialog chat top).server := by
  unfold Server.dialog
  dsimp only
  split
  · exact chanGrows_setDelivered _ _ _
  · exact ChanGrows.refl s

theorem chanGrows_dialogsOf (s : Server) (chats : List Peer) : ChanGrows s (s.dialogsOf chats).server := by
  unfold Server.dialogsOf
  suffices ∀ (acc : Dialogs), ChanGrows s acc.server → ChanGrows s (chats.foldl Dialogs.add acc).server from
    this _ (ChanGrows.refl s)
  induction chats with
  | nil => intro acc h; exact h
  | cons c rest ih =>
    intro acc h
    apply ih
    unfold Dialogs.add
    split
    · exact h
    · exact h.trans (chanGrows_dialog _ _ 0)

theorem chanGrows_chAnswerOf {w : World} {r : Channels.Request} {s' : Server} {a : Channels.Answer Unit}
    (h : w.chAnswerOf r = some (s', a)) : ChanGrows w.server s' := by
  have hans : ChanGrows w.server (w.server.answer w.limits r.wire).1 := by
    cases r with
    | difference c p k =>
      show ChanGrows w.server (w.server.channelDifference w.limits c.id p k).server
      unfold Server.channelDifference
      dsimp only
      split
      · exact chanGrows_setDelivered _ _ _
      · split
        · exact chanGrows_dialog _ _ 0
        · exact chanGrows_noteDelivered _ _ _
    | dialog c => exact chanGrows_dialogsOf _ _
  unfold World.chAnswerOf at h
  dsimp only at h
  split at h
  · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨rfl, -⟩ := h; exact ChanGrows.refl _
  · split at h
    · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨rfl, -⟩ := h; exact hans
    · split at h
      · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨rfl, -⟩ := h
        exact hans.trans (chanGrows_setDelivered _ _ _)
      · cases h

theorem chanGrows_setDelivered_fold (s : Server) (l : List (Nat × Nat × ResetTop)) :
    ChanGrows s (l.foldl (fun server d => server.setDelivered d.1 d.2.1) s) := by
  induction l generalizing s with
  | nil => exact ChanGrows.refl s
  | cons d rest ih => exact (chanGrows_setDelivered s d.1 d.2.1).trans (ih _)

theorem Earlier.extend {c₀ c c' : ChannelState} (he : Earlier c₀ c) (hid : c.id = c'.id)
    (hm : ∃ more, c'.log = c.log ++ more) : Earlier c₀ c' := by
  obtain ⟨g₀, hid₀, m1, h1⟩ := he
  obtain ⟨m2, h2⟩ := hm
  exact ⟨g₀, hid₀.trans hid, m1 ++ m2, by rw [h2, h1, List.append_assoc]⟩

theorem storeOk_grow {s s' : Server} (hg : GoodChannels s) (hg' : GoodChannels s') (hgrow : ChanGrows s s')
    {cs : ChannelStore} (hs : StoreOk s cs) : StoreOk s' cs := by
  intro c' hc'
  obtain ⟨c, hc, hid, more, hmore⟩ := hgrow.1 c' hc'
  rcases hs c hc with ⟨hn, hm⟩ | ⟨st, hst, hle, hagree⟩
  · exact .inl ⟨by rw [← hid]; exact hn, fun id => by rw [← hid]; exact hm id⟩
  have gc := hg.each c hc
  have gc' := hg'.each c' hc'
  refine .inr ⟨st, by rw [← hid]; exact hst, Nat.le_trans hle (Earlier.pts_le ⟨gc, hid, more, hmore⟩ gc'), fun id => ?_⟩
  rw [← hid]
  rcases hagree id with h | h
  · exact .inl h
  · exact .inr (clause_extend gc gc' hmore hle h)

theorem planFor_extend {c c' : ChannelState} {p : Channels.WritePlan Unit} (hid : c.id = c'.id)
    (hm : ∃ more, c'.log = c.log ++ more) (h : PlanFor c p) : PlanFor c' p := by
  obtain ⟨more, hmore⟩ := hm
  rcases h with ⟨hh, hms, g, recs, hgd, hrecs, hu, hpts⟩ | ⟨hh, c₀, k, hE, hlt, hdiff⟩ | ⟨hu, c₀, top, hE, hh, hhole⟩
  · exact .inl ⟨hh, hms, g, recs, hgd, fun u hu' => by
      obtain ⟨e, he, rfl⟩ := hrecs u hu'
      exact ⟨e, by rw [hmore]; simp [he], rfl⟩, hu, hpts⟩
  · exact .inr (.inl ⟨hh, c₀, k, hE.extend hid ⟨more, hmore⟩, hlt, hdiff⟩)
  · exact .inr (.inr ⟨hu, c₀, top, hE.extend hid ⟨more, hmore⟩, hh, hhole⟩)

theorem chPlanOk_grow {s s' : Server} (hgrow : ChanGrows s s') {p : Channels.WritePlan Unit} (hp : ChPlanOk s p) :
    ChPlanOk s' p := by
  intro c' hc' hid'
  obtain ⟨c, hc, hid, hm⟩ := hgrow.1 c' hc'
  exact planFor_extend hid hm (hp c hc (hid.trans hid'))

theorem chAnswerOk_grow {s s' : Server} (hgrow : ChanGrows s s') {req : Channels.Request} {a : Channels.Answer Unit}
    (h : ChAnswerOk s req a) : ChAnswerOk s' req a := by
  intro c' hc' hid'
  obtain ⟨c, hc, hid, hm⟩ := hgrow.1 c' hc'
  obtain ⟨c₀, hE, hA⟩ := h c hc (hid.trans hid')
  exact ⟨c₀, hE.extend hid hm, hA⟩

theorem dialogOk_grow {s s' : Server} (hgrow : ChanGrows s s') {d : Nat × Nat × ResetTop} (h : DialogOk s d) :
    DialogOk s' d := by
  intro c' hc' hid'
  obtain ⟨c, hc, hid, hm⟩ := hgrow.1 c' hc'
  obtain ⟨c₀, hE, h1, h2, h3⟩ := h c hc (hid.trans hid')
  exact ⟨c₀, hE.extend hid hm, h1, h2, h3⟩

theorem pushed_grow {s s' : Server} (hgrow : ChanGrows s s') {id : ChannelId} {u : UpdateRecord Unit}
    (h : Pushed s id u) : Pushed s' id u := by
  obtain ⟨c, hc, hid, e, he, rfl⟩ := h
  obtain ⟨c', hc', hid', more, hmore⟩ := hgrow.2 c hc
  exact ⟨c', hc', hid'.trans hid, e, by rw [hmore]; simp [he], rfl⟩

theorem stateOk_grow {s s' : Server} (hgrow : ChanGrows s s') {core : Channels.State Unit}
    (h : Channels.StateOk (Pushed s) core) : Channels.StateOk (Pushed s') core :=
  fun e he => ⟨fun u hu => pushed_grow hgrow ((h e he).held u hu), (h e he).run⟩

/-! ### The channel machine's plans in the world -/

theorem ReqOk.channel {id : ChannelId} {req : Channels.Request} {basis : Option Channels.ChannelState}
    (h : Channels.ReqOk id req basis) : req.channel = id := by
  cases req with
  | difference c p k => exact h.1
  | dialog c => exact h

theorem eq_of_id {s : Server} (hg : GoodChannels s) {c c' : ChannelState} (hc : c ∈ s.channels) (hc' : c' ∈ s.channels)
    (h : c.id = c'.id) : c = c' := eq_of_map_nodup _ _ hg.ids c hc c' hc' h

/-- A plan of the shape the channel machine emits, from good records or from answers the world vouches for, is one the
invariant allows. -/
theorem chPlanOk_of_shape {s : Server} (hg : GoodChannels s)
    {A : ChannelId → Channels.Request → Option Channels.ChannelState → Channels.Answer Unit → Prop}
    (hA : ∀ id req basis a, A id req basis a → ChAnswerOk s req a) {p : Channels.WritePlan Unit}
    (hp : Channels.PlanShape (Pushed s) A p) : ChPlanOk s p := by
  rcases hp with ⟨g, recs, _, hgd, hh, hm, hrecs, hu, hst⟩ | ⟨req, basis, a, hAa, hreq, hform⟩
  · refine fun c hc hid => .inl ⟨hh, hm, g, recs, hgd, fun u hu' => ?_, hu, by rw [hst]⟩
    obtain ⟨c', hc', hid', e, he, rfl⟩ := hrecs u hu'
    rw [eq_of_id hg hc' hc (hid'.trans hid.symm)] at he
    exact ⟨e, he, rfl⟩
  · have hch := ReqOk.channel hreq
    have hans := hA _ req basis a hAa
    rcases hform with ⟨pts, final, timeout, msgs, upd, content, rfl, hlt, hpe⟩ |
        ⟨pts, top, timeout, msgs, content, rfl, hpe⟩ | ⟨pts, top, msgs, content, rfl, hpe⟩
    · intro c hc hid
      obtain ⟨c₀, hE, hfrom⟩ := hans c hc (by rw [hch]; exact hid)
      obtain ⟨P, lim, hreq', hdiff⟩ := hfrom.1 pts final timeout msgs upd content rfl
      have hP : P = (basis.map (·.pts)).getD 1 := by
        subst hreq'
        simp only [Channels.ReqOk] at hreq
        exact hreq.2
      subst hP
      have hgd : p.guard = basis := by rw [hpe]; rfl
      have hps : p.state.pts = pts := by rw [hpe]; rfl
      have hpm : p.messages = msgs := by rw [hpe]; rfl
      have hpu : p.updates = upd := by rw [hpe]; rfl
      refine .inr (.inl ⟨by rw [hpe]; rfl, c₀, max 1 lim, hE, by rw [hgd, hps]; exact hlt, ?_⟩)
      rw [hgd, hps, hpm, hpu]
      exact hdiff
    · intro c hc hid
      obtain ⟨c₀, hE, hfrom⟩ := hans c hc (by rw [hch]; exact hid)
      have hhole := hfrom.2.1 pts top timeout msgs content rfl
      refine .inr (.inr ⟨by rw [hpe]; rfl, c₀, top, hE, by rw [hpe]; rfl, ?_⟩)
      rw [hpe]; simpa [Channels.tooLongPlan] using hhole
    · intro c hc hid
      obtain ⟨c₀, hE, hfrom⟩ := hans c hc (by rw [hch]; exact hid)
      have hhole := hfrom.2.2 pts top msgs content rfl
      refine .inr (.inr ⟨by rw [hpe]; rfl, c₀, top, hE, by rw [hpe]; rfl, ?_⟩)
      rw [hpe]; simpa [Channels.resetPlan] using hhole

/-! ### The account reset's channel writes -/

theorem cs_setState_state (cs : ChannelStore) (ch c : Nat) (st : Channels.ChannelState) :
    (cs.setState ch st).state c = if c = ch then some st else cs.state c := by
  unfold ChannelStore.setState ChannelStore.state
  simp only [List.lookup_cons]
  by_cases hc : c = ch
  · simp [hc]
  · have : (c == ch) = false := by simpa using hc
    simp only [this, Bool.false_eq_true, ↓reduceIte, if_neg hc]
    induction cs.states with
    | nil => rfl
    | cons q rest ih =>
      obtain ⟨k, v⟩ := q
      simp only [List.filter_cons]
      by_cases hk : k = ch
      · subst hk; simp [List.lookup_cons, this, ih]
      · have hk' : (k != ch) = true := by simpa using hk
        simp only [hk', ↓reduceIte, List.lookup_cons]
        split <;> simp_all

theorem cs_writeHole_other_message (cs : ChannelStore) {ch c : Nat} (hc : c ≠ ch) (top : Option Nat) (x : Nat) :
    (cs.writeHole ch top).message c x = cs.message c x := by
  unfold ChannelStore.writeHole ChannelStore.message
  dsimp only
  rw [List.find?_filter]
  congr 2
  funext q
  by_cases hq : q.1 = (c, x)
  · simp [hq]; exact Or.inl hc
  · simp [hq]

/-- The top a reset writes over the hole: the channel's top message, when it has one. -/
def topPuts (top : Option Nat) (message : Option StoredMessage) : List (Nat × StoredMessage) :=
  match top, message with
  | some id, some m => [(id, m)]
  | _, _ => []

theorem cs_topped_message (cs : ChannelStore) (ch : Nat) (top : Option Nat) (message : Option StoredMessage) (c x : Nat) :
    ((match top, message with
      | some id, some m => { cs with messages := ((ch, id), m) :: (cs.erase ch id).messages }
      | _, _ => cs) : ChannelStore).message c x =
      if c = ch then (topPuts top message).foldl (fun acc q => if q.1 = x then some q.2 else acc) (cs.message c x)
      else cs.message c x := by
  split
  · rename_i id m
    have he := cs_message_erase cs ch id c x
    unfold ChannelStore.message at he ⊢
    rw [List.find?_cons]
    by_cases hcx : (ch, id) = (c, x)
    · simp only [Prod.mk.injEq] at hcx
      obtain ⟨rfl, rfl⟩ := hcx
      simp [topPuts]
    · have : ((ch, id) == (c, x)) = false := by simpa using hcx
      simp only [this, Bool.false_eq_true, ↓reduceIte]
      rw [he, if_neg hcx]
      by_cases h1 : c = ch
      · subst h1
        have hx : id ≠ x := fun h => hcx (by rw [h])
        simp [topPuts, hx]
      · simp [h1]
  · split <;> simp [topPuts] <;> rfl

theorem resetChannel_hole (cs : ChannelStore) (ch pts : Nat) (top : Option Nat) (message : Option StoredMessage)
    (touched : Nat → Nat → Nat → Bool)
    {current : Channels.ChannelState} (hst : cs.state ch = some current) (hlt : current.pts < pts) :
    (∀ c, (cs.resetChannel ch pts top message touched).state c =
      if c = ch then some { pts, invalidated := some (max (current.invalidated.getD pts) pts) } else cs.state c) ∧
    (∀ c x, (cs.resetChannel ch pts top message touched).inHole c x = (cs.writeHole ch top).inHole c x) ∧
    (∀ c x, (cs.resetChannel ch pts top message touched).message c x =
      if c = ch then (topPuts top message).foldl (fun acc q => if q.1 = x then some q.2 else acc)
        ((cs.writeHole ch top).message c x)
      else (cs.writeHole ch top).message c x) := by
  unfold ChannelStore.resetChannel
  rw [hst]
  have hnp : ¬ pts < current.pts := by omega
  have hne' : (current.pts == pts) = false := by simp; omega
  simp only [hnp, hne', Bool.false_eq_true, ↓reduceIte]
  refine ⟨fun c => ?_, fun c x => ?_, fun c x => ?_⟩
  · rw [cs_setState_state]
    split
    · rfl
    · unfold ChannelStore.putTopIn; split <;> rfl
  · show ((cs.writeHole ch top).putTopIn ch top message).inHole c x = _
    unfold ChannelStore.putTopIn; split <;> rfl
  · show ((cs.writeHole ch top).putTopIn ch top message).message c x = _
    unfold ChannelStore.putTopIn
    exact cs_topped_message _ ch top message c x

/-- The at-the-answer arm (phase C2, the core path's host): a channel at its answer's pts gets its top and a hole below
it, its state unchanged. -/
theorem resetChannel_at (cs : ChannelStore) (ch pts : Nat) (top : Option Nat) (message : Option StoredMessage)
    (touched : Nat → Nat → Nat → Bool)
    {current : Channels.ChannelState} (hst : cs.state ch = some current) (heq : current.pts = pts) :
    (∀ c, (cs.resetChannel ch pts top message touched).state c =
      if c = ch then some { pts, invalidated := current.invalidated } else cs.state c) ∧
    (∀ c x, (cs.resetChannel ch pts top message touched).inHole c x = (cs.writeHole ch top).inHole c x) ∧
    (∀ c x, (cs.resetChannel ch pts top message touched).message c x =
      if c = ch then (topPuts top message).foldl (fun acc q => if q.1 = x then some q.2 else acc)
        ((cs.writeHole ch top).message c x)
      else (cs.writeHole ch top).message c x) := by
  unfold ChannelStore.resetChannel
  rw [hst]
  have hnp : ¬ pts < current.pts := by omega
  have he' : (current.pts == pts) = true := by simp; omega
  simp only [hnp, he', ↓reduceIte]
  refine ⟨fun c => ?_, fun c x => ?_, fun c x => ?_⟩
  · have hs : ((cs.writeHole ch top).putTopIn ch top message).state c = cs.state c := by
      unfold ChannelStore.putTopIn; split <;> rfl
    rw [hs]
    split
    · rename_i hc; subst hc; rw [hst]; cases current; simp only at heq; subst heq; rfl
    · rfl
  · unfold ChannelStore.putTopIn; split <;> rfl
  · unfold ChannelStore.putTopIn
    exact cs_topped_message _ ch top message c x

/-- The none arm (M8a): a channel without a state gets its top, a hole below it and the dialog's pts; `invalidatedPts`
the dialog's pts only when it stored posts (phase C2). -/
theorem resetChannel_none (cs : ChannelStore) (ch pts : Nat) (top : Option Nat) (message : Option StoredMessage)
    (touched : Nat → Nat → Nat → Bool) (hst : cs.state ch = none) :
    (∀ c, (cs.resetChannel ch pts top message touched).state c =
      if c = ch then some { pts, invalidated := if cs.messages.any (·.1.1 == ch) then some pts else none } else cs.state c) ∧
    (∀ c x, (cs.resetChannel ch pts top message touched).inHole c x = (cs.writeHole ch top).inHole c x) ∧
    (∀ c x, (cs.resetChannel ch pts top message touched).message c x =
      if c = ch then (topPuts top message).foldl (fun acc q => if q.1 = x then some q.2 else acc)
        ((cs.writeHole ch top).message c x)
      else (cs.writeHole ch top).message c x) := by
  unfold ChannelStore.resetChannel
  rw [hst]
  dsimp only
  refine ⟨fun c => ?_, fun c x => ?_, fun c x => ?_⟩
  · rw [cs_setState_state]
    split
    · rfl
    · unfold ChannelStore.putTopIn; split <;> rfl
  · show ((cs.writeHole ch top).putTopIn ch top message).inHole c x = _
    unfold ChannelStore.putTopIn; split <;> rfl
  · show ((cs.writeHole ch top).putTopIn ch top message).message c x = _
    unfold ChannelStore.putTopIn
    exact cs_topped_message _ ch top message c x

/-- The reset's write of the channel `d` names, by either arm that writes (its state, the hole below its top, the top),
keeps every channel agreeing. -/
theorem resetChannel_written {s : Server} (hg : GoodChannels s) {cs cs' : ChannelStore} (hs : StoreOk s cs)
    {d : Nat × Nat × ResetTop} (hd : DialogOk s d) (inv : Option Nat)
    (hstate : ∀ c, cs'.state c = if c = d.1 then some { pts := d.2.1, invalidated := inv } else cs.state c)
    (hholes : ∀ c x, cs'.inHole c x = (cs.writeHole d.1 d.2.2.top).inHole c x)
    (hmsgs : ∀ c x, cs'.message c x =
      if c = d.1 then (topPuts d.2.2.top d.2.2.message).foldl (fun acc q => if q.1 = x then some q.2 else acc)
        ((cs.writeHole d.1 d.2.2.top).message c x)
      else (cs.writeHole d.1 d.2.2.top).message c x) : StoreOk s cs' := by
  intro c hc
  have gc := hg.each c hc
  by_cases hcid : c.id = d.1
  · obtain ⟨c₀, ⟨gc₀, hid0, more, hmore⟩, hpts, htop, hmsg⟩ := hd c hc hcid
    refine .inr ⟨_, by rw [hcid, hstate, if_pos rfl], by rw [hpts]; exact Earlier.pts_le ⟨gc₀, hid0, more, hmore⟩ gc,
      fun id => ?_⟩
    rw [hcid, hholes, hmsgs, if_pos rfl]
    cases hin : (cs.writeHole d.1 d.2.2.top).inHole d.1 id
    · right
      simp only [hpts]
      refine clause_extend gc₀ gc hmore (Nat.le_refl _)
        (holeWrite_clause gc₀ cs d.1 d.2.2.top _ ?_ ?_ id hin)
      · intro q hq
        unfold topPuts at hq
        split at hq
        · rename_i t m ht hm
          simp only [List.mem_singleton] at hq
          subst hq
          rw [ht] at htop; rw [hm] at hmsg
          cases hl : c₀.messages.getLast? with
          | none => rw [hl] at htop; cases htop
          | some lm =>
            rw [hl] at htop hmsg
            simp only [Option.map_some, Option.some.injEq] at htop hmsg
            subst htop hmsg
            exact ⟨lm, List.mem_of_getLast? hl, rfl⟩
        · cases hq
      · intro t ht
        rw [ht] at htop
        refine ⟨htop.symm, ?_⟩
        cases hl : c₀.messages.getLast? with
        | none => rw [hl] at htop; cases htop
        | some lm =>
          rw [hl] at htop hmsg
          simp only [Option.map_some, Option.some.injEq] at htop
          refine ⟨(t, StoredMessage.ofMessage lm), ?_, rfl⟩
          unfold topPuts
          rw [ht, hmsg]
          simp
    · exact .inl rfl
  · -- another channel
    rcases hs c hc with ⟨hn, hm⟩ | ⟨st, hst, hle, hagree⟩
    · refine .inl ⟨by rw [hstate, if_neg hcid]; exact hn, fun id => ?_⟩
      rw [hmsgs, if_neg hcid, cs_writeHole_other_message cs hcid]; exact hm id
    · refine .inr ⟨st, by rw [hstate, if_neg hcid]; exact hst, hle, fun id => ?_⟩
      rw [hholes, hmsgs, if_neg hcid, cs_writeHole_other_inHole cs hcid, cs_writeHole_other_message cs hcid]
      exact hagree id

theorem cs_putTopIn_message (cs : ChannelStore) (ch : Nat) (top : Option Nat) (message : Option StoredMessage) (c x : Nat) :
    (cs.putTopIn ch top message).message c x =
      if c = ch then (topPuts top message).foldl (fun acc q => if q.1 = x then some q.2 else acc) (cs.message c x)
      else cs.message c x := by
  unfold ChannelStore.putTopIn
  exact cs_topped_message cs ch top message c x

/-- A write that keeps every channel's state, only adds holes, and changes a message only where the new one meets its
channel's clause at the stored pts keeps every channel agreeing. -/
theorem storeOk_of_frame {s : Server} {cs R : ChannelStore} (hs : StoreOk s cs)
    (hstate : ∀ c, R.state c = cs.state c) (hholes : ∀ c x, cs.inHole c x = true → R.inHole c x = true)
    (hmsg : ∀ c x, R.message c x = cs.message c x ∨
      ∃ st, cs.state c = some st ∧ ∀ cc ∈ s.channels, cc.id = c → Clause (R.message c x) cc st.pts x) :
    StoreOk s R := by
  intro cc hcc
  rcases hs cc hcc with ⟨hn, hm⟩ | ⟨st, hst, hle, hag⟩
  · refine .inl ⟨by rw [hstate]; exact hn, fun id => ?_⟩
    rcases hmsg cc.id id with h | ⟨st', hst', _⟩
    · rw [h]; exact hm id
    · rw [hn] at hst'; cases hst'
  · refine .inr ⟨st, by rw [hstate]; exact hst, hle, fun id => ?_⟩
    rcases hag id with hin | hcl
    · exact .inl (hholes _ _ hin)
    · rcases hmsg cc.id id with h | ⟨st', hst', hcl'⟩
      · exact .inr (by rw [h]; exact hcl)
      · rw [hst] at hst'; cases hst'
        exact .inr (hcl' cc hcc rfl)

/-- The past arm (phase C2, the core path's host): a channel whose stored pts is past its answer's keeps its state and
everything it stores, gains a hole, and gets the answer's top unless the store took a newer write of it since the answer
(`touchedBetween`). Every channel still agrees: the top it stores is one nothing touched since the answer, so it is the
server's; every other id keeps its message and its state, and gains holes only. -/
theorem resetChannel_past_storeOk {s : Server} (hg : GoodChannels s) {cs : ChannelStore} (hs : StoreOk s cs)
    {d : Nat × Nat × ResetTop} (hd : DialogOk s d) {current : Channels.ChannelState} (hst : cs.state d.1 = some current)
    (hpast : d.2.1 < current.pts) :
    StoreOk s (cs.resetChannel d.1 d.2.1 d.2.2.top d.2.2.message (s.touchedBetween d.1)) := by
  unfold ChannelStore.resetChannel
  rw [hst]
  simp only [hpast, ↓reduceIte]
  generalize hH : ({ cs with holes := cs.holes ++ [(d.1, some (if cs.maxStoredId d.1 ≤ d.2.2.top.getD 0 then
    d.2.2.top.getD 0 else cs.maxStoredId d.1 + 1))] } : ChannelStore) = H
  have hHstate : ∀ c, H.state c = cs.state c := fun c => by rw [← hH]; rfl
  have hHmsg : ∀ c x, H.message c x = cs.message c x := fun c x => by rw [← hH]; rfl
  have hHholes : ∀ c x, cs.inHole c x = true → H.inHole c x = true := by
    intro c x h; rw [← hH]; unfold ChannelStore.inHole at *; rw [List.any_append, h, Bool.true_or]
  split
  · exact storeOk_of_frame hs hHstate hHholes (fun c x => .inl (hHmsg c x))
  · rename_i huntouched
    refine storeOk_of_frame hs (fun c => ?_) (fun c x h => ?_) (fun c x => ?_)
    · rw [← hHstate]; unfold ChannelStore.putTopIn; split <;> rfl
    · have h' := hHholes c x h
      unfold ChannelStore.putTopIn; split <;> exact h'
    · rw [cs_putTopIn_message, hHmsg]
      by_cases hc : c = d.1
      · subst hc
        rw [if_pos rfl]
        cases htop : d.2.2.top with
        | none => left; simp [topPuts, htop]
        | some T =>
          cases hmsg : d.2.2.message with
          | none => left; simp [topPuts, htop, hmsg]
          | some m =>
            by_cases hTx : T = x
            · subst hTx
              right
              refine ⟨current, hst, fun cc hcc hcid => ?_⟩
              simp only [topPuts, htop, hmsg, List.foldl_cons, List.foldl_nil, ↓reduceIte]
              obtain ⟨c₀, ⟨gc₀, _, more, hmore⟩, hpts, htop0, hmsg0⟩ := hd cc hcc hcid
              have gc := hg.each cc hcc
              rw [htop] at htop0; rw [hmsg] at hmsg0
              obtain ⟨lm, hlm, hlmT, hmlm⟩ : ∃ lm, c₀.messages.getLast? = some lm ∧ lm.id = T ∧ m = StoredMessage.ofMessage lm := by
                cases hl : c₀.messages.getLast? with
                | none => rw [hl] at htop0; cases htop0
                | some lm =>
                  rw [hl] at htop0 hmsg0
                  simp only [Option.map_some, Option.some.injEq] at htop0 hmsg0
                  exact ⟨lm, rfl, htop0.symm, hmsg0⟩
              have hlmem : lm ∈ c₀.messages := List.mem_of_getLast? hlm
              have hfind0 : c₀.find T = some lm := by
                rw [← hlmT]
                unfold ChannelState.find
                cases h : c₀.messages.find? (·.id == lm.id) with
                | none => exact absurd (List.find?_eq_none.mp h lm hlmem) (by simp)
                | some m' =>
                  have hm' := List.mem_of_find?_eq_some h
                  have : m'.id = lm.id := by simpa using List.find?_some h
                  rw [sorted_unique gc₀.sorted hm' hlmem this]
              have hlog : s.channelLog d.1 = cc.log := by
                unfold Server.channelLog; rw [← hcid, channel?_of_mem hg hcc]; rfl
              have hnot : ∀ e ∈ cc.log, d.2.1 < e.pts → e.pts ≤ current.pts → e.touches T = false := by
                intro e he hlo hhi
                have hnt := huntouched
                simp only [htop, Option.any_some, Bool.not_eq_true] at hnt
                unfold Server.touchedBetween at hnt
                rw [hlog] at hnt
                cases ht : e.touches T with
                | false => rfl
                | true =>
                  have : (cc.log.any fun e => decide (d.2.1 < e.pts) && decide (e.pts ≤ current.pts) && e.touches T) = true :=
                    List.any_eq_true.mpr ⟨e, he, by simp [hlo, hhi, ht]⟩
                  rw [this] at hnt; cases hnt
              have above := more_aboveL (lawful_asServer gc₀) (lawful_asServer gc) hmore
              refine ⟨fun hun => ?_, fun _ _ => rfl⟩
              have hmoreun : ∀ e ∈ more, e.touches T = false := by
                intro e he
                have hgt : c₀.pts < e.pts := above e he
                have hemem : e ∈ cc.log := by rw [hmore]; exact List.mem_append_right _ he
                by_cases hle : e.pts ≤ current.pts
                · exact hnot e hemem (by rw [hpts]; exact hgt) hle
                · exact hun e hemem (by omega)
              rw [find_extend_untouched gc₀ gc hmore hmoreun, hfind0, hmlm]; rfl
            · left
              simp [topPuts, htop, hmsg, hTx]
      · left; rw [if_neg hc]

/-- The account reset's write of a channel from a dialog the invariant vouches for keeps every channel agreeing. -/
theorem resetChannel_storeOk {s : Server} (hg : GoodChannels s) {cs : ChannelStore} (hs : StoreOk s cs)
    {d : Nat × Nat × ResetTop} (hd : DialogOk s d) :
    StoreOk s (cs.resetChannel d.1 d.2.1 d.2.2.top d.2.2.message (s.touchedBetween d.1)) := by
  cases hst : cs.state d.1 with
  | none =>
    obtain ⟨h1, h2, h3⟩ := resetChannel_none cs d.1 d.2.1 d.2.2.top d.2.2.message (s.touchedBetween d.1) hst
    exact resetChannel_written hg hs hd _ h1 h2 h3
  | some current =>
    by_cases hpast : d.2.1 < current.pts
    · exact resetChannel_past_storeOk hg hs hd hst hpast
    by_cases heq : current.pts = d.2.1
    · obtain ⟨h1, h2, h3⟩ := resetChannel_at cs d.1 d.2.1 d.2.2.top d.2.2.message (s.touchedBetween d.1) hst heq
      exact resetChannel_written hg hs hd _ h1 h2 h3
    · obtain ⟨h1, h2, h3⟩ := resetChannel_hole cs d.1 d.2.1 d.2.2.top d.2.2.message (s.touchedBetween d.1) hst (by omega)
      exact resetChannel_written hg hs hd _ h1 h2 h3

/-- The reset's write of a channel its page leaves out (M8a): a hole only, so every channel still agrees. -/
theorem resetUnlisted_storeOk {s : Server} {cs : ChannelStore} (hs : StoreOk s cs) (ch : Nat) (top : Option Nat) :
    StoreOk s (cs.resetUnlisted ch top) := by
  intro c hc
  rcases hs c hc with h | ⟨st, hst, hle, hagree⟩
  · exact .inl h
  · refine .inr ⟨st, hst, hle, fun id => ?_⟩
    rcases hagree id with hin | hcl
    · left
      unfold ChannelStore.inHole at hin
      show (cs.holes ++ [(ch, some (max (top.getD 0) (cs.maxStoredId ch) + 1))]).any _ = true
      rw [List.any_append, hin, Bool.true_or]
    · exact .inr hcl

theorem resetChannels_storeOk {s : Server} (hg : GoodChannels s) {cs : ChannelStore} (hs : StoreOk s cs)
    (ds : List (Nat × Nat × ResetTop)) (hd : ∀ d ∈ ds, DialogOk s d) :
    StoreOk s (ds.foldl (fun cs d => cs.resetChannel d.1 d.2.1 d.2.2.top d.2.2.message (s.touchedBetween d.1)) cs) := by
  induction ds generalizing cs with
  | nil => exact hs
  | cons d rest ih =>
    exact ih (resetChannel_storeOk hg hs (hd d (List.mem_cons_self ..))) (fun e he => hd e (List.mem_cons_of_mem _ he))

/-- The reset's write of the channels its answer names (M8a: a listed one's state, top and hole; one left out a hole). -/
theorem resetDialogs_storeOk {s : Server} (hg : GoodChannels s) {cs : ChannelStore} (hs : StoreOk s cs)
    (ds : List (Nat × Nat × ResetTop)) (hd : ∀ d ∈ ds, DialogOk s d) : StoreOk s (cs.resetDialogs s ds) := by
  unfold ChannelStore.resetDialogs
  induction ds generalizing cs with
  | nil => exact hs
  | cons d rest ih =>
    simp only [List.foldl_cons]
    refine ih ?_ (fun e he => hd e (List.mem_cons_of_mem _ he))
    split
    · exact resetChannel_storeOk hg hs (hd d (List.mem_cons_self ..))
    · exact resetUnlisted_storeOk hs _ _

/-! ### The invariant -/

structure ChInv (w : World) : Prop where
  store : StoreOk w.server w.store.channels
  pushes : ∀ x ∈ w.chan.pushes, ∃ c ∈ w.server.channels, c.id = x.1 ∧ x.2 ∈ c.log
  core : ∀ core, w.chan.core = some core → Channels.StateOk (Pushed w.server) core
  plans : ∀ t p, Channels.Effect.commit t p ∈ w.chan.effects → ChPlanOk w.server p
  answers : ∀ t req a, Channels.Input.answered t req a ∈ w.chan.inbox → ChAnswerOk w.server req a
  dialogs : ∀ x ∈ w.chan.resetDialogs, ∀ d ∈ x.2, DialogOk w.server d
  /-- The channel machine's results on their way: never a push (pushes come from `chan.pushes`). -/
  plain : ∀ x ∈ w.chan.inbox, ∀ g src, x ≠ .pushed g src
  /-- The channels' dialogs a first launch's batch holds with its pages (M8b), as the reset's. -/
  pages : ∀ x ∈ w.batchPages, ∀ d ∈ x.2.2.2, DialogOk w.server d

theorem chInv_congr {w w' : World} (inv : ChInv w) (hs : w'.server = w.server)
    (hst : w'.store.channels = w.store.channels) (hc : w'.chan = w.chan) (hp : w'.batchPages = w.batchPages) :
    ChInv w' := by
  obtain ⟨h1, h2, h3, h4, h5, h6, h7, h8⟩ := inv
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> (try rw [hs]) <;> (try rw [hst]) <;> (try rw [hc]) <;> (try rw [hp]) <;>
    assumption

theorem chInv_grow {w : World} (hg : GoodChannels w.server) {s' : Server} (hg' : GoodChannels s')
    (hgrow : ChanGrows w.server s') (inv : ChInv w) : ChInv { w with server := s' } :=
  ⟨storeOk_grow hg hg' hgrow inv.store,
   fun x hx => by
     obtain ⟨c, hc, hid, he⟩ := inv.pushes x hx
     obtain ⟨c', hc', hid', more, hmore⟩ := hgrow.2 c hc
     exact ⟨c', hc', hid'.trans hid, by rw [hmore]; simp [he]⟩,
   fun core h => stateOk_grow hgrow (inv.core core h),
   fun t p h => chPlanOk_grow hgrow (inv.plans t p h),
   fun t req a h => chAnswerOk_grow hgrow (inv.answers t req a h),
   fun x hx d hd => dialogOk_grow hgrow (inv.dialogs x hx d hd), inv.plain,
   fun x hx d hd => dialogOk_grow hgrow (inv.pages x hx d hd)⟩

theorem feed_parts (w : World) (i : Account.Input Unit) :
    (w.feed i).server = w.server ∧ (w.feed i).store = w.store ∧ (w.feed i).chan = w.chan ∧
      (w.feed i).batchPages = w.batchPages := by
  unfold World.feed; split <;> exact ⟨rfl, rfl, rfl, rfl⟩

theorem extFeed_parts (w : World) (i : Account.Input Unit) :
    (w.extFeed i).server = w.server ∧ (w.extFeed i).store = w.store ∧ (w.extFeed i).chan = w.chan ∧
      (w.extFeed i).batchPages = w.batchPages := by
  unfold World.extFeed; split <;> exact ⟨rfl, rfl, rfl, rfl⟩

theorem chInv_feed {w : World} (inv : ChInv w) (i : Account.Input Unit) : ChInv (w.feed i) :=
  chInv_congr inv (feed_parts w i).1 (by rw [(feed_parts w i).2.1]) (feed_parts w i).2.2.1 (feed_parts w i).2.2.2

theorem chInv_extFeed {w : World} (inv : ChInv w) (i : Account.Input Unit) : ChInv (w.extFeed i) :=
  chInv_congr inv (extFeed_parts w i).1 (by rw [(extFeed_parts w i).2.1]) (extFeed_parts w i).2.2.1
    (extFeed_parts w i).2.2.2

/-- The channel machine takes an input whose pushes are the channel's own and whose answers the world vouches for. -/
theorem chInv_chFeed {w : World} (hg : GoodChannels w.server) (inv : ChInv w) (i : Channels.Input Unit)
    (hpush : ∀ group source, i = .pushed group source → ∀ u ∈ group.records, Pushed w.server group.channel u)
    (hans : ∀ t req a, i = .answered t req a → ChAnswerOk w.server req a) : ChInv (w.chFeed i) := by
  unfold World.chFeed
  split
  · rename_i core hcore
    have hS := Channels.sound_step (inv.core core hcore) i hpush
    refine ⟨inv.store, inv.pushes, fun c h => ?_, fun t p hp => ?_, inv.answers, inv.dialogs, inv.plain, inv.pages⟩
    · cases h; exact hS.state
    · rcases List.mem_append.mp hp with hp | hp
      · exact inv.plans t p hp
      · exact chPlanOk_of_shape hg (fun id req basis a ⟨t', ht'⟩ => hans t' req a ht')
          (hS.plans t p (Array.mem_toList_iff.mp hp))
  · exact inv

theorem chInv_chFeed_plain {w : World} (hg : GoodChannels w.server) (inv : ChInv w) (i : Channels.Input Unit)
    (hp : ∀ group source, i ≠ .pushed group source) (ha : ∀ t req a, i ≠ .answered t req a) : ChInv (w.chFeed i) :=
  chInv_chFeed hg inv i (fun g s h => absurd h (hp g s)) (fun t r a h => absurd h (ha t r a))

theorem chInv_chFeed_fold {α : Type} {w : World} (hg : GoodChannels w.server) (inv : ChInv w) (l : List α)
    (f : α → Channels.Input Unit) (hp : ∀ x group source, f x ≠ .pushed group source)
    (ha : ∀ x t req a, f x ≠ .answered t req a) : ChInv (l.foldl (fun w x => w.chFeed (f x)) w) := by
  induction l generalizing w with
  | nil => exact inv
  | cons x rest ih =>
    have hc := chInv_chFeed_plain hg inv (f x) (hp x) (ha x)
    have hs : (w.chFeed (f x)).server = w.server := by unfold World.chFeed; split <;> rfl
    exact ih (hs ▸ hg) hc

theorem Earlier.refl {c : ChannelState} (gc : GoodChan c) : Earlier c c := ⟨gc, rfl, [], by simp⟩

/-- The account reset's dialogs answer for each member channel: its pts, top and top message now. -/
theorem dialogOk_resetChannelDialogs {w : World} (hg : GoodChannels w.server) :
    ∀ d ∈ w.resetChannelDialogs, DialogOk w.server d := by
  intro d hd c hc hid
  unfold World.resetChannelDialogs at hd
  simp only [List.mem_filterMap] at hd
  obtain ⟨cid, _, hcid⟩ := hd
  split at hcid
  · cases hcid
  · have hch := channel?_of_mem hg hc
    simp only [Option.map_eq_some_iff] at hcid
    obtain ⟨pts, hpts, rfl⟩ := hcid
    simp only at hid
    subst hid
    rw [channelPts?_of hch] at hpts
    cases hpts
    refine ⟨c, Earlier.refl (hg.each c hc), rfl, ?_, ?_⟩
    · have hcl : w.server.clearedTop (.channel c.id) = none := by
        simp [Server.clearedTop, Server.chat?, hch, ChannelState.chat]
      simp only [Server.resetTop, Server.top?, messagesOf_channel hch]
      cases c.messages.getLast? <;> simp [hcl]
    · have hcl : w.server.clearedTop (.channel c.id) = none := by
        simp [Server.clearedTop, Server.chat?, hch, ChannelState.chat]
      simp only [Server.resetTop, Server.top?, messagesOf_channel hch]
      cases c.messages.getLast? <;> simp [hcl] <;> rfl

/-! ### Account writes leave the channels' part alone -/

theorem store_apply_channels (store : Store) (p : Account.WritePlan Unit) : (store.apply p).channels = store.channels := by
  have hput : ∀ (rs : List (MessageRecord Unit)) (y : Store), (rs.foldl Store.put y).channels = y.channels := by
    intro rs; induction rs with
    | nil => intro y; rfl
    | cons r rest ih => intro y; simp only [List.foldl_cons]; rw [ih]; rfl
  have hupd : ∀ (us : List (UpdateRecord Unit)) (y : Store), (us.foldl Store.applyUpdate y).channels = y.channels := by
    intro us; induction us with
    | nil => intro y; rfl
    | cons u rest ih =>
      intro y; simp only [List.foldl_cons]; rw [ih]
      unfold Store.applyUpdate
      split
      · rfl
      · unfold Store.edit; split <;> rfl
      · rw [← Array.foldl_toList]
        generalize (‹Array Nat›).toList = l
        induction l generalizing y with
        | nil => rfl
        | cons i rest ih' => simp only [List.foldl_cons]; rw [ih']; rfl
      · rfl
      · rfl
  unfold Store.apply
  dsimp only
  split <;>
  · show (p.updates.foldl Store.applyUpdate (p.messages.foldl Store.put store)).channels = _
    rw [← Array.foldl_toList, hupd, ← Array.foldl_toList, hput]

theorem store_commit_channels (store : Store) (p : Account.WritePlan Unit) :
    (store.commit p).store.channels = store.channels := by
  unfold Store.commit; split
  · exact store_apply_channels store p
  · rfl

theorem store_resetTo_channels (store : Store) (tops : List ResetTop) (pts : Nat) :
    (store.resetTo tops pts).channels = store.channels := by
  unfold Store.resetTo
  dsimp only
  show (tops.foldl (fun s t => if t.listed then (s.dropGhostTail t).putTop t else s) store).channels = _
  induction tops generalizing store with
  | nil => rfl
  | cons t rest ih =>
    simp only [List.foldl_cons]
    rw [ih]
    split
    · unfold Store.putTop
      split <;> rfl
    · rfl

theorem store_firstLaunchTo_channels (store : Store) (tops : List ResetTop) (st : AccountState) :
    (store.firstLaunchTo tops st).channels = store.channels :=
  store_resetTo_channels store tops st.pts

/-! ### Every step keeps the channel invariant -/

theorem good_of_inv {w : World} (inv : Inv w) : GoodChannels w.server := by
  obtain ⟨shape, hnd, h⟩ := inv.shape; exact goodChannels_of_reachable hnd h

theorem mutated_parts (w : World) (m : Mutation) :
    (w.mutated m).server = (w.server.mutate m).1 ∧ (w.mutated m).store = w.store ∧
    ((w.mutated m).chan = w.chan ∨ ∃ c e, m.channel? = some c ∧ (w.server.mutate m).2 = some e ∧
      (w.mutated m).chan = { w.chan with pushes := w.chan.pushes ++ [(c, e)] }) := by
  unfold World.mutated
  dsimp only
  split
  · rename_i e c he hc
    split
    · exact ⟨rfl, rfl, .inl rfl⟩
    · exact ⟨rfl, rfl, .inr ⟨c, e, hc, he, rfl⟩⟩
  · exact ⟨rfl, rfl, .inl rfl⟩
  · exact ⟨rfl, rfl, .inl rfl⟩

theorem mutated_pages (w : World) (m : Mutation) : (w.mutated m).batchPages = w.batchPages := by
  unfold World.mutated; dsimp only; split <;> (try split) <;> rfl

theorem chInv_mutate {w : World} (inv : Inv w) (cinv : ChInv w) (m : Mutation) : ChInv (w.mutated m) := by
  have hg := good_of_inv inv
  have hg' := good_of_inv (inv_mutate inv m)
  obtain ⟨hs, hst, hch⟩ := mutated_parts w m
  rw [hs] at hg'
  have base := chInv_grow hg hg' (chanGrows_mutate w.server m) cinv
  rcases hch with hch | ⟨c, e, hc, he, hch⟩
  · exact chInv_congr base hs (by rw [hst]) hch (mutated_pages w m)
  · refine ⟨by rw [hs, hst]; exact base.store, fun x hx => ?_, by rw [hs, hch]; exact base.core,
      by rw [hs, hch]; exact base.plans, by rw [hs, hch]; exact base.answers, by rw [hs, hch]; exact base.dialogs,
      by rw [hch]; exact base.plain, by rw [hs, mutated_pages w m]; exact base.pages⟩
    rw [hch] at hx
    rw [hs]
    rcases List.mem_append.mp hx with hx | hx
    · exact base.pushes x hx
    · simp only [List.mem_singleton] at hx
      subst hx
      exact mutate_channel_entry hc he

theorem chFeed_server (w : World) (i : Channels.Input Unit) : (w.chFeed i).server = w.server := by
  unfold World.chFeed; split <;> rfl

theorem chFeed_fold_server {α : Type} (w : World) (l : List α) (f : α → Channels.Input Unit) :
    (l.foldl (fun w x => w.chFeed (f x)) w).server = w.server := by
  induction l generalizing w with
  | nil => rfl
  | cons x rest ih => simp only [List.foldl_cons]; rw [ih, chFeed_server]

/-- The reset's notices to the channel machine (M8a: the listed channels only). -/
theorem chInv_chFeed_fold_ite {α : Type} {w : World} (hg : GoodChannels w.server) (inv : ChInv w) (l : List α)
    (p : α → Bool) (f : α → Channels.Input Unit) (hp : ∀ x group source, f x ≠ .pushed group source)
    (ha : ∀ x t req a, f x ≠ .answered t req a) :
    ChInv (l.foldl (fun w x => if p x then w.chFeed (f x) else w) w) := by
  induction l generalizing w with
  | nil => exact inv
  | cons x rest ih =>
    simp only [List.foldl_cons]
    split
    · have hc := chInv_chFeed_plain hg inv (f x) (hp x) (ha x)
      exact ih (by rw [chFeed_server]; exact hg) hc
    · exact ih hg inv

theorem channelsStarted_server (w : World) : w.channelsStarted.server = w.server := by
  unfold World.channelsStarted; dsimp only; split
  · rfl
  · exact chFeed_server _ _

/-- The channel machine starts (at the app's launch with a state, or at a first launch's write, M8a). -/
theorem chInv_channelsStarted {w : World} (hg : GoodChannels w.server) (inv : ChInv w) : ChInv w.channelsStarted := by
  unfold World.channelsStarted
  dsimp only
  have started : ChInv { w with chan := { w.chan with
      core := some (Channels.initial { limit := w.limits.differenceSlice }) } } :=
    ⟨inv.store, inv.pushes, fun c h => (by cases h; intro e he; cases he), inv.plans, inv.answers, inv.dialogs,
      inv.plain, inv.pages⟩
  split
  · exact started
  · refine chInv_chFeed_plain ?_ started _ ?_ ?_
    · exact hg
    · intro g src h; cases h
    · intro t r a h; cases h

theorem chanGrows_setDelivered_listed (s : Server) (l : List (Nat × Nat × ResetTop)) :
    ChanGrows s (l.foldl (fun server d => if d.2.2.listed then server.setDelivered d.1 d.2.1 else server) s) := by
  induction l generalizing s with
  | nil => exact ChanGrows.refl s
  | cons d rest ih =>
    simp only [List.foldl_cons]
    split
    · exact (chanGrows_setDelivered s d.1 d.2.1).trans (ih _)
    · exact ih s

theorem chInv_askNamedResets {w : World} (hg : GoodChannels w.server) (cinv : ChInv w) :
    ChInv w.askNamedResets := by
  unfold World.askNamedResets
  split
  · exact cinv
  · refine chInv_chFeed_plain ?_ ?_ _ ?_ ?_
    · exact hg
    · exact ⟨cinv.store, cinv.pushes, cinv.core, cinv.plans, cinv.answers, cinv.dialogs, cinv.plain, cinv.pages⟩
    · intro g src h; cases h
    · intro t r a h; cases h

theorem chInv_askAfterCommit {w : World} (hg : GoodChannels w.server) (cinv : ChInv w)
    (p : Account.WritePlan Unit) (r : Account.CommitResult Unit) : ChInv (w.askAfterCommit p r) := by
  unfold World.askAfterCommit
  split
  · split
    · exact chInv_askNamedResets hg cinv
    · exact cinv
  · exact cinv

theorem askNamedResets_batchPages (w : World) : w.askNamedResets.batchPages = w.batchPages := by
  obtain ⟨_, _, h⟩ := askNamedResets_eq w; rw [h]

theorem askAfterCommit_batchPages (w : World) (p : Account.WritePlan Unit) (r : Account.CommitResult Unit) :
    (w.askAfterCommit p r).batchPages = w.batchPages := by
  obtain ⟨_, _, h⟩ := askAfterCommit_eq w p r; rw [h]

theorem chInv_step {w w' : World} (inv : Inv w) (cinv : ChInv w) (hlim : 0 < w.limits.channelTooLongMessages)
    (s : Step w w') : ChInv w' := by
  have hg := good_of_inv inv
  have hg' := good_of_inv (inv_step inv s)
  obtain ⟨c, h⟩ := s
  have same : ∀ v : World, v.server = w.server → v.store.channels = w.store.channels → v.chan = w.chan →
      v.batchPages = w.batchPages → ChInv v :=
    fun v h1 h2 h3 h4 => chInv_congr cinv h1 h2 h3 h4
  cases c with
  | mutate m => simp only [World.next, Option.some.injEq] at h; subst h; exact chInv_mutate inv cinv m
  | duplicatePush i | dropPush i | fail i | fire i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl rfl rfl rfl
  | dropOther i =>
    simp only [World.next, Option.some.injEq] at h; subst h; exact same _ rfl rfl rfl rfl
  | recordPage c => obtain ⟨rfl, -⟩ := next_recordPage h; exact same _ rfl rfl rfl rfl
  | observe i =>
    obtain ⟨p, -, -, -, rfl⟩ := next_observe h
    refine chInv_chFeed (w := { w with pages := w.pages.eraseIdx i }) hg (same _ rfl rfl rfl rfl) (observeInput p) ?_ (fun t r a hx => by simp [observeInput] at hx)
    intro g src hx u hu
    simp only [observeInput, Channels.Input.pushed.injEq] at hx
    obtain ⟨rfl, _⟩ := hx
    simp [Channels.ChannelGroup.records] at hu
  | deliverPush i | deliver i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; apply chInv_feed; exact same _ rfl rfl rfl rfl
    · cases h
  | deliverReset | deliverCoveredReset | foreground | addCustom | addBarrier | removeBarrier _ | addPrebuilt =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; apply chInv_feed; exact same _ rfl rfl rfl rfl
    · cases h
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | commit t p =>
      exact chInv_congr (chInv_askAfterCommit (w := { w with effects := w.effects.eraseIdx i }.commitMoved t p) hg
        (same _ rfl (store_commit_channels _ _) rfl rfl) p _)
        (askAfterCommit_server ({ w with effects := w.effects.eraseIdx i }.commitMoved t p) p _).symm rfl rfl
        (askAfterCommit_batchPages ({ w with effects := w.effects.eraseIdx i }.commitMoved t p) p _).symm
    | endChain t ev =>
      show ChInv (World.performEffect _ (.endChain t ev))
      unfold World.performEffect
      dsimp only
      exact chInv_congr (chInv_askNamedResets (w := { w with effects := w.effects.eraseIdx i }) hg
        (same _ rfl rfl rfl rfl)) (askNamedResets_server { w with effects := w.effects.eraseIdx i }).symm rfl rfl
        (askNamedResets_batchPages { w with effects := w.effects.eraseIdx i }).symm
    | firstLaunchCommit t b st =>
      -- The batch's pages held (M8b), or the page computed now with its channels marked delivered.
      show ChInv (World.performEffect _ (.firstLaunchCommit t b st))
      simp only [World.performEffect]
      split
      · rename_i page hfind
        have hpage := List.mem_of_find?_eq_some hfind
        refine ⟨cinv.store, cinv.pushes, cinv.core, cinv.plans, cinv.answers, fun y hy d hd => ?_, cinv.plain,
          fun y hy d hd => cinv.pages y (List.mem_filter.mp hy).1 d hd⟩
        rcases List.mem_append.mp hy with hy | hy
        · exact cinv.dialogs y hy d hd
        · simp only [List.mem_singleton] at hy; subst hy; exact cinv.pages page hpage d hd
      · have hgrow := chanGrows_setDelivered_listed w.server w.resetChannelDialogs
        have hgF : GoodChannels (w.resetChannelDialogs.foldl
            (fun server d => if d.2.2.listed then server.setDelivered d.1 d.2.1 else server) w.server) := by
          obtain ⟨shape, hnd, hr⟩ := inv.shape
          exact goodChannels_of_reachable hnd ((marks_setDelivered_listed w.server w.resetChannelDialogs).2 shape hr)
        have base := chInv_grow hg hgF hgrow cinv
        refine ⟨base.store, base.pushes, base.core, base.plans, base.answers, fun y hy d hd => ?_, base.plain,
          base.pages⟩
        rcases List.mem_append.mp hy with hy | hy
        · exact base.dialogs y hy d hd
        · simp only [List.mem_singleton] at hy
          subst hy
          exact dialogOk_grow hgrow (dialogOk_resetChannelDialogs hg d hd)
    | _ => exact same _ rfl rfl rfl rfl
  | answer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      obtain ⟨hs, _⟩ := answerOf_spec hans
      split
      · exact ⟨by rw [hs]; exact cinv.store, by rw [hs]; exact cinv.pushes, by rw [hs]; exact cinv.core,
          by rw [hs]; exact cinv.plans, by rw [hs]; exact cinv.answers, by rw [hs]; exact cinv.dialogs, cinv.plain,
          by rw [hs]; exact cinv.pages⟩
      · exact ⟨by rw [hs]; exact cinv.store, by rw [hs]; exact cinv.pushes, by rw [hs]; exact cinv.core,
          by rw [hs]; exact cinv.plans, by rw [hs]; exact cinv.answers, by rw [hs]; exact cinv.dialogs, cinv.plain,
          by rw [hs]; exact cinv.pages⟩
    · cases h
  | kill =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact ⟨cinv.store, fun x hx => (by cases hx), fun c h => (by cases h), fun t p hp => (by cases hp),
        fun t r a h => (by cases h), fun x hx => (by cases hx), fun x hx => (by cases hx), fun x hx => (by cases hx)⟩
    · cases h
  | launch =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      unfold World.launched
      dsimp only
      have fed : ChInv ({ w with core := some (Account.initial w.policy) }.feed .launched) :=
        chInv_feed (same { w with core := some (Account.initial w.policy) } rfl rfl rfl rfl) _
      split
      · exact chInv_channelsStarted (by rw [(feed_parts _ _).1]; exact hg) fed
      · exact fed
    · cases h
  | answerAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    have hgrow := chanGrows_setDelivered_listed w.server w.resetChannelDialogs
    have base := chInv_grow hg hg' hgrow cinv
    refine ⟨base.store, base.pushes, base.core, base.plans, base.answers, fun y hy d hd => ?_, base.plain, base.pages⟩
    rcases List.mem_append.mp hy with hy | hy
    · exact base.dialogs y hy d hd
    · simp only [List.mem_singleton] at hy
      subst hy
      exact dialogOk_grow hgrow (dialogOk_resetChannelDialogs hg d hd)
  | answerFirstPages i =>
    -- The batch's pages (M8b): its channels' dialogs held with them, the listed ones marked delivered.
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    have hgrow := chanGrows_setDelivered_listed w.server w.resetChannelDialogs
    have base := chInv_grow hg hg' hgrow cinv
    refine ⟨base.store, base.pushes, base.core, base.plans, base.answers, base.dialogs, base.plain,
      fun y hy d hd => ?_⟩
    rcases List.mem_append.mp hy with hy | hy
    · exact base.pages y hy d hd
    · simp only [List.mem_singleton] at hy
      subst hy
      exact dialogOk_grow hgrow (dialogOk_resetChannelDialogs hg d hd)
  | commitAccountReset i | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    have hst : StoreOk w.server
        (w.store.channels.resetDialogs w.server (((w.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD [])) := by
      apply resetDialogs_storeOk hg cinv.store
      intro d hd
      cases hf : w.chan.resetDialogs.find? (·.1 == x.1) with
      | none => rw [hf] at hd; cases hd
      | some y =>
        rw [hf] at hd
        exact cinv.dialogs y (List.mem_of_find?_eq_some hf) d hd
    have hdl : ∀ y ∈ w.chan.resetDialogs.filter (·.1 != x.1), ∀ d ∈ y.2, DialogOk w.server d :=
      fun y hy d hd => cinv.dialogs y (List.mem_filter.mp hy).1 d hd
    split
    · refine chInv_chFeed_fold_ite ?_ ?_ _ _ _ ?_ ?_
      · first
        | exact hg
        | (split
           · exact hg
           · rw [channelsStarted_server]; exact hg)
      · first
        | exact ⟨hst, cinv.pushes, cinv.core, cinv.plans, cinv.answers, hdl, cinv.plain, cinv.pages⟩
        | (split
           · exact ⟨hst, cinv.pushes, cinv.core, cinv.plans, cinv.answers, hdl, cinv.plain, cinv.pages⟩
           · exact chInv_channelsStarted hg ⟨hst, cinv.pushes, cinv.core, cinv.plans, cinv.answers, hdl, cinv.plain, cinv.pages⟩)
      · intro _ _ _ h; cases h
      · intro _ _ _ _ h; cases h
    · exact ⟨cinv.store, cinv.pushes, cinv.core, cinv.plans, cinv.answers, hdl, cinv.plain, cinv.pages⟩
  | extLaunch | extKill =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      first | (apply chInv_extFeed; exact same _ rfl rfl rfl rfl) | exact same _ rfl rfl rfl rfl
    · cases h
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | commit t p => exact same _ rfl (store_commit_channels _ _) rfl rfl
    | _ => exact same _ rfl rfl rfl rfl
  | extAnswer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      obtain ⟨hs, _⟩ := answerOf_spec hans
      exact same _ hs rfl rfl rfl
    · cases h
  | extFail i | extFire i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl rfl rfl rfl
  | extDeliver i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; apply chInv_extFeed; exact same _ rfl rfl rfl rfl
    · cases h
  | chDuplicatePush i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨push, hp, rfl⟩ := h
    refine ⟨cinv.store, fun x hx => ?_, cinv.core, cinv.plans, cinv.answers, cinv.dialogs, cinv.plain, cinv.pages⟩
    rcases List.mem_append.mp hx with hx | hx
    · exact cinv.pushes x hx
    · simp only [List.mem_singleton] at hx; subst hx; exact cinv.pushes _ (List.mem_of_getElem? hp)
  | chDropPush i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact ⟨cinv.store, fun x hx => cinv.pushes x (mem_eraseIdx hx), cinv.core, cinv.plans, cinv.answers, cinv.dialogs,
      cinv.plain, cinv.pages⟩
  | chFail i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨t, r⟩, _, rfl⟩ := h
    refine ⟨cinv.store, cinv.pushes, cinv.core, cinv.plans, fun t' r' a' hx => ?_, cinv.dialogs, fun x hx => ?_, cinv.pages⟩
    · rcases List.mem_append.mp hx with hx | hx
      · exact cinv.answers t' r' a' hx
      · simp only [List.mem_singleton, Channels.Input.answered.injEq] at hx
        obtain ⟨-, -, rfl⟩ := hx
        intro c hc _
        exact ⟨c, Earlier.refl (hg.each c hc), answerFrom_vacuous (fun _ _ _ _ _ _ h => by cases h)
          (fun _ _ _ _ _ h => by cases h) (fun _ _ _ _ h => by cases h)⟩
    · rcases List.mem_append.mp hx with hx | hx
      · exact cinv.plain x hx
      · simp only [List.mem_singleton] at hx; subst hx; intro g src h; cases h
  | chFire i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    refine ⟨cinv.store, cinv.pushes, cinv.core, cinv.plans, fun t' r' a' hx => ?_, cinv.dialogs, fun x hx => ?_, cinv.pages⟩
    · rcases List.mem_append.mp hx with hx | hx
      · exact cinv.answers t' r' a' hx
      · simp at hx
    · rcases List.mem_append.mp hx with hx | hx
      · exact cinv.plain x hx
      · simp only [List.mem_singleton] at hx; subst hx; intro g src h; cases h
  | chDeliverPush i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨push, hp, rfl⟩ := h
      have hgrow := chanGrows_noteDelivered w.server push.1 push.2.pts
      have hg1 : GoodChannels (w.server.noteDelivered push.1 push.2.pts) := by
        have := hg'; rwa [chFeed_server] at this
      have base := chInv_grow hg hg1 hgrow cinv
      obtain ⟨c, hc, hid, he⟩ := cinv.pushes push (List.mem_of_getElem? hp)
      refine chInv_chFeed ?hg ?inv _ ?hp ?ha
      case hg => exact hg1
      case inv =>
        exact ⟨base.store, fun x hx => base.pushes x (mem_eraseIdx hx), base.core, base.plans, base.answers,
          base.dialogs, base.plain, base.pages⟩
      case hp =>
        intro g src hgs u hu
        simp only [Channels.Input.pushed.injEq] at hgs
        obtain ⟨rfl, -⟩ := hgs
        simp only [Channels.ChannelGroup.records, List.mem_toArray, List.mem_singleton, Array.mem_singleton] at hu
        subst hu
        exact pushed_grow hgrow ⟨c, hc, hid, push.2, he, rfl⟩
      case ha => intro t r a h; cases h
    · cases h
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    have hmem : e ∈ w.chan.effects := List.mem_of_getElem? he
    have plans' : ∀ t p, Channels.Effect.commit t p ∈ w.chan.effects.eraseIdx i → ChPlanOk w.server p :=
      fun t p hp => cinv.plans t p (mem_eraseIdx hp)
    cases e with
    | readState t c =>
      refine ⟨cinv.store, cinv.pushes, cinv.core, plans', fun t' r' a' hx => ?_, cinv.dialogs, fun x hx => ?_, cinv.pages⟩
      · rcases List.mem_append.mp hx with hx | hx
        · exact cinv.answers t' r' a' hx
        · simp at hx
      · rcases List.mem_append.mp hx with hx | hx
        · exact cinv.plain x hx
        · simp only [List.mem_singleton] at hx; subst hx; intro g src h; cases h
    | send t r => exact ⟨cinv.store, cinv.pushes, cinv.core, plans', cinv.answers, cinv.dialogs, cinv.plain, cinv.pages⟩
    | startTimer t d => exact ⟨cinv.store, cinv.pushes, cinv.core, plans', cinv.answers, cinv.dialogs, cinv.plain, cinv.pages⟩
    | commit t p =>
      refine ⟨commit_storeOk hg cinv.store (cinv.plans t p hmem), cinv.pushes, cinv.core, plans',
        fun t' r' a' hx => ?_, cinv.dialogs, fun x hx => ?_, cinv.pages⟩
      · rcases List.mem_append.mp hx with hx | hx
        · exact cinv.answers t' r' a' hx
        · simp at hx
      · rcases List.mem_append.mp hx with hx | hx
        · exact cinv.plain x hx
        · simp only [List.mem_singleton] at hx; subst hx; intro g src h; cases h
    | resetsSettled =>
      show ChInv (World.feed _ _)
      apply chInv_feed
      exact ⟨cinv.store, cinv.pushes, cinv.core, plans', cinv.answers, cinv.dialogs, cinv.plain, cinv.pages⟩
  | chAnswer i =>
    simp only [World.next] at h
    split at h
    · rename_i request hr
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      have hgrow := chanGrows_chAnswerOf hans
      have hg1 : GoodChannels s' := hg'
      have base := chInv_grow hg hg1 hgrow cinv
      refine ⟨base.store, base.pushes, base.core, base.plans, fun t' r' a' hx => ?_, base.dialogs, fun x hx => ?_, base.pages⟩
      · rcases List.mem_append.mp hx with hx | hx
        · exact base.answers t' r' a' hx
        · simp only [List.mem_singleton, Channels.Input.answered.injEq] at hx
          obtain ⟨-, rfl, rfl⟩ := hx
          intro c' hc' hid'
          obtain ⟨c, hc, hid, hm⟩ := hgrow.1 c' hc'
          exact ⟨c, (Earlier.refl (hg.each c hc)).extend hid hm,
            answerFrom_chAnswerOf hg hlim hans hc (hid.trans hid')⟩
      · rcases List.mem_append.mp hx with hx | hx
        · exact base.plain x hx
        · simp only [List.mem_singleton] at hx; subst hx; intro g src h; cases h
    · cases h
  | chDeliver i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨input, hin, rfl⟩ := h
      have hmem := List.mem_of_getElem? hin
      refine chInv_chFeed ?hg ?inv _ ?hp ?ha
      case hg => exact hg
      case inv =>
        exact ⟨cinv.store, cinv.pushes, cinv.core, cinv.plans, fun t r a hx => cinv.answers t r a (mem_eraseIdx hx),
          cinv.dialogs, fun x hx => cinv.plain x (mem_eraseIdx hx), cinv.pages⟩
      case hp => intro g src hgs; exact absurd hgs (cinv.plain input hmem g src)
      case ha => intro t r a hx; subst hx; exact cinv.answers t r a hmem
    · cases h
  | watch c | rejoin c | openChannel c =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      refine chInv_chFeed_plain ?_ ?_ _ ?_ ?_
      · exact hg
      · exact ⟨cinv.store, cinv.pushes, cinv.core, cinv.plans, cinv.answers, cinv.dialogs, cinv.plain, cinv.pages⟩
      · intro g src h; cases h
      · intro t r a h; cases h
    · cases h
  | unwatch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    refine chInv_chFeed_plain ?_ ?_ _ ?_ ?_
    · exact hg
    · exact ⟨cinv.store, cinv.pushes, cinv.core, cinv.plans, cinv.answers, cinv.dialogs, cinv.plain, cinv.pages⟩
    · intro g src h; cases h
    · intro t r a h; cases h
  | leave c =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact ⟨cinv.store, cinv.pushes, cinv.core, cinv.plans, cinv.answers, cinv.dialogs, cinv.plain, cinv.pages⟩
    · cases h

/-! ### Every reachable world has it -/

theorem lookup_map_mem (l : List ChannelState) (c : ChannelState) (hc : c ∈ l) :
    ∃ c' ∈ l, (l.map fun c => (c.id, ({ pts := c.pts, invalidated := none } : Channels.ChannelState))).lookup c.id =
      some { pts := c'.pts, invalidated := none } := by
  induction l with
  | nil => cases hc
  | cons d rest ih =>
    simp only [List.map_cons, List.lookup_cons]
    by_cases hd : c.id = d.id
    · exact ⟨d, List.mem_cons_self .., by simp [hd]⟩
    · have hne : (c.id == d.id) = false := by simpa using hd
      rw [hne]
      rcases List.mem_cons.mp hc with rfl | hc
      · exact absurd rfl hd
      · obtain ⟨c', hc', h⟩ := ih hc
        exact ⟨c', List.mem_cons_of_mem _ hc', h⟩

theorem chInv_initial {shape : Shape} (baseDate : Nat) (limits : Limits) (policy : Account.Policy)
    (ptsTotalLimit : Option Nat) : ChInv (World.initial shape baseDate limits policy ptsTotalLimit) := by
  have hmk : ∀ c ∈ (Server.make shape baseDate).channels, c.pts = 1 ∧ c.log = [] ∧ c.messages = [] := by
    intro c hc
    simp only [Server.make, List.mem_map] at hc
    obtain ⟨_, _, rfl⟩ := hc
    exact ⟨rfl, rfl, rfl⟩
  refine ⟨fun c hc => .inr ?_, fun x hx => (by cases hx), fun core h => (by cases h), fun t p h => (by cases h),
    fun t r a h => (by cases h), fun x hx => (by cases hx), fun x hx => (by cases hx), fun x hx => (by cases hx)⟩
  obtain ⟨c', hc', hl⟩ := lookup_map_mem _ c hc
  refine ⟨_, hl, by rw [(hmk c' hc').1, (hmk c hc).1]; exact Nat.le_refl _, fun id => .inr ⟨fun _ => ?_, fun _ ⟨e, he, _⟩ => ?_⟩⟩
  · show ChannelStore.message {} c.id id = _
    have hf : c.find id = none := by
      rw [ChannelState.find]
      simp [(hmk c hc).2.2]
    simp [ChannelStore.message, hf]
  · rw [(hmk c hc).2.1] at he; cases he

/-- A fresh login's store holds no channel: every one is without a state (M8a). -/
theorem chInv_fresh {shape : Shape} (baseDate : Nat) (limits : Limits) (policy : Account.Policy)
    (ptsTotalLimit : Option Nat) (resetPage : Nat) :
    ChInv (World.fresh shape baseDate limits policy ptsTotalLimit resetPage) :=
  ⟨fun _ _ => .inl ⟨rfl, fun _ => rfl⟩, fun x hx => (by cases hx), fun core h => (by cases h),
    fun t p h => (by cases h), fun t r a h => (by cases h), fun x hx => (by cases hx), fun x hx => (by cases hx),
    fun x hx => (by cases hx)⟩

theorem inv_chInv_of_reachable {w : World} (h : Reachable w) : Inv w ∧ ChInv w := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit hnd _ _ =>
    exact ⟨inv_initial hnd baseDate limits policy ptsTotalLimit, chInv_initial baseDate limits policy ptsTotalLimit⟩
  | fresh shape baseDate limits policy ptsTotalLimit resetPage hnd _ _ =>
    exact ⟨inv_fresh hnd baseDate limits policy ptsTotalLimit resetPage,
      chInv_fresh baseDate limits policy ptsTotalLimit resetPage⟩
  | step hr s ih => exact ⟨inv_step ih.1 s, chInv_step ih.1 ih.2 (tooLongPos_of_reachable hr) s⟩

theorem chInv_of_reachable {w : World} (h : Reachable w) : ChInv w := (inv_chInv_of_reachable h).2

end Proofs

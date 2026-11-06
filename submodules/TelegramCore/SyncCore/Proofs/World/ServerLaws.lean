import Model.World

/-! The model server's laws for a channel-free shape (design section 7's assumptions, proved about `Model.Server`
instead of assumed): the account log covers `(1, pts]` entry by entry; the last entry that touches a message id decides
the server's message; a creation is an id's first touch and a deletion its last; every touched id was created; a
mutation appends exactly its own entry; the account requests' answers leave the server as it was and are never too long
without a `pts_total_limit`.

Everything rests on `Good`, an invariant of every server `ServerReachable` from a channel-free shape
(`good_of_reachable`), proved one mutation at a time: the chats' messages are the account messages the log's last
touches leave (`record`), ids are fresh and held by one chat, and the log's entries keep their order and their story
(created first, deleted last). -/

namespace Proofs

open Model SyncCore

/-- Asking the named channels' resets changes only the store's channel part and the channel machine's world. -/
theorem askNamedResets_eq (w : World) :
    ∃ o cw, w.askNamedResets =
      { w with store := { w.store with channels := { w.store.channels with owed := o } }, chan := cw } := by
  unfold World.askNamedResets
  split
  · exact ⟨w.store.channels.owed, w.chan, rfl⟩
  · dsimp only
    unfold World.chFeed
    split
    · exact ⟨_, _, rfl⟩
    · exact ⟨_, _, rfl⟩

/-- So does a commit's ask. -/
theorem askAfterCommit_eq (w : World) (p : Account.WritePlan Unit) (r : Account.CommitResult Unit) :
    ∃ o cw, w.askAfterCommit p r =
      { w with store := { w.store with channels := { w.store.channels with owed := o } }, chan := cw } := by
  unfold World.askAfterCommit
  split
  · split
    · exact askNamedResets_eq w
    · exact ⟨w.store.channels.owed, w.chan, rfl⟩
  · exact ⟨w.store.channels.owed, w.chan, rfl⟩

theorem askNamedResets_server (w : World) : w.askNamedResets.server = w.server := by
  obtain ⟨o, cw, h⟩ := askNamedResets_eq w; rw [h]

theorem askAfterCommit_server (w : World) (p : Account.WritePlan Unit) (r : Account.CommitResult Unit) :
    (w.askAfterCommit p r).server = w.server := by
  obtain ⟨o, cw, h⟩ := askAfterCommit_eq w p r; rw [h]

theorem askNamedResets_core (w : World) : w.askNamedResets.core = w.core := by
  obtain ⟨o, cw, h⟩ := askNamedResets_eq w; rw [h]

theorem askAfterCommit_core (w : World) (p : Account.WritePlan Unit) (r : Account.CommitResult Unit) :
    (w.askAfterCommit p r).core = w.core := by
  obtain ⟨o, cw, h⟩ := askAfterCommit_eq w p r; rw [h]

theorem store_pts_channels (s : Store) (x : ChannelStore) : ({ s with channels := x } : Store).pts = s.pts := rfl

/-- A performed commit before its ask. -/
def _root_.Model.World.commitMoved (w : World) (t : Token) (p : Account.WritePlan Unit) : World :=
  { w with store := (w.store.commit p).store,
           inbox := w.inbox ++ [Account.Input.committed t (w.store.commit p).result],
           rejections := w.rejections + (match (w.store.commit p).result with | .rejected _ => 1 | _ => 0) }

theorem performEffect_commit_def (w : World) (t : Token) (p : Account.WritePlan Unit) :
    w.performEffect (.commit t p) =
      (w.commitMoved t p).withChannelsOf ((w.commitMoved t p).askAfterCommit p (w.store.commit p).result) := rfl

theorem performEffect_endChain_def (w : World) (t : Token) (ev : Array Unit) :
    w.performEffect (.endChain t ev) =
      { w.withChannelsOf w.askNamedResets with
        inbox := w.inbox ++ [Account.Input.chainEnded t w.askNamedResets.contextPending] } := rfl

/-- A performed commit: the commit, then its ask, which moves only the store's channel part and the channel world. -/
theorem performEffect_commit (w : World) (t : Token) (p : Account.WritePlan Unit) :
    ∃ o cw, w.performEffect (.commit t p) =
      { w.commitMoved t p with store := { (w.store.commit p).store with
          channels := { (w.store.commit p).store.channels with owed := o } }, chan := cw } := by
  obtain ⟨o, cw, h⟩ := askAfterCommit_eq (w.commitMoved t p) p (w.store.commit p).result
  refine ⟨o, cw, ?_⟩
  show (w.commitMoved t p).withChannelsOf ((w.commitMoved t p).askAfterCommit p _) = _
  rw [h]; rfl

/-- A performed chain end: its ask, then the chain's `chainEnded`. -/
theorem performEffect_endChain (w : World) (t : Token) (ev : Array Unit) :
    ∃ b x cw, w.performEffect (.endChain t ev) =
      { w with inbox := w.inbox ++ [Account.Input.chainEnded t b],
               store := { w.store with channels := { w.store.channels with owed := x } }, chan := cw } := by
  unfold World.performEffect World.withChannelsOf; dsimp only
  obtain ⟨x, cw, h⟩ := askNamedResets_eq w
  rw [h]; exact ⟨_, x, cw, rfl⟩

/-- Induction from the end of a list. -/
theorem snoc_induction {α : Type} {P : List α → Prop} (nil : P []) (snoc : ∀ l a, P l → P (l ++ [a])) :
    ∀ l, P l := by
  intro l
  rw [← List.reverse_reverse l]
  induction l.reverse with
  | nil => exact nil
  | cons a t ih => rw [List.reverse_cons]; exact snoc _ a ih

/-- The message the last entry touching `id` leaves, none when no entry does or the last one deletes it. -/
def LogEntry.message? (e : LogEntry) : Option Message :=
  match e.event with
  | .newMessage m | .edit m => some m
  | .delete _ _ => none

def lastMessage (log : List LogEntry) (id : Nat) : Option Message :=
  log.foldl (fun acc e => if e.touches id then LogEntry.message? e else acc) none

theorem lastMessage_append_touch (log : List LogEntry) (e : LogEntry) (id : Nat) (h : e.touches id = true) :
    lastMessage (log ++ [e]) id = LogEntry.message? e := by
  simp [lastMessage, List.foldl_append, h]

theorem lastMessage_append_other (log : List LogEntry) (e : LogEntry) (id : Nat) (h : e.touches id = false) :
    lastMessage (log ++ [e]) id = lastMessage log id := by
  simp [lastMessage, List.foldl_append, h]

theorem foldl_untouched (post : List LogEntry) (id : Nat) (acc : Option Message)
    (h : ∀ e ∈ post, e.touches id = false) :
    post.foldl (fun acc e => if e.touches id then LogEntry.message? e else acc) acc = acc := by
  induction post generalizing acc with
  | nil => rfl
  | cons e rest ih =>
    simp only [List.foldl_cons, h e (List.mem_cons_self ..), Bool.false_eq_true, ↓reduceIte]
    exact ih acc (fun x hx => h x (List.mem_cons_of_mem e hx))

theorem lastMessage_split (pre post : List LogEntry) (e : LogEntry) (id : Nat) (he : e.touches id = true)
    (hpost : ∀ x ∈ post, x.touches id = false) : lastMessage (pre ++ e :: post) id = LogEntry.message? e := by
  unfold lastMessage
  rw [List.foldl_append, List.foldl_cons]
  simp only [he, ↓reduceIte]
  exact foldl_untouched post id _ hpost

theorem exists_touch_of_lastMessage (log : List LogEntry) (id : Nat) (h : lastMessage log id ≠ none) :
    ∃ e ∈ log, e.touches id = true := by
  induction log using snoc_induction with
  | nil => simp [lastMessage] at h
  | snoc log e ih =>
    by_cases ht : e.touches id = true
    · exact ⟨e, by simp, ht⟩
    · have hf : e.touches id = false := by simpa using ht
      rw [lastMessage_append_other log e id hf] at h
      obtain ⟨x, hx, hxt⟩ := ih h
      exact ⟨x, by simp [hx], hxt⟩

theorem lastEffect_eq (log : List LogEntry) (id : Nat) :
    (lastMessage log id).map StoredMessage.ofMessage =
      log.foldl (fun acc e => if e.touches id then (match e.event with
        | .newMessage m | .edit m => some (StoredMessage.ofMessage m)
        | .delete _ _ => none) else acc) none := by
  induction log using snoc_induction with
  | nil => rfl
  | snoc log e ih =>
    rw [List.foldl_append]
    simp only [List.foldl_cons, List.foldl_nil]
    by_cases ht : e.touches id = true
    · rw [lastMessage_append_touch log e id ht]; simp only [ht, ↓reduceIte, LogEntry.message?]
      split <;> rfl
    · have hf : e.touches id = false := by simpa using ht
      rw [lastMessage_append_other log e id hf, ih]; simp [hf]

/-! Primitives on an account chat. -/

theorem takeId_account (s : Server) (c : Peer) (hc : c.isChannel = false) :
    s.takeId c = ({ s with nextAccountId := s.nextAccountId + 1 }, s.nextAccountId) := by
  cases c <;> simp_all [Server.takeId, Peer.isChannel]

theorem append_account (s : Server) (c : Peer) (k : Nat) (ev : LogEvent) (hc : c.isChannel = false) :
    s.append c k ev = ({ s with pts := s.pts + k, accountLog := s.accountLog ++ [⟨s.pts + k, k, ev⟩] },
      ⟨s.pts + k, k, ev⟩) := by
  cases c <;> simp_all [Server.append, Peer.isChannel]


/-! ### The log chain -/

/-- The entries cover `(from, to]` in order, each its own non-empty span. -/
inductive LogChain : Nat → List LogEntry → Nat → Prop
  | nil (p : Nat) : LogChain p [] p
  | cons {p q : Nat} {e : LogEntry} {rest : List LogEntry} :
    0 < e.ptsCount → e.pts = p + e.ptsCount → LogChain e.pts rest q → LogChain p (e :: rest) q

theorem LogChain.bounds {p q : Nat} {log : List LogEntry} (h : LogChain p log q) :
    p ≤ q ∧ ∀ e ∈ log, p < e.pts ∧ e.pts ≤ q := by
  induction h with
  | nil => simp
  | cons hc he _ ih =>
    refine ⟨by omega, ?_⟩
    intro x hx
    rcases List.mem_cons.mp hx with rfl | hx
    · omega
    · have := ih.2 x hx; omega

theorem LogChain.snoc {p q : Nat} {log : List LogEntry} {e : LogEntry} (h : LogChain p log q)
    (hc : 0 < e.ptsCount) (he : e.pts = q + e.ptsCount) : LogChain p (log ++ [e]) e.pts := by
  induction h with
  | nil p => exact .cons hc he (.nil _)
  | cons hc' he' _ ih => exact .cons hc' he' (ih he)

theorem LogChain.split {p q : Nat} {pre post : List LogEntry} {e : LogEntry} (h : LogChain p (pre ++ e :: post) q) :
    (∀ x ∈ pre, x.pts < e.pts) ∧ (∀ x ∈ post, e.pts < x.pts) := by
  induction pre generalizing p with
  | nil =>
    cases h with
    | cons _ _ rest => exact ⟨by simp, fun x hx => (rest.bounds.2 x hx).1⟩
  | cons a pre ih =>
    cases h with
    | cons _ _ rest =>
      obtain ⟨h1, h2⟩ := ih rest
      refine ⟨?_, h2⟩
      intro x hx
      rcases List.mem_cons.mp hx with rfl | hx
      · exact (rest.bounds.2 e (by simp)).1
      · exact h1 x hx

/-- Equal pts, equal entry: the chain's pts strictly increase. -/
theorem LogChain.pts_injective {p q : Nat} {log : List LogEntry} (h : LogChain p log q) {a b : LogEntry}
    (ha : a ∈ log) (hb : b ∈ log) (hp : a.pts = b.pts) : a = b := by
  induction h with
  | nil => simp at ha
  | cons _ _ rest ih =>
    simp only [List.mem_cons] at ha hb
    rcases ha with rfl | ha
    · rcases hb with rfl | hb
      · rfl
      · have := (rest.bounds.2 _ hb).1; omega
    · rcases hb with rfl | hb
      · have := (rest.bounds.2 _ ha).1; omega
      · exact ih ha hb


/-! ### The invariant -/

theorem creates_touches {e : LogEntry} {id : Nat} (h : e.creates id = true) : e.touches id = true := by
  unfold LogEntry.creates at h; unfold LogEntry.touches LogEntry.ids
  split at h <;> simp_all

theorem deletes_touches {e : LogEntry} {id : Nat} (h : e.deletes id = true) : e.touches id = true := by
  unfold LogEntry.deletes at h; unfold LogEntry.touches LogEntry.ids
  split at h <;> simp_all

/-- The log's part of the invariant. -/
structure GoodLog (s : Server) : Prop where
  logFresh : ∀ e ∈ s.accountLog, ∀ id ∈ e.ids, id < s.nextAccountId
  chain : LogChain 1 s.accountLog s.pts
  createdFirst : ∀ e ∈ s.accountLog, ∀ e' ∈ s.accountLog, ∀ id, e.creates id = true → e'.pts < e.pts →
    e'.touches id = false
  deletedLast : ∀ e ∈ s.accountLog, ∀ e' ∈ s.accountLog, ∀ id, e.deletes id = true → e.pts < e'.pts →
    e'.touches id = false
  created : ∀ e ∈ s.accountLog, ∀ id, e.touches id = true → ∃ c ∈ s.accountLog, c.creates id = true ∧ c.pts ≤ e.pts

/-- The invariant of a reachable server, about the account's chats (a channel's are in its record). -/
structure Good (shape : Shape) (s : Server) : Prop extends GoodLog s where
  peers : s.chats.map (·.peer) = shape.accountChats
  noChannels : ∀ st ∈ s.chats, st.peer.isChannel = false
  fresh : ∀ st ∈ s.chats, ∀ m ∈ st.messages, m.id < s.nextAccountId
  unique : ∀ st₁ ∈ s.chats, ∀ st₂ ∈ s.chats, ∀ m₁ ∈ st₁.messages, ∀ m₂ ∈ st₂.messages, m₁.id = m₂.id →
    st₁.peer = st₂.peer
  record : ∀ id, s.accountMessage? id = lastMessage s.accountLog id

/-- A deletion is an id's last touch, so its message is gone. -/
theorem lastMessage_none_of_deleted {s : Server} (g : GoodLog s) {d : LogEntry} {id : Nat}
    (hd : d ∈ s.accountLog) (hdel : d.deletes id = true) : lastMessage s.accountLog id = none := by
  obtain ⟨pre, post, split⟩ := List.append_of_mem hd
  have hpost : ∀ x ∈ post, x.touches id = false := by
    intro x hx
    have hlt := (split ▸ g.chain).split.2 x hx
    exact g.deletedLast d hd x (split ▸ List.mem_append_right pre (List.mem_cons_of_mem d hx)) id hdel hlt
  rw [split, lastMessage_split pre post d id (deletes_touches hdel) hpost]
  unfold LogEntry.deletes at hdel; unfold LogEntry.message?
  split at hdel <;> simp_all

/-- Appending one entry keeps the log's invariant, given what the entry is. -/
theorem goodLog_append {s s' : Server} {e : LogEntry} (g : GoodLog s)
    (hlog : s'.accountLog = s.accountLog ++ [e]) (hpts : s'.pts = e.pts) (hep : e.pts = s.pts + e.ptsCount)
    (hc : 0 < e.ptsCount) (hnext : s.nextAccountId ≤ s'.nextAccountId) (hids : ∀ id ∈ e.ids, id < s'.nextAccountId)
    (hnew : ∀ id, e.creates id = true → ∀ x ∈ s.accountLog, x.touches id = false)
    (hold : ∀ id, e.touches id = true → e.creates id = false → lastMessage s.accountLog id ≠ none) :
    GoodLog s' := by
  have bounds := g.chain.bounds
  have mem : ∀ x, x ∈ s'.accountLog ↔ x ∈ s.accountLog ∨ x = e := by intro x; simp [hlog]
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · intro x hx id hid
    rcases (mem x).mp hx with hx | rfl
    · have := g.logFresh x hx id hid; omega
    · exact hids id hid
  · rw [hlog, hpts]; exact g.chain.snoc hc hep
  · intro x hx y hy id hcr hlt
    rcases (mem x).mp hx with hx | rfl <;> rcases (mem y).mp hy with hy | rfl
    · exact g.createdFirst x hx y hy id hcr hlt
    · have := (bounds.2 x hx).2; omega
    · exact hnew id hcr y hy
    · omega
  · intro x hx y hy id hdel hlt
    rcases (mem x).mp hx with hx | rfl <;> rcases (mem y).mp hy with hy | rfl
    · exact g.deletedLast x hx y hy id hdel hlt
    · cases ht : y.touches id
      · rfl
      · cases hcr : y.creates id
        · exact absurd (lastMessage_none_of_deleted g hx hdel) (hold id ht hcr)
        · exact absurd (deletes_touches hdel) (by simp [hnew id hcr x hx])
    · have := (bounds.2 y hy).2; omega
    · omega
  · intro x hx id ht
    rcases (mem x).mp hx with hx | rfl
    · obtain ⟨c, hc', hcr, hle⟩ := g.created x hx id ht
      exact ⟨c, (mem c).mpr (.inl hc'), hcr, hle⟩
    · cases hcr : x.creates id
      · obtain ⟨y, hy, hyt⟩ := exists_touch_of_lastMessage _ id (hold id ht hcr)
        obtain ⟨c, hc', hccr, hle⟩ := g.created y hy id hyt
        have := (bounds.2 y hy).2
        exact ⟨c, (mem c).mpr (.inl hc'), hccr, by omega⟩
      · exact ⟨x, (mem x).mpr (.inr rfl), hcr, Nat.le_refl _⟩

theorem findSome?_congr {α β : Type} {l : List α} {f g : α → Option β} (h : ∀ x ∈ l, f x = g x) :
    l.findSome? f = l.findSome? g := by
  induction l with
  | nil => rfl
  | cons x rest ih =>
    simp only [List.findSome?_cons, h x (List.mem_cons_self ..)]
    rw [ih (fun y hy => h y (List.mem_cons_of_mem x hy))]

theorem findSome?_of_all {α β : Type} {l : List α} {f : α → Option β} {v : β}
    (h : ∀ x ∈ l, f x = none ∨ f x = some v) (hx : ∃ x ∈ l, f x = some v) : l.findSome? f = some v := by
  induction l with
  | nil => simp at hx
  | cons x rest ih =>
    rw [List.findSome?_cons]
    rcases h x (List.mem_cons_self ..) with hn | hs
    · rw [hn]
      obtain ⟨y, hy, hyv⟩ := hx
      rcases List.mem_cons.mp hy with rfl | hy
      · simp_all
      · exact ih (fun z hz => h z (List.mem_cons_of_mem x hz)) ⟨y, hy, hyv⟩
    · rw [hs]

theorem findSome?_none_of_all {α β : Type} {l : List α} {f : α → Option β} (h : ∀ x ∈ l, f x = none) :
    l.findSome? f = none := by
  induction l with
  | nil => rfl
  | cons x rest ih => rw [List.findSome?_cons, h x (List.mem_cons_self ..)]; exact ih (fun y hy => h y (List.mem_cons_of_mem x hy))

/-- The account messages of a channel-free server: the first chat holding the id. -/
def findIn (st : ChatState) (id : Nat) : Option Message := st.messages.find? (·.id == id)

theorem accountMessage?_eq {s : Server} (h : ∀ st ∈ s.chats, st.peer.isChannel = false) (id : Nat) :
    s.accountMessage? id = s.chats.findSome? (findIn · id) := by
  unfold Server.accountMessage? findIn
  rw [List.filter_eq_self.mpr (by intro st hst; simp [h st hst])]

theorem chat?_account (s : Server) {c : Peer} (hc : c.isChannel = false) :
    s.chat? c = s.chats.find? (·.peer == c) := by
  cases c <;> simp_all [Server.chat?, Peer.isChannel]

theorem chat?_spec {s : Server} {c : Peer} {st : ChatState} (h : s.chat? c = some st) (hc : c.isChannel = false) :
    st ∈ s.chats ∧ st.peer = c := by
  rw [chat?_account s hc] at h
  exact ⟨List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩

theorem updateChat_account (s : Server) {c : Peer} (f : ChatState → ChatState) (hc : c.isChannel = false) :
    s.updateChat c f = { s with chats := s.chats.map fun st => if st.peer == c then f st else st } := by
  cases c <;> simp_all [Server.updateChat, Peer.isChannel]

theorem find?_append_ne (l : List Message) (m : Message) (id : Nat) (h : m.id ≠ id) :
    (l ++ [m]).find? (·.id == id) = l.find? (·.id == id) := by
  rw [List.find?_append]; simp [h]

theorem find?_append_new (l : List Message) (m : Message) (id : Nat) (hl : ∀ x ∈ l, x.id ≠ id) (h : m.id = id) :
    (l ++ [m]).find? (·.id == id) = some m := by
  rw [List.find?_append, List.find?_eq_none.mpr (by intro x hx; simp [hl x hx])]; simp [h]

/-- The message `addMessage` creates. -/
def newMessage (s : Server) (c : Peer) (a : Option Nat) (o : Bool) : Message :=
  { id := s.nextAccountId, chat := c, author := a, outgoing := o,
    date := if s.holdsClock then s.date else s.date + 1, editDate := none }

theorem addMessage_eq (s : Server) (c : Peer) (a : Option Nat) (o : Bool) (hc : c.isChannel = false) :
    s.addMessage c a o =
      ({ s with date := if s.holdsClock then s.date else s.date + 1, nextAccountId := s.nextAccountId + 1,
                chats := s.chats.map (fun st => if st.peer == c then
                  { st with messages := st.messages ++ [newMessage s c a o], clearedTop := none } else st),
                pts := s.pts + 1, accountLog := s.accountLog ++ [⟨s.pts + 1, 1, .newMessage (newMessage s c a o)⟩] },
       some ⟨s.pts + 1, 1, .newMessage (newMessage s c a o)⟩) := by
  unfold Server.addMessage withEntry
  dsimp only
  rw [takeId_account _ c hc]
  dsimp only
  rw [updateChat_account _ _ hc, append_account _ c 1 _ hc]
  rfl


theorem mem_map_chats {l : List ChatState} {c : Peer} {F : ChatState → ChatState} {st' : ChatState}
    (h : st' ∈ l.map (fun st => if st.peer == c then F st else st)) :
    ∃ st ∈ l, st' = if st.peer == c then F st else st := by
  obtain ⟨st, hst, rfl⟩ := List.mem_map.mp h
  exact ⟨st, hst, rfl⟩

theorem peers_map {l : List ChatState} {c : Peer} {F : ChatState → ChatState} (hF : ∀ st, (F st).peer = st.peer) :
    (l.map (fun st => if st.peer == c then F st else st)).map (·.peer) = l.map (·.peer) := by
  rw [List.map_map]
  apply List.map_congr_left
  intro st _
  simp only [Function.comp]
  split <;> simp [hF]

theorem peer_ite {c : Peer} {F : ChatState → ChatState} (hF : ∀ st, (F st).peer = st.peer) (st : ChatState) :
    (if st.peer == c then F st else st).peer = st.peer := by
  split <;> simp [hF]

theorem good_addMessage {shape : Shape} {s : Server} (g : Good shape s) {c : Peer} {st0 : ChatState}
    (hchat : s.chat? c = some st0) (hc : c.isChannel = false) (a : Option Nat) (o : Bool) :
    Good shape (s.addMessage c a o).1 := by
  obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
  rw [addMessage_eq s c a o hc]
  dsimp only
  have hF : ∀ st : ChatState, ({ st with messages := st.messages ++ [newMessage s c a o], clearedTop := none } :
      ChatState).peer = st.peer := fun _ => rfl
  have hnew : (newMessage s c a o).id = s.nextAccountId := rfl
  -- what each chat holds now
  have chatMsgs : ∀ st' ∈ s.chats.map (fun st => if st.peer == c then
      { st with messages := st.messages ++ [newMessage s c a o], clearedTop := none } else st),
      ∃ st ∈ s.chats, st'.peer = st.peer ∧ (∀ x ∈ st'.messages, x ∈ st.messages ∨ (x = newMessage s c a o ∧ st.peer = c)) := by
    intro st' h
    obtain ⟨st, hst, rfl⟩ := mem_map_chats h
    refine ⟨st, hst, peer_ite hF st, ?_⟩
    intro x hx
    by_cases hp : st.peer = c
    · simp only [hp, beq_self_eq_true, ↓reduceIte, List.mem_append, List.mem_singleton] at hx
      rcases hx with hx | rfl
      · exact .inl hx
      · exact .inr ⟨rfl, hp⟩
    · have : (st.peer == c) = false := by simpa using hp
      simp only [this, Bool.false_eq_true, ↓reduceIte] at hx
      exact .inl hx
  refine { toGoodLog := ?_, peers := ?_, noChannels := ?_, fresh := ?_, unique := ?_, record := ?_ }
  · refine goodLog_append g.toGoodLog rfl rfl rfl Nat.zero_lt_one (Nat.le_succ _) ?_ ?_ ?_
    · intro id hid; simp [LogEntry.ids, hnew] at hid; dsimp only; omega
    · intro id hcr x hx
      have hid : id = s.nextAccountId := by simp [LogEntry.creates, hnew] at hcr; omega
      unfold LogEntry.touches
      cases h : x.ids.contains id
      · rfl
      · have := g.logFresh x hx id (by simpa using h); omega
    · intro id ht hcr
      simp [LogEntry.creates, LogEntry.touches, LogEntry.ids] at ht hcr; omega
  · rw [peers_map hF]; exact g.peers
  · intro st' h
    obtain ⟨st, hst, hp, _⟩ := chatMsgs st' h
    rw [hp]; exact g.noChannels st hst
  · intro st' h x hx
    obtain ⟨st, hst, _, hm⟩ := chatMsgs st' h
    dsimp only
    rcases hm x hx with hx | ⟨rfl, _⟩
    · have := g.fresh st hst x hx; omega
    · rw [hnew]; omega
  · intro st₁' h₁ st₂' h₂ x₁ hx₁ x₂ hx₂ hid
    obtain ⟨st₁, hst₁, hp₁, hm₁⟩ := chatMsgs st₁' h₁
    obtain ⟨st₂, hst₂, hp₂, hm₂⟩ := chatMsgs st₂' h₂
    rw [hp₁, hp₂]
    rcases hm₁ x₁ hx₁ with hx₁ | ⟨rfl, hc₁⟩ <;> rcases hm₂ x₂ hx₂ with hx₂ | ⟨rfl, hc₂⟩
    · exact g.unique st₁ hst₁ st₂ hst₂ x₁ hx₁ x₂ hx₂ hid
    · have := g.fresh st₁ hst₁ x₁ hx₁; rw [hid, hnew] at this; omega
    · have := g.fresh st₂ hst₂ x₂ hx₂; rw [← hid, hnew] at this; omega
    · rw [hc₁, hc₂]
  · intro id
    have hnc : ∀ st' ∈ s.chats.map (fun st => if st.peer == c then
        { st with messages := st.messages ++ [newMessage s c a o], clearedTop := none } else st),
        st'.peer.isChannel = false := by
      intro st' h
      obtain ⟨st, hst, hp, _⟩ := chatMsgs st' h
      rw [hp]; exact g.noChannels st hst
    rw [accountMessage?_eq hnc, List.findSome?_map]
    by_cases hid : id = s.nextAccountId
    · subst hid
      rw [lastMessage_append_touch _ _ _ (by simp [LogEntry.touches, LogEntry.ids, hnew])]
      apply findSome?_of_all
      · intro st hst
        simp only [Function.comp, findIn]
        by_cases hp : st.peer = c
        · right
          simp only [hp, beq_self_eq_true, ↓reduceIte]
          exact find?_append_new _ _ _ (fun x hx => by have := g.fresh st hst x hx; omega) hnew
        · left
          have : (st.peer == c) = false := by simpa using hp
          simp only [this, Bool.false_eq_true, ↓reduceIte]
          exact List.find?_eq_none.mpr (fun x hx => by have := g.fresh st hst x hx; simp; omega)
      · refine ⟨st0, hst0, ?_⟩
        simp only [Function.comp, findIn, hpeer0, beq_self_eq_true, ↓reduceIte]
        exact find?_append_new _ _ _ (fun x hx => by have := g.fresh st0 hst0 x hx; omega) hnew
    · rw [lastMessage_append_other _ _ _ (by simp [LogEntry.touches, LogEntry.ids, hnew]; omega), ← g.record id,
        accountMessage?_eq g.noChannels]
      apply findSome?_congr
      intro st _
      simp only [Function.comp, findIn]
      split
      · exact find?_append_ne _ _ _ (by rw [hnew]; omega)
      · rfl

/-- Each new chat corresponds to an old one with its peer, and each of its messages to an old message with its id. -/
def IdPreserving (old new : List ChatState) : Prop :=
  ∀ st' ∈ new, ∃ st ∈ old, st'.peer = st.peer ∧ ∀ x ∈ st'.messages, ∃ m ∈ st.messages, x.id = m.id

theorem fresh_of_idPreserving {old new : List ChatState} {n n' : Nat} (h : IdPreserving old new) (hn : n ≤ n')
    (fresh : ∀ st ∈ old, ∀ m ∈ st.messages, m.id < n) : ∀ st ∈ new, ∀ m ∈ st.messages, m.id < n' := by
  intro st' hst' x hx
  obtain ⟨st, hst, _, hm⟩ := h st' hst'
  obtain ⟨m, hm, hid⟩ := hm x hx
  have := fresh st hst m hm; omega

theorem unique_of_idPreserving {old new : List ChatState} (h : IdPreserving old new)
    (unique : ∀ st₁ ∈ old, ∀ st₂ ∈ old, ∀ m₁ ∈ st₁.messages, ∀ m₂ ∈ st₂.messages, m₁.id = m₂.id → st₁.peer = st₂.peer) :
    ∀ st₁ ∈ new, ∀ st₂ ∈ new, ∀ m₁ ∈ st₁.messages, ∀ m₂ ∈ st₂.messages, m₁.id = m₂.id → st₁.peer = st₂.peer := by
  intro st₁' h₁ st₂' h₂ x₁ hx₁ x₂ hx₂ hid
  obtain ⟨st₁, hst₁, hp₁, hm₁⟩ := h st₁' h₁
  obtain ⟨st₂, hst₂, hp₂, hm₂⟩ := h st₂' h₂
  obtain ⟨m₁, hm₁, hid₁⟩ := hm₁ x₁ hx₁
  obtain ⟨m₂, hm₂, hid₂⟩ := hm₂ x₂ hx₂
  rw [hp₁, hp₂]
  exact unique st₁ hst₁ st₂ hst₂ m₁ hm₁ m₂ hm₂ (by omega)

theorem noChannels_of_idPreserving {old new : List ChatState} (h : IdPreserving old new)
    (noChannels : ∀ st ∈ old, st.peer.isChannel = false) : ∀ st ∈ new, st.peer.isChannel = false := by
  intro st' hst'
  obtain ⟨st, hst, hp, _⟩ := h st' hst'
  rw [hp]; exact noChannels st hst

theorem findSome?_ne_none {α β : Type} {l : List α} {f : α → Option β} {x : α} (hx : x ∈ l) (h : f x ≠ none) :
    l.findSome? f ≠ none := by
  induction l with
  | nil => simp at hx
  | cons y rest ih =>
    rw [List.findSome?_cons]
    cases hy : f y with
    | some _ => simp
    | none =>
      rcases List.mem_cons.mp hx with rfl | hx
      · exact absurd hy h
      · exact ih hx

/-- A message held by a chat of the server is its account message `id`'s. -/
theorem accountMessage?_ne_none {shape : Shape} {s : Server} (g : Good shape s) {st : ChatState} {m : Message}
    (hst : st ∈ s.chats) (hm : m ∈ st.messages) : s.accountMessage? m.id ≠ none := by
  rw [accountMessage?_eq g.noChannels]
  refine findSome?_ne_none hst ?_
  unfold findIn
  intro h
  have := List.find?_eq_none.mp h m hm
  simp at this

/-- A message other chats cannot hold. -/
theorem findIn_other {shape : Shape} {s : Server} (g : Good shape s) {st₀ st : ChatState} {m : Message}
    (h₀ : st₀ ∈ s.chats) (hm : m ∈ st₀.messages) (hst : st ∈ s.chats) (hp : st.peer ≠ st₀.peer) :
    findIn st m.id = none := by
  unfold findIn
  apply List.find?_eq_none.mpr
  intro x hx heq
  have := g.unique st hst st₀ h₀ x hx m hm (by simpa using heq)
  exact hp this

theorem message?_spec {s : Server} {c : Peer} {id : Nat} {m : Message} (h : s.message? c id = some m) :
    ∃ st, s.chat? c = some st ∧ m ∈ st.messages ∧ m.id = id := by
  unfold Server.message? Server.messagesOf at h
  split at h
  · rename_i st hst
    exact ⟨st, hst, List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩
  · simp at h

def editedOf (s : Server) (message : Message) : Message := { message with editDate := some (s.date + 1) }

def replaceIn (id : Nat) (r : Message) (st : ChatState) : ChatState :=
  { st with messages := st.messages.map fun (m : Message) => if m.id == id then r else m }

theorem edit_eq (s : Server) (c : Peer) (id : Nat) (message : Message) (hm : s.message? c id = some message)
    (hc : c.isChannel = false) :
    s.edit c id =
      ({ s with date := s.date + 1,
                chats := s.chats.map (fun st => if st.peer == c then replaceIn id (editedOf s message) st else st),
                pts := s.pts + 1, accountLog := s.accountLog ++ [⟨s.pts + 1, 1, .edit (editedOf s message)⟩] },
       some ⟨s.pts + 1, 1, .edit (editedOf s message)⟩) := by
  unfold Server.edit
  rw [hm]
  dsimp only
  unfold withEntry
  rw [updateChat_account _ _ hc, append_account _ c 1 _ hc]
  rfl

/-- Replacing the messages with `id` by `r` (of that id) keeps every id. -/
theorem find?_replace_map (l : List Message) (id id' : Nat) (r : Message) (hr : r.id = id) :
    (l.map fun (m : Message) => if m.id == id then r else m).find? (·.id == id') =
      (l.find? (·.id == id')).map (fun (m : Message) => if m.id == id then r else m) := by
  rw [List.find?_map]
  have : ((fun (x : Message) => x.id == id') ∘ fun (m : Message) => if m.id == id then r else m) =
      (fun (x : Message) => x.id == id') := by
    funext x
    simp only [Function.comp]
    split <;> simp_all
  rw [this]

theorem find?_replace_same (l : List Message) (id : Nat) (r : Message) (hr : r.id = id) :
    (l.map fun (m : Message) => if m.id == id then r else m).find? (·.id == id) =
      (l.find? (·.id == id)).map (fun _ => r) := by
  rw [find?_replace_map l id id r hr]
  cases h : l.find? (·.id == id) with
  | none => rfl
  | some m =>
    have := List.find?_some h
    simp_all

theorem find?_replace_other (l : List Message) (id id' : Nat) (r : Message) (hr : r.id = id) (hne : id' ≠ id) :
    (l.map fun (m : Message) => if m.id == id then r else m).find? (·.id == id') = l.find? (·.id == id') := by
  rw [find?_replace_map l id id' r hr]
  cases h : l.find? (·.id == id') with
  | none => rfl
  | some m =>
    have := List.find?_some h
    have : m.id ≠ id := by simp at this; omega
    simp [this]

theorem good_edit {shape : Shape} {s : Server} (g : Good shape s) {c : Peer} {id : Nat} {message : Message}
    (hm : s.message? c id = some message) (hc : c.isChannel = false) : Good shape (s.edit c id).1 := by
  obtain ⟨st0, hchat, hm0, hid0⟩ := message?_spec hm
  obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
  have hr : (editedOf s message).id = id := hid0
  rw [edit_eq s c id message hm hc]
  dsimp only
  have hF : ∀ st, (replaceIn id (editedOf s message) st).peer = st.peer := fun _ => rfl
  have idp : IdPreserving s.chats (s.chats.map fun st => if st.peer == c then replaceIn id (editedOf s message) st else st) := by
    intro st' h
    obtain ⟨st, hst, rfl⟩ := mem_map_chats h
    refine ⟨st, hst, peer_ite hF st, ?_⟩
    intro x hx
    split at hx
    · obtain ⟨m, hm, rfl⟩ := List.mem_map.mp hx
      refine ⟨m, hm, ?_⟩
      split <;> simp_all
    · exact ⟨x, hx, rfl⟩
  have exists0 : s.accountMessage? id ≠ none := hid0 ▸ accountMessage?_ne_none g hst0 hm0
  refine { toGoodLog := ?_, peers := ?_, noChannels := noChannels_of_idPreserving idp g.noChannels,
           fresh := fresh_of_idPreserving idp (Nat.le_refl _) g.fresh, unique := unique_of_idPreserving idp g.unique,
           record := ?_ }
  · refine goodLog_append g.toGoodLog rfl rfl rfl Nat.zero_lt_one (Nat.le_refl _) ?_ ?_ ?_
    · intro x hx
      simp [LogEntry.ids, hr] at hx
      subst hx
      exact hid0 ▸ g.fresh st0 hst0 message hm0
    · intro x hcr; simp [LogEntry.creates] at hcr
    · intro x ht _
      have hx : x = id := by simp [LogEntry.touches, LogEntry.ids, hr] at ht; omega
      rw [hx, ← g.record]; exact exists0
  · rw [peers_map hF]; exact g.peers
  · intro id'
    rw [accountMessage?_eq (noChannels_of_idPreserving idp g.noChannels), List.findSome?_map]
    by_cases hid : id' = id
    · rw [hid]
      rw [lastMessage_append_touch _ _ _ (by simp [LogEntry.touches, LogEntry.ids, hr])]
      simp only [LogEntry.message?]
      apply findSome?_of_all
      · intro st hst
        simp only [Function.comp, findIn]
        by_cases hp : st.peer = c
        · simp only [hp, beq_self_eq_true, ↓reduceIte, replaceIn]
          rw [find?_replace_same _ _ _ hr]
          cases st.messages.find? (·.id == id) <;> simp
        · left
          have : (st.peer == c) = false := by simpa using hp
          simp only [this, Bool.false_eq_true, ↓reduceIte]
          have := findIn_other g hst0 hm0 hst (by rw [hpeer0]; exact hp)
          rwa [hid0] at this
      · refine ⟨st0, hst0, ?_⟩
        simp only [Function.comp, findIn, hpeer0, beq_self_eq_true, ↓reduceIte, replaceIn]
        rw [find?_replace_same _ _ _ hr]
        cases h : st0.messages.find? (·.id == id) with
        | none => exact absurd (List.find?_eq_none.mp h message hm0) (by simp [hid0])
        | some _ => rfl
    · rw [lastMessage_append_other _ _ _ (by simp [LogEntry.touches, LogEntry.ids, hr]; omega), ← g.record id',
        accountMessage?_eq g.noChannels]
      apply findSome?_congr
      intro st _
      simp only [Function.comp, findIn]
      split
      · exact find?_replace_other _ _ _ _ hr hid
      · rfl

def filterOut (ids : List Nat) (st : ChatState) : ChatState :=
  { st with messages := st.messages.filter fun (m : Message) => !ids.contains m.id }

/-- The deletion's precondition (`Server.delete`): ids, none twice, each existing. -/
def deleteRefused (s : Server) (c : Peer) (ids : Array Nat) : Bool :=
  ids.toList.isEmpty || ids.toList.eraseDups.length != ids.toList.length ||
    ids.toList.any (fun id => (s.message? c id).isNone)

theorem delete_refused (s : Server) (c : Peer) (ids : Array Nat) (h : deleteRefused s c ids = true) :
    s.delete c ids = (s, none) := by
  unfold Server.delete; unfold deleteRefused at h; simp only [h, ↓reduceIte]

theorem delete_eq (s : Server) (c : Peer) (ids : Array Nat) (h : deleteRefused s c ids = false)
    (hc : c.isChannel = false) :
    s.delete c ids =
      ({ s with chats := s.chats.map (fun st => if st.peer == c then filterOut ids.toList st else st),
                pts := s.pts + ids.size, accountLog := s.accountLog ++ [⟨s.pts + ids.size, ids.size, .delete c ids⟩] },
       some ⟨s.pts + ids.size, ids.size, .delete c ids⟩) := by
  unfold Server.delete; unfold deleteRefused at h
  simp only [h, Bool.false_eq_true, ↓reduceIte]
  unfold withEntry
  rw [updateChat_account _ _ hc, append_account _ c _ _ hc]
  rfl

theorem find?_filter_keep (l : List Message) (ids : List Nat) (x : Nat) (h : ids.contains x = false) :
    (l.filter fun (m : Message) => !ids.contains m.id).find? (·.id == x) = l.find? (·.id == x) := by
  induction l with
  | nil => rfl
  | cons m rest ih =>
    simp only [List.filter_cons]
    by_cases hm : m.id = x
    · have : (!ids.contains m.id) = true := by rw [hm, h]; rfl
      simp only [this, ↓reduceIte, List.find?_cons]
      simp [hm]
    · split
      · simp only [List.find?_cons]; rw [ih]
      · simp only [List.find?_cons]
        have : (m.id == x) = false := by simpa using hm
        simp only [this]; exact ih

theorem find?_filter_drop (l : List Message) (ids : List Nat) (x : Nat) (h : ids.contains x = true) :
    (l.filter fun (m : Message) => !ids.contains m.id).find? (·.id == x) = none := by
  apply List.find?_eq_none.mpr
  intro m hm heq
  have hk := (List.mem_filter.mp hm).2
  have : m.id = x := by simpa using heq
  rw [this, h] at hk
  simp at hk

theorem good_delete {shape : Shape} {s : Server} (g : Good shape s) (c : Peer) (hc : c.isChannel = false)
    (ids : Array Nat) : Good shape (s.delete c ids).1 := by
  cases hr : deleteRefused s c ids
  · -- every id exists in the chat
    have hne : ids.toList ≠ [] := by
      intro h; unfold deleteRefused at hr; simp [h] at hr
    have hexists : ∀ x ∈ ids.toList, ∃ m, s.message? c x = some m := by
      intro x hx
      unfold deleteRefused at hr
      simp only [Bool.or_eq_false_iff, List.any_eq_false] at hr
      have := hr.2 x hx
      cases h : s.message? c x with
      | none => simp [h] at this
      | some m => exact ⟨m, rfl⟩
    obtain ⟨x0, hx0⟩ := List.exists_mem_of_ne_nil _ hne
    obtain ⟨m0, hm0⟩ := hexists x0 hx0
    obtain ⟨st0, hchat, hm0', _⟩ := message?_spec hm0
    obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
    have inChat : ∀ x ∈ ids.toList, ∃ m ∈ st0.messages, m.id = x := by
      intro x hx
      obtain ⟨m, hm⟩ := hexists x hx
      obtain ⟨st, hchat', hm', hid⟩ := message?_spec hm
      rw [hchat] at hchat'; cases hchat'
      exact ⟨m, hm', hid⟩
    rw [delete_eq s c ids hr hc]
    dsimp only
    have hF : ∀ st, (filterOut ids.toList st).peer = st.peer := fun _ => rfl
    have idp : IdPreserving s.chats (s.chats.map fun st => if st.peer == c then filterOut ids.toList st else st) := by
      intro st' h
      obtain ⟨st, hst, rfl⟩ := mem_map_chats h
      refine ⟨st, hst, peer_ite hF st, ?_⟩
      intro x hx
      split at hx
      · exact ⟨x, (List.mem_filter.mp hx).1, rfl⟩
      · exact ⟨x, hx, rfl⟩
    refine { toGoodLog := ?_, peers := ?_, noChannels := noChannels_of_idPreserving idp g.noChannels,
             fresh := fresh_of_idPreserving idp (Nat.le_refl _) g.fresh, unique := unique_of_idPreserving idp g.unique,
             record := ?_ }
    · refine goodLog_append g.toGoodLog rfl rfl rfl ?_ (Nat.le_refl _) ?_ ?_ ?_
      · show 0 < ids.size
        rw [← Array.length_toList]; exact List.length_pos_iff.mpr hne
      · intro x hx
        simp only [LogEntry.ids] at hx
        obtain ⟨m, hm, hid⟩ := inChat x hx
        rw [← hid]; exact g.fresh st0 hst0 m hm
      · intro x hcr; simp [LogEntry.creates] at hcr
      · intro x ht _
        have hx : x ∈ ids.toList := by simpa [LogEntry.touches, LogEntry.ids] using ht
        obtain ⟨m, hm, hid⟩ := inChat x hx
        rw [← g.record, ← hid]; exact accountMessage?_ne_none g hst0 hm
    · rw [peers_map hF]; exact g.peers
    · intro x
      rw [accountMessage?_eq (noChannels_of_idPreserving idp g.noChannels), List.findSome?_map]
      by_cases hx : ids.toList.contains x = true
      · rw [lastMessage_append_touch _ _ _ (by simpa [LogEntry.touches, LogEntry.ids] using hx)]
        simp only [LogEntry.message?]
        apply findSome?_none_of_all
        intro st hst
        simp only [Function.comp, findIn]
        by_cases hp : st.peer = c
        · simp only [hp, beq_self_eq_true, ↓reduceIte, filterOut]
          exact find?_filter_drop _ _ _ hx
        · have : (st.peer == c) = false := by simpa using hp
          simp only [this, Bool.false_eq_true, ↓reduceIte]
          obtain ⟨m, hm, hid⟩ := inChat x (by simpa using hx)
          have := findIn_other g hst0 hm hst (by rw [hpeer0]; exact hp)
          rwa [hid] at this
      · have hxf : ids.toList.contains x = false := by simpa using hx
        rw [lastMessage_append_other _ _ _ (by simpa [LogEntry.touches, LogEntry.ids] using hxf), ← g.record x,
          accountMessage?_eq g.noChannels]
        apply findSome?_congr
        intro st _
        simp only [Function.comp, findIn]
        split
        · exact find?_filter_keep _ _ _ hxf
        · rfl
  · rw [delete_refused s c ids hr]; exact g

/-- A chat update that keeps peers and messages keeps the invariant. -/
theorem good_updateChat_meta {shape : Shape} {s : Server} (g : Good shape s) (c : Peer) (hc : c.isChannel = false)
    (F : ChatState → ChatState) (hp : ∀ st, (F st).peer = st.peer) (hm : ∀ st, (F st).messages = st.messages) :
    Good shape (s.updateChat c F) := by
  rw [updateChat_account _ _ hc]
  have same : ∀ st : ChatState, (if st.peer == c then F st else st).messages = st.messages := by
    intro st; split <;> simp [hm]
  have idp : IdPreserving s.chats (s.chats.map fun st => if st.peer == c then F st else st) := by
    intro st' h
    obtain ⟨st, hst, rfl⟩ := mem_map_chats h
    exact ⟨st, hst, peer_ite hp st, fun x hx => ⟨x, by rw [same] at hx; exact hx, rfl⟩⟩
  refine { toGoodLog := ⟨g.logFresh, g.chain, g.createdFirst, g.deletedLast, g.created⟩, peers := ?_,
           noChannels := noChannels_of_idPreserving idp g.noChannels,
           fresh := fresh_of_idPreserving idp (Nat.le_refl _) g.fresh, unique := unique_of_idPreserving idp g.unique,
           record := ?_ }
  · show (s.chats.map _).map _ = _
    rw [peers_map hp]; exact g.peers
  · intro id
    rw [accountMessage?_eq (noChannels_of_idPreserving idp g.noChannels)]
    show (s.chats.map _).findSome? _ = lastMessage s.accountLog id
    rw [List.findSome?_map, ← g.record id, accountMessage?_eq g.noChannels]
    apply findSome?_congr
    intro st _
    simp only [Function.comp, findIn, same]

theorem good_clearHistory {shape : Shape} {s : Server} (g : Good shape s) (c : Peer) :
    Good shape (s.clearHistory c).1 := by
  unfold Server.clearHistory
  split
  · exact g
  · rename_i hc
    have hc : c.isChannel = false := by simpa using hc
    split
    · exact g
    · dsimp only
      exact good_updateChat_meta (good_delete g c hc _) c hc _ (fun _ => rfl) (fun _ => rfl)

/-! ### Channels leave the account's view

A channel's message, edit or deletion and a delivery mark change the clock and the channel's record only:
`Server.chats` holds the account's chats, and a channel's entry goes to its own log. -/

/-- What every account law reads of a server: its chats, the account's log, pts and ids, and the shape. -/
structure AcctSame (s s' : Server) : Prop where
  chats : s'.chats = s.chats
  log : s'.accountLog = s.accountLog
  pts : s'.pts = s.pts
  next : s'.nextAccountId = s.nextAccountId
  shape : s'.shape = s.shape
  qts : s'.qts = s.qts
  seq : s'.seq = s.seq

theorem AcctSame.accountMessage? {s s' : Server} (h : AcctSame s s') (id : Nat) :
    s'.accountMessage? id = s.accountMessage? id := by
  unfold Server.accountMessage?; rw [h.chats]

theorem good_acctSame {shape : Shape} {s s' : Server} (g : Good shape s) (h : AcctSame s s') : Good shape s' :=
  { toGoodLog := ⟨h.log ▸ h.next ▸ g.logFresh, h.log ▸ h.pts ▸ g.chain, h.log ▸ g.createdFirst,
                  h.log ▸ g.deletedLast, h.log ▸ g.created⟩,
    peers := h.chats ▸ g.peers, noChannels := h.chats ▸ g.noChannels, fresh := h.chats ▸ h.next ▸ g.fresh,
    unique := h.chats ▸ g.unique, record := fun id => by rw [h.accountMessage? id, h.log]; exact g.record id }

theorem AcctSame.refl (s : Server) : AcctSame s s := ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem AcctSame.trans {a b c : Server} (h1 : AcctSame a b) (h2 : AcctSame b c) : AcctSame a c :=
  ⟨h2.chats.trans h1.chats, h2.log.trans h1.log, h2.pts.trans h1.pts, h2.next.trans h1.next, h2.shape.trans h1.shape,
    h2.qts.trans h1.qts, h2.seq.trans h1.seq⟩

theorem acctSame_updateChannel (s : Server) (id : Nat) (f : ChannelState → ChannelState) :
    AcctSame s (s.updateChannel id f) := ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem acctSame_setDelivered (s : Server) (c p : Nat) : AcctSame s (s.setDelivered c p) := ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem acctSame_noteDelivered (s : Server) (c p : Nat) : AcctSame s (s.noteDelivered c p) := ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem acctSame_addMessage_channel (s : Server) (id : Nat) (a : Option Nat) (o : Bool) :
    AcctSame s (s.addMessage (.channel id) a o).1 := by
  unfold Server.addMessage withEntry
  exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem acctSame_receive_channel (s : Server) (id : Nat) (u : Option Nat) :
    AcctSame s (s.receive (.channel id) u).1 := by
  unfold Server.receive
  split
  · exact AcctSame.refl s
  · exact acctSame_addMessage_channel s id _ _

theorem acctSame_send_channel (s : Server) (id : Nat) : AcctSame s (s.sendFromOtherDevice (.channel id)).1 := by
  unfold Server.sendFromOtherDevice
  split
  · exact AcctSame.refl s
  · split
    · exact acctSame_receive_channel s id none
    · exact acctSame_addMessage_channel s id _ _

theorem acctSame_edit_channel (s : Server) (id m : Nat) : AcctSame s (s.edit (.channel id) m).1 := by
  unfold Server.edit
  split
  · exact AcctSame.refl s
  · unfold withEntry; exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem acctSame_delete_channel (s : Server) (id : Nat) (ids : Array Nat) : AcctSame s (s.delete (.channel id) ids).1 := by
  unfold Server.delete
  dsimp only
  split
  · exact AcctSame.refl s
  · unfold withEntry; exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem acctSame_clearHistory_channel (s : Server) (id : Nat) : AcctSame s (s.clearHistory (.channel id)).1 := by
  unfold Server.clearHistory; exact AcctSame.refl s

theorem Mutation.chat_account {m : Mutation} (hm : m.isChannel = false) {c : Peer} (h : m.chat? = some c) :
    c.isChannel = false := by
  simp [Mutation.isChannel, h] at hm; exact hm

theorem acctSame_mutate_channel (s : Server) {m : Mutation} (hm : m.isChannel = true) :
    AcctSame s (s.mutate m).1 := by
  cases m with
  | receive c u => cases c <;> simp_all [Mutation.isChannel, Mutation.chat?, Peer.isChannel] <;> exact acctSame_receive_channel s _ u
  | sendFromOtherDevice c => cases c <;> simp_all [Mutation.isChannel, Mutation.chat?, Peer.isChannel] <;> exact acctSame_send_channel s _
  | edit c i => cases c <;> simp_all [Mutation.isChannel, Mutation.chat?, Peer.isChannel] <;> exact acctSame_edit_channel s _ i
  | delete c ids => cases c <;> simp_all [Mutation.isChannel, Mutation.chat?, Peer.isChannel] <;> exact acctSame_delete_channel s _ ids
  | clearHistory c => cases c <;> simp_all [Mutation.isChannel, Mutation.chat?, Peer.isChannel] <;> exact acctSame_clearHistory_channel s _
  | holdClock _ => simp [Mutation.isChannel, Mutation.chat?] at hm

theorem good_receive {shape : Shape} {s : Server} (g : Good shape s) (c : Peer) (hc : c.isChannel = false)
    (fromUser : Option Nat) : Good shape (s.receive c fromUser).1 := by
  unfold Server.receive
  split
  · exact g
  · rename_i h
    cases hchat : s.chat? c with
    | none => simp [hchat] at h
    | some st0 => exact good_addMessage g hchat hc _ _

theorem good_sendFromOtherDevice {shape : Shape} {s : Server} (g : Good shape s) (c : Peer) (hc : c.isChannel = false) :
    Good shape (s.sendFromOtherDevice c).1 := by
  unfold Server.sendFromOtherDevice
  split
  · exact g
  · split
    · exact good_receive g c hc none
    · rename_i h _
      cases hchat : s.chat? c with
      | none => simp [hchat] at h
      | some st0 => exact good_addMessage g hchat hc _ _

theorem good_holdClock {shape : Shape} {s : Server} (g : Good shape s) (holds : Bool) :
    Good shape (s.setHoldsClock holds) :=
  { toGoodLog := ⟨g.logFresh, g.chain, g.createdFirst, g.deletedLast, g.created⟩, peers := g.peers,
    noChannels := g.noChannels, fresh := g.fresh, unique := g.unique, record := g.record }

theorem good_mutate {shape : Shape} {s : Server} (g : Good shape s) (m : Mutation) : Good shape (s.mutate m).1 := by
  cases hmc : m.isChannel
  · cases m with
    | receive c fromUser =>
      exact good_receive g c (by simpa [Mutation.isChannel, Mutation.chat?] using hmc) fromUser
    | sendFromOtherDevice c => exact good_sendFromOtherDevice g c (by simpa [Mutation.isChannel, Mutation.chat?] using hmc)
    | edit c id =>
      show Good shape (s.edit c id).1
      cases hm : s.message? c id with
      | none => unfold Server.edit; rw [hm]; exact g
      | some message => exact good_edit g hm (by simpa [Mutation.isChannel, Mutation.chat?] using hmc)
    | delete c ids => exact good_delete g c (by simpa [Mutation.isChannel, Mutation.chat?] using hmc) ids
    | clearHistory c => exact good_clearHistory g c
    | holdClock holds => exact good_holdClock g holds
  · exact good_acctSame g (acctSame_mutate_channel s hmc)

theorem good_make (shape : Shape) (d : Nat) : Good shape (Server.make shape d) := by
  have hpeers : ∀ p ∈ shape.accountChats, p.isChannel = false := by
    intro p hp
    unfold Shape.accountChats at hp
    simp only [List.mem_append, List.mem_map] at hp
    rcases hp with ⟨_, _, rfl⟩ | ⟨_, _, rfl⟩ <;> rfl
  refine { toGoodLog := ⟨by simp [Server.make], .nil 1, by simp [Server.make], by simp [Server.make],
             by simp [Server.make]⟩, peers := ?_, noChannels := ?_, fresh := ?_, unique := ?_, record := ?_ }
  · show (shape.accountChats.map _).map _ = _
    rw [List.map_map]
    conv => rhs; rw [← List.map_id shape.accountChats]
    apply List.map_congr_left
    intro p _
    rfl
  · intro st hst
    simp only [Server.make, List.mem_map] at hst
    obtain ⟨p, hp, rfl⟩ := hst
    exact hpeers p hp
  · intro st hst m hm
    simp only [Server.make, List.mem_map] at hst
    obtain ⟨p, _, rfl⟩ := hst
    simp at hm
  · intro st₁ h₁ _ _ m₁ hm₁
    simp only [Server.make, List.mem_map] at h₁
    obtain ⟨p, _, rfl⟩ := h₁
    simp at hm₁
  · intro id
    unfold Server.accountMessage?
    apply findSome?_none_of_all
    intro st hst
    simp only [Server.make, List.mem_filter, List.mem_map] at hst
    obtain ⟨⟨p, _, rfl⟩, _⟩ := hst
    rfl

theorem good_of_reachable {shape : Shape} {s : Server} (h : ServerReachable shape s) : Good shape s := by
  induction h with
  | make d => exact good_make shape d
  | mutate m _ ih => exact good_mutate ih m
  | setDelivered c p _ ih => exact good_acctSame ih (acctSame_setDelivered _ c p)
  | noteDelivered c p _ ih => exact good_acctSame ih (acctSame_noteDelivered _ c p)

theorem addMessage_log {s : Server} (c : Peer) (a : Option Nat) (o : Bool) (hc : c.isChannel = false) :
    (s.addMessage c a o).1.accountLog = s.accountLog ++ (s.addMessage c a o).2.toList := by
  rw [addMessage_eq s c a o hc]; rfl

theorem delete_log {s : Server} (c : Peer) (hc : c.isChannel = false) (ids : Array Nat) :
    (s.delete c ids).1.accountLog = s.accountLog ++ (s.delete c ids).2.toList := by
  cases hr : deleteRefused s c ids
  · rw [delete_eq s c ids hr hc]; rfl
  · rw [delete_refused s c ids hr]; simp

/-- What a mutation appends to the account log: its entry for an account chat, nothing for a channel's (its entry goes
to the channel's log). -/
def _root_.Model.Mutation.accountEntry (s : Server) (m : Mutation) : List LogEntry :=
  if m.isChannel then [] else (s.mutate m).2.toList

theorem mutate_log {s : Server} (m : Mutation) :
    (s.mutate m).1.accountLog = s.accountLog ++ m.accountEntry s := by
  unfold Mutation.accountEntry
  cases hmc : m.isChannel
  · simp only [Bool.false_eq_true, ↓reduceIte]
    have hc : ∀ c, m.chat? = some c → c.isChannel = false := by
      intro c h; simp [Mutation.isChannel, h] at hmc; exact hmc
    cases m with
    | receive c fromUser =>
      have hc := hc c rfl
      show (s.receive c fromUser).1.accountLog = _ ++ (s.receive c fromUser).2.toList
      unfold Server.receive
      split
      · simp
      · exact addMessage_log c _ _ hc
    | sendFromOtherDevice c =>
      have hc := hc c rfl
      show (s.sendFromOtherDevice c).1.accountLog = _ ++ (s.sendFromOtherDevice c).2.toList
      unfold Server.sendFromOtherDevice
      split
      · simp
      · split
        · unfold Server.receive
          split
          · simp
          · exact addMessage_log c _ _ hc
        · exact addMessage_log c _ _ hc
    | edit c id =>
      have hc := hc c rfl
      show (s.edit c id).1.accountLog = _ ++ (s.edit c id).2.toList
      cases hm : s.message? c id with
      | none => unfold Server.edit; rw [hm]; simp
      | some message => rw [edit_eq s c id message hm hc]; rfl
    | delete c ids => exact delete_log c (hc c rfl) ids
    | clearHistory c =>
      show (s.clearHistory c).1.accountLog = _ ++ (s.clearHistory c).2.toList
      unfold Server.clearHistory
      split
      · simp
      · split
        · simp
        · dsimp only
          rw [updateChat_account _ _ (hc c rfl)]
          exact delete_log c (hc c rfl) _
    | holdClock holds => simp [Server.mutate, Server.setHoldsClock]
  · simp only [↓reduceIte, List.append_nil]; exact (acctSame_mutate_channel s hmc).log

/-! ### The laws -/

/-- What an entry leaves message `id` as, when it touches it. -/
def _root_.Model.LogEntry.effect (e : LogEntry) : Option StoredMessage :=
  match e.event with
  | .newMessage m | .edit m => some (StoredMessage.ofMessage m)
  | .delete _ _ => none

/-- The last entry touching `id` decides; none when no entry does. -/
def lastEffect (log : List LogEntry) (id : Nat) : Option StoredMessage :=
  log.foldl (fun acc e => if e.touches id then e.effect else acc) none

theorem lastMessage_map_eq (log : List LogEntry) (id : Nat) :
    (lastMessage log id).map StoredMessage.ofMessage = lastEffect log id := by
  rw [lastEffect_eq]
  unfold lastEffect LogEntry.effect
  rfl

variable {shape : Shape} {s : Server}

theorem log_chain (h : ServerReachable shape s) : LogChain 1 s.accountLog s.pts :=
  (good_of_reachable h).chain

theorem record_lastEffect (h : ServerReachable shape s) (id : Nat) :
    s.record id = lastEffect s.accountLog id := by
  unfold Server.record
  rw [(good_of_reachable h).record id, lastMessage_map_eq]

theorem creation_first (h : ServerReachable shape s) {pre post : List LogEntry}
    {e : LogEntry} {id : Nat} (split : s.accountLog = pre ++ e :: post) (creates : e.creates id = true) :
    ∀ e' ∈ pre, e'.touches id = false := by
  intro e' he'
  have g := good_of_reachable h
  have hlt := (split ▸ g.chain).split.1 e' he'
  exact g.createdFirst e (by rw [split]; simp) e' (by rw [split]; simp [he']) id creates hlt

theorem deletion_last (h : ServerReachable shape s) {pre post : List LogEntry}
    {e : LogEntry} {id : Nat} (split : s.accountLog = pre ++ e :: post) (deletes : e.deletes id = true) :
    ∀ e' ∈ post, e'.touches id = false := by
  intro e' he'
  have g := good_of_reachable h
  have hlt := (split ▸ g.chain).split.2 e' he'
  exact g.deletedLast e (by rw [split]; simp) e' (by rw [split]; simp [he']) id deletes hlt

/-- What the commit lemmas read of a server: its log's laws, and its messages as their log's last word, each found by
its id (a reachable server's account, or one channel seen as a server). -/
structure LawfulLog (s : Server) : Prop extends GoodLog s where
  record : ∀ id, s.accountMessage? id = lastMessage s.accountLog id
  idOk : ∀ id v, s.accountMessage? id = some v → v.id = id

theorem accountMessage?_id {shape : Shape} {s : Server} (g : Good shape s) {id : Nat} {v : Message}
    (h : s.accountMessage? id = some v) : v.id = id := by
  rw [accountMessage?_eq g.noChannels] at h
  obtain ⟨st, _, hst⟩ := List.exists_of_findSome?_eq_some h
  unfold findIn at hst
  simpa using List.find?_some hst

theorem lawful_of_good {shape : Shape} {s : Server} (g : Good shape s) : LawfulLog s :=
  { toGoodLog := g.toGoodLog, record := g.record, idOk := fun _ _ h => accountMessage?_id g h }

theorem lawful_of_reachable (h : ServerReachable shape s) : LawfulLog s := lawful_of_good (good_of_reachable h)

theorem deletion_lastL {s : Server} (L : LawfulLog s) {pre post : List LogEntry}
    {e : LogEntry} {id : Nat} (split : s.accountLog = pre ++ e :: post) (deletes : e.deletes id = true) :
    ∀ e' ∈ post, e'.touches id = false := by
  intro e' he'
  have hlt := (split ▸ L.chain).split.2 e' he'
  exact L.deletedLast e (by rw [split]; simp) e' (by rw [split]; simp [he']) id deletes hlt

theorem touched_was_created (h : ServerReachable shape s) {e : LogEntry} {id : Nat}
    (he : e ∈ s.accountLog) (touches : e.touches id = true) :
    ∃ c ∈ s.accountLog, c.creates id = true ∧ c.pts ≤ e.pts :=
  (good_of_reachable h).created e he id touches

theorem account_answers_keep_server (limits : Limits) (r : Account.Request) : (s.answer limits r.wire).1 = s := by
  cases r <;> rfl

theorem difference_not_too_long (limits : Limits) (p x : Nat) : s.difference limits p none ≠ .differenceTooLong x := by
  unfold Server.difference
  simp only [isTooLong]
  split
  · simp
  · simp only [Bool.false_eq_true, ↓reduceIte]
    split <;> simp

theorem mutate_extends (h : ServerReachable shape s) (m : Mutation) :
    ∃ more, (s.mutate m).1.accountLog = s.accountLog ++ more :=
  ⟨_, mutate_log m⟩

end Proofs

import Proofs.World.ServerLaws

/-! A message stays in the chat it was created in (a law of the model server, which the store's holes need: a hole is
a chat's, and an id is in it by the chat it was created in). `creationChat` reads that chat from the log, so it does
not change as the log grows; `chatsTrue_of_reachable` says every message the server holds is in that chat. -/

namespace Proofs

open Model

def _root_.Model.LogEntry.createdChat (e : LogEntry) : Option Peer :=
  match e.event with
  | .newMessage m => some m.chat
  | _ => none

/-- The chat the log's first entry creating `id` created it in. -/
def creationChat (log : List LogEntry) (id : Nat) : Option Peer :=
  (log.find? (·.creates id)).bind LogEntry.createdChat

/-- Every message the server holds is in its chat, the chat its id was created in. -/
def ChatsTrue (s : Server) : Prop :=
  ∀ st ∈ s.chats, ∀ m ∈ st.messages, m.chat = st.peer ∧ creationChat s.accountLog m.id = some st.peer

theorem creationChat_append {log : List LogEntry} {id : Nat} {c : Peer} (h : creationChat log id = some c)
    (more : List LogEntry) : creationChat (log ++ more) id = some c := by
  unfold creationChat at *
  rw [List.find?_append]
  cases hf : log.find? (·.creates id) with
  | none => rw [hf] at h; cases h
  | some e => rw [hf] at h; simpa using h

theorem chatsTrue_acctSame {s s' : Server} (h : ChatsTrue s) (hs : AcctSame s s') : ChatsTrue s' := by
  intro st hst m hm; rw [hs.chats] at hst; rw [hs.log]; exact h st hst m hm

/-- Each new chat is an old one with its peer, and each of its messages an old message's id and chat. -/
def ChatPreserving (old new : List ChatState) : Prop :=
  ∀ st' ∈ new, ∃ st ∈ old, st'.peer = st.peer ∧ ∀ x ∈ st'.messages, ∃ m ∈ st.messages, x.id = m.id ∧ x.chat = m.chat

theorem chatsTrue_preserving {s s' : Server} (h : ChatsTrue s) (hp : ChatPreserving s.chats s'.chats)
    {more : List LogEntry} (hlog : s'.accountLog = s.accountLog ++ more) : ChatsTrue s' := by
  intro st' hst' x hx
  obtain ⟨st, hst, hpeer, hm⟩ := hp st' hst'
  obtain ⟨m, hm, hid, hchat⟩ := hm x hx
  obtain ⟨h1, h2⟩ := h st hst m hm
  refine ⟨by rw [hchat, h1, hpeer], ?_⟩
  rw [hlog, hid, hpeer]
  exact creationChat_append h2 more

theorem chatPreserving_meta (l : List ChatState) (c : Peer) (F : ChatState → ChatState)
    (hp : ∀ st, (F st).peer = st.peer) (hm : ∀ st, (F st).messages = st.messages) :
    ChatPreserving l (l.map fun st => if st.peer == c then F st else st) := by
  intro st' h
  obtain ⟨st, hst, rfl⟩ := mem_map_chats h
  refine ⟨st, hst, peer_ite hp st, ?_⟩
  intro x hx
  refine ⟨x, ?_, rfl, rfl⟩
  split at hx
  · rwa [hm] at hx
  · exact hx

theorem chatPreserving_filter (l : List ChatState) (c : Peer) (ids : List Nat) :
    ChatPreserving l (l.map fun st => if st.peer == c then filterOut ids st else st) := by
  intro st' h
  obtain ⟨st, hst, rfl⟩ := mem_map_chats h
  refine ⟨st, hst, peer_ite (F := filterOut ids) (fun _ => rfl) st, ?_⟩
  intro x hx
  split at hx
  · exact ⟨x, (List.mem_filter.mp hx).1, rfl, rfl⟩
  · exact ⟨x, hx, rfl, rfl⟩

theorem chatPreserving_replace {s : Server} (h : ChatsTrue s) {c : Peer} {st0 : ChatState} {message : Message} {id : Nat}
    (hchat : s.chat? c = some st0) (hc : c.isChannel = false) (hm0 : message ∈ st0.messages) (hid : message.id = id) (r : Message)
    (hr : r.id = id) (hrc : r.chat = message.chat) :
    ChatPreserving s.chats (s.chats.map fun st => if st.peer == c then replaceIn id r st else st) := by
  obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
  intro st' hst'
  obtain ⟨st, hst, rfl⟩ := mem_map_chats hst'
  refine ⟨st, hst, peer_ite (F := replaceIn id r) (fun _ => rfl) st, ?_⟩
  intro x hx
  by_cases hp : st.peer = c
  · simp only [hp, beq_self_eq_true, ↓reduceIte, replaceIn] at hx
    obtain ⟨m, hm, rfl⟩ := List.mem_map.mp hx
    refine ⟨m, hm, ?_⟩
    by_cases hmid : m.id = id
    · simp only [hmid, beq_self_eq_true, ↓reduceIte]
      refine ⟨by simp [hr, hmid], ?_⟩
      rw [hrc, (h st0 hst0 message hm0).1, (h st hst m hm).1, hp, hpeer0]
    · simp [hmid]
  · have : (st.peer == c) = false := by simpa using hp
    simp only [this, Bool.false_eq_true, ↓reduceIte] at hx
    exact ⟨x, hx, rfl, rfl⟩

theorem chatsTrue_addMessage {shape : Shape} {s : Server} (g : Good shape s) (h : ChatsTrue s) {c : Peer}
    {st0 : ChatState} (hchat : s.chat? c = some st0) (hc : c.isChannel = false) (a : Option Nat) (o : Bool) : ChatsTrue (s.addMessage c a o).1 := by
  obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
  rw [addMessage_eq s c a o hc]
  intro st' hst' x hx
  obtain ⟨st, hst, rfl⟩ := mem_map_chats hst'
  have old : ∀ m ∈ st.messages, m.chat = st.peer ∧
      creationChat (s.accountLog ++ [⟨s.pts + 1, 1, .newMessage (newMessage s c a o)⟩]) m.id = some st.peer :=
    fun m hm => ⟨(h st hst m hm).1, creationChat_append (h st hst m hm).2 _⟩
  by_cases hp : st.peer = c
  · simp only [hp, beq_self_eq_true, ↓reduceIte, List.mem_append, List.mem_singleton] at hx ⊢
    rcases hx with hx | rfl
    · exact hp ▸ old x hx
    · refine ⟨rfl, ?_⟩
      unfold creationChat
      rw [List.find?_append, List.find?_eq_none.mpr]
      · simp [LogEntry.creates, LogEntry.createdChat, newMessage]
      · intro e he hcr
        unfold LogEntry.creates at hcr
        split at hcr
        · rename_i m hev
          have := g.logFresh e he m.id (by simp [LogEntry.ids, hev])
          simp [newMessage] at hcr; omega
        · cases hcr
  · have : (st.peer == c) = false := by simpa using hp
    simp only [this, Bool.false_eq_true, ↓reduceIte] at hx ⊢
    exact old x hx

theorem chatsTrue_mutate {shape : Shape} {s : Server} (g : Good shape s) (h : ChatsTrue s) (m : Mutation) :
    ChatsTrue (s.mutate m).1 := by
  cases hmc : m.isChannel
  case true => exact chatsTrue_acctSame h (acctSame_mutate_channel s hmc)
  have hcm : ∀ c, m.chat? = some c → c.isChannel = false := fun _ h => Mutation.chat_account hmc h
  cases m with
  | receive c fromUser =>
    have hc : c.isChannel = false := hcm c rfl
    show ChatsTrue (s.receive c fromUser).1
    unfold Server.receive
    split
    · exact h
    · rename_i hn
      cases hchat : s.chat? c with
      | none => simp [hchat] at hn
      | some st0 => exact chatsTrue_addMessage g h hchat hc _ _
  | sendFromOtherDevice c =>
    have hc : c.isChannel = false := hcm c rfl
    show ChatsTrue (s.sendFromOtherDevice c).1
    unfold Server.sendFromOtherDevice
    split
    · exact h
    · rename_i hn
      cases hchat : s.chat? c with
      | none => simp [hchat] at hn
      | some st0 =>
        split
        · unfold Server.receive
          simp only [hchat, Option.isNone_some, Bool.false_eq_true, ↓reduceIte]
          exact chatsTrue_addMessage g h hchat hc _ _
        · exact chatsTrue_addMessage g h hchat hc _ _
  | edit c id =>
    have hc : c.isChannel = false := hcm c rfl
    show ChatsTrue (s.edit c id).1
    cases hm : s.message? c id with
    | none => unfold Server.edit; rw [hm]; exact h
    | some message =>
      obtain ⟨st0, hchat, hm0, hid0⟩ := message?_spec hm
      obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
      rw [edit_eq s c id message hm hc]
      exact chatsTrue_preserving h (chatPreserving_replace h hchat hc hm0 hid0 _ hid0 rfl) rfl
  | delete c ids =>
    have hc : c.isChannel = false := hcm c rfl
    exact chatsTrue_mutate_delete g h c hc ids
  | clearHistory c =>
    have hc : c.isChannel = false := hcm c rfl
    show ChatsTrue (s.clearHistory c).1
    unfold Server.clearHistory
    split
    · exact h
    · split
      · exact h
      · rename_i top _
        have hd : ChatsTrue (s.delete c _).1 := chatsTrue_mutate_delete g h c hc ((s.existing c).map (·.id))
        dsimp only
        rw [updateChat_account _ _ hc]
        exact chatsTrue_preserving hd (chatPreserving_meta _ c _ (fun _ => rfl) (fun _ => rfl)) (more := []) (by simp)
  | holdClock holds => exact h
where
  chatsTrue_mutate_delete {shape : Shape} {s : Server} (g : Good shape s) (h : ChatsTrue s) (c : Peer)
      (hc : c.isChannel = false) (ids : Array Nat) : ChatsTrue (s.delete c ids).1 := by
    cases hr : deleteRefused s c ids
    · have hne : ids.toList ≠ [] := by intro h; unfold deleteRefused at hr; simp [h] at hr
      obtain ⟨x0, hx0⟩ := List.exists_mem_of_ne_nil _ hne
      have hsome : s.message? c x0 ≠ none := by
        unfold deleteRefused at hr
        simp only [Bool.or_eq_false_iff, List.any_eq_false] at hr
        simpa using hr.2 x0 hx0
      obtain ⟨m0, hm0⟩ := Option.ne_none_iff_exists'.mp hsome
      obtain ⟨st0, hchat, _, _⟩ := message?_spec hm0
      obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
      rw [delete_eq s c ids hr hc]
      exact chatsTrue_preserving h (chatPreserving_filter s.chats c ids.toList) rfl
    · rw [delete_refused s c ids hr]; exact h

/-- Every message an entry of the log names (a new message's, an edit's) is in the chat its id was created in. -/
def LogChats (s : Server) : Prop :=
  ∀ e ∈ s.accountLog, ∀ m, LogEntry.message? e = some m → creationChat s.accountLog m.id = some m.chat

theorem logChats_acctSame {s s' : Server} (h : LogChats s) (hs : AcctSame s s') : LogChats s' := by
  intro e he m hm; rw [hs.log] at he ⊢; exact h e he m hm

theorem logChats_append {s s' : Server} (h : LogChats s) {more : List LogEntry} (hlog : s'.accountLog = s.accountLog ++ more)
    (hmore : ∀ e ∈ more, ∀ m, LogEntry.message? e = some m → creationChat s'.accountLog m.id = some m.chat) : LogChats s' := by
  intro e he m hm
  rw [hlog] at he
  rcases List.mem_append.mp he with he | he
  · rw [hlog]; exact creationChat_append (h e he m hm) more
  · exact hmore e he m hm

/-- A message is held by a chat of the list. -/
def Held (chats : List ChatState) (m : Message) : Prop := ∃ st ∈ chats, m ∈ st.messages

theorem held_addMessage {s : Server} {c : Peer} {st0 : ChatState} (hchat : s.chat? c = some st0) (hc : c.isChannel = false) (a : Option Nat) (o : Bool) :
    Held (s.chats.map (fun st => if st.peer == c then
      { st with messages := st.messages ++ [newMessage s c a o], clearedTop := none } else st)) (newMessage s c a o) := by
  obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
  refine ⟨_, List.mem_map_of_mem hst0, ?_⟩
  simp [hpeer0]

theorem held_replace {s : Server} {c : Peer} {st0 : ChatState} {message : Message} {id : Nat}
    (hchat : s.chat? c = some st0) (hc : c.isChannel = false) (hm0 : message ∈ st0.messages) (hid : message.id = id) (r : Message) :
    Held (s.chats.map fun st => if st.peer == c then replaceIn id r st else st) r := by
  obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
  refine ⟨_, List.mem_map_of_mem hst0, ?_⟩
  simp only [hpeer0, beq_self_eq_true, ↓reduceIte, replaceIn, List.mem_map]
  exact ⟨message, hm0, by simp [hid]⟩

theorem creationChat_held {s : Server} (h : ChatsTrue s) {m : Message} (hh : Held s.chats m) :
    creationChat s.accountLog m.id = some m.chat := by
  obtain ⟨st, hst, hm⟩ := hh
  obtain ⟨h1, h2⟩ := h st hst m hm
  rw [h2, h1]

theorem logChats_addMessage {shape : Shape} {s : Server} (g : Good shape s) (hct : ChatsTrue s) (h : LogChats s)
    {c : Peer} {st0 : ChatState} (hchat : s.chat? c = some st0) (hc : c.isChannel = false) (a : Option Nat) (o : Bool) :
    LogChats (s.addMessage c a o).1 := by
  obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
  have hnext := chatsTrue_addMessage g hct hchat hc a o
  rw [addMessage_eq s c a o hc] at hnext ⊢
  apply logChats_append h rfl
  intro e he msg hmsg
  simp only [List.mem_singleton] at he; subst he
  simp only [LogEntry.message?, Option.some.injEq] at hmsg; subst hmsg
  exact creationChat_held hnext (held_addMessage hchat hc a o)

theorem delete_entry_no_message {shape : Shape} {s : Server} (g : Good shape s) (c : Peer) (hc : c.isChannel = false)
    (ids : Array Nat) :
    ∀ e ∈ (s.delete c ids).2.toList, ∀ m, LogEntry.message? e = some m → False := by
  intro e he m hm
  cases hr : deleteRefused s c ids
  · have hne : ids.toList ≠ [] := by intro h; unfold deleteRefused at hr; simp [h] at hr
    obtain ⟨x0, hx0⟩ := List.exists_mem_of_ne_nil _ hne
    have hsome : s.message? c x0 ≠ none := by
      unfold deleteRefused at hr
      simp only [Bool.or_eq_false_iff, List.any_eq_false] at hr
      simpa using hr.2 x0 hx0
    obtain ⟨m0, hm0⟩ := Option.ne_none_iff_exists'.mp hsome
    obtain ⟨st0, hchat, _, _⟩ := message?_spec hm0
    obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
    rw [delete_eq s c ids hr hc] at he
    simp only [Option.toList_some, List.mem_singleton] at he
    subst he; simp [LogEntry.message?] at hm
  · rw [delete_refused s c ids hr] at he; simp at he

theorem logChats_mutate {shape : Shape} {s : Server} (g : Good shape s) (hct : ChatsTrue s) (h : LogChats s)
    (m : Mutation) : LogChats (s.mutate m).1 := by
  cases hmc : m.isChannel
  case true => exact logChats_acctSame h (acctSame_mutate_channel s hmc)
  have hcm : ∀ c, m.chat? = some c → c.isChannel = false := fun _ h => Mutation.chat_account hmc h
  cases m with
  | receive c fromUser =>
    have hc : c.isChannel = false := hcm c rfl
    show LogChats (s.receive c fromUser).1
    unfold Server.receive
    split
    · exact h
    · rename_i hn
      cases hchat : s.chat? c with
      | none => simp [hchat] at hn
      | some st0 => exact logChats_addMessage g hct h hchat hc _ _
  | sendFromOtherDevice c =>
    have hc : c.isChannel = false := hcm c rfl
    show LogChats (s.sendFromOtherDevice c).1
    unfold Server.sendFromOtherDevice
    split
    · exact h
    · rename_i hn
      cases hchat : s.chat? c with
      | none => simp [hchat] at hn
      | some st0 =>
        split
        · unfold Server.receive
          simp only [hchat, Option.isNone_some, Bool.false_eq_true, ↓reduceIte]
          exact logChats_addMessage g hct h hchat hc _ _
        · exact logChats_addMessage g hct h hchat hc _ _
  | edit c id =>
    have hc : c.isChannel = false := hcm c rfl
    show LogChats (s.edit c id).1
    cases hm : s.message? c id with
    | none => unfold Server.edit; rw [hm]; exact h
    | some message =>
      obtain ⟨st0, hchat, hm0, hid0⟩ := message?_spec hm
      obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
      have hnext := chatsTrue_mutate g hct (.edit c id)
      simp only [Server.mutate] at hnext
      rw [edit_eq s c id message hm hc] at hnext ⊢
      apply logChats_append h rfl
      intro e he msg hmsg
      simp only [List.mem_singleton] at he; subst he
      simp only [LogEntry.message?, Option.some.injEq] at hmsg; subst hmsg
      exact creationChat_held hnext (held_replace hchat hc hm0 hid0 _)
  | delete c ids =>
    have hc : c.isChannel = false := hcm c rfl
    show LogChats (s.delete c ids).1
    exact logChats_append h (delete_log c hc ids) (fun e he msg hmsg => (delete_entry_no_message g c hc ids e he msg hmsg).elim)
  | clearHistory c =>
    have hc : c.isChannel = false := hcm c rfl
    show LogChats (s.clearHistory c).1
    unfold Server.clearHistory
    split
    · exact h
    · split
      · exact h
      · rename_i top _
        have hd : LogChats (s.delete c ((s.existing c).map (·.id))).1 :=
          logChats_append h (delete_log c hc _) (fun e he msg hmsg => (delete_entry_no_message g c hc _ e he msg hmsg).elim)
        dsimp only
        rw [updateChat_account _ _ hc]
        exact logChats_append hd (more := []) (by simp) (by simp)
  | holdClock holds => exact h

theorem logChats_make (shape : Shape) (d : Nat) : LogChats (Server.make shape d) := by
  intro e he; simp [Server.make] at he

theorem chatsTrue_make (shape : Shape) (d : Nat) : ChatsTrue (Server.make shape d) := by
  intro st hst m hm
  simp [Server.make] at hst
  obtain ⟨_, _, rfl⟩ := hst
  simp at hm

theorem chatsTrue_of_reachable {shape : Shape} {s : Server} (h : ServerReachable shape s) :
    ChatsTrue s := by
  induction h with
  | make d => exact chatsTrue_make shape d
  | mutate m hr ih => exact chatsTrue_mutate (good_of_reachable hr) ih m
  | setDelivered c p _ ih => exact chatsTrue_acctSame ih (acctSame_setDelivered _ c p)
  | noteDelivered c p _ ih => exact chatsTrue_acctSame ih (acctSame_noteDelivered _ c p)

/-- A message the server holds is in the chat its id was created in. -/
theorem creationChat_of_record {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {id : Nat} {m : Message} (hm : s.accountMessage? id = some m) : creationChat s.accountLog id = some m.chat := by
  have g := good_of_reachable h
  rw [accountMessage?_eq g.noChannels] at hm
  obtain ⟨st, hst, hf⟩ := List.exists_of_findSome?_eq_some hm
  unfold findIn at hf
  have hmem := List.mem_of_find?_eq_some hf
  have hid : m.id = id := by simpa using List.find?_some hf
  obtain ⟨h1, h2⟩ := chatsTrue_of_reachable h st hst m hmem
  rw [← hid, h2, h1]

theorem logChats_of_reachable {shape : Shape} {s : Server} (h : ServerReachable shape s) :
    LogChats s := by
  induction h with
  | make d => exact logChats_make shape d
  | mutate m hr ih => exact logChats_mutate (good_of_reachable hr) (chatsTrue_of_reachable hr) ih m
  | setDelivered c p _ ih => exact logChats_acctSame ih (acctSame_setDelivered _ c p)
  | noteDelivered c p _ ih => exact logChats_acctSame ih (acctSame_noteDelivered _ c p)

/-! ### Each new entry's message is one the server holds; ids rise within a chat -/

theorem mutate_entries_held {shape : Shape} {s : Server} (g : Good shape s) (m : Mutation) :
    ∀ e ∈ m.accountEntry s, ∀ msg, LogEntry.message? e = some msg → Held (s.mutate m).1.chats msg := by
  intro e he msg hmsg
  cases hmc : m.isChannel
  case true => simp [Mutation.accountEntry, hmc] at he
  simp only [Mutation.accountEntry, hmc, Bool.false_eq_true, ↓reduceIte] at he
  have hcm : ∀ c, m.chat? = some c → c.isChannel = false := fun _ h => Mutation.chat_account hmc h
  have addCase : ∀ {c : Peer} {st0 : ChatState} (hchat : s.chat? c = some st0) (hc : c.isChannel = false) (a : Option Nat) (o : Bool),
      e ∈ (s.addMessage c a o).2.toList → Held (s.addMessage c a o).1.chats msg := by
    intro c st0 hchat hc a o he
    obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
    rw [addMessage_eq s c a o hc] at he ⊢
    simp only [Option.toList_some, List.mem_singleton] at he; subst he
    simp only [LogEntry.message?, Option.some.injEq] at hmsg; subst hmsg
    exact held_addMessage hchat hc a o
  cases m with
  | receive c fromUser =>
    have hc : c.isChannel = false := hcm c rfl
    show Held (s.receive c fromUser).1.chats msg
    change e ∈ (s.receive c fromUser).2.toList at he
    unfold Server.receive at he ⊢
    split at he
    · simp at he
    · rename_i hn
      rw [if_neg hn]
      cases hchat : s.chat? c with
      | none => simp [hchat] at hn
      | some st0 => exact addCase hchat hc _ _ he
  | sendFromOtherDevice c =>
    have hc : c.isChannel = false := hcm c rfl
    show Held (s.sendFromOtherDevice c).1.chats msg
    change e ∈ (s.sendFromOtherDevice c).2.toList at he
    unfold Server.sendFromOtherDevice at he ⊢
    split at he
    · simp at he
    · rename_i hn
      rw [if_neg hn]
      cases hchat : s.chat? c with
      | none => simp [hchat] at hn
      | some st0 =>
        split at he
        · rename_i hb
          rw [if_pos hb]
          unfold Server.receive at he ⊢
          simp only [hchat, Option.isNone_some, Bool.false_eq_true, ↓reduceIte] at he ⊢
          exact addCase hchat hc _ _ he
        · rename_i hb
          rw [if_neg hb]
          exact addCase hchat hc _ _ he
  | edit c id =>
    have hc : c.isChannel = false := hcm c rfl
    show Held (s.edit c id).1.chats msg
    change e ∈ (s.edit c id).2.toList at he
    cases hm : s.message? c id with
    | none => unfold Server.edit at he; rw [hm] at he; simp at he
    | some message =>
      obtain ⟨st0, hchat, hm0, hid0⟩ := message?_spec hm
      obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
      rw [edit_eq s c id message hm hc] at he ⊢
      simp only [Option.toList_some, List.mem_singleton] at he; subst he
      simp only [LogEntry.message?, Option.some.injEq] at hmsg; subst hmsg
      exact held_replace hchat hc hm0 hid0 _
  | delete c ids =>
    have hc : c.isChannel = false := hcm c rfl
    exact (delete_entry_no_message g c hc ids e he msg hmsg).elim
  | clearHistory c =>
    have hc : c.isChannel = false := hcm c rfl
    change e ∈ (s.clearHistory c).2.toList at he
    unfold Server.clearHistory at he
    split at he
    · simp at he
    · split at he
      · simp at he
      · exact (delete_entry_no_message g c hc _ e he msg hmsg).elim
  | holdClock holds => simp [Server.mutate] at he

/-- Every message an entry names is in one of the server's chats. -/
def EntriesInChats (s : Server) : Prop :=
  ∀ e ∈ s.accountLog, ∀ m, LogEntry.message? e = some m → m.chat ∈ s.chats.map (·.peer)

theorem entriesInChats_acctSame {s s' : Server} (h : EntriesInChats s) (hs : AcctSame s s') : EntriesInChats s' := by
  intro e he m hm; rw [hs.log] at he; rw [hs.chats]; exact h e he m hm

theorem entriesInChats_of_reachable {shape : Shape} {s : Server}     (h : ServerReachable shape s) : EntriesInChats s := by
  induction h with
  | make d => intro e he; simp [Server.make] at he
  | mutate m hr ih =>
    rename_i s
    have g := good_of_reachable hr
    have g' := good_mutate g m
    have hct' := chatsTrue_mutate g (chatsTrue_of_reachable hr) m
    intro e he msg hmsg
    rw [mutate_log m] at he
    rcases List.mem_append.mp he with he | he
    · rw [g'.peers, ← g.peers]; exact ih e he msg hmsg
    · obtain ⟨st, hst, hm⟩ := mutate_entries_held g m e he msg hmsg
      rw [(hct' st hst msg hm).1]
      exact List.mem_map_of_mem hst
  | setDelivered c p _ ih => exact entriesInChats_acctSame ih (acctSame_setDelivered _ c p)
  | noteDelivered c p _ ih => exact entriesInChats_acctSame ih (acctSame_noteDelivered _ c p)

/-- A chat's messages, oldest first, have rising ids. -/
def SortedChats (s : Server) : Prop := ∀ st ∈ s.chats, st.messages.Pairwise (fun a b => a.id < b.id)

theorem sortedChats_acctSame {s s' : Server} (h : SortedChats s) (hs : AcctSame s s') : SortedChats s' := by
  intro st hst; rw [hs.chats] at hst; exact h st hst

theorem sortedChats_mutate {shape : Shape} {s : Server} (g : Good shape s) (h : SortedChats s) (m : Mutation) :
    SortedChats (s.mutate m).1 := by
  have mapCase : ∀ (c : Peer) (F : ChatState → ChatState),
      (∀ st, st.messages.Pairwise (fun a b => a.id < b.id) → (F st).messages.Pairwise (fun a b => a.id < b.id)) →
      SortedChats { s with chats := s.chats.map fun st => if st.peer == c then F st else st } := by
    intro c F hF st' hst'
    obtain ⟨st, hst, rfl⟩ := mem_map_chats hst'
    split
    · exact hF st (h st hst)
    · exact h st hst
  have addCase : ∀ {c : Peer} {st0 : ChatState} (hchat : s.chat? c = some st0) (hc : c.isChannel = false) (a : Option Nat) (o : Bool),
      SortedChats (s.addMessage c a o).1 := by
    intro c st0 hchat hc a o
    obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
    rw [addMessage_eq s c a o hc]
    intro st' hst'
    obtain ⟨st, hst, rfl⟩ := mem_map_chats hst'
    split
    · show (st.messages ++ [newMessage s c a o]).Pairwise _
      rw [List.pairwise_append]
      refine ⟨h st hst, by simp, ?_⟩
      intro x hx y hy
      simp at hy; subst hy
      have := g.fresh st hst x hx
      simp [newMessage]; omega
    · exact h st hst
  have delCase : ∀ (c : Peer) (hc : c.isChannel = false) (ids : Array Nat), SortedChats (s.delete c ids).1 := by
    intro c hc ids
    cases hr : deleteRefused s c ids
    · have hne : ids.toList ≠ [] := by intro h; unfold deleteRefused at hr; simp [h] at hr
      obtain ⟨x0, hx0⟩ := List.exists_mem_of_ne_nil _ hne
      have hsome : s.message? c x0 ≠ none := by
        unfold deleteRefused at hr
        simp only [Bool.or_eq_false_iff, List.any_eq_false] at hr
        simpa using hr.2 x0 hx0
      obtain ⟨m0, hm0⟩ := Option.ne_none_iff_exists'.mp hsome
      obtain ⟨st0, hchat, _, _⟩ := message?_spec hm0
      obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
      rw [delete_eq s c ids hr hc]
      exact mapCase c (filterOut ids.toList) (fun st hs => hs.filter _)
    · rw [delete_refused s c ids hr]; exact h
  cases hmc : m.isChannel
  case true => exact sortedChats_acctSame h (acctSame_mutate_channel s hmc)
  have hcm : ∀ c, m.chat? = some c → c.isChannel = false := fun _ h => Mutation.chat_account hmc h
  cases m with
  | receive c fromUser =>
    have hc : c.isChannel = false := hcm c rfl
    show SortedChats (s.receive c fromUser).1
    unfold Server.receive
    split
    · exact h
    · rename_i hn
      cases hchat : s.chat? c with
      | none => simp [hchat] at hn
      | some st0 => exact addCase hchat hc _ _
  | sendFromOtherDevice c =>
    have hc : c.isChannel = false := hcm c rfl
    show SortedChats (s.sendFromOtherDevice c).1
    unfold Server.sendFromOtherDevice
    split
    · exact h
    · rename_i hn
      cases hchat : s.chat? c with
      | none => simp [hchat] at hn
      | some st0 =>
        split
        · unfold Server.receive
          simp only [hchat, Option.isNone_some, Bool.false_eq_true, ↓reduceIte]
          exact addCase hchat hc _ _
        · exact addCase hchat hc _ _
  | edit c id =>
    have hc : c.isChannel = false := hcm c rfl
    show SortedChats (s.edit c id).1
    cases hm : s.message? c id with
    | none => unfold Server.edit; rw [hm]; exact h
    | some message =>
      obtain ⟨st0, hchat, hm0, hid0⟩ := message?_spec hm
      obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
      rw [edit_eq s c id message hm hc]
      refine mapCase c (replaceIn id (editedOf s message)) (fun st hs => ?_)
      show (st.messages.map _).Pairwise _
      rw [List.pairwise_map]
      refine hs.imp ?_
      intro a b hab
      have hid : (editedOf s message).id = id := hid0
      split <;> split <;> simp_all <;> omega
  | delete c ids =>
    have hc : c.isChannel = false := hcm c rfl
    exact delCase c hc ids
  | clearHistory c =>
    have hc : c.isChannel = false := hcm c rfl
    show SortedChats (s.clearHistory c).1
    unfold Server.clearHistory
    split
    · exact h
    · split
      · exact h
      · have hd := delCase c hc ((s.existing c).map (·.id))
        dsimp only
        rw [updateChat_account _ _ hc]
        intro st' hst'
        obtain ⟨st, hst, rfl⟩ := mem_map_chats hst'
        split
        · exact hd st hst
        · exact hd st hst
  | holdClock holds => exact h

theorem sortedChats_of_reachable {shape : Shape} {s : Server} (h : ServerReachable shape s) :
    SortedChats s := by
  induction h with
  | make d => intro st hst; simp [Server.make] at hst; obtain ⟨_, _, rfl⟩ := hst; simp
  | mutate m hr ih => exact sortedChats_mutate (good_of_reachable hr) ih m
  | setDelivered c p _ ih => exact sortedChats_acctSame ih (acctSame_setDelivered _ c p)
  | noteDelivered c p _ ih => exact sortedChats_acctSame ih (acctSame_noteDelivered _ c p)

/-- A cleared chat's kept top id was created in that chat. -/
def ClearedTrue (s : Server) : Prop :=
  ∀ st ∈ s.chats, ∀ t, st.clearedTop = some t → creationChat s.accountLog t.id = some st.peer

theorem clearedTrue_acctSame {s s' : Server} (h : ClearedTrue s) (hs : AcctSame s s') : ClearedTrue s' := by
  unfold ClearedTrue at *; rw [hs.chats, hs.log]; exact h

theorem clearedTrue_mutate {shape : Shape} {s : Server} (g : Good shape s) (hct : ChatsTrue s) (h : ClearedTrue s)
    (m : Mutation) : ClearedTrue (s.mutate m).1 := by
  have hlog := mutate_log (s := s) m
  -- every chat keeps its cleared top, or loses it, or (a clear) takes its last message's id
  have keep : ∀ (chats : List ChatState) (log : List LogEntry) (more : List LogEntry),
      (∀ st ∈ chats, ∃ st₀ ∈ s.chats, st.peer = st₀.peer ∧
        (st.clearedTop = none ∨ st.clearedTop = st₀.clearedTop ∨
          ∃ x ∈ st₀.messages, st.clearedTop = some { id := x.id, date := x.date })) →
      log = s.accountLog ++ more →
      ∀ st ∈ chats, ∀ t, st.clearedTop = some t → creationChat log t.id = some st.peer := by
    intro chats log more hch hl st hst t ht
    obtain ⟨st₀, hst₀, hp, hc⟩ := hch st hst
    rw [hl, hp]
    rcases hc with hc | hc | ⟨x, hx, hc⟩
    · rw [hc] at ht; cases ht
    · rw [hc] at ht; exact creationChat_append (h st₀ hst₀ t ht) more
    · rw [hc] at ht; cases ht
      exact creationChat_append (hct st₀ hst₀ x hx).2 more
  -- chats mapped by `F` at `c`: each keeps its old cleared top when `F` does
  have mapKeep : ∀ (l : List ChatState) (c : Peer) (F : ChatState → ChatState),
      (∀ st, (F st).peer = st.peer) → (∀ st, (F st).clearedTop = none ∨ (F st).clearedTop = st.clearedTop) →
      ∀ st ∈ l.map (fun st => if st.peer == c then F st else st), ∃ st₀ ∈ l, st.peer = st₀.peer ∧
        (st.clearedTop = none ∨ st.clearedTop = st₀.clearedTop ∨
          ∃ x ∈ st₀.messages, st.clearedTop = some { id := x.id, date := x.date }) := by
    intro l c F hp hF st hst
    obtain ⟨st₀, hst₀, rfl⟩ := mem_map_chats hst
    refine ⟨st₀, hst₀, peer_ite hp st₀, ?_⟩
    split
    · rcases hF st₀ with h | h
      · exact .inl h
      · exact .inr (.inl h)
    · exact .inr (.inl rfl)
  have delKeep : ∀ (c : Peer) (hc : c.isChannel = false) (ids : Array Nat), ∀ st ∈ (s.delete c ids).1.chats,
      ∃ st₀ ∈ s.chats, st.peer = st₀.peer ∧ st.clearedTop = st₀.clearedTop ∧ ∀ x ∈ st.messages, x ∈ st₀.messages := by
    intro c hc ids st hst
    cases hr : deleteRefused s c ids
    · have hne : ids.toList ≠ [] := by intro h; unfold deleteRefused at hr; simp [h] at hr
      obtain ⟨x0, hx0⟩ := List.exists_mem_of_ne_nil _ hne
      have hsome : s.message? c x0 ≠ none := by
        unfold deleteRefused at hr
        simp only [Bool.or_eq_false_iff, List.any_eq_false] at hr
        simpa using hr.2 x0 hx0
      obtain ⟨m0, hm0⟩ := Option.ne_none_iff_exists'.mp hsome
      obtain ⟨st0, hchat, _, _⟩ := message?_spec hm0
      obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
      rw [delete_eq s c ids hr hc] at hst
      obtain ⟨st₀, hst₀, rfl⟩ := mem_map_chats hst
      refine ⟨st₀, hst₀, peer_ite (F := filterOut ids.toList) (fun _ => rfl) st₀, ?_, ?_⟩
      · split <;> rfl
      · intro x hx; split at hx
        · exact (List.mem_filter.mp hx).1
        · exact hx
    · rw [delete_refused s c ids hr] at hst
      exact ⟨st, hst, rfl, rfl, fun _ hx => hx⟩
  have addKeep : ∀ {c : Peer} {st0 : ChatState} (hchat : s.chat? c = some st0) (hc : c.isChannel = false) (a : Option Nat) (o : Bool),
      ClearedTrue (s.addMessage c a o).1 := by
    intro c st0 hchat hc a o
    obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
    have hl := addMessage_log (s := s) c a o hc
    rw [addMessage_eq s c a o hc] at hl ⊢
    exact keep _ _ _ (mapKeep s.chats c _ (fun _ => rfl) (fun _ => .inl rfl)) hl
  cases hmc : m.isChannel
  case true => exact clearedTrue_acctSame h (acctSame_mutate_channel s hmc)
  have hcm : ∀ c, m.chat? = some c → c.isChannel = false := fun _ h => Mutation.chat_account hmc h
  cases m with
  | receive c fromUser =>
    have hc : c.isChannel = false := hcm c rfl
    show ClearedTrue (s.receive c fromUser).1
    unfold Server.receive
    split
    · exact h
    · rename_i hn
      cases hchat : s.chat? c with
      | none => simp [hchat] at hn
      | some st0 => exact addKeep hchat hc _ _
  | sendFromOtherDevice c =>
    have hc : c.isChannel = false := hcm c rfl
    show ClearedTrue (s.sendFromOtherDevice c).1
    unfold Server.sendFromOtherDevice
    split
    · exact h
    · rename_i hn
      cases hchat : s.chat? c with
      | none => simp [hchat] at hn
      | some st0 =>
        split
        · unfold Server.receive
          simp only [hchat, Option.isNone_some, Bool.false_eq_true, ↓reduceIte]
          exact addKeep hchat hc _ _
        · exact addKeep hchat hc _ _
  | edit c id =>
    have hc : c.isChannel = false := hcm c rfl
    show ClearedTrue (s.edit c id).1
    cases hm : s.message? c id with
    | none => unfold Server.edit; rw [hm]; exact h
    | some message =>
      obtain ⟨st0, hchat, _, _⟩ := message?_spec hm
      obtain ⟨hst0, hpeer0⟩ := chat?_spec hchat hc
      have hl := hlog
      simp only [Server.mutate] at hl
      rw [edit_eq s c id message hm hc] at hl ⊢
      exact keep _ _ _ (mapKeep s.chats c (replaceIn id (editedOf s message)) (fun _ => rfl) (fun _ => .inr rfl)) hl
  | delete c ids =>
    have hc : c.isChannel = false := hcm c rfl
    show ClearedTrue (s.delete c ids).1
    exact keep _ _ _ (fun st hst => by
      obtain ⟨st₀, hst₀, hp, hc, _⟩ := delKeep c hc ids st hst
      exact ⟨st₀, hst₀, hp, .inr (.inl hc)⟩) (delete_log c hc ids)
  | clearHistory c =>
    have hc : c.isChannel = false := hcm c rfl
    show ClearedTrue (s.clearHistory c).1
    unfold Server.clearHistory
    split
    · exact h
    · rename_i hnc
      split
      · exact h
      · rename_i top htop
        have hl : (s.delete c ((s.existing c).map (·.id))).1.accountLog = s.accountLog ++ _ := delete_log c hc _
        dsimp only
        rw [updateChat_account _ _ hc]
        apply keep _ _ _ ?_ (by simpa using hl)
        intro st hst
        obtain ⟨st1, hst1, rfl⟩ := mem_map_chats hst
        obtain ⟨st₀, hst₀, hp, hcl, _⟩ := delKeep c hc _ st1 hst1
        by_cases hpc : st1.peer = c
        · -- the cleared chat: its top is the last message of `c`'s state
          simp only [hpc, beq_self_eq_true, ↓reduceIte]
          unfold Server.messagesOf at htop
          cases hch : s.chat? c with
          | none => rw [hch] at htop; simp at htop
          | some stc =>
            rw [hch] at htop
            obtain ⟨hstc, hpeerc⟩ := chat?_spec hch hc
            exact ⟨stc, hstc, hpeerc.symm, .inr (.inr ⟨top, List.mem_of_getLast? htop, rfl⟩)⟩
        · have : (st1.peer == c) = false := by simpa using hpc
          simp only [this, Bool.false_eq_true, ↓reduceIte]
          exact ⟨st₀, hst₀, hp, .inr (.inl hcl)⟩
  | holdClock holds => exact h

theorem clearedTrue_of_reachable {shape : Shape} {s : Server} (h : ServerReachable shape s) :
    ClearedTrue s := by
  induction h with
  | make d => intro st hst; simp [Server.make] at hst; obtain ⟨_, _, rfl⟩ := hst; simp
  | mutate m hr ih => exact clearedTrue_mutate (good_of_reachable hr) (chatsTrue_of_reachable hr) ih m
  | setDelivered c p _ ih => exact clearedTrue_acctSame ih (acctSame_setDelivered _ c p)
  | noteDelivered c p _ ih => exact clearedTrue_acctSame ih (acctSame_noteDelivered _ c p)

end Proofs

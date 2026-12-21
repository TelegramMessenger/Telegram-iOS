import Proofs.World.Holes

/-! The account reset's write (`Store.resetTo`) keeps the store agreeing outside its holes: below each chat's top is a
hole, the top is stored as the server had it when it answered, and above it the ghost tail is gone while anything the
server has there was created after the answer, so above the reply pts (`resetH`). The store keeps one entry per id
(`KeysNodup`), which the ghost tail's filter needs. -/

namespace Proofs

open Model SyncCore SyncCore.Account

/-! ### One entry per id -/

def KeysNodup (store : Store) : Prop := (store.messages.map (·.1)).Nodup

theorem find?_filter_unique {α : Type} (l : List α) (p q : α → Bool)
    (hu : ∀ a ∈ l, ∀ b ∈ l, p a = true → p b = true → a = b) :
    (l.filter q).find? p = (l.find? p).filter q := by
  induction l with
  | nil => rfl
  | cons x rest ih =>
    have hu' : ∀ a ∈ rest, ∀ b ∈ rest, p a = true → p b = true → a = b :=
      fun a ha b hb => hu a (List.mem_cons_of_mem x ha) b (List.mem_cons_of_mem x hb)
    cases hpx : p x <;> cases hqx : q x
    · simp [List.filter_cons, List.find?_cons, hpx, hqx, ih hu']
    · simp [List.filter_cons, List.find?_cons, hpx, hqx, ih hu']
    · have hnone : (rest.filter q).find? p = none := by
        apply List.find?_eq_none.mpr
        intro y hy hpy
        have hyq := (List.mem_filter.mp hy).2
        have := hu x (List.mem_cons_self ..) y (List.mem_cons_of_mem x (List.mem_filter.mp hy).1) hpx hpy
        subst this; rw [hqx] at hyq; cases hyq
      simp [List.filter_cons, List.find?_cons, hpx, hqx, hnone, Option.filter]
    · simp [List.filter_cons, List.find?_cons, hpx, hqx, Option.filter]

theorem eq_of_map_nodup {α β : Type} (f : α → β) : ∀ (l : List α), (l.map f).Nodup →
    ∀ a ∈ l, ∀ b ∈ l, f a = f b → a = b
  | [], _ => by intro a ha; cases ha
  | x :: rest, hn => by
    rw [List.map_cons, List.nodup_cons] at hn
    intro a ha b hb hab
    rcases List.mem_cons.mp ha with ha' | ha' <;> rcases List.mem_cons.mp hb with hb' | hb'
    · rw [ha', hb']
    · subst ha'; exact absurd (List.mem_map.mpr ⟨b, hb', hab.symm⟩) hn.1
    · subst hb'; exact absurd (List.mem_map.mpr ⟨a, ha', hab⟩) hn.1
    · exact eq_of_map_nodup f rest hn.2 a ha' b hb' hab

theorem keys_unique {store : Store} (hn : KeysNodup store) (id : Nat) :
    ∀ a ∈ store.messages, ∀ b ∈ store.messages, (a.1 == id) = true → (b.1 == id) = true → a = b := by
  intro a ha b hb hpa hpb
  have hka : a.1 = id := by simpa using hpa
  have hkb : b.1 = id := by simpa using hpb
  exact eq_of_map_nodup (·.1) store.messages (by unfold KeysNodup at hn; exact hn) a ha b hb (by rw [hka, hkb])

theorem message_filter {store : Store} (hn : KeysNodup store) (q : Nat × StoredMessage → Bool) (id : Nat) :
    ({ store with messages := store.messages.filter q } : Store).message id =
      ((store.messages.find? (·.1 == id)).filter q).map (·.2) := by
  unfold Store.message
  dsimp only
  rw [find?_filter_unique _ _ _ (keys_unique hn id)]

theorem keysNodup_filter {store : Store} (hn : KeysNodup store) (q : Nat × StoredMessage → Bool) :
    KeysNodup { store with messages := store.messages.filter q } := by
  unfold KeysNodup at *
  exact hn.sublist (List.filter_sublist.map _)

theorem keysNodup_cons_erase {store : Store} (hn : KeysNodup store) (id : Nat) (m : StoredMessage) :
    KeysNodup { store with messages := (id, m) :: store.messages.filter (·.1 != id) } := by
  unfold KeysNodup at *
  rw [List.map_cons, List.nodup_cons]
  refine ⟨?_, hn.sublist (List.filter_sublist.map _)⟩
  intro hmem
  obtain ⟨x, hx, hxe⟩ := List.mem_map.mp hmem
  have := (List.mem_filter.mp hx).2
  simp [hxe] at this

theorem keysNodup_put {store : Store} (hn : KeysNodup store) (r : MessageRecord Unit) : KeysNodup (store.put r) :=
  keysNodup_cons_erase hn r.key.id _

theorem keysNodup_erase {store : Store} (hn : KeysNodup store) (id : Nat) : KeysNodup (store.erase id) :=
  keysNodup_filter hn _

theorem keysNodup_applyUpdate {store : Store} (hn : KeysNodup store) (u : UpdateRecord Unit) :
    KeysNodup (store.applyUpdate u) := by
  unfold Store.applyUpdate
  split
  · exact keysNodup_put hn _
  · unfold Store.edit; split
    · exact keysNodup_put hn _
    · exact hn
  · rw [← Array.foldl_toList]
    rename_i ids _
    have : ∀ (l : List Nat) (x : Store), KeysNodup x → KeysNodup (l.foldl Store.erase x) := by
      intro l; induction l with
      | nil => intro x hx; exact hx
      | cons i rest ih => intro x hx; exact ih _ (keysNodup_erase hx i)
    exact this _ _ hn
  · exact hn
  · exact hn

theorem keysNodup_apply {store : Store} (hn : KeysNodup store) (p : WritePlan Unit) : KeysNodup (store.apply p) := by
  have hm : ∀ (rs : List (MessageRecord Unit)) (x : Store), KeysNodup x → KeysNodup (rs.foldl Store.put x) := by
    intro rs; induction rs with
    | nil => intro x hx; exact hx
    | cons r rest ih => intro x hx; exact ih _ (keysNodup_put hx r)
  have hu : ∀ (us : List (UpdateRecord Unit)) (x : Store), KeysNodup x → KeysNodup (us.foldl Store.applyUpdate x) := by
    intro us; induction us with
    | nil => intro x hx; exact hx
    | cons u rest ih => intro x hx; exact ih _ (keysNodup_applyUpdate hx u)
  have hc : KeysNodup (p.updates.foldl Store.applyUpdate (p.messages.foldl Store.put store)) := by
    rw [← Array.foldl_toList, ← Array.foldl_toList]; exact hu _ _ (hm _ _ hn)
  unfold Store.apply
  split
  · exact hc
  · exact hc

/-! ### The reset's steps, for one id -/

theorem message_dropGhostTail {store : Store} (hn : KeysNodup store) (t : ResetTop) (id : Nat) :
    (store.dropGhostTail t).message id =
      match store.message id with
      | some m => if m.peer == t.peer && t.top.all (· < id) then none else some m
      | none => none := by
  unfold Store.dropGhostTail
  rw [message_filter hn]
  unfold Store.message
  cases hf : store.messages.find? (·.1 == id) with
  | none => rfl
  | some x =>
    have hk : x.1 = id := by simpa using List.find?_some hf
    cases hc : (x.2.peer == t.peer && t.top.all (· < id)) <;> simp [Option.filter, hk, hc]

theorem keysNodup_dropGhostTail {store : Store} (hn : KeysNodup store) (t : ResetTop) :
    KeysNodup (store.dropGhostTail t) := keysNodup_filter hn _

theorem message_putTop (store : Store) (t : ResetTop) (id : Nat) :
    (store.putTop t).message id =
      match t.top, t.message with
      | some k, some m => if k = id then some m else store.message id
      | some k, none => if k = id then none else store.message id
      | none, _ => store.message id := by
  unfold Store.putTop
  cases ht : t.top with
  | none => rfl
  | some k =>
    cases hm : t.message with
    | none => exact message_erase store k id
    | some m =>
      show ({ store with messages := (k, m) :: store.messages.filter (·.1 != k) } : Store).message id = _
      unfold Store.message
      by_cases hk : k = id
      · subst hk; simp
      · have hne : (k == id) = false := by simpa using hk
        simp only [List.find?_cons, hne, hk, ↓reduceIte]
        rw [find?_filter_of _ _ _ (fun x hx => by simp at hx; simp [hx]; exact Ne.symm hk)]

theorem keysNodup_putTop {store : Store} (hn : KeysNodup store) (t : ResetTop) : KeysNodup (store.putTop t) := by
  unfold Store.putTop
  split
  · exact keysNodup_cons_erase hn _ _
  · exact keysNodup_filter hn _
  · exact hn

/-- The reset's fold for one id whose chat's tops are all `tq` (the dialogs answer gives one top per chat), when no
other chat's top is that id and every message the store holds for it, or `tq` stores, is in `tq`'s chat. -/
theorem resetFold (L : List ResetTop) (tq : ResetTop) (id k : Nat) (hk : tq.top = some k) (hle : k ≤ id)
    (hq : ∀ t ∈ L, t.peer = tq.peer → t = tq) (hid : ∀ t ∈ L, t.top = some id → t.peer = tq.peer)
    (hmsg : ∀ m, tq.message = some m → m.peer = tq.peer) :
    ∀ (X : Store), KeysNodup X → (∀ m, X.message id = some m → m.peer = tq.peer) →
      (L.foldl (fun st t => (st.dropGhostTail t).putTop t) X).message id =
        if tq ∈ L then (if k = id then tq.message else none) else X.message id := by
  induction L with
  | nil => intro X _ _; simp
  | cons t rest ih =>
    intro X hn hX
    have hq' : ∀ t' ∈ rest, t'.peer = tq.peer → t' = tq := fun t' h => hq t' (List.mem_cons_of_mem t h)
    have hid' : ∀ t' ∈ rest, t'.top = some id → t'.peer = tq.peer := fun t' h => hid t' (List.mem_cons_of_mem t h)
    simp only [List.foldl_cons]
    have hn' := keysNodup_putTop (keysNodup_dropGhostTail hn t) t
    -- the value after this step
    have hstep : ((X.dropGhostTail t).putTop t).message id =
        if t.peer = tq.peer then (if k = id then tq.message else none) else X.message id := by
      rw [message_putTop, message_dropGhostTail hn]
      by_cases hp : t.peer = tq.peer
      · have ht := hq t (List.mem_cons_self ..) hp
        subst ht
        rw [if_pos rfl, hk]
        by_cases hki : k = id
        · subst hki
          cases hm : t.message with
          | some m => simp
          | none => simp
        · have hlt : k < id := Nat.lt_of_le_of_ne hle hki
          rw [if_neg hki]
          cases hm : t.message with
          | some m =>
            simp only [hki, ↓reduceIte]
            cases hx : X.message id with
            | none => rfl
            | some x => simp [hX x hx, hk, hlt]
          | none =>
            simp only [hki, ↓reduceIte]
            cases hx : X.message id with
            | none => rfl
            | some x => simp [hX x hx, hk, hlt]
      · rw [if_neg hp]
        have hdrop : (match X.message id with
            | some m => if m.peer == t.peer && t.top.all (· < id) then none else some m
            | none => none) = X.message id := by
          cases hx : X.message id with
          | none => rfl
          | some x =>
            have : (x.peer == t.peer) = false := by
              rw [hX x hx]; simpa using Ne.symm hp
            simp [this]
        rw [hdrop]
        cases htop : t.top with
        | none => rfl
        | some j =>
          have hj : j ≠ id := by
            intro hj; subst hj; exact hp (hid t (List.mem_cons_self ..) htop)
          cases t.message <;> simp [hj]
    have hX' : ∀ m, ((X.dropGhostTail t).putTop t).message id = some m → m.peer = tq.peer := by
      intro m hm
      rw [hstep] at hm
      split at hm
      · split at hm
        · exact hmsg m hm
        · cases hm
      · exact hX m hm
    rw [ih hq' hid' _ hn' hX', hstep]
    by_cases hp : t.peer = tq.peer
    · have ht := hq t (List.mem_cons_self ..) hp
      subst ht
      simp
    · have hne : t ≠ tq := fun h => hp (h ▸ rfl)
      rw [if_neg hp]
      by_cases hmem : tq ∈ rest
      · rw [if_pos hmem, if_pos (List.mem_cons_of_mem t hmem)]
      · rw [if_neg hmem, if_neg (by simp [List.mem_cons, Ne.symm hne, hmem])]

theorem keysNodup_fold (L : List ResetTop) : ∀ X : Store, KeysNodup X →
    KeysNodup (L.foldl (fun st t => (st.dropGhostTail t).putTop t) X) := by
  induction L with
  | nil => intro X hX; exact hX
  | cons t rest ih => intro X hX; exact ih _ (keysNodup_putTop (keysNodup_dropGhostTail hX t) t)

theorem holes_fold (L : List ResetTop) : ∀ X : Store,
    (L.foldl (fun st t => (st.dropGhostTail t).putTop t) X).holes = X.holes := by
  induction L with
  | nil => intro X; rfl
  | cons t rest ih =>
    intro X; simp only [List.foldl_cons]; rw [ih]
    unfold Store.putTop Store.dropGhostTail; split <;> rfl

/-- What the reset's fold leaves for an id: the store's value, or a top's message for it. -/
theorem fold_value (L : List ResetTop) (id : Nat) : ∀ X : Store, KeysNodup X → ∀ v,
    (L.foldl (fun st t => (st.dropGhostTail t).putTop t) X).message id = some v →
      X.message id = some v ∨ ∃ t ∈ L, t.top = some id ∧ t.message = some v := by
  induction L with
  | nil => intro X _ v h; exact .inl h
  | cons t rest ih =>
    intro X hn v h
    simp only [List.foldl_cons] at h
    rcases ih _ (keysNodup_putTop (keysNodup_dropGhostTail hn t) t) v h with h | ⟨t', ht', h1, h2⟩
    · rw [message_putTop, message_dropGhostTail hn] at h
      cases htop : t.top with
      | none =>
        rw [htop] at h; simp only at h
        cases hx : X.message id with
        | none => rw [hx] at h; cases h
        | some x => rw [hx] at h; simp at h; exact .inl (by rw [h.2])
      | some k =>
        cases hm : t.message with
        | none =>
          rw [htop, hm] at h; simp only at h
          split at h
          · cases h
          · cases hx : X.message id with
            | none => rw [hx] at h; cases h
            | some x => rw [hx] at h; simp at h; exact .inl (by rw [h.2])
        | some m =>
          rw [htop, hm] at h; simp only at h
          split at h
          · rename_i hk; exact .inr ⟨t, List.mem_cons_self .., by rw [htop, hk], by rw [hm]; exact h⟩
          · cases hx : X.message id with
            | none => rw [hx] at h; cases h
            | some x => rw [hx] at h; simp at h; exact .inl (by rw [h.2])
    · exact .inr ⟨t', List.mem_cons_of_mem t ht', h1, h2⟩

/-! ### The server's chats, tops and peers -/

theorem toPeerId_inj {a b : Peer} (ha : a ≠ .selfUser) (hb : b ≠ .selfUser) (h : a.toPeerId = b.toPeerId) : a = b := by
  cases a <;> cases b <;> simp_all [Peer.toPeerId]

theorem shape_chat_not_self {shape : Shape} {c : Peer} (hc : c ∈ shape.accountChats) : c ≠ .selfUser := by
  unfold Shape.accountChats at hc
  simp only [List.mem_append, List.mem_map] at hc
  rcases hc with ⟨_, _, rfl⟩ | ⟨_, _, rfl⟩ <;> simp

theorem Shape.accountChats_nodup {shape : Shape} (h : shape.chats.Nodup) : shape.accountChats.Nodup :=
  h.sublist (by unfold Shape.chats; exact List.sublist_append_left _ _)

theorem chat_unique {s : Server} (hnd : (s.chats.map (·.peer)).Nodup) {st st' : ChatState} (hst : st ∈ s.chats)
    (hst' : st' ∈ s.chats) (hp : st.peer = st'.peer) : st = st' :=
  eq_of_map_nodup _ _ hnd _ hst _ hst' hp

theorem chat?_of_mem {s : Server} (hnc : ∀ st ∈ s.chats, st.peer.isChannel = false)
    (hnd : (s.chats.map (·.peer)).Nodup) {st : ChatState} (hst : st ∈ s.chats) :
    s.chat? st.peer = some st := by
  rw [chat?_account s (hnc st hst)]
  cases hf : s.chats.find? (·.peer == st.peer) with
  | none => exact absurd (List.find?_eq_none.mp hf st hst) (by simp)
  | some st' =>
    have hm := List.mem_of_find?_eq_some hf
    have hp : st'.peer = st.peer := by simpa using List.find?_some hf
    rw [chat_unique hnd hm hst hp]

/-- A message the server holds, in its chat's state. -/
theorem record_in_chat {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {id : Nat} {m : Message} (hm : s.accountMessage? id = some m) :
    ∃ st ∈ s.chats, st.peer = m.chat ∧ m ∈ st.messages ∧ m.id = id := by
  have g := good_of_reachable h
  rw [accountMessage?_eq g.noChannels] at hm
  obtain ⟨st, hst, hf⟩ := List.exists_of_findSome?_eq_some hm
  unfold findIn at hf
  have hmem := List.mem_of_find?_eq_some hf
  have hid : m.id = id := by simpa using List.find?_some hf
  exact ⟨st, hst, ((chatsTrue_of_reachable h) st hst m hmem).1.symm, hmem, hid⟩

theorem id_unique_in_chat {l : List Message} (hs : l.Pairwise (fun a b => a.id < b.id)) {a b : Message} (ha : a ∈ l)
    (hb : b ∈ l) (hid : a.id = b.id) : a = b := by
  have hn : (l.map (·.id)).Nodup := by
    rw [List.Nodup, List.pairwise_map]; exact hs.imp (fun h => Nat.ne_of_lt h)
  exact eq_of_map_nodup _ _ hn a ha b hb hid

theorem le_getLast {l : List Message} (hs : l.Pairwise (fun a b => a.id < b.id)) {m x : Message}
    (hl : l.getLast? = some m) (hx : x ∈ l) : x.id ≤ m.id := by
  obtain ⟨init, rfl⟩ := List.getLast?_eq_some_iff.mp hl
  rcases List.mem_append.mp hx with hx | hx
  · exact Nat.le_of_lt (List.pairwise_append.mp hs |>.2.2 x hx m (List.mem_singleton_self m))
  · simp at hx; subst hx; exact Nat.le_refl _

/-- A chat's top: its newest message (the largest id), or, with no message, its kept cleared top. -/
theorem top_cases {s : Server} {ch : Peer} {st : ChatState} (hchat : s.chat? ch = some st)
    (hs : st.messages.Pairwise (fun a b => a.id < b.id)) {T : Top} (ht : s.top? ch = some T) :
    (∃ m ∈ st.messages, T.message = .message m.wire ∧ T.id = m.id ∧ ∀ x ∈ st.messages, x.id ≤ m.id) ∨
    (st.messages = [] ∧ ∃ c, st.clearedTop = some c ∧ T.id = c.id ∧ T.message = .historyClear ch c.id c.date) := by
  unfold Server.top? Server.messagesOf at ht
  rw [hchat] at ht
  simp only at ht
  cases hl : st.messages.getLast? with
  | some m =>
    rw [hl] at ht; simp only [Option.some.injEq] at ht; subst ht
    exact .inl ⟨m, List.mem_of_getLast? hl, rfl, rfl, fun x hx => le_getLast hs hl hx⟩
  | none =>
    rw [hl] at ht
    unfold Server.clearedTop at ht
    rw [hchat] at ht
    simp only [Option.bind_some, Option.map_eq_some_iff] at ht
    obtain ⟨c, hc, rfl⟩ := ht
    exact .inr ⟨List.getLast?_eq_none_iff.mp hl, c, hc, rfl, rfl⟩

/-! ### The reset's write -/

theorem creation_entry {log : List LogEntry} {id : Nat} {ch : Peer} (h : creationChat log id = some ch) :
    ∃ e ∈ log, e.creates id = true ∧ ∃ m, e.event = .newMessage m ∧ m.chat = ch := by
  unfold creationChat at h
  cases hf : log.find? (·.creates id) with
  | none => rw [hf] at h; cases h
  | some e =>
    rw [hf] at h
    refine ⟨e, List.mem_of_find?_eq_some hf, by simpa using List.find?_some hf, ?_⟩
    simp only [Option.bind_some, LogEntry.createdChat] at h
    cases hev : e.event with
    | newMessage m => rw [hev] at h; simp at h; exact ⟨m, rfl, h⟩
    | edit m => rw [hev] at h; cases h
    | delete _ _ => rw [hev] at h; cases h

/-- The tops of a reset's answer whose page lists `listed`'s chats (`World.resetTops`, M8a). -/
def pageTops (sa : Server) (listed : Peer → Bool) : List ResetTop :=
  sa.chats.map fun st => { sa.resetTop st.peer with listed := listed st.peer }

/-- The reset's fold skips the chats its page leaves out: it is the old fold over the listed ones. -/
theorem fold_listed (L : List ResetTop) : ∀ X : Store,
    L.foldl (fun st t => if t.listed then (st.dropGhostTail t).putTop t else st) X =
      (L.filter (·.listed)).foldl (fun st t => (st.dropGhostTail t).putTop t) X := by
  induction L with
  | nil => intro X; rfl
  | cons t rest ih =>
    intro X
    cases h : t.listed with
    | true => rw [List.filter_cons_of_pos (by simp [h])]; simp only [List.foldl_cons, h, ↓reduceIte]; exact ih _
    | false => rw [List.filter_cons_of_neg (by simp [h])]; simp only [List.foldl_cons, h, Bool.false_eq_true, ↓reduceIte]; exact ih _

theorem maxFold_ge (peer : PeerId) : ∀ (msgs : List (Nat × StoredMessage)) (acc : Nat),
    acc ≤ msgs.foldl (fun acc m => if m.2.peer == peer then max acc m.1 else acc) acc ∧
    ∀ x ∈ msgs, x.2.peer = peer → x.1 ≤ msgs.foldl (fun acc m => if m.2.peer == peer then max acc m.1 else acc) acc := by
  intro msgs
  induction msgs with
  | nil => intro acc; simp
  | cons m rest ih =>
    intro acc
    simp only [List.foldl_cons]
    obtain ⟨h1, h2⟩ := ih (if m.2.peer == peer then max acc m.1 else acc)
    have hacc : acc ≤ (if m.2.peer == peer then max acc m.1 else acc) := by split <;> omega
    refine ⟨Nat.le_trans hacc h1, fun x hx hp => ?_⟩
    rcases List.mem_cons.mp hx with rfl | hx
    · have : x.1 ≤ (if x.2.peer == peer then max acc x.1 else acc) := by simp [hp]; exact Nat.le_max_right _ _
      exact Nat.le_trans this h1
    · exact h2 x hx hp

/-- A stored message of chat `peer` is at most its newest stored id. -/
theorem le_maxStoredId {store : Store} {id : Nat} {m : StoredMessage} (hm : store.message id = some m)
    {peer : PeerId} (hp : m.peer = peer) : id ≤ store.maxStoredId peer := by
  unfold Store.message at hm
  obtain ⟨x, hx, hxm⟩ := Option.map_eq_some_iff.mp hm
  have hmem := List.mem_of_find?_eq_some hx
  have hid : x.1 = id := by simpa using List.find?_some hx
  have := (maxFold_ge peer store.messages 0).2 x hmem (by rw [hxm, hp])
  rw [hid] at this
  exact this

theorem mem_listedTops {sa : Server} {listed : Peer → Bool} {t : ResetTop} :
    t ∈ (pageTops sa listed).filter (·.listed) ↔
      ∃ st ∈ sa.chats, listed st.peer = true ∧ t = { sa.resetTop st.peer with listed := true } := by
  unfold pageTops
  constructor
  · intro ht
    obtain ⟨hm, hl⟩ := List.mem_filter.mp ht
    obtain ⟨st, hst, rfl⟩ := List.mem_map.mp hm
    simp only at hl
    exact ⟨st, hst, hl, by rw [hl]⟩
  · rintro ⟨st, hst, hl, rfl⟩
    exact List.mem_filter.mpr ⟨List.mem_map.mpr ⟨st, hst, by rw [hl]⟩, rfl⟩

/-- The reset's write, from the dialogs answer of an earlier server `sa` whose page lists `listed`'s chats, and a pts
`P ≤ sa.pts`: a store `X` holding what it writes (the account reset's, or a first launch's with a whole state, M8a)
agrees outside its holes with the current server `s`, at `P`, and keeps every stored message in its chat. A listed chat
is as before; a chat the page leaves out keeps what it holds under a hole over every id up to its top and its newest
stored id, so an id above them is one it does not hold, and the server's, when it has it, was created after the
answer. -/
theorem resetCore {shape : Shape} (hnd : shape.chats.Nodup) {sa s : Server}
    (ha : ServerReachable shape sa) (h : ServerReachable shape s) {more : List LogEntry}
    (hmore : s.accountLog = sa.accountLog ++ more) {P : Nat} (hP : P ≤ sa.pts) {store : Store}
    (hp : PeersTrue store s) (hn : KeysNodup store) (listed : Peer → Bool) {X : Store}
    (hXmsg : ∀ id, X.message id = (store.resetTo (pageTops sa listed) P).message id)
    (hXholes : X.holes = (store.resetTo (pageTops sa listed) P).holes) (hXpts : X.pts = P) :
    (∀ id, hiddenB X s id = true ∨ ClausesAt X X.pts s id) ∧ PeersTrue X s := by
  have ga := good_of_reachable ha
  have g := good_of_reachable h
  have hnda : (sa.chats.map (·.peer)).Nodup := by rw [ga.peers]; exact Shape.accountChats_nodup hnd
  have hsorta := sortedChats_of_reachable ha
  have hcta := chatsTrue_of_reachable ha
  have hcla := clearedTrue_of_reachable ha
  have hpeers : s.chats.map (·.peer) = sa.chats.map (·.peer) := by rw [g.peers, ga.peers]
  generalize htopsDef : (pageTops sa listed).filter (·.listed) = tops
  have hmsgEq : ∀ id, X.message id = (tops.foldl (fun st t => (st.dropGhostTail t).putTop t) store).message id := by
    intro id; rw [hXmsg, ← htopsDef, ← fold_listed]; rfl
  have hholes : X.holes = store.holes ++ (pageTops sa listed).map (ResetTop.hole store) := by
    rw [hXholes]
    show ((pageTops sa listed).foldl (fun s t => if t.listed then (s.dropGhostTail t).putTop t else s) store).holes ++ _ = _
    rw [fold_listed, holes_fold]
  have notSelf : ∀ st ∈ sa.chats, st.peer ≠ .selfUser := fun st hst =>
    shape_chat_not_self (by rw [← ga.peers]; exact List.mem_map_of_mem hst)
  have topChat : ∀ st ∈ sa.chats, ∀ id, (sa.resetTop st.peer).top = some id →
      creationChat sa.accountLog id = some st.peer := by
    intro st hst id htop
    unfold Server.resetTop at htop; simp only [Option.map_eq_some_iff] at htop
    obtain ⟨T, hT, rfl⟩ := htop
    rcases top_cases (chat?_of_mem ga.noChannels hnda hst) (hsorta st hst) hT with ⟨m, hm, _, hid, _⟩ | ⟨_, c, hcl, hid, _⟩
    · rw [hid]; exact (hcta st hst m hm).2
    · rw [hid]; exact hcla st hst c hcl
  have topMsg : ∀ st ∈ sa.chats, ∀ v, (sa.resetTop st.peer).message = some v →
      ∃ m ∈ st.messages, v = StoredMessage.ofMessage m ∧ (sa.resetTop st.peer).top = some m.id ∧
        ∀ x ∈ st.messages, x.id ≤ m.id := by
    intro st hst v hv
    unfold Server.resetTop at hv ⊢
    simp only [Option.bind_eq_some_iff] at hv
    obtain ⟨T, hT, hv⟩ := hv
    rcases top_cases (chat?_of_mem ga.noChannels hnda hst) (hsorta st hst) hT with ⟨m, hm, hmsg, hid, hle⟩ | ⟨_, c, _, _, hmsg⟩
    · rw [hmsg] at hv; simp only [Option.some.injEq] at hv
      exact ⟨m, hm, by rw [← hv, ofRecord_wire], by simp [hT, hid], hle⟩
    · rw [hmsg] at hv; cases hv
  -- every top the fold writes is a listed chat's
  have tops_of : ∀ t ∈ tops, ∃ st ∈ sa.chats, listed st.peer = true ∧ t.peer = st.peer.toPeerId ∧
      t.top = (sa.resetTop st.peer).top ∧ t.message = (sa.resetTop st.peer).message := by
    intro t ht
    rw [← htopsDef] at ht
    obtain ⟨st, hst, hl, rfl⟩ := mem_listedTops.mp ht
    exact ⟨st, hst, hl, rfl, rfl, rfl⟩
  refine ⟨fun id => ?_, ?_⟩
  · by_cases hhid : hiddenB X s id = true
    · exact .inl hhid
    right
    unfold ClausesAt
    rw [hXpts, hmsgEq id]
    cases hcc : creationChat s.accountLog id with
    | none =>
      have hr : s.record id = none := by
        cases hrr : s.accountMessage? id with
        | none => unfold Server.record; rw [hrr]; rfl
        | some m => have := creationChat_of_record h hrr; rw [hcc] at this; cases this
      have hv : (tops.foldl (fun st t => (st.dropGhostTail t).putTop t) store).message id = none := by
        cases hfv : (tops.foldl (fun st t => (st.dropGhostTail t).putTop t) store).message id with
        | none => rfl
        | some v =>
          rcases fold_value tops id store hn v hfv with h1 | ⟨t, ht, htop, _⟩
          · obtain ⟨c, hc', _⟩ := hp id v h1; rw [hcc] at hc'; cases hc'
          · obtain ⟨st, hst, _, _, htt, _⟩ := tops_of t ht
            rw [htt] at htop
            have := creationChat_append (topChat st hst id htop) more
            rw [← hmore, hcc] at this; cases this
      rw [hv, hr]; exact ⟨fun _ => rfl, fun h => by simp at h⟩
    | some ch =>
      obtain ⟨c₀, hc₀, hc₀cr, m₀, hev₀, hch₀⟩ := creation_entry hcc
      have hchmem : ch ∈ sa.chats.map (·.peer) := by
        have := entriesInChats_of_reachable h c₀ hc₀ m₀ (by simp [LogEntry.message?, hev₀])
        rw [hpeers, hch₀] at this; exact this
      obtain ⟨stc, hstc, hpc⟩ := List.mem_map.mp hchmem
      -- the id is in a chat of `sa` at the time of its answer when it was created by then and still exists
      have inChat : ∀ v, s.record id = some v → (∃ c ∈ sa.accountLog, c.creates id = true) →
          ∃ m' ∈ stc.messages, m'.id = id := by
        intro v hv hcr
        cases hra : sa.record id with
        | none => have := record_none_extend ha h hmore hra hcr; rw [this] at hv; cases hv
        | some _ =>
          unfold Server.record at hra
          obtain ⟨m', hm', _⟩ := Option.map_eq_some_iff.mp hra
          obtain ⟨st', hst', hpeer', hm'mem, hm'id⟩ := record_in_chat ha hm'
          have hch' : m'.chat = ch := by
            have := creationChat_append (creationChat_of_record ha hm') more
            rw [← hmore, hcc] at this; cases this; rfl
          have : st' = stc := chat_unique hnda hst' hstc (by rw [hpeer', hch', hpc])
          subst this; exact ⟨m', hm'mem, hm'id⟩
      -- created after the answer: above the reply pts
      have createdLate : c₀ ∉ sa.accountLog → P < c₀.pts := by
        intro hnot
        rw [hmore] at hc₀
        rcases List.mem_append.mp hc₀ with h1 | h1
        · exact absurd h1 hnot
        · have := more_above ha h hmore c₀ h1; omega
      -- an id of `ch` above every id `ch` had at the answer: absent then, created after if the server has it
      have above : (∀ m' ∈ stc.messages, m'.id < id) →
          ((∀ e ∈ s.accountLog, P < e.pts → e.touches id = false) → none = s.record id) ∧
          ((s.record id).isSome → (∃ e ∈ s.accountLog, e.pts ≤ P ∧ e.creates id = true) → (none : Option StoredMessage).isSome) := by
        intro hmax
        refine ⟨fun hun => ?_, fun hr hcr => ?_⟩
        · cases hrr : s.record id with
          | none => rfl
          | some v =>
            exfalso
            by_cases hin : c₀ ∈ sa.accountLog
            · obtain ⟨m', hm', hid'⟩ := inChat v hrr ⟨c₀, hin, hc₀cr⟩
              have := hmax m' hm'; omega
            · have := hun c₀ hc₀ (createdLate hin)
              rw [creates_touches hc₀cr] at this; cases this
        · exfalso
          obtain ⟨v, hv⟩ := Option.isSome_iff_exists.mp hr
          obtain ⟨c₁, hc₁, hc₁le, hc₁cr⟩ := hcr
          have hin : c₁ ∈ sa.accountLog := by
            rw [hmore] at hc₁
            rcases List.mem_append.mp hc₁ with h1 | h1
            · exact h1
            · have := more_above ha h hmore c₁ h1; omega
          obtain ⟨m', hm', hid'⟩ := inChat v hv ⟨c₁, hin, hc₁cr⟩
          have := hmax m' hm'; omega
      -- the chat's hole in `X`
      have holeIn : ∀ b, (ch.toPeerId, b) ∈ (pageTops sa listed).map (ResetTop.hole store) → ¬ (b.all (id < ·) = true) := by
        intro b hb hall
        apply hhid
        unfold hiddenB Store.inHole; rw [hcc, hholes]
        apply List.any_eq_true.mpr
        refine ⟨(ch.toPeerId, b), List.mem_append_right _ hb, ?_⟩
        simp [hall]
      have pageMem : (sa.resetTop ch).hole store ∈ (pageTops sa listed).map (ResetTop.hole store) ∨ True := .inr trivial
      clear pageMem
      cases hl : listed ch with
      | false =>
        -- a chat the page leaves out: its hole's bound is above `id`'s, if `id` were in it
        have hmemHole : (ch.toPeerId, some (max ((sa.resetTop ch).top.getD 0) (store.maxStoredId ch.toPeerId) + 1)) ∈
            (pageTops sa listed).map (ResetTop.hole store) := by
          unfold pageTops
          refine List.mem_map.mpr ⟨{ sa.resetTop stc.peer with listed := listed stc.peer },
            List.mem_map.mpr ⟨stc, hstc, rfl⟩, ?_⟩
          rw [hpc]; unfold ResetTop.hole; simp [hl, Server.resetTop]
        have hge := holeIn _ hmemHole
        simp only [Option.all_some, decide_eq_true_eq, Nat.not_lt] at hge
        -- the store holds nothing of `ch` at `id`, and the fold writes nothing there
        have hstored : store.message id = none := by
          cases hsm : store.message id with
          | none => rfl
          | some m =>
            obtain ⟨c', hc', hpeer⟩ := hp id m hsm
            rw [hcc] at hc'; cases hc'
            have := le_maxStoredId hsm hpeer.symm; omega
        have hfold : (tops.foldl (fun st t => (st.dropGhostTail t).putTop t) store).message id = none := by
          cases hfv : (tops.foldl (fun st t => (st.dropGhostTail t).putTop t) store).message id with
          | none => rfl
          | some v =>
            rcases fold_value tops id store hn v hfv with h1 | ⟨t, ht, htop, _⟩
            · rw [hstored] at h1; cases h1
            · obtain ⟨st, hst, hlst, _, htt, _⟩ := tops_of t ht
              rw [htt] at htop
              have hcr := creationChat_append (topChat st hst id htop) more
              rw [← hmore, hcc] at hcr; cases hcr
              exfalso
              have : st = stc := chat_unique hnda hst hstc (by rw [hpc])
              subst this; rw [hpc] at hlst; rw [hl] at hlst; cases hlst
        rw [hfold]
        cases htop : (sa.resetTop ch).top with
        | none =>
          -- the chat had no message at the answer
          have hempty : ∀ m' ∈ stc.messages, False := by
            intro m' hm'
            have hT : (sa.top? ch).isSome := by
              rw [← hpc]
              unfold Server.top? Server.messagesOf
              rw [chat?_of_mem ga.noChannels hnda hstc]
              simp only
              cases hl' : stc.messages.getLast? with
              | some _ => rfl
              | none => rw [List.getLast?_eq_none_iff.mp hl'] at hm'; cases hm'
            unfold Server.resetTop at htop
            obtain ⟨T, hT'⟩ := Option.isSome_iff_exists.mp hT
            rw [hT'] at htop; cases htop
          exact above (fun m' hm' => (hempty m' hm').elim)
        | some k =>
          have hmax : ∀ m' ∈ stc.messages, m'.id ≤ k := by
            intro m' hm'
            have hT : ∃ T, sa.top? ch = some T ∧ T.id = k := by
              unfold Server.resetTop at htop; simp only [Option.map_eq_some_iff] at htop; exact htop
            obtain ⟨T, hT, hTk⟩ := hT
            have hchat : sa.chat? ch = some stc := by rw [← hpc]; exact chat?_of_mem ga.noChannels hnda hstc
            rcases top_cases hchat (hsorta stc hstc) hT with ⟨mm, _, _, hTid, hmx⟩ | ⟨hempty, _, _, _, _⟩
            · have := hmx m' hm'; omega
            · rw [hempty] at hm'; cases hm'
          have hlt : k < id := by rw [htop] at hge; simp at hge; omega
          exact above (fun m' hm' => Nat.lt_of_le_of_lt (hmax m' hm') hlt)
      | true =>
        -- a listed chat, as before
        let tq : ResetTop := { sa.resetTop ch with listed := true }
        have htq : tq ∈ tops := by
          rw [← htopsDef]; exact mem_listedTops.mpr ⟨stc, hstc, by rw [hpc]; exact hl, by rw [hpc]⟩
        have noHole : ¬ ((sa.resetTop ch).top.all (id < ·) = true) := by
          apply holeIn
          unfold pageTops
          refine List.mem_map.mpr ⟨{ sa.resetTop stc.peer with listed := listed stc.peer },
            List.mem_map.mpr ⟨stc, hstc, rfl⟩, ?_⟩
          rw [hpc]; unfold ResetTop.hole; simp [hl, Server.resetTop]
        cases htop : (sa.resetTop ch).top with
        | none => rw [htop] at noHole; exact absurd rfl noHole
        | some k =>
          have hle : k ≤ id := by rw [htop] at noHole; simp at noHole; omega
          have hfold := resetFold tops tq id k htop hle
            (by
              intro t ht hpeq
              obtain ⟨st', hst', hl', htp, htt, htm⟩ := tops_of t ht
              have hpeq' : st'.peer.toPeerId = ch.toPeerId := by rw [← htp]; exact hpeq
              have : st'.peer = ch := toPeerId_inj (notSelf st' hst') (by rw [← hpc]; exact notSelf stc hstc) hpeq'
              rw [← htopsDef] at ht
              obtain ⟨st'', hst'', hl'', rfl⟩ := mem_listedTops.mp ht
              have : st'' = stc := chat_unique hnda hst'' hstc (by
                have h1 : st''.peer.toPeerId = ch.toPeerId := hpeq
                rw [hpc]; exact toPeerId_inj (notSelf st'' hst'') (by rw [← hpc]; exact notSelf stc hstc) h1)
              subst this; rw [hpc])
            (by
              intro t ht htid
              obtain ⟨st', hst', _, htp, htt, _⟩ := tops_of t ht
              rw [htt] at htid
              have := creationChat_append (topChat st' hst' id htid) more
              rw [← hmore, hcc] at this; cases this; exact htp)
            (by
              intro v hv
              change (sa.resetTop ch).message = some v at hv
              change v.peer = (sa.resetTop ch).peer
              rw [← hpc] at hv ⊢
              obtain ⟨m, hm, rfl, _, _⟩ := topMsg stc hstc v hv
              show m.chat.toPeerId = _
              rw [(hcta stc hstc m hm).1]; rfl)
            store hn
            (by
              intro m hm
              obtain ⟨c', hc', hpeer⟩ := hp id m hm
              rw [hcc] at hc'; cases hc'
              rw [← hpeer]; rfl)
          rw [if_pos htq] at hfold
          rw [hfold]
          have hT : ∃ T, sa.top? ch = some T ∧ T.id = k := by
            unfold Server.resetTop at htop; simp only [Option.map_eq_some_iff] at htop; exact htop
          obtain ⟨T, hT, hTk⟩ := hT
          have hchat : sa.chat? ch = some stc := by rw [← hpc]; exact chat?_of_mem ga.noChannels hnda hstc
          rcases top_cases hchat (hsorta stc hstc) hT with ⟨mm, hmm, hTmsg, hTid, hmax⟩ | ⟨hempty, c, hcl, hTid, hTmsg⟩
          · have htqmsg : tq.message = some (StoredMessage.ofMessage mm) := by
              show (sa.resetTop ch).message = _
              unfold Server.resetTop; simp [hT, hTmsg, ofRecord_wire]
            by_cases hki : k = id
            · rw [if_pos hki, htqmsg]
              refine ⟨fun hun => ?_, fun _ _ => rfl⟩
              have hunMore : ∀ x ∈ more, x.touches id = false := fun x hx =>
                hun x (by rw [hmore]; simp [hx]) (by have := more_above ha h hmore x hx; omega)
              rw [record_extend_untouched ha h hmore hunMore]
              have hne := accountMessage?_ne_none ga hstc hmm
              obtain ⟨m', hm'⟩ := Option.ne_none_iff_exists'.mp hne
              obtain ⟨st', hst', hpeer', hm'mem, hm'id⟩ := record_in_chat ha hm'
              have hch' : m'.chat = ch := by
                have := creationChat_append (creationChat_of_record ha hm') more
                rw [← hmore, ← hTid, hTk, hki, hcc] at this; cases this; rfl
              have hstEq : st' = stc := chat_unique hnda hst' hstc (by rw [hpeer', hch', hpc])
              subst hstEq
              have hmEq : m' = mm := id_unique_in_chat (hsorta st' hst') hm'mem hmm hm'id
              subst hmEq
              unfold Server.record; rw [← hki, ← hTk, hTid, hm']; rfl
            · rw [if_neg hki]
              exact above (fun m' hm' => by have := hmax m' hm'; omega)
          · have htqmsg : tq.message = none := by
              show (sa.resetTop ch).message = _
              unfold Server.resetTop; simp [hT, hTmsg]
            have hval : (if k = id then tq.message else none) = none := by
              rw [htqmsg]; split <;> rfl
            rw [hval]
            exact above (fun m' hm' => by rw [hempty] at hm'; cases hm')
  · intro id v hv
    rw [hmsgEq] at hv
    rcases fold_value tops id store hn v hv with h1 | ⟨t, ht, htop, htm⟩
    · exact hp id v h1
    · obtain ⟨st, hst, _, _, htt, htmm⟩ := tops_of t ht
      rw [htt] at htop; rw [htmm] at htm
      obtain ⟨m, hm, hvm, _, _⟩ := topMsg st hst v htm
      refine ⟨st.peer, by rw [hmore]; exact creationChat_append (topChat st hst id htop) more, ?_⟩
      rw [hvm]; show _ = m.chat.toPeerId; rw [(hcta st hst m hm).1]

/-! ### The account reset's write past its answer (phase C2: `Store.resetPastTo`, the core path's) -/

theorem topsFold_listed (L : List ResetTop) : ∀ X : Store,
    L.foldl (fun st t => if t.listed then st.putTop t else st) X = (L.filter (·.listed)).foldl (fun st t => st.putTop t) X := by
  induction L with
  | nil => intro X; rfl
  | cons t rest ih =>
    intro X
    cases h : t.listed with
    | true => rw [List.filter_cons_of_pos (by simp [h])]; simp only [List.foldl_cons, h, ↓reduceIte]; exact ih _
    | false => rw [List.filter_cons_of_neg (by simp [h])]; simp only [List.foldl_cons, h, Bool.false_eq_true, ↓reduceIte]; exact ih _

theorem topsFold_state (L : List ResetTop) : ∀ X : Store, (L.foldl (fun st t => st.putTop t) X).state = X.state := by
  induction L with
  | nil => intro X; rfl
  | cons t rest ih =>
    intro X
    simp only [List.foldl_cons]
    rw [ih]
    unfold Store.putTop; split <;> rfl

theorem topsFold_holes (L : List ResetTop) : ∀ X : Store, (L.foldl (fun st t => st.putTop t) X).holes = X.holes := by
  induction L with
  | nil => intro X; rfl
  | cons t rest ih =>
    intro X
    simp only [List.foldl_cons]
    rw [ih]
    unfold Store.putTop; split <;> rfl

theorem topsFold_keys (L : List ResetTop) : ∀ X : Store, KeysNodup X → KeysNodup (L.foldl (fun st t => st.putTop t) X) := by
  induction L with
  | nil => intro X h; exact h
  | cons t rest ih => intro X h; exact ih _ (keysNodup_putTop h t)

/-- An id no top of `L` names keeps its message through the tops' stores. -/
theorem topsFold_message_of_not_top (L : List ResetTop) (id : Nat) (hnot : ∀ t ∈ L, t.top ≠ some id) :
    ∀ X : Store, (L.foldl (fun st t => st.putTop t) X).message id = X.message id := by
  induction L with
  | nil => intro X; rfl
  | cons t rest ih =>
    intro X
    simp only [List.foldl_cons]
    rw [ih (fun t' ht' => hnot t' (List.mem_cons_of_mem _ ht'))]
    rw [message_putTop]
    have ht := hnot t (List.mem_cons_self ..)
    cases htop : t.top with
    | none => rfl
    | some k =>
      have hk : k ≠ id := fun h => ht (by rw [htop, h])
      cases t.message <;> simp [hk]

theorem topsFold_value (L : List ResetTop) (id : Nat) : ∀ X : Store, ∀ v,
    (L.foldl (fun st t => st.putTop t) X).message id = some v →
      X.message id = some v ∨ ∃ t ∈ L, t.top = some id ∧ t.message = some v := by
  induction L with
  | nil => intro X v h; exact .inl h
  | cons t rest ih =>
    intro X v h
    simp only [List.foldl_cons] at h
    rcases ih (X.putTop t) v h with h1 | ⟨t', ht', htop', hm'⟩
    · rw [message_putTop] at h1
      cases htop : t.top with
      | none => simp only [htop] at h1; exact .inl h1
      | some k =>
        cases hm : t.message with
        | none =>
          simp only [htop, hm] at h1
          by_cases hk : k = id
          · simp [hk] at h1
          · simp only [hk, ↓reduceIte] at h1; exact .inl h1
        | some m =>
          simp only [htop, hm] at h1
          by_cases hk : k = id
          · simp only [hk, ↓reduceIte] at h1; exact .inr ⟨t, List.mem_cons_self .., by rw [htop, hk], by rw [hm, h1]⟩
          · simp only [hk, ↓reduceIte] at h1; exact .inl h1
    · exact .inr ⟨t', List.mem_cons_of_mem _ ht', htop', hm'⟩

theorem inHole_append_holes {store : Store} {peer : PeerId} {id : Nat} (more : List (PeerId × Option Nat))
    (h : store.inHole peer id = true) : ({ store with holes := store.holes ++ more } : Store).inHole peer id = true := by
  unfold Store.inHole at *
  rw [List.any_append]; simp [h]

/-- A message the tops' stores remove was named by a top whose answer carries no message (a cleared chat's top). -/
theorem topsFold_none (L : List ResetTop) (id : Nat) : ∀ X : Store, ∀ m, X.message id = some m →
    (L.foldl (fun st t => st.putTop t) X).message id = none → ∃ t ∈ L, t.top = some id ∧ t.message = none := by
  induction L with
  | nil => intro X m hm h; simp at h; rw [hm] at h; cases h
  | cons t rest ih =>
    intro X m hm h
    simp only [List.foldl_cons] at h
    cases hx : (X.putTop t).message id with
    | some m' =>
      obtain ⟨t', ht', h1, h2⟩ := ih (X.putTop t) m' hx h
      exact ⟨t', List.mem_cons_of_mem _ ht', h1, h2⟩
    | none =>
      rw [message_putTop] at hx
      cases htop : t.top with
      | none => simp only [htop] at hx; rw [hm] at hx; cases hx
      | some k =>
        by_cases hk : k = id
        · cases hmsg : t.message with
          | none => exact ⟨t, List.mem_cons_self .., by rw [htop, hk], hmsg⟩
          | some v => simp [htop, hmsg, hk] at hx
        · cases hmsg : t.message <;> simp [htop, hmsg, hk, hm] at hx

theorem resetPastTo_pts (store : Store) (tops : List ResetTop) : (store.resetPastTo tops).pts = store.pts := by
  show ((tops.foldl (fun st t => if t.listed then st.putTop t else st) store).state.map (·.pts)).getD 0 = _
  rw [topsFold_listed, topsFold_state]; rfl

/-- The write of an account reset whose answer is older than the store (`Store.resetPastTo`: another writer moved the
account past the answer; the core path keeps the stored pts): each listed chat's top stored, nothing deleted, every chat
of the page holed up to the higher of its top and its newest stored id, the stored pts kept. It agrees outside its holes
with the current server wherever the store did: an id the write changes is a listed chat's top, under that chat's new
hole; any other keeps its message, and the pts and the holes only grow. -/
theorem resetPastH {shape : Shape} (hnd : shape.chats.Nodup) {sa s : Server}
    (ha : ServerReachable shape sa) (h : ServerReachable shape s) {more : List LogEntry}
    (hmore : s.accountLog = sa.accountLog ++ more) {store : Store} (hst : store.state.isSome)
    (hag : AgreesH store s) (hp : PeersTrue store s) (hn : KeysNodup store) (listed : Peer → Bool) :
    AgreesH (store.resetPastTo (pageTops sa listed)) s ∧
    PeersTrue (store.resetPastTo (pageTops sa listed)) s ∧
    KeysNodup (store.resetPastTo (pageTops sa listed)) ∧
    (store.resetPastTo (pageTops sa listed)).pts = store.pts := by
  have ga := good_of_reachable ha
  have hnda : (sa.chats.map (·.peer)).Nodup := by rw [ga.peers]; exact Shape.accountChats_nodup hnd
  have hsorta := sortedChats_of_reachable ha
  have hcta := chatsTrue_of_reachable ha
  have hcla := clearedTrue_of_reachable ha
  generalize htopsDef : (pageTops sa listed).filter (·.listed) = tops
  have hwritten : (pageTops sa listed).foldl (fun st t => if t.listed then st.putTop t else st) store =
      tops.foldl (fun st t => st.putTop t) store := by rw [← htopsDef, topsFold_listed]
  have hmsg : ∀ id, (store.resetPastTo (pageTops sa listed)).message id =
      (tops.foldl (fun st t => st.putTop t) store).message id := by
    intro id; unfold Store.resetPastTo; rw [hwritten]; rfl
  have hstate : (store.resetPastTo (pageTops sa listed)).state = store.state := by
    unfold Store.resetPastTo; rw [hwritten]; exact topsFold_state tops store
  have hpts : (store.resetPastTo (pageTops sa listed)).pts = store.pts := by
    unfold Store.pts; rw [hstate]
  have hholes : (store.resetPastTo (pageTops sa listed)).holes = store.holes ++ (pageTops sa listed).map
      (fun t => (t.peer, some (max (t.top.getD 0) (store.maxStoredId t.peer) + 1))) := by
    show ((pageTops sa listed).foldl (fun st t => if t.listed then st.putTop t else st) store).holes ++ _ = _
    rw [hwritten, topsFold_holes]
  have topChat : ∀ st ∈ sa.chats, ∀ id, (sa.resetTop st.peer).top = some id →
      creationChat sa.accountLog id = some st.peer := by
    intro st hst id htop
    unfold Server.resetTop at htop; simp only [Option.map_eq_some_iff] at htop
    obtain ⟨T, hT, rfl⟩ := htop
    rcases top_cases (chat?_of_mem ga.noChannels hnda hst) (hsorta st hst) hT with ⟨m, hm, _, hid, _⟩ | ⟨_, c, hcl, hid, _⟩
    · rw [hid]; exact (hcta st hst m hm).2
    · rw [hid]; exact hcla st hst c hcl
  have topMsg : ∀ st ∈ sa.chats, ∀ v, (sa.resetTop st.peer).message = some v →
      ∃ m ∈ st.messages, v = StoredMessage.ofMessage m := by
    intro st hst v hv
    unfold Server.resetTop at hv
    simp only [Option.bind_eq_some_iff] at hv
    obtain ⟨T, hT, hv⟩ := hv
    rcases top_cases (chat?_of_mem ga.noChannels hnda hst) (hsorta st hst) hT with ⟨m, hm, hmsg, _, _⟩ | ⟨_, c, _, _, hmsg⟩
    · rw [hmsg] at hv; simp only [Option.some.injEq] at hv
      exact ⟨m, hm, by rw [← hv, ofRecord_wire]⟩
    · rw [hmsg] at hv; cases hv
  have tops_of : ∀ t ∈ tops, ∃ st ∈ sa.chats, listed st.peer = true ∧ t.peer = st.peer.toPeerId ∧
      t.top = (sa.resetTop st.peer).top ∧ t.message = (sa.resetTop st.peer).message ∧ t ∈ pageTops sa listed := by
    intro t ht
    have htmem : t ∈ pageTops sa listed := by rw [← htopsDef] at ht; exact (List.mem_filter.mp ht).1
    rw [← htopsDef] at ht
    obtain ⟨st, hst, hl, rfl⟩ := mem_listedTops.mp ht
    exact ⟨st, hst, hl, rfl, rfl, rfl, htmem⟩
  have hidden_mono : ∀ id, hiddenB store s id = true → hiddenB (store.resetPastTo (pageTops sa listed)) s id = true := by
    intro id hh
    unfold hiddenB at *
    cases hc : creationChat s.accountLog id with
    | none => rw [hc] at hh; cases hh
    | some c =>
      rw [hc] at hh
      show (store.resetPastTo (pageTops sa listed)).inHole c.toPeerId id = true
      unfold Store.inHole at *; rw [hholes, List.any_append]; simp [hh]
  refine ⟨⟨fun hnone => ?_, fun id => ?_⟩, ?_, ?_, hpts⟩
  · rw [hstate] at hnone; rw [hnone] at hst; cases hst
  · by_cases htop : ∃ t ∈ tops, t.top = some id
    · obtain ⟨t, ht, htt⟩ := htop
      obtain ⟨st, hst, _, hpeer, htop', _, htmem⟩ := tops_of t ht
      left
      have hcc : creationChat s.accountLog id = some st.peer := by
        rw [hmore]; exact creationChat_append (topChat st hst id (by rw [← htop', htt])) more
      unfold hiddenB; rw [hcc]
      show (store.resetPastTo (pageTops sa listed)).inHole st.peer.toPeerId id = true
      unfold Store.inHole; rw [hholes, List.any_append]
      apply Bool.or_eq_true_iff.mpr; right
      apply List.any_eq_true.mpr
      refine ⟨(t.peer, some (max (t.top.getD 0) (store.maxStoredId t.peer) + 1)), List.mem_map.mpr ⟨t, htmem, rfl⟩, ?_⟩
      simp only [hpeer, beq_self_eq_true, Bool.true_and, Option.all_some, htt, Option.getD_some]
      exact decide_eq_true (by omega)
    · have hnot : ∀ t ∈ tops, t.top ≠ some id := fun t ht h => htop ⟨t, ht, h⟩
      rcases hag.2 id with hh | hcl
      · exact .inl (hidden_mono id hh)
      · right
        unfold ClausesAt at *
        rw [hpts, hmsg, topsFold_message_of_not_top tops id hnot]
        exact hcl
  · intro id v hv
    rw [hmsg] at hv
    rcases topsFold_value tops id store v hv with h1 | ⟨t, ht, htop, htm⟩
    · exact hp id v h1
    · obtain ⟨st, hst, _, _, htt, htmm, _⟩ := tops_of t ht
      rw [htt] at htop; rw [htmm] at htm
      obtain ⟨m, hm, hvm⟩ := topMsg st hst v htm
      refine ⟨st.peer, by rw [hmore]; exact creationChat_append (topChat st hst id htop) more, ?_⟩
      rw [hvm]; show _ = m.chat.toPeerId; rw [(hcta st hst m hm).1]
  · show KeysNodup { (pageTops sa listed).foldl (fun st t => if t.listed then st.putTop t else st) store with holes := _ }
    unfold KeysNodup; show (((pageTops sa listed).foldl (fun st t => if t.listed then st.putTop t else st) store).messages.map (·.1)).Nodup
    rw [hwritten]; exact topsFold_keys tops store hn

/-- The account reset's write (`resetCore` at its reply pts), with one entry per id. -/
theorem resetH {shape : Shape} (hnd : shape.chats.Nodup) {sa s : Server}
    (ha : ServerReachable shape sa) (h : ServerReachable shape s) {more : List LogEntry}
    (hmore : s.accountLog = sa.accountLog ++ more) {P : Nat} (hP : P ≤ sa.pts) {store : Store}
    (hst : store.state.isSome) (hp : PeersTrue store s) (hn : KeysNodup store) (listed : Peer → Bool) :
    AgreesH (store.resetTo (pageTops sa listed) P) s ∧
    PeersTrue (store.resetTo (pageTops sa listed) P) s ∧
    KeysNodup (store.resetTo (pageTops sa listed) P) ∧
    (store.resetTo (pageTops sa listed) P).pts = P := by
  have hpts : (store.resetTo (pageTops sa listed) P).pts = P := by
    obtain ⟨st0, hs0⟩ := Option.isSome_iff_exists.mp hst
    show ((store.state.map fun s => { s with pts := P }).map (·.pts)).getD 0 = P
    rw [hs0]; rfl
  obtain ⟨hcl, hpe⟩ := resetCore hnd ha h hmore hP hp hn listed (fun _ => rfl) rfl hpts
  refine ⟨⟨fun hnone => ?_, hcl⟩, hpe, ?_, hpts⟩
  · obtain ⟨st0, hs0⟩ := Option.isSome_iff_exists.mp hst
    have : (store.resetTo (pageTops sa listed) P).state = some { st0 with pts := P } := by
      show store.state.map _ = _; rw [hs0]; rfl
    rw [this] at hnone; cases hnone
  · show KeysNodup ((pageTops sa listed).foldl (fun s t => if t.listed then (s.dropGhostTail t).putTop t else s) store)
    rw [fold_listed]; exact keysNodup_fold _ store hn

/-- A first launch's write (M8a: `resetCore` at getState's pts, the whole state installed), with one entry per id. -/
theorem firstLaunchH {shape : Shape} (hnd : shape.chats.Nodup) {sa s : Server}
    (ha : ServerReachable shape sa) (h : ServerReachable shape s) {more : List LogEntry}
    (hmore : s.accountLog = sa.accountLog ++ more) {st : AccountState} (hP : st.pts ≤ sa.pts) {store : Store}
    (hp : PeersTrue store s) (hn : KeysNodup store) (listed : Peer → Bool) :
    AgreesH (store.firstLaunchTo (pageTops sa listed) st) s ∧
    PeersTrue (store.firstLaunchTo (pageTops sa listed) st) s ∧
    KeysNodup (store.firstLaunchTo (pageTops sa listed) st) ∧
    (store.firstLaunchTo (pageTops sa listed) st).pts = st.pts := by
  have hpts : (store.firstLaunchTo (pageTops sa listed) st).pts = st.pts := rfl
  obtain ⟨hcl, hpe⟩ := resetCore hnd ha h hmore hP hp hn listed (X := store.firstLaunchTo (pageTops sa listed) st)
    (fun _ => rfl) rfl hpts
  refine ⟨⟨fun hnone => (by cases hnone), hcl⟩, hpe, ?_, hpts⟩
  show KeysNodup ((pageTops sa listed).foldl (fun s t => if t.listed then (s.dropGhostTail t).putTop t else s) store)
  rw [fold_listed]; exact keysNodup_fold _ store hn

end Proofs

import Proofs.One.Domains
import Proofs.World.Reset
import Proofs.World.ChannelCommit
import Proofs.World.ChannelInvariant

/-! The finer store refines M3's at every write (phase C3, Task 4): `sw_refines_always`, every reachable one world's
`rstore` refines its `main.store` (`RStore.Refines`: the same state, the same channel states and owed resets, the same
messages but the kept posts), and with it `sw_rstore_state`. Each write is a pointwise update of both stores' messages,
matched with M3's own lemmas (`message_put`, `message_erase`, `cs_message_put`, `cs_writeHole_message`, …): the account
rows over `AcctRef`, the channel rows over `ChanRef`. Only the account reset's ghost tail filters on a message's value,
so it alone reads M3's `KeysNodup`. -/

namespace Proofs

open Model SyncCore

/-! ### Lookups after each write -/

theorem datesLookup_filter_ne {β : Type} (l : List (Nat × β)) (k j : Nat) (h : j ≠ k) :
    (l.filter (·.1 != k)).lookup j = l.lookup j := by
  induction l with
  | nil => rfl
  | cons x xs ih =>
    by_cases hx : x.1 = k
    · rw [List.filter_cons_of_neg (by simp [hx]), ih]
      have : (j == x.1) = false := by rw [hx]; simpa using h
      simp [List.lookup, this]
    · rw [List.filter_cons_of_pos (by simpa using hx)]
      by_cases hj : j = x.1
      · simp [List.lookup, hj]
      · have : (j == x.1) = false := by simpa using hj
        simp [List.lookup, this, ih]

theorem lookup_filter_eq {β : Type} (l : List (Nat × β)) (k : Nat) : (l.filter (·.1 != k)).lookup k = none := by
  induction l with
  | nil => rfl
  | cons x xs ih =>
    by_cases hx : x.1 = k
    · rw [List.filter_cons_of_neg (by simp [hx]), ih]
    · rw [List.filter_cons_of_pos (by simpa using hx)]
      have : (k == x.1) = false := by simpa using Ne.symm hx
      simp [List.lookup, this, ih]

theorem putDate_lookup (c : RChat) (id : Nat) (m : StoredMessage) (j : Nat) :
    (c.putDate id m).dates.lookup j = if j = id then some m else c.dates.lookup j := by
  unfold RChat.putDate
  by_cases h : j = id
  · subst h; simp [List.lookup]
  · have : (j == id) = false := by simpa using h
    simp only [List.lookup, this, if_neg h]
    exact datesLookup_filter_ne _ _ _ h

theorem eraseDate_lookup (c : RChat) (id j : Nat) :
    (c.eraseDate id).dates.lookup j = if j = id then none else c.dates.lookup j := by
  unfold RChat.eraseDate
  by_cases h : j = id
  · subst h; rw [if_pos rfl]; exact lookup_filter_eq _ _
  · rw [if_neg h]; exact datesLookup_filter_ne _ _ _ h

theorem delete_dates (c : RChat) (id : Nat) : (c.delete id).dates = (c.eraseDate id).dates := rfl

theorem withHistory_dates (c : RChat) (h : HStore) : (c.withHistory h).dates = c.dates := rfl

theorem deliverHistory_dates (m : Nat → List Space) (c : RChat) (ids : List Nat) : (c.deliverHistory m ids).dates = c.dates := rfl

theorem chat_setChat (r : RStore) (p q : PeerId) (c : RChat) : (r.setChat p c).chat q = if q = p then c else r.chat q := by
  unfold RStore.setChat RStore.chat
  by_cases h : q = p
  · subst h; simp [List.lookup]
  · have : (q == p) = false := by simpa using h
    simp only [List.lookup, this, if_neg h]
    congr 1
    clear this
    induction r.chats with
    | nil => rfl
    | cons x xs ih =>
      by_cases hx : x.1 = p
      · rw [List.filter_cons_of_neg (by simp [hx]), ih]
        have : (q == x.1) = false := by rw [hx]; simpa using h
        simp [List.lookup, this]
      · rw [List.filter_cons_of_pos (by simpa using hx)]
        by_cases hq : q = x.1
        · simp [List.lookup, hq]
        · have : (q == x.1) = false := by simpa using hq
          simp [List.lookup, this, ih]

theorem lookup_map_snd {α β γ : Type} [BEq α] (l : List (α × β)) (f : β → γ) (q : α) :
    (l.map fun x => (x.1, f x.2)).lookup q = (l.lookup q).map f := by
  induction l with
  | nil => rfl
  | cons x xs ih =>
    cases h : q == x.1 <;> simp [List.lookup, h, ih]

theorem chat_mapChats (r : RStore) (f : RChat → RChat) (hf : f {} = {}) (q : PeerId) :
    ({ r with chats := r.chats.map fun x => (x.1, f x.2) } : RStore).chat q = f (r.chat q) := by
  unfold RStore.chat
  dsimp only
  rw [lookup_map_snd]
  cases r.chats.lookup q <;> simp [hf]

theorem chat_eraseAccount (r : RStore) (id : Nat) (q : PeerId) : (r.eraseAccount id).chat q = (r.chat q).eraseDate id :=
  chat_mapChats r (·.eraseDate id) rfl q

theorem channel_setChannel (r : RStore) (ch q : Nat) (c : RChat) :
    (r.setChannel ch c).channel q = if q = ch then c else r.channel q := by
  unfold RStore.setChannel RStore.channel
  by_cases h : q = ch
  · subst h; simp [List.lookup]
  · have : (q == ch) = false := by simpa using h
    simp only [List.lookup, this, if_neg h]
    congr 1
    exact datesLookup_filter_ne _ _ _ h

/-! ### The account's messages -/

/-- R3's account clause: a chat's dates of an account id are the message `s` stores under it, when it is that chat's. -/
def AcctRef (r : RStore) (s : Store) : Prop :=
  ∀ p id, (r.chat p).dates.lookup id = (s.message id).filter (·.peer == p)

theorem acctRef_congr {r r' : RStore} {s : Store} (h : ∀ p, (r'.chat p).dates = (r.chat p).dates) (a : AcctRef r s) :
    AcctRef r' s := by
  intro p id; rw [h]; exact a p id

theorem filter_peer_ne {m : StoredMessage} {p : PeerId} (h : p ≠ m.peer) :
    (some m).filter (·.peer == p) = none := by
  have : (m.peer == p) = false := by simpa using Ne.symm h
  simp [Option.filter, this]

theorem filter_peer_eq (m : StoredMessage) : (some m).filter (·.peer == m.peer) = some m := by
  simp [Option.filter]

theorem acct_putAccount {r : RStore} {s s' : Store} (a : AcctRef r s) (id : Nat) (m : StoredMessage)
    (hs : ∀ j, s'.message j = if id = j then some m else s.message j) : AcctRef (r.putAccount id m) s' := by
  intro p j
  unfold RStore.putAccount
  rw [chat_setChat, hs]
  by_cases hp : p = m.peer
  · subst hp
    rw [if_pos rfl, putDate_lookup, chat_eraseAccount, eraseDate_lookup]
    by_cases hj : j = id
    · subst hj; rw [if_pos rfl, if_pos rfl, filter_peer_eq]
    · rw [if_neg hj, if_neg hj, if_neg (Ne.symm hj)]; exact a m.peer j
  · rw [if_neg hp, chat_eraseAccount, eraseDate_lookup]
    by_cases hj : j = id
    · subst hj; rw [if_pos rfl, if_pos rfl, filter_peer_ne hp]
    · rw [if_neg hj, if_neg (Ne.symm hj)]; exact a p j

theorem acct_eraseAccount {r : RStore} {s s' : Store} (a : AcctRef r s) (id : Nat)
    (hs : ∀ j, s'.message j = if id = j then none else s.message j) : AcctRef (r.eraseAccount id) s' := by
  intro p j
  rw [chat_eraseAccount, eraseDate_lookup, hs]
  by_cases hj : j = id
  · subst hj; simp
  · rw [if_neg hj, if_neg (Ne.symm hj)]; exact a p j

theorem chat_deleteAll (r : RStore) (id : Nat) (q : PeerId) :
    ({ r with chats := r.chats.map fun x => (x.1, x.2.delete id) } : RStore).chat q = (r.chat q).delete id :=
  chat_mapChats r (·.delete id) rfl q

theorem acct_deleteAll {r : RStore} {s s' : Store} (a : AcctRef r s) (id : Nat)
    (hs : ∀ j, s'.message j = if id = j then none else s.message j) :
    AcctRef ({ r with chats := r.chats.map fun x => (x.1, x.2.delete id) } : RStore) s' := by
  intro p j
  rw [chat_deleteAll, delete_dates, ← chat_eraseAccount]
  exact acct_eraseAccount a id hs p j

theorem lookup_some_mem {β : Type} : ∀ (l : List (PeerId × β)) (k : PeerId) (v : β), l.lookup k = some v → ∃ x ∈ l, x.1 = k
  | [], _, _, h => by cases h
  | x :: xs, k, v, h => by
    by_cases hk : k = x.1
    · exact ⟨x, List.mem_cons_self .., hk.symm⟩
    · have : (k == x.1) = false := by simpa using hk
      simp only [List.lookup, this] at h
      obtain ⟨y, hy, he⟩ := lookup_some_mem xs k v h
      exact ⟨y, List.mem_cons_of_mem _ hy, he⟩

theorem datesAccount_eq {r : RStore} {s : Store} (a : AcctRef r s) (id : Nat) :
    r.datesAccount id = (s.message id).isSome := by
  unfold RStore.datesAccount
  cases hm : s.message id with
  | none =>
    simp only [Option.isSome_none, List.any_eq_false]
    intro x _
    rw [a x.1 id, hm]; simp
  | some m =>
    simp only [Option.isSome_some, List.any_eq_true]
    have h1 := a m.peer id
    rw [hm, filter_peer_eq] at h1
    have : r.chats.lookup m.peer ≠ none := by
      intro hn
      unfold RStore.chat at h1
      rw [hn] at h1
      cases h1
    obtain ⟨c, hc⟩ := Option.ne_none_iff_exists'.mp this
    obtain ⟨x, hx, he⟩ := lookup_some_mem _ _ _ hc
    refine ⟨x, hx, ?_⟩
    rw [he, h1]; rfl

theorem acct_applyUpdate {r : RStore} {s : Store} (a : AcctRef r s) (u : UpdateRecord H) :
    AcctRef (r.applyAccountUpdate u) (s.applyUpdate u) := by
  unfold RStore.applyAccountUpdate Store.applyUpdate
  cases hk : u.kind with
  | newMessage m =>
    simp only
    refine acct_putAccount (acctRef_congr (fun p => ?_) a) _ _ (fun j => message_put s m j)
    rw [chat_setChat]; split <;> simp_all [deliverHistory_dates]
  | edit m =>
    simp only
    rw [datesAccount_eq a]
    split
    · rename_i h
      refine acct_putAccount a _ _ (fun j => ?_)
      rw [message_edit]
      by_cases hj : m.key.id = j
      · subst hj; simp [h]
      · simp [hj]
    · rename_i h
      intro p j
      rw [message_edit]
      by_cases hj : m.key.id = j
      · subst hj; simp [h]; exact a p _
      · simp [hj]; exact a p j
  | delete ids =>
    simp only
    rw [← Array.foldl_toList, ← Array.foldl_toList]
    clear hk
    induction ids.toList generalizing r s with
    | nil => exact a
    | cons i rest ih =>
      simp only [List.foldl_cons]
      exact ih (acct_deleteAll a i (fun j => message_erase s i j))
  | webPage => exact a
  | other => exact a

theorem acct_state {r : RStore} {s : Store} (a : AcctRef r s) (x : Option AccountState) (y : Option AccountState) :
    AcctRef ({ r with state := x } : RStore) ({ s with state := y } : Store) := a

theorem chat_histories (m : Nat → List Space) (r : RStore) (ms : List (MessageRecord H)) (peers : List PeerId) (q : PeerId) :
    ((peers.foldl (fun r p => r.setChat p ((r.chat p).deliverHistory m ((ms.filter (·.key.peer == p)).map (·.key.id))))
      r).chat q).dates = (r.chat q).dates := by
  induction peers generalizing r with
  | nil => rfl
  | cons p rest ih =>
    simp only [List.foldl_cons]
    rw [ih, chat_setChat]
    split
    · rename_i h; subst h; rfl
    · rfl

theorem acct_putAll {r : RStore} {s : Store} (a : AcctRef r s) (ms : List (MessageRecord H)) :
    AcctRef (ms.foldl (fun r m => r.putAccount m.key.id (StoredMessage.ofRecord m)) r) (ms.foldl Store.put s) := by
  induction ms generalizing r s with
  | nil => exact a
  | cons m rest ih =>
    simp only [List.foldl_cons]
    exact ih (acct_putAccount a _ _ (fun j => message_put s m j))

theorem acct_updateAll {r : RStore} {s : Store} (a : AcctRef r s) (us : List (UpdateRecord H)) :
    AcctRef (us.foldl RStore.applyAccountUpdate r) (us.foldl Store.applyUpdate s) := by
  induction us generalizing r s with
  | nil => exact a
  | cons u rest ih =>
    simp only [List.foldl_cons]
    exact ih (acct_applyUpdate a u)

/-- An account plan's commit, row for row as `Store.apply`. -/
theorem acct_commitAccount {r : RStore} {s : Store} (a : AcctRef r s) (plan : Account.WritePlan H) :
    AcctRef (r.commitAccount plan) (s.apply plan) := by
  have h1 := acct_updateAll (acct_putAll (acctRef_congr (chat_histories r.spacesOf r plan.messages.toList
    ((plan.messages.toList.map (·.key.peer)).eraseDups)) a) plan.messages.toList) plan.updates.toList
  unfold RStore.commitAccount Store.apply
  simp only [← Array.foldl_toList]
  rcases hst : plan.state with _ | st
  · simp only; exact h1
  · simp only; exact acct_state h1 _ _

/-! ### The channels' posts -/

/-- R3's channel clause: a post M3 stores is the one `r` dates, unless kept. -/
def ChanRef (r : RStore) (cs : ChannelStore) : Prop :=
  ∀ ch id, cs.message ch id = if (ch, id) ∈ r.kept then none else (r.channel ch).dates.lookup id

/-- Every kept post is one `r` dates. -/
def KeptRef (r : RStore) : Prop := ∀ k ∈ r.kept, ((r.channel k.1).dates.lookup k.2).isSome = true

/-- `r'` has `r`'s channels' dates and kept posts. -/
def SameDK (r r' : RStore) : Prop := (∀ q, (r'.channel q).dates = (r.channel q).dates) ∧ r'.kept = r.kept

theorem chanRef_congr {r r' : RStore} {cs : ChannelStore} (h : SameDK r r') (c : ChanRef r cs) : ChanRef r' cs := by
  intro ch id; rw [h.1, h.2]; exact c ch id

theorem keptRef_congr {r r' : RStore} (h : SameDK r r') (k : KeptRef r) : KeptRef r' := by
  intro x hx; rw [h.1]; exact k x (h.2 ▸ hx)

theorem mem_unkeep (r : RStore) (ch id : Nat) (k : Nat × Nat) : k ∈ (r.unkeep ch id).kept ↔ k ∈ r.kept ∧ k ≠ (ch, id) := by
  unfold RStore.unkeep; simp

theorem mem_keep (r : RStore) (ch id : Nat) (k : Nat × Nat) : k ∈ (r.keep ch id).kept ↔ k ∈ r.kept ∨ k = (ch, id) := by
  unfold RStore.keep
  split
  · rename_i h
    constructor
    · exact .inl
    · rintro (h' | rfl)
      · exact h'
      · simpa using h
  · simp

theorem unkeep_channel (r : RStore) (ch id : Nat) (q : Nat) : (r.unkeep ch id).channel q = r.channel q := rfl

theorem keep_channel (r : RStore) (ch id : Nat) (q : Nat) : (r.keep ch id).channel q = r.channel q := by
  unfold RStore.keep; split <;> rfl

/-- One post put: dated in its channel and no longer kept, as M3's `put` stores it. -/
theorem chan_put {r : RStore} {cs cs' : ChannelStore} (c : ChanRef r cs) (k : KeptRef r) (ch id : Nat) (m : StoredMessage)
    (hs : ∀ c' x, cs'.message c' x = if (ch, id) = (c', x) then some m else cs.message c' x) :
    ChanRef ((r.setChannel ch ((r.channel ch).putDate id m)).unkeep ch id) cs' ∧
      KeptRef ((r.setChannel ch ((r.channel ch).putDate id m)).unkeep ch id) := by
  constructor
  · intro c' x
    rw [hs, unkeep_channel, channel_setChannel]
    by_cases he : (ch, id) = (c', x)
    · obtain ⟨rfl, rfl⟩ := Prod.mk.inj he
      rw [if_pos rfl, if_neg (by rw [mem_unkeep]; exact fun h => h.2 rfl), if_pos rfl, putDate_lookup, if_pos rfl]
    · rw [if_neg he]
      have hk : ((c', x) ∈ ((r.setChannel ch ((r.channel ch).putDate id m)).unkeep ch id).kept) ↔ (c', x) ∈ r.kept := by
        rw [mem_unkeep]; exact ⟨fun h => h.1, fun h => ⟨h, fun e => he e.symm⟩⟩
      rw [c c' x]
      simp only [hk]
      split
      · rfl
      · split
        · rename_i h2; subst h2; rw [putDate_lookup, if_neg (fun e => he (by rw [e]))]
        · rfl
  · intro x hx
    rw [mem_unkeep] at hx
    rw [unkeep_channel, channel_setChannel]
    split
    · rename_i h2
      rw [putDate_lookup]
      split
      · rfl
      · have := k x hx.1; rwa [h2] at this
    · exact k x hx.1

/-- One post deleted: out of its channel's dates and no longer kept, as M3's `erase`. -/
theorem chan_erase {r : RStore} {cs cs' : ChannelStore} (c : ChanRef r cs) (k : KeptRef r) (ch id : Nat)
    (hs : ∀ c' x, cs'.message c' x = if (ch, id) = (c', x) then none else cs.message c' x) :
    ChanRef ((r.setChannel ch ((r.channel ch).delete id)).unkeep ch id) cs' ∧
      KeptRef ((r.setChannel ch ((r.channel ch).delete id)).unkeep ch id) := by
  constructor
  · intro c' x
    rw [hs, unkeep_channel, channel_setChannel]
    by_cases he : (ch, id) = (c', x)
    · obtain ⟨rfl, rfl⟩ := Prod.mk.inj he
      rw [if_pos rfl, if_neg (by rw [mem_unkeep]; exact fun h => h.2 rfl), if_pos rfl, delete_dates, eraseDate_lookup,
        if_pos rfl]
    · rw [if_neg he]
      have hk : ((c', x) ∈ ((r.setChannel ch ((r.channel ch).delete id)).unkeep ch id).kept) ↔ (c', x) ∈ r.kept := by
        rw [mem_unkeep]; exact ⟨fun h => h.1, fun h => ⟨h, fun e => he e.symm⟩⟩
      rw [c c' x]
      simp only [hk]
      split
      · rfl
      · split
        · rename_i h2; subst h2; rw [delete_dates, eraseDate_lookup, if_neg (fun e => he (by rw [e]))]
        · rfl
  · intro x hx
    rw [mem_unkeep] at hx
    rw [unkeep_channel, channel_setChannel]
    split
    · rename_i h2
      rw [delete_dates, eraseDate_lookup]
      split
      · rename_i h3; exact absurd (Prod.ext h2 h3) hx.2
      · have := k x hx.1; rwa [h2] at this
    · exact k x hx.1

/-- An edit: dated when its channel dates the post (a kept post too, which M3 does not store), as M3's `edit`. -/
theorem chan_edit {r : RStore} {cs : ChannelStore} (c : ChanRef r cs) (k : KeptRef r) (ch : Nat) (m : MessageRecord Unit) :
    ChanRef (r.setChannel ch ((r.channel ch).edit m.key.id (StoredMessage.ofRecord m))) (cs.edit ch m) ∧
      KeptRef (r.setChannel ch ((r.channel ch).edit m.key.id (StoredMessage.ofRecord m))) := by
  unfold RChat.edit ChannelStore.edit
  by_cases hd : ((r.channel ch).dates.lookup m.key.id).isSome
  · rw [if_pos hd]
    by_cases hkp : (ch, m.key.id) ∈ r.kept
    · -- Kept: M3 does not store it.
      have hn : cs.message ch m.key.id = none := by rw [c ch m.key.id, if_pos hkp]
      rw [hn]; simp only [Option.isSome_none, Bool.false_eq_true, ↓reduceIte]
      constructor
      · intro c' x
        rw [channel_setChannel, c c' x]
        show _ = if (c', x) ∈ r.kept then none else _
        split
        · rfl
        · rename_i hx
          split
          · rename_i h2; subst h2; rw [putDate_lookup, if_neg (fun e => hx (by rw [e]; exact hkp))]
          · rfl
      · intro x hx
        rw [channel_setChannel]
        split
        · rename_i h2; rw [putDate_lookup]; split
          · rfl
          · have := k x hx; rwa [h2] at this
        · exact k x hx
    · have hs : (cs.message ch m.key.id).isSome := by rw [c ch m.key.id, if_neg hkp]; exact hd
      rw [if_pos hs]
      have := chan_put c k ch m.key.id (StoredMessage.ofRecord m) (fun c' x => cs_message_put cs ch c' x m)
      have hu : ((r.setChannel ch ((r.channel ch).putDate m.key.id (StoredMessage.ofRecord m))).unkeep ch m.key.id) =
          r.setChannel ch ((r.channel ch).putDate m.key.id (StoredMessage.ofRecord m)) := by
        unfold RStore.unkeep
        congr 1
        exact List.filter_eq_self.mpr fun x hx => by
          simp only [bne_iff_ne, ne_eq, decide_eq_true_eq]; rintro rfl; exact hkp hx
      rw [hu] at this
      exact this
  · rw [if_neg hd]
    have hs : ¬ (cs.message ch m.key.id).isSome := by
      rw [c ch m.key.id]; split
      · simp
      · exact hd
    rw [if_neg hs]
    have hd : SameDK r (r.setChannel ch (r.channel ch)) :=
      ⟨fun q => by rw [channel_setChannel]; split <;> simp_all, rfl⟩
    exact ⟨chanRef_congr hd c, keptRef_congr hd k⟩

/-- `ChanRef` and `KeptRef` together. -/
def CK (r : RStore) (cs : ChannelStore) : Prop := ChanRef r cs ∧ KeptRef r

theorem ck_congr {r r' : RStore} {cs : ChannelStore} (h : SameDK r r') (c : CK r cs) : CK r' cs :=
  ⟨chanRef_congr h c.1, keptRef_congr h c.2⟩

/-- Posts put one at a time, each dated and no longer kept. -/
def seqPut (r : RStore) (ch : Nat) : List (Nat × StoredMessage) → RStore
  | [] => r
  | x :: xs => seqPut ((r.setChannel ch ((r.channel ch).putDate x.1 x.2)).unkeep ch x.1) ch xs

theorem seqPut_channel (ch : Nat) (q : Nat) : ∀ (ms : List (Nat × StoredMessage)) (r : RStore),
    ((seqPut r ch ms).channel q).dates =
      if q = ch then (ms.foldl (fun c x => c.putDate x.1 x.2) (r.channel ch)).dates else (r.channel q).dates
  | [], r => by simp only [seqPut, List.foldl_nil]; split <;> simp_all
  | x :: xs, r => by
    simp only [seqPut, List.foldl_cons]
    rw [seqPut_channel ch q xs, unkeep_channel, unkeep_channel, channel_setChannel, channel_setChannel, if_pos rfl]
    split <;> simp_all

theorem seqPut_kept (ch : Nat) : ∀ (ms : List (Nat × StoredMessage)) (r : RStore),
    (seqPut r ch ms).kept = ms.foldl (fun k x => k.filter (· != (ch, x.1))) r.kept
  | [], _ => rfl
  | x :: xs, r => by simp only [seqPut, List.foldl_cons]; rw [seqPut_kept ch xs]; rfl

theorem unkeepAll_channel (ch : Nat) (q : Nat) : ∀ (ms : List (Nat × StoredMessage)) (r : RStore),
    (ms.foldl (fun r x => r.unkeep ch x.1) r).channel q = r.channel q
  | [], _ => rfl
  | x :: xs, r => by simp only [List.foldl_cons]; rw [unkeepAll_channel ch q xs]; rfl

theorem unkeepAll_kept (ch : Nat) : ∀ (ms : List (Nat × StoredMessage)) (r : RStore),
    (ms.foldl (fun r x => r.unkeep ch x.1) r).kept = ms.foldl (fun k x => k.filter (· != (ch, x.1))) r.kept
  | [], _ => rfl
  | x :: xs, r => by simp only [List.foldl_cons]; rw [unkeepAll_kept ch xs]; rfl

/-- A batch dated at once, then its posts no longer kept, has the dates and kept posts of the posts put one at a time. -/
theorem batch_sameDK (r : RStore) (ch : Nat) (ms : List (Nat × StoredMessage)) (C : RChat)
    (hC : C.dates = (ms.foldl (fun c x => c.putDate x.1 x.2) (r.channel ch)).dates) :
    SameDK (seqPut r ch ms) (ms.foldl (fun r x => r.unkeep ch x.1) (r.setChannel ch C)) := by
  refine ⟨fun q => ?_, ?_⟩
  · rw [unkeepAll_channel, channel_setChannel, seqPut_channel]
    split
    · exact hC
    · rfl
  · rw [unkeepAll_kept, seqPut_kept]; rfl

theorem ck_seqPut {r : RStore} {cs : ChannelStore} (c : CK r cs) (ch : Nat) :
    ∀ (rs : List (MessageRecord Unit)), CK (seqPut r ch (rs.map recordEntry)) (rs.foldl (fun cs m => cs.put ch m) cs)
  | [] => c
  | m :: rest => by
    simp only [List.map_cons, seqPut, List.foldl_cons]
    have := chan_put c.1 c.2 ch m.key.id (StoredMessage.ofRecord m) (fun c' x => cs_message_put cs ch c' x m)
    exact ck_seqPut (r := (r.setChannel ch ((r.channel ch).putDate m.key.id (StoredMessage.ofRecord m))).unkeep ch m.key.id)
      this ch rest

theorem deliver_dates (m : Nat → List Space) (c : RChat) (ms : List (Nat × StoredMessage)) :
    (c.deliver m ms).dates = (ms.foldl (fun c x => c.putDate x.1 x.2) c).dates := rfl

theorem tooLong_dates (m : Nat → List Space) (c : RChat) (ms : List (Nat × StoredMessage)) :
    (c.tooLong m ms).dates = (ms.foldl (fun c x => c.putDate x.1 x.2) c).dates := rfl

/-- A batch of posts (a push's, a difference's, a too-long answer's), as M3's puts. -/
theorem ck_batch {r : RStore} {cs : ChannelStore} (c : CK r cs) (ch : Nat) (rs : List (MessageRecord Unit)) (C : RChat)
    (hC : C.dates = ((rs.map recordEntry).foldl (fun c x => c.putDate x.1 x.2) (r.channel ch)).dates) :
    CK ((rs.map recordEntry).foldl (fun r x => r.unkeep ch x.1) (r.setChannel ch C))
      (rs.foldl (fun cs m => cs.put ch m) cs) :=
  ck_congr (batch_sameDK r ch _ C hC) (ck_seqPut c ch rs)

theorem message_isSome_of_mem {cs : ChannelStore} {ch x : Nat} {m : StoredMessage} (h : ((ch, x), m) ∈ cs.messages) :
    (cs.message ch x).isSome = true := by
  unfold ChannelStore.message
  rw [Option.isSome_map]
  exact List.find?_isSome.mpr ⟨_, h, by simp⟩

theorem mem_keepAll (ch : Nat) (k : Nat × Nat) : ∀ (ids : List Nat) (r : RStore),
    k ∈ (ids.foldl (fun (r : RStore) id => r.keep ch id) r).kept ↔ k ∈ r.kept ∨ (k.1 = ch ∧ k.2 ∈ ids)
  | [], r => by simp
  | i :: rest, r => by
    simp only [List.foldl_cons]
    rw [mem_keepAll ch k rest, mem_keep]
    constructor
    · rintro ((h | rfl) | ⟨h1, h2⟩)
      · exact .inl h
      · exact .inr ⟨rfl, List.mem_cons_self ..⟩
      · exact .inr ⟨h1, List.mem_cons_of_mem _ h2⟩
    · rintro (h | ⟨h1, h2⟩)
      · exact .inl (.inl h)
      · rcases List.mem_cons.mp h2 with h3 | h3
        · exact .inl (.inr (Prod.ext h1 h3))
        · exact .inr ⟨h1, h3⟩

theorem keepAll_channel (ch q : Nat) : ∀ (ids : List Nat) (r : RStore),
    (ids.foldl (fun (r : RStore) id => r.keep ch id) r).channel q = r.channel q
  | [], _ => rfl
  | i :: rest, r => by simp only [List.foldl_cons]; rw [keepAll_channel ch q rest, keep_channel]

theorem message_none_of_not_mem {cs : ChannelStore} {ch x : Nat} (h : ∀ m, ((ch, x), m) ∉ cs.messages) :
    cs.message ch x = none := by
  unfold ChannelStore.message
  rw [List.find?_eq_none.mpr]; · rfl
  intro y hy hb
  have : y.1 = (ch, x) := by simpa using hb
  exact h y.2 (by rw [← this]; exact hy)

theorem mem_of_message_isSome {cs : ChannelStore} {ch x : Nat} (h : (cs.message ch x).isSome = true) :
    ∃ m, ((ch, x), m) ∈ cs.messages := by
  unfold ChannelStore.message at h
  rw [Option.isSome_map] at h
  obtain ⟨y, hy, hb⟩ := List.find?_isSome.mp h
  have : y.1 = (ch, x) := by simpa using hb
  exact ⟨y.2, by rw [← this]; exact hy⟩

/-- Ids kept, each a post M3 stores in channel `ch` and deletes now (`P`), covering every one it deletes. -/
theorem ck_keepIds {r : RStore} {cs cs' : ChannelStore} (c : CK r cs) (ch : Nat) (ids : List Nat) (P : Nat → Prop)
    [DecidablePred P] (hs : ∀ c' x, cs'.message c' x = if c' = ch ∧ P x then none else cs.message c' x)
    (hP : ∀ x, x ∈ ids → P x ∧ (cs.message ch x).isSome = true)
    (hcover : ∀ x, P x → (cs.message ch x).isSome = true → x ∈ ids) :
    CK (ids.foldl (fun (r : RStore) id => r.keep ch id) r) cs' := by
  refine ⟨fun c' x => ?_, fun k hk => ?_⟩
  · rw [keepAll_channel, hs]
    by_cases h : c' = ch ∧ P x
    · rw [if_pos h]
      by_cases hk : (c', x) ∈ (ids.foldl (fun (r : RStore) id => r.keep ch id) r).kept
      · rw [if_pos hk]
      · rw [if_neg hk]
        rw [mem_keepAll] at hk
        have hk1 : (c', x) ∉ r.kept := fun h' => hk (.inl h')
        have hn : cs.message c' x = none := by
          cases hm : cs.message c' x with
          | none => rfl
          | some _ =>
            exfalso; obtain ⟨rfl, hp⟩ := h
            exact hk (.inr ⟨rfl, hcover x hp (by rw [hm]; rfl)⟩)
        have h1 := c.1 c' x
        rw [hn, if_neg hk1] at h1
        exact h1
    · rw [if_neg h]
      have hk' : (c', x) ∈ (ids.foldl (fun (r : RStore) id => r.keep ch id) r).kept ↔ (c', x) ∈ r.kept := by
        rw [mem_keepAll]
        constructor
        · rintro (h' | ⟨h1, h2⟩)
          · exact h'
          · exact absurd ⟨h1, (hP x h2).1⟩ h
        · exact .inl
      rw [c.1 c' x]
      simp only [hk']
  · rw [keepAll_channel]
    rcases (mem_keepAll ch k ids r).mp hk with h | ⟨h1, h2⟩
    · exact c.2 k h
    · have hsome := (hP k.2 h2).2
      have h3 := c.1 ch k.2
      rw [← h1] at h3 hsome
      rw [h3] at hsome
      split at hsome
      · cases hsome
      · exact hsome

/-- M3's hole, every post it deletes kept. -/
theorem ck_keepAbove {r : RStore} {cs : ChannelStore} (c : CK r cs) (ch : Nat) (top : Option Nat) :
    CK (r.keepAbove cs ch top) (cs.writeHole ch top) := by
  unfold RStore.keepAbove
  refine ck_keepIds c ch _ (fun x => top.all (· < x) = true) (fun c' x => ?_) (fun x hx => ?_) (fun x hp hx => ?_)
  · by_cases hc : c' = ch
    · subst hc; rw [cs_writeHole_message]; simp
    · rw [cs_writeHole_other_message cs hc]; simp [hc]
  · simp only [List.mem_map, List.mem_filter, Bool.and_eq_true, beq_iff_eq] at hx
    obtain ⟨⟨⟨c', x'⟩, m⟩, ⟨hm, rfl, ht⟩, rfl⟩ := hx
    exact ⟨ht, message_isSome_of_mem hm⟩
  · obtain ⟨m, hm⟩ := mem_of_message_isSome hx
    simp only [List.mem_map, List.mem_filter, Bool.and_eq_true, beq_iff_eq]
    exact ⟨((ch, x), m), ⟨hm, rfl, hp⟩, rfl⟩

theorem ck_frame {r r' : RStore} {cs cs' : ChannelStore} (c : CK r cs) (hr : SameDK r r')
    (hs : ∀ c x, cs'.message c x = cs.message c x) : CK r' cs' := by
  have c' := ck_congr hr c
  exact ⟨fun ch id => by rw [hs]; exact c'.1 ch id, c'.2⟩

theorem ck_eraseAll {r : RStore} {cs : ChannelStore} (c : CK r cs) (ch : Nat) : ∀ (ids : List Nat),
    CK (ids.foldl (fun (r : RStore) id => (r.setChannel ch ((r.channel ch).delete id)).unkeep ch id) r)
      (ids.foldl (fun cs id => cs.erase ch id) cs)
  | [] => c
  | i :: rest => by
    simp only [List.foldl_cons]
    have := chan_erase c.1 c.2 ch i (fun c' x => cs_message_erase cs ch i c' x)
    exact ck_eraseAll (r := (r.setChannel ch ((r.channel ch).delete i)).unkeep ch i) this ch rest

theorem ck_applyUpdate {r : RStore} {cs : ChannelStore} (c : CK r cs) (ch : Nat) (u : UpdateRecord Unit) :
    CK (r.applyChannelUpdate ch u) (cs.applyUpdate ch u) := by
  unfold RStore.applyChannelUpdate ChannelStore.applyUpdate
  cases hk : u.kind with
  | newMessage m => exact ck_batch c ch [m] _ rfl
  | edit m => exact chan_edit c.1 c.2 ch m
  | delete ids =>
    simp only
    rw [← Array.foldl_toList, ← Array.foldl_toList]
    exact ck_eraseAll c ch ids.toList
  | webPage => exact c
  | other => exact c

theorem ck_updateAll {r : RStore} {cs : ChannelStore} (c : CK r cs) (ch : Nat) : ∀ (us : List (UpdateRecord Unit)),
    CK (us.foldl (fun r u => r.applyChannelUpdate ch u) r) (us.foldl (fun cs u => cs.applyUpdate ch u) cs)
  | [] => c
  | u :: rest => by
    simp only [List.foldl_cons]
    exact ck_updateAll (ck_applyUpdate c ch u) ch rest

theorem keepAbove_eq (r : RStore) (cs : ChannelStore) (ch : Nat) (top : Option Nat) :
    ((cs.messages.filter fun (m : (Nat × Nat) × StoredMessage) => m.1.1 == ch && top.all (· < m.1.2)).map
      (·.1.2)).foldl (fun (r : RStore) id => r.keep ch id) r = r.keepAbove cs ch top := rfl

theorem ck_channelContent {r : RStore} {cs : ChannelStore} (c : CK r cs) (plan : Channels.WritePlan Unit) :
    CK (r.channelContent cs plan) (plan.messages.toList.foldl (fun cs m => cs.put plan.channel.id m)
      (match plan.hole with
      | some top => cs.writeHole plan.channel.id top
      | none => cs)) := by
  unfold RStore.channelContent
  cases plan.hole with
  | some top => exact ck_batch (ck_keepAbove c plan.channel.id top) _ _ _ rfl
  | none => exact ck_batch c _ _ _ rfl

/-- A channel plan's commit (`ChannelStore.apply`): M3's hole with every post it deletes kept, the plan's posts as
M3's puts, its updates as M3's; its state and owed reset touch neither clause. -/
theorem ck_commitChannel {r : RStore} {cs : ChannelStore} (c : CK r cs) (plan : Channels.WritePlan Unit) :
    CK (r.commitChannel cs plan) (cs.apply plan) := by
  have h := ck_updateAll (ck_channelContent c plan) plan.channel.id plan.updates.toList
  unfold RStore.commitChannel ChannelStore.apply
  simp only [← Array.foldl_toList]
  cases plan.origin <;> exact ck_frame h ⟨fun _ => rfl, rfl⟩ (fun _ _ => rfl)

/-! ### The account reset's and a first launch's chats -/

theorem lookup_filter_key {β : Type} (l : List (Nat × β)) (q : Nat → Bool) (j : Nat) :
    (l.filter fun x => q x.1).lookup j = if q j then l.lookup j else none := by
  induction l with
  | nil => simp [List.lookup]
  | cons x xs ih =>
    by_cases hx : q x.1 = true
    · simp only [List.filter_cons, hx, ↓reduceIte]
      by_cases hj : j = x.1
      · subst hj; simp [List.lookup, hx]
      · have : (j == x.1) = false := by simpa using hj
        simp only [List.lookup, this, ih]
    · simp only [List.filter_cons, hx, Bool.false_eq_true, ↓reduceIte, ih]
      by_cases hj : j = x.1
      · subst hj; simp [hx, List.lookup]
      · have : (j == x.1) = false := by simpa using hj
        simp only [List.lookup, this]

theorem accountReset_dates (m : Nat → List Space) (c : RChat) (t : ResetTop) (past : Bool) :
    (c.accountReset m t past).dates =
      if t.listed && !past then c.dates.filter (fun x => !t.top.all (· < x.1)) else c.dates := by
  unfold RChat.accountReset
  split <;> split <;> rfl

/-- A listed chat's ghost tail out of its dates, as M3's `dropGhostTail` (the account's only row that filters on a
message's value, so it reads `KeysNodup`). -/
theorem acct_ghostTail {r : RStore} {s : Store} (a : AcctRef r s) (hn : KeysNodup s) (t : ResetTop) (c : RChat)
    (hc : c.dates = (r.chat t.peer).dates.filter (fun x => !t.top.all (· < x.1))) :
    AcctRef (r.setChat t.peer c) (s.dropGhostTail t) := by
  intro q id
  rw [chat_setChat, message_dropGhostTail hn]
  have aq := a q id
  have at' := a t.peer id
  have hl : c.dates.lookup id = if (!t.top.all (· < id)) then (r.chat t.peer).dates.lookup id else none := by
    rw [hc]; exact lookup_filter_key _ (fun k => !t.top.all (· < k)) id
  cases hm : s.message id with
  | none =>
    rw [hm] at aq at'
    dsimp only
    split
    · rename_i hq; subst hq; rw [hl, at']; simp
    · simpa using aq
  | some m =>
    rw [hm] at aq at'
    dsimp only
    split
    · rename_i hq
      subst hq
      rw [hl, at']
      by_cases ht : t.top.all (· < id) = true
      · by_cases hp : m.peer = t.peer
        · simp [ht, hp]
        · simp [ht, hp, Option.filter]
      · simp [ht]
    · rename_i hq
      rw [aq]
      by_cases hc' : (m.peer == t.peer && t.top.all (· < id)) = true
      · rw [if_pos hc']
        have h1 : m.peer = t.peer := by simp at hc'; exact hc'.1
        have : (m.peer == q) = false := by rw [h1]; simpa using Ne.symm hq
        simp [Option.filter, this]
      · rw [if_neg hc']

theorem acct_putTop {r : RStore} {s : Store} (a : AcctRef r s) (t : ResetTop) :
    AcctRef (match t.top, t.message with
      | some id, some m => r.putAccount id m
      | some id, none => r.eraseAccount id
      | none, _ => r) (s.putTop t) := by
  cases ht : t.top with
  | none => intro p id; rw [message_putTop, ht]; exact a p id
  | some k =>
    cases hm : t.message with
    | some m => exact acct_putAccount a k m (fun j => by rw [message_putTop, ht, hm])
    | none => exact acct_eraseAccount a k (fun j => by rw [message_putTop, ht, hm])

/-- One chat of the reset's answer: its ghost tail (not past the answer) and its top, as M3's `resetTo` and
`resetPastTo` write a listed chat; a chat the page leaves out keeps its messages in both stores. -/
theorem acct_resetChat {r : RStore} {s : Store} (a : AcctRef r s) (hn : KeysNodup s) (t : ResetTop) (past : Bool) :
    AcctRef (r.resetChat t past) (if t.listed then (if past then s else s.dropGhostTail t).putTop t else s) := by
  unfold RStore.resetChat
  cases hl : t.listed
  · simp only [Bool.false_eq_true, ↓reduceIte]
    refine acctRef_congr (fun q => ?_) a
    rw [chat_setChat]; split
    · rename_i h; subst h; rw [accountReset_dates, hl]; rfl
    · rfl
  · simp only [↓reduceIte]
    have a1 : AcctRef (r.setChat t.peer ((r.chat t.peer).accountReset r.spacesOf t past)) (if past then s else s.dropGhostTail t) := by
      cases past
      · exact acct_ghostTail a hn t _ (by rw [accountReset_dates, hl]; rfl)
      · refine acctRef_congr (fun q => ?_) a
        rw [chat_setChat]; split
        · rename_i h; subst h; rw [accountReset_dates]; simp
        · rfl
    have := acct_putTop a1 t
    cases ht : t.top <;> cases hm : t.message <;> simp only [ht, hm] at this ⊢ <;> exact this

theorem keysNodup_resetStep {s : Store} (hn : KeysNodup s) (t : ResetTop) (past : Bool) :
    KeysNodup (if t.listed then (if past then s else s.dropGhostTail t).putTop t else s) := by
  split
  · cases past
    · exact keysNodup_putTop (keysNodup_dropGhostTail hn t) t
    · exact keysNodup_putTop hn t
  · exact hn

theorem acct_resetFold (past : Bool) : ∀ (tops : List ResetTop) {r : RStore} {s : Store}, AcctRef r s → KeysNodup s →
    AcctRef (tops.foldl (fun r t => r.resetChat t past) r)
      (tops.foldl (fun s t => if t.listed then (if past then s else s.dropGhostTail t).putTop t else s) s)
  | [], _, _, a, _ => a
  | t :: rest, _, _, a, hn => by
    simp only [List.foldl_cons]
    exact acct_resetFold past rest (acct_resetChat a hn t past) (keysNodup_resetStep hn t past)

theorem resetTo_fold (s : Store) (tops : List ResetTop) :
    tops.foldl (fun s t => if t.listed then (s.dropGhostTail t).putTop t else s) s =
      tops.foldl (fun s t => if t.listed then (if false then s else s.dropGhostTail t).putTop t else s) s := rfl

theorem resetPastTo_fold (s : Store) (tops : List ResetTop) :
    tops.foldl (fun s t => if t.listed then s.putTop t else s) s =
      tops.foldl (fun s t => if t.listed then (if true then s else s.dropGhostTail t).putTop t else s) s := rfl

/-! ### The account reset's and a first launch's channels -/

theorem cs_message_putTopIn (cs : ChannelStore) (ch : Nat) (top : Option Nat) (msg : Option StoredMessage) (c x : Nat) :
    (cs.putTopIn ch top msg).message c x =
      match top, msg with
      | some id, some m => if (ch, id) = (c, x) then some m else cs.message c x
      | _, _ => cs.message c x := by
  unfold ChannelStore.putTopIn
  cases top with
  | none => rfl
  | some id =>
    cases msg with
    | none => rfl
    | some m =>
      dsimp only
      show ((((ch, id), m) :: (cs.erase ch id).messages).find? (·.1 == (c, x))).map (·.2) = _
      rw [List.find?_cons]
      by_cases h : (ch, id) = (c, x)
      · simp [h]
      · have : ((ch, id) == (c, x)) = false := by simpa using h
        simp only [this, if_neg h]
        have := cs_message_erase cs ch id c x
        rw [if_neg h] at this
        exact this

theorem ck_putTopDate {r : RStore} {cs : ChannelStore} (c : CK r cs) (ch : Nat) (top : Option Nat)
    (msg : Option StoredMessage) : CK (r.putTopDate ch top msg) (cs.putTopIn ch top msg) := by
  unfold RStore.putTopDate
  cases top with
  | none => exact ck_frame c ⟨fun _ => rfl, rfl⟩ (fun c x => by rw [cs_message_putTopIn])
  | some id =>
    cases msg with
    | none => exact ck_frame c ⟨fun _ => rfl, rfl⟩ (fun c x => by rw [cs_message_putTopIn])
    | some m => exact chan_put c.1 c.2 ch id m (fun c' x => by rw [cs_message_putTopIn])

theorem sameDK_resetHistory (r : RStore) (ch : Nat) (how : ChannelResetHow) : SameDK r (r.resetHistory ch how) :=
  ⟨fun q => by unfold RStore.resetHistory; rw [channel_setChannel]; split <;> simp_all [withHistory_dates], rfl⟩

/-- R2's channel states clause. -/
def ChStates (r : RStore) (cs : ChannelStore) : Prop := ∀ ch, r.channelStates.lookup ch = cs.state ch

theorem keepAll_states (ch : Nat) : ∀ (ids : List Nat) (r : RStore),
    (ids.foldl (fun (r : RStore) id => r.keep ch id) r).channelStates = r.channelStates ∧
      (ids.foldl (fun (r : RStore) id => r.keep ch id) r).chats = r.chats ∧
      (ids.foldl (fun (r : RStore) id => r.keep ch id) r).state = r.state ∧
      (ids.foldl (fun (r : RStore) id => r.keep ch id) r).owed = r.owed
  | [], _ => ⟨rfl, rfl, rfl, rfl⟩
  | i :: rest, r => by
    simp only [List.foldl_cons]
    obtain ⟨h1, h2, h3, h4⟩ := keepAll_states ch rest (r.keep ch i)
    rw [h1, h2, h3, h4]
    unfold RStore.keep; split <;> exact ⟨rfl, rfl, rfl, rfl⟩

theorem putTopDate_parts (r : RStore) (ch : Nat) (top : Option Nat) (msg : Option StoredMessage) :
    (r.putTopDate ch top msg).channelStates = r.channelStates ∧ (r.putTopDate ch top msg).chats = r.chats ∧
      (r.putTopDate ch top msg).state = r.state ∧ (r.putTopDate ch top msg).owed = r.owed := by
  unfold RStore.putTopDate; split <;> exact ⟨rfl, rfl, rfl, rfl⟩

theorem chStates_set {r : RStore} {cs : ChannelStore} (h : ChStates r cs) (ch : Nat) (st : Channels.ChannelState) :
    ChStates (r.setChannelState ch st) (cs.setState ch st) := by
  intro q
  unfold RStore.setChannelState ChannelStore.setState ChannelStore.state
  by_cases hq : q = ch
  · subst hq; simp [List.lookup]
  · have : (q == ch) = false := by simpa using hq
    simp only [List.lookup, this]
    rw [datesLookup_filter_ne _ _ _ hq, datesLookup_filter_ne _ _ _ hq]
    exact h q

/-- `r'` has `r`'s chats, state and owed resets (the channel rows touch none). -/
def KeepsAcct (r r' : RStore) : Prop := r'.chats = r.chats ∧ r'.state = r.state ∧ r'.owed = r.owed

theorem KeepsAcct.trans {a b c : RStore} (h1 : KeepsAcct a b) (h2 : KeepsAcct b c) : KeepsAcct a c :=
  ⟨h2.1.trans h1.1, h2.2.1.trans h1.2.1, h2.2.2.trans h1.2.2⟩

/-- The channel clauses together: `CK` and the channel states. -/
def CKS (r : RStore) (cs : ChannelStore) : Prop := CK r cs ∧ ChStates r cs

theorem putTopIn_state (cs : ChannelStore) (ch : Nat) (top : Option Nat) (msg : Option StoredMessage) (q : Nat) :
    (cs.putTopIn ch top msg).state q = cs.state q := by
  unfold ChannelStore.putTopIn; split <;> rfl

theorem cks_history {r : RStore} {cs : ChannelStore} (h : CKS r cs) (ch : Nat) (how : ChannelResetHow) :
    CKS (r.resetHistory ch how) cs ∧ KeepsAcct r (r.resetHistory ch how) :=
  ⟨⟨ck_congr (sameDK_resetHistory r ch how) h.1, h.2⟩, rfl, rfl, rfl⟩

theorem cks_holes {r : RStore} {cs : ChannelStore} (h : CKS r cs) (holes : List (Nat × Option Nat)) :
    CKS r { cs with holes } := h

theorem cks_keepAbove {r : RStore} {cs : ChannelStore} (h : CKS r cs) (ch : Nat) (top : Option Nat) :
    CKS (r.keepAbove cs ch top) (cs.writeHole ch top) ∧ KeepsAcct r (r.keepAbove cs ch top) := by
  have k := keepAll_states ch (((cs.messages.filter fun (m : (Nat × Nat) × StoredMessage) =>
    m.1.1 == ch && top.all (· < m.1.2)).map (·.1.2))) r
  refine ⟨⟨ck_keepAbove h.1 ch top, fun q => ?_⟩, ?_, ?_, ?_⟩
  · unfold RStore.keepAbove; rw [k.1]; exact h.2 q
  · unfold RStore.keepAbove; exact k.2.1
  · unfold RStore.keepAbove; exact k.2.2.1
  · unfold RStore.keepAbove; exact k.2.2.2

theorem cks_putTop {r : RStore} {cs : ChannelStore} (h : CKS r cs) (ch : Nat) (top : Option Nat)
    (msg : Option StoredMessage) :
    CKS (r.putTopDate ch top msg) (cs.putTopIn ch top msg) ∧ KeepsAcct r (r.putTopDate ch top msg) := by
  have parts := putTopDate_parts r ch top msg
  exact ⟨⟨ck_putTopDate h.1 ch top msg, fun q => by rw [parts.1, putTopIn_state]; exact h.2 q⟩,
    parts.2.1, parts.2.2.1, parts.2.2.2⟩

theorem cks_set {r : RStore} {cs : ChannelStore} (h : CKS r cs) (ch : Nat) (st : Channels.ChannelState) :
    CKS (r.setChannelState ch st) (cs.setState ch st) ∧ KeepsAcct r (r.setChannelState ch st) :=
  ⟨⟨ck_frame h.1 ⟨fun _ => rfl, rfl⟩ (fun _ _ => rfl), chStates_set h.2 ch st⟩, rfl, rfl, rfl⟩

theorem resetHistory_acct (r : RStore) (ch : Nat) (how : ChannelResetHow) :
    (r.resetHistory ch how).chats = r.chats ∧ (r.resetHistory ch how).state = r.state ∧
      (r.resetHistory ch how).owed = r.owed := ⟨rfl, rfl, rfl⟩

theorem keepAbove_acct (r : RStore) (cs : ChannelStore) (ch : Nat) (top : Option Nat) :
    (r.keepAbove cs ch top).chats = r.chats ∧ (r.keepAbove cs ch top).state = r.state ∧
      (r.keepAbove cs ch top).owed = r.owed := by
  unfold RStore.keepAbove
  have := keepAll_states ch (((cs.messages.filter fun (m : (Nat × Nat) × StoredMessage) =>
    m.1.1 == ch && top.all (· < m.1.2)).map (·.1.2))) r
  exact this.2

theorem setChannelState_acct (r : RStore) (ch : Nat) (st : Channels.ChannelState) :
    (r.setChannelState ch st).chats = r.chats ∧ (r.setChannelState ch st).state = r.state ∧
      (r.setChannelState ch st).owed = r.owed := ⟨rfl, rfl, rfl⟩

theorem keepsAcct_of {r r' : RStore} (h : r'.chats = r.chats ∧ r'.state = r.state ∧ r'.owed = r.owed) :
    KeepsAcct r r' := h

/-- One dialog of the reset's answer, row for row as M3's `resetChannel` (or `resetUnlisted`). -/
theorem cks_resetOne {r : RStore} {cs : ChannelStore} (h : CKS r cs) (server : Server) (d : Nat × Nat × ResetTop) :
    CKS (r.resetChannelOf cs server d) (cs.resetDialogs server [d]) ∧ KeepsAcct r (r.resetChannelOf cs server d) := by
  obtain ⟨ch, pts, t⟩ := d
  simp only [ChannelStore.resetDialogs, List.foldl_cons, List.foldl_nil, RStore.resetChannelOf,
    ChannelStore.resetChannel, ChannelStore.resetUnlisted]
  have kh := fun (x : RStore) how => resetHistory_acct x ch how
  have kk := fun (x : RStore) => keepAbove_acct x cs ch t.top
  have kp := fun (x : RStore) => putTopDate_parts x ch t.top t.message
  have ks := fun (x : RStore) st => setChannelState_acct x ch st
  by_cases hl : t.listed = true
  · simp only [hl, ↓reduceIte]
    cases hst : cs.state ch with
    | some current =>
      simp only
      by_cases hp : pts < current.pts
      · simp only [hp, ↓reduceIte]
        by_cases ht : t.top.any (server.touchedBetween ch pts current.pts ·) = true
        · simp only [ht, ↓reduceIte]
          exact ⟨(cks_history (cks_holes h _) ch _).1, keepsAcct_of (kh r _)⟩
        · simp only [ht, Bool.false_eq_true, ↓reduceIte]
          refine ⟨(cks_putTop (cks_history (cks_holes h _) ch _).1 ch t.top t.message).1, keepsAcct_of ?_⟩
          rw [(kp _).2.1, (kp _).2.2.1, (kp _).2.2.2]; exact kh r _
      · simp only [hp, ↓reduceIte]
        by_cases he : (current.pts == pts) = true
        · simp only [he, ↓reduceIte]
          refine ⟨(cks_putTop (cks_keepAbove (cks_history h ch _).1 ch t.top).1 ch t.top t.message).1,
            keepsAcct_of ?_⟩
          rw [(kp _).2.1, (kp _).2.2.1, (kp _).2.2.2, (kk _).1, (kk _).2.1, (kk _).2.2]; exact kh r _
        · simp only [he, Bool.false_eq_true, ↓reduceIte]
          refine ⟨(cks_set (cks_putTop (cks_keepAbove (cks_history h ch _).1 ch t.top).1 ch t.top t.message).1 ch
            _).1, keepsAcct_of ?_⟩
          rw [(ks _ _).1, (ks _ _).2.1, (ks _ _).2.2, (kp _).2.1, (kp _).2.2.1, (kp _).2.2.2, (kk _).1, (kk _).2.1,
            (kk _).2.2]
          exact kh r _
    | none =>
      simp only
      refine ⟨(cks_set (cks_putTop (cks_keepAbove (cks_history h ch _).1 ch t.top).1 ch t.top t.message).1 ch _).1,
        keepsAcct_of ?_⟩
      rw [(ks _ _).1, (ks _ _).2.1, (ks _ _).2.2, (kp _).2.1, (kp _).2.2.1, (kp _).2.2.2, (kk _).1, (kk _).2.1,
        (kk _).2.2]
      exact kh r _
  · simp only [hl, Bool.false_eq_true, ↓reduceIte]
    exact ⟨(cks_history (cks_holes h _) ch _).1, keepsAcct_of (kh r _)⟩

/-- The reset's channels, dialog after dialog, as M3's `resetDialogs`. -/
theorem cks_resetChannels (server : Server) : ∀ (ds : List (Nat × Nat × ResetTop)) {r : RStore} {cs : ChannelStore},
    CKS r cs → CKS (r.resetChannels cs server ds) (cs.resetDialogs server ds) ∧ KeepsAcct r (r.resetChannels cs server ds)
  | [], _, _, h => ⟨h, rfl, rfl, rfl⟩
  | d :: ds, r, cs, h => by
    have h1 := cks_resetOne h server d
    have h2 := cks_resetChannels server ds h1.1
    exact ⟨h2.1, h1.2.trans h2.2⟩

/-! ### What each write leaves alone -/

/-- `r'` has `r`'s channels, kept posts, channel states and owed resets (the account rows touch none). -/
def ChatsOnly (r r' : RStore) : Prop :=
  r'.channels = r.channels ∧ r'.kept = r.kept ∧ r'.channelStates = r.channelStates ∧ r'.owed = r.owed

theorem ChatsOnly.trans {a b c : RStore} (h1 : ChatsOnly a b) (h2 : ChatsOnly b c) : ChatsOnly a c :=
  ⟨h2.1.trans h1.1, h2.2.1.trans h1.2.1, h2.2.2.1.trans h1.2.2.1, h2.2.2.2.trans h1.2.2.2⟩

theorem ChatsOnly.refl (r : RStore) : ChatsOnly r r := ⟨rfl, rfl, rfl, rfl⟩

theorem chatsOnly_setChat (r : RStore) (p : PeerId) (c : RChat) : ChatsOnly r (r.setChat p c) := ⟨rfl, rfl, rfl, rfl⟩

theorem chatsOnly_putAccount (r : RStore) (id : Nat) (m : StoredMessage) : ChatsOnly r (r.putAccount id m) :=
  ⟨rfl, rfl, rfl, rfl⟩

theorem chatsOnly_eraseAccount (r : RStore) (id : Nat) : ChatsOnly r (r.eraseAccount id) := ⟨rfl, rfl, rfl, rfl⟩

theorem chatsOnly_fold {α : Type} (f : RStore → α → RStore) (hf : ∀ r x, ChatsOnly r (f r x)) :
    ∀ (l : List α) (r : RStore), ChatsOnly r (l.foldl f r)
  | [], r => ChatsOnly.refl r
  | x :: xs, r => (hf r x).trans (chatsOnly_fold f hf xs (f r x))

theorem chatsOnly_applyAccountUpdate (r : RStore) (u : UpdateRecord H) : ChatsOnly r (r.applyAccountUpdate u) := by
  unfold RStore.applyAccountUpdate
  cases u.kind with
  | newMessage m => exact ⟨rfl, rfl, rfl, rfl⟩
  | edit m => simp only; split <;> exact ⟨rfl, rfl, rfl, rfl⟩
  | delete ids =>
    simp only; rw [← Array.foldl_toList]
    exact chatsOnly_fold (fun (r : RStore) id => ({ r with chats := r.chats.map fun x => (x.1, x.2.delete id) } : RStore))
      (fun _ _ => ⟨rfl, rfl, rfl, rfl⟩) _ _
  | webPage => exact ChatsOnly.refl r
  | other => exact ChatsOnly.refl r

theorem chatsOnly_commitAccount (r : RStore) (plan : Account.WritePlan H) : ChatsOnly r (r.commitAccount plan) := by
  have h : ∀ r1 : RStore, ChatsOnly r r1 → ChatsOnly r (match plan.state with
      | some st => { r1 with state := some st }
      | none => r1) := by
    intro r1 h1; split <;> exact ⟨h1.1, h1.2.1, h1.2.2.1, h1.2.2.2⟩
  unfold RStore.commitAccount
  simp only [← Array.foldl_toList]
  exact h _ (((chatsOnly_fold (fun (r1 : RStore) p => r1.setChat p ((r1.chat p).deliverHistory r.spacesOf
      ((plan.messages.toList.filter (·.key.peer == p)).map (·.key.id)))) (fun _ _ => ⟨rfl, rfl, rfl, rfl⟩) _ r).trans
    (chatsOnly_fold (fun (r : RStore) (m : MessageRecord H) => r.putAccount m.key.id (StoredMessage.ofRecord m))
      (fun _ _ => ⟨rfl, rfl, rfl, rfl⟩) _ _)).trans
    (chatsOnly_fold RStore.applyAccountUpdate chatsOnly_applyAccountUpdate _ _))

theorem chatsOnly_resetChat (r : RStore) (t : ResetTop) (past : Bool) : ChatsOnly r (r.resetChat t past) := by
  unfold RStore.resetChat
  split <;> exact ⟨rfl, rfl, rfl, rfl⟩

/-- Every message and post, state and owed reset of a store whose channel part is another's with other owed resets. -/
theorem refines_owedOnly {r : RStore} {s : Store} (h : RStore.Refines r s) (X : List Nat) :
    RStore.Refines { r with owed := X } { s with channels := { s.channels with owed := X } } :=
  ⟨h.state, h.channelStates, fun _ => Iff.rfl, h.account, h.channel, h.kept⟩

/-! ### The refinement at each write, on stores -/

theorem stateKept_fold {α : Type} (f : RStore → α → RStore) (hf : ∀ r x, (f r x).state = r.state) :
    ∀ (l : List α) (r : RStore), (l.foldl f r).state = r.state
  | [], _ => rfl
  | x :: xs, r => (stateKept_fold f hf xs (f r x)).trans (hf r x)

theorem applyAccountUpdate_state (r : RStore) (u : UpdateRecord H) : (r.applyAccountUpdate u).state = r.state := by
  unfold RStore.applyAccountUpdate
  cases u.kind with
  | newMessage m => rfl
  | edit m => simp only; split <;> rfl
  | delete ids =>
    simp only; rw [← Array.foldl_toList]
    exact stateKept_fold (fun (r : RStore) id => ({ r with chats := r.chats.map fun x => (x.1, x.2.delete id) } : RStore))
      (fun _ _ => rfl) _ _
  | webPage => rfl
  | other => rfl

theorem commitAccount_state (r : RStore) (plan : Account.WritePlan H) :
    (r.commitAccount plan).state = match plan.state with
      | some st => some st
      | none => r.state := by
  unfold RStore.commitAccount
  simp only [← Array.foldl_toList]
  have h := ((stateKept_fold (fun (r1 : RStore) p => r1.setChat p ((r1.chat p).deliverHistory r.spacesOf
      ((plan.messages.toList.filter (·.key.peer == p)).map (·.key.id)))) (fun _ _ => rfl)
      ((plan.messages.toList.map (·.key.peer)).eraseDups) r))
  have h2 := stateKept_fold (fun (r : RStore) (m : MessageRecord H) => r.putAccount m.key.id (StoredMessage.ofRecord m))
    (fun _ _ => rfl) plan.messages.toList
  have h3 := stateKept_fold RStore.applyAccountUpdate applyAccountUpdate_state plan.updates.toList
  rcases hst : plan.state with _ | st
  · simp only; rw [h3, h2, h]
  · rfl

theorem channel_eq_of_channels {r r' : RStore} (h : r'.channels = r.channels) (ch : Nat) : r'.channel ch = r.channel ch := by
  unfold RStore.channel; rw [h]

/-- An account plan's commit (the app's or the extension's). -/
theorem refines_commitAccount {r : RStore} {s : Store} (h : RStore.Refines r s) (plan : Account.WritePlan Unit) :
    RStore.Refines (r.commitAccount plan) (s.apply plan) := by
  have co := chatsOnly_commitAccount r plan
  have sc := store_apply_channels s plan
  refine ⟨?_, fun ch => ?_, fun ch => ?_, acct_commitAccount h.account plan, fun ch id => ?_, fun k hk => ?_⟩
  · rw [commitAccount_state]
    have hc := (store_content_frame s plan).2
    unfold Store.apply
    rcases hst : plan.state with _ | st
    · simp only; rw [hc]; exact h.state
    · rfl
  · rw [co.2.2.1, sc]; exact h.channelStates ch
  · rw [co.2.2.2, sc]; exact h.owed ch
  · rw [sc, channel_eq_of_channels co.1, co.2.1]; exact h.channel ch id
  · rw [channel_eq_of_channels co.1]; rw [co.2.1] at hk; exact h.kept k hk

/-- `r'` has `r`'s chats, state, channel states and owed resets (a channel plan's content touches none). -/
def ChannelsOnly (r r' : RStore) : Prop :=
  r'.chats = r.chats ∧ r'.state = r.state ∧ r'.channelStates = r.channelStates ∧ r'.owed = r.owed

theorem ChannelsOnly.trans {a b c : RStore} (h1 : ChannelsOnly a b) (h2 : ChannelsOnly b c) : ChannelsOnly a c :=
  ⟨h2.1.trans h1.1, h2.2.1.trans h1.2.1, h2.2.2.1.trans h1.2.2.1, h2.2.2.2.trans h1.2.2.2⟩

theorem channelsOnly_fold {α : Type} (f : RStore → α → RStore) (hf : ∀ r x, ChannelsOnly r (f r x)) :
    ∀ (l : List α) (r : RStore), ChannelsOnly r (l.foldl f r)
  | [], _ => ⟨rfl, rfl, rfl, rfl⟩
  | x :: xs, r => (hf r x).trans (channelsOnly_fold f hf xs (f r x))

theorem channelsOnly_keep (r : RStore) (ch id : Nat) : ChannelsOnly r (r.keep ch id) := by
  unfold RStore.keep; split <;> exact ⟨rfl, rfl, rfl, rfl⟩

theorem channelsOnly_applyChannelUpdate (r : RStore) (ch : Nat) (u : UpdateRecord H) :
    ChannelsOnly r (r.applyChannelUpdate ch u) := by
  unfold RStore.applyChannelUpdate
  cases u.kind with
  | newMessage m => exact ⟨rfl, rfl, rfl, rfl⟩
  | edit m => exact ⟨rfl, rfl, rfl, rfl⟩
  | delete ids =>
    simp only; rw [← Array.foldl_toList]
    exact channelsOnly_fold (fun (r : RStore) id => (r.setChannel ch ((r.channel ch).delete id)).unkeep ch id)
      (fun _ _ => ⟨rfl, rfl, rfl, rfl⟩) _ _
  | webPage => exact ⟨rfl, rfl, rfl, rfl⟩
  | other => exact ⟨rfl, rfl, rfl, rfl⟩

/-- M3's channel store `cs'` has `cs`'s states and owed resets. -/
def CsFrame (cs cs' : ChannelStore) : Prop := cs'.states = cs.states ∧ cs'.owed = cs.owed

theorem csFrame_fold {α : Type} (f : ChannelStore → α → ChannelStore) (hf : ∀ cs x, CsFrame cs (f cs x)) :
    ∀ (l : List α) (cs : ChannelStore), CsFrame cs (l.foldl f cs)
  | [], _ => ⟨rfl, rfl⟩
  | x :: xs, cs => by
    have h1 := hf cs x
    have h2 := csFrame_fold f hf xs (f cs x)
    exact ⟨h2.1.trans h1.1, h2.2.trans h1.2⟩

theorem csFrame_applyUpdate (cs : ChannelStore) (ch : Nat) (u : UpdateRecord Unit) : CsFrame cs (cs.applyUpdate ch u) := by
  unfold ChannelStore.applyUpdate
  cases u.kind with
  | newMessage m => exact ⟨rfl, rfl⟩
  | edit m =>
    show CsFrame cs (cs.edit ch m)
    unfold ChannelStore.edit
    by_cases he : (cs.message ch m.key.id).isSome = true
    · rw [if_pos he]; exact ⟨rfl, rfl⟩
    · rw [if_neg he]; exact ⟨rfl, rfl⟩
  | delete ids =>
    simp only; rw [← Array.foldl_toList]
    exact csFrame_fold (fun cs id => cs.erase ch id) (fun _ _ => ⟨rfl, rfl⟩) _ _
  | webPage => exact ⟨rfl, rfl⟩
  | other => exact ⟨rfl, rfl⟩

theorem channelsOnly_channelContent (r : RStore) (cs : ChannelStore) (plan : Channels.WritePlan Unit) :
    ChannelsOnly r (r.channelContent cs plan) := by
  unfold RStore.channelContent
  cases plan.hole with
  | some top =>
    unfold RStore.keepAbove
    exact ((channelsOnly_fold _ (fun r id => channelsOnly_keep r _ id) _ r).trans ⟨rfl, rfl, rfl, rfl⟩).trans
      (channelsOnly_fold (fun (r : RStore) (x : Nat × StoredMessage) => r.unkeep plan.channel.id x.1)
        (fun _ _ => ⟨rfl, rfl, rfl, rfl⟩) _ _)
  | none =>
    exact (show ChannelsOnly r (r.setChannel plan.channel.id _) from ⟨rfl, rfl, rfl, rfl⟩).trans
      (channelsOnly_fold (fun (r : RStore) (x : Nat × StoredMessage) => r.unkeep plan.channel.id x.1)
        (fun _ _ => ⟨rfl, rfl, rfl, rfl⟩) _ _)

theorem commitChannel_parts (r : RStore) (cs : ChannelStore) (plan : Channels.WritePlan Unit) :
    (r.commitChannel cs plan).chats = r.chats ∧ (r.commitChannel cs plan).state = r.state ∧
      (r.commitChannel cs plan).channelStates =
        (plan.channel.id, plan.state) :: r.channelStates.filter (·.1 != plan.channel.id) ∧
      (r.commitChannel cs plan).owed = match plan.origin with
        | .reset => r.owed.filter (· != plan.channel.id)
        | _ => r.owed := by
  have hr := (channelsOnly_channelContent r cs plan).trans
    (channelsOnly_fold _ (fun r u => channelsOnly_applyChannelUpdate r plan.channel.id u) plan.updates.toList _)
  unfold RStore.commitChannel
  simp only [← Array.foldl_toList]
  cases plan.origin <;> simp only [RStore.setChannelState] <;> rw [hr.1, hr.2.1, hr.2.2.1, hr.2.2.2] <;>
    exact ⟨rfl, rfl, rfl, rfl⟩

theorem apply_parts (cs : ChannelStore) (plan : Channels.WritePlan Unit) :
      (cs.apply plan).states = (plan.channel.id, plan.state) :: cs.states.filter (·.1 != plan.channel.id) ∧
      (cs.apply plan).owed = match plan.origin with
        | .reset => cs.owed.filter (· != plan.channel.id)
        | _ => cs.owed := by
  have key : ∀ holed : ChannelStore, CsFrame cs holed →
      CsFrame cs (plan.updates.toList.foldl (fun (cs : ChannelStore) u => cs.applyUpdate plan.channel.id u)
        (plan.messages.toList.foldl (fun (cs : ChannelStore) (m : MessageRecord Unit) => cs.put plan.channel.id m)
          holed)) := by
    intro holed h1
    have h2 := csFrame_fold (fun (cs : ChannelStore) (m : MessageRecord Unit) => cs.put plan.channel.id m)
      (fun _ _ => ⟨rfl, rfl⟩) plan.messages.toList holed
    have h3 := csFrame_fold (fun (cs : ChannelStore) u => cs.applyUpdate plan.channel.id u)
      (fun cs u => csFrame_applyUpdate cs _ u) plan.updates.toList
      (plan.messages.toList.foldl (fun (cs : ChannelStore) (m : MessageRecord Unit) => cs.put plan.channel.id m) holed)
    exact ⟨(h3.1.trans h2.1).trans h1.1, (h3.2.trans h2.2).trans h1.2⟩
  unfold ChannelStore.apply
  simp only [← Array.foldl_toList]
  cases plan.hole with
  | some top =>
    have k := key (cs.writeHole plan.channel.id top) ⟨rfl, rfl⟩
    cases plan.origin <;> simp only [ChannelStore.setState] <;> rw [k.1, k.2] <;> exact ⟨rfl, rfl⟩
  | none =>
    have k := key cs ⟨rfl, rfl⟩
    cases plan.origin <;> simp only [ChannelStore.setState] <;> rw [k.1, k.2] <;> exact ⟨rfl, rfl⟩

theorem lookup_cons_filter {β : Type} (l : List (Nat × β)) (k : Nat) (v : β) (q : Nat) :
    ((k, v) :: l.filter (·.1 != k)).lookup q = if q = k then some v else l.lookup q := by
  by_cases hq : q = k
  · subst hq; simp [List.lookup]
  · have : (q == k) = false := by simpa using hq
    simp only [List.lookup, this, if_neg hq]
    exact datesLookup_filter_ne _ _ _ hq

/-- A channel plan's commit. -/
theorem refines_commitChannel {r : RStore} {s : Store} (h : RStore.Refines r s) (plan : Channels.WritePlan Unit) :
    RStore.Refines (r.commitChannel s.channels plan) { s with channels := s.channels.apply plan } := by
  have ck := ck_commitChannel ⟨h.channel, h.kept⟩ plan
  have rp := commitChannel_parts r s.channels plan
  have ap := apply_parts s.channels plan
  refine ⟨?_, fun ch => ?_, fun ch => ?_, fun p id => ?_, ck.1, ck.2⟩
  · rw [rp.2.1]; exact h.state
  · show _ = (s.channels.apply plan).states.lookup ch
    rw [rp.2.2.1, ap.1, lookup_cons_filter, lookup_cons_filter]
    split
    · rfl
    · exact h.channelStates ch
  · rw [rp.2.2.2, ap.2]
    cases plan.origin <;> simp only [List.mem_filter, h.owed ch]
  · rw [show (r.commitChannel s.channels plan).chat p = r.chat p by unfold RStore.chat; rw [rp.1]]
    exact h.account p id

/-! ### The resets' refinement, on stores -/

theorem resetChat_state (r : RStore) (t : ResetTop) (past : Bool) : (r.resetChat t past).state = r.state := by
  unfold RStore.resetChat; split <;> rfl

theorem putTop_state (s : Store) (t : ResetTop) : (s.putTop t).state = s.state := by
  unfold Store.putTop; split <;> rfl

theorem resetFold_state (past : Bool) : ∀ (tops : List ResetTop) (s : Store),
    (tops.foldl (fun s t => if t.listed then (if past then s else s.dropGhostTail t).putTop t else s) s).state = s.state
  | [], _ => rfl
  | t :: rest, s => by
    simp only [List.foldl_cons]
    rw [resetFold_state past rest]
    split
    · rw [putTop_state]; split <;> rfl
    · rfl

theorem cks_of_chatsOnly {r r' : RStore} {cs : ChannelStore} (h : ChatsOnly r r') (c : CKS r cs) : CKS r' cs :=
  ⟨⟨fun ch id => by rw [channel_eq_of_channels h.1, h.2.1]; exact c.1.1 ch id,
    fun k hk => by rw [channel_eq_of_channels h.1]; rw [h.2.1] at hk; exact c.1.2 k hk⟩,
   fun ch => by rw [h.2.2.1]; exact c.2 ch⟩

theorem chat_eq_of_chats {r r' : RStore} (h : r'.chats = r.chats) (p : PeerId) : r'.chat p = r.chat p := by
  unfold RStore.chat; rw [h]

/-- The account reset's write (`World.next`'s `commitAccountReset` over a store with a state). -/
theorem refines_accountReset {r : RStore} {v : World} (h : RStore.Refines r v.store) (hn : KeysNodup v.store)
    (answer : Token × Nat × List ResetTop) (dialogs : List (Nat × Nat × ResetTop)) :
    RStore.Refines (r.accountReset v answer dialogs)
      { v.store.accountResetWrite answer.2.2 answer.2.1 with
        channels := v.store.channels.resetDialogs v.server dialogs } := by
  unfold RStore.accountReset Store.accountResetWrite
  simp only
  have co := chatsOnly_fold (fun (r : RStore) t => r.resetChat t (decide (answer.2.1 < v.store.pts)))
    (fun r t => chatsOnly_resetChat r t _) answer.2.2 r
  have st := stateKept_fold (fun (r : RStore) t => r.resetChat t (decide (answer.2.1 < v.store.pts)))
    (fun r t => resetChat_state r t _) answer.2.2 r
  have acc := acct_resetFold (decide (answer.2.1 < v.store.pts)) answer.2.2 h.account hn
  have cks0 : CKS (if decide (answer.2.1 < v.store.pts) = true then answer.2.2.foldl
      (fun (r : RStore) t => r.resetChat t (decide (answer.2.1 < v.store.pts))) r else
      { answer.2.2.foldl (fun (r : RStore) t => r.resetChat t (decide (answer.2.1 < v.store.pts))) r with
        state := (answer.2.2.foldl (fun (r : RStore) t => r.resetChat t (decide (answer.2.1 < v.store.pts))) r).state.map
          fun s => { s with pts := answer.2.1 } }) v.store.channels := by
    split
    · exact cks_of_chatsOnly co ⟨⟨h.channel, h.kept⟩, h.channelStates⟩
    · exact cks_of_chatsOnly (co.trans ⟨rfl, rfl, rfl, rfl⟩) ⟨⟨h.channel, h.kept⟩, h.channelStates⟩
  have fin := cks_resetChannels v.server dialogs cks0
  refine ⟨?_, fin.1.2, fun ch => ?_, fun p id => ?_, fin.1.1.1, fin.1.1.2⟩
  · rw [fin.2.2.1]
    by_cases hp : answer.2.1 < v.store.pts
    · simp only [hp, decide_true, ↓reduceIte] at st ⊢
      unfold Store.resetPastTo; simp only
      rw [resetPastTo_fold, resetFold_state, st]; exact h.state
    · simp only [hp, decide_false, Bool.false_eq_true, ↓reduceIte] at st ⊢
      unfold Store.resetTo; simp only
      rw [st, h.state]
  · show ch ∈ _ ↔ ch ∈ (v.store.channels.resetDialogs v.server dialogs).owed
    rw [fin.2.2.2, resetDialogs_owed v.server dialogs]
    split
    · rw [co.2.2.2]; exact h.owed ch
    · show ch ∈ (answer.2.2.foldl _ r).owed ↔ _; rw [co.2.2.2]; exact h.owed ch
  · rw [chat_eq_of_chats fin.2.1]
    by_cases hp : answer.2.1 < v.store.pts
    · simp only [hp, decide_true, ↓reduceIte] at acc ⊢
      unfold Store.resetPastTo; simp only
      rw [resetPastTo_fold]; exact acc p id
    · simp only [hp, decide_false, Bool.false_eq_true, ↓reduceIte] at acc ⊢
      unfold Store.resetTo; simp only
      rw [resetTo_fold]; exact acc p id

/-- A first launch's write (`commitFirstLaunch` over a store without a state). -/
theorem refines_firstLaunch {r : RStore} {v : World} (h : RStore.Refines r v.store) (hn : KeysNodup v.store)
    (answer : Token × AccountState × List ResetTop) (dialogs : List (Nat × Nat × ResetTop)) :
    RStore.Refines (r.firstLaunch v answer dialogs)
      { v.store.firstLaunchTo answer.2.2 answer.2.1 with
        channels := v.store.channels.resetDialogs v.server dialogs } := by
  unfold RStore.firstLaunch Store.firstLaunchTo Store.resetTo
  simp only
  have co := chatsOnly_fold (fun (r : RStore) t => r.resetChat t false) (fun r t => chatsOnly_resetChat r t _)
    answer.2.2 r
  have acc := acct_resetFold false answer.2.2 h.account hn
  have cks0 : CKS ({ answer.2.2.foldl (fun (r : RStore) t => r.resetChat t false) r with state := some answer.2.1 } :
      RStore) v.store.channels :=
    cks_of_chatsOnly (co.trans ⟨rfl, rfl, rfl, rfl⟩) ⟨⟨h.channel, h.kept⟩, h.channelStates⟩
  have fin := cks_resetChannels v.server dialogs cks0
  refine ⟨?_, fin.1.2, fun ch => ?_, fun p id => ?_, fin.1.1.1, fin.1.1.2⟩
  · rw [fin.2.2.1]
  · show ch ∈ _ ↔ ch ∈ (v.store.channels.resetDialogs v.server dialogs).owed
    rw [fin.2.2.2, resetDialogs_owed v.server dialogs]
    show ch ∈ (answer.2.2.foldl _ r).owed ↔ _; rw [co.2.2.2]; exact h.owed ch
  · rw [chat_eq_of_chats fin.2.1]
    rw [resetTo_fold] at *
    exact acc p id

/-! ### Each M3 move -/

theorem refines_same {r : RStore} {v v' : World} {c : Choice} (hs : v'.store = v.store) (h : RStore.Refines r v.store) :
    RStore.Refines (r.afterMain v c v') v'.store := by
  unfold RStore.afterMain
  rw [if_pos (by rw [hs]; exact beq_self_eq_true _), hs]; exact h

theorem performEffect_commit_rejected (w : World) (t : Token) (p : Account.WritePlan Unit)
    (hg : ¬ p.guard.holds w.store.state = true) : (w.performEffect (.commit t p)).store = w.store := by
  rw [performEffect_commit_def]
  have hc : w.store.commit p = { store := w.store, result := .rejected w.store.state } := by
    unfold Store.commit; rw [if_neg hg]
  unfold World.commitMoved
  rw [hc]
  unfold World.askAfterCommit World.withChannelsOf
  rfl

theorem refines_selfOwed {r : RStore} {s : Store} (h : RStore.Refines r s) :
    RStore.Refines { r with owed := s.channels.owed } s :=
  ⟨h.state, h.channelStates, fun _ => Iff.rfl, h.account, h.channel, h.kept⟩

theorem store_of_beq {a b : Store} (h : ¬ (a == b) = true) : a ≠ b := fun e => h (by rw [e]; exact beq_self_eq_true _)

theorem store_fold_chFeed {α : Type} (l : List α) (p : α → Bool) (f : α → Channels.Input Unit) {v : World} :
    (l.foldl (fun w x => if p x then w.chFeed (f x) else w) v).store = v.store :=
  fold_ite_keeps (fun w => w.store = v.store) (fun _ _ h => h) l p f rfl

theorem next_commitFirstLaunch_store {v v' : World} {i : Nat} (hn : v.next (.commitFirstLaunch i) = some v') :
    ∃ x, v.firstLaunchAnswers[i]? = some x ∧
      (v.store.state.isNone = true → v'.store = { v.store.firstLaunchTo x.2.2 x.2.1 with
        channels := v.store.channels.resetDialogs v.server
          (((v.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD []) }) ∧
      (v.store.state.isNone = false → v'.store = v.store) := by
  simp only [World.next, Option.map_eq_some_iff] at hn
  obtain ⟨x, hx, rfl⟩ := hn
  refine ⟨x, hx, fun hst => ?_, fun hst => ?_⟩
  · simp only [hst, ↓reduceIte]
    rw [store_fold_chFeed]
    split
    · rfl
    · rw [channelsStarted_store]
  · simp only [hst, Bool.false_eq_true, ↓reduceIte]

/-- Every M3 move: the finer store's write (`RStore.afterMain`) refines the store M3's move leaves. -/
theorem refines_next {v v' : World} (inv : Inv v) {r : RStore} (h : RStore.Refines r v.store) {c : Choice}
    (hn : v.next c = some v') : RStore.Refines (r.afterMain v c v') v'.store := by
  have same : v'.store = v.store → RStore.Refines (r.afterMain v c v') v'.store := fun hs => refines_same hs h
  cases c with
  | mutate m => simp only [World.next, Option.some.injEq] at hn; subst hn; exact same (mutated_store v m).1
  | duplicatePush i | dropPush i =>
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact same rfl
  | dropOther i => simp only [World.next, Option.some.injEq] at hn; subst hn; exact same rfl
  | recordPage c => obtain ⟨rfl, -⟩ := next_recordPage hn; exact same rfl
  | observe i => obtain ⟨p, -, -, -, rfl⟩ := next_observe hn; exact same (by rw [chFeed_store])
  | deliverPush i =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact same (by rw [feed_store])
    · cases hn
  | deliverReset | deliverCoveredReset =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.some.injEq] at hn; subst hn; exact same (by rw [feed_store])
    · cases hn
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, he, rfl⟩ := hn
    unfold RStore.afterMain
    split
    · rename_i heq; rw [beq_iff_eq.mp heq]; exact h
    · rename_i hne
      simp only [he]
      cases e with
      | commit t p =>
        by_cases hg : p.guard.holds v.store.state = true
        · obtain ⟨o, cw, hw⟩ := performEffect_commit { v with effects := v.effects.eraseIdx i } t p
          rw [hw]
          have hc : (v.store.commit p).store = v.store.apply p := by unfold Store.commit; rw [if_pos hg]
          show RStore.Refines { r.commitAccount p with owed := _ }
            { (v.store.commit p).store with channels := { (v.store.commit p).store.channels with owed := o } }
          rw [hc]
          have := refines_owedOnly (refines_commitAccount h p) o
          rw [store_apply_channels] at this ⊢
          exact this
        · exact absurd (performEffect_commit_rejected { v with effects := v.effects.eraseIdx i } t p hg)
            (store_of_beq hne)
      | endChain t ev =>
        obtain ⟨b, x, cw, hw⟩ := performEffect_endChain { v with effects := v.effects.eraseIdx i } t ev
        rw [hw]
        exact refines_owedOnly h x
      | firstLaunchCommit t b st =>
        exfalso; apply store_of_beq hne
        simp only [World.performEffect]; split <;> rfl
      | readPollInputs t => exact absurd rfl (store_of_beq hne)
      | send t q => exact absurd rfl (store_of_beq hne)
      | startTimer t d => exact absurd rfl (store_of_beq hne)
      | waitBeforeReset t d => exact absurd rfl (store_of_beq hne)
      | resetAccount t q => exact absurd rfl (store_of_beq hne)
      | dispatch t x => exact absurd rfl (store_of_beq hne)
      | runCustom t x => exact absurd rfl (store_of_beq hne)
      | probe t => exact absurd rfl (store_of_beq hne)
      | replayPrebuilt t x => exact absurd rfl (store_of_beq hne)
      | barrierPassed t => exact absurd rfl (store_of_beq hne)
      | status x => exact absurd rfl (store_of_beq hne)
  | answer i =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact same (by split <;> rfl)
    · cases hn
  | fail i | fire i => simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact same rfl
  | deliver i =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact same (by rw [feed_store])
    · cases hn
  | kill =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.some.injEq] at hn; subst hn; exact same rfl
    · cases hn
  | launch =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.some.injEq] at hn; subst hn
      refine same ?_
      unfold World.launched; dsimp only
      split
      · exact channelsStarted_keeps (fun w => w.store = v.store) (fun _ _ h => h) (by rw [feed_store])
      · rw [feed_store]
    · cases hn
  | answerAccountReset i | answerFirstPages i =>
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact same rfl
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at hn
    obtain ⟨x, hx, rfl⟩ := hn
    by_cases hst : v.store.state.isSome = true
    · simp only [hst, ↓reduceIte]
      unfold RStore.afterMain
      split
      · rename_i heq; rw [beq_iff_eq.mp heq]; exact h
      · simp only [hx]
        rw [store_fold_chFeed]
        exact refines_accountReset h inv.store.keys x _
    · simp only [hst, Bool.false_eq_true, ↓reduceIte]
      exact refines_same rfl h
  | commitFirstLaunch i =>
    obtain ⟨x, hx, hyes, hno⟩ := next_commitFirstLaunch_store hn
    by_cases hst : v.store.state.isNone = true
    · unfold RStore.afterMain
      split
      · rename_i heq; rw [beq_iff_eq.mp heq]; exact h
      · simp only [hx]
        rw [hyes hst]
        exact refines_firstLaunch h inv.store.keys x _
    · exact same (hno (Bool.eq_false_iff.mpr hst))
  | extLaunch =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.some.injEq] at hn; subst hn; exact same (by rw [extFeed_store])
    · cases hn
  | extKill =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.some.injEq] at hn; subst hn; exact same rfl
    · cases hn
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, he, rfl⟩ := hn
    unfold RStore.afterMain
    split
    · rename_i heq; rw [beq_iff_eq.mp heq]; exact h
    · rename_i hne
      simp only [he]
      cases e with
      | commit t p =>
        by_cases hg : p.guard.holds v.store.state = true
        · show RStore.Refines (r.commitAccount p) (v.store.commit p).store
          have hc : (v.store.commit p).store = v.store.apply p := by unfold Store.commit; rw [if_pos hg]
          rw [hc]; exact refines_commitAccount h p
        · exfalso; apply store_of_beq hne
          show (v.store.commit p).store = v.store
          unfold Store.commit; rw [if_neg hg]
      | _ => exact absurd rfl (store_of_beq hne)
  | extAnswer i =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact same rfl
    · cases hn
  | extFail i | extFire i =>
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact same rfl
  | extDeliver i =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact same (by rw [extFeed_store])
    · cases hn
  | foreground | addCustom | addBarrier | removeBarrier _ | addPrebuilt =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.some.injEq] at hn; subst hn; exact same (by rw [feed_store])
    · cases hn
  | chDuplicatePush _ | chDropPush _ | chFail _ | chFire _ =>
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact same rfl
  | chDeliverPush i | chDeliver i =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact same (by rw [chFeed_store])
    · cases hn
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, he, rfl⟩ := hn
    unfold RStore.afterMain
    split
    · rename_i heq; rw [beq_iff_eq.mp heq]; exact h
    · rename_i hne
      simp only [he]
      cases e with
      | commit t plan =>
        by_cases hg : (v.store.channels.state plan.channel.id == plan.guard) = true
        · have hc : (v.store.channels.commit plan).1 = v.store.channels.apply plan := by
            unfold ChannelStore.commit; rw [if_pos hg]
          simp only [World.chPerformEffect, hc]
          exact refines_selfOwed (refines_commitChannel h plan)
        · exfalso; apply store_of_beq hne
          show ({ v.store with channels := (v.store.channels.commit plan).1 } : Store) = v.store
          unfold ChannelStore.commit; rw [if_neg hg]
      | resetsSettled => exact absurd (by show (World.feed _ _).store = _; rw [feed_store]) (store_of_beq hne)
      | _ => exact absurd rfl (store_of_beq hne)
  | chAnswer i =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact same rfl
    · cases hn
  | unwatch i =>
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact same (by rw [chFeed_store])
  | watch _ | rejoin _ | openChannel _ =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.some.injEq] at hn; subst hn; exact same (by rw [chFeed_store])
    · cases hn
  | leave _ =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.some.injEq] at hn; subst hn; exact same rfl
    · cases hn

/-! ### Every reachable one world -/

theorem afterMain_rstore (w : SyncWorld) (c : Choice) (m : World) :
    (w.afterMain c m).rstore = w.rstore.afterMain w.main c m := by
  unfold SyncWorld.afterMain; split
  · rfl
  · split <;> rfl

theorem adopt_rstore (v : SyncWorld) (st : One.Stepped Unit) : (v.adopt st).rstore = v.rstore ∧ (v.adopt st).main = v.main :=
  ⟨rfl, rfl⟩

/-- The initial and fresh stores, with no message and no post: the finer store they stand for refines them. -/
theorem refines_ofStore {s : Store} (hm : s.messages = []) (hc : s.channels.messages = []) :
    RStore.Refines (RStore.ofStore s) s := by
  refine ⟨rfl, fun _ => rfl, fun _ => Iff.rfl, fun p id => ?_, fun ch id => ?_, fun k hk => ?_⟩
  · simp [RStore.ofStore, RStore.chat, Store.message, hm, List.lookup]
  · simp [RStore.ofStore, RStore.channel, ChannelStore.message, hc, List.lookup]
  · cases hk

/-! ### History's machine (phase C4b.3b-2): it writes the histories, never what M3 knows of the messages -/

/-- What a history's write leaves of the finer store but its histories. -/
structure SameButHistories (r r' : RStore) : Prop where
  state : r'.state = r.state
  channelStates : r'.channelStates = r.channelStates
  owed : r'.owed = r.owed
  kept : r'.kept = r.kept
  chat : ∀ p, (r'.chat p).dates = (r.chat p).dates
  channel : ∀ ch, (r'.channel ch).dates = (r.channel ch).dates

theorem SameButHistories.refl (r : RStore) : SameButHistories r r := ⟨rfl, rfl, rfl, rfl, fun _ => rfl, fun _ => rfl⟩

/-- The spaces map is a ghost beside the histories: setting it keeps what `SameButHistories` reads. -/
theorem sameButHistories_spaces {r r' : RStore} (h : SameButHistories r r') (x : List (Nat × MsgSpaces)) :
    SameButHistories r { r' with spaces := x } :=
  ⟨h.state, h.channelStates, h.owed, h.kept, h.chat, h.channel⟩

theorem SameButHistories.trans {a b c : RStore} (h : SameButHistories a b) (k : SameButHistories b c) : SameButHistories a c :=
  ⟨k.state.trans h.state, k.channelStates.trans h.channelStates, k.owed.trans h.owed, k.kept.trans h.kept,
   fun p => (k.chat p).trans (h.chat p), fun ch => (k.channel ch).trans (h.channel ch)⟩

theorem adoptHistory_same (r : RStore) (c : OneChat) (s : HStore) : SameButHistories r (r.adoptHistory c s) := by
  have account (p : PeerId) (g : List (PeerId × Nat)) :
      SameButHistories r { r.setChat p { r.chat p with history := s } with gone := g } := by
    refine ⟨rfl, rfl, rfl, rfl, fun q => ?_, fun _ => rfl⟩
    show ((r.setChat p _).chat q).dates = _
    rw [chat_setChat]; split
    · rename_i e; rw [e]
    · rfl
  unfold RStore.adoptHistory
  split
  · exact .refl r
  · dsimp only
    split
    · rename_i i _
      refine ⟨rfl, rfl, rfl, rfl, fun _ => rfl, fun q => ?_⟩
      show ((r.setChannel i.id _).channel q).dates = _
      rw [channel_setChannel]; split
      · rename_i e; rw [e]
      · rfl
    · exact account _ _

theorem adoptHistories_same (r : RStore) (chats : List OneChat) (w : HistoryWorld) :
    SameButHistories r (r.adoptHistories chats w) := by
  unfold RStore.adoptHistories
  induction chats generalizing r with
  | nil => exact .refl r
  | cons c cs ih => exact (adoptHistory_same r c _).trans (ih _)

/-- A move of history's machine. -/
theorem sw_hist_same {w w' : SyncWorld} {d : HChoice} (hn : w.next (.hs d) = some w') :
    SameButHistories w.rstore w'.rstore := by
  simp only [SyncWorld.next] at hn
  obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hn
  unfold OneHistory.next at hx
  split at hx
  · dsimp only at hx
    split at hx
    · cases hx; exact .refl _
    · obtain ⟨_, -, rfl⟩ := Option.map_eq_some_iff.mp hx
      exact sameButHistories_spaces (adoptHistories_same ..) _
  · cases hx

theorem refines_sameButHistories {r r' : RStore} {s : Store} (k : SameButHistories r r') (h : RStore.Refines r s) :
    RStore.Refines r' s :=
  ⟨k.state.trans h.state, fun ch => by rw [k.channelStates]; exact h.channelStates ch,
   fun ch => by rw [k.owed]; exact h.owed ch, fun p id => by rw [k.chat]; exact h.account p id,
   fun ch id => by rw [k.kept, k.channel]; exact h.channel ch id,
   fun x hx => by rw [k.channel]; exact h.kept x (by rw [← k.kept]; exact hx)⟩

/-- A move of the one world, as its finer store sees it: an M3 move `c`, the finer store written as `c` wrote M3's;
neither store moved; or history's machine wrote its histories and M3's store stayed. -/
theorem sw_rstore_moves {w w' : SyncWorld} (s : SStep w w') :
    (∃ c, w.main.next c = some w'.main ∧ w'.rstore = w.rstore.afterMain w.main c w'.main) ∨
      (w'.rstore = w.rstore ∧ w'.main.store = w.main.store) ∨
      ((∃ d, w.next (.hs d) = some w') ∧ w'.main = w.main) := by
  obtain ⟨c, hn⟩ := s
  cases c with
  | main c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
    · obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
      exact .inl ⟨c, by rw [afterMain_main]; exact hm, by rw [afterMain_rstore, afterMain_main]⟩
  | answerPage ch =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    obtain ⟨rfl, -⟩ := next_recordPage hm
    exact .inr (.inl ⟨rfl, rfl⟩)
  | observe i =>
    have hs := sw_observe_keeps_pts hn
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact .inr (.inl ⟨rfl, hs⟩)
  | firstPage cs hole | tick c | run =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
      obtain ⟨h1, h2⟩ := adopt_rstore w _
      exact .inr (.inl ⟨h1, by rw [h2]⟩)
    · cases hn
  | chainEnd i =>
    simp only [SyncWorld.next] at hn
    split at hn
    · obtain ⟨g, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      obtain ⟨h1, h2⟩ := adopt_rstore ({ w with chainEnds := w.chainEnds.eraseIdx i } : SyncWorld) _
      exact .inr (.inl ⟨h1, by rw [h2]⟩)
    · cases hn
  | cl _ | tl _ | rs _ | ob _ | rf _ | rx _ | ct _ =>
    rw [sw_domain_eq rfl hn]; exact .inr (.inl ⟨rfl, rfl⟩)
  | hs d => exact .inr (.inr ⟨⟨d, hn⟩, by rw [sw_hist_eq hn]⟩)

/-- Every reachable one world's finer store refines its M3 store (phase C3: R1–R3). -/
theorem sw_refines_always {w : SyncWorld} (h : SReachable w) : w.rstore.Refines w.main.store := by
  induction h with
  | initial => exact refines_ofStore rfl rfl
  | fresh => exact refines_ofStore rfl rfl
  | step hr s ih =>
    rcases sw_rstore_moves s with ⟨c, hm, hrs⟩ | ⟨hrs, hs⟩ | ⟨⟨d, hd⟩, hs⟩
    · rw [hrs]; exact refines_next (sw_inv hr).inv ih hm
    · rw [hrs, hs]; exact ih
    · rw [hs]; exact refines_sameButHistories (sw_hist_same hd) ih

/-- Every reachable one world's finer store holds M3's state, so `sw_pts_monotone` holds of it as stated. -/
theorem sw_rstore_state {w : SyncWorld} (h : SReachable w) : w.rstore.state = w.main.store.state :=
  (sw_refines_always h).state

end Proofs

import Proofs.One.Records

/-!
The one world's projection of history (phase C4b.3b-2): the chats `oneChats` gives, each under its own key, and what the
projected world reads of each, its store, its server ids, whether it confirms; what a move's write leaves of the finer
store (`adoptHistories`).
-/

namespace Proofs

open Model SyncCore
open SyncCore.History (topId)

theorem histKey_inj {a b : PeerId} (h : histKey a = histKey b) : a = b := by
  rcases a with ⟨⟨i⟩⟩ | ⟨⟨i⟩⟩ | ⟨⟨i⟩⟩ <;> rcases b with ⟨⟨j⟩⟩ | ⟨⟨j⟩⟩ | ⟨⟨j⟩⟩ <;> simp only [histKey] at h <;>
    first | omega | (have : i = j := by omega
                     subst this; rfl)

theorem oneChats_cases {r : RStore} {server : Server} {c : OneChat} (hc : c ∈ oneChats r server) :
    (r.state.isSome = true ∧ ∃ p ∈ server.shape.accountChats, c = accountChat r server p) ∨
      ∃ ch ∈ server.shape.channels, (r.channelStates.lookup ch).isSome = true ∧ c = channelChat r server ch := by
  unfold oneChats at hc
  rcases List.mem_append.mp hc with hc | hc
  · split at hc
    · rename_i hs
      obtain ⟨p, hp, rfl⟩ := List.mem_map.mp hc
      exact .inl ⟨hs, p, hp, rfl⟩
    · cases hc
  · obtain ⟨ch, hch, he⟩ := List.mem_filterMap.mp hc
    cases hl : r.channelStates.lookup ch with
    | none => rw [hl] at he; cases he
    | some st => rw [hl] at he; cases he; exact .inr ⟨ch, hch, by rw [hl]; rfl, rfl⟩

theorem oneChat_key {r : RStore} {server : Server} {c : OneChat} (hc : c ∈ oneChats r server) :
    c.chat.peer = histKey c.peer := by
  rcases oneChats_cases hc with ⟨_, p, _, rfl⟩ | ⟨ch, _, _, rfl⟩ <;> rfl

/-- A projected chat carries its own next id (phase C4d). -/
theorem oneChats_next {r : RStore} {server : Server} {c : OneChat} (hc : c ∈ oneChats r server) :
    c.chat.next = some c.next := by
  rcases oneChats_cases hc with ⟨_, p, _, rfl⟩ | ⟨ch, _, _, rfl⟩ <;> rfl

theorem le_foldl_maxNext {L : List OneChat} {c : OneChat} (hc : c ∈ L) (b : Nat) :
    c.next ≤ L.foldl (fun n c => max n c.next) b := by
  induction L generalizing b with
  | nil => cases hc
  | cons x xs ih =>
    simp only [List.foldl_cons]
    rcases List.mem_cons.mp hc with rfl | h
    · have : ∀ (l : List OneChat) (b : Nat), b ≤ l.foldl (fun n c => max n c.next) b := by
        intro l; induction l with
        | nil => intro b; exact Nat.le_refl _
        | cons y ys ih' => intro b; simp only [List.foldl_cons]; exact Nat.le_trans (Nat.le_max_left _ _) (ih' _)
      exact Nat.le_trans (Nat.le_max_right _ _) (this _ _)
    · exact ih h _

/-- Two chats of the projection under one key are one. -/
theorem oneChats_uniq {r : RStore} {server : Server} {c d : OneChat} (hc : c ∈ oneChats r server)
    (hd : d ∈ oneChats r server) (he : c.chat.peer = d.chat.peer) : c = d := by
  rw [oneChat_key hc, oneChat_key hd] at he
  have he0 := he
  have he := histKey_inj he
  rcases oneChats_cases hc with ⟨_, p, hp, rfl⟩ | ⟨ch, _, _, rfl⟩ <;>
    rcases oneChats_cases hd with ⟨_, q, hq, rfl⟩ | ⟨ch', _, _, rfl⟩
  · simp only [accountChat] at he
    rw [toPeerId_inj (shape_chat_not_self hp) (shape_chat_not_self hq) he]
  · exact absurd he0 (accountKey_ne hp ch')
  · exact absurd he0.symm (accountKey_ne hq ch)
  · simp only [channelChat, PeerId.channel.injEq, ChannelId.mk.injEq] at he
    subst he; rfl

theorem find_chat {L : List OneChat} (hu : ∀ c ∈ L, ∀ d ∈ L, c.chat.peer = d.chat.peer → c = d) {c : OneChat}
    (hc : c ∈ L) : L.find? (·.chat.peer == c.chat.peer) = some c := by
  cases hf : L.find? (·.chat.peer == c.chat.peer) with
  | none => have := List.find?_eq_none.mp hf c hc; simp at this
  | some x =>
    have hx := List.find?_some hf
    have hm := List.mem_of_find?_eq_some hf
    rw [hu x hm c hc (by simpa using hx)]

theorem find_chat_none {L : List OneChat} {k : Nat} (hk : ∀ c ∈ L, c.chat.peer ≠ k) :
    L.find? (·.chat.peer == k) = none :=
  List.find?_eq_none.mpr fun c hc => by simpa using hk c hc

/-! ### What the projected world reads of a chat -/

theorem find?_map' {α β : Type} (f : α → β) (p : β → Bool) (l : List α) :
    (l.map f).find? p = (l.find? (fun x => p (f x))).map f := by
  induction l with
  | nil => rfl
  | cons x xs ih => simp only [List.map_cons, List.find?_cons]; split <;> simp_all

section
variable {r : RStore} {server : Server} {o : OneHistory} {c : OneChat}

theorem project_store (hc : c ∈ oneChats r server) :
    ((o.at r).project (oneChats r server)).store c.chat.peer = c.history := by
  simp only [HistoryWorld.store, OneHistory.project, find?_map']
  rw [find_chat (fun _ ha _ hb => oneChats_uniq ha hb) hc]; rfl

theorem project_store_none {k : Nat} (hk : ∀ c ∈ oneChats r server, c.chat.peer ≠ k) :
    ((o.at r).project (oneChats r server)).store k = {} := by
  simp only [HistoryWorld.store, OneHistory.project, find?_map']
  rw [find_chat_none hk]; rfl

theorem project_chat? (hc : c ∈ oneChats r server) :
    ((o.at r).project (oneChats r server)).chat? c.chat.peer = some c.chat := by
  simp only [HistoryWorld.chat?, OneHistory.project, find?_map']
  rw [find_chat (fun _ ha _ hb => oneChats_uniq ha hb) hc]; rfl

theorem project_chat?_none {k : Nat} (hk : ∀ c ∈ oneChats r server, c.chat.peer ≠ k) :
    ((o.at r).project (oneChats r server)).chat? k = none := by
  simp only [HistoryWorld.chat?, OneHistory.project, find?_map']
  rw [find_chat_none hk]; rfl

theorem project_serverIds (hc : c ∈ oneChats r server) :
    ((o.at r).project (oneChats r server)).serverIds c.chat.peer = c.chat.server := by
  simp only [HistoryWorld.serverIds, project_chat? hc]; rfl

/-- An answer of a projected chat records the chat's own next id when its server ids and its floor are below it. -/
theorem project_nextFor (hc : c ∈ oneChats r server) {f : Nat} (hf : f ≤ c.next)
    (hs : ∀ i ∈ c.chat.server, i < c.next) : ((o.at r).project (oneChats r server)).nextFor c.chat.peer f = c.next := by
  have hN : c.next ≤ ((o.at r).project (oneChats r server)).nextId := le_foldl_maxNext hc 1
  have hpos : 0 < c.next := by
    rcases oneChats_cases hc with ⟨_, p, _, rfl⟩ | ⟨ch, _, _, rfl⟩ <;>
      simp only [accountChat, channelChat, nextIdOf] <;> omega
  have hS : (c.chat.server.foldr max 0) + 1 ≤ c.next := by
    have : ∀ l : List Nat, (∀ i ∈ l, i < c.next) → l.foldr max 0 + 1 ≤ c.next := by
      intro l; induction l with
      | nil => intro _; simp only [List.foldr_nil]; omega
      | cons y ys ih =>
        intro hl
        have h1 := hl y (List.mem_cons_self ..)
        have h2 := ih fun i hi => hl i (List.mem_cons_of_mem _ hi)
        simp only [List.foldr_cons]; omega
    exact this _ hs
  unfold HistoryWorld.nextFor
  rw [project_chat? hc, project_serverIds hc]
  simp only [Option.bind_some, oneChats_next hc, Option.getD_some]
  omega

theorem project_reconciles (hc : c ∈ oneChats r server) :
    ((o.at r).project (oneChats r server)).reconciles c.chat.peer = c.chat.reconciles := by
  simp only [HistoryWorld.reconciles, project_chat? hc]; rfl

theorem project_serverIn (hc : c ∈ oneChats r server) :
    ((o.at r).project (oneChats r server)).serverIn c.chat.peer Space.main = c.chat.server := by
  unfold HistoryWorld.serverIn
  rw [project_serverIds hc]
  exact List.filter_eq_self.mpr fun i _ => by simpa using spacesOf_main _ i

theorem adoptHistory_spaces (r : RStore) (c : OneChat) (s : HStore) : (r.adoptHistory c s).spaces = r.spaces := by
  unfold RStore.adoptHistory; split
  · rfl
  · dsimp only; split <;> rfl

theorem adoptHistories_spaces (r : RStore) (L : List OneChat) (W : HistoryWorld) :
    (r.adoptHistories L W).spaces = r.spaces :=
  foldl_spaces _ (fun b c => adoptHistory_spaces b c _) _ _

/-- The projection's spaces are the finer store's map (phase C4k). -/
theorem project_spacesOf (L : List OneChat) : ((o.at r).project L).spacesOf = r.spacesOf := rfl

theorem project_serverIn_any (hc : c ∈ oneChats r server) (sp : Space) :
    ((o.at r).project (oneChats r server)).serverIn c.chat.peer sp =
      c.chat.server.filter fun i => (r.spacesOf i).contains sp := by
  unfold HistoryWorld.serverIn
  rw [project_serverIds hc]; rfl

theorem project_deleted (hc : c ∈ oneChats r server) (i : Nat) :
    ((o.at r).project (oneChats r server)).deleted.contains (c.chat.peer, i) = true ↔
      (c.chat.peer, i) ∈ o.heard ∧ i ∉ c.history.stored ∧ i ∉ c.chat.server := by
  simp only [OneHistory.project]
  simp only [List.contains_iff_mem, List.mem_filter, List.all_eq_true, Bool.or_eq_true, bne_iff_ne, ne_eq,
    Bool.not_eq_true', Bool.or_eq_false_iff, List.contains_eq_mem, decide_eq_false_iff_not, decide_eq_true_eq,
    Bool.and_eq_true, List.any_eq_true, beq_iff_eq]
  constructor
  · rintro ⟨hh, -, ha⟩
    rcases ha c hc with h1 | ⟨h1, h2⟩
    · exact absurd rfl h1
    · exact ⟨hh, h1, h2⟩
  · rintro ⟨hh, h1, h2⟩
    refine ⟨hh, ⟨c, hc, rfl⟩, fun d hd => ?_⟩
    by_cases he : d.chat.peer = c.chat.peer
    · rw [oneChats_uniq hd hc he]; exact .inr ⟨h1, h2⟩
    · exact .inl he

end

/-! ### What a move's write leaves of the finer store -/

/-- A chat's history in the finer store, an account chat's or a channel's. -/
def histOf (r : RStore) : PeerId → HStore
  | .channel i => (r.channel i.id).history
  | p => (r.chat p).history

@[simp] theorem channel_withGone (x : RStore) (g : List (PeerId × Nat)) (q : Nat) :
    ({ x with gone := g } : RStore).channel q = x.channel q := rfl
@[simp] theorem chat_withGone (x : RStore) (g : List (PeerId × Nat)) (q : PeerId) :
    ({ x with gone := g } : RStore).chat q = x.chat q := rfl

theorem histOf_adopt (r : RStore) (c : OneChat) (s : HStore) (hpre : histOf r c.peer = c.history ∨ histOf r c.peer = s)
    (q : PeerId) :
    histOf (r.adoptHistory c s) q = if q = c.peer then s else histOf r q := by
  unfold RStore.adoptHistory
  split
  · rename_i he
    have he := eq_of_beq he
    split
    · rename_i hq; subst hq; rcases hpre with h | h <;> rw [h]; exact he.symm
    · rfl
  · dsimp only
    split
    · rename_i i hp
      cases q with
      | channel j =>
        simp only [histOf, channel_withGone, channel_setChannel, hp]
        by_cases hj : j.id = i.id
        · have : j = i := by cases i; cases j; simp_all
          subst this; simp
        · have : PeerId.channel j ≠ PeerId.channel i := fun h => hj (by cases h; rfl)
          simp [hj, this]
      | user u => simp only [histOf, hp, reduceCtorEq, if_false]; rfl
      | chat u => simp only [histOf, hp, reduceCtorEq, if_false]; rfl
    · rename_i p hnc
      cases q with
      | channel j =>
        have : PeerId.channel j ≠ c.peer := fun h => hnc j h.symm
        rw [if_neg this]; rfl
      | user u =>
        cases hcp : c.peer with
        | channel i => exact absurd hcp (hnc i)
        | _ => simp only [histOf, chat_withGone, chat_setChat, hcp]; split <;> rfl
      | chat u =>
        cases hcp : c.peer with
        | channel i => exact absurd hcp (hnc i)
        | _ => simp only [histOf, chat_withGone, chat_setChat, hcp]; split <;> rfl

theorem histOf_adoptAll (W : HistoryWorld) : ∀ (L : List OneChat) (r : RStore),
    (∀ c ∈ L, ∀ d ∈ L, c.peer = d.peer → c = d) →
    (∀ c ∈ L, histOf r c.peer = c.history ∨ histOf r c.peer = W.store c.chat.peer) → ∀ q,
    histOf (L.foldl (fun r c => r.adoptHistory c (W.store c.chat.peer)) r) q =
      match L.find? (·.peer == q) with
      | some c => W.store c.chat.peer
      | none => histOf r q
  | [], r, _, _, q => rfl
  | c :: rest, r, hu, hpre, q => by
    simp only [List.foldl_cons, List.find?_cons]
    have hc := hpre c (List.mem_cons_self ..)
    have hpre' : ∀ d ∈ rest, histOf (r.adoptHistory c (W.store c.chat.peer)) d.peer = d.history ∨
        histOf (r.adoptHistory c (W.store c.chat.peer)) d.peer = W.store d.chat.peer := by
      intro d hd
      rw [histOf_adopt r c _ hc]
      by_cases he : d.peer = c.peer
      · rw [if_pos he, hu d (List.mem_cons_of_mem _ hd) c (List.mem_cons_self ..) he]; exact .inr rfl
      · rw [if_neg he]; exact hpre d (List.mem_cons_of_mem _ hd)
    rw [histOf_adoptAll W rest _ (fun a ha b hb => hu a (List.mem_cons_of_mem _ ha) b (List.mem_cons_of_mem _ hb))
      hpre' q]
    by_cases hq : c.peer = q
    · subst hq
      simp only [beq_self_eq_true]
      cases hf : List.find? (fun x => x.peer == c.peer) rest with
      | some d =>
        have := List.find?_some hf
        rw [hu d (List.mem_cons_of_mem _ (List.mem_of_find?_eq_some hf)) c (List.mem_cons_self ..) (by simpa using this)]
      | none => simp only; rw [histOf_adopt r c _ hc, if_pos rfl]
    · have : (c.peer == q) = false := by simpa using hq
      simp only [this]
      cases hf : List.find? (fun x => x.peer == q) rest with
      | some d => rfl
      | none => simp only; rw [histOf_adopt r c _ hc, if_neg (Ne.symm hq)]

end Proofs

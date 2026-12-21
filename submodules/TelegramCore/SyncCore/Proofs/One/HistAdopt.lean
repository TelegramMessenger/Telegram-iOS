import Proofs.One.HistInv

/-!
What a history move's write-back (`adoptHistories`) leaves of each account chat and channel of the finer store
(phase C4b.3b-2): a chat the projection has takes its store in the world after the move; every other keeps its history.
-/

namespace Proofs

open Model SyncCore SyncCore.History

theorem adoptHistory_chat_channel (r : RStore) (c : OneChat) (s : HStore) (i : ChannelId) :
    ((r.adoptHistory c s).chat (.channel i)).history = (r.chat (.channel i)).history := by
  unfold RStore.adoptHistory
  split
  · rfl
  · dsimp only
    split
    · rfl
    · rename_i p hnc
      simp only [chat_withGone, chat_setChat]
      rw [if_neg fun h => hnc i h.symm]

theorem adoptHistories_chat_channel (W : HistoryWorld) : ∀ (L : List OneChat) (r : RStore) (i : ChannelId),
    ((L.foldl (fun r c => r.adoptHistory c (W.store c.chat.peer)) r).chat (.channel i)).history =
      (r.chat (.channel i)).history
  | [], _, _ => rfl
  | c :: L, r, i => by
    simp only [List.foldl_cons]
    rw [adoptHistories_chat_channel W L, adoptHistory_chat_channel]

variable {r : RStore} {server : Server}

/-- The projection's chats keep, each, the history the finer store has for it. -/
theorem oneChats_pre (c : OneChat) (hc : c ∈ oneChats r server) : histOf r c.peer = c.history := by
  rcases oneChats_cases hc with ⟨_, p, hp, rfl⟩ | ⟨ch, _, _, rfl⟩
  · have := shape_chat_not_self hp
    unfold accountChat
    cases p with
    | user i => rfl
    | chat i => rfl
    | channel i => unfold Shape.accountChats at hp; simp at hp
    | selfUser => exact absurd rfl this
  · rfl

/-- The finer store after a move, `W` the world after it. -/
theorem adopt_histOf (W : HistoryWorld) (q : PeerId) :
    histOf (r.adoptHistories (oneChats r server) W) q =
      match (oneChats r server).find? (·.peer == q) with
      | some c => W.store c.chat.peer
      | none => histOf r q := by
  unfold RStore.adoptHistories
  refine histOf_adoptAll W _ r ?_ (fun c hc => .inl (oneChats_pre c hc)) q
  intro c hc d hd he
  exact oneChats_uniq hc hd (by rw [oneChat_key hc, oneChat_key hd, he])

theorem find_peer {c : OneChat} (hc : c ∈ oneChats r server) :
    (oneChats r server).find? (·.peer == c.peer) = some c := by
  cases hf : (oneChats r server).find? (·.peer == c.peer) with
  | none => have := List.find?_eq_none.mp hf c hc; simp at this
  | some x =>
    have hx := List.find?_some hf
    have hm := List.mem_of_find?_eq_some hf
    have he : x.peer = c.peer := by simpa using hx
    rw [oneChats_uniq hm hc (by rw [oneChat_key hm, oneChat_key hc, he])]

theorem find_peer_none {q : PeerId} (hq : ∀ c ∈ oneChats r server, c.peer ≠ q) :
    (oneChats r server).find? (·.peer == q) = none :=
  List.find?_eq_none.mpr fun c hc => by simpa using hq c hc

/-- An account chat's history after a move. -/
theorem adopt_chat (W : HistoryWorld) (q : PeerId) (hq : ∀ i, q ≠ .channel i) :
    ((r.adoptHistories (oneChats r server) W).chat q).history =
      match (oneChats r server).find? (·.peer == q) with
      | some c => W.store c.chat.peer
      | none => (r.chat q).history := by
  cases q with
  | channel i => exact absurd rfl (hq i)
  | user u => exact adopt_histOf W (.user u)
  | chat u => exact adopt_histOf W (.chat u)

theorem adopt_chat_channel (W : HistoryWorld) (i : ChannelId) :
    ((r.adoptHistories (oneChats r server) W).chat (.channel i)).history = (r.chat (.channel i)).history := by
  unfold RStore.adoptHistories; rw [adoptHistories_chat_channel]

/-- A channel's history after a move. -/
theorem adopt_channel (W : HistoryWorld) (ch : Nat) :
    ((r.adoptHistories (oneChats r server) W).channel ch).history =
      match (oneChats r server).find? (·.peer == .channel ⟨ch⟩) with
      | some c => W.store c.chat.peer
      | none => (r.channel ch).history :=
  adopt_histOf W (.channel ⟨ch⟩)

end Proofs

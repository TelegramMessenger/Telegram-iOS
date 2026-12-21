import Proofs.One.HistAdopt
import Proofs.One.HistTokens

/-!
A move of history's machine in the one world (phase C4b.3b-2), its shape: a left channel's refusal, or a move of the
projected world whose write is adopted back; only a commit writes a history, and a move that writes none leaves the
finer store as it was.
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-! ### The shape of a move -/

theorem oneNext_cases {o o' : OneHistory} {r r' : RStore} {server : Server} {left : List Nat} {d : HChoice}
    (hn : o.next r server left d = some (o', r')) :
    d.ofMachine = true ∧ o.joinClear r server d = true ∧ ((o.refused left d = some o' ∧ r' = r) ∨
      ∃ W, ((o.at r).project (oneChats r server)).next d = some W ∧
        o' = { o with world := machineOnly W } ∧ r' = { r.adoptHistories (oneChats r server) W with spaces := W.spaces }) := by
  unfold OneHistory.next at hn
  split at hn
  · rename_i hm
    simp only [Bool.and_eq_true] at hm
    refine ⟨hm.1, hm.2, ?_⟩
    dsimp only at hn
    split at hn
    · rename_i x hx
      cases hn; exact .inl ⟨hx, rfl⟩
    · obtain ⟨W, hW, he⟩ := Option.map_eq_some_iff.mp hn
      cases he
      exact .inr ⟨W, hW, rfl, rfl⟩
  · cases hn

/-- A move that writes no history leaves the finer store. -/
theorem adoptHistories_self (W : HistoryWorld) : ∀ (L : List OneChat) (r : RStore),
    (∀ c ∈ L, W.store c.chat.peer = c.history) → r.adoptHistories L W = r
  | [], _, _ => rfl
  | c :: L, r, h => by
    unfold RStore.adoptHistories
    simp only [List.foldl_cons]
    have h1 : r.adoptHistory c (W.store c.chat.peer) = r := by
      unfold RStore.adoptHistory; rw [h c (List.mem_cons_self ..)]; simp
    rw [h1]
    exact adoptHistories_self W L r fun c' hc' => h c' (List.mem_cons_of_mem _ hc')

/-- What the projection's chats are, but their histories, reads only the state and the channels' states. -/
theorem oneChats_skel {r r' : RStore} {server : Server} (hs : r'.state = r.state)
    (hc : r'.channelStates = r.channelStates) :
    (oneChats r' server).map (fun c => (c.peer, c.chat, c.next)) =
      (oneChats r server).map (fun c => (c.peer, c.chat, c.next)) := by
  unfold oneChats
  rw [hs, hc]
  simp only [List.map_append]
  congr 1
  · split <;> simp [accountChat]
  · simp only [List.map_filterMap]
    congr 1
    funext ch
    cases (r.channelStates.lookup ch) <;> rfl

theorem oneChats_corr {r r' : RStore} {server : Server} (hs : r'.state = r.state)
    (hc : r'.channelStates = r.channelStates) {c' : OneChat} (h : c' ∈ oneChats r' server) :
    ∃ c ∈ oneChats r server, c.peer = c'.peer ∧ c.chat = c'.chat ∧ c.next = c'.next := by
  have hm : (c'.peer, c'.chat, c'.next) ∈ (oneChats r server).map (fun c => (c.peer, c.chat, c.next)) := by
    rw [← oneChats_skel hs hc]; exact List.mem_map.mpr ⟨c', h, rfl⟩
  obtain ⟨c, hc, he⟩ := List.mem_map.mp hm
  simp only [Prod.mk.injEq] at he
  exact ⟨c, hc, he.1, he.2.1, he.2.2⟩

theorem keyOf_congr {r r' : RStore} {server : Server} (hs : r'.state = r.state)
    (hc : r'.channelStates = r.channelStates) {k : Nat} (h : KeyOf r server k) : KeyOf r' server k := by
  obtain ⟨c, hcm, rfl⟩ := h
  obtain ⟨c', hc', _, he, _⟩ := oneChats_corr hs.symm hc.symm hcm
  exact ⟨c', hc', by rw [← he]⟩

theorem eGood_congr {r r' : RStore} {server : Server} (hs : r'.state = r.state)
    (hc : r'.channelStates = r.channelStates) {e : Entry} (h : EGood r server e) : EGood r' server e :=
  ⟨keyOf_congr hs hc h.1, h.2⟩

/-! ### The machine's invariant across an inbox of the same kinds -/

theorem filterMap_of_map_eq {α β : Type} {f : α → Option β} {l l' : List α} (h : l'.map f = l.map f) :
    l'.filterMap f = l.filterMap f := by
  have e1 : l'.filterMap f = (l'.map f).filterMap id := by rw [List.filterMap_map]; rfl
  have e2 : l.filterMap f = (l.map f).filterMap id := by rw [List.filterMap_map]; rfl
  rw [e1, e2, h]

theorem _root_.Model.HMInv.inbox {w w' : HistoryWorld} (m : HMInv w) (hco : w'.core = w.core) (he : w'.effects = w.effects)
    (hr : w'.requests = w.requests) (hc : w'.confirms = w.confirms) (hi : w'.inbox.map inItem = w.inbox.map inItem)
    (ht : w'.timers = w.timers) (ha : w'.answered = w.answered) : HMInv w' := by
  have hit : items w' = items w := by
    unfold items; rw [he, hr, hc, ht, filterMap_of_map_eq hi]
  have hlen : w'.inbox.length = w.inbox.length := by
    have := congrArg List.length hi; simpa using this
  refine { off := fun h => ?_, on := fun s h => ?_ }
  · rw [hco] at h
    obtain ⟨h1, h2, h3, h4, h5, h6⟩ := m.off h
    refine ⟨he.trans h1, hr.trans h2, hc.trans h3, ?_, ht.trans h5, ha.trans h6⟩
    rw [h4] at hlen; exact List.length_eq_zero_iff.mp hlen
  · rw [hco] at h
    have k := m.on s h
    refine { facts := k.facts, fresh := ?_, fresh_x := ?_, fresh_a := ?_, kinds := ?_, ev_run := ?_,
             ev_paused := ?_, ev_wait := ?_, cancel_ok := ?_ }
    · rw [hit]; exact k.fresh
    · rw [he]; exact k.fresh_x
    · rw [ha]; exact k.fresh_a
    · intro x hx
      have : inItem x ∈ w.inbox.map inItem := by rw [← hi]; exact List.mem_map.mpr ⟨x, hx, rfl⟩
      obtain ⟨y, hy, hxy⟩ := List.mem_map.mp this
      rw [← hxy]; exact k.kinds y hy
    · rw [hit]; exact k.ev_run
    · rw [hit]; exact k.ev_paused
    · rw [hit]; exact k.ev_wait
    · rw [he]; exact k.cancel_ok

/-- A left channel's refusal: as a failed request or confirmation, its error the channel's. -/
theorem refused_cases {o o' : OneHistory} {left : List Nat} {d : HChoice} (h : o.refused left d = some o') :
    o'.heard = o.heard ∧
    ((∃ i q, d = .answer i ∧ o.world.requests[i]? = some q ∧
      o'.world = { o.world with requests := o.world.requests.eraseIdx i,
                                inbox := o.world.inbox ++ [.answered q.1 (.failed leftError)] }) ∨
     (∃ i q, d = .confirmAnswer i ∧ o.world.confirms[i]? = some q ∧
      o'.world = { o.world with confirms := o.world.confirms.eraseIdx i,
                                inbox := o.world.inbox ++ [.confirmFailed q.1 leftError] })) := by
  unfold OneHistory.refused at h
  split at h
  · rename_i i
    split at h
    · rename_i q hq
      dsimp only at h
      split at h
      · cases h; exact ⟨rfl, .inl ⟨i, q, rfl, hq, rfl⟩⟩
      · cases h
    · cases h
  · rename_i i
    split at h
    · rename_i q hq
      dsimp only at h
      split at h
      · cases h; exact ⟨rfl, .inr ⟨i, q, rfl, hq, rfl⟩⟩
      · cases h
    · cases h
  · cases h

theorem hmInv_refused {o o' : OneHistory} {left : List Nat} {d : HChoice} (m : HMInv o.world)
    (h : o.refused left d = some o') : HMInv o'.world := by
  rcases (refused_cases h).2 with ⟨i, q, rfl, hq, he⟩ | ⟨i, q, rfl, hq, he⟩
  · obtain ⟨w1, hw1⟩ : ∃ w1, o.world.next (.fail i) = some w1 := by simp [HistoryWorld.next, hq]
    have hw1' := hw1
    simp only [HistoryWorld.next, hq, Option.map_some, Option.some.injEq] at hw1'
    refine (m.next hw1).inbox ?_ ?_ ?_ ?_ ?_ ?_ ?_ <;> rw [he, ← hw1'] <;> simp [inItem]
  · obtain ⟨w1, hw1⟩ : ∃ w1, o.world.next (.confirmFail i) = some w1 := by simp [HistoryWorld.next, hq]
    have hw1' := hw1
    simp only [HistoryWorld.next, hq, Option.map_some, Option.some.injEq] at hw1'
    refine (m.next hw1).inbox ?_ ?_ ?_ ?_ ?_ ?_ ?_ <;> rw [he, ← hw1'] <;> simp [inItem]

end Proofs

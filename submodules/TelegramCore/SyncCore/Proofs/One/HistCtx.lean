import Proofs.One.HistStep

/-!
What a chat of the projection is checked against (phase C4b.3b-2): its log, the server's ids of it, G's clauses of its
history, what the app heard deleted of it, and its page records, an account chat's or a channel's alike (`ChatCtx`).
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- One chat `c` of the projection: its log, its server ids `cur`, the ids its log made in it `mine`, its history-clear
tops `cl`, the stored pts `P`, whether it confirms. -/
structure ChatCtx (v : World) (o : OneHistory) (r : RStore) (c : OneChat) (log : List LogEntry) (cur mine cl : Nat → Prop)
    (P : Nat) (conf : Bool) : Prop where
  L : ChatLog log cur mine
  g : ChatG log cur mine cl P c.history
  srv : ∀ i, i ∈ c.chat.server ↔ cur i
  sorted : c.chat.server.Pairwise (· < ·)
  next : c.next = nextIdOf log
  rc : c.chat.reconciles = conf
  /-- What a revalidation of a page asked since the last gap settles. -/
  heard : ∀ a ∈ o.world.answered, a.entry.key.peer = c.chat.peer → a.gaps = 1 →
    HeardFactU log cur cl (OneHistory.Heard o c.peer) P c.history fun i => i ∈ a.ids ∨ i ∈ a.found.getD []
  /-- An account chat's: nothing unverified. -/
  acct : conf = true → c.history.unverified = []
  /-- A channel's: an id heard deleted is not the server's. -/
  gone : conf = false → ∀ i, OneHistory.Heard o c.peer i → ¬ cur i
  /-- A channel's: no cleared tops, `marked`. -/
  chan : conf = false → (∀ i, ¬ cl i) ∧ ∀ i ∈ c.history.stored, StillAt log P i → cur i ∨ i ∈ c.history.unverified
  /-- An id of a page asked since the last gap, stored and heard deleted, is the server's or touched above the stored pts:
  no ghost. -/
  ghostIds : ∀ a ∈ o.world.answered, a.entry.key.peer = c.chat.peer → a.gaps = 1 → ∀ i, (i ∈ a.ids ∨ i ∈ a.found.getD []) →
    OneHistory.Heard o c.peer i → i ∈ c.history.stored → cur i ∨ ¬ StillAt log P i
  recOf : ∀ a, a.entry.key.peer = c.chat.peer → RecordOk v o r a →
    RecG log cur mine (fun _ => False) (OneHistory.Heard o c.peer) P (nextIdOf log) conf c.history r.spacesOf a
  build : ∀ o' : OneHistory, o'.heard = o.heard → ∀ a, a.entry.key.peer = c.chat.peer →
    RecG log cur mine (fun _ => False) (OneHistory.Heard o c.peer) P (nextIdOf log) conf c.history r.spacesOf a → RecordOk v o' r a

theorem heard_congr {o o' : OneHistory} (h : o'.heard = o.heard) (p : PeerId) :
    OneHistory.Heard o' p = OneHistory.Heard o p := by
  funext i; unfold OneHistory.Heard; rw [h]

theorem chatCtx_account {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore}
    (g : GInv v r) (H : HeardOk v o r) {p : Model.Peer} (hp : p ∈ v.server.shape.accountChats) :
    ChatCtx v o r (accountChat r v.server p) v.server.accountLog (AcctCur v.server p.toPeerId)
      (AcctMine v.server p.toPeerId) (AcctCleared v.server p.toPeerId) v.store.pts true := by
  have inv := inv_of_reachable hv
  obtain ⟨shape, hnd, hsr⟩ := inv.shape
  have gs := good_of_reachable hsr
  have hsh := reach_shape hsr
  have hp' := hp
  rw [hsh, ← gs.peers] at hp'
  obtain ⟨st, hst, rfl⟩ := List.mem_map.mp hp'
  have hndp : (v.server.chats.map (·.peer)).Nodup := by rw [gs.peers]; exact Shape.accountChats_nodup hnd
  have hf := chat?_of_mem gs.noChannels hndp hst
  have notSelf : ∀ x ∈ v.server.chats, x.peer ≠ .selfUser := fun x hx =>
    shape_chat_not_self (by rw [← gs.peers]; exact List.mem_map_of_mem hx)
  have only : ∀ st' ∈ v.server.chats, st'.peer.toPeerId = st.peer.toPeerId → st' = st := by
    intro st' hst' he
    have h1 := chat?_of_mem gs.noChannels hndp hst'
    rw [toPeerId_inj (notSelf _ hst') (notSelf _ hst) he, hf] at h1
    cases h1; rfl
  have hsrv : ∀ i, i ∈ (accountChat r v.server st.peer).chat.server ↔ AcctCur v.server st.peer.toPeerId i := by
    intro i
    simp only [accountChat, Server.messagesOf, hf, List.mem_map]
    refine ⟨fun ⟨m, hm, hid⟩ => ⟨st, hst, rfl, m, hm, hid⟩, ?_⟩
    rintro ⟨st', hst', he, m, hm, hid⟩
    rw [only st' hst' he] at hm; exact ⟨m, hm, hid⟩
  have hkey : ∀ q ∈ v.server.shape.accountChats, histKey q.toPeerId = histKey st.peer.toPeerId → q = st.peer := by
    intro q hq he
    have hq' := hq; rw [hsh, ← gs.peers] at hq'
    obtain ⟨st', hst', rfl⟩ := List.mem_map.mp hq'
    exact toPeerId_inj (notSelf _ hst') (notSelf _ hst) (histKey_inj he)
  refine { L := chatLog_account hsr f.1 _, g := (g.acct _).1, srv := hsrv, sorted := ?_, next := rfl, rc := rfl,
           heard := fun _ _ _ _ i _ hu => by simp [accountChat, H.acct _ hp] at hu,
           acct := fun _ => H.acct _ hp, gone := fun h => absurd h (by decide),
           ghostIds := fun a ha hk hg i hi hh hs => by
             by_cases hc : AcctCur v.server st.peer.toPeerId i
             · exact .inl hc
             · exact .inr fun hst => H.recs a ha hg _ hp hk i hi hh hs
                 ⟨hc, hst, by simp [accountChat, H.acct _ hp], id⟩,
           chan := fun h => absurd h (by decide), recOf := ?_, build := ?_ }
  · have := sortedChats_of_reachable hsr st hst
    simp only [accountChat, Server.messagesOf, hf]
    exact List.pairwise_map.mpr this
  · intro a ha k
    rcases k with ⟨q, hq, hk, kr⟩ | ⟨ch, hch, hk, _⟩
    · rw [ha] at hk
      have := hkey q hq hk.symm
      subst this; exact kr
    · rw [ha] at hk
      exact absurd hk (accountKey_ne hp ch.id)
  · intro o' ho a ha kr
    refine .inl ⟨st.peer, hp, ha, ?_⟩
    unfold AcctRec; rw [heard_congr ho]; exact kr

theorem chatCtx_channel {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore}
    (g : GInv v r) (H : HeardOk v o r) {cs : ChannelState} (hcs : cs ∈ v.server.channels) :
    ChatCtx v o r (channelChat r v.server cs.id) cs.log (ChanCur cs) (fun _ => True) (fun _ => False) (storedPts r cs.id)
      false := by
  have inv := inv_of_reachable hv
  have S := chanServer_of inv f
  have hcf := channel?_of_mem S.good hcs
  have hlog : v.server.channelLog cs.id = cs.log := by unfold Server.channelLog; rw [hcf]; rfl
  have ok := (g.chan cs hcs).1
  have huniq : ∀ c' ∈ v.server.channels, c'.id = cs.id → c' = cs := fun c' hc' he => by
    have := channel?_of_mem S.good hc'; rw [he, hcf] at this; cases this; rfl
  refine { L := S.log hcs, g := ok.g, srv := ?_, sorted := ?_, next := by simp [channelChat, hlog], rc := rfl,
           heard := fun a ha hk hg i hi _ hsel hh hs => absurd hs ((H.chan cs hcs i hh).2 a ha hg hk hsel hi),
           acct := fun h => absurd h (by decide),
           gone := fun _ i hh hc => by
             obtain ⟨e, he, hd⟩ := (H.chan cs hcs i hh).1
             exact (S.log hcs).deleted e he i hd hc,
           ghostIds := fun a ha hk hg i hi hh hs => .inr ((H.chan cs hcs i hh).2 a ha hg hk hi hs),
           chan := fun _ => ⟨fun _ h => h, ok.marked⟩, recOf := ?_, build := ?_ }
  · intro i
    simp only [channelChat, messagesOf_channel hcf, List.mem_map]; rfl
  · simp only [channelChat, messagesOf_channel hcf]
    exact List.pairwise_map.mpr (S.good.each cs hcs).sorted
  · intro a ha k
    rcases k with ⟨q, hq, hk, _⟩ | ⟨c', hc', hk, kr⟩
    · rw [ha] at hk
      exact absurd hk.symm (accountKey_ne hq cs.id)
    · rw [ha] at hk
      have := huniq c' hc' (channelKey_inj hk).symm
      subst this; exact kr
  · intro o' ho a ha kr
    refine .inr ⟨cs, hcs, ha, ?_⟩
    unfold ChanRec; rw [heard_congr ho]; exact kr

theorem chatCtx {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore} (g : GInv v r)
    (H : HeardOk v o r) {c : OneChat} (hc : c ∈ oneChats r v.server) :
    ∃ log cur mine cl P conf, ChatCtx v o r c log cur mine cl P conf := by
  obtain ⟨shape, hnd, hsr⟩ := (inv_of_reachable hv).shape
  rcases oneChats_cases hc with ⟨_, p, hp, rfl⟩ | ⟨ch, hch, hl, rfl⟩
  · exact ⟨_, _, _, _, _, _, chatCtx_account hv f g H hp⟩
  · rw [reach_shape hsr, ← reach_ids hsr] at hch
    obtain ⟨cs, hcs, rfl⟩ := List.mem_map.mp hch
    exact ⟨_, _, _, _, _, _, chatCtx_channel hv f g H hcs⟩

/-- A record of a chat the projection has, the chat's facts. -/
theorem ChatCtx.lt_next {v : World} {o : OneHistory} {r : RStore} {c : OneChat} {log : List LogEntry}
    {cur mine cl : Nat → Prop} {P : Nat} {conf : Bool} (x : ChatCtx v o r c log cur mine cl P conf) {i : Nat}
    (hi : cur i) : i < c.next := by
  rw [x.next]; exact lt_nextIdOf (x.L.curMade i hi).2

/-- The newest id a chat's history proves in the main history is below its next id. -/
theorem ChatCtx.provenIn_lt {v : World} {o : OneHistory} {r : RStore} {c : OneChat} {log : List LogEntry}
    {cur mine cl : Nat → Prop} {P : Nat} {conf : Bool} (x : ChatCtx v o r c log cur mine cl P conf)
    (m : Nat → List Space) : c.history.provenIn m Space.main < c.next := by
  have h1 := (nextIdOf_spec log).1
  rw [x.next]
  unfold HStore.provenIn HStore.markIn HStore.newestIn
  simp only [Space.main]
  have hst : ∀ i ∈ c.history.stored, i < nextIdOf log := fun i hi => lt_nextIdOf (x.g.known i hi).2
  have hn : (listMax (c.history.stored.filter fun i => (m i).contains (none, 0))).getD 0 < nextIdOf log := by
    cases hm : listMax (c.history.stored.filter fun i => (m i).contains (none, 0)) with
    | none => simp; omega
    | some n => exact hst n (List.mem_filter.mp (listMax_mem hm)).1
  have ha : c.history.anchor < nextIdOf log := by
    unfold HStore.anchor
    cases hs : c.history.synced with
    | none => simp; omega
    | some a =>
      obtain ⟨n, hn, hle⟩ := x.g.capped a hs
      have := lt_nextIdOf hn; simp only [Option.getD_some]; omega
  omega

/-- What any space proves is below the chat's next id, given its fill marks are (phase C4k). -/
theorem ChatCtx.provenInAny_lt {v : World} {o : OneHistory} {r : RStore} {c : OneChat} {log : List LogEntry}
    {cur mine cl : Nat → Prop} {P : Nat} {conf : Bool} (x : ChatCtx v o r c log cur mine cl P conf)
    (m : Nat → List Space) (sp : Space) (hmk : ∀ e ∈ c.history.marks, e.2 < c.next) :
    c.history.provenIn m sp < c.next := by
  have h1 := (nextIdOf_spec log).1
  have hm0 := x.provenIn_lt m
  unfold HStore.provenIn at hm0 ⊢
  have hn : c.history.newestIn m sp < c.next := by
    unfold HStore.newestIn
    cases hm : listMax (c.history.stored.filter fun i => (m i).contains sp) with
    | none => simp; omega
    | some n =>
      have := lt_nextIdOf (x.g.known n (List.mem_filter.mp (listMax_mem hm)).1).2
      rw [x.next]; simpa using this
  have hk : c.history.markIn sp < c.next := by
    unfold HStore.markIn
    split
    · rename_i th
      unfold HStore.markOf
      cases hl : c.history.marks.lookup th with
      | none => simp; omega
      | some n => simpa using hmk (th, n) (mem_of_lookup_nat hl)
    · omega
  omega

end Proofs

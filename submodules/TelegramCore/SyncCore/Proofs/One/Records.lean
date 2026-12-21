import Proofs.One.GKept
import Proofs.One.RecordAccount
import Proofs.One.RecordChannel
import Proofs.World.FirstLaunch

/-!
The page records of history's machine in the one world (phase C4b.3b-2): each answered page is an account chat's or a
channel's (`RecordsOk`), and every M3 move keeps what it says of its chat (`recordsOk_next`), over G's invariant of the
finer store.
-/

namespace Proofs

open Model SyncCore

/-! ### The next id of a log -/

theorem ids_fold {f : Nat → LogEntry → Nat} (hf : ∀ n e, n ≤ f n e ∧ (∀ i, e.creates i = true → i ≤ f n e) ∧
    ∀ b, n ≤ b → (∀ i, e.creates i = true → i ≤ b) → f n e ≤ b) : ∀ (log : List LogEntry) (n : Nat),
    n ≤ log.foldl f n ∧ (∀ i, Made log i → i ≤ log.foldl f n) ∧
      ∀ b, n ≤ b → (∀ i, Made log i → i ≤ b) → log.foldl f n ≤ b
  | [], n => ⟨Nat.le_refl _, fun i ⟨_, he, _⟩ => (by cases he), fun _ hb _ => hb⟩
  | e :: rest, n => by
    obtain ⟨h1, h2, h3⟩ := ids_fold hf rest (f n e)
    obtain ⟨g1, g2, g3⟩ := hf n e
    refine ⟨Nat.le_trans g1 h1, ?_, fun b hb hall => h3 b (g3 b hb fun i hc => hall i ⟨e, List.mem_cons_self .., hc⟩)
      fun i ⟨x, hx, hc⟩ => hall i ⟨x, List.mem_cons_of_mem _ hx, hc⟩⟩
    rintro i ⟨x, hx, hc⟩
    rcases List.mem_cons.mp hx with rfl | hx
    · exact Nat.le_trans (g2 i hc) h1
    · exact h2 i ⟨x, hx, hc⟩

theorem nextIdOf_spec (log : List LogEntry) : 1 ≤ nextIdOf log ∧ (∀ i, Made log i → i < nextIdOf log) ∧
    ∀ b, 1 ≤ b → (∀ i, Made log i → i < b) → nextIdOf log ≤ b := by
  unfold nextIdOf
  obtain ⟨_, h2, h3⟩ := ids_fold (f := fun n e => match e.event with | .newMessage m => max n m.id | _ => n) (by
    intro n e
    cases hev : e.event with
    | newMessage m =>
      simp only [LogEntry.creates, hev, beq_iff_eq]
      exact ⟨by omega, fun i hi => by omega, fun b hb hall => by have := hall m.id rfl; omega⟩
    | edit m => simp [LogEntry.creates, hev]
    | delete c ids => simp [LogEntry.creates, hev]) log 0
  exact ⟨Nat.le_add_left .., fun i hi => Nat.lt_succ_of_le (h2 i hi), fun b hb hall => by
    have := h3 (b - 1) (Nat.zero_le _) fun i hi => by have := hall i hi; omega
    exact Nat.le_trans (Nat.succ_le_succ this) (by omega)⟩

theorem lt_nextIdOf {log : List LogEntry} {i : Nat} (h : Made log i) : i < nextIdOf log := (nextIdOf_spec log).2.1 i h

theorem nextIdOf_le {log : List LogEntry} {b : Nat} (hb : 1 ≤ b) (h : ∀ i, Made log i → i < b) : nextIdOf log ≤ b :=
  (nextIdOf_spec log).2.2 b hb h

section
variable {log log₀ more : List LogEntry} {cur mine cl cur₀ mine₀ cl₀ heard heard' : Nat → Prop} {h t : HStore} {sm : Nat → List Space}
  {P Q R : Nat} {c : Bool} {a : PageRec}

/-- `RecG.extend` at the logs' own next ids. -/
theorem RecG.grow (r : RecG log₀ cur₀ mine₀ cl₀ heard P (nextIdOf log₀) c h sm a) (L₀ : ChatLog log₀ cur₀ mine₀)
    (L : ChatLog log cur mine) (E : EarlierLog log₀ log more mine₀ mine R) (hP : P ≤ R) (hcl : ∀ i, cl₀ i → cl i) :
    RecG log cur mine cl heard P (nextIdOf log) c h sm a := by
  refine r.extend L₀ L E hP hcl (nextIdOf_le (nextIdOf_spec _).1 fun i hi => lt_nextIdOf (E.made hi).made)
    fun i hc hn => nextIdOf_le (L.real i (L.curMade i hc).2).1 fun j hj => ?_
  exact L.lt_of_made (E.made hj) (L.curMade i hc).2 fun hm => hn (E.was L₀ L hc hm)

/-- A write that hears only what it deletes, over what was heard before. -/
theorem Moves.hear {D : List Nat} (M : Moves log cur mine cl (fun _ => False) (· ∈ D) P Q h t)
    (hh : ∀ i, heard i → heard' i) (hD : ∀ i ∈ D, heard' i) : Moves log cur mine cl heard heard' P Q h t :=
  ⟨hh, fun i hm hk hn hs => (M.touched i hm hk hn hs).imp id (hD i), M.ghost, M.stores, M.new, M.synced⟩

theorem RecG.hearMore {n : Nat} (r : RecG log cur mine cl heard P n c h sm a) (hh : ∀ i, heard i → heard' i) :
    RecG log cur mine cl heard' P n c h sm a := r.write (Moves.refl hh)

end

/-! ### The records of the one world -/

/-! ### M3's writes leave the spaces map -/

theorem foldl_spaces {α : Type} (f : RStore → α → RStore) (hf : ∀ b a, (f b a).spaces = b.spaces) :
    ∀ (l : List α) (b : RStore), (l.foldl f b).spaces = b.spaces
  | [], _ => rfl
  | x :: xs, b => (foldl_spaces f hf xs (f b x)).trans (hf b x)

theorem afoldl_spaces {α : Type} (f : RStore → α → RStore) (hf : ∀ b a, (f b a).spaces = b.spaces)
    (l : Array α) (b : RStore) : (l.foldl f b).spaces = b.spaces := by
  rw [← Array.foldl_toList]; exact foldl_spaces f hf _ _

theorem RStore.spacesOf_congr {r r' : RStore} (h : r'.spaces = r.spaces) : r'.spacesOf = r.spacesOf := by
  funext i; simp only [RStore.spacesOf, h]

theorem applyAccountUpdate_spaces (r : RStore) (u : UpdateRecord Unit) : (r.applyAccountUpdate u).spaces = r.spaces := by
  unfold RStore.applyAccountUpdate
  split
  · rfl
  · split <;> rfl
  · exact afoldl_spaces _ (by intro _ _; rfl) _ _
  · rfl
  · rfl

theorem commitAccount_spaces (r : RStore) (p : Account.WritePlan Unit) : (r.commitAccount p).spaces = r.spaces := by
  unfold RStore.commitAccount; dsimp only
  have h : (p.updates.foldl RStore.applyAccountUpdate
      ((p.messages.toList.foldl (fun r m => r.putAccount m.key.id (StoredMessage.ofRecord m))
        ((p.messages.toList.map (·.key.peer)).eraseDups.foldl (fun r' q => r'.setChat q ((r'.chat q).deliverHistory r.spacesOf
          ((p.messages.toList.filter (·.key.peer == q)).map (·.key.id)))) r)))).spaces = r.spaces := by
    refine (afoldl_spaces _ applyAccountUpdate_spaces _ _).trans ?_
    refine (foldl_spaces _ (by intro _ _; rfl) _ _).trans ?_
    exact foldl_spaces _ (by intro _ _; rfl) _ _
  split
  · exact h
  · exact h

theorem keep_spaces (r : RStore) (ch id : Nat) : (r.keep ch id).spaces = r.spaces := by
  unfold RStore.keep; split <;> rfl

theorem keepAbove_spaces (r : RStore) (cs : ChannelStore) (ch : Nat) (top : Option Nat) :
    (r.keepAbove cs ch top).spaces = r.spaces :=
  foldl_spaces _ (fun b _ => keep_spaces b _ _) _ _

theorem applyChannelUpdate_spaces (r : RStore) (ch : Nat) (u : UpdateRecord Unit) :
    (r.applyChannelUpdate ch u).spaces = r.spaces := by
  unfold RStore.applyChannelUpdate
  split
  · rfl
  · rfl
  · exact afoldl_spaces _ (by intro _ _; rfl) _ _
  · rfl
  · rfl

theorem channelContent_spaces (r : RStore) (cs : ChannelStore) (p : Channels.WritePlan Unit) :
    (r.channelContent cs p).spaces = r.spaces := by
  unfold RStore.channelContent; dsimp only
  split
  · exact (foldl_spaces _ (by intro _ _; rfl) _ _).trans (keepAbove_spaces ..)
  · exact foldl_spaces _ (by intro _ _; rfl) _ _

theorem commitChannel_spaces (r : RStore) (cs : ChannelStore) (p : Channels.WritePlan Unit) :
    (r.commitChannel cs p).spaces = r.spaces := by
  have hw : ((p.updates.foldl (fun (r : RStore) u => r.applyChannelUpdate p.channel.id u)
      (r.channelContent cs p)).setChannelState p.channel.id p.state).spaces = r.spaces :=
    (afoldl_spaces _ (fun b u => applyChannelUpdate_spaces b _ u) _ _).trans (channelContent_spaces ..)
  unfold RStore.commitChannel; dsimp only; split
  · exact hw
  · exact hw

theorem putTopDate_spaces (r : RStore) (ch : Nat) (top : Option Nat) (m : Option StoredMessage) :
    (r.putTopDate ch top m).spaces = r.spaces := by
  unfold RStore.putTopDate; split <;> rfl

theorem resetChannelOf_spaces (r : RStore) (cs : ChannelStore) (s : Server) (d : Nat × Nat × ResetTop) :
    (r.resetChannelOf cs s d).spaces = r.spaces := by
  unfold RStore.resetChannelOf RStore.resetHistory
  dsimp only
  repeat' split
  all_goals first
    | rfl
    | (simp only [putTopDate_spaces, keepAbove_spaces]; rfl)
    | (simp only [RStore.setChannelState, putTopDate_spaces, keepAbove_spaces]; rfl)

theorem resetChannels_spaces (s : Server) : ∀ (ds : List (Nat × Nat × ResetTop)) (r : RStore) (cs : ChannelStore),
    (r.resetChannels cs s ds).spaces = r.spaces
  | [], _, _ => rfl
  | d :: ds, r, cs => by
    unfold RStore.resetChannels
    rw [resetChannels_spaces s ds, resetChannelOf_spaces]

theorem resetChat_spaces (r : RStore) (t : ResetTop) (past : Bool) : (r.resetChat t past).spaces = r.spaces := by
  unfold RStore.resetChat; dsimp only; split <;> rfl

theorem afterMain_spaces (r : RStore) (v : World) (c : Choice) (v' : World) : (r.afterMain v c v').spaces = r.spaces := by
  have fold : ∀ (l : List ResetTop) (past : Bool), (l.foldl (fun r t => r.resetChat t past) r).spaces = r.spaces :=
    fun l past => foldl_spaces _ (fun b t => resetChat_spaces b t past) _ _
  unfold RStore.afterMain
  split
  · rfl
  · split
    · dsimp only; split
      · exact commitAccount_spaces ..
      · rfl
    · split
      · exact commitAccount_spaces ..
      · rfl
    · dsimp only; split
      · exact commitChannel_spaces ..
      · rfl
    · split
      · unfold RStore.accountReset; dsimp only
        rw [resetChannels_spaces]; split
        · exact fold ..
        · exact fold ..
      · rfl
    · split
      · unfold RStore.firstLaunch; dsimp only
        rw [resetChannels_spaces]; exact fold ..
      · rfl
    · rfl

/-- What the app's process heard deleted of the chat `p`. -/
def OneHistory.Heard (h : OneHistory) (p : PeerId) (i : Nat) : Prop := (histKey p, i) ∈ h.heard

def AcctRec (v : World) (h : OneHistory) (r : RStore) (p : PeerId) (a : PageRec) : Prop :=
  RecG v.server.accountLog (AcctCur v.server p) (AcctMine v.server p) (fun _ => False) (OneHistory.Heard h p) v.store.pts
    (nextIdOf v.server.accountLog) true (r.chat p).history r.spacesOf a

def ChanRec (h : OneHistory) (r : RStore) (c : ChannelState) (a : PageRec) : Prop :=
  RecG c.log (ChanCur c) (fun _ => True) (fun _ => False) (OneHistory.Heard h (.channel ⟨c.id⟩)) (storedPts r c.id)
    (nextIdOf c.log) false (r.channel c.id).history r.spacesOf a

/-- One record: an account chat's or a channel's. -/
def RecordOk (v : World) (h : OneHistory) (r : RStore) (a : PageRec) : Prop :=
  (∃ p ∈ v.server.shape.accountChats, a.entry.key.peer = histKey p.toPeerId ∧ AcctRec v h r p.toPeerId a) ∨
    ∃ c ∈ v.server.channels, a.entry.key.peer = histKey (.channel ⟨c.id⟩) ∧ ChanRec h r c a

/-- Every record, and none before the first state. -/
structure RecordsOk (v : World) (h : OneHistory) (r : RStore) : Prop where
  each : ∀ a ∈ h.world.answered, RecordOk v h r a
  started : v.store.state = none → h.world.answered = []

theorem accountKey_ne {shape : Shape} {p : Model.Peer} (hp : p ∈ shape.accountChats) (c : Nat) :
    histKey p.toPeerId ≠ histKey (.channel ⟨c⟩) := by
  unfold Shape.accountChats at hp
  rcases List.mem_append.mp hp with hp | hp <;> obtain ⟨i, _, rfl⟩ := List.mem_map.mp hp <;>
    simp only [Peer.toPeerId, histKey] <;> omega

theorem channelKey_inj {c d : Nat} (h : histKey (.channel ⟨c⟩) = histKey (.channel ⟨d⟩)) : c = d := by
  simp only [histKey] at h; omega

theorem shape_next {v v' : World} (h : Reachable v) {c : Choice} (hn : v.next c = some v') :
    v'.server.shape = v.server.shape := by
  obtain ⟨_, _, h1⟩ := (inv_of_reachable h).shape
  obtain ⟨_, _, h2⟩ := (inv_of_reachable (h.step ⟨c, hn⟩)).shape
  rcases next_server hn with ⟨m, rfl⟩ | hm
  · simp only [World.next, Option.some.injEq] at hn; subst hn
    obtain ⟨cw, heq⟩ := mutated_shape v m
    rw [heq]; exact (reach_shape (.mutate m h1)).trans (reach_shape h1).symm
  · exact (reach_shape (hm.2 _ h1)).trans (reach_shape h1).symm

/-- A move that leaves the finer store's histories, states and pts. -/
theorem RecordOk.keep {v v' : World} (h : Reachable v) {c : Choice} (hn : v.next c = some v') (f : Fits v'.server)
    {r r' : RStore} (R : RStore.Refines r v.store) (hc : r'.chats = r.chats) (hch : r'.channels = r.channels)
    (hs : r'.channelStates = r.channelStates) (hp : v'.store.pts = v.store.pts) {o : OneHistory} {a : PageRec}
    (k : RecordOk v o r a) (hsp : r'.spaces = r.spaces) : RecordOk v' o r' a := by
  have inv := inv_of_reachable h
  have inv' := inv_of_reachable (h.step ⟨c, hn⟩)
  rcases k with ⟨p, hp', hk, k⟩ | ⟨d, hd, hk, k⟩
  · refine .inl ⟨p, by rw [shape_next h hn]; exact hp', hk, ?_⟩
    obtain ⟨_, _, hsr⟩ := inv.shape
    obtain ⟨_, _, hsr'⟩ := inv'.shape
    obtain ⟨more, hmore⟩ := extends_next inv hn
    unfold AcctRec at k ⊢
    rw [RStore.spacesOf_congr hsp]
    rw [chat_eq_of_chats hc, hp]
    exact RecG.grow k (chatLog_account hsr (fits_next inv hn f).1 _) (chatLog_account hsr' f.1 _)
      (earlier_account hsr hsr' hmore _) inv.store.ptsLe fun _ hi => hi
  · obtain ⟨d', hd', hid, more, hmore⟩ := (chanGrows_next hn).2 d hd
    have S := chanServer_of inv (fits_next inv hn f)
    have S' := chanServer_of inv' f
    refine .inr ⟨d', hd', by rw [hid]; exact hk, ?_⟩
    unfold ChanRec at k ⊢
    rw [RStore.spacesOf_congr hsp]
    have hle : storedPts r d.id ≤ d.pts := by
      unfold storedPts; rw [R.channelStates]
      rcases (chInv_of_reachable h).store d hd with ⟨h1, _⟩ | ⟨st, h1, h2, _⟩ <;> rw [h1]
      · exact (S.good.each d hd).chain.bounds.1
      · exact h2
    rw [hid, channel_eq_of_channels hch]
    have : storedPts r' d.id = storedPts r d.id := by unfold storedPts; rw [hs]
    rw [this]
    exact RecG.grow k (S.log hd) (S'.log hd') (earlier_channel (S.good.each d hd) (S'.good.each d' hd') hmore) hle fun _ h => h

/-! ### The writes -/

theorem RecordOk.same {v : World} {r₁ r₂ : RStore} {o : OneHistory} {a : PageRec} (k : RecordOk v o r₁ a)
    (hc : r₂.chats = r₁.chats) (hch : r₂.channels = r₁.channels) (hs : r₂.channelStates = r₁.channelStates)
    (hsp : r₂.spaces = r₁.spaces) :
    RecordOk v o r₂ a := by
  rcases k with ⟨p, hp, hk, k⟩ | ⟨d, hd, hk, k⟩
  · exact .inl ⟨p, hp, hk, by unfold AcctRec at k ⊢; rw [chat_eq_of_chats hc, RStore.spacesOf_congr hsp]; exact k⟩
  · refine .inr ⟨d, hd, hk, ?_⟩
    unfold ChanRec storedPts at k ⊢
    rw [channel_eq_of_channels hch, hs, RStore.spacesOf_congr hsp]; exact k

/-- A write of the account's chats that heard what it deletes. -/
theorem RecordOk.acct {v v' : World} {r r' : RStore} {o o' : OneHistory} {a : PageRec} {D : List Nat}
    (k : RecordOk v o r a) (hs : v'.server = v.server) (M : AcctMoves v.server r r' v.store.pts v'.store.pts D)
    (hc : r'.channels = r.channels) (hst : r'.channelStates = r.channelStates) (hh : ∀ x ∈ o.heard, x ∈ o'.heard)
    (hD : ∀ p ∈ v.server.shape.accountChats, ∀ i ∈ D, (histKey p.toPeerId, i) ∈ o'.heard) (hsp : r'.spaces = r.spaces) :
    RecordOk v' o' r' a := by
  rcases k with ⟨p, hp, hk, k⟩ | ⟨d, hd, hk, k⟩
  · refine .inl ⟨p, hs ▸ hp, hk, ?_⟩
    unfold AcctRec at k ⊢
    rw [RStore.spacesOf_congr hsp]
    rw [hs]
    exact k.write (((M p.toPeerId).1 _).hear (fun i hi => hh _ hi) (hD p hp))
  · refine .inr ⟨d, hs ▸ hd, hk, ?_⟩
    unfold ChanRec at k ⊢
    rw [RStore.spacesOf_congr hsp]
    have hp : storedPts r' d.id = storedPts r d.id := by unfold storedPts; rw [hst]
    rw [hp, channel_eq_of_channels hc]
    exact k.hearMore fun i hi => hh _ hi

/-- A gap over the account's chats: their records are of an older epoch, the channels' as they were. -/
theorem RecordOk.acctGap {v v' : World} {r r' : RStore} {o o' : OneHistory} {a : PageRec} (k : RecordOk v o r a)
    (hs : v'.server = v.server) (hc : r'.channels = r.channels) (hst : r'.channelStates = r.channelStates)
    (hh : ∀ x ∈ o.heard, x ∈ o'.heard) (on : Nat → Bool) (hon : ∀ p ∈ v.server.shape.accountChats, on (histKey p.toPeerId) = true)
    (hoff : ∀ c, on (histKey (.channel ⟨c⟩)) = false) (hsp : r'.spaces = r.spaces) :
    RecordOk v' o' r' (if on a.entry.key.peer then { a with gaps := 0 } else a) := by
  rcases k with ⟨p, hp, hk, k⟩ | ⟨d, hd, hk, k⟩
  · rw [hk, hon p hp]
    refine .inl ⟨p, hs ▸ hp, hk, ?_⟩
    unfold AcctRec at k ⊢
    rw [RStore.spacesOf_congr hsp]
    rw [hs]
    exact k.gap fun hf => by cases hf
  · rw [hk, hoff]
    refine .inr ⟨d, hs ▸ hd, hk, ?_⟩
    unfold ChanRec at k ⊢
    rw [RStore.spacesOf_congr hsp]
    have hp : storedPts r' d.id = storedPts r d.id := by unfold storedPts; rw [hst]
    rw [hp, channel_eq_of_channels hc]
    exact k.hearMore fun i hi => hh _ hi

/-- A gap over every chat: the account's resets. -/
theorem RecordOk.gapAll {v v' : World} {r r' : RStore} {o o' : OneHistory} {a : PageRec} (k : RecordOk v o r a)
    (hs : v'.server = v.server) (g' : ChanG v'.server r') (hsp : r'.spaces = r.spaces) : RecordOk v' o' r' { a with gaps := 0 } := by
  rcases k with ⟨p, hp, hk, k⟩ | ⟨d, hd, hk, k⟩
  · refine .inl ⟨p, hs ▸ hp, hk, ?_⟩
    unfold AcctRec at k ⊢
    rw [RStore.spacesOf_congr hsp]
    rw [hs]
    exact k.gap fun hf => by cases hf
  · refine .inr ⟨d, hs ▸ hd, hk, ?_⟩
    unfold ChanRec at k ⊢
    rw [RStore.spacesOf_congr hsp]
    exact RecG.chanGap k (g' d (hs ▸ hd)).1

/-- A channel's commit: its own records meet its write or its gap, every other's are as they were. -/
theorem RecordOk.chan {v v' : World} {r : RStore} {o o' : OneHistory} {a : PageRec} (k : RecordOk v o r a)
    (S : ChanServer v.server) (g : ChanG v.server r) (hs : v'.server = v.server) (hp : v'.store.pts = v.store.pts)
    (cs : ChannelStore) {p : Channels.WritePlan Unit} (hpl : ChPlanOk v.server p)
    (hguard : r.channelStates.lookup p.channel.id = p.guard) (hh : ∀ x ∈ o.heard, x ∈ o'.heard)
    (hD : ∀ i ∈ p.updates.toList.flatMap delIds, (histKey (.channel p.channel), i) ∈ o'.heard) :
    RecordOk v' o' (r.commitChannel cs p)
      (if p.hole.isSome && a.entry.key.peer == histKey (.channel p.channel) then { a with gaps := 0 } else a) := by
  have parts := commitChannel_parts r cs p
  rcases k with ⟨q, hq, hk, k⟩ | ⟨d, hd, hk, k⟩
  · have hne : (a.entry.key.peer == histKey (.channel p.channel)) = false := by
      rw [hk]; exact beq_false_of_ne (accountKey_ne hq p.channel.id)
    rw [hne, Bool.and_false]
    refine .inl ⟨q, hs ▸ hq, hk, ?_⟩
    unfold AcctRec at k ⊢
    rw [RStore.spacesOf_congr (commitChannel_spaces ..)]
    rw [hs, hp, chat_eq_of_chats parts.1]
    exact k.hearMore fun i hi => hh _ hi
  · by_cases hid : d.id = p.channel.id
    · have hkey : (a.entry.key.peer == histKey (.channel p.channel)) = true := by
        rw [hk, hid]; exact beq_self_eq_true _
      have hlk : storedPts (r.commitChannel cs p) d.id = p.state.pts := by
        unfold storedPts; rw [parts.2.2.1, lookup_cons_filter, ite_eq_left hid]; rfl
      rw [hkey, Bool.and_true]
      cases hh0 : p.hole with
      | some top =>
        simp only [Option.isSome_some, ↓reduceIte]
        refine .inr ⟨d, hs ▸ hd, hk, ?_⟩
        unfold ChanRec at k ⊢
        rw [RStore.spacesOf_congr (commitChannel_spaces ..)]
        exact RecG.chanGap k (chanG_commit S g cs hpl hguard d hd).1
      | none =>
        simp only [Option.isSome_none, Bool.false_eq_true, ↓reduceIte]
        refine .inr ⟨d, hs ▸ hd, hk, ?_⟩
        have M := chanMoves_commit S g cs hpl hguard hh0 hd hid
        unfold ChanRec at k ⊢
        rw [RStore.spacesOf_congr (commitChannel_spaces ..)]
        rw [hlk]
        rw [← hid] at M
        refine k.write (M.1.hear (fun i hi => hh _ hi) fun i hi => ?_)
        have := hD i hi
        unfold OneHistory.Heard; rw [hid]; exact this
    · have hne : (a.entry.key.peer == histKey (.channel p.channel)) = false := by
        rw [hk]; exact beq_false_of_ne fun he => hid (channelKey_inj he)
      rw [hne, Bool.and_false]
      refine .inr ⟨d, hs ▸ hd, hk, ?_⟩
      unfold ChanRec at k ⊢
      rw [RStore.spacesOf_congr (commitChannel_spaces ..)]
      have h1 : storedPts (r.commitChannel cs p) d.id = storedPts r d.id := by
        unfold storedPts; rw [parts.2.2.1, lookup_cons_filter, ite_eq_right hid]
      have h2 : (r.commitChannel cs p).channel d.id = r.channel d.id := by
        rw [commitChannel_channel, channelUpdates_other _ hid, channelContent_other r cs p hid]
      rw [h1, h2]
      exact k.hearMore fun i hi => hh _ hi

/-! ### Every M3 move -/

theorem gapped_answered (o : OneHistory) (on : Nat → Bool) :
    (o.gapped on).world.answered = o.world.answered.map fun a => if on a.entry.key.peer then { a with gaps := 0 } else a := rfl

theorem afterMain_nil {o : OneHistory} (h : o.world.answered = []) (v : World) (c : Choice) (v' : World) (r r' : RStore) :
    (o.afterMain v c v' r r').world.answered = [] := by
  unfold OneHistory.afterMain
  cases c <;> simp only [] <;> first
    | exact h
    | rfl
    | (repeat' split) <;> first
      | exact h
      | (simp only [gapped_answered, OneHistory.hearAccount, HistoryWorld.launched, h, List.map_nil])

theorem mem_hearAccount {o : OneHistory} {s : Server} {D : List Nat} {p : Model.Peer} (hp : p ∈ s.shape.accountChats) {i : Nat}
    (hi : i ∈ D) : (histKey p.toPeerId, i) ∈ (o.hearAccount s D).heard :=
  List.mem_append_right _ (List.mem_flatMap.mpr ⟨p, hp, List.mem_map.mpr ⟨i, hi, rfl⟩⟩)

/-- Every M3 move keeps every page record of history's machine. -/
theorem recordsOk_next {v v' : World} (h : Reachable v) {r : RStore} (R : RStore.Refines r v.store) (g : GInv v r)
    {o : OneHistory} (k : RecordsOk v o r) {c : Choice} (hn : v.next c = some v') (f : Fits v'.server) :
    RecordsOk v' (o.afterMain v c v' r (r.afterMain v c v')) (r.afterMain v c v') := by
  have inv := inv_of_reachable h
  have ch := chInv_of_reachable h
  have S := chanServer_of inv (fits_next inv hn f)
  have R' := refines_next inv R hn
  have g' := gInv_next h R g hn f
  refine ⟨?_, fun hst => afterMain_nil (k.started (state_none_of_step inv ⟨c, hn⟩ hst)) ..⟩
  have keep : (r.afterMain v c v').chats = r.chats → (r.afterMain v c v').channels = r.channels →
      (r.afterMain v c v').channelStates = r.channelStates → (r.afterMain v c v').state = r.state →
      ∀ o' : OneHistory, o'.world.answered = o.world.answered → o'.heard = o.heard →
        ∀ a ∈ o'.world.answered, RecordOk v' o' (r.afterMain v c v') a := by
    intro h1 h2 h3 h4 o' ha hh a hm
    have hp : v'.store.pts = v.store.pts := by unfold Store.pts; rw [← R'.state, h4, R.state]
    have := (k.each a (ha ▸ hm)).keep h hn f R h1 h2 h3 hp (afterMain_spaces ..)
    unfold RecordOk AcctRec ChanRec OneHistory.Heard at this ⊢
    rw [hh]; exact this
  have same : (v'.store == v.store) = true → r.afterMain v c v' = r := fun hs => by
    unfold RStore.afterMain; rw [ite_eq_left hs]
  have stay : (v'.store == v.store) = true → ∀ o' : OneHistory, o'.world.answered = o.world.answered → o'.heard = o.heard →
      ∀ a ∈ o'.world.answered, RecordOk v' o' (r.afterMain v c v') a := fun hs =>
    keep (by rw [same hs]) (by rw [same hs]) (by rw [same hs]) (by rw [same hs])
  cases c with
  | perform i =>
    have hn' := hn
    simp only [World.next, Option.map_eq_some_iff] at hn'
    obtain ⟨e, he, hv⟩ := hn'
    by_cases hsame : (v'.store == v.store) = true
    · refine stay hsame _ ?_ ?_ <;> (unfold OneHistory.afterMain; simp only [he]; split <;> simp [hsame])
    subst hv
    have hne := store_of_beq hsame
    cases e with
    | commit t p =>
      have ho : o.afterMain v (.perform i) (World.performEffect { v with effects := v.effects.eraseIdx i } (.commit t p)) r
          (r.afterMain v (.perform i) (World.performEffect { v with effects := v.effects.eraseIdx i } (.commit t p))) =
          o.hearAccount v.server (deletedIds p.updates) := by
        unfold OneHistory.afterMain; simp only [he]; rw [ite_eq_right hsame]
      have hr : ∀ a, RecordOk (World.performEffect { v with effects := v.effects.eraseIdx i } (.commit t p)) (o.hearAccount v.server (deletedIds p.updates)) (r.commitAccount p) a →
          RecordOk (World.performEffect { v with effects := v.effects.eraseIdx i } (.commit t p)) (o.hearAccount v.server (deletedIds p.updates))
            (r.afterMain v (.perform i) (World.performEffect { v with effects := v.effects.eraseIdx i } (.commit t p))) a := by
        intro a ha
        unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he]
        exact ha.same rfl rfl rfl rfl
      rw [ho]
      by_cases hg : p.guard.holds v.store.state = true
      · obtain ⟨o₁, cw, hp⟩ := performEffect_commit { v with effects := v.effects.eraseIdx i } t p
        have hc : (v.store.commit p).store = v.store.apply p := by unfold Store.commit; rw [ite_eq_left hg]
        obtain ⟨_, _, hsr⟩ := inv.shape
        have co := chatsOnly_commitAccount r p
        have hpts : (World.performEffect { v with effects := v.effects.eraseIdx i } (.commit t p)).store.pts =
            (v.store.apply p).pts := by rw [hp]; show (v.store.commit p).store.pts = _; rw [hc]
        have M := acctMoves_commit hsr (fits_next inv hn f).1 (proc_commit_planOk inv.app he) hg g.acct
        rw [← hpts] at M
        intro a ha
        exact hr a <| (k.each a ha).acct (by rw [hp]; rfl) M co.1 co.2.2.1 (fun x hx => List.mem_append_left _ hx)
          (fun q hq j hj => mem_hearAccount hq hj) (commitAccount_spaces ..)
      · exact absurd (performEffect_commit_rejected { v with effects := v.effects.eraseIdx i } t p hg) hne
    | _ =>
      refine keep (by unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he]) (by unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he])
        (by unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he]) (by unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he]) _
        (by unfold OneHistory.afterMain; simp only [he]) (by unfold OneHistory.afterMain; simp only [he])
  | extPerform i =>
    have hn' := hn
    simp only [World.next, Option.map_eq_some_iff] at hn'
    obtain ⟨e, he, hv⟩ := hn'
    by_cases hsame : (v'.store == v.store) = true
    · refine stay hsame _ ?_ ?_ <;> (unfold OneHistory.afterMain; simp only [he]; split <;> simp [hsame])
    subst hv
    have hne := store_of_beq hsame
    cases e with
    | commit t p =>
      unfold OneHistory.afterMain RStore.afterMain
      simp only [he]
      rw [ite_eq_right hsame, ite_eq_right hsame]
      have co := chatsOnly_commitAccount r p
      intro a' ha'
      rw [gapped_answered] at ha'
      obtain ⟨a, ha, rfl⟩ := List.mem_map.mp ha'
      refine (k.each a ha).acctGap ?_ co.1 co.2.2.1 (fun x hx => hx)
        (fun key => v.server.shape.accountChats.any fun p => histKey p.toPeerId == key) (fun q hq => ?_) (fun c => ?_) (commitAccount_spaces ..)
      · rfl
      · exact List.any_eq_true.mpr ⟨q, hq, beq_self_eq_true _⟩
      · exact List.any_eq_false.mpr fun q hq he => accountKey_ne hq c (beq_iff_eq.mp he)
    | _ => exact absurd rfl hne
  | chPerform i =>
    have hn' := hn
    simp only [World.next, Option.map_eq_some_iff] at hn'
    obtain ⟨e, he, hv⟩ := hn'
    by_cases hsame : (v'.store == v.store) = true
    · refine stay hsame _ ?_ ?_ <;> (unfold OneHistory.afterMain; simp only [he]; split <;> simp [hsame])
    subst hv
    have hne := store_of_beq hsame
    cases e with
    | commit t p =>
      by_cases hg : (v.store.channels.state p.channel.id == p.guard) = true
      · unfold OneHistory.afterMain RStore.afterMain
        simp only [he]
        rw [ite_eq_right hsame, ite_eq_right hsame]
        have hguard : r.channelStates.lookup p.channel.id = p.guard := by rw [R.channelStates]; exact beq_iff_eq.mp hg
        have one : ∀ a ∈ o.world.answered, ∀ o' : OneHistory,
            o'.heard = o.heard ++ (deletedIds p.updates).map (histKey (.channel p.channel), ·) → _ := fun a ha o' ho =>
          (k.each a ha).chan (v' := World.chPerformEffect { v with chan := { v.chan with effects := v.chan.effects.eraseIdx i } } (.commit t p))
            (o' := o') S g.chan rfl rfl v.store.channels (ch.plans t p (List.mem_of_getElem? he)) hguard
            (fun x hx => by rw [ho]; exact List.mem_append_left _ hx)
            fun j hj => by rw [ho]; exact List.mem_append_right _ (List.mem_map.mpr ⟨j, hj, rfl⟩)
        intro a' ha'
        cases hh : p.hole with
        | some top =>
          simp only [hh, Option.isSome_some, ↓reduceIte] at ha' ⊢
          rw [gapped_answered] at ha'
          obtain ⟨a, ha, rfl⟩ := List.mem_map.mp ha'
          have := one a ha (({ o with heard := o.heard ++ (deletedIds p.updates).map (histKey (.channel p.channel), ·) } : OneHistory).gapped
            (· == histKey (.channel p.channel))) rfl
          rw [hh, Option.isSome_some, Bool.true_and] at this
          exact this
        | none =>
          simp only [hh, Option.isSome_none, Bool.false_eq_true, ↓reduceIte] at ha' ⊢
          have := one a' ha' ({ o with heard := o.heard ++ (deletedIds p.updates).map (histKey (.channel p.channel), ·) } : OneHistory) rfl
          rw [hh, Option.isSome_none, Bool.false_and, ite_eq_right Bool.false_ne_true] at this
          exact this
      · exfalso; apply hne
        show ({ v.store with channels := (v.store.channels.commit p).1 } : Store) = v.store
        unfold ChannelStore.commit; rw [ite_eq_right hg]
    | resetsSettled => exact absurd (by show (World.feed _ _).store = _; rw [feed_store]) hne
    | _ => exact absurd rfl hne
  | commitAccountReset i =>
    have hn' := hn
    simp only [World.next, Option.map_eq_some_iff] at hn'
    obtain ⟨x, hx, hv⟩ := hn'
    cases hst : v.store.state.isSome with
    | false =>
      have hs : v'.store = v.store := by simp only [hst, Bool.false_eq_true, ↓reduceIte] at hv; subst hv; rfl
      refine stay (by rw [hs]; exact beq_self_eq_true _) _ ?_ ?_ <;>
        (unfold OneHistory.afterMain; simp only [hst, Bool.and_false, Bool.false_eq_true, ↓reduceIte])
    | true =>
      have hserver : v'.server = v.server := by
        subst hv; simp only [hst, ↓reduceIte]
        exact fold_ite_keeps (fun u : World => u.server = v.server) (fun _ _ h => h) _ _ _ rfl
      intro a' ha'
      unfold OneHistory.afterMain at ha' ⊢
      simp only [hx, hst, Option.isSome_some, Bool.and_self, ↓reduceIte] at ha' ⊢
      rw [gapped_answered] at ha'
      obtain ⟨a, ha, rfl⟩ := List.mem_map.mp ha'
      exact (k.each a ha).gapAll hserver g'.chan (afterMain_spaces ..)
  | commitFirstLaunch i =>
    obtain ⟨x, hx, hyes, hno⟩ := next_commitFirstLaunch_store hn
    cases hst : v.store.state.isNone with
    | false =>
      refine stay (by rw [hno hst]; exact beq_self_eq_true _) _ ?_ ?_ <;>
        (unfold OneHistory.afterMain; simp only [hst, Bool.and_false, Bool.false_eq_true, ↓reduceIte])
    | true =>
      intro a ha
      rw [afterMain_nil (k.started (Option.isNone_iff_eq_none.mp hst))] at ha; cases ha
  | kill => intro a ha; cases ha
  | launch =>
    by_cases hsame : (v'.store == v.store) = true
    · refine stay hsame _ ?_ ?_ <;> (unfold OneHistory.afterMain; simp only []; split <;> rfl)
    · refine keep (by unfold RStore.afterMain; rw [ite_eq_right hsame]) (by unfold RStore.afterMain; rw [ite_eq_right hsame])
        (by unfold RStore.afterMain; rw [ite_eq_right hsame]) (by unfold RStore.afterMain; rw [ite_eq_right hsame]) _
        (by unfold OneHistory.afterMain; simp only []; split <;> rfl) (by unfold OneHistory.afterMain; simp only []; split <;> rfl)
  | _ =>
    by_cases hsame : (v'.store == v.store) = true
    · exact stay hsame _ rfl rfl
    · refine keep ?_ ?_ ?_ ?_ _ rfl rfl <;> (unfold RStore.afterMain; rw [ite_eq_right hsame])

end Proofs

import Proofs.World.ChannelLiveness
import Proofs.Channels.Keeps
import Proofs.Channels.Sorted

/-! The channel measure's invariant `CM` (M3 Task 4): the items' tokens are distinct; the channel core is the main
app's and counts at most the views the world has; a commit on its way is run by its plan's channel and a read goes to
the channel that awaits it; a too-long answer is past the pts it was asked from; a write that is not a reset's never
goes below its guard; the asked and owed channels are the server's. Every move keeps it (`cm_step`). -/

namespace Proofs

open Model SyncCore

def _root_.Model.World.chIds (w : World) : List Nat := w.server.channels.map (·.id)

structure CM (w : World) : Prop where
  tok : (w.chItems.map (·.1)).Nodup
  policy : ∀ cs, w.chan.core = some cs → cs.policy.kind = .mainApp
  watch : ∀ cs, w.chan.core = some cs → ∀ x, (cs.get x).watchers ≤ w.chan.watches.count x.id
  commits : ∀ cs, w.chan.core = some cs → ∀ t p, Channels.Effect.commit t p ∈ w.chan.effects →
    ∃ e ∈ cs.channels, e.1 = p.channel ∧ ∃ after, e.2.running = some (.commit t p.state after) ∧ Channels.AfterOk p after
  reads : ∀ cs, w.chan.core = some cs → ∀ t ch, Channels.Effect.readState t ch ∈ w.chan.effects →
    ∀ e ∈ cs.channels, e.2.awaits t = true → e.1 = ch
  tooLong : ∀ t req pts top tm ms c, Channels.Input.answered t req (.tooLong (some pts) top tm ms c) ∈ w.chan.inbox →
    ∃ ch P l, req = .difference ch P l ∧ P ≤ pts
  plans : ∀ t p, Channels.Effect.commit t p ∈ w.chan.effects → p.origin ≠ .reset →
    (p.guard.map (·.pts)).getD 0 ≤ p.state.pts
  asked : ∀ x ∈ w.chan.asked, x ∈ w.chIds
  owed : ∀ x ∈ w.store.channels.owed, x ∈ w.chIds
  owedNodup : w.store.channels.owed.Nodup
  inboxItems : ∀ x ∈ w.chan.inbox, x.item?.isSome

/-! ### The asked channels are the server's -/

theorem gathered_noTooLong' (cur : Nat → Option Message) (T : List LogEntry) :
    ∀ u ∈ (Gathered.ofEntries cur .editMessage .deleteMessages T).otherUpdates, ∀ id p, u ≠ .channelTooLong id p := by
  unfold Gathered.ofEntries
  suffices ∀ (g : Gathered), (∀ u ∈ g.otherUpdates, ∀ id p, u ≠ .channelTooLong id p) →
      ∀ u ∈ (T.foldl (Gathered.add cur .editMessage .deleteMessages) g).otherUpdates, ∀ id p, u ≠ .channelTooLong id p from
    this _ (fun u hu => by simp [Gathered.empty] at hu)
  induction T with
  | nil => intro g h; exact h
  | cons e rest ih =>
    intro g h
    apply ih
    intro u hu id p
    unfold Gathered.add at hu
    split at hu
    · exact h u hu id p
    · split at hu
      · exact h u hu id p
      · split at hu
        · rcases Array.mem_push.mp hu with hu | hu
          · exact h u hu id p
          · subst hu; simp
        · exact h u hu id p
    · rcases Array.mem_push.mp hu with hu | hu
      · exact h u hu id p
      · subst hu; simp

theorem tooLongChannels_ids (w : World) (r : Account.Request) : ∀ x ∈ w.tooLongChannels r, x ∈ w.chIds := by
  intro x hx
  unfold World.tooLongChannels at hx
  cases hr : r with
  | getDifference st lim =>
    rw [hr] at hx
    simp only [Account.Request.wire, Server.answer, Option.map_some, Option.getD_some] at hx
    unfold Server.difference at hx
    split at hx
    · simp [WireAnswer.tooLongChannels] at hx
    · split at hx
      · simp [WireAnswer.tooLongChannels] at hx
      · dsimp only at hx
        have key : ∀ (L : Array WireUpdate), (∀ u ∈ L, ∀ id p, u ≠ .channelTooLong id p) →
            ∀ u ∈ (L ++ w.server.channelsTooLong), (∃ p, u = .channelTooLong x p) → x ∈ w.chIds := by
          intro L hL u hu ⟨p, hp⟩
          subst hp
          rcases Array.mem_append.mp hu with hu | hu
          · exact absurd rfl (hL _ hu x p)
          · simp only [Server.channelsTooLong, List.mem_toArray, Array.mem_map, List.mem_filter] at hu
            obtain ⟨c, ⟨hc, _⟩, hcx⟩ := hu
            simp only [WireUpdate.channelTooLong.injEq] at hcx
            rw [← hcx.1]; exact List.mem_map_of_mem hc
        have pick : ∀ (U : Array WireUpdate), x ∈ U.toList.filterMap (fun
            | .channelTooLong id _ => some id
            | _ => none) → ∃ u ∈ U, ∃ p, u = .channelTooLong x p := by
          intro U hm
          obtain ⟨u, hu, hux⟩ := List.mem_filterMap.mp hm
          refine ⟨u, Array.mem_toList_iff.mp hu, ?_⟩
          cases u <;> simp_all
        split at hx
        · obtain ⟨u, hu, hp⟩ := pick _ hx
          exact key _ (gathered_noTooLong' _ _) u hu hp
        · obtain ⟨u, hu, hp⟩ := pick _ hx
          exact key _ (gathered_noTooLong' _ _) u hu hp
  | _ => rw [hr] at hx; simp [Account.Request.wire, Server.answer, WireAnswer.tooLongChannels] at hx

/-! ### Small facts -/

/-- A too-long answer is past the pts the request asked from. -/
theorem channelDifference_tooLong (sv : Server) (lim : Limits) (cid P l : Nat) {pts : Nat} {top : Option Nat}
    {tm : Option Nat} {ms : Array (MessageRecord Unit)} {c : Unit}
    (h : (sv.channelDifference lim cid P l).answer.toChannelAnswer cid = some (.tooLong (some pts) top tm ms c)) :
    P ≤ pts := by
  unfold Server.channelDifference at h
  dsimp only at h
  split at h
  · simp [WireAnswer.toChannelAnswer] at h
  · split at h
    · rename_i hge hgt
      simp only [WireAnswer.toChannelAnswer, Server.dialog, Option.some.injEq, Channels.Answer.tooLong.injEq] at h
      obtain ⟨hp, -⟩ := h
      cases hc : sv.channelPts? cid with
      | none => rw [hc] at hp; cases hp
      | some q => rw [hc] at hp hgt; simp only [Option.some.injEq] at hp; simp at hgt; omega
    · simp [WireAnswer.toChannelAnswer] at h

/-- A too-long answer is past the pts the request asked from. -/
theorem chAnswerOf_tooLong {w : World} {ch : ChannelId} {P l : Nat} {s' : Server} {pts : Nat} {top : Option Nat}
    {tm : Option Nat} {ms : Array (MessageRecord Unit)} {c : Unit}
    (h : w.chAnswerOf (.difference ch P l) = some (s', .tooLong (some pts) top tm ms c)) : P ≤ pts := by
  unfold World.chAnswerOf at h
  dsimp only at h
  split at h
  · simp at h
  · simp only [Channels.Request.wire, Channels.Request.channel, Server.answer, answered, Option.bind_some] at h
    cases hx : (w.server.channelDifference w.limits ch.id P l).answer.toChannelAnswer ch.id with
    | none => have := toChannelAnswer_channelDifference w.server w.limits ch.id P l; rw [hx] at this; cases this
    | some a =>
      rw [hx] at h
      simp only [Option.some.injEq, Prod.mk.injEq] at h
      obtain ⟨-, rfl⟩ := h
      exact channelDifference_tooLong _ _ _ _ _ hx

theorem seq_add_pts (r : Channels.Sequenced Unit) (u : UpdateRecord Unit) : r.pts ≤ (r.add u).pts := by
  unfold Channels.Sequenced.add
  split
  · rename_i span _
    split
    · exact Nat.le_refl _
    · rename_i hc
      have := classify_apply_spec hc
      simp only at this ⊢; omega
    · exact Nat.le_refl _
  · exact Nat.le_refl _

/-- Sequencing a push never lowers the pts. -/
theorem sequence_pts_ge (P : Nat) (rs : Array (UpdateRecord Unit)) : P ≤ (Channels.sequenceRecords P rs).pts := by
  unfold Channels.sequenceRecords
  dsimp only
  generalize ((rs.toList.filter (·.span.isSome)).mergeSort fun a b => decide (Channels.spanEnd a ≤ Channels.spanEnd b)) = l
  suffices ∀ (r : Channels.Sequenced Unit), P ≤ r.pts → P ≤ (l.foldl Channels.Sequenced.add r).pts from this _ (Nat.le_refl _)
  induction l with
  | nil => intro r h; exact h
  | cons u rest ih => intro r h; exact ih _ (Nat.le_trans h (seq_add_pts r u))

/-- An effect's item carries its token. -/
theorem item_token {e : Channels.Effect Unit} {x : Token × Channels.Cls} (h : e.item? = some x) : e.token? = some x.1 := by
  cases e <;> simp [Channels.Effect.item?, Channels.Effect.token?] at h ⊢ <;> (try obtain ⟨rfl, -⟩ := h) <;> simp_all

theorem token_item {e : Channels.Effect Unit} {t : Token} (h : e.token? = some t) : ∃ k, e.item? = some (t, k) := by
  cases e <;> simp [Channels.Effect.item?, Channels.Effect.token?] at h ⊢ <;> simp_all

theorem chAnswerOf_tooLong' {w : World} {req : Channels.Request} {s' : Server} {pts : Nat} {top : Option Nat}
    {tm : Option Nat} {ms : Array (MessageRecord Unit)} {c : Unit}
    (h : w.chAnswerOf req = some (s', .tooLong (some pts) top tm ms c)) : ∃ ch P l, req = .difference ch P l ∧ P ≤ pts := by
  cases req with
  | difference ch P l => exact ⟨ch, P, l, rfl, chAnswerOf_tooLong h⟩
  | dialog ch =>
    exfalso
    unfold World.chAnswerOf at h
    dsimp only at h
    split at h
    · simp at h
    · simp only [Channels.Request.wire, Channels.Request.channel, Server.answer, Option.bind_some] at h
      split at h
      · rename_i a ha
        simp only [Option.some.injEq, Prod.mk.injEq] at h
        obtain ⟨-, rfl⟩ := h
        simp only [WireAnswer.toChannelAnswer, Option.map_eq_some_iff] at ha
        obtain ⟨_, _, ha⟩ := ha; cases ha
      · split at h
        · simp at h
        · cases h

/-- The items' tokens, as numbers, of a step's effects. -/
theorem items_tokens (r : Channels.Stepped Unit) : (Channels.items r).map (·.1.n) = Channels.tokens r := by
  unfold Channels.items Channels.tokens
  generalize r.effects.toList = l
  induction l with
  | nil => rfl
  | cons e rest ih =>
    simp only [List.filterMap_cons]
    cases hi : e.item? with
    | none =>
      have : e.token? = none := by
        cases ht : e.token? with
        | none => rfl
        | some t => obtain ⟨k, hk⟩ := token_item ht; rw [hk] at hi; cases hi
      simp [this, ih]
    | some x => simp [item_token hi, ih]

/-! ### The channel core's step keeps it -/

theorem stateOk_true {P : ChannelId → UpdateRecord Unit → Prop} {cs : Channels.State Unit} (h : Channels.StateOk P cs) :
    Channels.StateOk (fun _ _ => True) cs :=
  fun e he => ⟨fun _ _ => trivial, (h e he).run⟩

theorem nodup_tokens_of (r : Channels.Stepped Unit) (h : (Channels.tokens r).Pairwise (· < ·)) :
    ((Channels.items r).map (·.1)).Nodup := by
  have h2 : ((Channels.items r).map (·.1.n)).Nodup := by
    rw [items_tokens]; exact h.imp (fun hab => Nat.ne_of_lt hab)
  have : (Channels.items r).map (·.1.n) = ((Channels.items r).map (·.1)).map Token.n := by simp
  rw [this] at h2
  exact (List.pairwise_map.mp h2).imp fun hne heq => hne (by rw [heq])

theorem chFed_items_perm (W0 : World) (r : Channels.Stepped Unit) :
    (chFed W0 r).chItems.Perm (W0.chItems ++ Channels.items r) := by
  simp only [chFed, World.chItems, Channels.items, List.filterMap_append]
  rw [List.perm_iff_count]; intro a; simp only [List.count_append]; omega

/-- The channel core takes `i` on `W0`: the world with the input's item taken out, or a plain input. -/
theorem cm_feed {w W0 : World} (L : CL w) (M : CM w)
    (hok : ∀ cs, w.chan.core = some cs → Channels.StateOk (fun _ _ => True) cs)
    (hc : W0.chan.core = w.chan.core) (i : Channels.Input Unit)
    (hsubE : ∀ e ∈ W0.chan.effects, e ∈ w.chan.effects) (hsubI : ∀ x ∈ W0.chan.inbox, x ∈ w.chan.inbox)
    (hitems : ∀ x ∈ W0.chItems, x ∈ w.chItems) (htok0 : (W0.chItems.map (·.1)).Nodup)
    (hfresh : ∀ y, i.item? = some y → ∀ x ∈ W0.chItems, x.1 ≠ y.1)
    (hP : ∀ cs, w.chan.core = some cs → (cs.step i).state.policy = cs.policy)
    (hW : ∀ cs, w.chan.core = some cs → ∀ x, ((cs.step i).state.get x).watchers ≤ W0.chan.watches.count x.id)
    (hasked : ∀ x ∈ W0.chan.asked, x ∈ W0.chIds) (howed : ∀ x ∈ W0.store.channels.owed, x ∈ W0.chIds)
    (hnod : W0.store.channels.owed.Nodup)
    (hpre : ∀ cs, w.chan.core = some cs → Channels.Pre cs i)
    (htl : ∀ t req pts top tm ms c, i = .answered t req (.tooLong (some pts) top tm ms c) →
      ∃ ch P l, req = .difference ch P l ∧ P ≤ pts)
    (hreach : ∀ g src, i = .pushed g src → g.reach = true) (hnone : W0.chan.core = none → CM W0)
    (hII : ∀ x ∈ W0.chan.inbox, x.item?.isSome) : CM (W0.chFeed i) := by
  unfold World.chFeed
  split
  · rename_i cs hcs
    have hcs' : w.chan.core = some cs := hc ▸ hcs
    show CM (chFed W0 (cs.step i))
    have hs := L.live cs hcs'
    have lr := Channels.liveR_step hs i hreach
    have em := Channels.emit_step hs i (hpre cs hcs')
    have kp := Channels.keeps_step hs i
    have fr := Channels.freshS_step cs i
    have sd := Channels.sound_step (hok cs hcs') i (fun _ _ _ _ _ => trivial)
    have hEff : ∀ e, e ∈ (chFed W0 (cs.step i)).chan.effects ↔ e ∈ W0.chan.effects ∨ e ∈ (cs.step i).effects := by
      intro e; simp [chFed, Array.mem_toList_iff]
    refine ⟨?_, fun cs' h => ?_, fun cs' h x => ?_, fun cs' h t p hm => ?_, fun cs' h t ch hm e he ha => ?_,
      fun t req pts top tm ms c hm => M.tooLong t req pts top tm ms c (hsubI _ hm), fun t p hm hor => ?_,
      hasked, howed, hnod, hII⟩
    · -- distinct tokens
      rw [(List.Perm.map _ (chFed_items_perm W0 (cs.step i))).nodup_iff, List.map_append, List.nodup_append]
      refine ⟨htok0, nodup_tokens_of _ fr.2, fun a ha b hb hab => ?_⟩
      obtain ⟨x, hx, rfl⟩ := List.mem_map.mp ha
      obtain ⟨y, hy, rfl⟩ := List.mem_map.mp hb
      have h1 := L.lt cs hcs' x (hitems x hx)
      have h2 := (em.effs y hy).1
      have h3 := congrArg Token.n hab
      omega
    · cases h; rw [hP cs hcs']; exact M.policy cs hcs'
    · cases h; exact hW cs hcs' x
    · cases h
      rcases (hEff _).mp hm with hm | hm
      · obtain ⟨e, he, hid, after, hr, hok⟩ := M.commits cs hcs' t p (hsubE _ hm)
        have hx : (t, Channels.Cls.commit) ∈ W0.chItems := by
          simp only [World.chItems, List.mem_append]
          exact .inl (.inl (.inl (List.mem_filterMap.mpr ⟨_, hm, rfl⟩)))
        obtain ⟨e', he', hid', hr'⟩ := kp e he _ hr (fun y hy heq => hfresh y hy _ hx heq.symm)
        exact ⟨e', he', hid'.trans hid, after, hr', hok⟩
      · exact em.commits t p hm
    · cases h
      rcases (hEff _).mp hm with hm | hm
      · have hx : (t, Channels.Cls.read) ∈ w.chItems := by
          simp only [World.chItems, List.mem_append]
          exact .inl (.inl (.inl (List.mem_filterMap.mpr ⟨_, hsubE _ hm, rfl⟩)))
        have hlt : t.n < cs.nextToken := L.lt cs hcs' _ hx
        simp only [Channels.Channel.awaits, Bool.or_eq_true, beq_iff_eq] at ha
        rcases ha with ha | ha
        · cases hr : e.2.running with
          | none => rw [hr] at ha; simp at ha
          | some ρ =>
            rw [hr] at ha; simp only [Option.map_some, Option.getD_some, beq_iff_eq] at ha
            rcases em.run e he ρ hr with ⟨_, ⟨e0, he0, hid0, hr0⟩, _⟩ | ⟨hle, _⟩
            · rw [← hid0]
              exact M.reads cs hcs' t ch (hsubE _ hm) e0 he0 (by simp [Channels.Channel.awaits, hr0, ha])
            · have := congrArg Token.n ha; omega
        · rcases em.view e he t ha with ⟨_, e0, he0, hid0, hv0⟩ | ⟨hle, _⟩
          · rw [← hid0]
            exact M.reads cs hcs' t ch (hsubE _ hm) e0 he0 (by simp [Channels.Channel.awaits, hv0])
          · omega
      · obtain ⟨e1, he1, hid1, hm1⟩ := em.reads t ch hm
        rw [entry_unique lr.1 he he1 ha (Channels.matches_awaits hm1)]; exact hid1
    · rcases (hEff _).mp hm with hm | hm
      · exact M.plans t p (hsubE _ hm) hor
      · rcases sd.plans t p hm with ⟨g, recs, _, hg, _, _, _, _, hst⟩ |
            ⟨req, basis, a, ⟨t', hi⟩, hreq, hd | ht | hr⟩
        · rw [hg, hst]; exact sequence_pts_ge g.pts recs
        · obtain ⟨pts, final, timeout, msgs, upd, content, -, hlt, hp⟩ := hd
          rw [hp]; simp only [Channels.differencePlan]; omega
        · obtain ⟨pts, top, timeout, msgs, content, rfl, hp⟩ := ht
          rw [hp]
          obtain ⟨ch, P, l, rfl, hP⟩ := htl t' req pts top timeout msgs content hi
          simp only [Channels.ReqOk] at hreq
          simp only [Channels.tooLongPlan]
          cases basis with
          | none => simp
          | some b => simp only [Option.map_some, Option.getD_some] at hreq ⊢; omega
        · obtain ⟨pts, top, msgs, content, -, hp⟩ := hr
          rw [hp] at hor; exact absurd rfl hor
  · rename_i hn
    exact hnone hn

/-! ### Every move keeps it -/

theorem perm_mid {α : Type} (A B : List α) (y : α) : (A ++ y :: B).Perm (A ++ B ++ [y]) :=
  List.perm_middle.trans (List.perm_append_comm (l₁ := [y]))

theorem filterMap_erase_perm {α β : Type} {l : List α} {i : Nat} {x : α} (h : l[i]? = some x) (f : α → Option β) :
    (l.filterMap f).Perm ((l.eraseIdx i).filterMap f ++ (f x).toList) := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at h
  rw [h2, h1, List.filterMap_append, List.filterMap_cons, List.filterMap_append]
  cases f x with
  | none => simp
  | some y => exact perm_mid _ _ y

theorem map_erase_perm {α β : Type} {l : List α} {i : Nat} {x : α} (h : l[i]? = some x) (f : α → β) :
    (l.map f).Perm ((l.eraseIdx i).map f ++ [f x]) := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at h
  rw [h2, h1, List.map_append, List.map_cons, List.map_append]
  exact perm_mid _ _ _

theorem cm_same {w w' : World} (M : CM w) (hch : w'.chan = w.chan) (ho : w'.store.channels.owed = w.store.channels.owed)
    (hids : w'.chIds = w.chIds) : CM w' := by
  have hit : w'.chItems = w.chItems := by simp only [World.chItems, hch]
  refine ⟨hit ▸ M.tok, fun cs h => M.policy cs (hch ▸ h), fun cs h x => ?_,
    fun cs h t p hm => M.commits cs (hch ▸ h) t p (hch ▸ hm), fun cs h t ch hm => M.reads cs (hch ▸ h) t ch (hch ▸ hm),
    fun t req => ?_, fun t p => ?_, fun x hx => ?_, fun x hx => ?_, ho ▸ M.owedNodup, fun x hx => ?_⟩
  · rw [hch]; exact M.watch cs (hch ▸ h) x
  · rw [hch]; exact M.tooLong t req
  · rw [hch]; exact M.plans t p
  · rw [hids]; exact M.asked x (hch ▸ hx)
  · rw [hids]; exact M.owed x (ho ▸ hx)
  · rw [hch] at hx; exact M.inboxItems x hx

/-- An item moves to another list with its kind and token (perform, answer, fire). -/
theorem cm_move {w w' : World} (M : CM w) (hc : w'.chan.core = w.chan.core) (hw : w'.chan.watches = w.chan.watches)
    (hperm : w'.chItems.Perm w.chItems) (hE : ∀ e ∈ w'.chan.effects, e ∈ w.chan.effects)
    (hI : ∀ t req pts top tm ms c, Channels.Input.answered t req (.tooLong (some pts) top tm ms c) ∈ w'.chan.inbox →
      ∃ ch P l, req = .difference ch P l ∧ P ≤ pts)
    (ha : w'.chan.asked = w.chan.asked) (ho : ∀ x ∈ w'.store.channels.owed, x ∈ w.store.channels.owed)
    (hn : w'.store.channels.owed.Sublist w.store.channels.owed) (hids : w'.chIds = w.chIds)
    (hII : ∀ x ∈ w'.chan.inbox, x.item?.isSome) : CM w' :=
  ⟨(hperm.map _).nodup_iff.mpr M.tok, fun cs h => M.policy cs (hc ▸ h), fun cs h x => hw ▸ M.watch cs (hc ▸ h) x,
    fun cs h t p hm => M.commits cs (hc ▸ h) t p (hE _ hm), fun cs h t ch hm => M.reads cs (hc ▸ h) t ch (hE _ hm),
    hI, fun t p hm => M.plans t p (hE _ hm), fun x hx => hids ▸ M.asked x (ha ▸ hx),
    fun x hx => hids ▸ M.owed x (ho x hx), M.owedNodup.sublist hn, hII⟩

/-- A move that keeps the channel core and the watches, with no new effect. -/
theorem cm_build {w w' : World} (M : CM w) (hcore : w'.chan.core = w.chan.core) (htok : (w'.chItems.map (·.1)).Nodup)
    (hw : w'.chan.watches = w.chan.watches) (hE : ∀ e ∈ w'.chan.effects, e ∈ w.chan.effects)
    (hI : ∀ t req pts top tm ms c, Channels.Input.answered t req (.tooLong (some pts) top tm ms c) ∈ w'.chan.inbox →
      ∃ ch P l, req = .difference ch P l ∧ P ≤ pts)
    (ha : ∀ x ∈ w'.chan.asked, x ∈ w'.chIds) (ho : ∀ x ∈ w'.store.channels.owed, x ∈ w'.chIds)
    (hn : w'.store.channels.owed.Nodup) (hII : ∀ x ∈ w'.chan.inbox, x.item?.isSome) : CM w' :=
  ⟨htok, fun cs h => M.policy cs (hcore ▸ h), fun cs h x => hw ▸ M.watch cs (hcore ▸ h) x,
    fun cs h t p hm => M.commits cs (hcore ▸ h) t p (hE _ hm), fun cs h t ch hm => M.reads cs (hcore ▸ h) t ch (hE _ hm),
    hI, fun t p hm => M.plans t p (hE _ hm), ha, ho, hn, hII⟩

/-- `cm_build` for a move whose channel core has no entry it does not keep the count of. -/
theorem cm_build_w {w w' : World} (M : CM w) (hcore : w'.chan.core = w.chan.core) (htok : (w'.chItems.map (·.1)).Nodup)
    (hw : ∀ cs, w'.chan.core = some cs → ∀ x, (cs.get x).watchers ≤ w'.chan.watches.count x.id)
    (hE : ∀ e ∈ w'.chan.effects, e ∈ w.chan.effects)
    (hI : ∀ t req pts top tm ms c, Channels.Input.answered t req (.tooLong (some pts) top tm ms c) ∈ w'.chan.inbox →
      ∃ ch P l, req = .difference ch P l ∧ P ≤ pts)
    (ha : ∀ x ∈ w'.chan.asked, x ∈ w'.chIds) (ho : ∀ x ∈ w'.store.channels.owed, x ∈ w'.chIds)
    (hn : w'.store.channels.owed.Nodup) (hII : ∀ x ∈ w'.chan.inbox, x.item?.isSome) : CM w' :=
  ⟨htok, fun cs h => M.policy cs (hcore ▸ h), hw,
    fun cs h t p hm => M.commits cs (hcore ▸ h) t p (hE _ hm), fun cs h t ch hm => M.reads cs (hcore ▸ h) t ch (hE _ hm),
    hI, fun t p hm => M.plans t p (hE _ hm), ha, ho, hn, hII⟩

theorem putTopIn_owed (cs : ChannelStore) (ch : Nat) (top : Option Nat) (m : Option StoredMessage) :
    (cs.putTopIn ch top m).owed = cs.owed := by
  unfold ChannelStore.putTopIn; split <;> rfl

theorem resetChannel_owed (cs : ChannelStore) (ch pts : Nat) (top : Option Nat) (m : Option StoredMessage)
    (touched : Nat → Nat → Nat → Bool) : (cs.resetChannel ch pts top m touched).owed = cs.owed := by
  unfold ChannelStore.resetChannel
  split
  · split
    · dsimp only; split
      · rfl
      · exact putTopIn_owed ..
    · dsimp only; split
      · exact putTopIn_owed ..
      · exact putTopIn_owed ..
  · dsimp only; exact putTopIn_owed ..

theorem resetFold_owed (touched : Nat → Nat → Nat → Nat → Bool) (ds : List (Nat × Nat × ResetTop)) : ∀ cs : ChannelStore,
    (ds.foldl (fun cs d => cs.resetChannel d.1 d.2.1 d.2.2.top d.2.2.message (touched d.1)) cs).owed = cs.owed := by
  induction ds with
  | nil => intro cs; rfl
  | cons d rest ih => intro cs; simp only [List.foldl_cons]; rw [ih, resetChannel_owed]

/-- The reset's write of the channels its answer names leaves the owed resets (M8a: the listed and the left out). -/
theorem resetDialogs_owed (server : Server) (ds : List (Nat × Nat × ResetTop)) : ∀ cs : ChannelStore,
    (cs.resetDialogs server ds).owed = cs.owed := by
  induction ds with
  | nil => intro cs; rfl
  | cons d rest ih =>
    intro cs
    unfold ChannelStore.resetDialogs at ih ⊢
    simp only [List.foldl_cons]
    rw [ih]
    split
    · exact resetChannel_owed ..
    · rfl

/-- The reset's answer marks only the listed channels delivered: the server's channels stay. -/
theorem ids_setDelivered_foldIte (s : Server) (l : List (Nat × Nat × ResetTop)) :
    IdsKeep s (l.foldl (fun server d => if d.2.2.listed then server.setDelivered d.1 d.2.1 else server) s) := by
  induction l generalizing s with
  | nil => rfl
  | cons d rest ih =>
    simp only [List.foldl_cons]
    split
    · exact IdsKeep.trans (setDelivered_ids s d.1 d.2.1) (ih _)
    · exact ih _

theorem chFeed_fields (w : World) (i : Channels.Input Unit) : (w.chFeed i).chan.requests = w.chan.requests ∧
    (w.chFeed i).chan.inbox = w.chan.inbox ∧ (w.chFeed i).chan.timers = w.chan.timers ∧
    (w.chFeed i).chan.watches = w.chan.watches ∧ (w.chFeed i).chan.asked = w.chan.asked ∧
    (w.chFeed i).store = w.store ∧ (w.chFeed i).server = w.server := by
  unfold World.chFeed; split <;> exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem nodup_eraseDups : (l : List Nat) → l.eraseDups.Nodup
  | [] => by simp
  | a :: as => by
    rw [List.eraseDups_cons, List.nodup_cons]
    refine ⟨fun hm => ?_, nodup_eraseDups _⟩
    have := (List.mem_filter.mp (List.mem_eraseDups.mp hm)).2
    simp at this
termination_by l => l.length
decreasing_by
  have := List.length_filter_le (fun b => !b == a) as
  simp only [List.length_cons]; omega

theorem mem_eraseDups' {l : List Nat} {x : Nat} (h : x ∈ l.eraseDups) : x ∈ l := List.mem_eraseDups.mp h

theorem cs_commit_owed (cs : ChannelStore) (p : Channels.WritePlan Unit) : (cs.commit p).1.owed.Sublist cs.owed := by
  have hput : ∀ (rs : List (MessageRecord Unit)) (y : ChannelStore), (rs.foldl (fun cs r => cs.put p.channel.id r) y).owed = y.owed := by
    intro rs; induction rs with
    | nil => intro y; rfl
    | cons r rest ih => intro y; simp only [List.foldl_cons]; rw [ih]; rfl
  have hupd : ∀ (us : List (UpdateRecord Unit)) (y : ChannelStore),
      (us.foldl (fun cs u => cs.applyUpdate p.channel.id u) y).owed = y.owed := by
    intro us; induction us with
    | nil => intro y; rfl
    | cons u rest ih =>
      intro y; simp only [List.foldl_cons]; rw [ih]
      unfold ChannelStore.applyUpdate; split
      · rfl
      · unfold ChannelStore.edit; split <;> rfl
      · rename_i ids _
        rw [← Array.foldl_toList]
        generalize ids.toList = l
        induction l generalizing y with
        | nil => rfl
        | cons i rest ih2 => simp only [List.foldl_cons]; rw [ih2]; rfl
      · rfl
      · rfl
  unfold ChannelStore.commit
  split
  · unfold ChannelStore.apply
    dsimp only
    cases hpl : p.hole <;> split <;>
      simp only [ChannelStore.setState, ChannelStore.writeHole, ← Array.foldl_toList, hupd, hput] <;>
      first | exact List.filter_sublist | exact List.Sublist.refl _
  · exact List.Sublist.refl _

theorem stateOk_step {cs : Channels.State Unit} (h : Channels.StateOk (fun _ _ => True) cs) (i : Channels.Input Unit) :
    Channels.StateOk (fun _ _ => True) (cs.step i).state :=
  (Channels.sound_step h i (fun _ _ _ _ _ => trivial)).state

/-- A plain input fed on a world whose items it keeps: CL, CM and the machine's provenance. -/
theorem all_plain {W0 : World} (L : CL W0) (M : CM W0)
    (hok : ∀ cs, W0.chan.core = some cs → Channels.StateOk (fun _ _ => True) cs) (i : Channels.Input Unit)
    (hk : i.item? = none) (hnw : ∀ id, i ≠ .watched id) (hnu : ∀ id, i ≠ .unwatched id)
    (hreach : ∀ g src, i = .pushed g src → g.reach = true) :
    CL (W0.chFeed i) ∧ CM (W0.chFeed i) ∧ (∀ cs, (W0.chFeed i).chan.core = some cs → Channels.StateOk (fun _ _ => True) cs) := by
  refine ⟨cl_feedPlain L rfl rfl rfl rfl rfl rfl i hk hreach, ?_, ?_⟩
  · refine cm_feed L M hok rfl i (fun e h => h) (fun x h => h) (fun x h => h) M.tok
      (fun y hy => by rw [hk] at hy; cases hy)
      (fun cs h => (Channels.watch_step (L.live cs h) i hnw hnu).1)
      (fun cs h x => by rw [(Channels.watch_step (L.live cs h) i hnw hnu).2 x]; exact M.watch cs h x)
      M.asked M.owed M.owedNodup (fun cs _ y hy => by rw [hk] at hy; cases hy)
      (fun t req pts top tm ms c h => by rw [h] at hk; cases hk) hreach (fun _ => M) M.inboxItems
  · intro cs h
    unfold World.chFeed at h
    split at h
    · rename_i cs0 hcs0; cases h; exact stateOk_step (hok cs0 hcs0) i
    · exact hok cs h

theorem all_foldStore {α : Type} (l : List α) (f : α → ChannelId) (g : α → Option Channels.ChannelState) :
    ∀ W, CL W → CM W → (∀ cs, W.chan.core = some cs → Channels.StateOk (fun _ _ => True) cs) →
      CM (l.foldl (fun w d => w.chFeed (.storeChanged (f d) (g d))) W) := by
  induction l with
  | nil => intro W _ M _; exact M
  | cons d rest ih =>
    intro W L M hok
    obtain ⟨L', M', hok'⟩ := all_plain L M hok (.storeChanged (f d) (g d)) rfl (fun _ h => by cases h)
      (fun _ h => by cases h) (fun _ _ h => by cases h)
    exact ih _ L' M' hok'

/-- The host tells the channel machine about the channels its write set (the listed ones). -/
theorem all_foldIte {α : Type} (l : List α) (p : α → Bool) (f : α → ChannelId) (g : α → Option Channels.ChannelState) :
    ∀ W, CL W → CM W → (∀ cs, W.chan.core = some cs → Channels.StateOk (fun _ _ => True) cs) →
      CM (l.foldl (fun w d => if p d then w.chFeed (.storeChanged (f d) (g d)) else w) W) := by
  induction l with
  | nil => intro W _ M _; exact M
  | cons d rest ih =>
    intro W L M hok
    simp only [List.foldl_cons]
    by_cases hp : p d = true
    · rw [if_pos hp]
      obtain ⟨L', M', hok'⟩ := all_plain L M hok (.storeChanged (f d) (g d)) rfl (fun _ h => by cases h)
        (fun _ h => by cases h) (fun _ _ h => by cases h)
      exact ih _ L' M' hok'
    · rw [if_neg hp]; exact ih _ L M hok

/-- The channel machine started over a world whose channel part is idle (M8a: at the launch over a stored state, or at
a first launch's write). -/
theorem all_started {v : World} (M : CM v) (hcore : v.core.isSome = true) (hst : v.store.state.isSome = true)
    (he : v.chan.effects = []) (hr : v.chan.requests = []) (hi : v.chan.inbox = []) (ht : v.chan.timers = []) :
    CL v.channelsStarted ∧ CM v.channelsStarted ∧
      (∀ cs, v.channelsStarted.chan.core = some cs → Channels.StateOk (fun _ _ => True) cs) := by
  have L1 := cl_init hcore hst he hr hi ht
  have hnil : ({ v with chan := { v.chan with core := some (Channels.initial { limit := v.limits.differenceSlice }) } } : World).chItems = [] := by
    simp [World.chItems, he, hr, hi, ht]
  have M1 : CM { v with chan := { v.chan with core := some (Channels.initial { limit := v.limits.differenceSlice }) } } := by
    refine ⟨by rw [hnil]; simp, fun cs h => ?_, fun cs h x => ?_, fun cs h t p hm => ?_, fun cs h t c hm => ?_,
      fun t req pts top tm ms c hm => ?_, fun t p hm => ?_, fun x hx => ?_, fun x hx => ?_, ?_, fun x hx => ?_⟩
    · cases h; rfl
    · cases h; simp [Channels.State.get, Channels.initial]
    · simp [he] at hm
    · simp [he] at hm
    · simp [hi] at hm
    · simp [he] at hm
    · exact M.asked x hx
    · exact M.owed x hx
    · exact M.owedNodup
    · simp [hi] at hx
  have hok1 : ∀ cs, ({ v with chan := { v.chan with core := some (Channels.initial { limit := v.limits.differenceSlice }) } } : World).chan.core = some cs →
      Channels.StateOk (fun _ _ => True) cs := by
    intro cs h; cases h; intro e he; simp [Channels.initial] at he
  unfold World.channelsStarted
  dsimp only
  split
  · exact ⟨L1, M1, hok1⟩
  · exact all_plain L1 M1 hok1 _ rfl (fun _ h => by cases h) (fun _ h => by cases h) (fun _ _ h => by cases h)

/-- A first launch's write: the channel machine starts, then hears about the channels the write set. -/
theorem all_started_fold {α : Type} {v : World} (l : List α) (p : α → Bool) (f : α → ChannelId)
    (g : α → Option Channels.ChannelState) (M : CM v) (hcore : v.core.isSome = true) (hst : v.store.state.isSome = true)
    (he : v.chan.effects = []) (hr : v.chan.requests = []) (hi : v.chan.inbox = []) (ht : v.chan.timers = []) :
    CM (l.foldl (fun w d => if p d then w.chFeed (.storeChanged (f d) (g d)) else w) v.channelsStarted) := by
  obtain ⟨L1, M1, hok1⟩ := all_started M hcore hst he hr hi ht
  exact all_foldIte _ _ _ _ _ L1 M1 hok1

/-- The world with the `i`-th channel push delivered (the channel's `delivered` mark moved). -/
def pushOut (w : World) (i c p : Nat) : World :=
  { w with server := w.server.noteDelivered c p, chan := { w.chan with pushes := w.chan.pushes.eraseIdx i } }

/-- The world with the channel inbox's `i`-th input taken out. -/
def inboxOut (w : World) (i : Nat) : World := { w with chan := { w.chan with inbox := w.chan.inbox.eraseIdx i } }

/-- The world an ask takes: the asked channels become owed. -/
def askTaken (w : World) : World :=
  { w with store := { w.store with channels := { w.store.channels with
             owed := (w.store.channels.owed ++ w.chan.asked.eraseDups).eraseDups } },
           chan := { w.chan with asked := [] } }

theorem ask_plain {w : World} (L : CL w) (M : CM w)
    (hok : ∀ cs, w.chan.core = some cs → Channels.StateOk (fun _ _ => True) cs) :
    CL w.askNamedResets ∧ CM w.askNamedResets ∧
      (∀ cs, w.askNamedResets.chan.core = some cs → Channels.StateOk (fun _ _ => True) cs) := by
  unfold World.askNamedResets
  split
  · exact ⟨L, M, hok⟩
  · show CL ((askTaken w).chFeed _) ∧ CM ((askTaken w).chFeed _) ∧ _
    have M0 : CM (askTaken w) :=
      cm_build M rfl M.tok rfl (fun e h => h) M.tooLong (fun x hx => by cases hx)
        (fun x hx => by
          have hx' := mem_eraseDups' hx
          rcases List.mem_append.mp hx' with hx' | hx'
          · exact M.owed x hx'
          · exact M.asked x (mem_eraseDups' hx')) (nodup_eraseDups _) M.inboxItems
    have L0 : CL (askTaken w) := cl_congr L rfl (by rfl) (fun x => Iff.rfl) (fun h => L.idle h)
    exact all_plain L0 M0 hok _ rfl (fun _ h => by cases h) (fun _ h => by cases h) (fun _ _ h => by cases h)

theorem askAfterCommit_plain {w : World} (L : CL w) (M : CM w)
    (hok : ∀ cs, w.chan.core = some cs → Channels.StateOk (fun _ _ => True) cs) (p : Account.WritePlan Unit)
    (r : Account.CommitResult Unit) :
    CL (w.askAfterCommit p r) ∧ CM (w.askAfterCommit p r) ∧
      (∀ cs, (w.askAfterCommit p r).chan.core = some cs → Channels.StateOk (fun _ _ => True) cs) := by
  unfold World.askAfterCommit
  split
  · split
    · exact ask_plain L M hok
    · exact ⟨L, M, hok⟩
  · exact ⟨L, M, hok⟩

theorem cm_step {w w' : World} (L : CL w) (M : CM w) (cinv : ChInv w) (inv : Inv w) (s : Step w w') : CM w' := by
  have hok : ∀ cs, w.chan.core = some cs → Channels.StateOk (fun _ _ => True) cs :=
    fun cs h => stateOk_true (cinv.core cs h)
  have same : ∀ W : World, W.chan = w.chan → W.store.channels.owed = w.store.channels.owed → W.chIds = w.chIds →
      CM W := fun W h1 h2 h3 => cm_same M h1 h2 h3
  have feedSame : ∀ (v : World) (i : Account.Input Unit), v.chan = w.chan →
      v.store.channels.owed = w.store.channels.owed → v.chIds = w.chIds → CM (v.feed i) :=
    fun v i h1 h2 h3 => same _ (by rw [(feed_chan v i).1, h1]) (by rw [feed_store, h2])
      (by unfold World.chIds at h3 ⊢; rw [feed_server, h3])
  have extSame : ∀ (v : World) (i : Account.Input Unit), v.chan = w.chan →
      v.store.channels.owed = w.store.channels.owed → v.chIds = w.chIds → CM (v.extFeed i) :=
    fun v i h1 h2 h3 => same _ (by rw [(extFeed_chan v i).1, h1]) (by rw [extFeed_store, h2])
      (by unfold World.chIds at h3 ⊢; rw [extFeed_server, h3])
  obtain ⟨ch, h⟩ := s
  cases ch with
  | mutate m =>
    simp only [World.next, Option.some.injEq] at h; subst h
    obtain ⟨hs, hst, hc⟩ := mutated_parts w m
    have hids : (w.mutated m).chIds = w.chIds := by unfold World.chIds; rw [hs]; exact mutate_ids _ _
    rcases hc with hc | ⟨c, e, _, _, hc⟩
    · exact same _ hc (by rw [hst]) hids
    · have hit : (w.mutated m).chItems = w.chItems := by simp only [World.chItems, hc]
      exact cm_build M (by rw [hc]) (hit ▸ M.tok) (by rw [hc]) (fun e h => by rw [hc] at h; exact h)
        (fun t req pts top tm ms c h => M.tooLong t req pts top tm ms c (by rw [hc] at h; exact h))
        (fun x hx => by rw [hids]; rw [hc] at hx; exact M.asked x hx) (fun x hx => by rw [hids]; rw [hst] at hx; exact M.owed x hx)
        (by rw [hst]; exact M.owedNodup) (fun x hx => by rw [hc] at hx; exact M.inboxItems x hx)
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    cases e with
    | endChain t ev =>
      rw [performEffect_endChain_def]
      have A := ask_plain (w := { w with effects := w.effects.eraseIdx i }) (cl_same L rfl rfl) (same _ rfl rfl rfl) hok
      exact cm_same A.2.1 rfl rfl (by unfold World.chIds; rw [askNamedResets_server]; rfl)
    | commit t p =>
      rw [performEffect_commit_def]
      have M1 : CM ({ w with effects := w.effects.eraseIdx i }.commitMoved t p) :=
        same _ rfl (by show (w.store.commit p).store.channels.owed = _; rw [store_commit_channels]) rfl
      have hmem := List.mem_of_getElem? he
      obtain ⟨c, hcore⟩ := core_of_mem inv.app hmem
      have hpok := ((inv.app.inv c hcore).commitHead t p hmem).2
      have A := askAfterCommit_plain (w := { w with effects := w.effects.eraseIdx i }.commitMoved t p)
        (cl_same L rfl rfl (commit_isSome hpok w.store)) M1 hok p (w.store.commit p).result
      exact cm_same A.2.1 rfl rfl (by unfold World.chIds; rw [askAfterCommit_server]; rfl)
    | firstLaunchCommit t b st =>
      -- the batch's commit (M8b): the reset's dialogs and the server's delivery marks, no channel's id
      have hids : ({ w with effects := w.effects.eraseIdx i }.performEffect (.firstLaunchCommit t b st)).chIds =
          w.chIds := by
        unfold World.chIds
        rcases performEffect_server_cases { w with effects := w.effects.eraseIdx i } (.firstLaunchCommit t b st) with
          hs | ⟨l, hs⟩
        · rw [hs]
        · have hk := ids_setDelivered_foldIte ({ w with effects := w.effects.eraseIdx i } : World).server l
          unfold IdsKeep at hk; rw [hs, hk]
      obtain ⟨tops, ps, s', rd, _, heq⟩ :=
        performEffect_firstLaunchCommit_shape { w with effects := w.effects.eraseIdx i } t b st
      rw [heq] at hids ⊢
      refine cm_build M rfl M.tok rfl (fun e h => h) M.tooLong (fun y hy => ?_) (fun y hy => ?_) M.owedNodup
        M.inboxItems
      · rw [hids]; exact M.asked y hy
      · rw [hids]; exact M.owed y hy
    | _ => exact same _ rfl rfl rfl
  | answer i =>
    simp only [World.next] at h
    split at h
    · rename_i request hr
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, h⟩ := h
      have hs' : s' = w.server := by
        simp only [World.answerOf, Option.map_eq_some_iff] at hans
        obtain ⟨_, _, he⟩ := hans
        simp only [Prod.mk.injEq] at he
        rw [← he.1, account_answers_keep_server]
      subst hs'
      split at h
      · subst h; exact cm_build M rfl M.tok rfl (fun e h => h) M.tooLong M.asked M.owed M.owedNodup M.inboxItems
      subst h
      refine cm_build M rfl M.tok rfl (fun e h => h) M.tooLong (fun x hx => ?_) M.owed M.owedNodup M.inboxItems
      rcases List.mem_append.mp hx with hx | hx
      · exact M.asked x hx
      · exact tooLongChannels_ids w _ x hx
    · cases h
  | kill =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact ⟨by simp [World.chItems, World.killed], fun cs h => (by cases h), fun cs h => (by cases h),
        fun cs h => (by cases h), fun cs h => (by cases h), fun _ _ _ _ _ _ _ h => (by cases h),
        fun _ _ h => (by cases h), fun _ h => (by cases h), M.owed, M.owedNodup, fun _ h => (by cases h)⟩
    · cases h
  | launch =>
    simp only [World.next] at h
    split at h
    · rename_i hcn
      simp only [Option.some.injEq] at h; subst h
      have hcn' : w.core = none := by simpa using hcn
      have hchn : w.chan.core = none := by have := L.cores; rw [hcn'] at this; simpa using this
      obtain ⟨he, hr, hi, ht⟩ := L.idle hchn
      have hfc := feed_chan { w with core := some (Account.initial w.policy) } .launched
      have hfs := feed_store { w with core := some (Account.initial w.policy) } .launched
      have hfv := feed_server { w with core := some (Account.initial w.policy) } .launched
      have M0 : CM ({ w with core := some (Account.initial w.policy) }.feed .launched) :=
        same _ hfc.1 (by rw [hfs]) (by unfold World.chIds; rw [hfv])
      unfold World.launched
      dsimp only
      split
      · rename_i hst
        exact (all_started M0 (by rw [hfc.2]; rfl) (by rw [hfs]; exact hst) (by rw [hfc.1]; exact he)
          (by rw [hfc.1]; exact hr) (by rw [hfc.1]; exact hi) (by rw [hfc.1]; exact ht)).2.1
      · exact M0
    · cases h
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    split
    · apply all_foldIte
      · exact cl_congr L rfl rfl (fun x => Iff.rfl) (fun h => L.idle h) (accountResetWrite_isSome w.store x.2.2 x.2.1)
      · refine cm_build M rfl M.tok rfl (fun e h => h) M.tooLong M.asked (fun y hy => ?_) ?_ M.inboxItems
        · simp only [resetDialogs_owed] at hy; exact M.owed y hy
        · simp only [resetDialogs_owed]; exact M.owedNodup
      · exact hok
    · exact cm_build M rfl M.tok rfl (fun e h => h) M.tooLong M.asked M.owed M.owedNodup M.inboxItems
  | answerAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    have hk := ids_setDelivered_foldIte w.server w.resetChannelDialogs
    unfold IdsKeep at hk
    refine cm_build M rfl M.tok rfl (fun e h => h) M.tooLong (fun y hy => ?_) (fun y hy => ?_) M.owedNodup M.inboxItems
    · unfold World.chIds; rw [hk]; exact M.asked y hy
    · unfold World.chIds; rw [hk]; exact M.owed y hy
  | answerFirstPages i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    have hk := ids_setDelivered_foldIte w.server w.resetChannelDialogs
    unfold IdsKeep at hk
    refine cm_build M rfl M.tok rfl (fun e h => h) M.tooLong (fun y hy => ?_) (fun y hy => ?_) M.owedNodup M.inboxItems
    · unfold World.chIds; rw [hk]; exact M.asked y hy
    · unfold World.chIds; rw [hk]; exact M.owed y hy
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, hx, rfl⟩ := h
    split
    · rename_i hn
      have hn' : w.store.state = none := Option.isNone_iff_eq_none.mp hn
      have hcs : w.core.isSome = true := by
        cases hc : w.core with
        | some _ => rfl
        | none => rw [(inv.resets.firstIdle hc).2] at hx; simp at hx
      have hchn : w.chan.core = none := by
        have := L.cores; rw [hn'] at this; simpa using this
      obtain ⟨he, hr, hi, ht⟩ := L.idle hchn
      split
      · rename_i hsome; simp [hchn] at hsome
      · exact all_started_fold _ _ _ _ (cm_build M rfl M.tok rfl (fun e h => h) M.tooLong M.asked
          (fun y hy => by simp only [resetDialogs_owed] at hy; exact M.owed y hy)
          (by simp only [resetDialogs_owed]; exact M.owedNodup) M.inboxItems) hcs rfl he hr hi ht
    · exact cm_build M rfl M.tok rfl (fun e h => h) M.tooLong M.asked M.owed M.owedNodup M.inboxItems
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    cases e with
    | readState t c =>
      refine cm_build M rfl ?_ rfl (fun e h => mem_eraseIdx h) (fun t' req pts top tm ms c' h => ?_) M.asked M.owed
        M.owedNodup (fun y hy => ?_)
      · refine ((List.Perm.map _ (List.perm_iff_count.mpr fun a => ?_)).nodup_iff).mpr M.tok
        have h1 := (filterMap_erase_perm he Channels.Effect.item?).count_eq a
        simp only [World.chItems, World.chPerformEffect, List.filterMap_append, List.filterMap_cons, List.filterMap_nil,
          List.count_append, Channels.Effect.item?, Channels.Input.item?, Option.toList_some, List.count_cons,
          List.count_nil] at h1 ⊢
        omega
      · rcases List.mem_append.mp h with h | h
        · exact M.tooLong t' req pts top tm ms c' h
        · simp at h
      · rcases List.mem_append.mp hy with hy | hy
        · exact M.inboxItems y hy
        · simp at hy; subst hy; rfl
    | send t r =>
      refine cm_build M rfl ?_ rfl (fun e h => mem_eraseIdx h) M.tooLong M.asked M.owed M.owedNodup M.inboxItems
      refine ((List.Perm.map _ (List.perm_iff_count.mpr fun a => ?_)).nodup_iff).mpr M.tok
      have h1 := (filterMap_erase_perm he Channels.Effect.item?).count_eq a
      simp only [World.chItems, World.chPerformEffect, List.filterMap_append, List.map_append, List.map_cons,
        List.map_nil, List.count_append, Channels.Effect.item?, Option.toList_some, List.count_cons, List.count_nil] at h1 ⊢
      omega
    | commit t p =>
      refine cm_build M rfl ?_ rfl (fun e h => mem_eraseIdx h) (fun t' req pts top tm ms c' h => ?_) M.asked
        (fun y hy => M.owed y ((cs_commit_owed _ p).subset hy)) (M.owedNodup.sublist (cs_commit_owed _ p)) (fun y hy => ?_)
      · refine ((List.Perm.map _ (List.perm_iff_count.mpr fun a => ?_)).nodup_iff).mpr M.tok
        have h1 := (filterMap_erase_perm he Channels.Effect.item?).count_eq a
        simp only [World.chItems, World.chPerformEffect, List.filterMap_append, List.filterMap_cons, List.filterMap_nil,
          List.count_append, Channels.Effect.item?, Channels.Input.item?, Option.toList_some, List.count_cons,
          List.count_nil] at h1 ⊢
        omega
      · rcases List.mem_append.mp h with h | h
        · exact M.tooLong t' req pts top tm ms c' h
        · simp at h
      · rcases List.mem_append.mp hy with hy | hy
        · exact M.inboxItems y hy
        · simp at hy; subst hy; rfl
    | startTimer t m =>
      refine cm_build M rfl ?_ rfl (fun e h => mem_eraseIdx h) M.tooLong M.asked M.owed M.owedNodup M.inboxItems
      refine ((List.Perm.map _ (List.perm_iff_count.mpr fun a => ?_)).nodup_iff).mpr M.tok
      have h1 := (filterMap_erase_perm he Channels.Effect.item?).count_eq a
      simp only [World.chItems, World.chPerformEffect, List.filterMap_append, List.map_append, List.map_cons,
        List.map_nil, List.count_append, Channels.Effect.item?, Option.toList_some, List.count_cons, List.count_nil] at h1 ⊢
      omega
    | resetsSettled =>
      show CM (World.feed _ _)
      have hfc := (feed_chan ({ w with chan := { w.chan with effects := w.chan.effects.eraseIdx i } } : World)
        (.channelResetsEnded none))
      refine cm_build M (by rw [hfc.1]) ?_ (by rw [hfc.1]) (fun e h => by rw [hfc.1] at h; exact mem_eraseIdx h)
        (fun t' req pts top tm ms c' h => by rw [hfc.1] at h; exact M.tooLong t' req pts top tm ms c' h)
        (fun y hy => by rw [hfc.1] at hy; unfold World.chIds; rw [feed_server]; exact M.asked y hy)
        (fun y hy => by rw [feed_store] at hy; unfold World.chIds; rw [feed_server]; exact M.owed y hy)
        (by rw [feed_store]; exact M.owedNodup) (fun y hy => by rw [hfc.1] at hy; exact M.inboxItems y hy)
      have : (World.feed ({ w with chan := { w.chan with effects := w.chan.effects.eraseIdx i } } : World)
          (.channelResetsEnded none)).chItems.Perm w.chItems := by
        refine List.perm_iff_count.mpr fun a => ?_
        have h1 := (filterMap_erase_perm he Channels.Effect.item?).count_eq a
        simp only [World.chItems, hfc.1, List.count_append, Channels.Effect.item?, Option.toList_none, List.append_nil]
          at h1 ⊢
        omega
      exact (this.map _).nodup_iff.mpr M.tok
  | chAnswer i =>
    simp only [World.next] at h
    split at h
    · rename_i request hr
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      have hk := ids_chAnswerOf hans
      unfold IdsKeep at hk
      refine cm_build M rfl ?_ rfl (fun e h => h) (fun t' req pts top tm ms c' hm => ?_)
        (fun y hy => by unfold World.chIds; rw [hk]; exact M.asked y hy)
        (fun y hy => by unfold World.chIds; rw [hk]; exact M.owed y hy) M.owedNodup (fun y hy => ?_)
      · refine ((List.Perm.map _ (List.perm_iff_count.mpr fun a => ?_)).nodup_iff).mpr M.tok
        have h1 := (map_erase_perm hr (fun r => (r.1, Channels.Cls.req r.2))).count_eq a
        simp only [World.chItems, List.filterMap_append, List.filterMap_cons, List.filterMap_nil, List.count_append,
          Channels.Input.item?, List.count_cons, List.count_nil] at h1 ⊢
        omega
      · rcases List.mem_append.mp hm with hm | hm
        · exact M.tooLong t' req pts top tm ms c' hm
        · simp only [List.mem_singleton, Channels.Input.answered.injEq] at hm
          obtain ⟨-, rfl, rfl⟩ := hm
          exact chAnswerOf_tooLong' hans
      · rcases List.mem_append.mp hy with hy | hy
        · exact M.inboxItems y hy
        · simp at hy; subst hy; rfl
    · cases h
  | chFail i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨request, hr, rfl⟩ := h
    refine cm_build M rfl ?_ rfl (fun e h => h) (fun t' req pts top tm ms c' hm => ?_) M.asked M.owed M.owedNodup
      (fun y hy => ?_)
    · refine ((List.Perm.map _ (List.perm_iff_count.mpr fun a => ?_)).nodup_iff).mpr M.tok
      have h1 := (map_erase_perm hr (fun r => (r.1, Channels.Cls.req r.2))).count_eq a
      simp only [World.chItems, List.filterMap_append, List.filterMap_cons, List.filterMap_nil, List.count_append,
        Channels.Input.item?, List.count_cons, List.count_nil] at h1 ⊢
      omega
    · rcases List.mem_append.mp hm with hm | hm
      · exact M.tooLong t' req pts top tm ms c' hm
      · simp at hm
    · rcases List.mem_append.mp hy with hy | hy
      · exact M.inboxItems y hy
      · simp at hy; subst hy; rfl
  | chFire i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨t, ht, rfl⟩ := h
    refine cm_build M rfl ?_ rfl (fun e h => h) (fun t' req pts top tm ms c' hm => ?_) M.asked M.owed M.owedNodup
      (fun y hy => ?_)
    · refine ((List.Perm.map _ (List.perm_iff_count.mpr fun a => ?_)).nodup_iff).mpr M.tok
      have h1 := (map_erase_perm ht (fun t => (t, Channels.Cls.timer))).count_eq a
      simp only [World.chItems, List.filterMap_append, List.filterMap_cons, List.filterMap_nil, List.count_append,
        Channels.Input.item?, List.count_cons, List.count_nil] at h1 ⊢
      omega
    · rcases List.mem_append.mp hm with hm | hm
      · exact M.tooLong t' req pts top tm ms c' hm
      · simp at hm
    · rcases List.mem_append.mp hy with hy | hy
      · exact M.inboxItems y hy
      · simp at hy; subst hy; rfl
  | chDeliver i =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨input, hin, rfl⟩ := h
      have hmem := List.mem_of_getElem? hin
      obtain ⟨y, hy⟩ := Option.isSome_iff_exists.mp (M.inboxItems input hmem)
      have hperm : w.chItems.Perm ((inboxOut w i).chItems ++ [y]) := by
        refine List.perm_iff_count.mpr fun a => ?_
        have h1 := (filterMap_erase_perm hin Channels.Input.item?).count_eq a
        rw [hy] at h1
        simp only [inboxOut, World.chItems, List.count_append, Option.toList_some] at h1 ⊢
        omega
      show CM ((inboxOut w i).chFeed input)
      have htok' := (hperm.map (·.1)).nodup_iff.mp M.tok
      rw [List.map_append, List.nodup_append] at htok'
      have hnw : ∀ id, input ≠ .watched id := fun id h => by rw [h] at hy; cases hy
      have hnu : ∀ id, input ≠ .unwatched id := fun id h => by rw [h] at hy; cases hy
      refine cm_feed (w := w) (W0 := inboxOut w i) L M hok rfl input (fun e h => h) (fun x h => mem_eraseIdx h)
        (fun x hx => hperm.symm.subset (List.mem_append_left _ hx)) htok'.1 (fun y' hy' x hx heq => by
          rw [hy] at hy'; cases hy'
          exact htok'.2.2 _ (List.mem_map_of_mem hx) _ (List.mem_map.mpr ⟨_, List.mem_singleton_self _, rfl⟩) heq)
        (fun cs h => (Channels.watch_step (L.live cs h) input hnw hnu).1)
        (fun cs h x => by rw [(Channels.watch_step (L.live cs h) input hnw hnu).2 x]; exact M.watch cs h x)
        M.asked M.owed M.owedNodup (fun cs h y' hy' e he ha => L.kinds cs h y' (by
          rw [hy] at hy'; cases hy'
          exact hperm.symm.subset (List.mem_append_right _ (List.mem_singleton_self _))) e he ha)
        (fun t req pts top tm ms c h => M.tooLong t req pts top tm ms c (h ▸ hmem))
        (fun g src h => by rw [h] at hy; cases hy)
        (fun h => by have h' : w.chan.core = none := h; rw [h'] at hcs; cases hcs)
        (fun x hx => M.inboxItems x (mem_eraseIdx hx))
    · cases h
  | chDeliverPush i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨push, _, rfl⟩ := h
      have hk := noteDelivered_ids w.server push.1 push.2.pts
      show CM ((pushOut w i push.1 push.2.pts).chFeed _)
      have L0 : CL (pushOut w i push.1 push.2.pts) := cl_congr L rfl rfl (fun x => Iff.rfl) (fun h => L.idle h)
      have M0 : CM (pushOut w i push.1 push.2.pts) :=
        cm_build M rfl M.tok rfl (fun e h => h) M.tooLong
          (fun y hy => by show y ∈ (w.server.noteDelivered push.1 push.2.pts).channels.map (·.id); rw [hk]; exact M.asked y hy)
          (fun y hy => by show y ∈ (w.server.noteDelivered push.1 push.2.pts).channels.map (·.id); rw [hk]; exact M.owed y hy)
          M.owedNodup M.inboxItems
      exact (all_plain L0 M0 hok _ rfl (fun _ h => by cases h) (fun _ h => by cases h) (fun g src h => by
        simp only [Channels.Input.pushed.injEq] at h; obtain ⟨rfl, -⟩ := h; rfl)).2.1
    · cases h
  | watch c =>
    simp only [World.next] at h
    split at h
    · rename_i hcond
      simp only [Option.some.injEq] at h; subst h
      have hcount : ∀ x : ChannelId, (w.chan.watches ++ [c]).count x.id = w.chan.watches.count x.id +
          if x = ⟨c⟩ then 1 else 0 := by
        intro x
        rw [List.count_append, List.count_singleton]
        congr 1
        by_cases hx : x = ⟨c⟩
        · subst hx; simp
        · have : (c == x.id) = false := by
            simp only [beq_eq_false_iff_ne]; intro hc; apply hx; cases x; simp_all
          simp [hx, this]
      refine cm_feed (w := w) (W0 := ({ w with chan := { w.chan with watches := w.chan.watches ++ [c] } } : World)) L M hok
        rfl (.watched ⟨c⟩) (fun e h => h) (fun x h => h) (fun x h => h) M.tok (fun y hy => by cases hy)
        (fun cs h => (Channels.watch_watched cs (M.policy cs h) ⟨c⟩).1)
        (fun cs h x => by
          rw [(Channels.watch_watched cs (M.policy cs h) ⟨c⟩).2 x]
          show _ ≤ (w.chan.watches ++ [c]).count x.id
          rw [hcount x]; have := M.watch cs h x; omega)
        M.asked M.owed M.owedNodup (fun cs _ y hy => by cases hy) (fun _ _ _ _ _ _ _ h => by cases h)
        (fun _ _ h => by cases h) (fun h => ?_) M.inboxItems
      exact cm_build_w M rfl (by simpa [World.chItems] using M.tok) (fun cs h' => by rw [h] at h'; cases h') (fun e h => h)
        M.tooLong M.asked M.owed M.owedNodup M.inboxItems
    · cases h
  | unwatch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨c, hc, rfl⟩ := h
    have hperm := map_erase_perm hc id
    rw [List.map_id, List.map_id] at hperm
    have hcount : ∀ x : ChannelId, w.chan.watches.count x.id = (w.chan.watches.eraseIdx i).count x.id +
        if x = ⟨c⟩ then 1 else 0 := by
      intro x
      rw [hperm.count_eq, List.count_append, List.count_singleton]
      congr 1
      by_cases hx : x = ⟨c⟩
      · subst hx; simp
      · have : (c == x.id) = false := by
          simp only [beq_eq_false_iff_ne]; intro hc; apply hx; cases x; simp_all
        simp [hx, this]
    refine cm_feed (w := w) (W0 := ({ w with chan := { w.chan with watches := w.chan.watches.eraseIdx i } } : World)) L M
      hok rfl (.unwatched ⟨c⟩) (fun e h => h) (fun x h => h) (fun x h => h) M.tok (fun y hy => by cases hy)
      (fun cs h => (Channels.watch_unwatched cs (M.policy cs h) ⟨c⟩).1)
      (fun cs h x => by
        rw [(Channels.watch_unwatched cs (M.policy cs h) ⟨c⟩).2 x]
        show _ ≤ (w.chan.watches.eraseIdx i).count x.id
        have h1 := M.watch cs h x; rw [hcount x] at h1; omega)
      M.asked M.owed M.owedNodup (fun cs _ y hy => by cases hy) (fun _ _ _ _ _ _ _ h => by cases h)
      (fun _ _ h => by cases h) (fun h => ?_) M.inboxItems
    exact cm_build_w M rfl (by simpa [World.chItems] using M.tok) (fun cs h' => by rw [h] at h'; cases h') (fun e h => h)
      M.tooLong M.asked M.owed M.owedNodup M.inboxItems
  | rejoin c =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact (all_plain (W0 := { w with chan := { w.chan with left := w.chan.left.filter (· != c) } })
          (cl_congr L rfl rfl (fun x => Iff.rfl) (fun h => L.idle h))
          (cm_build M rfl M.tok rfl (fun e h => h) M.tooLong M.asked M.owed M.owedNodup M.inboxItems) hok
          (.sighted ⟨c⟩) rfl (fun _ h => by cases h) (fun _ h => by cases h) (fun _ _ h => by cases h)).2.1
    · cases h
  | openChannel c =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact (all_plain L M hok (.opened ⟨c⟩) rfl (fun _ h => by cases h) (fun _ h => by cases h)
        (fun _ _ h => by cases h)).2.1
    · cases h
  | leave c =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact cm_build M rfl M.tok rfl (fun e h => h) M.tooLong M.asked M.owed M.owedNodup M.inboxItems
    · cases h
  | chDuplicatePush i | chDropPush i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact cm_build M rfl M.tok rfl (fun e h => h) M.tooLong M.asked M.owed M.owedNodup M.inboxItems
  | extAnswer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      have hs' : s' = w.server := by
        simp only [World.answerOf, Option.map_eq_some_iff] at hans
        obtain ⟨_, _, he⟩ := hans
        simp only [Prod.mk.injEq] at he
        rw [← he.1, account_answers_keep_server]
      subst hs'
      exact same _ rfl rfl rfl
    · cases h
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | commit t p =>
      exact same _ rfl (by show (w.store.commit p).store.channels.owed = _; rw [store_commit_channels]) rfl
    | _ => exact same _ rfl rfl rfl
  | recordPage _ => obtain ⟨rfl, -⟩ := next_recordPage h; exact same _ rfl rfl rfl
  | observe i =>
    obtain ⟨p, -, hr, -, rfl⟩ := next_observe h
    let W0 : World := { w with pages := w.pages.eraseIdx i }
    exact (all_plain (W0 := W0) (cl_same L rfl rfl) (same W0 rfl rfl rfl) hok (observeInput p) rfl
      (fun _ h => by cases h) (fun _ h => by cases h) (fun g src h => by
        simp only [observeInput, Channels.Input.pushed.injEq] at h; obtain ⟨rfl, -⟩ := h; exact hr)).2.1
  | _ =>
    simp only [World.next] at h
    repeat
      first
      | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h)
      | (simp only [Option.some.injEq] at h)
      | (split at h)
    all_goals first
      | (subst h; exact feedSame _ _ rfl rfl rfl)
      | (subst h; exact extSame _ _ rfl rfl rfl)
      | (subst h; exact same _ rfl rfl rfl)
      | (subst h; exact cm_build M rfl M.tok rfl (fun e h => h) M.tooLong M.asked M.owed M.owedNodup M.inboxItems)
      | cases h

theorem cm_of_reachable {w : World} (h : Reachable w) : CM w := by
  induction h with
  | initial =>
    exact ⟨by simp [World.chItems, World.initial], fun cs h => (by cases h), fun cs h => (by cases h),
      fun cs h => (by cases h), fun cs h => (by cases h), fun _ _ _ _ _ _ _ h => (by cases h),
      fun _ _ h => (by cases h), fun _ h => (by cases h), fun _ h => (by simp [World.initial] at h),
      by simp [World.initial], fun _ h => (by cases h)⟩
  | fresh =>
    exact ⟨by simp [World.chItems, World.fresh, World.initial], fun cs h => (by cases h), fun cs h => (by cases h),
      fun cs h => (by cases h), fun cs h => (by cases h), fun _ _ _ _ _ _ _ h => (by cases h),
      fun _ _ h => (by cases h), fun _ h => (by cases h), fun _ h => (by simp [World.fresh, World.initial] at h),
      by simp [World.fresh, World.initial], fun _ h => (by cases h)⟩
  | step hr s ih => exact cm_step (cl_of_reachable hr) ih (chInv_of_reachable hr) (inv_of_reachable hr) s

end Proofs

import Proofs.World.ChannelSafety
import Proofs.World.LivenessInvariant
import Proofs.World.ChannelMeasure
import Proofs.World.ChannelBound

/-! What the channel measure reads of the server (M3 Task 4): every step keeps the server's channel ids, and a channel's
answers, pushes and delivery marks keep its pts (`PtsKeep`); a server channel's stored pts is at least 1 on every
reachable world (`storePos_of_reachable`), so a poll never asks from pts 0. -/

namespace Proofs

open Model SyncCore

theorem reach_ids {shape : Shape} {s : Server} (h : ServerReachable shape s) : s.channels.map (·.id) = shape.channels := by
  induction h with
  | make d => simp [Server.make, Function.comp_def]
  | mutate m _ ih => rw [mutate_ids]; exact ih
  | setDelivered c p _ ih => rw [setDelivered_ids]; exact ih
  | noteDelivered c p _ ih => rw [noteDelivered_ids]; exact ih

/-- Every step keeps the server's channel ids. -/
theorem step_chIds {w w' : World} (h : Reachable w) (s : Step w w') : w'.chIds = w.chIds := by
  obtain ⟨c, hc⟩ := s
  rcases next_server hc with ⟨m, rfl⟩ | hm
  · simp only [World.next, Option.some.injEq] at hc; subst hc
    unfold World.chIds; rw [(mutated_parts w m).1]; exact mutate_ids _ _
  · obtain ⟨shape, _, hr⟩ := (inv_of_reachable h).shape
    unfold World.chIds; rw [reach_ids (hm.2 _ hr), reach_ids hr]

theorem pts_pos_of_good {c : ChannelState} (g : GoodChan c) : 1 ≤ c.pts := g.chain.bounds.1

/-- A server channel's stored pts is at least 1. -/
def StorePos (w : World) : Prop :=
  ∀ c ∈ w.server.channels, ∀ st, w.store.channels.state c.id = some st → 1 ≤ st.pts

theorem lookup_mem' {l : List (Nat × Channels.ChannelState)} {x : Nat} {st : Channels.ChannelState}
    (h : l.lookup x = some st) : (x, st) ∈ l := by
  induction l with
  | nil => cases h
  | cons y rest ih =>
    obtain ⟨k, v⟩ := y
    unfold List.lookup at h
    split at h
    · rename_i heq; cases h; have : x = k := by simpa using heq
      subst this; exact List.mem_cons_self ..
    · exact List.mem_cons_of_mem _ (ih h)

theorem storePos_initial (shape : Shape) (d : Nat) (limits : Limits) (policy : Account.Policy) (p : Option Nat) :
    StorePos (World.initial shape d limits policy p) := by
  intro c _ st hst
  have hm := lookup_mem' hst
  simp only [World.initial, Server.make, List.map_map, List.mem_map, Function.comp_def] at hm
  obtain ⟨_, _, h⟩ := hm
  simp only [Prod.mk.injEq] at h
  rw [← h.2]; exact Nat.le_refl _

/-- A channel's state after the reset's write: as before, or a dialog's pts (from any state, none included). -/
theorem resetChannel_state_any {cs : ChannelStore} {ch pts : Nat} {top : Option Nat} {msg : Option StoredMessage}
    {touched : Nat → Nat → Nat → Bool}
    {c : Nat} {st' : Channels.ChannelState} (h : (cs.resetChannel ch pts top msg touched).state c = some st') :
    cs.state c = some st' ∨ (ch = c ∧ st'.pts = pts) := by
  cases hcur : cs.state ch with
  | none =>
    rw [(resetChannel_none cs ch pts top msg touched hcur).1 c] at h
    by_cases hc : c = ch
    · rw [ite_true_of hc] at h; cases h; exact .inr ⟨hc.symm, rfl⟩
    · rw [ite_false_of hc] at h; exact .inl h
  | some current =>
    by_cases hpast : pts < current.pts
    · rw [(resetChannel_past hcur hpast).1 c] at h; exact .inl h
    · by_cases hne : current.pts = pts
      · rw [(resetChannel_at cs ch pts top msg touched hcur hne).1 c] at h
        by_cases hc : c = ch
        · rw [ite_true_of hc] at h; cases h; exact .inr ⟨hc.symm, rfl⟩
        · rw [ite_false_of hc] at h; exact .inl h
      · rw [(resetChannel_hole cs ch pts top msg touched hcur (by omega)).1 c] at h
        by_cases hc : c = ch
        · rw [ite_true_of hc] at h; cases h; exact .inr ⟨hc.symm, rfl⟩
        · rw [ite_false_of hc] at h; exact .inl h

theorem resetDialogs_state_any (s : Server) (ds : List (Nat × Nat × ResetTop)) {c : Nat} :
    ∀ (cs : ChannelStore) (st' : Channels.ChannelState), (cs.resetDialogs s ds).state c = some st' →
      cs.state c = some st' ∨ ∃ d ∈ ds, d.1 = c ∧ st'.pts = d.2.1 := by
  unfold ChannelStore.resetDialogs
  induction ds with
  | nil => intro cs st' h; exact .inl h
  | cons d rest ih =>
    intro cs st' h
    simp only [List.foldl_cons] at h
    rcases ih _ st' h with h1 | ⟨d', hd', h3, h4⟩
    · have key : ∀ st1, (if d.2.2.listed = true then cs.resetChannel d.1 d.2.1 d.2.2.top d.2.2.message (s.touchedBetween d.1)
          else cs.resetUnlisted d.1 d.2.2.top).state c = some st1 →
          cs.state c = some st1 ∨ (d.1 = c ∧ st1.pts = d.2.1) := by
        intro st1 hs1
        split at hs1
        · exact resetChannel_state_any hs1
        · exact .inl hs1
      rcases key st' h1 with h2 | ⟨h3, h4⟩
      · exact .inl h2
      · exact .inr ⟨d, List.mem_cons_self .., h3, h4⟩
    · exact .inr ⟨d', List.mem_cons_of_mem _ hd', h3, h4⟩

/-- A channel's state after a commit: as before, or the plan's, its guard the state it found. -/
theorem commit_state_any {cs : ChannelStore} {p : Channels.WritePlan Unit} {c : Nat} {st' : Channels.ChannelState}
    (h : (cs.commit p).1.state c = some st') :
    cs.state c = some st' ∨ (p.channel.id = c ∧ st' = p.state ∧ cs.state p.channel.id = p.guard) := by
  unfold ChannelStore.commit at h
  split at h
  · rename_i hguard
    have hguard : cs.state p.channel.id = p.guard := by simpa using hguard
    by_cases hch : c = p.channel.id
    · subst hch; rw [cs_apply_state] at h; cases h; exact .inr ⟨rfl, rfl, hguard⟩
    · rw [cs_apply_other_state cs p hch] at h; exact .inl h
  · exact .inl h

theorem storePos_step {w w' : World} (h : Reachable w) (P : StorePos w) (s : Step w w') : StorePos w' := by
  obtain ⟨inv, cinv⟩ := inv_chInv_of_reachable h
  have hg := good_of_inv inv
  intro c' hc' st' hst'
  have hid : c'.id ∈ w.chIds := by rw [← step_chIds h s]; exact List.mem_map_of_mem hc'
  obtain ⟨c, hc, hcid⟩ := List.mem_map.mp hid
  rw [← hcid] at hst'
  rcases cinv.store c hc with ⟨hnone, -⟩ | ⟨st, hst, -⟩
  · -- a channel without a state (M8a): only a difference, a hole write or the reset's write gives it one
    rcases step_channels s with ⟨hstates, _⟩ | ⟨t, p, hp, hcs, _⟩ | ⟨x, hx, hcs, _⟩
    · have : w'.store.channels.state c.id = w.store.channels.state c.id := by unfold ChannelStore.state; rw [hstates]
      rw [this, hnone] at hst'; cases hst'
    · rw [hcs] at hst'
      rcases commit_state_any hst' with h1 | ⟨hch, rfl, hgd⟩
      · rw [hnone] at h1; cases h1
      · rcases cinv.plans t p hp c hc hch.symm with ⟨_, _, g, _, hg', _⟩ | ⟨_, _, _, _, hlt, _⟩ |
            ⟨_, c₀, top, he, _, hf⟩
        · rw [hch, hnone, hg'] at hgd; cases hgd
        · omega
        · rw [hf.1]; exact pts_pos_of_good he.1
    · rw [hcs] at hst'
      rcases resetDialogs_state_any w.server x.2 _ st' hst' with h1 | ⟨d, hd, h3, h4⟩
      · rw [hnone] at h1; cases h1
      · obtain ⟨c₀, he, hp, -⟩ := cinv.dialogs x hx d hd c hc h3.symm
        rw [h4, hp]; exact pts_pos_of_good he.1
  have hpos := P c hc st hst
  rcases step_channels s with ⟨hstates, _⟩ | ⟨t, p, hp, hcs, _⟩ | ⟨x, hx, hcs, _⟩
  · have : w'.store.channels.state c.id = w.store.channels.state c.id := by unfold ChannelStore.state; rw [hstates]
    rw [this, hst] at hst'; cases hst'; exact hpos
  · obtain ⟨st'', h1, hor⟩ := commit_pts hg cinv.store (cinv.plans t p hp) hc hst
    rw [hcs, h1] at hst'; cases hst'
    rcases hor with hle | ⟨hch, hh, heq⟩
    · omega
    · rcases cinv.plans t p hp c hc hch.symm with ⟨hn, -⟩ | ⟨hn, -⟩ | ⟨-, c₀, top, he, -, hf⟩
      · rw [hn] at hh; cases hh
      · rw [hn] at hh; cases hh
      · rw [heq, hf.1]; exact pts_pos_of_good he.1
  · obtain ⟨st'', h1, hor⟩ := resetDialogs_state w.server x.2 _ st hst
    rw [hcs, h1] at hst'; cases hst'
    rcases hor with rfl | ⟨d, hd, h3, h4⟩
    · exact hpos
    · obtain ⟨c₀, he, hp, -⟩ := cinv.dialogs x hx d hd c hc h3.symm
      rw [h4, hp]; exact pts_pos_of_good he.1

theorem storePos_of_reachable {w : World} (h : Reachable w) : StorePos w := by
  induction h with
  | initial shape d limits policy p => exact storePos_initial shape d limits policy p
  | fresh => intro c _ st hst; simp [World.fresh, ChannelStore.state] at hst
  | step hr s ih => exact storePos_step hr ih s

/-! ### Answers, pushes and delivery marks keep the channels' pts -/

def PtsKeep (s s' : Server) : Prop := s'.channels.map (fun c => (c.id, c.pts)) = s.channels.map (fun c => (c.id, c.pts))

theorem PtsKeep.trans {a b c : Server} (h1 : PtsKeep a b) (h2 : PtsKeep b c) : PtsKeep a c := Eq.trans h2 h1

theorem pts_updateChannel (s : Server) (id : Nat) (f : ChannelState → ChannelState) (hf : ∀ c, (f c).id = c.id)
    (hp : ∀ c, (f c).pts = c.pts) : PtsKeep s (s.updateChannel id f) := by
  unfold PtsKeep Server.updateChannel
  rw [List.map_map]
  congr 1
  funext c
  simp only [Function.comp_apply]
  split <;> simp [hf, hp]

theorem pts_setDelivered (s : Server) (c p : Nat) : PtsKeep s (s.setDelivered c p) :=
  pts_updateChannel s c _ (fun _ => rfl) (fun _ => rfl)

theorem pts_noteDelivered (s : Server) (c p : Nat) : PtsKeep s (s.noteDelivered c p) :=
  pts_updateChannel s c _ (fun _ => rfl) (fun _ => rfl)

theorem pts_setDelivered_fold (s : Server) (l : List (Nat × Nat × ResetTop)) :
    PtsKeep s (l.foldl (fun server d => server.setDelivered d.1 d.2.1) s) := by
  induction l generalizing s with
  | nil => rfl
  | cons d rest ih => exact PtsKeep.trans (pts_setDelivered s d.1 d.2.1) (ih _)

theorem pts_dialog (s : Server) (chat : Peer) (top : Nat) : PtsKeep s (s.dialog chat top).server := by
  unfold Server.dialog; dsimp only; split
  · exact pts_setDelivered _ _ _
  · rfl

theorem pts_dialogsOf (s : Server) (chats : List Peer) : PtsKeep s (s.dialogsOf chats).server := by
  unfold Server.dialogsOf
  suffices ∀ (acc : Dialogs), PtsKeep s acc.server → PtsKeep s (chats.foldl Dialogs.add acc).server from
    this _ rfl
  induction chats with
  | nil => intro acc h; exact h
  | cons c rest ih =>
    intro acc h
    apply ih
    unfold Dialogs.add
    split
    · exact h
    · exact h.trans (pts_dialog _ _ 0)

theorem pts_channelDifference (s : Server) (l : Limits) (c p k : Nat) : PtsKeep s (s.channelDifference l c p k).server := by
  unfold Server.channelDifference; dsimp only; split
  · exact pts_setDelivered _ _ _
  · split
    · exact pts_dialog _ _ 0
    · exact pts_noteDelivered _ _ _

theorem pts_chAnswerOf {w : World} {r : SyncCore.Channels.Request} {s' : Server} {a : SyncCore.Channels.Answer Unit}
    (h : w.chAnswerOf r = some (s', a)) : PtsKeep w.server s' := by
  have hans : PtsKeep w.server (w.server.answer w.limits r.wire).1 := by
    cases r with
    | difference c p k => exact pts_channelDifference _ _ _ _ _
    | dialog c => exact pts_dialogsOf _ _
  unfold World.chAnswerOf at h
  dsimp only at h
  split at h
  · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨rfl, -⟩ := h; rfl
  · split at h
    · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨rfl, -⟩ := h; exact hans
    · split at h
      · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨rfl, -⟩ := h
        exact hans.trans (pts_setDelivered _ _ _)
      · cases h

theorem pts_getDialogs (s : Server) (f : Option Nat) (d i : Nat) (p : Option Peer) (l : Nat) :
    PtsKeep s (s.getDialogs f d i p l).server := by
  have page : ∀ d i p l, PtsKeep s (Server.getDialogs.getDialogsPage s d i p l).server := by
    intro d i p l
    unfold Server.getDialogs.getDialogsPage
    dsimp only
    rw [apply_ite Answered.server]
    dsimp only
    rw [ite_self]
    exact pts_dialogsOf _ _
  unfold Server.getDialogs
  split
  · split
    · rfl
    · exact page ..
  · exact page ..

/-- Every answer keeps the server's channels' pts. -/
theorem pts_answer (s : Server) (l : Limits) (r : WireRequest) : PtsKeep s (s.answer l r).1 := by
  cases r with
  | getChannelDifference c p k => exact pts_channelDifference _ _ _ _ _
  | getDialogs f d i p k => exact pts_getDialogs _ _ _ _ _ _
  | getPeerDialogs peers => exact pts_dialogsOf _ _
  | _ => rfl

/-- A server that keeps its channels' pts answers the same pts for each. -/
theorem channelPts?_keep {s s' : Server} (h : PtsKeep s s') (n : Nat) : s'.channelPts? n = s.channelPts? n := by
  unfold Server.channelPts? Server.channel?
  have key : ∀ (l l' : List ChannelState), l'.map (fun c => (c.id, c.pts)) = l.map (fun c => (c.id, c.pts)) →
      (l'.find? (·.id == n)).map (·.pts) = (l.find? (·.id == n)).map (·.pts) := by
    intro l; induction l with
    | nil => intro l' h; cases l' with
      | nil => rfl
      | cons _ _ => simp at h
    | cons x rest ih =>
      intro l' h
      cases l' with
      | nil => simp at h
      | cons y rest' =>
        simp only [List.map_cons, List.cons.injEq, Prod.mk.injEq] at h
        obtain ⟨⟨h1, h2⟩, h3⟩ := h
        simp only [List.find?_cons, h1]
        split
        · simp [h2]
        · exact ih rest' h3
  exact key _ _ h

/-! ### The server's channel answers are honest -/

theorem chain_last {p q : Nat} {log : List LogEntry} (h : LogChain p log q) :
    (log = [] → p = q) ∧ ∀ e, log.getLast? = some e → e.pts = q := by
  induction h with
  | nil => exact ⟨fun _ => rfl, fun e he => by simp at he⟩
  | @cons p' q' e rest _ hpts hrest ih =>
    refine ⟨(fun h => by cases h), fun x hx => ?_⟩
    cases rest with
    | nil =>
      cases hrest
      simp at hx; subst hx; rfl
    | cons y ys =>
      have : (e :: y :: ys).getLast? = (y :: ys).getLast? := by simp [List.getLast?_cons_cons]
      rw [this] at hx
      exact ih.2 x hx

theorem getLast?_filter_of_last {l : List LogEntry} {f : LogEntry → Bool} {e : LogEntry} (hl : l.getLast? = some e)
    (hf : f e = true) : (l.filter f).getLast? = some e := by
  obtain ⟨pre, rfl⟩ := List.getLast?_eq_some_iff.mp hl
  simp [List.filter_append, hf]

/-- A final difference ends at the channel's pts, unless asked from 0 of an empty channel; a partial one moves past
what it was asked from. -/
theorem channelDifference_honest {c : ChannelState} (gc : GoodChan c) (P lim : Nat) :
    P < c.pts →
      ((((c.log.filter (·.pts > P)).take (max 1 lim)).length == (c.log.filter (·.pts > P)).length) = true →
        ((((c.log.filter (·.pts > P)).take (max 1 lim)).getLast?).map (·.pts)).getD P < c.pts → P = 0) ∧
      ((((c.log.filter (·.pts > P)).take (max 1 lim)).length == (c.log.filter (·.pts > P)).length) = false →
        P < ((((c.log.filter (·.pts > P)).take (max 1 lim)).getLast?).map (·.pts)).getD P) := by
  intro hP
  generalize hent : c.log.filter (·.pts > P) = entries
  generalize htk : entries.take (max 1 lim) = taken
  have hfilt : entries = c.log.filter (fun x => decide (x.pts > P)) := hent.symm
  have hch := chain_last gc.chain
  constructor
  · intro hfin hlt
    have hall : taken = entries := by
      have : taken.length = entries.length := by simpa using hfin
      rw [← htk] at this ⊢
      exact List.take_of_length_le (by simp at this ⊢; omega)
    cases hl : c.log.getLast? with
    | none =>
      have := hch.1 (List.getLast?_eq_none_iff.mp hl)
      simp only [ChannelState.asLog] at this; omega
    | some e =>
      have he := hch.2 e hl
      simp only [ChannelState.asLog] at he
      have hfe := getLast?_filter_of_last (f := fun x => decide (x.pts > P)) hl (by simp; omega)
      have : ((taken.getLast?).map (·.pts)).getD P = c.pts := by
        rw [hall, hfilt, hfe]; simp [he]
      omega
  · intro hpart
    have hne : taken ≠ [] := by
      intro h0
      have : entries ≠ [] := by
        intro he; rw [← htk, he] at hpart; simp at hpart
      have : 0 < entries.length := List.length_pos_iff.mpr this
      have h1 : taken.length = min (max 1 lim) entries.length := by rw [← htk]; exact List.length_take ..
      rw [h0] at h1; simp at h1; omega
    obtain ⟨x, hx⟩ : ∃ x, taken.getLast? = some x := by
      cases h : taken.getLast? with
      | none => exact absurd (List.getLast?_eq_none_iff.mp h) hne
      | some x => exact ⟨x, rfl⟩
    have hxm : x ∈ entries := by rw [← htk] at hx; exact List.mem_of_mem_take (List.mem_of_getLast? hx)
    rw [hfilt] at hxm
    have := (List.mem_filter.mp hxm).2
    simp only [hx, Option.map_some, Option.getD_some]
    simpa using this

theorem dialog_pts_some {s : Server} (g : GoodChannels s) {c : ChannelState} (hc : c ∈ s.channels) (top : Nat) :
    (s.dialog (.channel c.id) top).dialog.pts = some c.pts := by
  simp [Server.dialog, channelPts?_of (channel?_of_mem g hc)]

/-- Every answer the server gives a channel request costs at most the request's own charge (`zeroP`). -/
theorem chAnswerOf_honest {w : World} (g : GoodChannels w.server) {req : Channels.Request} {s' : Server}
    {a : Channels.Answer Unit} (h : w.chAnswerOf req = some (s', a)) :
    chAnsExtra (w.env req.channel) req a ≤ zeroP (w.env req.channel) req := by
  unfold World.chAnswerOf at h
  dsimp only at h
  split at h
  · rename_i hleft
    simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨-, rfl⟩ := h
    have : req.channel.id ∈ w.chan.left := by simpa using hleft
    simp [chAnsExtra, World.env, this]
  · rename_i hnl
    have hnl' : req.channel.id ∉ w.chan.left := by simpa using hnl
    cases req with
    | difference ch P lim =>
      cases hb : (w.server.answer w.limits (Channels.Request.difference ch P lim).wire).snd.bind
          (WireAnswer.toChannelAnswer (Channels.Request.difference ch P lim).channel.id) with
      | none => rw [hb] at h; simp at h
      | some A =>
      rw [hb] at h
      simp only [Option.some.injEq, Prod.mk.injEq] at h
      obtain ⟨-, rfl⟩ := h
      simp only [Channels.Request.wire, Channels.Request.channel, Server.answer, answered, Option.bind_some] at hb hnl' ⊢
      cases hch : w.server.channel? ch.id with
      | none =>
        have hpts : w.server.channelPts? ch.id = none := by simp [Server.channelPts?, hch]
        have hS : w.sPts ch = 0 := by simp [World.sPts, hpts]
        simp only [Server.channelDifference, hpts, Option.getD_none, Nat.zero_le, ↓reduceIte,
          WireAnswer.toChannelAnswer, Option.some.injEq] at hb
        subst hb
        simp [chAnsExtra, World.env, hS]
      | some c =>
        have hc : c ∈ w.server.channels := List.mem_of_find?_eq_some hch
        have hcid : c.id = ch.id := by simpa using List.find?_some hch
        have hpts : w.server.channelPts? ch.id = some c.pts := by simp [Server.channelPts?, hch]
        have hS : w.sPts ch = c.pts := by simp [World.sPts, hpts]
        have gc := g.each c hc
        have hon := channelDifference_honest gc P lim
        unfold Server.channelDifference at hb
        simp only [hpts, Option.getD_some] at hb
        split at hb
        · simp only [WireAnswer.toChannelAnswer, Option.some.injEq] at hb
          subst hb
          simp [chAnsExtra, World.env, hS]
        · rename_i hlt
          split at hb
          · simp only [WireAnswer.toChannelAnswer, Option.some.injEq] at hb
            subst hb
            have hd : ∀ top, (w.server.dialog (.channel ch.id) top).dialog.pts = some c.pts := by
              intro top; rw [← hcid]; exact dialog_pts_some g hc _
            simp [chAnsExtra, World.env, hS, hd]
          · simp only [WireAnswer.toChannelAnswer, Option.some.injEq] at hb
            subst hb
            have hch' : w.server.channel? c.id = some c := by rw [hcid]; exact hch
            have hon := hon (by omega)
            simp only [chAnsExtra, World.env, hS, zeroP]
            rw [← hcid, hch']
            simp only [Option.map_some, Option.getD_some]
            split
            · rename_i hfin
              split
              · rename_i hl
                have hP0 := hon.1 hfin hl
                subst hP0
                have : 0 < c.pts := by omega
                simp [this]
              · exact Nat.zero_le _
            · rename_i hfin
              have hgt := hon.2 (by simpa using hfin)
              have hpos := pts_pos_of_good gc
              have h0 : (if c.pts = 0 then Qc else 0) = 0 := by simp; omega
              rw [h0]
              split
              · omega
              · exact Nat.zero_le _
    | dialog ch =>
      cases hb : (w.server.answer w.limits (Channels.Request.dialog ch).wire).snd.bind
          (WireAnswer.toChannelAnswer (Channels.Request.dialog ch).channel.id) with
      | none =>
        rw [hb] at h
        cases hp : w.server.channelPts? ch.id with
        | none => simp [Channels.Request.channel, hp] at h
        | some p =>
          simp only [Channels.Request.channel, hp, Option.some.injEq, Prod.mk.injEq] at h
          obtain ⟨-, rfl⟩ := h
          simp [chAnsExtra, World.env, World.sPts, hp, Channels.Request.channel]
      | some A =>
        rw [hb] at h
        simp only [Option.some.injEq, Prod.mk.injEq] at h
        obtain ⟨-, rfl⟩ := h
        simp only [Channels.Request.wire, Channels.Request.channel, Server.answer, Server.dialogsOf,
          List.foldl, Option.bind_some] at hb
        unfold Dialogs.add at hb
        split at hb
        · simp [WireAnswer.toChannelAnswer] at hb
        · rename_i top htop
          simp [WireAnswer.toChannelAnswer, Server.dialog] at hb
          subst hb
          cases hp : w.server.channelPts? ch.id with
          | none =>
            exfalso
            have hn : w.server.channel? ch.id = none := by
              cases hc : w.server.channel? ch.id with
              | none => rfl
              | some _ => simp [Server.channelPts?, hc] at hp
            simp [Server.top?, Server.messagesOf, Server.chat?, Server.clearedTop, hn] at htop
          | some p =>
            simp [chAnsExtra, World.env, World.sPts, hp, Channels.Request.channel]

/-! ### The server keeps its shape -/

theorem updateChannel_shape (s : Server) (id : Nat) (f : ChannelState → ChannelState) :
    (s.updateChannel id f).shape = s.shape := rfl

theorem updateChat_shape (s : Server) (p : Peer) (f : ChatState → ChatState) : (s.updateChat p f).shape = s.shape := by
  unfold Server.updateChat; split <;> rfl

theorem append_shape (s : Server) (p : Peer) (n : Nat) (e : LogEvent) : (s.append p n e).1.shape = s.shape := by
  unfold Server.append; split <;> rfl

theorem takeId_shape (s : Server) (p : Peer) : (s.takeId p).1.shape = s.shape := by
  unfold Server.takeId; split <;> rfl

theorem addMessage_shape (s : Server) (p : Peer) (a : Option Nat) (o : Bool) :
    (s.addMessage p a o).1.shape = s.shape := by
  unfold Server.addMessage withEntry; dsimp only
  rw [append_shape, updateChat_shape, takeId_shape]

theorem receive_shape (s : Server) (p : Peer) (u : Option Nat) : (s.receive p u).1.shape = s.shape := by
  unfold Server.receive; split
  · rfl
  · exact addMessage_shape ..

theorem delete_shape (s : Server) (p : Peer) (ids : Array Nat) : (s.delete p ids).1.shape = s.shape := by
  unfold Server.delete; dsimp only; split
  · rfl
  · simp only [withEntry]; rw [append_shape, updateChat_shape]

theorem mutate_shape (s : Server) (m : Mutation) : (s.mutate m).1.shape = s.shape := by
  cases m with
  | receive p u => exact receive_shape ..
  | sendFromOtherDevice p =>
    show (s.sendFromOtherDevice p).1.shape = s.shape
    unfold Server.sendFromOtherDevice; split
    · rfl
    · split
      · exact receive_shape ..
      · exact addMessage_shape ..
  | edit p id =>
    show (s.edit p id).1.shape = s.shape
    unfold Server.edit; split
    · rfl
    · simp only [withEntry]; rw [append_shape, updateChat_shape]
  | delete p ids => exact delete_shape ..
  | clearHistory p =>
    show (s.clearHistory p).1.shape = s.shape
    unfold Server.clearHistory; split
    · rfl
    · split
      · rfl
      · dsimp only; rw [updateChat_shape, delete_shape]
  | holdClock h => rfl

theorem reach_shape {shape : Shape} {s : Server} (h : ServerReachable shape s) : s.shape = shape := by
  induction h with
  | make d => rfl
  | mutate m _ ih => rw [mutate_shape]; exact ih
  | setDelivered c p _ ih => exact ih
  | noteDelivered c p _ ih => exact ih

/-- The shape's channels are the server's. -/
theorem shape_chIds {w : World} (inv : Inv w) : w.server.shape.channels = w.chIds := by
  obtain ⟨shape, _, hr⟩ := inv.shape
  unfold World.chIds; rw [reach_ids hr, reach_shape hr]

end Proofs

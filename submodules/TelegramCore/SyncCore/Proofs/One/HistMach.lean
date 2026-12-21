import Proofs.One.HistCtx

/-!
The machine's facts (`MachOk`) across a move of history's machine in the one world (phase C4b.3b-2): every entry it
holds or names stays of a chat the projection has, in the main history; a token keeps naming one chat (a step sends with
fresh tokens, `HistTokens`); the newest id proved at a send is below its chat's next id (G: every stored id and the anchor
are ids the chat's log made).
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- A chat of the projection: its marks below its next id. -/
theorem MarksOk.chat {v : World} {r : RStore} (mk : MarksOk v r) {c : OneChat} (hc : c ∈ oneChats r v.server) :
    ∀ e ∈ c.history.marks, e.2 < c.next := by
  rcases oneChats_cases hc with ⟨_, p, _, rfl⟩ | ⟨ch, _, _, rfl⟩
  · exact mk.1 _
  · exact mk.2 _

theorem MachOk.congr {v : World} {o : OneHistory} {r r' : RStore} (M : MachOk v o r) (hs : r'.state = r.state)
    (hc : r'.channelStates = r.channelStates) (hmk : MarksOk v r') : MachOk v o r' where
  hm := M.hm
  alive := M.alive
  st := fun s h e he => eGood_congr hs hc (M.st s h e he)
  eff := fun x hx e he => eGood_congr hs hc (M.eff x hx e he)
  req := fun q hq => eGood_congr hs hc (M.req q hq)
  ans := fun a ha => eGood_congr hs hc (M.ans a ha)
  view := fun x hx => ⟨keyOf_congr hs hc (M.view x hx).1, (M.view x hx).2⟩
  tcSS := M.tcSS
  tcSR := M.tcSR
  tcRR := M.tcRR
  n1 := fun q hq c hc' hk => by
    obtain ⟨c0, hc0, _, hch, hnx⟩ := oneChats_corr hs hc hc'
    rw [← hnx]; exact M.n1 q hq c0 hc0 (by rw [hch]; exact hk)
  sent := fun q hq => by
    obtain ⟨c0, hc0, hl⟩ := M.sent q hq
    obtain ⟨c, hc, _, _, hnx⟩ := oneChats_corr hs.symm hc.symm hc0
    exact ⟨c, hc, by rw [hnx]; exact hl⟩
  conf := fun q hq => keyOf_congr hs hc (M.conf q hq)
  marks := hmk

/-- A move that adds nothing the machine names but answered records of good entries. -/
theorem MachOk.frame {v : World} {o : OneHistory} {r : RStore} (M : MachOk v o r) {o' : OneHistory}
    (hm : HMInv o'.world) (hco : o'.world.core = o.world.core) (he : ∀ x ∈ o'.world.effects, x ∈ o.world.effects)
    (hr : ∀ q ∈ o'.world.requests, q ∈ o.world.requests) (ha : ∀ a ∈ o'.world.answered, EGood r v.server a.entry)
    (hv : ∀ x ∈ o'.world.viewing, x ∈ o.world.viewing) (hs : o'.world.sentNewest = o.world.sentNewest)
    (hcf : ∀ q ∈ o'.world.confirms, KeyOf r v.server q.2.2.1) :
    MachOk v o' r where
  hm := hm
  alive := fun h => M.alive (by rw [← hco]; exact h)
  st := fun s h => M.st s (by rw [← hco]; exact h)
  eff := fun x hx => M.eff x (he x hx)
  req := fun q hq => M.req q (hr q hq)
  ans := ha
  view := fun x hx => M.view x (hv x hx)
  tcSS := fun t e b e' b' h1 h2 => M.tcSS t e b e' b' (he _ h1) (he _ h2)
  tcSR := fun t e b h q hq ht => M.tcSR t e b (he _ h) q (hr q hq) ht
  tcRR := fun q hq q' hq' ht => M.tcRR q (hr q hq) q' (hr q' hq') ht
  n1 := fun q hq c hc hk => by rw [hs]; exact M.n1 q (hr q hq) c hc hk
  sent := fun q hq => M.sent q (by rw [hs] at hq; exact hq)
  conf := hcf
  marks := M.marks

/-- The machine steps on an input that wants only good entries. -/
theorem MachOk.feed {v : World} {o : OneHistory} {r : RStore} (M : MachOk v o r) {o' : OneHistory}
    (hm : HMInv o'.world) {w0 : HistoryWorld} (hc0 : w0.core = o.world.core) (he0 : w0.effects = o.world.effects)
    (hr0 : w0.requests = o.world.requests) (ha0 : w0.answered = o.world.answered) (hv0 : w0.viewing = o.world.viewing)
    (hs0 : w0.sentNewest = o.world.sentNewest) (hcf0 : w0.confirms = o.world.confirms) {x : History.Input Token}
    (hx : ∀ src e, x = .wanted src e → EGood r v.server e) (hw : o'.world = machineOnly (w0.feed x)) :
    MachOk v o' r := by
  cases hcore : o.world.core with
  | none =>
    have hf : w0.feed x = w0 := by simp [HistoryWorld.feed, hc0, hcore]
    rw [hf] at hw
    refine M.frame hm ?_ ?_ ?_ ?_ ?_ ?_ ?_ <;> rw [hw] <;> simp only [machineOnly]
    · exact hc0
    · rw [he0]; exact fun _ h => h
    · rw [hr0]; exact fun _ h => h
    · rw [ha0]; exact M.ans
    · rw [hv0]; exact fun _ h => h
    · exact hs0
    · rw [hcf0]; exact M.conf
  | some s =>
    have hf := feed_some w0 x (hc0.trans hcore)
    rw [hf] at hw
    have k := M.hm.on s hcore
    have SF := sendFresh_step s x
    have E := entOk_step (M.st s hcore) x hx
    have oldSend : ∀ t e b, History.Effect.send t e b ∈ o.world.effects → t.n < s.nextToken := fun t e b h =>
      k.fresh _ ((Model.mem_items _ _).mpr (.inl ⟨_, h, rfl⟩))
    have oldReq : ∀ q ∈ o.world.requests, q.1.n < s.nextToken := fun q h =>
      k.fresh _ ((Model.mem_items _ _).mpr (.inr (.inl ⟨q, h, rfl⟩)))
    have hE : ∀ y ∈ o'.world.effects, y ∈ o.world.effects ∨ y ∈ (s.step x).effects.toList := by
      intro y hy; rw [hw] at hy; simp only [machineOnly, he0, List.mem_append] at hy; exact hy
    have hR : o'.world.requests = o.world.requests := by rw [hw]; simp [machineOnly, hr0]
    refine { hm := hm, alive := fun _ => M.alive (by rw [hcore]; rfl), st := ?_, eff := ?_, req := ?_, ans := ?_,
             view := ?_, tcSS := ?_, tcSR := ?_, tcRR := ?_, n1 := ?_, sent := ?_, conf := ?_, marks := M.marks }
    · intro s' hs'
      rw [hw] at hs'; simp only [machineOnly, Option.some.injEq] at hs'; subst hs'; exact E.st
    · intro y hy e he
      rcases hE y hy with h | h
      · exact M.eff y h e he
      · exact E.eff y h e he
    · rw [hR]; exact M.req
    · rw [hw]; simp only [machineOnly, ha0]; exact M.ans
    · rw [hw]; simp only [machineOnly, hv0]; exact M.view
    · intro t e b e' b' h1 h2
      rcases hE _ h1 with h1 | h1 <;> rcases hE _ h2 with h2 | h2
      · exact M.tcSS t e b e' b' h1 h2
      · have := oldSend t e b h1; have := (SF.range t.n (mem_sendToks h2)).1; omega
      · have := oldSend t e' b' h2; have := (SF.range t.n (mem_sendToks h1)).1; omega
      · rw [(send_unique SF.sorted h1 h2).1]
    · intro t e b h q hq ht
      rw [hR] at hq
      rcases hE _ h with h | h
      · exact M.tcSR t e b h q hq ht
      · have h1 := oldReq q hq; have := (SF.range t.n (mem_sendToks h)).1; rw [ht] at h1; omega
    · rw [hR]; exact M.tcRR
    · rw [hR, show o'.world.sentNewest = o.world.sentNewest by rw [hw]; simp [machineOnly, hs0]]; exact M.n1
    · rw [show o'.world.sentNewest = o.world.sentNewest by rw [hw]; simp [machineOnly, hs0]]; exact M.sent
    · rw [show o'.world.confirms = o.world.confirms by rw [hw]; simp [machineOnly, hcf0]]; exact M.conf

theorem commit_frame (w : HistoryWorld) (t : Token) (plan : Plan Token) :
    ∃ st an x, (∀ q ∈ an, q ∈ w.answered) ∧
      w.commit t plan = { w with stores := st, answered := an, inbox := w.inbox ++ [.committed t x] } := by
  unfold HistoryWorld.commit
  split
  · exact ⟨w.stores, w.answered, _, fun q hq => hq, rfl⟩
  · dsimp only
    (repeat' split) <;> exact ⟨_, _, _, fun q hq => (List.mem_filter.mp hq).1, rfl⟩

theorem keyOf_of_chat? {r : RStore} {server : Server} {o : OneHistory} {k : Nat} {x : HChat}
    (h : ((o.at r).project (oneChats r server)).chat? k = some x) : KeyOf r server k := by
  simp only [HistoryWorld.chat?, OneHistory.project] at h
  have hm := List.mem_of_find?_eq_some h
  have hk := List.find?_some h
  obtain ⟨c, hc, rfl⟩ := List.mem_map.mp hm
  exact ⟨c, hc, by simpa using hk⟩

theorem keyOf_of_serverIn {r : RStore} {server : Server} {o : OneHistory} {k : Nat} {sp : Space} {i : Nat}
    (h : (((o.at r).project (oneChats r server)).serverIn k sp).contains i = true) : KeyOf r server k := by
  unfold HistoryWorld.serverIn HistoryWorld.serverIds at h
  cases hc : ((o.at r).project (oneChats r server)).chat? k with
  | none => rw [hc] at h; simp at h
  | some x => exact keyOf_of_chat? hc

/-- A left channel's refusal. -/
theorem machOk_refused {v : World} {o o' : OneHistory} {r : RStore} {left : List Nat} {d : HChoice}
    (M : MachOk v o r) (h : o.refused left d = some o') : MachOk v o' r := by
  have hm := hmInv_refused M.hm h
  rcases (refused_cases h).2 with ⟨i, q, rfl, hq, he⟩ | ⟨i, q, rfl, hq, he⟩
  · refine M.frame hm ?_ ?_ ?_ ?_ ?_ ?_ ?_ <;> rw [he]
    · intro x hx; exact hx
    · intro x hx; exact List.mem_of_mem_eraseIdx hx
    · exact M.ans
    · intro x hx; exact hx
    · exact M.conf
  · refine M.frame hm ?_ ?_ ?_ ?_ ?_ ?_ ?_ <;> rw [he]
    · intro x hx; exact hx
    · intro x hx; exact hx
    · exact M.ans
    · intro x hx; exact hx
    · intro x hx; exact M.conf x (List.mem_of_mem_eraseIdx hx)

/-- A send: its request of a good entry; its newest proved below its chat's next id. -/
theorem machOk_send {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore} (g : GInv v r)
    (H : HeardOk v o r) (M : MachOk v o r) {o' : OneHistory} (hm : HMInv o'.world) {t : Token} {e : Entry} {b : Bounds}
    (hse : History.Effect.send t e b ∈ o.world.effects) (m : Nat → List Space) {n : Nat}
    (hco : o'.world.core = o.world.core) (hrq : o'.world.requests = o.world.requests ++ [(t, e, b, n)])
    (hsn : o'.world.sentNewest =
      (t, (((o.at r).project (oneChats r v.server)).store e.key.peer).provenIn m e.sp) :: o.world.sentNewest)
    (ha : o'.world.answered = o.world.answered) (hvw : o'.world.viewing = o.world.viewing)
    (he : ∀ x ∈ o'.world.effects, x ∈ o.world.effects) (hcf : o'.world.confirms = o.world.confirms) :
    MachOk v o' r := by
  have ge := M.eff _ hse e rfl
  have hR : ∀ q ∈ o'.world.requests, q ∈ o.world.requests ∨ q = (t, e, b, n) := by
    intro q hq; rw [hrq] at hq; simpa using hq
  refine { hm := hm, alive := fun h => M.alive (by rw [hco] at h; exact h), st := fun s h => M.st s (by rw [hco] at h; exact h),
           eff := fun x hx => M.eff x (he x hx), req := ?_, ans := fun a ha' => M.ans a (by rw [ha] at ha'; exact ha'),
           view := fun x hx => M.view x (by rw [hvw] at hx; exact hx),
           tcSS := fun t e b e' b' h1 h2 => M.tcSS t e b e' b' (he _ h1) (he _ h2), tcSR := ?_, tcRR := ?_, n1 := ?_,
           sent := ?_, conf := fun q hq => M.conf q (by rw [hcf] at hq; exact hq), marks := M.marks }
  · intro q hq
    rcases hR q hq with h | rfl
    · exact M.req q h
    · exact ge
  · intro t' e' b' h q hq ht
    rcases hR q hq with hq | rfl
    · exact M.tcSR t' e' b' (he _ h) q hq ht
    · simp only at ht; subst ht; exact M.tcSS _ e b e' b' hse (he _ h)
  · intro q hq q' hq' ht
    rcases hR q hq with hq | rfl <;> rcases hR q' hq' with hq' | rfl
    · exact M.tcRR q hq q' hq' ht
    · exact (M.tcSR _ _ _ hse q hq ht)
    · exact (M.tcSR _ _ _ hse q' hq' ht.symm).symm
    · rfl
  · intro q hq c hc hk
    rw [hsn]
    by_cases ht : q.1 = t
    · have hpe : q.2.1.key.peer = e.key.peer := by
        rcases hR q hq with hq | rfl
        · exact M.tcSR _ _ _ hse q hq ht
        · rfl
      simp only [List.lookup_cons, ht, beq_self_eq_true, Option.getD_some]
      have hkey : c.chat.peer = e.key.peer := hk.trans hpe
      rw [← hkey, project_store hc]
      obtain ⟨_, _, _, _, _, _, x⟩ := chatCtx hv f g H hc
      exact x.provenInAny_lt m e.sp (M.marks.chat hc)
    · have hne : (q.1 == t) = false := by simpa using ht
      simp only [List.lookup_cons, hne]
      rcases hR q hq with hq | rfl
      · exact M.n1 q hq c hc hk
      · exact absurd rfl ht
  · intro q hq
    rw [hsn] at hq
    rcases List.mem_cons.mp hq with rfl | hq
    · obtain ⟨c, hc, hkey⟩ := ge.1
      refine ⟨c, hc, ?_⟩
      show (((o.at r).project (oneChats r v.server)).store e.key.peer).provenIn m e.sp < c.next
      rw [← hkey, project_store hc]
      obtain ⟨_, _, _, _, _, _, x⟩ := chatCtx hv f g H hc
      exact x.provenInAny_lt m e.sp (M.marks.chat hc)
    · exact M.sent q hq

/-- What a move that adds nothing the machine names leaves: the core, effects, requests and views only fewer; every
record of an entry a record or a request had. -/
structure MFrame (w W : HistoryWorld) : Prop where
  core : W.core = w.core
  eff : ∀ x ∈ W.effects, x ∈ w.effects
  req : ∀ q ∈ W.requests, q ∈ w.requests
  ans : ∀ a ∈ W.answered, (∃ b ∈ w.answered, b.entry = a.entry) ∨ ∃ q ∈ w.requests, q.2.1 = a.entry
  view : ∀ x ∈ W.viewing, x ∈ w.viewing
  sent : W.sentNewest = w.sentNewest
  /-- A confirmation is one `w` had, or one an effect of `w` sent (phase C4f). -/
  conf : ∀ q ∈ W.confirms, q ∈ w.confirms ∨ ∃ x ∈ w.effects, ∃ e, effEntry x = some e ∧ q.2.2.1 = e.key.peer

theorem MFrame.trans {w u W : HistoryWorld} (a : MFrame w u) (b : MFrame u W) : MFrame w W where
  core := b.core.trans a.core
  eff := fun x h => a.eff x (b.eff x h)
  req := fun q h => a.req q (b.req q h)
  ans := fun x h => by
    rcases b.ans x h with ⟨y, hy, he⟩ | ⟨q, hq, he⟩
    · rcases a.ans y hy with ⟨z, hz, he'⟩ | ⟨q, hq, he'⟩
      · exact .inl ⟨z, hz, he'.trans he⟩
      · exact .inr ⟨q, hq, he'.trans he⟩
    · exact .inr ⟨q, a.req q hq, he⟩
  view := fun x h => a.view x (b.view x h)
  sent := b.sent.trans a.sent
  conf := fun q h => by
    rcases b.conf q h with h | ⟨x, hx, e, he, hp⟩
    · exact a.conf q h
    · exact .inr ⟨x, a.eff x hx, e, he, hp⟩

theorem MFrame.ofEq {w W : HistoryWorld} (hc : W.core = w.core) (he : ∀ x ∈ W.effects, x ∈ w.effects)
    (hr : ∀ q ∈ W.requests, q ∈ w.requests) (ha : ∀ a ∈ W.answered, a ∈ w.answered)
    (hv : ∀ x ∈ W.viewing, x ∈ w.viewing) (hs : W.sentNewest = w.sentNewest)
    (hcf : ∀ q ∈ W.confirms, q ∈ w.confirms := by
      intro _ h; first | exact h | exact List.mem_of_mem_eraseIdx h | exact (List.mem_filter.mp h).1) : MFrame w W :=
  ⟨hc, he, hr, fun a h => .inl ⟨a, ha a h, rfl⟩, hv, hs, fun q h => .inl (hcf q h)⟩

theorem MachOk.frameW {v : World} {o : OneHistory} {r : RStore} (M : MachOk v o r) {o' : OneHistory}
    (hm : HMInv o'.world) {W : HistoryWorld} (F : MFrame o.world W) (hw : o'.world = machineOnly W) : MachOk v o' r := by
  refine M.frame hm ?_ ?_ ?_ ?_ ?_ ?_ ?_ <;> rw [hw] <;> simp only [machineOnly]
  · exact F.core
  · exact F.eff
  · exact F.req
  · intro a ha
    rcases F.ans a ha with ⟨b, hb, he⟩ | ⟨q, hq, he⟩
    · rw [← he]; exact M.ans b hb
    · rw [← he]; exact M.req q hq
  · exact F.view
  · exact F.sent
  · intro q hq
    rcases F.conf q hq with h | ⟨x, hx, e, he, hp⟩
    · exact M.conf q h
    · rw [hp]; exact (M.eff x hx e he).1

theorem mframe_setRecord (w : HistoryWorld) {t : Token} {r0 r1 : PageRec} (hr : w.record? t = some r0)
    (he : r1.entry = r0.entry) : MFrame w (w.setRecord r1) where
  core := rfl
  eff := fun _ h => h
  req := fun _ h => h
  ans := fun a ha => by
    rcases setRecord_mem ha with rfl | ha
    · exact .inl ⟨r0, List.mem_of_find?_eq_some hr, he.symm⟩
    · exact .inl ⟨a, ha, rfl⟩
  view := fun _ h => h
  sent := rfl
  conf := fun _ h => .inl h

theorem mframe_refl (w : HistoryWorld) : MFrame w w := MFrame.ofEq rfl (fun _ h => h) (fun _ h => h) (fun _ h => h) (fun _ h => h) rfl

theorem mframe_readCandidates (w : HistoryWorld) (t : Token) (e : Entry) (closed : Nat × Nat) (y : List Nat)
    (content : Option Token) : MFrame w (w.performEffect (.readCandidates t e closed y content)) := by
  simp only [HistoryWorld.performEffect]
  split
  · rename_i r0 hr
    cases content with
    | none => cases hr
    | some c =>
      refine MFrame.trans (u := w.setRecord _) (mframe_setRecord w hr ?_)
        (MFrame.ofEq rfl (fun _ h => h) (fun _ h => h) (fun _ h => h) (fun _ h => h) rfl)
      rfl
  · exact MFrame.ofEq rfl (fun _ h => h) (fun _ h => h) (fun _ h => h) (fun _ h => h) rfl

theorem mframe_confirm (w : HistoryWorld) {i : Nat} {t : Token} {e : Entry} {batch : List Nat} {content : Option Token}
    (hx : w.effects[i]? = some (.confirm t e batch content)) :
    MFrame w ({ w with effects := w.effects.eraseIdx i }.performEffect (.confirm t e batch content)) := by
  have e0 : MFrame w { w with effects := w.effects.eraseIdx i } :=
    MFrame.ofEq rfl (fun _ h => List.mem_of_mem_eraseIdx h) (fun _ h => h) (fun _ h => h) (fun _ h => h) rfl
  have hxm := List.mem_of_getElem? hx
  have new : ∀ q, q = (t, content, e.key.peer, batch) →
      ∃ x ∈ w.effects, ∃ e', effEntry x = some e' ∧ q.2.2.1 = e'.key.peer :=
    fun q hq => ⟨_, hxm, e, rfl, by rw [hq]⟩
  simp only [HistoryWorld.performEffect]
  split
  · rename_i r0 hr
    cases content with
    | none => cases hr
    | some c =>
      have F := e0.trans (mframe_setRecord _ hr (r1 := { r0 with batch, gone := none }) rfl)
      refine ⟨F.core, F.eff, F.req, F.ans, F.view, F.sent, fun q hq => ?_⟩
      rcases List.mem_append.mp hq with h | h
      · exact .inl h
      · exact .inr (new q (List.mem_singleton.mp h))
  · refine ⟨e0.core, e0.eff, e0.req, e0.ans, e0.view, e0.sent, fun q hq => ?_⟩
    rcases List.mem_append.mp hq with h | h
    · exact .inl h
    · exact .inr (new q (List.mem_singleton.mp h))

theorem mframe_commit (w : HistoryWorld) (t : Token) (plan : Plan Token) : MFrame w (w.commit t plan) := by
  obtain ⟨st, an, y, han, he⟩ := commit_frame w t plan
  rw [he]; exact MFrame.ofEq rfl (fun _ h => h) (fun _ h => h) han (fun _ h => h) rfl

theorem mframe_perform {w W : HistoryWorld} {i : Nat} {x : History.Effect Token} (hx : w.effects[i]? = some x)
    (hW : W = { w with effects := w.effects.eraseIdx i }.performEffect x) (hs : ∀ t e b, x ≠ .send t e b) :
    MFrame w W := by
  have e0 : MFrame w { w with effects := w.effects.eraseIdx i } :=
    MFrame.ofEq rfl (fun _ h => List.mem_of_mem_eraseIdx h) (fun _ h => h) (fun _ h => h) (fun _ h => h) rfl
  subst hW
  cases x with
  | send t e b => exact absurd rfl (hs t e b)
  | readCandidates t e closed y content => exact e0.trans (mframe_readCandidates _ t e closed y content)
  | confirm t e batch content => exact mframe_confirm w hx
  | commit t plan => exact e0.trans (mframe_commit _ t plan)
  | startTimer t y => exact e0.trans (MFrame.ofEq rfl (fun _ h => h) (fun _ h => h) (fun _ h => h) (fun _ h => h) rfl)
  | cancel t =>
    exact e0.trans (MFrame.ofEq rfl (fun _ h => h) (fun _ h => (List.mem_filter.mp h).1) (fun _ h => h) (fun _ h => h) rfl)

theorem mframe_answer {w W : HistoryWorld} {i : Nat} (h : w.next (.answer i) = some W) : MFrame w W := by
  simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
  obtain ⟨⟨t, e, b, sg⟩, hq, rfl⟩ := h
  refine ⟨rfl, fun _ h => h, fun _ h => List.mem_of_mem_eraseIdx h, fun a ha => ?_, fun _ h => h, rfl, fun _ h => .inl h⟩
  simp only [List.mem_append, List.mem_singleton] at ha
  rcases ha with ha | rfl
  · exact .inl ⟨a, ha, rfl⟩
  · exact .inr ⟨_, List.mem_of_getElem? (filter_some hq).1, rfl⟩

theorem mframe_fail {w W : HistoryWorld} {i : Nat} (h : w.next (.fail i) = some W) : MFrame w W := by
  simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
  obtain ⟨⟨t, e, b, sg⟩, hq, rfl⟩ := h
  exact MFrame.ofEq rfl (fun _ h => h) (fun _ h => List.mem_of_mem_eraseIdx h) (fun _ h => h) (fun _ h => h) rfl

theorem mframe_confirmAnswer {w W : HistoryWorld} {i : Nat} (h : w.next (.confirmAnswer i) = some W) : MFrame w W := by
  simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
  obtain ⟨⟨t, content, peer, batch⟩, hq, rfl⟩ := h
  dsimp only
  split
  · rename_i r0 hr
    cases content with
    | none => cases hr
    | some c =>
      refine MFrame.trans (u := w.setRecord _) (mframe_setRecord w hr ?_)
        (MFrame.ofEq rfl (fun _ h => h) (fun _ h => h) (fun _ h => h) (fun _ h => h) rfl)
      rfl
  · exact MFrame.ofEq rfl (fun _ h => h) (fun _ h => h) (fun _ h => h) (fun _ h => h) rfl

theorem mframe_confirmFail {w W : HistoryWorld} {i : Nat} (h : w.next (.confirmFail i) = some W) : MFrame w W := by
  simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
  obtain ⟨⟨t, content, peer, batch⟩, hq, rfl⟩ := h
  exact MFrame.ofEq rfl (fun _ h => h) (fun _ h => h) (fun _ h => h) (fun _ h => h) rfl

theorem mframe_fire {w W : HistoryWorld} {i : Nat} (h : w.next (.fire i) = some W) : MFrame w W := by
  simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
  obtain ⟨t, hq, rfl⟩ := h
  exact MFrame.ofEq rfl (fun _ h => h) (fun _ h => h) (fun _ h => h) (fun _ h => h) rfl

theorem mframe_viewOff {w W : HistoryWorld} {peer : Nat} {sp : Space} (h : w.next (.viewOff peer sp) = some W) :
    MFrame w W := by
  simp only [HistoryWorld.next] at h
  split at h
  · cases h; exact MFrame.ofEq rfl (fun _ h => h) (fun _ h => h) (fun _ h => h) (fun _ h => (List.mem_filter.mp h).1) rfl
  · cases h

/-- Every move of history's machine keeps its facts. -/
theorem machOk_hs {v : World} (hv : Reachable v) (f : Fits v.server) {o o' : OneHistory} {r r' : RStore}
    {left : List Nat} {d : HChoice} (g : GInv v r) (H : HeardOk v o r) (M : MachOk v o r)
    (hn : o.next r v.server left d = some (o', r')) (hmk : MarksOk v r') : MachOk v o' r' := by
  obtain ⟨hmach, hjoin, hcase⟩ := oneNext_cases hn
  rcases hcase with ⟨hrf, rfl⟩ | ⟨W, hW, rfl, rfl⟩
  · exact machOk_refused M hrf
  have k := adoptHistories_same r (oneChats r v.server) W
  refine MachOk.congr ?_ k.state k.channelStates hmk
  have hm : HMInv ({ o with world := machineOnly W } : OneHistory).world :=
    hmInv_machineOnly ((hmInv_project (hmInv_at M.hm r) _).next hW)
  have P0 : MFrame o.world ((o.at r).project (oneChats r v.server)) :=
    MFrame.ofEq rfl (fun _ h => h) (fun _ h => h) (fun _ h => h) (fun _ h => h) rfl
  have byFrame : MFrame ((o.at r).project (oneChats r v.server)) W → MachOk v { o with world := machineOnly W } r :=
    fun F => M.frameW hm (P0.trans F) rfl
  cases d with
  | perform i =>
    have hW' := hW
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hW'
    obtain ⟨x, hx, hWx⟩ := hW'
    have hxm : x ∈ o.world.effects := List.mem_of_getElem? hx
    cases x with
    | send t e b =>
      subst hWx
      exact machOk_send hv f g H M hm hxm _ rfl rfl rfl rfl rfl (fun _ h => List.mem_of_mem_eraseIdx h) rfl
    | _ => exact byFrame (mframe_perform hx hWx.symm (fun _ _ _ h => by cases h))
  | answer i => exact byFrame (mframe_answer hW)
  | fail i => exact byFrame (mframe_fail hW)
  | confirmAnswer i => exact byFrame (mframe_confirmAnswer hW)
  | confirmFail i => exact byFrame (mframe_confirmFail hW)
  | fire i => exact byFrame (mframe_fire hW)
  | viewOff peer sp => exact byFrame (mframe_viewOff hW)
  | deliver i =>
    simp only [HistoryWorld.next] at hW
    split at hW
    · rename_i hcs
      obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hW
      have hxm : x ∈ o.world.inbox := List.mem_of_getElem? hx
      obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hcs
      have kind := (M.hm.on s hs).kinds x hxm
      refine M.feed (w0 := { ((o.at r).project (oneChats r v.server)) with inbox := ((o.at r).project (oneChats r v.server)).inbox.eraseIdx i }) (x := x) hm rfl rfl rfl rfl rfl rfl rfl
        (fun src e he => ?_) rfl
      subst he; simp [inItem] at kind
    · cases hW
  | want peer sp =>
    simp only [HistoryWorld.next] at hW
    split at hW
    · rename_i hc
      simp only [Bool.and_eq_true, List.contains_iff_mem] at hc
      have hvw := M.view _ hc.2
      obtain ⟨e, he, hW⟩ := Option.bind_eq_some_iff.mp hW
      split at hW
      · cases hW
      · cases hW
        refine M.feed (w0 := ((o.at r).project (oneChats r v.server))) (x := .wanted .view e) hm rfl rfl rfl rfl rfl rfl rfl (fun src e' hx => ?_) rfl
        cases hx
        unfold HistoryWorld.firstHole at he
        dsimp only at he
        split at he
        · cases he; exact ⟨hvw.1, by simp only [Entry.sp]; exact hvw.2⟩
        · cases he
    · cases hW
  | unwant =>
    simp only [HistoryWorld.next] at hW
    obtain ⟨e, _, rfl⟩ := Option.map_eq_some_iff.mp hW
    exact M.feed (w0 := ((o.at r).project (oneChats r v.server))) hm rfl rfl rfl rfl rfl rfl rfl (fun _ _ hx => by cases hx) rfl
  | validate peer sp =>
    simp only [HistoryWorld.next] at hW
    split at hW
    · rename_i hc
      simp only [Bool.and_eq_true, List.contains_iff_mem] at hc
      have hvw := M.view _ hc.1.2
      obtain ⟨e, he, hW⟩ := Option.bind_eq_some_iff.mp hW
      split at hW
      · cases hW
      · cases hW
        refine M.feed (w0 := ((o.at r).project (oneChats r v.server))) (x := .wanted .validation e) hm rfl rfl rfl rfl rfl rfl rfl (fun src e' hx => ?_) rfl
        cases hx
        unfold HistoryWorld.validationEntryIn at he
        dsimp only at he
        split at he
        · cases he; exact ⟨hvw.1, by simp only [Entry.sp]; exact hvw.2⟩
        · cases he
    · cases hW
  | unvalidate =>
    simp only [HistoryWorld.next] at hW
    obtain ⟨e, _, rfl⟩ := Option.map_eq_some_iff.mp hW
    exact M.feed (w0 := ((o.at r).project (oneChats r v.server))) hm rfl rfl rfl rfl rfl rfl rfl (fun _ _ hx => by cases hx) rfl
  | viewOn peer sp =>
    simp only [HChoice.ofMachine, beq_iff_eq] at hmach
    simp only [HistoryWorld.next] at hW
    split at hW
    · cases hW
    · cases hW
      rename_i hc
      simp only [Bool.or_eq_true, Bool.not_eq_true', not_or, Option.isNone_iff_eq_none] at hc
      obtain ⟨x, hx⟩ := Option.ne_none_iff_exists'.mp hc.1.2
      refine { hm := hm, alive := M.alive, st := M.st, eff := M.eff, req := M.req, ans := M.ans, view := ?_,
               tcSS := M.tcSS, tcSR := M.tcSR, tcRR := M.tcRR, n1 := M.n1, sent := M.sent,
               conf := M.conf, marks := M.marks }
      intro y hy
      simp only [machineOnly, List.mem_cons] at hy
      rcases hy with rfl | hy
      · exact ⟨keyOf_of_chat? hx, hmach⟩
      · exact M.view y hy
  | link peer sp id =>
    simp only [HChoice.ofMachine, beq_iff_eq] at hmach
    simp only [HistoryWorld.next] at hW
    split at hW
    · rename_i hc
      simp only [Bool.and_eq_true] at hc
      have key := keyOf_of_serverIn hc.2
      split at hW
      · cases hW
      · cases hW
        refine M.feed (w0 := ((o.at r).project (oneChats r v.server))) (x := .wanted .opener (((o.at r).project (oneChats r v.server)).linkEntry peer sp id)) hm rfl rfl rfl rfl rfl rfl rfl
          (fun src e' hx => ?_) rfl
        cases hx
        exact ⟨key, by simp only [Entry.sp, HistoryWorld.linkEntry]; exact hmach⟩
    · cases hW
  | unlink =>
    simp only [HistoryWorld.next] at hW
    obtain ⟨e, _, rfl⟩ := Option.map_eq_some_iff.mp hW
    exact M.feed (w0 := ((o.at r).project (oneChats r v.server))) hm rfl rfl rfl rfl rfl rfl rfl (fun _ _ hx => by cases hx) rfl
  | dialogTop peer ns =>
    simp only [HistoryWorld.next] at hW
    obtain ⟨c, _, hW⟩ := Option.bind_eq_some_iff.mp hW
    obtain ⟨top, _, rfl⟩ := Option.map_eq_some_iff.mp hW
    exact byFrame (MFrame.ofEq rfl (fun _ h => h) (fun _ h => h) (fun _ h => h) (fun _ h => h) rfl)
  | seed peer sp =>
    simp only [HistoryWorld.next] at hW
    split at hW
    · cases hW
    · cases hW; exact byFrame (MFrame.ofEq rfl (fun _ h => h) (fun _ h => h) (fun _ h => h) (fun _ h => h) rfl)
  | retag peer id e =>
    simp only [HistoryWorld.next] at hW
    split at hW
    · cases hW; exact byFrame (MFrame.ofEq rfl (fun _ h => h) (fun _ h => h) (fun _ h => h) (fun _ h => h) rfl)
    · cases hW
  | _ => simp [HChoice.ofMachine] at hmach

end Proofs

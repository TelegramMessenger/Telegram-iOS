import Proofs.One.HistMarks

/-!
A retag in the one world (phase C4k): history's machine moves a stored message into more spaces, and the one world's
spaces map takes the message's new spaces. The retag's store write leaves the main history alone (`joinSpaces_mainEq`),
so G and what the app heard deleted carry as for a seed; the page records carry to the new map because no page of the
chat answered in a space the message joins justifies it (the model's guard `OneHistory.joinClear`), no other chat's
server has the id or stores it, and a page holding the id lies in one of its new spaces (`retagOk`). `oneInv_hs`: every
move of history's machine keeps G, what the app heard deleted, the page records and the machine's facts.
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- A record over a spaces map changed at one id only: it holds over the new map when a space the id newly lies in is
its page's only where the page does not justify the id, or where the record's chat neither has the id nor stores it. -/
theorem RecG.respace {log : List LogEntry} {cur mine cl heard : Nat → Prop} {P n : Nat} {c : Bool} {h : HStore}
    {M M' : Nat → List Space} {a : PageRec} (R : RecG log cur mine cl heard P n c h M a) {id : Nat}
    (hM : ∀ i, i ≠ id → M' i = M i)
    (hnew : a.entry.sp ∈ M' id → a.entry.sp ∉ M id → inRange a.justified id = false ∨ (¬ cur id ∧ id ∉ h.stored))
    (hids : id ∈ a.ids → a.entry.sp ∈ M' id) : RecG log cur mine cl heard P n c h M' a := by
  have tr : ∀ i, a.entry.sp ∈ M' i → a.entry.sp ∈ M i ∨
      (i = id ∧ (inRange a.justified id = false ∨ (¬ cur id ∧ id ∉ h.stored))) := by
    intro i hi
    by_cases he : i = id
    · subst he
      by_cases h0 : a.entry.sp ∈ M i
      · exact .inl h0
      · exact .inr ⟨rfl, hnew hi h0⟩
    · exact .inl (hM i he ▸ hi)
  have hwin : PageRec.Shaped a → ∀ i, cur i → a.entry.sp ∈ M' i → inRange a.justified i = true → i < a.next →
      i ∈ a.ids := by
    intro hs i hc hm hr hl
    rcases tr i hm with h0 | ⟨rfl, hx | ⟨hx, _⟩⟩
    · exact R.window hs i hc h0 hr hl
    · rw [hx] at hr; cases hr
    · exact absurd hc hx
  have hcands : a.gaps = 1 → ∀ cs, a.cands = some cs → ∀ i ∈ h.stored, a.entry.sp ∈ M' i → Ghost log cur cl P h i →
      inRange a.justified i = true → i ∈ cs := by
    intro hg cs hcs i hi hm hgh hr
    rcases tr i hm with h0 | ⟨rfl, hx | ⟨_, hx⟩⟩
    · exact R.cands hg cs hcs i hi h0 hgh hr
    · rw [hx] at hr; cases hr
    · exact absurd hi hx
  have hsp : ∀ i ∈ a.ids, a.entry.sp ∈ M' i := by
    intro i hi
    by_cases he : i = id
    · subst he; exact hids hi
    · rw [hM i he]; exact R.spaces i hi
  exact { R with window := hwin, cands := hcands, spaces := hsp }

/-- The spaces map with one id's entry put first. -/
theorem spacesOf_retag (x : RStore) {S : List (Nat × MsgSpaces)} (hS : x.spaces = S) (id : Nat) (e : MsgSpaces)
    (i : Nat) : ({ x with spaces := (id, e) :: S } : RStore).spacesOf i = if i = id then e.spaces else x.spacesOf i := by
  subst hS
  unfold RStore.spacesOf
  by_cases he : i = id
  · subst he; simp [List.lookup]
  · have hb : (i == id) = false := by simpa using he
    simp [List.lookup, hb, he]

/-- A store with its own spaces map put back. -/
theorem withSpaces_eq (x : RStore) {S : List (Nat × MsgSpaces)} (h : x.spaces = S) : ({ x with spaces := S } : RStore) = x := by
  subst h; rfl

theorem GInv.respaces {v : World} {r : RStore} (g : GInv v r) (S : List (Nat × MsgSpaces)) :
    GInv v { r with spaces := S } := ⟨g.1, g.2⟩

theorem HeardOk.respaces {v : World} {o : OneHistory} {r : RStore} (H : HeardOk v o r) (S : List (Nat × MsgSpaces)) :
    HeardOk v o { r with spaces := S } := ⟨H.1, H.2, H.3, H.4⟩

/-- A retag's world. -/
theorem retag_next {w W : HistoryWorld} {peer id : Nat} {e : MsgSpaces} (h : w.next (.retag peer id e) = some W) :
    w.retagOk peer id e = true ∧
      W = { w.writeStore peer ((w.store peer).joinSpaces id (w.joinedBy id e)) with spaces := (id, e) :: w.spaces } := by
  simp only [HistoryWorld.next] at h
  split at h
  · cases h; exact ⟨by assumption, rfl⟩
  · cases h

section
variable {v : World} {o : OneHistory} {r : RStore} {peer id : Nat} {e : MsgSpaces}

/-- What a record of a chat of the projection meets at the retagged id, in a space the id newly lies in: its own chat's
page does not justify the id (`joinClear`), another chat neither has it nor stores it (`retagOk`). -/
theorem retag_side (hok : ((o.at r).project (oneChats r v.server)).retagOk peer id e = true)
    (hj : o.joinClear r v.server (.retag peer id e) = true) {a : PageRec} (ha : a ∈ o.world.answered) {cA : OneChat}
    (hcA : cA ∈ oneChats r v.server) (hk : cA.chat.peer = a.entry.key.peer) {cur : Nat → Prop}
    (hsrv : ∀ i, i ∈ cA.chat.server ↔ cur i) {h : HStore} (hh : a.entry.key.peer ≠ peer → h = cA.history)
    (hin : a.entry.sp ∈ e.spaces) (hout : a.entry.sp ∉ r.spacesOf id) :
    inRange a.justified id = false ∨ (¬ cur id ∧ id ∉ h.stored) := by
  by_cases hp : a.entry.key.peer = peer
  · left
    unfold OneHistory.joinClear at hj
    simp only [Bool.and_eq_true, List.all_eq_true] at hj
    have hx := hj.1.1.1.1 a ha
    have hjb : (((o.at r).world).joinedBy id e).contains a.entry.sp = true := by
      have hout' : ¬ a.entry.sp ∈ ((o.at r).world).spacesOf id := by
        simpa [HistoryWorld.spacesOf, RStore.spacesOf, OneHistory.at] using hout
      simp only [HistoryWorld.joinedBy]
      simpa [List.mem_filter] using And.intro hin hout'
    rw [hp, hjb] at hx
    simpa using hx
  · right
    rw [hh hp]
    unfold HistoryWorld.retagOk at hok
    simp only [Bool.and_eq_true, List.all_eq_true] at hok
    obtain ⟨⟨⟨⟨⟨_, _⟩, _⟩, hch⟩, hst⟩, _⟩ := hok
    have hne : (cA.chat.peer == peer) = false := by simpa [hk] using hp
    refine ⟨fun hc => ?_, fun hs => ?_⟩
    · have := hch cA.chat (by simp only [OneHistory.project]; exact List.mem_map_of_mem hcA)
      rw [hne] at this
      simp only [Bool.false_or, Bool.not_eq_true'] at this
      exact (by simpa using this : id ∉ cA.chat.server) ((hsrv id).mpr hc)
    · have := hst (cA.chat.peer, cA.history)
        (by simp only [OneHistory.project]; exact List.mem_map_of_mem (f := fun c => (c.chat.peer, c.history)) hcA)
      rw [hne] at this
      simp only [Bool.false_or, Bool.not_eq_true'] at this
      exact (by simpa using this : id ∉ cA.history.stored) hs

/-- A page holding the retagged id lies in one of its new spaces (`retagOk`). -/
theorem retag_ids (hok : ((o.at r).project (oneChats r v.server)).retagOk peer id e = true) {a : PageRec}
    (ha : a ∈ o.world.answered) (hi : id ∈ a.ids) : a.entry.sp ∈ e.spaces := by
  unfold HistoryWorld.retagOk at hok
  simp only [Bool.and_eq_true, List.all_eq_true] at hok
  have := hok.2 a ha
  simp only [Bool.or_eq_true, Bool.not_eq_true'] at this
  rcases this with h | h
  · exact absurd hi (by simpa using h)
  · simpa using h

end

/-- G, what the app heard deleted and the page records after a retag. -/
theorem oneInv_retag {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore}
    (g : GInv v r) (H : HeardOk v o r) (M : MachOk v o r) (K : RecordsOk v o r) {peer id : Nat} {e : MsgSpaces}
    {W : HistoryWorld} (hW : ((o.at r).project (oneChats r v.server)).next (.retag peer id e) = some W)
    (hj : o.joinClear r v.server (.retag peer id e) = true) :
    GInv v { r.adoptHistories (oneChats r v.server) W with spaces := W.spaces } ∧
      HeardOk v { o with world := machineOnly W } { r.adoptHistories (oneChats r v.server) W with spaces := W.spaces } ∧
      RecordsOk v { o with world := machineOnly W } { r.adoptHistories (oneChats r v.server) W with spaces := W.spaces } := by
  obtain ⟨hok, rfl⟩ := retag_next hW
  have hok0 := hok
  generalize hw : (o.at r).project (oneChats r v.server) = w at hok ⊢
  have hok' := hok
  unfold HistoryWorld.retagOk at hok'
  simp only [Bool.and_eq_true] at hok'
  obtain ⟨⟨⟨⟨⟨hsid, _⟩, _⟩, _⟩, _⟩, _⟩ := hok'
  have hsome : (w.chat? peer).isSome = true := by
    cases hc : w.chat? peer with
    | none => simp [HistoryWorld.serverIds, hc] at hsid
    | some _ => rfl
  obtain ⟨x0, hx0⟩ := Option.isSome_iff_exists.mp hsome
  rw [← hw] at hx0
  obtain ⟨c0, hc0, _, hpk⟩ := chat?_oneChat hx0
  have hs0 := project_store (o := o) hc0
  have E := joinSpaces_mainEq w c0.history id e
  generalize hW0 : w.writeStore peer ((w.store peer).joinSpaces id (w.joinedBy id e)) = W0
  have B : OneWrite v o r W0 c0 (c0.history.joinSpaces id (w.joinedBy id e)).raised := by
    subst hW0
    refine ⟨hc0, ?_, fun d hd hne => ?_, fun x => ?_, fun _ i hi => ?_⟩
    · rw [HistoryWorld.writeStore, ← hpk, store_setStore_same, ← hw, hs0]
    · have hne' : d.chat.peer ≠ peer := fun h => hne (oneChats_uniq hd hc0 (h.trans hpk.symm))
      rw [HistoryWorld.writeStore, store_setStore_other _ _ hne', ← hw]; exact project_store (o := o) hd
    · refine ⟨ChatG.raised (ChatOk.congr x.g E), fun _ => False,
        ⟨fun i hi h0 => ?_, fun i _ hi => ?_, fun i _ _ hu hnu _ => ?_, fun hs => ?_⟩, fun _ _ _ hs _ _ => hs.elim⟩
      · rw [raised_stored, E.stored] at hi; exact absurd hi h0
      · rw [raised_stored, E.stored]; exact hi
      · rw [raised_unverified, E.unverified] at hnu; exact absurd hu hnu
      · rw [← E.synced]; exact raised_synced_none hs
    · rw [raised_unverified, E.unverified] at hi; exact hi
  have hadopt : r.adoptHistories (oneChats r v.server) { W0 with spaces := (id, e) :: w.spaces } =
      r.adoptHistories (oneChats r v.server) W0 := by
    unfold RStore.adoptHistories; rfl
  have hwsp : w.spaces = r.spaces := by rw [← hw]; rfl
  have hans : ({ o with world := machineOnly { W0 with spaces := (id, e) :: w.spaces } } : OneHistory).world.answered =
      o.world.answered := by
    rw [← hW0, ← hw]; rfl
  have sub : ∀ a ∈ ({ o with world := machineOnly { W0 with spaces := (id, e) :: w.spaces } } : OneHistory).world.answered,
      a ∈ o.world.answered := fun a h => hans ▸ h
  have g1 := gInv_write hv f g H B
  have H1 := heardOk_write (o := o) (o' := { o with world := machineOnly { W0 with spaces := (id, e) :: w.spaces } })
    rfl sub hv f g H B
  rw [hadopt]
  refine ⟨g1.respaces _, H1.respaces _, ⟨fun a ha => ?_, fun hs => ?_⟩⟩
  rotate_left
  · show _ = []; rw [hans]; exact K.started hs
  have ha' := sub a ha
  have K1 := recordOk_write (o := o) (o' := { o with world := machineOnly { W0 with spaces := (id, e) :: w.spaces } })
    rfl hv f g H B (K.each a ha')
  have hS : (r.adoptHistories (oneChats r v.server) W0).spaces = w.spaces := (adoptHistories_spaces ..).trans hwsp.symm
  have hM : ∀ i, i ≠ id →
      ({ r.adoptHistories (oneChats r v.server) W0 with spaces := (id, e) :: w.spaces } : RStore).spacesOf i =
        (r.adoptHistories (oneChats r v.server) W0).spacesOf i := fun i hi => by
    rw [spacesOf_retag _ hS, if_neg hi]
  have hMid : ({ r.adoptHistories (oneChats r v.server) W0 with spaces := (id, e) :: w.spaces } : RStore).spacesOf id =
      e.spaces := by rw [spacesOf_retag _ hS, if_pos rfl]
  have hMold : (r.adoptHistories (oneChats r v.server) W0).spacesOf id = r.spacesOf id :=
    congrFun (RStore.spacesOf_congr (adoptHistories_spaces ..)) id
  have hkey : ∀ q : PeerId, q = c0.peer → histKey q = peer := fun q hq => by
    rw [hq, ← oneChat_key hc0, hpk]
  obtain ⟨⟨cA, hcA, hkA⟩, _⟩ := M.ans a ha'
  rcases K1 with ⟨p, hp, hk, R⟩ | ⟨cs, hcs, hk, R⟩
  · refine .inl ⟨p, hp, hk, ?_⟩
    unfold AcctRec at R ⊢
    rcases oneChats_cases hcA with ⟨_, p', hp', rfl⟩ | ⟨ch, _, _, rfl⟩
    · have : p' = p := toPeerId_inj (shape_chat_not_self hp') (shape_chat_not_self hp) (histKey_inj (hkA.trans hk))
      subst this
      have hnc := account_notChannel hp'
      have hh : a.entry.key.peer ≠ peer → ((r.adoptHistories (oneChats r v.server) W0).chat p'.toPeerId).history =
          (accountChat r v.server p').history := by
        intro hne
        rw [← histOf_notChannel _ hnc]
        rcases B.histOf p'.toPeerId with h | ⟨hq, _⟩
        · rw [h, histOf_notChannel _ hnc]; rfl
        · exact absurd (hk.trans (hkey _ hq)) hne
      exact R.respace hM
        (fun hin hout => retag_side (hw ▸ hok) hj ha' hcA hkA (chatCtx_account hv f g H hp').srv hh
          (hMid ▸ hin) (hMold ▸ hout))
        (fun hi => hMid ▸ retag_ids (hw ▸ hok) ha' hi)
    · exact absurd (hk.symm.trans hkA.symm) (accountKey_ne hp ch)
  · refine .inr ⟨cs, hcs, hk, ?_⟩
    unfold ChanRec at R ⊢
    rcases oneChats_cases hcA with ⟨_, p', hp', rfl⟩ | ⟨ch, _, _, rfl⟩
    · exact absurd (hkA.trans hk) (accountKey_ne hp' cs.id)
    · have : ch = cs.id := channelKey_inj (hkA.trans hk)
      subst this
      have hh : a.entry.key.peer ≠ peer → ((r.adoptHistories (oneChats r v.server) W0).channel cs.id).history =
          (channelChat r v.server cs.id).history := by
        intro hne
        show _root_.Proofs.histOf _ (.channel ⟨cs.id⟩) = _
        rcases B.histOf (.channel ⟨cs.id⟩) with h | ⟨hq, _⟩
        · rw [h]; rfl
        · exact absurd (hk.trans (hkey _ hq)) hne
      exact R.respace hM
        (fun hin hout => retag_side (hw ▸ hok) hj ha' hcA hkA (chatCtx_channel hv f g H hcs).srv hh
          (hMid ▸ hin) (hMold ▸ hout))
        (fun hi => hMid ▸ retag_ids (hw ▸ hok) ha' hi)

/-- G, what the app heard deleted, the page records and the machine's facts, after a move of history's machine. -/
theorem oneInv_hs {v : World} (hv : Reachable v) (f : Fits v.server) {o o' : OneHistory} {r r' : RStore}
    {left : List Nat} {d : HChoice} (g : GInv v r) (H : HeardOk v o r) (M : MachOk v o r) (K : RecordsOk v o r)
    (hn : o.next r v.server left d = some (o', r')) :
    GInv v r' ∧ HeardOk v o' r' ∧ RecordsOk v o' r' ∧ MachOk v o' r' := by
  have M' := machOk_hs hv f g H M hn (marksOk_hs hv f g H M K hn)
  obtain ⟨hmach, hjoin, hcase⟩ := oneNext_cases hn
  rcases hcase with ⟨hrf, rfl⟩ | ⟨W, hW, rfl, rfl⟩
  · obtain ⟨hh, hc⟩ := refused_cases hrf
    have hsub : ∀ a ∈ o'.world.answered, a ∈ o.world.answered := fun a ha => by
      rcases hc with ⟨i, q, _, _, he⟩ | ⟨i, q, _, _, he⟩ <;> rw [he] at ha <;> exact ha
    exact ⟨g, H.congr hh hsub, recordsOk_sub K hh hsub, M'⟩
  by_cases hr : ∃ peer id e, d = .retag peer id e
  · obtain ⟨peer, id, e, rfl⟩ := hr
    obtain ⟨h1, h2, h3⟩ := oneInv_retag hv f g H M K hW hjoin
    exact ⟨h1, h2, h3, M'⟩
  · have hnr : ∀ peer id e, d ≠ .retag peer id e := fun peer id e he => hr ⟨peer, id, e, he⟩
    obtain ⟨hsp, h1, h2, h3⟩ := oneInv_plain hv f g H M K hW hmach hnr
    rw [hsp, withSpaces_eq _ (adoptHistories_spaces ..)] at M'
    rw [hsp, withSpaces_eq _ (adoptHistories_spaces ..)]
    exact ⟨h1, h2, h3, M'⟩

end Proofs

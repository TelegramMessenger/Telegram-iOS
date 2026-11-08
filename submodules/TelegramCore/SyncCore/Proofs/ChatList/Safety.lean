import Proofs.ChatList.Order

/-!
The chat list's safety (M4 Task 3, Review Focus 1, 2, 5):

- `cl_step_main`: a chat-list step leaves the M3 world as it was: no chat-list write moves a channel's state, a message
  or the account's state (decision 3's first ruling: a page's channel pts are the channel machine's).
- `commit_guarded`: a page's commit over a hole the store no longer has writes nothing (the second ruling, D-f).
- `ext_leaves_chatList`: the notification extension's steps leave the chat list as it was.
- `main_reachable`: the combined world's M3 part is reachable in the M3 world, so every M3 theorem holds of it.
- `covered_always`: every dialog is listed or below a store hole (spec 7's chat-list clause for the pages loaded), kept
  through pages answered before a move or a reset and committed after it (`PageOk`).
-/

namespace Model

open SyncCore SyncCore.ChatList

/-- Every dialog listed by the store or below one of its holes. -/
def CoveredBy (dialogs : List ClDialog) (s : ChatListStore) : Prop :=
  ∀ d ∈ dialogs, s.lists d.peer = true ∨ ∃ h ∈ s.holes, h.covers d.key = true

/-- A page answered for hole `h` is still right for the dialogs now: each dialog below `h` is listed by the message
domain, or is the page's dialog, or is below it. -/
def PageOk (dialogs : List ClDialog) (listed : List Nat) (h : HoleIndex) (page : Page) : Prop :=
  ∀ d ∈ dialogs, h.covers d.key = true → listed.contains d.peer = true ∨
    ∃ p, page = some p ∧ (d = p ∨ p.key.above d.key = true)

structure ClInv (w : ChatListWorld) : Prop where
  wf : ClDialog.wellFormed w.dialogs
  answered : ∀ e ∈ w.answered, PageOk w.dialogs w.store.listed e.2.1.index e.2.2
  covered : CoveredBy w.dialogs w.store

theorem covered_iff (w : ChatListWorld) : ChatListCovered w ↔ CoveredBy w.dialogs w.store := Iff.rfl

/-! ### The page and its write -/

theorem pageOf_ok {w : ChatListWorld} (hwf : ClDialog.wellFormed w.dialogs) (h : HoleIndex) :
    PageOk w.dialogs w.store.listed h (w.pageOf h) := by
  intro d hd hc
  obtain ⟨r, hr, hdr⟩ := highestDialog_spec (p := fun d => h.covers d.key) hwf.1 hwf.2 d hd hc
  exact Or.inr ⟨r, hr, hdr⟩

theorem covers_top (k : HoleIndex) : ChatList.topIndex.covers k = true := by
  simp [HoleIndex.covers]

theorem lists_write (s : ChatListStore) (h : HoleIndex) (page : Page) (peer : Nat) (hl : s.lists peer = true) :
    (s.write h page).lists peer = true := by
  unfold ChatListStore.write ChatListStore.lists at *
  simp only [Bool.or_eq_true, List.contains_iff_mem] at hl
  cases page <;> simp only [Bool.or_eq_true, List.contains_iff_mem, List.mem_append, List.mem_singleton] <;>
    rcases hl with h | h <;> simp [h]

theorem listed_write (s : ChatListStore) (h : HoleIndex) (page : Page) : (s.write h page).listed = s.listed := by
  unfold ChatListStore.write; cases page <;> rfl

theorem mem_erase_of_ne {l : List HoleIndex} {a b : HoleIndex} (hm : a ∈ l) (hne : a ≠ b) : a ∈ l.erase b :=
  (List.mem_erase_of_ne hne).mpr hm

/-- The write over a hole the store has keeps every dialog covered, given a page right for it. -/
theorem covered_write {dialogs : List ClDialog} {s : ChatListStore} {h : HoleIndex} {page : Page}
    (hc : CoveredBy dialogs s) (hp : PageOk dialogs s.listed h page) : CoveredBy dialogs (s.write h page) := by
  intro d hd
  rcases hc d hd with hl | ⟨h', hh', hcov⟩
  · exact Or.inl (lists_write s h page d.peer hl)
  · by_cases heq : h' = h
    · subst heq
      rcases hp d hd hcov with hl | ⟨p, rfl, hdp⟩
      · left; unfold ChatListStore.lists; simp only [listed_write, Bool.or_eq_true]; exact Or.inr hl
      · rcases hdp with rfl | habove
        · left; simp [ChatListStore.write, ChatListStore.lists, List.contains_append]
        · right
          refine ⟨p.key, by simp [ChatListStore.write], ?_⟩
          simp [HoleIndex.covers, habove]
    · right
      refine ⟨h', ?_, hcov⟩
      unfold ChatListStore.write
      cases page <;> simp [mem_erase_of_ne hh' heq]

/-! ### The steps -/

theorem feed_fields (w : ChatListWorld) (i : ChatList.Input Token) :
    (w.feed i).dialogs = w.dialogs ∧ (w.feed i).store = w.store ∧ (w.feed i).answered = w.answered ∧
      (w.feed i).nextDate = w.nextDate := by
  unfold ChatListWorld.feed; split <;> exact ⟨rfl, rfl, rfl, rfl⟩

theorem ClInv.congr {w w' : ChatListWorld} (hi : ClInv w) (hd : w'.dialogs = w.dialogs) (hs : w'.store = w.store)
    (ha : ∀ e ∈ w'.answered, e ∈ w.answered) : ClInv w' :=
  { wf := hd ▸ hi.wf
    answered := fun e he => hd ▸ hs ▸ hi.answered e (ha e he)
    covered := hd ▸ hs ▸ hi.covered }

theorem ClInv.feed {w : ChatListWorld} (hi : ClInv w) (i : ChatList.Input Token) : ClInv (w.feed i) := by
  obtain ⟨h1, h2, h3, _⟩ := feed_fields w i
  exact hi.congr h1 h2 (fun e he => h3 ▸ he)

theorem ClInv.performEffect {w : ChatListWorld} (hi : ClInv w) (e : ChatList.Effect Token) : ClInv (w.performEffect e) := by
  cases e with
  | send token hole => exact hi.congr rfl rfl (fun e he => he)
  | startTimer token millis => exact hi.congr rfl rfl (fun e he => he)
  | cancel token => exact hi.congr rfl rfl (fun e he => (List.mem_filter.mp he).1)
  | commit token plan =>
    cases hc : plan.content with
    | none =>
      simp only [ChatListWorld.performEffect, hc]
      exact hi.congr rfl rfl (fun e he => he)
    | some t =>
      simp only [ChatListWorld.performEffect, hc]
      cases hf : w.answered.find? (·.1 == t) with
      | none => exact hi.congr rfl rfl (fun e he => (List.mem_filter.mp he).1)
      | some entry =>
        obtain ⟨t', hole, page⟩ := entry
        have hpo := hi.answered _ (List.mem_of_find?_eq_some hf)
        simp only
        split
        · rename_i hg
          have hidx : hole.index = plan.hole.index := by
            have := (Bool.and_eq_true .. ▸ hg).1; simp only [beq_iff_eq] at this; rw [this]
          refine { wf := hi.wf, answered := ?_, covered := ?_ }
          · intro x hx; simp only [listed_write]; exact hi.answered x (List.mem_filter.mp hx).1
          · exact covered_write hi.covered (hidx ▸ hpo)
        · exact hi.congr rfl rfl (fun e he => (List.mem_filter.mp he).1)

theorem ClInv.moved {w : ChatListWorld} (hi : ClInv w) (peer : Nat) : ClInv (w.moved peer) := by
  have hmap : ∀ d ∈ (w.moved peer).dialogs, d.peer = peer ∨ d ∈ w.dialogs := by
    intro d hd
    simp only [ChatListWorld.moved, List.mem_map] at hd
    obtain ⟨d0, hd0, rfl⟩ := hd
    split
    · rename_i h; left; simpa [ClDialog.movedTo] using h
    · right; exact hd0
  have hlisted : (w.moved peer).store.listed = w.store.listed ++ [peer] := rfl
  have hlist : ∀ q, w.store.listed.contains q = true → (w.moved peer).store.listed.contains q = true := by
    intro q hq; rw [hlisted]; simp only [List.contains_append, Bool.or_eq_true]; exact Or.inl hq
  have hself : (w.moved peer).store.listed.contains peer = true := by rw [hlisted]; simp [List.contains_append]
  -- A moved-to dialog is the old one when its peer is not `peer`.
  have hsame : ∀ d ∈ (w.moved peer).dialogs, d.peer ≠ peer → d ∈ w.dialogs := fun d hd hne =>
    (hmap d hd).resolve_left hne
  refine { wf := ?_, answered := ?_, covered := ?_ }
  · constructor
    · have : (w.moved peer).dialogs.map (·.peer) = w.dialogs.map (·.peer) := by
        simp only [ChatListWorld.moved, List.map_map]
        congr 1; funext d; simp only [Function.comp]; split <;> rfl
      rw [this]; exact hi.wf.1
    · intro d hd
      simp only [ChatListWorld.moved, List.mem_map] at hd
      obtain ⟨d0, hd0, rfl⟩ := hd
      split
      · rfl
      · exact hi.wf.2 d0 hd0
  · intro x hx d hd hc
    by_cases hp : d.peer = peer
    · exact Or.inl (hp ▸ hself)
    · rcases hi.answered x hx d (hsame d hd hp) hc with hl | hr
      · exact Or.inl (hlist _ hl)
      · exact Or.inr hr
  · intro d hd
    by_cases hp : d.peer = peer
    · left; unfold ChatListStore.lists; rw [hp]; simp only [Bool.or_eq_true]; exact Or.inr hself
    · rcases hi.covered d (hsame d hd hp) with hl | hr
      · left
        unfold ChatListStore.lists at hl ⊢
        simp only [Bool.or_eq_true] at hl ⊢
        rcases hl with h | h
        · exact Or.inl h
        · exact Or.inr (hlist _ h)
      · exact Or.inr hr

theorem ClInv.next {w w' : ChatListWorld} (hi : ClInv w) {c : ClChoice} (h : w.next c = some w') : ClInv w' := by
  cases c with
  | perform i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    exact (hi.congr rfl rfl (fun e he => he) : ClInv { w with effects := w.effects.eraseIdx i }).performEffect e
  | answer i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, _, rfl⟩ := h
    refine { wf := hi.wf, answered := ?_, covered := hi.covered }
    intro x hx
    simp only [List.mem_append, List.mem_singleton] at hx
    rcases hx with hx | rfl
    · exact hi.answered x hx
    · exact pageOf_ok hi.wf _
  | fail i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, _, rfl⟩ := h
    exact hi.congr rfl rfl (fun e he => he)
  | deliver i =>
    simp only [ChatListWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨input, _, rfl⟩ := h
      have base : ClInv { w with inbox := w.inbox.eraseIdx i } := hi.congr rfl rfl (fun e he => he)
      exact base.feed _
    · simp at h
  | fire i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, _, rfl⟩ := h
    exact hi.congr rfl rfl (fun e he => he)
  | want =>
    simp only [ChatListWorld.next] at h
    split at h
    · split at h
      · cases h; exact hi.feed _
      · simp at h
    · simp at h
  | unwant =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    exact hi.feed _
  | viewOn =>
    simp only [ChatListWorld.next] at h
    split at h
    · simp at h
    · cases h; exact hi.congr rfl rfl (fun e he => he)
  | viewOff =>
    simp only [ChatListWorld.next] at h
    split at h
    · cases h; exact hi.congr rfl rfl (fun e he => he)
    · simp at h
  | move peer =>
    simp only [ChatListWorld.next] at h
    split at h
    · cases h; exact hi.moved peer
    · simp at h

theorem ClInv.killed {w : ChatListWorld} (hi : ClInv w) : ClInv w.killed :=
  hi.congr rfl rfl (fun e he => by simp [ChatListWorld.killed] at he)

theorem ClInv.launched {w : ChatListWorld} (hi : ClInv w) : ClInv w.launched :=
  hi.congr rfl rfl (fun e he => he)

theorem ClInv.resetHoles {w : ChatListWorld} (hi : ClInv w) : ClInv w.resetHoles :=
  { wf := hi.wf, answered := hi.answered,
    covered := fun _ _ => Or.inr ⟨ChatList.topIndex, by simp [ChatListWorld.resetHoles], covers_top _⟩ }

/-- The top hole's fill keeps the invariant: the page is right for the hole it writes. -/
theorem ClInv.fillTop {w : ChatListWorld} (hi : ClInv w) : ClInv w.fillTop := by
  unfold ChatListWorld.fillTop
  split
  · rename_i h _
    exact { wf := hi.wf, answered := fun x hx => by simp only [listed_write]; exact hi.answered x hx,
            covered := covered_write hi.covered (pageOf_ok hi.wf h) }
  · exact hi

theorem ClInv.fillTopTimes {w : ChatListWorld} (hi : ClInv w) : ∀ n, ClInv (w.fillTopTimes n)
  | 0 => hi
  | n + 1 => (hi.fillTopTimes n).fillTop

/-- Closing a hole nothing is below is that hole's fill. -/
theorem ClInv.closeIfComplete {w : ChatListWorld} (hi : ClInv w) : ClInv w.closeIfComplete := by
  unfold ChatListWorld.closeIfComplete
  split
  · split
    · exact hi.fillTop
    · exact hi
  · exact hi

/-- The reset's write with its page (M8a, both reset kinds). -/
theorem ClInv.resetToPage {w : ChatListWorld} (hi : ClInv w) (page : Nat) : ClInv (w.resetToPage page) :=
  (hi.resetHoles.fillTopTimes page).closeIfComplete

theorem ClInv.afterMain {w : ChatListWorld} (hi : ClInv w) (main : World) (c : Choice) : ClInv (w.afterMain main c) := by
  unfold ChatListWorld.afterMain
  split
  · exact hi.killed
  · split
    · exact hi.launched
    · exact hi
  · split
    · exact hi.resetToPage _
    · exact hi
  · split
    · exact (hi.resetToPage _).launched
    · exact hi
  · exact hi

/-! ### The combined world -/

theorem cl_step_main {w w' : CWorld} {c : ClChoice} (h : w.next (.cl c) = some w') : w'.main = w.main := by
  simp only [CWorld.next, Option.map_eq_some_iff] at h
  obtain ⟨cl, _, rfl⟩ := h; rfl

theorem commit_guarded (w : ChatListWorld) (token : Token) (plan : ChatList.Plan Token)
    (hg : w.store.holes.contains plan.hole.index = false) : (w.performEffect (.commit token plan)).store = w.store := by
  have hn : plan.hole.index ∉ w.store.holes := by simpa using hg
  cases hc : plan.content with
  | none => simp [ChatListWorld.performEffect, hc]
  | some t =>
    cases hf : w.answered.find? (·.1 == t) with
    | none => simp [ChatListWorld.performEffect, hc, hf]
    | some entry => obtain ⟨_, _, _⟩ := entry; simp [ChatListWorld.performEffect, hc, hf, hn]

theorem ext_leaves_chatList (w : World) (cl : ChatListWorld) :
    ∀ c ∈ [Choice.extLaunch, .extKill], cl.afterMain w c = cl := by
  intro c hc; simp at hc; rcases hc with rfl | rfl <;> rfl

theorem ext_choice_leaves_chatList (w : World) (cl : ChatListWorld) (i : Nat) :
    cl.afterMain w (.extPerform i) = cl ∧ cl.afterMain w (.extAnswer i) = cl ∧ cl.afterMain w (.extFail i) = cl ∧
      cl.afterMain w (.extDeliver i) = cl ∧ cl.afterMain w (.extFire i) = cl := ⟨rfl, rfl, rfl, rfl, rfl⟩

theorem main_reachable {w : CWorld} (h : CReachable w) : Reachable w.main := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit dialogs nextDate hn hd hc _ _ =>
    exact Reachable.initial shape baseDate limits policy ptsTotalLimit hn hd hc
  | fresh shape baseDate limits policy ptsTotalLimit resetPage dialogs nextDate hn hd hc _ _ =>
    exact Reachable.fresh shape baseDate limits policy ptsTotalLimit resetPage hn hd hc
  | step _ hs ih =>
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [CWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, hm, rfl⟩ := hc
      exact Reachable.step ih (Step.next c hm)
    | cl c => rw [cl_step_main hc]; exact ih

theorem clInv_always {w : CWorld} (h : CReachable w) : ClInv w.cl := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit dialogs nextDate _ _ _ hwf _ =>
    exact { wf := hwf, answered := fun _ he => by simp at he,
            covered := fun d _ => Or.inr ⟨ChatList.topIndex, by simp, covers_top _⟩ }
  | fresh shape baseDate limits policy ptsTotalLimit resetPage dialogs nextDate _ _ _ hwf _ =>
    exact { wf := hwf, answered := fun _ he => by simp at he,
            covered := fun d _ => Or.inr ⟨ChatList.topIndex, by simp, covers_top _⟩ }
  | step _ hs ih =>
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [CWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, _, rfl⟩ := hc
      exact ih.afterMain _ c
    | cl c =>
      simp only [CWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨cl, hcl, rfl⟩ := hc
      exact ih.next hcl

/-- Spec 7's chat-list clause: every dialog is listed or below a store hole, always. -/
theorem covered_always {w : CWorld} (h : CReachable w) : ChatListCovered w.cl := (clInv_always h).covered

end Model

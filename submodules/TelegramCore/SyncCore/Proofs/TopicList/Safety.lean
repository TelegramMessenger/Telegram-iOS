import Proofs.TopicList.Machine
import Proofs.TopicList.Order
import Proofs.ChatList.Link

/-!
The topic lists' safety (M5c Task 3), mirroring M4's chat-list safety:

- `tl_step_main`: a topic-list step leaves the M3 world as it was.
- `tl_commit_guarded`: a page's commit over a boundary the store no longer has writes nothing (`commit_guarded` is
  M4's name, taken in the proofs' one environment).
- `ext_leaves_topicList`, `ext_choice_leaves_topicList`: the notification extension's steps leave the topic lists as
  they were.
- `tl_main_reachable`: the combined world's M3 part is reachable in the M3 world, so every M3 theorem holds of it.
- `removed_deleted_always`: a commit removes only topics the server deleted.
- `removes_only_deleted`: a topic-list step never drops a stored topic the server still has (the account reset is an M3
  step and wipes the store by design).
- `read_never_lowered`: a topic-list step never lowers a stored topic's read id.

The invariant `TlInv` (`tlInv_always`): server topics well formed and none of them deleted; a confirmation's answer
and a commit's removals name only deleted threads; the store holds each (peer, thread) once; nothing is pending while
the core is down; and while it runs, `TlOn`: each request token is issued once (`step_good`: the machine issues tokens
from `nextToken` up), so a confirmation and the commit it makes never name their page's own thread (a page's write
removes, then merges its topic: removing the page's thread would put the page's read id in place of a higher stored
one). The topic lists' core runs exactly when the app's does (`TInv.link`). Coverage (`tl_covered_always`) is in
`Coverage.lean`.
-/

namespace Model

open SyncCore SyncCore.TopicList

/-! ### The store's operations -/

theorem find_setBoundary (s : TopicListStore) (peer : Nat) (b : TlBoundary) (p q : Nat) :
    (s.setBoundary peer b).find p q = s.find p q := rfl

theorem find_of_mem {s : TopicListStore} (hn : (tlPairs s.topics).Nodup) {t : TlTopic} (ht : t ∈ s.topics) :
    s.find t.peer t.thread = some t := by
  unfold TopicListStore.find
  generalize s.topics = l at hn ht
  induction l with
  | nil => simp at ht
  | cons a rest ih =>
    simp only [tlPairs, List.map_cons, List.nodup_cons] at hn
    rcases List.mem_cons.mp ht with rfl | hr
    · simp
    · have hne : ¬ (a.peer = t.peer ∧ a.thread = t.thread) := fun ⟨h1, h2⟩ =>
        hn.1 (List.mem_map.mpr ⟨t, hr, by rw [h1, h2]⟩)
      rw [List.find?_cons_of_neg (by simpa using hne)]
      exact ih hn.2 hr

theorem tlPairs_map {l : List TlTopic} {f : TlTopic → TlTopic}
    (hf : ∀ u ∈ l, (f u).peer = u.peer ∧ (f u).thread = u.thread) : tlPairs (l.map f) = tlPairs l := by
  simp only [tlPairs, List.map_map]
  apply List.map_congr_left
  intro u hu; simp only [Function.comp, (hf u hu).1, (hf u hu).2]

theorem nodup_merge {s : TopicListStore} (hn : (tlPairs s.topics).Nodup) (t : TlTopic) :
    (tlPairs (s.merge t).topics).Nodup := by
  unfold TopicListStore.merge
  split
  · simp only
    rw [tlPairs_map]
    · exact hn
    · intro u _
      split
      · rename_i h; simp only [Bool.and_eq_true, beq_iff_eq] at h; exact ⟨h.1.symm, h.2.symm⟩
      · exact ⟨rfl, rfl⟩
  · rename_i hf
    unfold TopicListStore.find at hf
    simp only [tlPairs, List.map_append, List.map_cons, List.map_nil]
    refine List.nodup_append.mpr ⟨hn, by simp, ?_⟩
    intro a ha b hb
    simp only [List.mem_singleton] at hb; subst hb
    obtain ⟨u, hu, rfl⟩ := List.mem_map.mp ha
    have := List.find?_eq_none.mp hf u hu
    simp only [Bool.and_eq_true, beq_iff_eq, not_and] at this
    intro heq; simp only [Prod.mk.injEq] at heq; exact this heq.1 heq.2

theorem nodup_remove {s : TopicListStore} (hn : (tlPairs s.topics).Nodup) (peer : Nat) (threads : List Nat) :
    (tlPairs (s.remove peer threads).topics).Nodup :=
  hn.sublist (List.filter_sublist.map _)

theorem nodup_write {s : TopicListStore} (hn : (tlPairs s.topics).Nodup) (h : Hole) (page : TlPage)
    (removed : List Nat) : (tlPairs (s.write h page removed).topics).Nodup := by
  unfold TopicListStore.write
  cases page with
  | none => exact nodup_remove hn _ _
  | some t => exact nodup_merge (nodup_remove hn _ _) t

/-- A merge rewrites only records of the merged thread, into records of the same thread. -/
theorem merge_pred (t : TlTopic) (r : Nat) (p q : Nat) :
    ((fun x : TlTopic => x.peer == p && x.thread == q) ∘ fun u : TlTopic =>
      if u.peer == t.peer && u.thread == t.thread then { t with readId := r } else u) =
      fun x => x.peer == p && x.thread == q := by
  funext x; simp only [Function.comp]
  split
  · rename_i h; simp only [Bool.and_eq_true, beq_iff_eq] at h; simp [h.1, h.2]
  · rfl

/-- A merge keeps every stored thread, its read id never lowered. -/
theorem find_merge {s : TopicListStore} {p q : Nat} {u : TlTopic} (hu : s.find p q = some u) (t : TlTopic) :
    ∃ u', (s.merge t).find p q = some u' ∧ u.readId ≤ u'.readId := by
  unfold TopicListStore.merge
  split
  · rename_i old hold
    unfold TopicListStore.find at hu ⊢
    simp only
    rw [List.find?_map, merge_pred, hu]
    simp only [Option.map_some, Option.some.injEq, exists_eq_left']
    split
    · rename_i h
      have hm := List.find?_some hu
      simp only [Bool.and_eq_true, beq_iff_eq] at h hm
      have : old = u := by
        unfold TopicListStore.find at hold
        rw [← h.1, ← h.2, hm.1, hm.2] at hold
        rw [hu] at hold; exact (Option.some.inj hold).symm
      subst this
      exact Nat.le_max_left _ _
    · exact Nat.le_refl _
  · refine ⟨u, ?_, Nat.le_refl _⟩
    unfold TopicListStore.find at hu ⊢
    simp only [List.find?_append, hu, Option.some_or]

/-- A merge of another thread finds nothing new. -/
theorem find_merge_none {s : TopicListStore} {p q : Nat} (hu : s.find p q = none) (t : TlTopic)
    (ht : ¬ (t.peer = p ∧ t.thread = q)) : (s.merge t).find p q = none := by
  unfold TopicListStore.merge
  split
  · unfold TopicListStore.find at hu ⊢
    simp only
    rw [List.find?_map, merge_pred, hu]; rfl
  · unfold TopicListStore.find at hu ⊢
    simp only [List.find?_append, hu, Option.none_or, List.find?_cons, List.find?_nil]
    split
    · rename_i h; simp only [Bool.and_eq_true, beq_iff_eq] at h; exact absurd h ht
    · rfl

/-- A removal drops exactly its threads of its peer. -/
theorem find_remove (s : TopicListStore) (peer : Nat) (threads : List Nat) (p q : Nat) :
    (s.remove peer threads).find p q = if p = peer ∧ q ∈ threads then none else s.find p q := by
  unfold TopicListStore.remove TopicListStore.find
  simp only [List.find?_filter]
  split
  · rename_i h
    obtain ⟨rfl, hq⟩ := h
    apply List.find?_eq_none.mpr
    intro x _
    by_cases hp : x.peer = p <;> by_cases ht : x.thread = q <;> simp [hp, ht, hq]
  · rename_i h
    congr 1; funext x
    by_cases hp : x.peer = p <;> by_cases ht : x.thread = q <;> simp_all
    by_cases hpp : p = peer
    · exact Or.inr (h hpp)
    · exact Or.inl hpp

/-- A page's write over a hole: a stored topic it drops is one of the removed threads of the hole's peer, and one it
keeps keeps or raises its read id, when the page's own thread is not among the removed ones. -/
theorem find_write {s : TopicListStore} (hn : (tlPairs s.topics).Nodup) {t : TlTopic} (ht : t ∈ s.topics)
    (h : Hole) (page : TlPage) (removed : List Nat) (hp : ∀ p, page = some p → p.thread ∉ removed) :
    ((s.write h page removed).find t.peer t.thread = none → t.peer = h.peer ∧ t.thread ∈ removed) ∧
      ∀ u, (s.write h page removed).find t.peer t.thread = some u → t.readId ≤ u.readId := by
  have hf := find_of_mem hn ht
  have hr := find_remove s h.peer removed t.peer t.thread
  unfold TopicListStore.write
  by_cases hc : t.peer = h.peer ∧ t.thread ∈ removed
  · replace hr : (s.remove h.peer removed).find t.peer t.thread = none := by rw [hr]; simp [hc]
    cases page with
    | none =>
      rw [find_setBoundary, hr]
      exact ⟨fun _ => hc, fun u hu => by cases hu⟩
    | some p =>
      have hpn : ¬ (p.peer = t.peer ∧ p.thread = t.thread) := fun ⟨_, h2⟩ => hp p rfl (h2 ▸ hc.2)
      rw [find_setBoundary, find_merge_none hr p hpn]
      exact ⟨fun _ => hc, fun u hu => by cases hu⟩
  · replace hr : (s.remove h.peer removed).find t.peer t.thread = some t := by rw [hr]; simp [hc, hf]
    cases page with
    | none =>
      rw [find_setBoundary, hr]
      exact ⟨fun hh => (by cases hh), fun u hu => (by cases hu; exact Nat.le_refl _)⟩
    | some p =>
      obtain ⟨u', hu', hle⟩ := find_merge hr p
      rw [find_setBoundary, hu']
      exact ⟨fun hh => (by cases hh), fun u hu => (by cases hu; exact hle)⟩

/-! ### The invariant -/

/-- Thread `x` of hole `h`'s peer is one the server deleted. -/
def DeletedFor (deleted : List (Nat × Nat)) (h : Hole) (x : Nat) : Prop := (h.peer, x) ∈ deleted

/-- The pages answered for request `c` all leave their own topic's thread out of `X`. -/
def PageExcl (answered : List (Token × Hole × TlPage)) (c : Token) (X : List Nat) : Prop :=
  ∀ e ∈ answered, e.1 = c → ∀ p, e.2.2 = some p → p.thread ∉ X

/-- The tokens of the pages not yet answered: sent, or about to be. -/
def TopicListWorld.pool (w : TopicListWorld) : List Token :=
  w.effects.filterMap Effect.sendToken? ++ w.requests.map (·.1)

/-- A request whose answer is on its way to a commit: its answer delivered or not, its page confirming, its commit
not yet performed. -/
def Carrier (w : TopicListWorld) (s : State Token) (c : Token) : Prop :=
  (∃ τ X, Input.answered τ (.page c X) ∈ w.inbox) ∨ (∃ f ∈ s.running, f.stage = .confirming c) ∨
    ∃ τ p, Effect.commit τ p ∈ w.effects ∧ p.content = c

/-- A confirmation under token `τ` over the threads `X`: asked, out, or answered (`X` its gone ones). -/
def ChainHas (w : TopicListWorld) (τ : Token) (X : List Nat) : Prop :=
  (∃ h, Effect.confirm τ h X ∈ w.effects) ∨ (∃ h, (τ, h, X) ∈ w.confirms) ∨ ∃ h, Input.confirmed τ h X ∈ w.inbox

/-- While the core runs: each request token is issued once (so the page answered under a token is the one its
confirmation was asked for), and the confirmations and commits never name the page's own thread. -/
structure TlOn (w : TopicListWorld) (s : State Token) : Prop where
  nodup : w.pool.Nodup
  poolAns : ∀ τ ∈ w.pool, ∀ e ∈ w.answered, e.1 ≠ τ
  poolCarrier : ∀ τ ∈ w.pool, ¬ Carrier w s τ
  freshPool : ∀ τ ∈ w.pool, τ.n < s.nextToken
  freshAns : ∀ e ∈ w.answered, e.1.n < s.nextToken
  freshCarrier : ∀ c, Carrier w s c → c.n < s.nextToken
  freshRun : ∀ f ∈ s.running, f.token.n < s.nextToken
  freshChain : ∀ τ X, ChainHas w τ X → τ.n < s.nextToken
  exclPage : ∀ τ c X, Input.answered τ (.page c X) ∈ w.inbox → PageExcl w.answered c X
  exclCommit : ∀ τ p, Effect.commit τ p ∈ w.effects → PageExcl w.answered p.content p.removed
  exclChain : ∀ τ X, ChainHas w τ X → ∀ f ∈ s.running, f.token = τ → ∀ c, f.stage = .confirming c →
    PageExcl w.answered c X

structure TlInv (w : TopicListWorld) : Prop where
  wf : TlTopic.wellFormed w.topics
  /-- A deleted thread is not on the server. -/
  live : ∀ t ∈ w.topics, (t.peer, t.thread) ∉ w.deleted
  /-- A confirmation answers only deleted threads, and a commit removes only them (`removed_deleted_always`). -/
  inbox : ∀ i ∈ w.inbox, i.goneOnly (DeletedFor w.deleted)
  effects : ∀ e ∈ w.effects, e.removesOnly (DeletedFor w.deleted)
  /-- The store holds each (peer, thread) once. -/
  distinct : (tlPairs w.store.topics).Nodup
  off : w.core = none → w.effects = [] ∧ w.requests = [] ∧ w.confirms = [] ∧ w.answered = [] ∧ w.inbox = [] ∧
    w.timers = []
  on : ∀ s, w.core = some s → TlOn w s

/-! ### The invariant's lemmas -/

theorem PageExcl.anti {A A' : List (Token × Hole × TlPage)} {c : Token} {X X' : List Nat} (h : PageExcl A c X)
    (hA : ∀ e ∈ A', e ∈ A) (hX : ∀ x ∈ X', x ∈ X) : PageExcl A' c X' :=
  fun e he hc p hp hx => h e (hA e he) hc p hp (hX _ hx)

theorem PageExcl.append {A : List (Token × Hole × TlPage)} {c k : Token} {X : List Nat} (h : PageExcl A c X)
    (hne : k ≠ c) (hole : Hole) (pg : TlPage) : PageExcl (A ++ [(k, hole, pg)]) c X := by
  intro e he hc p hp
  simp only [List.mem_append, List.mem_singleton] at he
  rcases he with he | rfl
  · exact h e he hc p hp
  · exact absurd hc hne

theorem perm_eraseIdx {α : Type} {l : List α} {i : Nat} {x : α} (h : l[i]? = some x) :
    l.Perm (x :: l.eraseIdx i) := by
  obtain ⟨hi, hx⟩ := List.getElem?_eq_some_iff.mp h
  rw [List.eraseIdx_eq_take_drop_succ]
  conv => lhs; rw [← List.take_append_drop i l, List.drop_eq_getElem_cons hi, hx]
  exact List.perm_middle

/-- An input that is neither a page answer nor a confirmation's. -/
def inert : Input Token → Prop
  | .answered _ (.page _ _) | .confirmed .. => False
  | _ => True

/-- A world whose pending work is a part of `w`'s (its confirmations' lists shrunk at most) keeps `w`'s token
facts. -/
theorem TlOn.sub {w w' : TopicListWorld} {s : State Token} (m : TlOn w s) (hn : w'.pool.Nodup)
    (hp : ∀ τ ∈ w'.pool, τ ∈ w.pool) (ha : ∀ e ∈ w'.answered, e ∈ w.answered)
    (hcar : ∀ c, Carrier w' s c → Carrier w s c)
    (hpage : ∀ τ c X, Input.answered τ (.page c X) ∈ w'.inbox → Input.answered τ (.page c X) ∈ w.inbox)
    (hcom : ∀ τ p, Effect.commit τ p ∈ w'.effects → Effect.commit τ p ∈ w.effects)
    (hch : ∀ τ X, ChainHas w' τ X → ∃ X0, ChainHas w τ X0 ∧ ∀ x ∈ X, x ∈ X0) : TlOn w' s where
  nodup := hn
  poolAns := fun τ hτ e he => m.poolAns τ (hp τ hτ) e (ha e he)
  poolCarrier := fun τ hτ hc => m.poolCarrier τ (hp τ hτ) (hcar τ hc)
  freshPool := fun τ hτ => m.freshPool τ (hp τ hτ)
  freshAns := fun e he => m.freshAns e (ha e he)
  freshCarrier := fun c hc => m.freshCarrier c (hcar c hc)
  freshRun := m.freshRun
  freshChain := fun τ X hc => by obtain ⟨X0, h0, _⟩ := hch τ X hc; exact m.freshChain τ X0 h0
  exclPage := fun τ c X hi => (m.exclPage τ c X (hpage τ c X hi)).anti ha (fun _ h => h)
  exclCommit := fun τ p he => (m.exclCommit τ p (hcom τ p he)).anti ha (fun _ h => h)
  exclChain := fun τ X hc f hf hft c hfc => by
    obtain ⟨X0, h0, hX⟩ := hch τ X hc
    exact (m.exclChain τ X0 h0 f hf hft c hfc).anti ha hX

/-! ### The machine's input -/

/-- What an input must satisfy for the machine's step to keep `TlOn`: a page answer's request is not pending again and
its left-out threads avoid its page's own; a confirmation's threads avoid the page its fill confirms. -/
def InputOk (w : TopicListWorld) (s : State Token) (x : Input Token) : Prop :=
  (∀ τ c X, x = .answered τ (.page c X) → c ∉ w.pool ∧ c.n < s.nextToken ∧ PageExcl w.answered c X) ∧
  (∀ τ h X, x = .confirmed τ h X → τ.n < s.nextToken ∧
    ∀ f ∈ s.running, f.token = τ → ∀ c, f.stage = .confirming c → PageExcl w.answered c X)

theorem inputOk_inert {w : TopicListWorld} {s : State Token} {x : Input Token} (hx : inert x) : InputOk w s x :=
  ⟨fun _ _ _ h => by subst h; exact hx.elim, fun _ _ _ h => by subst h; exact hx.elim⟩

/-- An input of the inbox is fine to feed. -/
theorem TlOn.inputOk {w : TopicListWorld} {s : State Token} (m : TlOn w s) {x : Input Token} (hx : x ∈ w.inbox) :
    InputOk w s x := by
  refine ⟨fun τ c X h => ?_, fun τ h X hh => ?_⟩
  · subst h
    have hc : Carrier w s c := Or.inl ⟨τ, X, hx⟩
    exact ⟨fun hp => m.poolCarrier c hp hc, m.freshCarrier c hc, m.exclPage τ c X hx⟩
  · subst hh
    have hc : ChainHas w τ X := Or.inr (Or.inr ⟨h, hx⟩)
    exact ⟨m.freshChain τ X hc, m.exclChain τ X hc⟩

theorem TlInv.feed {w : TopicListWorld} (hi : TlInv w) (x : Input Token)
    (hg : x.goneOnly (DeletedFor w.deleted)) (hx : ∀ s, w.core = some s → InputOk w s x) : TlInv (w.feed x) := by
  unfold TopicListWorld.feed
  split
  · rename_i s hs
    have m := hi.on s hs
    have ok := hx s hs
    have G := step_good s m.freshRun x
    have hro := step_removesOnly (DeletedFor w.deleted) s x hg
    dsimp only
    generalize s.step x = st at G hro ⊢
    refine { wf := hi.wf, live := hi.live, inbox := hi.inbox, effects := ?_, distinct := hi.distinct,
             off := fun h => (by cases h), on := ?_ }
    · intro e he
      simp only [List.mem_append] at he
      rcases he with he | he
      · exact hi.effects e he
      · exact hro e he
    intro s' hs'
    simp only [Option.some.injEq] at hs'
    subst hs'
    -- The pool: the old one and the fresh pages.
    have hpool : ∀ τ, τ ∈ ({ w with core := some st.state, effects := w.effects ++ st.effects.toList } :
        TopicListWorld).pool → τ ∈ w.pool ∨ ∃ h, Effect.send τ h ∈ st.effects.toList := by
      intro τ hτ
      simp only [TopicListWorld.pool, List.filterMap_append, List.mem_append] at hτ
      rcases hτ with (hτ | hτ) | hτ
      · exact Or.inl (List.mem_append_left _ hτ)
      · exact Or.inr (mem_filterMap_sendToken.mp hτ)
      · exact Or.inl (List.mem_append_right _ hτ)
    have hold : ∀ τ ∈ w.pool, τ.n < s.nextToken := m.freshPool
    have hnew : ∀ τ h, Effect.send τ h ∈ st.effects.toList → s.nextToken ≤ τ.n ∧ τ.n < st.state.nextToken :=
      G.sends
    -- The carriers: each was one before, or is the fed page answer's.
    have hcar : ∀ c, Carrier { w with core := some st.state, effects := w.effects ++ st.effects.toList } st.state c →
        c ∉ w.pool ∧ c.n < s.nextToken := by
      have old : ∀ c, Carrier w s c → c ∉ w.pool ∧ c.n < s.nextToken :=
        fun c hc => ⟨fun hp => m.poolCarrier c hp hc, m.freshCarrier c hc⟩
      intro c hc
      rcases hc with ⟨τ, X, hin⟩ | ⟨f, hf, hfc⟩ | ⟨τ, p, he, hpc⟩
      · exact old c (Or.inl ⟨τ, X, hin⟩)
      · rcases G.running f hf with hf | ⟨_, _, hfr⟩
        · exact old c (Or.inr (Or.inl ⟨f, hf, hfc⟩))
        · obtain ⟨τ', X, hxe⟩ := hfr c hfc
          exact ⟨(ok.1 τ' c X hxe).1, (ok.1 τ' c X hxe).2.1⟩
      · simp only [List.mem_append] at he
        rcases he with he | he
        · exact old c (Or.inr (Or.inr ⟨τ, p, he, hpc⟩))
        · subst hpc
          rcases G.commits τ p he with ⟨_, τ', hxe⟩ | ⟨τ', h, _, f, hf, _, hfc⟩
          · exact ⟨(ok.1 τ' _ _ hxe).1, (ok.1 τ' _ _ hxe).2.1⟩
          · exact old _ (Or.inr (Or.inl ⟨f, hf, hfc⟩))
    -- The confirmations: each was one before, or is a fresh one.
    have hch : ∀ τ X, ChainHas { w with core := some st.state, effects := w.effects ++ st.effects.toList } τ X →
        ChainHas w τ X ∨ ∃ h, Effect.confirm τ h X ∈ st.effects.toList := by
      intro τ X hc
      rcases hc with ⟨h, he⟩ | hc | hc
      · simp only [List.mem_append] at he
        rcases he with he | he
        · exact Or.inl (Or.inl ⟨h, he⟩)
        · exact Or.inr ⟨h, he⟩
      · exact Or.inl (Or.inr (Or.inl hc))
      · exact Or.inl (Or.inr (Or.inr hc))
    refine { nodup := ?_, poolAns := ?_, poolCarrier := ?_, freshPool := ?_, freshAns := ?_, freshCarrier := ?_,
             freshRun := ?_, freshChain := ?_, exclPage := m.exclPage, exclCommit := ?_, exclChain := ?_ }
    · have hp : ({ w with core := some st.state, effects := w.effects ++ st.effects.toList } : TopicListWorld).pool.Perm
          (w.pool ++ st.effects.toList.filterMap Effect.sendToken?) := by
        simp only [TopicListWorld.pool, List.filterMap_append, List.append_assoc]
        exact List.Perm.append_left _ List.perm_append_comm
      refine hp.nodup_iff.mpr (List.nodup_append.mpr ⟨m.nodup, G.sendsNodup, ?_⟩)
      intro a ha b hb hab
      subst hab
      obtain ⟨h, hb⟩ := mem_filterMap_sendToken.mp hb
      have := hold a ha; have := (hnew a h hb).1; omega
    · intro τ hτ e he
      rcases hpool τ hτ with hτ | ⟨h, hτ⟩
      · exact m.poolAns τ hτ e he
      · intro heq; have := m.freshAns e he; have := (hnew τ h hτ).1; rw [heq] at *; omega
    · intro τ hτ hc
      have := hcar τ hc
      rcases hpool τ hτ with hτ | ⟨h, hτ⟩
      · exact this.1 hτ
      · have := (hnew τ h hτ).1; omega
    · intro τ hτ
      rcases hpool τ hτ with hτ | ⟨h, hτ⟩
      · exact Nat.lt_of_lt_of_le (hold τ hτ) G.mono
      · exact (hnew τ h hτ).2
    · exact fun e he => Nat.lt_of_lt_of_le (m.freshAns e he) G.mono
    · exact fun c hc => Nat.lt_of_lt_of_le (hcar c hc).2 G.mono
    · intro f hf
      rcases G.running f hf with hf | ⟨_, h2, _⟩
      · exact Nat.lt_of_lt_of_le (m.freshRun f hf) G.mono
      · exact h2
    · intro τ X hc
      rcases hch τ X hc with hc | ⟨h, he⟩
      · exact Nat.lt_of_lt_of_le (m.freshChain τ X hc) G.mono
      · exact (G.confirms τ h X he).2.1
    · intro τ p he
      simp only [List.mem_append] at he
      rcases he with he | he
      · exact m.exclCommit τ p he
      · rcases G.commits τ p he with ⟨hr, _⟩ | ⟨τ', h, hxe, f, hf, hft, hfc⟩
        · intro _ _ _ _ _ hx; rw [hr] at hx; cases hx
        · exact (ok.2 τ' h _ hxe).2 f hf hft _ hfc
    · intro τ X hc f hf hft c hfc
      rcases hch τ X hc with hc | ⟨h, he⟩
      · rcases G.running f hf with hf | ⟨h1, _, _⟩
        · exact m.exclChain τ X hc f hf hft c hfc
        · have := m.freshChain τ X hc; rw [hft] at h1; omega
      · obtain ⟨_, _, τ', c0, hxe, hall⟩ := G.confirms τ h X he
        have := hall f hf hft
        rw [hfc] at this; cases this
        exact (ok.1 τ' _ X hxe).2.2
  · exact hi

/-! ### The steps -/

/-- A world whose pending work is a part of `w`'s, give or take inputs that are neither page answers nor confirmations,
and confirmations sent out. -/
theorem TlOn.shrink {w w' : TopicListWorld} {s : State Token} (m : TlOn w s) (hn : w'.pool.Nodup)
    (hp : ∀ τ ∈ w'.pool, τ ∈ w.pool) (ha : ∀ e ∈ w'.answered, e ∈ w.answered)
    (hin : ∀ i ∈ w'.inbox, i ∈ w.inbox ∨ inert i) (heff : ∀ e ∈ w'.effects, e ∈ w.effects)
    (hconf : ∀ c ∈ w'.confirms, c ∈ w.confirms ∨ Effect.confirm c.1 c.2.1 c.2.2 ∈ w.effects) : TlOn w' s := by
  have hpage : ∀ τ c X, Input.answered τ (.page c X) ∈ w'.inbox → Input.answered τ (.page c X) ∈ w.inbox :=
    fun τ c X h => (hin _ h).resolve_right id
  refine m.sub hn hp ha ?_ hpage (fun τ p h => heff _ h) ?_
  · intro c hc
    rcases hc with ⟨τ, X, h⟩ | h | ⟨τ, p, h, hpc⟩
    · exact Or.inl ⟨τ, X, hpage τ c X h⟩
    · exact Or.inr (Or.inl h)
    · exact Or.inr (Or.inr ⟨τ, p, heff _ h, hpc⟩)
  · intro τ X hc
    refine ⟨X, ?_, fun _ h => h⟩
    rcases hc with ⟨h, he⟩ | ⟨h, hc⟩ | ⟨h, hi⟩
    · exact Or.inl ⟨h, heff _ he⟩
    · rcases hconf _ hc with hc | he
      · exact Or.inr (Or.inl ⟨h, hc⟩)
      · exact Or.inl ⟨h, he⟩
    · exact Or.inr (Or.inr ⟨h, (hin _ hi).resolve_right id⟩)

theorem TlInv.frame {w w' : TopicListWorld} (hi : TlInv w) (ht : w'.topics = w.topics) (hd : w'.deleted = w.deleted)
    (hdist : (tlPairs w'.store.topics).Nodup) (hcore : w'.core = w.core)
    (hin : ∀ i ∈ w'.inbox, i.goneOnly (DeletedFor w.deleted))
    (heff : ∀ e ∈ w'.effects, e.removesOnly (DeletedFor w.deleted))
    (hoff : w.core = none → w'.effects = [] ∧ w'.requests = [] ∧ w'.confirms = [] ∧ w'.answered = [] ∧
      w'.inbox = [] ∧ w'.timers = [])
    (hon : ∀ s, w.core = some s → TlOn w' s) : TlInv w' where
  wf := by rw [ht]; exact hi.wf
  live := by rw [ht, hd]; exact hi.live
  inbox := by rw [hd]; exact hin
  effects := by rw [hd]; exact heff
  distinct := hdist
  off := fun h => hoff (hcore ▸ h)
  on := fun s h => hon s (hcore ▸ h)

theorem TlInv.core_some {w : TopicListWorld} (hi : TlInv w) (hne : w.effects ≠ [] ∨ w.requests ≠ [] ∨
    w.confirms ≠ [] ∨ w.timers ≠ []) : ∃ s, w.core = some s := by
  cases hc : w.core with
  | none =>
    obtain ⟨h1, h2, h3, _, _, h6⟩ := hi.off hc
    rcases hne with h | h | h | h <;> exact absurd ‹_› h
  | some s => exact ⟨s, rfl⟩

theorem ne_nil_of_getElem? {α : Type} {l : List α} {i : Nat} {x : α} (h : l[i]? = some x) : l ≠ [] := by
  rintro rfl; simp at h

theorem pool_perform {w : TopicListWorld} {i : Nat} {e : Effect Token} (he : w.effects[i]? = some e) :
    (w.effects.filterMap Effect.sendToken?).Perm
      ((Effect.sendToken? e).toList ++ (w.effects.eraseIdx i).filterMap Effect.sendToken?) := by
  refine ((perm_eraseIdx he).filterMap Effect.sendToken?).trans ?_
  rw [List.filterMap_cons]
  cases Effect.sendToken? e <;> simp

theorem TlInv.perform {w : TopicListWorld} (hi : TlInv w) {i : Nat} {e : Effect Token} (he : w.effects[i]? = some e) :
    TlInv ({ w with effects := w.effects.eraseIdx i }.performEffect e) := by
  obtain ⟨s, hs⟩ := hi.core_some (Or.inl (ne_nil_of_getElem? he))
  have m := hi.on s hs
  have hmem : e ∈ w.effects := List.mem_of_getElem? he
  have hsub : ∀ e' ∈ w.effects.eraseIdx i, e' ∈ w.effects := fun _ h => List.mem_of_mem_eraseIdx h
  have hrem := hi.effects e hmem
  have hpp := pool_perform he
  -- The pool left when `e` is not a page: the old one.
  have hrest : Effect.sendToken? e = none → ((w.effects.eraseIdx i).filterMap Effect.sendToken? ++
      w.requests.map (·.1)).Perm w.pool := by
    intro hn
    rw [hn] at hpp
    exact (hpp.append_right _).symm
  have heff' : ∀ e' ∈ w.effects.eraseIdx i, e'.removesOnly (DeletedFor w.deleted) := fun e' h => hi.effects e' (hsub e' h)
  cases e with
  | send τ h =>
    have hp : ({ w with effects := w.effects.eraseIdx i, requests := w.requests ++ [(τ, h)] } :
        TopicListWorld).pool.Perm w.pool := by
      simp only [TopicListWorld.pool, List.map_append, List.map_cons, List.map_nil, ← List.append_assoc]
      refine (List.perm_append_singleton _ _).trans ?_
      refine List.Perm.trans ?_ (hpp.append_right _).symm
      simp [Effect.sendToken?]
    refine hi.frame rfl rfl hi.distinct rfl hi.inbox heff' (fun h => by rw [hs] at h; cases h) ?_
    intro s' hs'; rw [hs] at hs'; cases hs'
    exact m.shrink (hp.nodup_iff.mpr m.nodup) (fun τ h => hp.mem_iff.mp h) (fun _ h => h) (fun _ h => Or.inl h)
      hsub (fun _ h => Or.inl h)
  | confirm τ h X =>
    have hp := hrest rfl
    refine hi.frame rfl rfl hi.distinct rfl hi.inbox heff' (fun h => by rw [hs] at h; cases h) ?_
    intro s' hs'; rw [hs] at hs'; cases hs'
    refine m.shrink (hp.nodup_iff.mpr m.nodup) (fun τ h => hp.mem_iff.mp h) (fun _ h => h) (fun _ h => Or.inl h)
      hsub ?_
    intro c hc
    simp only [TopicListWorld.performEffect, List.mem_append, List.mem_singleton] at hc
    rcases hc with hc | rfl
    · exact Or.inl hc
    · exact Or.inr hmem
  | commit τ p =>
    have hp := hrest rfl
    have hon : ∀ (ans : List (Token × Hole × TlPage)) (st : TopicListStore) (r : CommitResult),
        (∀ x ∈ ans, x ∈ w.answered) → (tlPairs st.topics).Nodup →
        TlInv { w with effects := w.effects.eraseIdx i, answered := ans, store := st,
                       inbox := w.inbox ++ [.committed τ r] } := by
      intro ans st r ha hd
      refine hi.frame rfl rfl hd rfl ?_ heff' (fun h => by rw [hs] at h; cases h) ?_
      · intro x hx
        simp only [List.mem_append, List.mem_singleton] at hx
        rcases hx with hx | rfl
        · exact hi.inbox x hx
        · trivial
      · intro s' hs'; rw [hs] at hs'; cases hs'
        refine m.shrink (hp.nodup_iff.mpr m.nodup) (fun τ h => hp.mem_iff.mp h) ha ?_ hsub (fun _ h => Or.inl h)
        intro x hx
        simp only [List.mem_append, List.mem_singleton] at hx
        rcases hx with hx | rfl
        · exact Or.inl hx
        · exact Or.inr trivial
    simp only [TopicListWorld.performEffect]
    split
    · split
      · exact hon _ _ _ (fun x hx => (List.mem_filter.mp hx).1) (nodup_write hi.distinct _ _ _)
      · exact hon _ _ _ (fun x hx => (List.mem_filter.mp hx).1) hi.distinct
    · exact hon _ _ _ (fun x hx => (List.mem_filter.mp hx).1) hi.distinct
  | startTimer τ ms =>
    have hp := hrest rfl
    refine hi.frame rfl rfl hi.distinct rfl hi.inbox heff' (fun h => by rw [hs] at h; cases h) ?_
    intro s' hs'; rw [hs] at hs'; cases hs'
    exact m.shrink (hp.nodup_iff.mpr m.nodup) (fun τ h => hp.mem_iff.mp h) (fun _ h => h) (fun _ h => Or.inl h)
      hsub (fun _ h => Or.inl h)
  | cancel τ =>
    have hp := hrest rfl
    have hsl : ({ w with effects := w.effects.eraseIdx i, requests := w.requests.filter (·.1 != τ) } :
        TopicListWorld).pool.Sublist ((w.effects.eraseIdx i).filterMap Effect.sendToken? ++ w.requests.map (·.1)) :=
      List.Sublist.append_left (List.filter_sublist.map _) _
    refine hi.frame rfl rfl hi.distinct rfl (fun x hx => hi.inbox x (List.mem_filter.mp hx).1) heff'
      (fun h => by rw [hs] at h; cases h) ?_
    intro s' hs'; rw [hs] at hs'; cases hs'
    exact m.shrink ((hp.nodup_iff.mpr m.nodup).sublist hsl) (fun τ h => hp.mem_iff.mp (hsl.subset h))
      (fun _ h => h) (fun x hx => Or.inl (List.mem_filter.mp hx).1) hsub (fun x hx => Or.inl (List.mem_filter.mp hx).1)

/-- The stored topics a page leaves out are not its own thread. -/
theorem thread_not_leftOut (w : TopicListWorld) (h : Hole) (page : TlPage) :
    ∀ p, page = some p → p.thread ∉ w.leftOut h page := by
  intro p hp hx
  subst hp
  simp only [TopicListWorld.leftOut, List.mem_map, List.mem_filter] at hx
  obtain ⟨t, ⟨_, hspan⟩, heq⟩ := hx
  simp [tlInSpan, heq] at hspan

/-- A page answered: its request leaves the pool for the answered pages, and its answer leaves out no thread of its
page's own. -/
theorem TlInv.answer {w : TopicListWorld} (hi : TlInv w) {i : Nat} {r : Token × Hole}
    (hr : w.requests[i]? = some r) (page : TlPage) :
    TlInv { w with requests := w.requests.eraseIdx i, answered := w.answered ++ [(r.1, r.2, page)],
                   inbox := w.inbox ++ [.answered r.1 (.page r.1 (w.leftOut r.2 page))] } := by
  obtain ⟨s, hs⟩ := hi.core_some (Or.inr (Or.inl (ne_nil_of_getElem? hr)))
  have m := hi.on s hs
  refine hi.frame rfl rfl hi.distinct rfl ?_ hi.effects (fun h => by rw [hs] at h; cases h) ?_
  · intro x hx
    simp only [List.mem_append, List.mem_singleton] at hx
    rcases hx with hx | rfl
    · exact hi.inbox x hx
    · trivial
  intro s' hs'; rw [hs] at hs'; cases hs'
  have hp : w.pool.Perm (r.1 :: (w.effects.filterMap Effect.sendToken? ++ (w.requests.eraseIdx i).map (·.1))) := by
    unfold TopicListWorld.pool
    refine (List.Perm.append_left _ ((perm_eraseIdx hr).map (·.1))).trans ?_
    exact List.perm_middle
  obtain ⟨hnotin, hnd⟩ := List.nodup_cons.mp (hp.nodup_iff.mp m.nodup)
  have hmem : ∀ τ ∈ w.effects.filterMap Effect.sendToken? ++ (w.requests.eraseIdx i).map (·.1), τ ∈ w.pool :=
    fun τ h => hp.mem_iff.mpr (List.mem_cons_of_mem _ h)
  have hr1 : r.1 ∈ w.pool := hp.mem_iff.mpr List.mem_cons_self
  have hne : ∀ c, Carrier w s c → c ≠ r.1 := fun c hc h => m.poolCarrier r.1 hr1 (h ▸ hc)
  -- What the step's world calls a carrier or a confirmation.
  have hcar : ∀ c, Carrier
      { w with requests := w.requests.eraseIdx i, answered := w.answered ++ [(r.1, r.2, page)],
               inbox := w.inbox ++ [.answered r.1 (.page r.1 (w.leftOut r.2 page))] } s c →
      Carrier w s c ∨ c = r.1 := by
    intro c hc
    rcases hc with ⟨τ, X, h⟩ | h | h
    · simp only [List.mem_append, List.mem_singleton] at h
      rcases h with h | h
      · exact Or.inl (Or.inl ⟨τ, X, h⟩)
      · cases h; exact Or.inr rfl
    · exact Or.inl (Or.inr (Or.inl h))
    · exact Or.inl (Or.inr (Or.inr h))
  have hch : ∀ τ X, ChainHas
      { w with requests := w.requests.eraseIdx i, answered := w.answered ++ [(r.1, r.2, page)],
               inbox := w.inbox ++ [.answered r.1 (.page r.1 (w.leftOut r.2 page))] } τ X →
      ChainHas w τ X := by
    intro τ X hc
    rcases hc with h | h | ⟨h, hi⟩
    · exact Or.inl h
    · exact Or.inr (Or.inl h)
    · simp only [List.mem_append, List.mem_singleton] at hi
      rcases hi with hi | hi
      · exact Or.inr (Or.inr ⟨h, hi⟩)
      · cases hi
  refine { nodup := hnd, poolAns := ?_, poolCarrier := ?_, freshPool := fun τ h => m.freshPool τ (hmem τ h),
           freshAns := ?_, freshCarrier := ?_, freshRun := m.freshRun,
           freshChain := fun τ X hc => m.freshChain τ X (hch τ X hc), exclPage := ?_, exclCommit := ?_,
           exclChain := ?_ }
  · intro τ hτ e he
    simp only [List.mem_append, List.mem_singleton] at he
    rcases he with he | rfl
    · exact m.poolAns τ (hmem τ hτ) e he
    · intro h; exact hnotin (h ▸ hτ)
  · intro τ hτ hc
    rcases hcar τ hc with hc | rfl
    · exact m.poolCarrier τ (hmem τ hτ) hc
    · exact hnotin hτ
  · intro e he
    simp only [List.mem_append, List.mem_singleton] at he
    rcases he with he | rfl
    · exact m.freshAns e he
    · exact m.freshPool _ hr1
  · intro c hc
    rcases hcar c hc with hc | rfl
    · exact m.freshCarrier c hc
    · exact m.freshPool _ hr1
  · intro τ c X hx
    simp only [List.mem_append, List.mem_singleton] at hx
    rcases hx with hx | hx
    · exact (m.exclPage τ c X hx).append (Ne.symm (hne c (Or.inl ⟨τ, X, hx⟩))) _ _
    · cases hx
      intro e he hc p hp
      simp only [List.mem_append, List.mem_singleton] at he
      rcases he with he | rfl
      · exact absurd hc (m.poolAns _ hr1 e he)
      · exact thread_not_leftOut w r.2 page p hp
  · intro τ p he
    exact (m.exclCommit τ p he).append (Ne.symm (hne _ (Or.inr (Or.inr ⟨τ, p, he, rfl⟩)))) _ _
  · intro τ X hc f hf hft c hfc
    exact (m.exclChain τ X (hch τ X hc) f hf hft c hfc).append (Ne.symm (hne c (Or.inr (Or.inl ⟨f, hf, hfc⟩)))) _ _

/-- The same pending work, the same token facts. -/
theorem TlOn.congr {w w' : TopicListWorld} {s : State Token} (m : TlOn w s) (he : w'.effects = w.effects)
    (hr : w'.requests = w.requests) (hc : w'.confirms = w.confirms) (ha : w'.answered = w.answered)
    (hi : w'.inbox = w.inbox) : TlOn w' s := by
  have hp : w'.pool = w.pool := by unfold TopicListWorld.pool; rw [he, hr]
  refine m.shrink (hp ▸ m.nodup) (fun τ h => hp ▸ h) (fun x h => ha ▸ h) (fun x h => Or.inl (hi ▸ h))
    (fun x h => he ▸ h) (fun x h => Or.inl (hc ▸ h))

/-- A step of the server's or the views': the pending work as it was. -/
theorem TlInv.server {w w' : TopicListWorld} (hi : TlInv w) (hwf : TlTopic.wellFormed w'.topics)
    (hlive : ∀ t ∈ w'.topics, (t.peer, t.thread) ∉ w'.deleted) (hd : ∀ x ∈ w.deleted, x ∈ w'.deleted)
    (hdist : (tlPairs w'.store.topics).Nodup) (hcore : w'.core = w.core) (he : w'.effects = w.effects)
    (hr : w'.requests = w.requests) (hc : w'.confirms = w.confirms) (ha : w'.answered = w.answered)
    (hin : w'.inbox = w.inbox) (ht : w'.timers = w.timers) : TlInv w' where
  wf := hwf
  live := hlive
  inbox := fun x hx => Input.goneOnly_mono (fun _ _ h => hd _ h) (hi.inbox x (hin ▸ hx))
  effects := fun x hx => Effect.removesOnly_mono (fun _ _ h => hd _ h) (hi.effects x (he ▸ hx))
  distinct := hdist
  off := fun h => by
    obtain ⟨h1, h2, h3, h4, h5, h6⟩ := hi.off (hcore ▸ h)
    exact ⟨he ▸ h1, hr ▸ h2, hc ▸ h3, ha ▸ h4, hin ▸ h5, ht ▸ h6⟩
  on := fun s h => (hi.on s (hcore ▸ h)).congr he hr hc ha hin

/-- Server topics rewritten in place, (peer, thread) and each key's thread kept. -/
theorem wf_map {l : List TlTopic} (hwf : TlTopic.wellFormed l) {f : TlTopic → TlTopic}
    (hf : ∀ u ∈ l, (f u).peer = u.peer ∧ (f u).thread = u.thread ∧ (f u).key.thread = (f u).thread) :
    TlTopic.wellFormed (l.map f) := by
  refine ⟨?_, ?_⟩
  · have := tlPairs_map (l := l) (f := f) (fun u hu => ⟨(hf u hu).1, (hf u hu).2.1⟩)
    unfold tlPairs at this; rw [this]; exact hwf.1
  · intro t ht
    obtain ⟨u, hu, rfl⟩ := List.mem_map.mp ht
    exact (hf u hu).2.2

theorem live_map {l : List TlTopic} {d : List (Nat × Nat)} (hl : ∀ t ∈ l, (t.peer, t.thread) ∉ d)
    {f : TlTopic → TlTopic} (hf : ∀ u ∈ l, (f u).peer = u.peer ∧ (f u).thread = u.thread) :
    ∀ t ∈ l.map f, (t.peer, t.thread) ∉ d := by
  intro t ht
  obtain ⟨u, hu, rfl⟩ := List.mem_map.mp ht
  rw [(hf u hu).1, (hf u hu).2]; exact hl u hu

theorem TlInv.next {w w' : TopicListWorld} (hi : TlInv w) {c : TlChoice} (h : w.next c = some w') : TlInv w' := by
  cases c with
  | perform i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    exact hi.perform he
  | answer i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    exact hi.answer hr _
  | fail i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    obtain ⟨s, hs⟩ := hi.core_some (Or.inr (Or.inl (ne_nil_of_getElem? hr)))
    have hsl : ({ w with requests := w.requests.eraseIdx i } : TopicListWorld).pool.Sublist w.pool :=
      List.Sublist.append_left ((List.eraseIdx_sublist _ _).map _) _
    refine hi.frame rfl rfl hi.distinct rfl ?_ hi.effects (fun h => by rw [hs] at h; cases h) ?_
    · intro x hx
      simp only [List.mem_append, List.mem_singleton] at hx
      rcases hx with hx | rfl
      · exact hi.inbox x hx
      · trivial
    · intro s' hs'; rw [hs] at hs'; cases hs'
      refine (hi.on s hs).shrink ((hi.on s hs).nodup.sublist hsl) (fun τ h => hsl.subset h) (fun _ h => h) ?_
        (fun _ h => h) (fun _ h => Or.inl h)
      intro x hx
      simp only [List.mem_append, List.mem_singleton] at hx
      rcases hx with hx | rfl
      · exact Or.inl hx
      · exact Or.inr trivial
  | answerConfirm i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨cf, hcf, rfl⟩ := h
    obtain ⟨s, hs⟩ := hi.core_some (Or.inr (Or.inr (Or.inl (ne_nil_of_getElem? hcf))))
    have hcm : cf ∈ w.confirms := List.mem_of_getElem? hcf
    have m := hi.on s hs
    refine hi.frame rfl rfl hi.distinct rfl ?_ hi.effects (fun h => by rw [hs] at h; cases h) ?_
    · intro x hx
      simp only [List.mem_append, List.mem_singleton] at hx
      rcases hx with hx | rfl
      · exact hi.inbox x hx
      · intro y hy
        simp only [List.mem_filter, List.contains_iff_mem] at hy
        exact hy.2
    · intro s' hs'; rw [hs] at hs'; cases hs'
      refine m.sub m.nodup (fun _ h => h) (fun _ h => h) ?_ ?_ (fun _ _ h => h) ?_
      · intro c hc
        rcases hc with ⟨τ, X, hx⟩ | hc | hc
        · simp only [List.mem_append, List.mem_singleton] at hx
          rcases hx with hx | hx
          · exact Or.inl ⟨τ, X, hx⟩
          · cases hx
        · exact Or.inr (Or.inl hc)
        · exact Or.inr (Or.inr hc)
      · intro τ c X hx
        simp only [List.mem_append, List.mem_singleton] at hx
        rcases hx with hx | hx
        · exact hx
        · cases hx
      · intro τ X hc
        rcases hc with hc | ⟨h, hc⟩ | ⟨h, hx⟩
        · exact ⟨X, Or.inl hc, fun _ h => h⟩
        · exact ⟨X, Or.inr (Or.inl ⟨h, List.mem_of_mem_eraseIdx hc⟩), fun _ h => h⟩
        · simp only [List.mem_append, List.mem_singleton] at hx
          rcases hx with hx | hx
          · exact ⟨X, Or.inr (Or.inr ⟨h, hx⟩), fun _ h => h⟩
          · cases hx
            exact ⟨cf.2.2, Or.inr (Or.inl ⟨cf.2.1, hcm⟩), fun _ h => (List.mem_filter.mp h).1⟩
  | failConfirm i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨cf, hcf, rfl⟩ := h
    obtain ⟨s, hs⟩ := hi.core_some (Or.inr (Or.inr (Or.inl (ne_nil_of_getElem? hcf))))
    refine hi.frame rfl rfl hi.distinct rfl ?_ hi.effects (fun h => by rw [hs] at h; cases h) ?_
    · intro x hx
      simp only [List.mem_append, List.mem_singleton] at hx
      rcases hx with hx | rfl
      · exact hi.inbox x hx
      · trivial
    · intro s' hs'; rw [hs] at hs'; cases hs'
      refine (hi.on s hs).shrink (hi.on s hs).nodup (fun _ h => h) (fun _ h => h) ?_ (fun _ h => h)
        (fun x hx => Or.inl (List.mem_of_mem_eraseIdx hx))
      intro x hx
      simp only [List.mem_append, List.mem_singleton] at hx
      rcases hx with hx | rfl
      · exact Or.inl hx
      · exact Or.inr trivial
  | deliver i =>
    simp only [TopicListWorld.next] at h
    split at h
    · rename_i hsome
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, hx, rfl⟩ := h
      obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hsome
      have hxm : x ∈ w.inbox := List.mem_of_getElem? hx
      have m := hi.on s hs
      have base : TlInv { w with inbox := w.inbox.eraseIdx i } := by
        refine hi.frame rfl rfl hi.distinct rfl (fun y hy => hi.inbox y (List.mem_of_mem_eraseIdx hy)) hi.effects
          (fun h => by rw [hs] at h; cases h) ?_
        intro s' hs'; rw [hs] at hs'; cases hs'
        exact m.shrink m.nodup (fun _ h => h) (fun _ h => h) (fun y hy => Or.inl (List.mem_of_mem_eraseIdx hy))
          (fun _ h => h) (fun _ h => Or.inl h)
      refine base.feed x (hi.inbox x hxm) ?_
      intro s' hs'
      rw [show ({ w with inbox := w.inbox.eraseIdx i } : TopicListWorld).core = w.core from rfl, hs] at hs'
      cases hs'
      exact m.inputOk hxm
    · cases h
  | fire i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨t, ht, rfl⟩ := h
    obtain ⟨s, hs⟩ := hi.core_some (Or.inr (Or.inr (Or.inr (ne_nil_of_getElem? ht))))
    refine hi.frame rfl rfl hi.distinct rfl ?_ hi.effects (fun h => by rw [hs] at h; cases h) ?_
    · intro x hx
      simp only [List.mem_append, List.mem_singleton] at hx
      rcases hx with hx | rfl
      · exact hi.inbox x hx
      · trivial
    · intro s' hs'; rw [hs] at hs'; cases hs'
      refine (hi.on s hs).shrink (hi.on s hs).nodup (fun _ h => h) (fun _ h => h) ?_ (fun _ h => h)
        (fun _ h => Or.inl h)
      intro x hx
      simp only [List.mem_append, List.mem_singleton] at hx
      rcases hx with hx | rfl
      · exact Or.inl hx
      · exact Or.inr trivial
  | want peer =>
    simp only [TopicListWorld.next] at h
    split at h
    · split at h
      · cases h; exact hi.feed _ trivial (fun _ _ => inputOk_inert trivial)
      · cases h
    · cases h
  | unwant =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    exact hi.feed _ trivial (fun _ _ => inputOk_inert trivial)
  | viewOn peer =>
    simp only [TopicListWorld.next] at h
    split at h
    · cases h
    · cases h
      exact hi.server hi.wf hi.live (fun _ h => h) hi.distinct rfl rfl rfl rfl rfl rfl rfl
  | viewOff peer =>
    simp only [TopicListWorld.next] at h
    split at h
    · cases h
      exact hi.server hi.wf hi.live (fun _ h => h) hi.distinct rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | create peer thread =>
    simp only [TopicListWorld.next, TopicListWorld.brought] at h
    split at h
    · cases h
    · rename_i hn
      cases h
      simp only [Bool.or_eq_true, not_or, Bool.not_eq_true, TopicListWorld.onServer, List.any_eq_false,
        Bool.and_eq_true, beq_iff_eq, not_and, List.contains_iff_mem] at hn
      obtain ⟨hns, hnd⟩ := hn
      refine hi.server ⟨?_, ?_⟩ ?_ (fun _ h => h) (nodup_merge hi.distinct _) rfl rfl rfl rfl rfl rfl rfl
      · simp only [List.map_append, List.map_cons, List.map_nil]
        refine List.nodup_append.mpr ⟨hi.wf.1, by simp, ?_⟩
        intro a ha b hb hab
        simp only [List.mem_singleton] at hb; subst hb
        obtain ⟨u, hu, rfl⟩ := List.mem_map.mp ha
        simp only [Prod.mk.injEq] at hab
        exact hns u hu hab.1 hab.2
      · intro t ht
        simp only [List.mem_append, List.mem_singleton] at ht
        rcases ht with ht | rfl
        · exact hi.wf.2 t ht
        · rfl
      · intro t ht
        simp only [List.mem_append, List.mem_singleton] at ht
        rcases ht with ht | rfl
        · exact hi.live t ht
        · exact hnd
  | move peer thread =>
    simp only [TopicListWorld.next, TopicListWorld.brought, Option.map_eq_some_iff] at h
    obtain ⟨t0, ht0, rfl⟩ := h
    have hm := List.find?_some ht0
    simp only [Bool.and_eq_true, beq_iff_eq] at hm
    have hf : ∀ u ∈ w.topics,
        (if u.peer == peer && u.thread == thread then
          { t0 with key := { timestamp := w.nextDate, messageId := 0, thread } } else u).peer = u.peer ∧
        (if u.peer == peer && u.thread == thread then
          { t0 with key := { timestamp := w.nextDate, messageId := 0, thread } } else u).thread = u.thread ∧
        (if u.peer == peer && u.thread == thread then
          { t0 with key := { timestamp := w.nextDate, messageId := 0, thread } } else u).key.thread =
        (if u.peer == peer && u.thread == thread then
          { t0 with key := { timestamp := w.nextDate, messageId := 0, thread } } else u).thread := by
      intro u hu
      split
      · rename_i hc
        simp only [Bool.and_eq_true, beq_iff_eq] at hc
        exact ⟨hm.1.trans hc.1.symm, hm.2.trans hc.2.symm, hm.2.symm⟩
      · exact ⟨rfl, rfl, hi.wf.2 u hu⟩
    exact hi.server (wf_map hi.wf hf) (live_map hi.live fun u hu => ⟨(hf u hu).1, (hf u hu).2.1⟩)
      (fun _ h => h) (nodup_merge hi.distinct _) rfl rfl rfl rfl rfl rfl rfl
  | read peer thread readId =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    have hf : ∀ u ∈ w.topics,
        (if u.peer == peer && u.thread == thread then { u with readId } else u).peer = u.peer ∧
        (if u.peer == peer && u.thread == thread then { u with readId } else u).thread = u.thread ∧
        (if u.peer == peer && u.thread == thread then { u with readId } else u).key.thread =
        (if u.peer == peer && u.thread == thread then { u with readId } else u).thread := by
      intro u hu
      split
      · exact ⟨rfl, rfl, hi.wf.2 u hu⟩
      · exact ⟨rfl, rfl, hi.wf.2 u hu⟩
    have hwf := wf_map hi.wf hf
    have hlive := live_map hi.live fun u hu => ⟨(hf u hu).1, (hf u hu).2.1⟩
    split
    · exact hi.server hwf hlive (fun _ h => h) (nodup_merge hi.distinct _) rfl rfl rfl rfl rfl rfl rfl
    · exact hi.server hwf hlive (fun _ h => h) hi.distinct rfl rfl rfl rfl rfl rfl rfl
  | delete peer thread =>
    simp only [TopicListWorld.next] at h
    split at h
    · cases h
      refine hi.server ⟨?_, ?_⟩ ?_ (fun _ h => List.mem_append_left _ h) hi.distinct rfl rfl rfl rfl rfl rfl rfl
      · exact hi.wf.1.sublist (List.filter_sublist.map _)
      · exact fun t ht => hi.wf.2 t (List.mem_filter.mp ht).1
      · intro t ht hd
        obtain ⟨ht, hn⟩ := List.mem_filter.mp ht
        simp only [List.mem_append, List.mem_singleton] at hd
        rcases hd with hd | hd
        · exact hi.live t ht hd
        · simp only [Prod.mk.injEq] at hd
          simp [hd.1, hd.2] at hn
    · cases h

theorem TlInv.killed {w : TopicListWorld} (hi : TlInv w) : TlInv w.killed where
  wf := hi.wf
  live := hi.live
  inbox := by simp [TopicListWorld.killed]
  effects := by simp [TopicListWorld.killed]
  distinct := hi.distinct
  off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩
  on := fun s hs => by simp [TopicListWorld.killed] at hs

theorem TlInv.launched {w : TopicListWorld} (hi : TlInv w) (hc : w.core = none) : TlInv w.launched := by
  obtain ⟨he, hr, hcf, ha, hin, ht⟩ := hi.off hc
  refine { wf := hi.wf, live := hi.live, inbox := hi.inbox, effects := hi.effects, distinct := hi.distinct,
           off := fun h => by simp [TopicListWorld.launched] at h, on := fun s hs => ?_ }
  simp only [TopicListWorld.launched, Option.some.injEq] at hs; subst hs
  have hp : w.launched.pool = [] := by simp [TopicListWorld.pool, TopicListWorld.launched, he, hr]
  have hcar : ∀ c, ¬ Carrier w.launched initial c := by
    intro c hc; rcases hc with ⟨_, _, h⟩ | ⟨_, h, _⟩ | ⟨_, _, h, _⟩
    · simp [TopicListWorld.launched, hin] at h
    · simp [initial] at h
    · simp [TopicListWorld.launched, he] at h
  have hch : ∀ τ X, ¬ ChainHas w.launched τ X := by
    intro τ X hc; rcases hc with ⟨_, h⟩ | ⟨_, h⟩ | ⟨_, h⟩
    · simp [TopicListWorld.launched, he] at h
    · simp [TopicListWorld.launched, hcf] at h
    · simp [TopicListWorld.launched, hin] at h
  exact { nodup := by rw [hp]; exact List.nodup_nil, poolAns := by simp [hp], poolCarrier := by simp [hp],
          freshPool := by simp [hp], freshAns := by simp [TopicListWorld.launched, ha],
          freshCarrier := fun c h => absurd h (hcar c), freshRun := by simp [initial],
          freshChain := fun τ X h => absurd h (hch τ X),
          exclPage := by simp [TopicListWorld.launched, hin], exclCommit := by simp [TopicListWorld.launched, he],
          exclChain := fun τ X h => absurd h (hch τ X) }

theorem TlInv.resetLists {w : TopicListWorld} (hi : TlInv w) : TlInv w.resetLists :=
  hi.frame rfl rfl List.nodup_nil rfl hi.inbox hi.effects
    (fun h => let ⟨h1, h2, h3, _, h5, h6⟩ := hi.off h; ⟨h1, h2, h3, rfl, h5, h6⟩)
    (fun s hs => (hi.on s hs).shrink (hi.on s hs).nodup (fun _ h => h)
      (fun _ h => by simp [TopicListWorld.resetLists] at h) (fun _ h => Or.inl h) (fun _ h => h) (fun _ h => Or.inl h))

theorem TlInv.afterMain {w : TopicListWorld} (hi : TlInv w) (main : World) (c : Choice)
    (hl : c = .launch → w.core = none) (hf : main.store.state = none → w.core = none) :
    TlInv (w.afterMain main c) := by
  unfold TopicListWorld.afterMain
  split
  · exact hi.killed
  · split
    · exact hi.launched (hl rfl)
    · exact hi
  · split
    · exact hi.resetLists
    · exact hi
  · split
    · rename_i hcond
      simp only [Bool.and_eq_true] at hcond
      exact hi.resetLists.launched (hf (Option.isNone_iff_eq_none.mp hcond.2))
    · exact hi
  · exact hi

/-! ### The combined world -/

theorem tl_feed_core_isSome (w : TopicListWorld) (x : Input Token) : (w.feed x).core.isSome = w.core.isSome := by
  unfold TopicListWorld.feed; split <;> simp_all

theorem tl_feed_store (w : TopicListWorld) (x : Input Token) : (w.feed x).store = w.store := by
  unfold TopicListWorld.feed; split <;> rfl

theorem tl_perform_core (w : TopicListWorld) (e : Effect Token) : (w.performEffect e).core = w.core := by
  cases e <;> simp only [TopicListWorld.performEffect] <;> (try split) <;> (try split) <;> rfl

/-- A topic-list step keeps whether its core runs. -/
theorem tl_next_core_isSome {w w' : TopicListWorld} {c : TlChoice} (h : w.next c = some w') :
    w'.core.isSome = w.core.isSome := by
  cases c <;> simp only [TopicListWorld.next] at h <;> (repeat (split at h)) <;>
    (try simp only [Option.map_eq_some_iff, Option.some.injEq] at h) <;> (try obtain ⟨_, _, h⟩ := h) <;>
    (try subst h) <;> (try contradiction)
  all_goals simp [tl_feed_core_isSome, tl_perform_core, TopicListWorld.brought]

theorem tl_step_main {w w' : TWorld} {c : TlChoice} (h : w.next (.tl c) = some w') : w'.main = w.main := by
  simp only [TWorld.next, Option.map_eq_some_iff] at h
  obtain ⟨tl, _, rfl⟩ := h; rfl

theorem tl_main_reachable {w : TWorld} (h : TReachable w) : Reachable w.main := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit topics nextDate hn hd hc _ _ =>
    exact Reachable.initial shape baseDate limits policy ptsTotalLimit hn hd hc
  | fresh shape baseDate limits policy ptsTotalLimit resetPage topics nextDate hn hd hc _ _ =>
    exact Reachable.fresh shape baseDate limits policy ptsTotalLimit resetPage hn hd hc
  | step _ hs ih =>
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [TWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, hm, rfl⟩ := hc
      exact Reachable.step ih (Step.next c hm)
    | tl c => rw [tl_step_main hc]; exact ih

/-- The topic lists' invariant, and their core running exactly when the app's does and the store has a state (M8a). -/
structure TInv (w : TWorld) : Prop where
  tl : TlInv w.tl
  link : w.tl.core.isSome = (w.main.core.isSome && w.main.store.state.isSome)

theorem TInv.step {w w' : TWorld} (ti : TInv w) (inv : Proofs.Inv w.main) (hs : TStep w w') : TInv w' := by
  obtain ⟨c, hc⟩ := hs
  cases c with
  | main c =>
    simp only [TWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, hm, rfl⟩ := hc
    have hnone : w.main.store.state = none → w.tl.core = none := fun hn => by
      have := ti.link; rw [hn] at this; simpa using this
    refine ⟨ti.tl.afterMain w.main c ?_ hnone, ?_⟩
    · rintro rfl
      simp only [World.next] at hm
      split at hm
      · rename_i hnone'
        have := ti.link; rw [Option.isNone_iff_eq_none.mp hnone'] at this; simpa using this
      · cases hm
    · by_cases hk : c = .kill
      · subst hk
        simp only [World.next] at hm
        split at hm
        · cases hm; simp [TopicListWorld.afterMain, TopicListWorld.killed, World.killed]
        · cases hm
      · by_cases hl : c = .launch
        · subst hl
          simp only [World.next] at hm
          split at hm
          · rename_i hnone'
            cases hm
            have hcn : w.tl.core = none := by
              have := ti.link; rw [Option.isNone_iff_eq_none.mp hnone'] at this; simpa using this
            by_cases hst : w.main.store.state.isSome = true
            · simp [TopicListWorld.afterMain, TopicListWorld.launched, launched_core_isSome, Proofs.launched_store, hst]
            · simp [TopicListWorld.afterMain, hcn, Proofs.launched_store, hst]
          · cases hm
        · by_cases hfl : ∃ i, c = .commitFirstLaunch i
          · obtain ⟨i, rfl⟩ := hfl
            obtain ⟨hx, hwr, hskip⟩ := commitFirstLaunch_state hm
            have hcore' := commitFirstLaunch_core hm
            by_cases hn : w.main.store.state = none
            · have hcm : w.main.core.isSome = true := by
                cases hco : w.main.core with
                | some _ => rfl
                | none => have := (inv.resets.firstIdle hco).2; rw [this] at hx; simp at hx
              simp [TopicListWorld.afterMain, TopicListWorld.launched, hx, hn, hcore', hcm, hwr hn]
            · have hafter : w.tl.afterMain w.main (.commitFirstLaunch i) = w.tl := by
                simp [TopicListWorld.afterMain, hn]
              simp only; rw [hafter, hcore', hskip hn]; exact ti.link
          · have hcore : (w.tl.afterMain w.main c).core = w.tl.core := by
              unfold TopicListWorld.afterMain
              split
              · exact absurd rfl hk
              · exact absurd rfl hl
              · split <;> rfl
              · exact absurd ⟨_, rfl⟩ hfl
              · rfl
            simp only; rw [hcore, next_link inv hm hk hl (fun i h => hfl ⟨i, h⟩)]; exact ti.link
  | tl c =>
    simp only [TWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨tl, htl, rfl⟩ := hc
    exact ⟨ti.tl.next htl, by simp only; rw [tl_next_core_isSome htl]; exact ti.link⟩

theorem tInv_always {w : TWorld} (h : TReachable w) : TInv w := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit topics nextDate _ _ _ hwf _ =>
    exact { tl := { wf := hwf, live := by simp, inbox := by simp, effects := by simp, distinct := List.nodup_nil,
                    off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩, on := fun s hs => by simp at hs },
            link := by simp [World.initial] }
  | fresh shape baseDate limits policy ptsTotalLimit resetPage topics nextDate _ _ _ hwf _ =>
    exact { tl := { wf := hwf, live := by simp, inbox := by simp, effects := by simp, distinct := List.nodup_nil,
                    off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩, on := fun s hs => by simp at hs },
            link := by simp [World.fresh, World.initial] }
  | step hr hs ih => exact ih.step (Proofs.inv_of_reachable (tl_main_reachable hr)) hs

theorem tlInv_always {w : TWorld} (h : TReachable w) : TlInv w.tl := (tInv_always h).tl

/-- The topic lists' machine has not started while the store has no state (M8a). -/
theorem tl_silent_before_state {w : TWorld} (h : TReachable w) : w.main.store.state = none → w.tl.core = none := by
  intro hn; have := (tInv_always h).link; rw [hn] at this; simpa using this

/-! ### The theorems -/

theorem tl_commit_guarded (w : TopicListWorld) (token : Token) (plan : TopicList.Plan Token)
    (hg : w.store.boundaryOf plan.hole.peer ≠ plan.hole.boundary) :
    (w.performEffect (.commit token plan)).store = w.store := by
  simp only [TopicListWorld.performEffect]
  split
  · rename_i hole page _
    split
    · rename_i hc
      simp only [Bool.and_eq_true, beq_iff_eq] at hc
      obtain ⟨rfl, hb⟩ := hc
      exact absurd hb hg
    · rfl
  · rfl

theorem ext_leaves_topicList (w : World) (tl : TopicListWorld) :
    ∀ c ∈ [Choice.extLaunch, .extKill], tl.afterMain w c = tl := by
  intro c hc; simp at hc; rcases hc with rfl | rfl <;> rfl

theorem ext_choice_leaves_topicList (w : World) (tl : TopicListWorld) (i : Nat) :
    tl.afterMain w (.extPerform i) = tl ∧ tl.afterMain w (.extAnswer i) = tl ∧ tl.afterMain w (.extFail i) = tl ∧
      tl.afterMain w (.extDeliver i) = tl ∧ tl.afterMain w (.extFire i) = tl := ⟨rfl, rfl, rfl, rfl, rfl⟩

/-- A commit removes only topics the server deleted. -/
theorem removed_deleted_always {w : TWorld} (h : TReachable w) :
    ∀ t plan, TopicList.Effect.commit t plan ∈ w.tl.effects → ∀ x ∈ plan.removed, (plan.hole.peer, x) ∈ w.tl.deleted :=
  fun _ _ he => (tlInv_always h).effects _ he

/-- What a topic-list step does to the store: nothing to the topics, a merge, or a page's write that removes only
deleted threads of its hole's peer and not its page's own. -/
theorem tl_store_step {w w' : TopicListWorld} (hi : TlInv w) {c : TlChoice} (hs : w.next c = some w') :
    w'.store.topics = w.store.topics ∨ (∃ t, w'.store = w.store.merge t) ∨
      ∃ h page removed, w'.store = w.store.write h page removed ∧ (∀ x ∈ removed, (h.peer, x) ∈ w.deleted) ∧
        ∀ p, page = some p → p.thread ∉ removed := by
  cases c with
  | perform i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at hs
    obtain ⟨e, he, rfl⟩ := hs
    have hmem : e ∈ w.effects := List.mem_of_getElem? he
    cases e with
    | commit τ plan =>
      obtain ⟨s, hsome⟩ := hi.core_some (Or.inl (ne_nil_of_getElem? he))
      have hx := (hi.on s hsome).exclCommit τ plan hmem
      have hrem := hi.effects _ hmem
      simp only [TopicListWorld.performEffect]
      split
      · rename_i k hole page hf
        split
        · rename_i hc
          simp only [Bool.and_eq_true, beq_iff_eq] at hc
          obtain ⟨rfl, -⟩ := hc
          have hk : k = plan.content := by simpa using List.find?_some hf
          exact Or.inr (Or.inr ⟨_, _, _, rfl, hrem, hx _ (List.mem_of_find?_eq_some hf) hk⟩)
        · exact Or.inl rfl
      · exact Or.inl rfl
    | send => exact Or.inl rfl
    | confirm => exact Or.inl rfl
    | startTimer => exact Or.inl rfl
    | cancel => exact Or.inl rfl
  | answer i | fail i | answerConfirm i | failConfirm i | fire i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at hs
    obtain ⟨_, _, rfl⟩ := hs
    exact Or.inl rfl
  | deliver i =>
    simp only [TopicListWorld.next] at hs
    split at hs
    · simp only [Option.map_eq_some_iff] at hs
      obtain ⟨x, _, rfl⟩ := hs
      exact Or.inl (by rw [tl_feed_store])
    · cases hs
  | want peer =>
    simp only [TopicListWorld.next] at hs
    split at hs
    · split at hs
      · cases hs; exact Or.inl (by rw [tl_feed_store])
      · cases hs
    · cases hs
  | unwant =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at hs
    obtain ⟨_, _, rfl⟩ := hs
    exact Or.inl (by rw [tl_feed_store])
  | viewOn peer | viewOff peer =>
    simp only [TopicListWorld.next] at hs
    split at hs <;> cases hs <;> exact Or.inl rfl
  | create peer thread =>
    simp only [TopicListWorld.next] at hs
    split at hs
    · cases hs
    · cases hs; exact Or.inr (Or.inl ⟨_, rfl⟩)
  | move peer thread =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at hs
    obtain ⟨_, _, rfl⟩ := hs
    exact Or.inr (Or.inl ⟨_, rfl⟩)
  | read peer thread readId =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at hs
    obtain ⟨_, _, rfl⟩ := hs
    split
    · exact Or.inr (Or.inl ⟨_, rfl⟩)
    · exact Or.inl rfl
  | delete peer thread =>
    simp only [TopicListWorld.next] at hs
    split at hs
    · cases hs; exact Or.inl rfl
    · cases hs

/-- Topic-list steps never drop a stored topic the server still has (the account reset is an M3 step and wipes the
store by design). -/
theorem removes_only_deleted {w w' : TWorld} (h : TReachable w) {c : TlChoice} (hs : w.next (.tl c) = some w') :
    ∀ t ∈ w.tl.store.topics, w'.tl.store.find t.peer t.thread = none → (t.peer, t.thread) ∈ w.tl.deleted := by
  have hi := tlInv_always h
  simp only [TWorld.next, Option.map_eq_some_iff] at hs
  obtain ⟨tl, htl, rfl⟩ := hs
  intro t ht hnone
  have hf := find_of_mem hi.distinct ht
  rcases tl_store_step hi htl with hsame | ⟨u, hu⟩ | ⟨hole, page, removed, hw, hdel, hp⟩
  · simp only [TopicListStore.find, hsame] at hnone
    unfold TopicListStore.find at hf; rw [hf] at hnone; cases hnone
  · obtain ⟨_, h', _⟩ := find_merge hf u
    simp only at hnone; rw [hu, h'] at hnone; cases hnone
  · simp only at hnone; rw [hw] at hnone
    obtain ⟨hpeer, hmem⟩ := (find_write hi.distinct ht hole page removed hp).1 hnone
    rw [hpeer]; exact hdel _ hmem

/-- Topic-list steps never lower a stored topic's read id. -/
theorem read_never_lowered {w w' : TWorld} (h : TReachable w) {c : TlChoice} (hs : w.next (.tl c) = some w') :
    ∀ t ∈ w.tl.store.topics, ∀ u, w'.tl.store.find t.peer t.thread = some u → t.readId ≤ u.readId := by
  have hi := tlInv_always h
  simp only [TWorld.next, Option.map_eq_some_iff] at hs
  obtain ⟨tl, htl, rfl⟩ := hs
  intro t ht u hu
  have hf := find_of_mem hi.distinct ht
  rcases tl_store_step hi htl with hsame | ⟨v, hv⟩ | ⟨hole, page, removed, hw, _, hp⟩
  · simp only [TopicListStore.find, hsame] at hu
    unfold TopicListStore.find at hf; rw [hf] at hu; cases hu; exact Nat.le_refl _
  · obtain ⟨u', h', hle⟩ := find_merge hf v
    simp only at hu; rw [hv, h'] at hu; cases hu; exact hle
  · simp only at hu; rw [hw] at hu
    exact (find_write hi.distinct ht hole page removed hp).2 u hu

end Model

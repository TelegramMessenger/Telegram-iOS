import Proofs.World.Commit
import Proofs.World.Chats

/-! Agreement outside the store's holes (the M2b world). An id is hidden when it lies in a hole of the chat it was
created in (`hiddenB`); `AgreesH` is Agrees' two clauses for every id that is not hidden, and with every stored message
in its id's chat (`PeersTrue`) it is the world's `Agrees` (`agrees_of_agreesH`). A commit's lemmas (`Commit.lean`) are
about a store that agrees strictly: `shadow` is the store with every hidden id as the server has it, which agrees
strictly (`shadow_strict`), and a plan applied to both leaves every id they agreed on agreeing (`apply_congr`). -/

namespace Proofs

open Model SyncCore SyncCore.Account

/-- The id lies in a hole of the chat it was created in. -/
def hiddenB (store : Store) (s : Server) (id : Nat) : Bool :=
  match creationChat s.accountLog id with
  | some c => store.inHole c.toPeerId id
  | none => false

/-- Agrees' clauses at pts `P` for one id. -/
def ClausesAt (store : Store) (P : Nat) (s : Server) (id : Nat) : Prop :=
  ((∀ e ∈ s.accountLog, P < e.pts → e.touches id = false) → store.message id = s.record id) ∧
  ((s.record id).isSome → (∃ e ∈ s.accountLog, e.pts ≤ P ∧ e.creates id = true) → (store.message id).isSome)

/-- Agreement outside the holes. A store without a state (before a first launch's reset, M8a) holds no message. -/
def AgreesH (store : Store) (s : Server) : Prop :=
  (store.state = none → ∀ id, store.message id = none) ∧ ∀ id, hiddenB store s id = true ∨ ClausesAt store store.pts s id

/-- Every stored message is in the chat its id was created in. -/
def PeersTrue (store : Store) (s : Server) : Prop :=
  ∀ id m, store.message id = some m → ∃ c, creationChat s.accountLog id = some c ∧ c.toPeerId = m.peer

theorem agreesAt_of_clauses {store : Store} {P : Nat} {s : Server} (h : ∀ id, ClausesAt store P s id) :
    AgreesAt store P s :=
  ⟨fun id hu => (h id).1 hu, fun id hr hc => (h id).2 hr hc⟩

theorem clauses_of_agreesAt {store : Store} {P : Nat} {s : Server} (h : AgreesAt store P s) (id : Nat) :
    ClausesAt store P s id :=
  ⟨h.1 id, h.2 id⟩

/-- Hidden, with something on either side: excused. -/
theorem excused_of_hidden {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {store : Store} (hp : PeersTrue store s) {id : Nat} (hh : hiddenB store s id = true)
    (hsome : (store.message id).isSome ∨ (s.record id).isSome) : store.excused s id = true := by
  unfold hiddenB at hh
  cases hcc : creationChat s.accountLog id with
  | none => rw [hcc] at hh; cases hh
  | some c =>
    rw [hcc] at hh
    unfold Store.excused
    rcases hsome with hs | hs
    · obtain ⟨m, hm⟩ := Option.isSome_iff_exists.mp hs
      obtain ⟨c', hc', hpeer⟩ := hp id m hm
      rw [hcc] at hc'; cases hc'
      simp [hm, ← hpeer, hh]
    · obtain ⟨v, hv⟩ := Option.isSome_iff_exists.mp hs
      unfold Server.record at hv
      obtain ⟨msg, hmsg, rfl⟩ := Option.map_eq_some_iff.mp hv
      have := creationChat_of_record h hmsg
      rw [hcc] at this; cases this
      unfold Server.record
      simp [hmsg, StoredMessage.ofMessage, hh]

theorem agrees_of_agreesH {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {store : Store} (ha : AgreesH store s) (hp : PeersTrue store s) : Agrees store s := by
  obtain ⟨_, hids⟩ := ha
  refine ⟨?_, ?_⟩
  · intro id hu
    rcases hids id with hh | hcl
    · by_cases hs : (store.message id).isSome ∨ (s.record id).isSome
      · exact .inr (excused_of_hidden h hp hh hs)
      · simp only [not_or, Bool.not_eq_true, Option.isSome_eq_false_iff, Option.isNone_iff_eq_none] at hs
        exact .inl (by rw [hs.1, hs.2])
    · exact .inl (hcl.1 hu)
  · intro id hr hcr
    rcases hids id with hh | hcl
    · exact .inr (excused_of_hidden h hp hh (.inr hr))
    · exact .inl (hcl.2 hr hcr)

/-! ### Plans act per id -/

def putStep (id : Nat) (acc : Option StoredMessage) (r : MessageRecord Unit) : Option StoredMessage :=
  if r.key.id = id then some (StoredMessage.ofRecord r) else acc

theorem message_apply (store : Store) (p : WritePlan Unit) (id : Nat) :
    (store.apply p).message id = p.updates.toList.foldl (stepU id) (p.messages.toList.foldl (putStep id) (store.message id)) := by
  rw [apply_message, ← Array.foldl_toList, update_fold, ← Array.foldl_toList, put_fold]
  rfl

/-- A plan leaves an id two stores agree on agreeing. -/
theorem apply_congr {a b : Store} (p : WritePlan Unit) {id : Nat} (h : a.message id = b.message id) :
    (a.apply p).message id = (b.apply p).message id := by
  rw [message_apply, message_apply, h]

theorem apply_holes (store : Store) (p : WritePlan Unit) : (store.apply p).holes = store.holes := by
  unfold Store.apply
  have hc : ∀ (st : Store), (p.updates.foldl Store.applyUpdate (p.messages.foldl Store.put st)).holes = st.holes := by
    intro st
    rw [← Array.foldl_toList, ← Array.foldl_toList]
    have hu : ∀ (us : List (UpdateRecord Unit)) (x : Store), (us.foldl Store.applyUpdate x).holes = x.holes := by
      intro us; induction us with
      | nil => intro x; rfl
      | cons u rest ih =>
        intro x; simp only [List.foldl_cons]; rw [ih]
        unfold Store.applyUpdate
        split
        · rfl
        · unfold Store.edit; split <;> rfl
        · rw [← Array.foldl_toList]
          rename_i ids _
          have he : ∀ (l : List Nat) (y : Store), (l.foldl Store.erase y).holes = y.holes := by
            intro l; induction l with
            | nil => intro y; rfl
            | cons i rest ih => intro y; simp only [List.foldl_cons]; rw [ih]; rfl
          exact he _ _
        · rfl
        · rfl
    have hm : ∀ (rs : List (MessageRecord Unit)) (x : Store), (rs.foldl Store.put x).holes = x.holes := by
      intro rs; induction rs with
      | nil => intro x; rfl
      | cons r rest ih => intro x; simp only [List.foldl_cons]; rw [ih]; rfl
    rw [hu, hm]
  split <;> simp [hc]

theorem hidden_apply (store : Store) (s : Server) (p : WritePlan Unit) (id : Nat) :
    hiddenB (store.apply p) s id = hiddenB store s id := by
  unfold hiddenB Store.inHole; rw [apply_holes]

/-! ### The shadow: the store with every hidden id as the server has it -/

def serverMessages (s : Server) : List Message := (s.chats.filter (!·.peer.isChannel)).flatMap (·.messages)

/-- The store with every id `q` picks as the server `s` has it. -/
def patch (store : Store) (s : Server) (q : Nat → Bool) : Store :=
  { store with
    messages := store.messages.filter (fun x => !q x.1) ++
      ((serverMessages s).filter (fun m => q m.id)).map (fun m => (m.id, StoredMessage.ofMessage m)) }

def shadow (store : Store) (s : Server) : Store := patch store s (hiddenB store s)

theorem find?_filter_of {α : Type} (l : List α) (p q : α → Bool) (h : ∀ x, p x = true → q x = true) :
    (l.filter q).find? p = l.find? p := by
  induction l with
  | nil => rfl
  | cons x rest ih =>
    by_cases hq : q x = true
    · simp only [List.filter_cons, hq, ↓reduceIte, List.find?_cons, ih]
    · have hp : p x = false := by
        cases hpx : p x
        · rfl
        · exact absurd (h x hpx) hq
      simp only [List.filter_cons, hq, Bool.false_eq_true, ↓reduceIte, List.find?_cons, hp, ih]

theorem findSome?_find? (l : List ChatState) (id : Nat) :
    l.findSome? (fun st => st.messages.find? (·.id == id)) = (l.flatMap (·.messages)).find? (·.id == id) := by
  induction l with
  | nil => rfl
  | cons st rest ih =>
    simp only [List.findSome?_cons, List.flatMap_cons, List.find?_append, ih]
    cases st.messages.find? (·.id == id) <;> rfl

theorem record_eq (s : Server) (id : Nat) :
    s.record id = ((serverMessages s).find? (·.id == id)).map StoredMessage.ofMessage := by
  unfold Server.record Server.accountMessage? serverMessages
  rw [findSome?_find?]

theorem patch_message (store : Store) (s : Server) (q : Nat → Bool) (id : Nat) :
    (patch store s q).message id = if q id then s.record id else store.message id := by
  unfold patch Store.message
  dsimp only
  rw [List.find?_append, List.find?_map, record_eq]
  by_cases hh : q id = true
  · rw [List.find?_eq_none.mpr]
    · simp only [Option.none_or, hh, ↓reduceIte]
      rw [Option.map_map]
      have hcomp : ((fun x : Nat × StoredMessage => x.fst == id) ∘ fun m : Message => (m.id, StoredMessage.ofMessage m)) =
          (fun x : Message => x.id == id) := rfl
      rw [hcomp, find?_filter_of _ _ _ (fun m hm => by simp at hm; rw [hm]; exact hh)]
      rfl
    · intro x hx hp
      simp only [List.mem_filter] at hx
      simp at hp; rw [hp] at hx; simp [hh] at hx
  · have hh' : q id = false := by simpa using hh
    simp only [hh', Bool.false_eq_true, ↓reduceIte]
    have hf : (List.filter (fun x => !q x.fst) store.messages).find? (fun x => x.fst == id) =
        store.messages.find? (fun x => x.fst == id) :=
      find?_filter_of _ _ _ (fun x hx => by simp at hx; rw [hx]; simp [hh'])
    rw [hf]
    cases hfs : store.messages.find? (fun x => x.fst == id) with
    | some v => rfl
    | none =>
      have hn : List.find? ((fun x : Nat × StoredMessage => x.fst == id) ∘ fun m : Message => (m.id, StoredMessage.ofMessage m))
          (List.filter (fun m => q m.id) (serverMessages s)) = none := by
        apply List.find?_eq_none.mpr
        intro m hm hp
        simp only [List.mem_filter] at hm
        simp [Function.comp] at hp
        rw [hp, hh'] at hm; exact absurd hm.2 (by simp)
      rw [hn]; rfl

theorem shadow_message (store : Store) (s : Server) (id : Nat) :
    (shadow store s).message id = if hiddenB store s id then s.record id else store.message id :=
  patch_message store s _ id

theorem shadow_state (store : Store) (s : Server) : (shadow store s).state = store.state := rfl

theorem shadow_pts (store : Store) (s : Server) : (shadow store s).pts = store.pts := rfl

theorem shadow_strict {store : Store} {s : Server} (ha : AgreesH store s) (hst : store.state.isSome) :
    AgreesStrict (shadow store s) s := by
  obtain ⟨_, hids⟩ := ha
  refine ⟨hst, agreesAt_of_clauses fun id => ?_⟩
  rw [shadow_pts]
  unfold ClausesAt
  rw [shadow_message]
  by_cases hh : hiddenB store s id = true
  · rw [if_pos hh]
    exact ⟨fun _ => rfl, fun hr _ => hr⟩
  · rw [if_neg hh]
    rcases hids id with h | h
    · exact absurd h hh
    · exact h

/-- The store and its shadow agree on every id that is not hidden. -/
theorem shadow_agrees_visible (store : Store) (s : Server) {id : Nat} (hh : hiddenB store s id = false) :
    (shadow store s).message id = store.message id := by
  rw [shadow_message, hh]; rfl

/-! ### A commit on the server the shadow agrees with -/

theorem apply_pts_eq (a b : Store) (p : WritePlan Unit) (h : a.state = b.state) : (a.apply p).pts = (b.apply p).pts := by
  unfold Store.pts; rw [apply_state, apply_state, h]

/-- What the shadow agrees with after a plan, the store agrees with outside the holes. -/
theorem agreesH_apply {store : Store} {s : Server} (ha : AgreesH store s) (p : WritePlan Unit)
    (ht : AgreesStrict ((shadow store s).apply p) s) : AgreesH (store.apply p) s := by
  refine ⟨?_, fun id => ?_⟩
  · intro hnone
    have := ht.1; rw [apply_state, shadow_state] at this; rw [apply_state] at hnone
    rw [hnone] at this; cases this
  · rw [hidden_apply]
    by_cases hh : hiddenB store s id = true
    · exact .inl hh
    · right
      have heq := apply_congr p (shadow_agrees_visible store s (by simpa using hh))
      have hc := clauses_of_agreesAt ht.2 id
      rw [apply_pts_eq _ store p (shadow_state store s)] at hc
      unfold ClausesAt at hc ⊢
      rw [heq] at hc; exact hc

/-- A record names the chat its id was created in. -/
def RecordTrue (s : Server) (r : MessageRecord Unit) : Prop :=
  ∃ c, creationChat s.accountLog r.key.id = some c ∧ c.toPeerId = r.key.peer

/-- Every record a plan writes names its id's chat. -/
def RecordsTrue (s : Server) (p : WritePlan Unit) : Prop :=
  (∀ r ∈ p.messages.toList, RecordTrue s r) ∧
  (∀ u ∈ p.updates.toList, ∀ r, (u.kind = .newMessage r ∨ u.kind = .edit r) → RecordTrue s r)

theorem putStep_fold (rs : List (MessageRecord Unit)) (id : Nat) (acc : Option StoredMessage) :
    rs.foldl (putStep id) acc = acc ∨ ∃ r ∈ rs, r.key.id = id ∧ rs.foldl (putStep id) acc = some (StoredMessage.ofRecord r) := by
  induction rs generalizing acc with
  | nil => exact .inl rfl
  | cons r rest ih =>
    simp only [List.foldl_cons]
    rcases ih (putStep id acc r) with h | ⟨r', hr', hid, h⟩
    · rw [h]; unfold putStep
      split
      · rename_i hid; exact .inr ⟨r, List.mem_cons_self .., hid, rfl⟩
      · exact .inl rfl
    · exact .inr ⟨r', List.mem_cons_of_mem r hr', hid, h⟩

theorem stepU_fold (us : List (UpdateRecord Unit)) (id : Nat) (acc : Option StoredMessage) :
    us.foldl (stepU id) acc = acc ∨ us.foldl (stepU id) acc = none ∨
      ∃ u ∈ us, ∃ r, (u.kind = .newMessage r ∨ u.kind = .edit r) ∧ r.key.id = id ∧
        us.foldl (stepU id) acc = some (StoredMessage.ofRecord r) := by
  induction us generalizing acc with
  | nil => exact .inl rfl
  | cons u rest ih =>
    simp only [List.foldl_cons]
    rcases ih (stepU id acc u) with h | h | ⟨u', hu', r', hk, hid, h⟩
    · rw [h]; unfold stepU
      split
      · rename_i r hk; split
        · rename_i hid; exact .inr (.inr ⟨u, List.mem_cons_self .., r, .inl hk, hid, rfl⟩)
        · exact .inl rfl
      · rename_i r hk; split
        · rename_i hid; exact .inr (.inr ⟨u, List.mem_cons_self .., r, .inr hk, hid.1, rfl⟩)
        · exact .inl rfl
      · split
        · exact .inr (.inl rfl)
        · exact .inl rfl
      · exact .inl rfl
      · exact .inl rfl
    · exact .inr (.inl h)
    · exact .inr (.inr ⟨u', List.mem_cons_of_mem u hu', r', hk, hid, h⟩)

theorem peersTrue_apply {store : Store} {s : Server} (hp : PeersTrue store s) {p : WritePlan Unit}
    (hr : RecordsTrue s p) : PeersTrue (store.apply p) s := by
  intro id v hv
  rw [message_apply] at hv
  have fromRecord : ∀ r : MessageRecord Unit, RecordTrue s r → r.key.id = id → some (StoredMessage.ofRecord r) = some v →
      ∃ c, creationChat s.accountLog id = some c ∧ c.toPeerId = v.peer := by
    intro r hrt hid heq
    obtain ⟨c, hc, hpeer⟩ := hrt
    cases heq
    exact ⟨c, hid ▸ hc, hpeer⟩
  rcases stepU_fold p.updates.toList id _ with h | h | ⟨u, hu, r, hk, hid, h⟩
  · rw [h] at hv
    rcases putStep_fold p.messages.toList id (store.message id) with h' | ⟨r, hr', hid, h'⟩
    · rw [h'] at hv; exact hp id v hv
    · rw [h'] at hv; exact fromRecord r (hr.1 r hr') hid hv
  · rw [h] at hv; cases hv
  · rw [h] at hv; exact fromRecord r (hr.2 u hu r hk) hid hv

theorem peersTrue_extend {store : Store} {s s' : Server} (hp : PeersTrue store s) (hext : Extends s s') :
    PeersTrue store s' := by
  obtain ⟨more, hmore⟩ := hext
  intro id m hm
  obtain ⟨c, hc, hpeer⟩ := hp id m hm
  exact ⟨c, by rw [hmore]; exact creationChat_append hc more, hpeer⟩

/-! ### A difference answered by an earlier server -/

theorem record_extend_untouched {shape shape' : Shape} {s s' : Server}     (h : ServerReachable shape s) (h' : ServerReachable shape' s') {more : List LogEntry}
    (hmore : s'.accountLog = s.accountLog ++ more) {id : Nat} (hun : ∀ x ∈ more, x.touches id = false) :
    s'.record id = s.record id := by
  have g := good_of_reachable h
  have g' := good_of_reachable h'
  unfold Server.record
  rw [g'.record id, g.record id, hmore, lastMessage_append_untouched _ _ _ hun]

/-- A message created and gone stays gone. -/
theorem record_none_extend {shape shape' : Shape} {s s' : Server}     (h : ServerReachable shape s) (h' : ServerReachable shape' s') {more : List LogEntry}
    (hmore : s'.accountLog = s.accountLog ++ more) {id : Nat} (hnone : s.record id = none)
    (hcr : ∃ c ∈ s.accountLog, c.creates id = true) : s'.record id = none := by
  have g := good_of_reachable h
  obtain ⟨c, hcOld, hccr⟩ := hcr
  obtain ⟨d, hd, hdt, hlast⟩ := exists_last_touch g.chain.pairwise ⟨c, hcOld, creates_touches hccr⟩
  obtain ⟨pre, post, split⟩ := List.append_of_mem hd
  have hpost : ∀ y ∈ post, y.touches id = false := fun y hy =>
    hlast y (by rw [split]; simp [hy]) ((split ▸ g.chain).split.2 y hy)
  have hlm := lastMessage_split pre post d id hdt hpost
  have hln : lastMessage s.accountLog id = none := by
    have := g.record id; unfold Server.record at hnone; rw [this] at hnone; simpa using hnone
  rw [← split, hln] at hlm
  have hdel : d.deletes id = true := by
    unfold LogEntry.message? at hlm
    cases hev : d.event with
    | newMessage m => simp [hev] at hlm
    | edit m => simp [hev] at hlm
    | delete ch ids => simpa [LogEntry.deletes, LogEntry.touches, LogEntry.ids, hev] using hdt
  exact record_none_of_deletes h' (by rw [hmore]; simp [hd]) hdel

theorem creation_unique {s : Server} (g : GoodLog s) {c₁ c₂ : LogEntry} (h₁ : c₁ ∈ s.accountLog) (h₂ : c₂ ∈ s.accountLog)
    {id : Nat} (hc₁ : c₁.creates id = true) (hc₂ : c₂.creates id = true) : c₁.pts = c₂.pts := by
  apply Nat.le_antisymm
  · apply Nat.le_of_not_lt; intro hlt
    have := g.createdFirst c₁ h₁ c₂ h₂ id hc₁ hlt
    rw [creates_touches hc₂] at this; cases this
  · apply Nat.le_of_not_lt; intro hlt
    have := g.createdFirst c₂ h₂ c₁ h₁ id hc₂ hlt
    rw [creates_touches hc₁] at this; cases this

def touchedBy (more : List LogEntry) (id : Nat) : Bool := more.any (·.touches id)

def createdAfter (log : List LogEntry) (P id : Nat) : Bool := log.any fun e => decide (P < e.pts) && e.creates id

/-- The shadow back at the answering server, for every id touched since that it did not create after `P`. -/
def rollback (S : Store) (s₀ : Server) (more : List LogEntry) (P : Nat) : Store :=
  patch S s₀ (fun id => touchedBy more id && !createdAfter s₀.accountLog P id)

theorem rollback_strict {shape₀ shape : Shape} {s₀ s : Server}     (h₀ : ServerReachable shape₀ s₀) (h : ServerReachable shape s) {more : List LogEntry}
    (hmore : s.accountLog = s₀.accountLog ++ more) {S : Store} (hS : AgreesStrict S s) :
    AgreesStrict (rollback S s₀ more S.pts) s₀ := by
  have g₀ := good_of_reachable h₀
  refine ⟨hS.1, agreesAt_of_clauses fun id => ?_⟩
  have hpts : (rollback S s₀ more S.pts).pts = S.pts := rfl
  rw [hpts]
  unfold ClausesAt
  rw [rollback, patch_message]
  have hcl := clauses_of_agreesAt hS.2 id
  by_cases hq : (touchedBy more id && !createdAfter s₀.accountLog S.pts id) = true
  · rw [if_pos hq]; exact ⟨fun _ => rfl, fun hr _ => hr⟩
  · rw [if_neg hq]
    simp only [Bool.and_eq_true, Bool.not_eq_true', not_and, Bool.not_eq_false] at hq
    constructor
    · intro hun
      have hnc : createdAfter s₀.accountLog S.pts id = false := by
        unfold createdAfter
        rw [List.any_eq_false]
        intro e he hcr
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hcr
        have := hun e he hcr.1
        rw [creates_touches hcr.2] at this; cases this
      have hut : touchedBy more id = false := by
        cases ht : touchedBy more id
        · rfl
        · have := hq ht; rw [hnc] at this; cases this
      have hunMore : ∀ x ∈ more, x.touches id = false := by
        intro x hx
        unfold touchedBy at hut; rw [List.any_eq_false] at hut
        simpa using hut x hx
      rw [← record_extend_untouched h₀ h hmore hunMore]
      apply hcl.1
      intro e he hlt
      rw [hmore] at he
      rcases List.mem_append.mp he with he | he
      · exact hun e he hlt
      · exact hunMore e he
    · intro hr ⟨e, he, hle, hcr⟩
      cases ht : touchedBy more id
      · have hunMore : ∀ x ∈ more, x.touches id = false := by
          intro x hx
          unfold touchedBy at ht; rw [List.any_eq_false] at ht
          simpa using ht x hx
        apply hcl.2
        · rw [record_extend_untouched h₀ h hmore hunMore]; exact hr
        · exact ⟨e, by rw [hmore]; simp [he], hle, hcr⟩
      · have hca := hq ht
        unfold createdAfter at hca
        obtain ⟨e', he', hcr'⟩ := List.any_eq_true.mp hca
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hcr'
        have := creation_unique g₀.toGoodLog he he' hcr hcr'.2
        omega

theorem difference_plan_pts {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {limits : Limits} {basis : AccountState} {a : Answer Unit} {plan : WritePlan Unit} (hle : basis.pts ≤ s.pts)
    (hans : (s.difference limits basis.pts none).toAnswer = some a) (hplan : differencePlan basis a = some plan) :
    ∃ st', plan.state = some st' ∧ st'.pts ≤ s.pts ∧ plan.guard = .state basis := by
  have g := good_of_reachable h
  unfold Server.difference at hans
  by_cases hge : basis.pts ≥ s.pts
  · rw [ite_true_of hge] at hans
    simp only [WireAnswer.toAnswer, accountUpdates_difference, Option.some.injEq] at hans
    subst hans
    simp only [differencePlan, Option.some.injEq] at hplan
    subst hplan
    exact ⟨_, rfl, by simp; omega, rfl⟩
  · rw [ite_false_of hge] at hans
    simp only [isTooLong, Bool.false_eq_true, ↓reduceIte] at hans
    generalize hE : s.accountLog.filter (fun x => decide (x.pts > basis.pts)) = E at hans
    generalize hTk : E.take limits.differenceSlice = T at hans
    have inLog : ∀ e ∈ T, e ∈ s.accountLog := by
      intro e he
      rw [← hTk, ← hE] at he
      exact (List.mem_filter.mp (List.mem_of_mem_take he)).1
    by_cases hlt : T.length < E.length
    · rw [ite_true_of hlt] at hans
      simp only [WireAnswer.toAnswer, accountUpdates_difference, Option.some.injEq] at hans
      subst hans
      simp only [differencePlan, Option.some.injEq] at hplan
      subst hplan
      refine ⟨_, rfl, ?_, rfl⟩
      simp only [WireState.toState]
      cases ht : T.getLast? with
      | none => simp; omega
      | some y => simpa using (g.chain.bounds.2 y (inLog y (List.mem_of_getLast? ht))).2
    · rw [ite_false_of hlt] at hans
      simp only [WireAnswer.toAnswer, accountUpdates_difference, Option.some.injEq] at hans
      subst hans
      simp only [differencePlan, Option.some.injEq] at hplan
      subst hplan
      exact ⟨_, rfl, by simp [WireState.toState, Server.state], rfl⟩


/-- A difference answered by an earlier server `s₀`, committed on a store that agrees outside its holes with the
current server `s`: it still agrees outside its holes, and its pts only rose. -/
theorem differenceH {shape₀ shape : Shape} {s₀ s : Server}     (h₀ : ServerReachable shape₀ s₀) (h : ServerReachable shape s) {more : List LogEntry}
    (hmore : s.accountLog = s₀.accountLog ++ more) {store : Store} (ha : AgreesH store s)
    {st : AccountState} (hst : store.state = some st) (hle : st.pts ≤ s₀.pts) {limits : Limits} {a : Answer Unit}
    {plan : WritePlan Unit} (hans : (s₀.difference limits st.pts none).toAnswer = some a)
    (hplan : differencePlan st a = some plan) :
    AgreesH (store.apply plan) s ∧ st.pts ≤ (store.apply plan).pts := by
  have g₀ := good_of_reachable h₀
  have hS := shadow_strict ha (by rw [hst]; rfl)
  have hSpts : (shadow store s).pts = st.pts := by rw [shadow_pts]; exact pts_of_state hst
  have hR := rollback_strict h₀ h hmore hS
  rw [hSpts] at hR
  have hRst : (rollback (shadow store s) s₀ more st.pts).state = some st := by
    show (shadow store s).state = some st; rw [shadow_state]; exact hst
  obtain ⟨hRa, hRle⟩ := difference_agrees h₀ hR hRst hle hans hplan
  obtain ⟨st', hst', hst'le, _⟩ := difference_plan_pts h₀ hle hans hplan
  have hRpts : ((rollback (shadow store s) s₀ more st.pts).apply plan).pts ≤ s₀.pts := by
    unfold Store.pts; rw [apply_state, hst']; simpa using hst'le
  have hRs := agrees_extend h₀ h hRa hRpts ⟨more, hmore⟩
  have hpeq : ((rollback (shadow store s) s₀ more st.pts).apply plan).pts = (store.apply plan).pts :=
    apply_pts_eq _ _ _ (by rw [hRst, hst])
  have hnew : (store.apply plan).pts = st'.pts := by unfold Store.pts; rw [apply_state, hst']; rfl
  refine ⟨⟨fun hnone => (by rw [apply_state, hst'] at hnone; cases hnone), fun id => ?_⟩, by rw [← hpeq]; exact hRle⟩
  rw [hidden_apply]
  by_cases hh : hiddenB store s id = true
  · exact .inl hh
  · right
    have hvis := shadow_agrees_visible store s (by simpa using hh)
    by_cases hq : (touchedBy more id && !createdAfter s₀.accountLog st.pts id) = true
    · have hqq := Bool.and_eq_true _ _ |>.mp hq
      constructor
      · intro hun
        exfalso
        obtain ⟨x, hx, hxt⟩ := List.any_eq_true.mp hqq.1
        have habove := more_above h₀ h hmore x hx
        have := hun x (by rw [hmore]; simp [hx]) (by rw [hnew]; omega)
        rw [this] at hxt; cases hxt
      · intro hr ⟨c, hcmem, hcle, hccr⟩
        rw [hnew] at hcle
        have hc0 : c ∈ s₀.accountLog := by
          rw [hmore] at hcmem
          rcases List.mem_append.mp hcmem with hcm | hcm
          · exact hcm
          · have := more_above h₀ h hmore c hcm; omega
        have hcP : c.pts ≤ st.pts := by
          apply Nat.le_of_not_lt; intro hlt
          have : createdAfter s₀.accountLog st.pts id = true :=
            List.any_eq_true.mpr ⟨c, hc0, by simp [hlt, hccr]⟩
          have := hqq.2; simp_all
        have hSsome : ((shadow store s).message id).isSome :=
          (clauses_of_agreesAt hS.2 id).2 hr ⟨c, hcmem, by rw [hSpts]; exact hcP, hccr⟩
        rw [hvis] at hSsome
        cases hafter : (store.apply plan).message id with
        | some _ => rfl
        | none =>
          have h0 := difference_deletes_only_gone h₀ hans hplan hSsome hafter
          have := record_none_extend h₀ h hmore h0 ⟨c, hc0, hccr⟩
          rw [this] at hr; cases hr
    · have hRid : (rollback (shadow store s) s₀ more st.pts).message id = store.message id := by
        rw [rollback, patch_message, if_neg hq]; exact hvis
      have heq := apply_congr plan hRid
      have hcl := clauses_of_agreesAt hRs.2 id
      unfold ClausesAt at hcl ⊢
      rw [hpeq, heq] at hcl; exact hcl

/-- A genuine batch committed on a store that agrees outside its holes. -/
theorem batchH {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {store : Store} (ha : AgreesH store s) {st : AccountState} (hst : store.state = some st)
    {groups : Array (UpdateGroup Unit)} (hg : Genuine s groups) (sources : Array Unit) :
    AgreesH (store.apply (batchPlan st groups sources)) s ∧ store.pts ≤ (store.apply (batchPlan st groups sources)).pts := by
  have hst' : (shadow store s).state = some st := by rw [shadow_state]; exact hst
  obtain ⟨hT, hle⟩ := batch_agrees h (shadow_strict ha (by rw [hst]; rfl)) hst' hg (sources := sources)
  refine ⟨agreesH_apply ha _ hT, ?_⟩
  rw [shadow_pts, apply_pts_eq _ store _ (shadow_state store s)] at hle
  exact hle

/-- The extension's plan: the app's with the stored date and seq kept. -/
theorem extensionDifferencePlan_eq {basis : AccountState} {a : Answer Unit} {p : WritePlan Unit}
    (h : extensionDifferencePlan basis a = some p) :
    ∃ q, differencePlan basis a = some q ∧
      p = { q with state := q.state.map ({ · with date := basis.date, seq := basis.seq }) } := by
  unfold extensionDifferencePlan at h
  cases hq : differencePlan basis a with
  | none => rw [hq] at h; cases h
  | some q => rw [hq] at h; simp at h; exact ⟨q, rfl, h.symm⟩

/-- Changing only the date and seq of a plan's state changes neither a message nor the pts it leaves. -/
theorem apply_redate (store : Store) (q : WritePlan Unit) (d e : Nat) :
    (∀ id, (store.apply { q with state := q.state.map ({ · with date := d, seq := e }) }).message id =
      (store.apply q).message id) ∧
    (store.apply { q with state := q.state.map ({ · with date := d, seq := e }) }).pts = (store.apply q).pts ∧
    (store.apply { q with state := q.state.map ({ · with date := d, seq := e }) }).holes = (store.apply q).holes := by
  refine ⟨fun id => by rw [message_apply, message_apply], ?_, by rw [apply_holes, apply_holes]⟩
  unfold Store.pts; rw [apply_state, apply_state]
  cases q.state <;> simp

theorem agreesH_congr {a b : Store} {s : Server} (hm : ∀ id, a.message id = b.message id) (hp : a.pts = b.pts)
    (hh : a.holes = b.holes) (hs : a.state.isSome = b.state.isSome) (ha : AgreesH a s) : AgreesH b s := by
  refine ⟨fun hb id => ?_, fun id => ?_⟩
  · have ha0 : a.state = none := by
      cases h : a.state with
      | none => rfl
      | some _ => rw [hb, h] at hs; cases hs
    rw [← hm id]; exact ha.1 ha0 id
  have hhid : hiddenB b s id = hiddenB a s id := by unfold hiddenB Store.inHole; rw [hh]
  rw [hhid]
  rcases ha.2 id with h | h
  · exact .inl h
  · right; unfold ClausesAt at h ⊢; rw [← hp, ← hm id]; exact h

end Proofs

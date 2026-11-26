import Proofs.World.ServerLaws

/-! What a commit does to Agrees (the M1b plan's Task 6): a batch of genuine pushes applied to a store that agrees
with the server leaves it agreeing at the pts the batch reached, in whatever order its spans came (`batch_agrees`, by
`agreesAt_entry`, the next log entry applied); a difference's answer, from the stored pts, leaves it agreeing at the
answer's pts, slices included (`difference_agrees`, by `gathered_agreesAt`, one message id at a time); agreement
survives the server growing (`agrees_extend`); and neither commit loses a message the server still has. -/

namespace Proofs

open Model SyncCore SyncCore.Account

/-! ### The store's frame -/

theorem message_erase (store : Store) (id x : Nat) :
    (store.erase id).message x = if id = x then none else store.message x := by
  unfold Store.erase Store.message
  by_cases h : id = x
  · subst h
    rw [List.find?_eq_none.mpr]
    · simp
    · intro p hp
      have := (List.mem_filter.mp hp).2
      simp only [bne_iff_ne, ne_eq] at this
      simpa using this
  · simp only [h, ↓reduceIte]
    rw [List.find?_filter]
    congr 2
    funext p
    by_cases hp : p.1 = x
    · simp [hp]; exact fun h' => h h'.symm
    · simp [hp]

theorem message_put (store : Store) (r : MessageRecord H) (x : Nat) :
    (store.put r).message x = if r.key.id = x then some (StoredMessage.ofRecord r) else store.message x := by
  have := message_erase store r.key.id x
  unfold Store.put
  unfold Store.message at this ⊢
  by_cases h : r.key.id = x
  · simp [h]
  · have hb : (r.key.id == x) = false := by simpa using h
    simp only [List.find?_cons, hb, h, ↓reduceIte] at this ⊢
    exact this

theorem message_edit (store : Store) (r : MessageRecord H) (x : Nat) :
    (store.edit r).message x =
      if r.key.id = x ∧ (store.message x).isSome then some (StoredMessage.ofRecord r) else store.message x := by
  unfold Store.edit
  split
  · rename_i h
    rw [message_put]
    by_cases hx : r.key.id = x
    · subst hx; simp [h]
    · simp [hx]
  · rename_i h
    by_cases hx : r.key.id = x
    · subst hx; simp [h]
    · simp [hx]

theorem message_eraseAll (store : Store) (ids : List Nat) (x : Nat) :
    (ids.foldl Store.erase store).message x = if x ∈ ids then none else store.message x := by
  induction ids generalizing store with
  | nil => simp
  | cons id rest ih =>
    simp only [List.foldl_cons]
    rw [ih, message_erase]
    by_cases h2 : x ∈ rest
    · simp [h2]
    · by_cases h1 : id = x
      · subst h1; simp
      · have : x ≠ id := Ne.symm h1
        simp [h2, h1, this]

theorem ofRecord_wire (m : Message) : StoredMessage.ofRecord m.wire.record = StoredMessage.ofMessage m := rfl

theorem applyUpdate_entry (store : Store) (e : LogEntry) (x : Nat) :
    (store.applyUpdate e.update).message x =
      if e.touches x then
        (match e.event with
          | .newMessage m => some (StoredMessage.ofMessage m)
          | .edit m => if (store.message x).isSome then some (StoredMessage.ofMessage m) else none
          | .delete _ _ => none)
      else store.message x := by
  unfold Store.applyUpdate LogEntry.update LogEntry.touches LogEntry.ids
  cases hev : e.event with
  | newMessage m =>
    simp only [LogEvent.kind, message_put, WireMessage.record, Message.wire]
    by_cases h : m.id = x
    · simp [h]; rfl
    · have h' : x ≠ m.id := fun h'' => h h''.symm
      simp [h, h']
  | edit m =>
    simp only [LogEvent.kind, message_edit, WireMessage.record, Message.wire]
    by_cases h : m.id = x
    · subst h
      by_cases hs : (store.message m.id).isSome
      · simp [hs]; rfl
      · simp at hs; simp [hs]
    · have h' : x ≠ m.id := fun h'' => h h''.symm
      simp [h, h']
  | delete c ids =>
    simp only [LogEvent.kind]
    rw [← Array.foldl_toList, message_eraseAll]
    by_cases h : x ∈ ids.toList <;> simp [h]

/-- Agrees' two clauses at pts `P`. -/
def AgreesAt (store : Store) (P : Nat) (s : Server) : Prop :=
  (∀ id, (∀ e ∈ s.accountLog, P < e.pts → e.touches id = false) → store.message id = s.record id) ∧
  (∀ id, (s.record id).isSome → (∃ e ∈ s.accountLog, e.pts ≤ P ∧ e.creates id = true) → (store.message id).isSome)

/-- Agreement without holes (M1b's and M2a's `Agrees`): what a commit's lemmas are about. The world's `Agrees` holds
outside the store's holes; `Proofs/World/Holes.lean` carries it through a store that agrees strictly (`Shadow`). -/
def AgreesStrict (store : Store) (s : Server) : Prop := store.state.isSome ∧ AgreesAt store store.pts s

theorem agrees_iff {store : Store} {s : Server} : AgreesStrict store s ↔ store.state.isSome ∧ AgreesAt store store.pts s :=
  Iff.rfl

theorem LogChain.start_le {p q : Nat} {log : List LogEntry} (h : LogChain p log q) {e : LogEntry} (he : e ∈ log) :
    p + e.ptsCount ≤ e.pts := by
  induction h with
  | nil => simp at he
  | cons hc hep rest ih =>
    rcases List.mem_cons.mp he with rfl | he
    · omega
    · have := ih he; have := (rest.bounds).1; omega

/-- No entry ends inside another's span. -/
theorem LogChain.gap {p q : Nat} {log : List LogEntry} (h : LogChain p log q) {e x : LogEntry}
    (he : e ∈ log) (hx : x ∈ log) (hlt : x.pts < e.pts) : x.pts + e.ptsCount ≤ e.pts := by
  induction h with
  | nil => simp at he
  | cons hc hep rest ih =>
    rename_i p' q' h' rest'
    simp only [List.mem_cons] at he hx
    rcases he with rfl | he <;> rcases hx with rfl | hx
    · omega
    · have := (rest.bounds.2 x hx).1; omega
    · have := rest.start_le he; omega
    · exact ih he hx

theorem effect_of_lastL {s : Server} (L : LawfulLog s)
    {e : LogEntry} {id : Nat} (he : e ∈ s.accountLog) (ht : e.touches id = true)
    (hlast : ∀ x ∈ s.accountLog, e.pts < x.pts → x.touches id = false) : s.record id = e.effect := by
  have g := L
  obtain ⟨pre, post, split⟩ := List.append_of_mem he
  have hpost : ∀ x ∈ post, x.touches id = false := by
    intro x hx
    exact hlast x (by rw [split]; simp [hx]) ((split ▸ g.chain).split.2 x hx)
  unfold Server.record
  rw [g.record id, split, lastMessage_split pre post e id ht hpost]
  unfold LogEntry.message? LogEntry.effect
  split <;> rfl

theorem effect_of_last {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {e : LogEntry} {id : Nat} (he : e ∈ s.accountLog) (ht : e.touches id = true)
    (hlast : ∀ x ∈ s.accountLog, e.pts < x.pts → x.touches id = false) : s.record id = e.effect :=
  effect_of_lastL (lawful_of_reachable h) he ht hlast

theorem agreesAt_entryL {s : Server} (L : LawfulLog s)
    {store : Store} {v : Nat} {e : LogEntry} (ha : AgreesAt store v s) (he : e ∈ s.accountLog)
    (hstart : v + e.ptsCount = e.pts) : AgreesAt (store.applyUpdate e.update) e.pts s := by
  have g := L
  have gap : ∀ x ∈ s.accountLog, v < x.pts → e.pts ≤ x.pts := by
    intro x hx hv
    by_cases hlt : x.pts < e.pts
    · have := g.chain.gap he hx hlt; omega
    · omega
  have same : ∀ x ∈ s.accountLog, x.pts = e.pts → x = e := fun x hx hp => g.chain.pts_injective hx he hp
  -- an id the entry touches without creating it was created at or below `v`
  have createdBelow : ∀ id c, c ∈ s.accountLog → c.creates id = true → c.pts ≤ e.pts → e.creates id = false →
      c.pts ≤ v := by
    intro id c hc' hcr hle hne
    by_cases hv : c.pts ≤ v
    · exact hv
    · have := gap c hc' (by omega)
      have := same c hc' (by omega)
      subst this; simp [hcr] at hne
  refine ⟨?_, ?_⟩
  · intro id hun
    rw [applyUpdate_entry]
    split
    · rename_i ht
      have hrec := effect_of_lastL L he ht (fun x hx hlt => hun x hx hlt)
      rw [hrec]
      unfold LogEntry.effect
      cases hev : e.event with
      | newMessage m => rfl
      | edit m =>
        obtain ⟨c, hc', hcr, hle⟩ := g.created e he id ht
        have hne : e.creates id = false := by simp [LogEntry.creates, hev]
        have hle' := createdBelow id c hc' hcr hle hne
        have hsome : (s.record id).isSome := by rw [hrec]; simp [LogEntry.effect, hev]
        simp [ha.2 id hsome ⟨c, hc', hle', hcr⟩]
      | delete _ _ => rfl
    · rename_i ht
      have ht' : e.touches id = false := by simpa using ht
      apply ha.1 id
      intro x hx hv
      by_cases hp : x.pts = e.pts
      · rw [same x hx hp]; exact ht'
      · exact hun x hx (by have := gap x hx hv; omega)
  · intro id hsome ⟨c, hc', hle, hcr⟩
    rw [applyUpdate_entry]
    split
    · rename_i ht
      split
      · rfl
      · rename_i m hev
        have hne : e.creates id = false := by simp [LogEntry.creates, hev]
        simp [ha.2 id hsome ⟨c, hc', createdBelow id c hc' hcr hle hne, hcr⟩]
      · rename_i ch ids hev
        have hdel : e.deletes id = true := by
          simp [LogEntry.deletes, hev]; simpa [LogEntry.touches, LogEntry.ids, hev] using ht
        obtain ⟨pre, post, split⟩ := List.append_of_mem he
        have := effect_of_lastL L he ht (fun x hx hlt => deletion_lastL L split hdel x (by
          rw [split] at hx
          rcases List.mem_append.mp hx with hx | hx
          · have := (split ▸ g.chain).split.1 x hx; omega
          · rcases List.mem_cons.mp hx with rfl | hx
            · omega
            · exact hx))
        rw [this] at hsome; simp [LogEntry.effect, hev] at hsome
    · rename_i ht
      have ht' : e.touches id = false := by simpa using ht
      have hne : e.creates id = false := by
        cases h' : e.creates id
        · rfl
        · exact absurd (creates_touches h') (by simp [ht'])
      exact ha.2 id hsome ⟨c, hc', createdBelow id c hc' hcr hle hne, hcr⟩

/-- Genuine pushes: every group is an entry's push, or `.reset` or `.coveredReset` (an owed session reset). -/

theorem agreesAt_entry {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {store : Store} {v : Nat} {e : LogEntry} (ha : AgreesAt store v s) (he : e ∈ s.accountLog)
    (hstart : v + e.ptsCount = e.pts) : AgreesAt (store.applyUpdate e.update) e.pts s :=
  agreesAt_entryL (lawful_of_reachable h) ha he hstart

def Genuine (s : Server) (groups : Array (UpdateGroup Unit)) : Prop :=
  ∀ g ∈ groups, g = .reset ∨ g = .coveredReset ∨ ∃ e ∈ s.accountLog, g = e.group

/-- A span from an entry of the log. -/
def GenuineSpanned (s : Server) (x : Spanned Unit) : Prop :=
  ∃ e ∈ s.accountLog, x.span = ⟨e.pts, e.ptsCount⟩ ∧ x.update = some e.update

/-- The pts fold so far applied consecutive log entries from `P`: the store with its updates agrees at its value. -/
def RunOk (s : Server) (store : Store) (P : Nat) (r : Run Unit) : Prop :=
  P ≤ r.value ∧ (r.advanced = false → r.value = P) ∧
  AgreesAt (r.collected.foldl Store.applyUpdate store) r.value s ∧ ∀ u ∈ r.collected, ∃ e ∈ s.accountLog, u = e.update

theorem update_not_webPage (e : LogEntry) : e.update.kind.isWebPage = false := by
  cases h : e.event <;> simp [LogEntry.update, LogEvent.kind, h, UpdateKind.isWebPage]

theorem classify_apply_spec {l : Nat} {afterHole : Bool} {sp : Span} (h : classify l afterHole sp = .apply) :
    l + sp.count = sp.last := by
  unfold classify at h
  split at h
  · cases h
  · split at h
    · rename_i h'; simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h'; exact h'.2
    · cases h

theorem runOk_step {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {store : Store} {P : Nat} {r : Run Unit} {x : Spanned Unit} (ok : RunOk s store P r) (gx : GenuineSpanned s x) :
    RunOk s store P (r.ptsStep x) := by
  obtain ⟨e, he, hspan, hup⟩ := gx
  obtain ⟨hle, hadv, hagree, hcoll⟩ := ok
  unfold Run.ptsStep
  rw [hspan, hup]
  match hcl : classify r.value r.afterHole ⟨e.pts, e.ptsCount⟩ with
  | .alreadyApplied =>
    simp only [keptWhenApplied, update_not_webPage, Bool.false_eq_true, ↓reduceIte, Array.append_empty]
    exact ⟨hle, hadv, hagree, hcoll⟩
  | .apply =>
    have happly := classify_apply_spec hcl
    simp only [Run.applySpan, Option.toArray_some]
    refine ⟨by simp at happly ⊢; omega, by simp, ?_, ?_⟩
    · rw [Array.foldl_append]
      simp only [List.foldl_toArray', List.foldl_cons, List.foldl_nil]
      exact agreesAt_entry h hagree he happly
    · intro u hu
      rcases Array.mem_append.mp hu with hu | hu
      · exact hcoll u hu
      · simp at hu; exact ⟨e, he, hu⟩
  | .gap => exact ⟨hle, hadv, hagree, hcoll⟩

theorem foldl_runOk {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {store : Store} {P : Nat} {l : List (Spanned Unit)} (hl : ∀ x ∈ l, GenuineSpanned s x) :
    ∀ r, RunOk s store P r → RunOk s store P (l.foldl Run.ptsStep r) := by
  induction l with
  | nil => intro r ok; exact ok
  | cons x rest ih =>
    intro r ok
    exact ih (fun y hy => hl y (List.mem_cons_of_mem x hy)) _ (runOk_step h ok (hl x (List.mem_cons_self ..)))

theorem genuine_group {s : Server} {groups : Array (UpdateGroup Unit)} (hg : Genuine s groups) {g : UpdateGroup Unit}
    (hmem : g ∈ groups.toList) : g = .reset ∨ g = .coveredReset ∨ ∃ e ∈ s.accountLog, g = e.group :=
  hg g (by simpa using hmem)

theorem ptsSpans_genuine {s : Server} {groups : Array (UpdateGroup Unit)} (hg : Genuine s groups) :
    ∀ x ∈ ptsSpans groups, GenuineSpanned s x := by
  intro x hx
  unfold ptsSpans at hx
  obtain ⟨g, hg', hxg⟩ := List.mem_flatMap.mp (List.mem_mergeSort.mp hx)
  rcases genuine_group hg hg' with rfl | rfl | ⟨e, he, rfl⟩
  · simp [groupPtsSpans] at hxg
  · simp [groupPtsSpans] at hxg
  · simp only [LogEntry.group, groupPtsSpans, List.flatMap_cons, List.flatMap_nil,
      List.append_nil, spannedOf, LogEntry.update, List.mem_singleton] at hxg
    subst hxg
    exact ⟨e, he, rfl, rfl⟩

theorem qtsSpans_genuine {s : Server} {groups : Array (UpdateGroup Unit)} (hg : Genuine s groups) :
    qtsSpans groups = [] := by
  unfold qtsSpans
  rw [List.flatMap_eq_nil_iff.mpr]
  · simp
  · intro g hg'
    rcases genuine_group hg hg' with rfl | rfl | ⟨e, _, rfl⟩ <;> rfl

theorem containers_genuine {s : Server} {groups : Array (UpdateGroup Unit)} (hg : Genuine s groups) :
    containers groups = [] := by
  unfold containers
  rw [List.flatMap_eq_nil_iff.mpr]
  · simp
  · intro g hg'
    rcases genuine_group hg hg' with rfl | rfl | ⟨e, _, rfl⟩ <;> rfl

theorem datedGroups_genuine {s : Server} {groups : Array (UpdateGroup Unit)} (hg : Genuine s groups) :
    datedGroups groups = [] := by
  unfold datedGroups
  rw [List.flatMap_eq_nil_iff.mpr]
  · simp
  · intro g hg'
    rcases genuine_group hg hg' with rfl | rfl | ⟨e, _, rfl⟩ <;> rfl

/-- The pts fold of a batch from `st`. -/
def ptsRun (st : AccountState) (groups : Array (UpdateGroup Unit)) : Run Unit :=
  (ptsSpans groups).foldl Run.ptsStep (Run.start st.pts st.date)

theorem sequence_genuine {s : Server} {groups : Array (UpdateGroup Unit)} (hg : Genuine s groups) (st : AccountState) :
    sequence st groups =
      { updates := (ptsRun st groups).collected, merges := (ptsRun st groups).merged, updatesDate := none,
        state := { st with pts := (ptsRun st groups).value },
        advanced := (ptsRun st groups).advanced, missingUpdates := (ptsRun st groups).afterHole,
        hadReset := groups.any UpdateGroup.isReset } := by
  unfold sequence
  rw [qtsSpans_genuine hg, containers_genuine hg]
  simp [Run.start, Run.startSigned, ptsRun, datedUpdates, datedPeers, firstDate, datedGroups_genuine hg]

theorem apply_message (store : Store) (plan : WritePlan H) (x : Nat) :
    (store.apply plan).message x = (plan.updates.foldl Store.applyUpdate (plan.messages.foldl Store.put store)).message x := by
  unfold Store.apply
  split <;> rfl

theorem put_state (store : Store) (r : MessageRecord H) : (store.put r).state = store.state := rfl

theorem erase_state (store : Store) (id : Nat) : (store.erase id).state = store.state := rfl

theorem applyUpdate_state (store : Store) (u : UpdateRecord H) : (store.applyUpdate u).state = store.state := by
  unfold Store.applyUpdate
  split
  · rfl
  · unfold Store.edit; split <;> rfl
  · rename_i ids _
    rw [← Array.foldl_toList]
    induction ids.toList generalizing store with
    | nil => rfl
    | cons x rest ih => simp only [List.foldl_cons]; rw [ih]; rfl
  · rfl
  · rfl

theorem content_state (store : Store) (plan : WritePlan H) :
    (plan.updates.foldl Store.applyUpdate (plan.messages.foldl Store.put store)).state = store.state := by
  rw [← Array.foldl_toList, ← Array.foldl_toList]
  have hput : ∀ (l : List (MessageRecord H)) (st : Store), (l.foldl Store.put st).state = st.state := by
    intro l; induction l with
    | nil => intro st; rfl
    | cons r rest ih => intro st; simp only [List.foldl_cons]; rw [ih]; rfl
  have hupd : ∀ (l : List (UpdateRecord H)) (st : Store), (l.foldl Store.applyUpdate st).state = st.state := by
    intro l; induction l with
    | nil => intro st; rfl
    | cons u rest ih => intro st; simp only [List.foldl_cons]; rw [ih, applyUpdate_state]
  rw [hupd, hput]

theorem apply_state (store : Store) (plan : WritePlan H) :
    (store.apply plan).state = (plan.state.or store.state) := by
  unfold Store.apply
  split
  · rename_i st h; simp [h]
  · rename_i h; simp [h, content_state]

theorem AgreesAt.congr {a b : Store} {P : Nat} {s : Server} (h : ∀ x, a.message x = b.message x) (ha : AgreesAt a P s) :
    AgreesAt b P s :=
  ⟨fun id hun => (h id) ▸ ha.1 id hun, fun id hs hc => (h id) ▸ ha.2 id hs hc⟩

theorem pts_of_state {store : Store} {st : AccountState} (h : store.state = some st) : store.pts = st.pts := by
  simp [Store.pts, h]

theorem batch_agrees {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {store : Store} {st : AccountState} {groups : Array (UpdateGroup Unit)} {sources : Array Unit}
    (ha : AgreesStrict store s) (hst : store.state = some st) (hg : Genuine s groups) :
    AgreesStrict (store.apply (batchPlan st groups sources)) s ∧ store.pts ≤ (store.apply (batchPlan st groups sources)).pts := by
  have hP := pts_of_state hst
  have start : RunOk s store st.pts (Run.start st.pts st.date) := by
    refine ⟨Nat.le_refl _, fun _ => rfl, ?_, by simp [Run.start]⟩
    have := (agrees_iff.mp ha).2
    rw [hP] at this
    simpa [Run.start] using this
  have ok : RunOk s store st.pts (ptsRun st groups) := foldl_runOk h (ptsSpans_genuine hg) _ start
  obtain ⟨hle, hadv, hagree, _⟩ := ok
  have hplan : batchPlan st groups sources =
      { origin := .batch, guard := if (ptsRun st groups).advanced then .state st else .unguarded, sources,
        merges := (ptsRun st groups).merged, messages := #[], updates := (ptsRun st groups).collected,
        updatesDate := none,
        state := if (ptsRun st groups).advanced then some { st with pts := (ptsRun st groups).value } else none } := by
    unfold batchPlan; rw [sequence_genuine hg]
  have hmsg : ∀ x, ((ptsRun st groups).collected.foldl Store.applyUpdate store).message x =
      (store.apply (batchPlan st groups sources)).message x := by
    intro x; rw [apply_message, hplan]; rfl
  have hpts : (store.apply (batchPlan st groups sources)).pts = (ptsRun st groups).value := by
    unfold Store.pts; rw [apply_state, hplan]
    by_cases hadv' : (ptsRun st groups).advanced = true
    · simp [hadv']
    · have := hadv (by simpa using hadv')
      simp [hadv', hst, this]
  refine ⟨agrees_iff.mpr ⟨?_, ?_⟩, ?_⟩
  · rw [apply_state, hplan]; split <;> simp [hst]
  · rw [hpts]; exact hagree.congr hmsg
  · rw [hpts, hP]; exact hle

/-- A deleted message is gone from the server: the deletion is the id's last touch. -/
theorem record_none_of_deletesL {s : Server} (L : LawfulLog s)
    {e : LogEntry} {id : Nat} (he : e ∈ s.accountLog) (hdel : e.deletes id = true) : s.record id = none := by
  have g := L
  obtain ⟨pre, post, split⟩ := List.append_of_mem he
  have := effect_of_lastL L he (deletes_touches hdel) (fun x hx hlt => deletion_lastL L split hdel x (by
    rw [split] at hx
    rcases List.mem_append.mp hx with hx | hx
    · have := (split ▸ g.chain).split.1 x hx; omega
    · rcases List.mem_cons.mp hx with rfl | hx
      · omega
      · exact hx))
  rw [this]
  unfold LogEntry.deletes at hdel; unfold LogEntry.effect
  split at hdel <;> simp_all

/-- Applying entries' updates loses a stored message only through one of them deleting it. -/

theorem record_none_of_deletes {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {e : LogEntry} {id : Nat} (he : e ∈ s.accountLog) (hdel : e.deletes id = true) : s.record id = none :=
  record_none_of_deletesL (lawful_of_reachable h) he hdel

theorem lost_by_delete (us : List (UpdateRecord Unit)) (log : List LogEntry) (hus : ∀ u ∈ us, ∃ e ∈ log, u = e.update)
    (id : Nat) : ∀ store : Store, (store.message id).isSome → (us.foldl Store.applyUpdate store).message id = none →
      ∃ e ∈ log, e.deletes id = true := by
  induction us with
  | nil => intro store hs hn; simp_all
  | cons u rest ih =>
    intro store hs hn
    obtain ⟨e, he, rfl⟩ := hus u (List.mem_cons_self ..)
    simp only [List.foldl_cons] at hn
    cases hdel : e.deletes id
    · apply ih (fun v hv => hus v (List.mem_cons_of_mem _ hv)) _ _ hn
      rw [applyUpdate_entry]
      split
      · cases hev : e.event with
        | newMessage m => simp
        | edit m => simp
        | delete c ids =>
          rename_i ht
          simp [LogEntry.deletes, hev] at hdel
          simp [LogEntry.touches, LogEntry.ids, hev] at ht
          exact absurd ht hdel
      · exact hs
    · exact ⟨e, he, hdel⟩

theorem batch_deletes_only_gone {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {store : Store} {st : AccountState} {groups : Array (UpdateGroup Unit)} {sources : Array Unit} {id : Nat}
    (ha : AgreesStrict store s) (hst : store.state = some st) (hg : Genuine s groups)
    (before : (store.message id).isSome) (after : (store.apply (batchPlan st groups sources)).message id = none) :
    s.record id = none := by
  have hP := pts_of_state hst
  have start : RunOk s store st.pts (Run.start st.pts st.date) := by
    refine ⟨Nat.le_refl _, fun _ => rfl, ?_, by simp [Run.start]⟩
    have := (agrees_iff.mp ha).2
    rw [hP] at this
    simpa [Run.start] using this
  have ok : RunOk s store st.pts (ptsRun st groups) := foldl_runOk h (ptsSpans_genuine hg) _ start
  have hplan : (batchPlan st groups sources).updates = (ptsRun st groups).collected ∧ (batchPlan st groups sources).messages = #[] := by
    unfold batchPlan; rw [sequence_genuine hg]; exact ⟨rfl, rfl⟩
  rw [apply_message, hplan.1, hplan.2] at after
  simp only [Array.foldl_empty] at after
  rw [← Array.foldl_toList] at after
  obtain ⟨e, he, hdel⟩ := lost_by_delete _ s.accountLog (fun u hu => ok.2.2.2 u (by simpa using hu)) id store before after
  exact record_none_of_deletes h he hdel

/-! ### A difference, one id at a time -/

theorem put_fold (rs : List (MessageRecord Unit)) (id : Nat) :
    ∀ store : Store, (rs.foldl Store.put store).message id =
      rs.foldl (fun acc r => if r.key.id = id then some (StoredMessage.ofRecord r) else acc) (store.message id) := by
  induction rs with
  | nil => intro store; rfl
  | cons r rest ih => intro store; simp only [List.foldl_cons]; rw [ih, message_put]

/-- What an update does to message `id`, given what the store holds for it. -/
def stepU (id : Nat) (acc : Option StoredMessage) (u : UpdateRecord Unit) : Option StoredMessage :=
  match u.kind with
  | .newMessage r => if r.key.id = id then some (StoredMessage.ofRecord r) else acc
  | .edit r => if r.key.id = id ∧ acc.isSome then some (StoredMessage.ofRecord r) else acc
  | .delete ids => if id ∈ ids.toList then none else acc
  | .webPage | .other => acc

theorem applyUpdate_message (store : Store) (u : UpdateRecord Unit) (id : Nat) :
    (store.applyUpdate u).message id = stepU id (store.message id) u := by
  unfold Store.applyUpdate stepU
  cases hk : u.kind with
  | newMessage r => dsimp only; rw [message_put]
  | edit r => dsimp only; rw [message_edit]
  | delete ids => dsimp only; rw [← Array.foldl_toList, message_eraseAll]
  | webPage => rfl
  | other => rfl

theorem update_fold (us : List (UpdateRecord Unit)) (id : Nat) :
    ∀ store : Store, (us.foldl Store.applyUpdate store).message id = us.foldl (stepU id) (store.message id) := by
  induction us with
  | nil => intro store; rfl
  | cons u rest ih => intro store; simp only [List.foldl_cons]; rw [ih, applyUpdate_message]

/-- For one id, an update leaves it, edits it to `v` (when stored), or deletes it. -/
def Neutral (id : Nat) (u : UpdateRecord Unit) : Prop := ∀ acc, stepU id acc u = acc
def EditsTo (id : Nat) (v : StoredMessage) (u : UpdateRecord Unit) : Prop :=
  ∀ acc, stepU id acc u = if acc.isSome then some v else acc
def Deletes (id : Nat) (u : UpdateRecord Unit) : Prop := ∀ acc, stepU id acc u = none

theorem fold_neutral (us : List (UpdateRecord Unit)) (id : Nat) (h : ∀ u ∈ us, Neutral id u) :
    ∀ acc, us.foldl (stepU id) acc = acc := by
  induction us with
  | nil => intro acc; rfl
  | cons u rest ih =>
    intro acc; simp only [List.foldl_cons]
    rw [h u (List.mem_cons_self ..) acc]
    exact ih (fun v hv => h v (List.mem_cons_of_mem u hv)) acc

open Classical in
/-- Edits to `v` and neutral updates: `v` if anything is stored and one edits it. -/
theorem fold_edits (us : List (UpdateRecord Unit)) (id : Nat) (v : StoredMessage)
    (h : ∀ u ∈ us, Neutral id u ∨ EditsTo id v u) :
    ∀ acc, us.foldl (stepU id) acc = if acc.isSome ∧ ∃ u ∈ us, EditsTo id v u then some v else acc := by
  induction us with
  | nil => intro acc; simp
  | cons u rest ih =>
    intro acc
    simp only [List.foldl_cons]
    rw [ih (fun w hw => h w (List.mem_cons_of_mem u hw))]
    rcases h u (List.mem_cons_self ..) with hn | he
    · rw [hn acc]
      by_cases hs : acc.isSome = true
      · by_cases hex : ∃ w ∈ rest, EditsTo id v w
        · simp [hs, hex]
        · by_cases heu : EditsTo id v u
          · -- neutral and an edit to `v` at once: the stored value is already `v`
            have := heu acc; rw [hn acc] at this; simp [hs] at this
            simp [this]
          · have : ¬ ∃ w ∈ u :: rest, EditsTo id v w := by
              rintro ⟨w, hw, hwe⟩
              rcases List.mem_cons.mp hw with rfl | hw
              · exact heu hwe
              · exact hex ⟨w, hw, hwe⟩
            simp [hs, hex, heu]
      · simp [hs]
    · rw [he acc]
      by_cases hs : acc.isSome = true
      · simp only [hs, ↓reduceIte, Option.isSome_some, true_and]
        simp [he]
      · simp [hs]

/-- Deletions and neutral updates: none if one deletes. -/
theorem fold_deletes (us : List (UpdateRecord Unit)) (id : Nat) (h : ∀ u ∈ us, Neutral id u ∨ Deletes id u) :
    ∀ acc, (∃ u ∈ us, Deletes id u) → us.foldl (stepU id) acc = none := by
  induction us with
  | nil => intro acc hex; simp at hex
  | cons u rest ih =>
    intro acc hex
    simp only [List.foldl_cons]
    by_cases hrest : ∃ w ∈ rest, Deletes id w
    · exact ih (fun x hx => h x (List.mem_cons_of_mem u hx)) _ hrest
    · have hu : Deletes id u := by
        obtain ⟨w, hw, hwd⟩ := hex
        rcases List.mem_cons.mp hw with rfl | hw
        · exact hwd
        · exact absurd ⟨w, hw, hwd⟩ hrest
      rw [hu acc]
      apply fold_neutral
      intro x hx
      rcases h x (List.mem_cons_of_mem u hx) with hn | hd
      · exact hn
      · exact absurd ⟨x, hx, hd⟩ hrest

/-- Puts of records for other ids, or of `v`: `v` if one is for `id`. -/
theorem fold_puts (rs : List (MessageRecord Unit)) (id : Nat) (v : StoredMessage)
    (h : ∀ r ∈ rs, r.key.id = id → StoredMessage.ofRecord r = v) :
    ∀ acc, rs.foldl (fun acc r => if r.key.id = id then some (StoredMessage.ofRecord r) else acc) acc =
      if ∃ r ∈ rs, r.key.id = id then some v else acc := by
  induction rs with
  | nil => intro acc; simp
  | cons r rest ih =>
    intro acc
    simp only [List.foldl_cons]
    rw [ih (fun x hx => h x (List.mem_cons_of_mem r hx))]
    by_cases hr : r.key.id = id
    · simp only [hr, ↓reduceIte, h r (List.mem_cons_self ..) hr]
      by_cases hex : ∃ x ∈ rest, x.key.id = id <;> simp [hex, hr]
    · simp [hr]

section Gathering

/-! ### What a difference gathers -/

variable (current : Nat → Option Message)

/-- The account difference's gathering step. -/
abbrev addD (g : Gathered) (e : LogEntry) : Gathered := Gathered.add current .editMessage .deleteMessages g e

theorem mem_new {T : List LogEntry} : ∀ {g : Gathered} {w : WireMessage}, w ∈ (T.foldl (addD current) g).newMessages →
    w ∈ g.newMessages ∨ ∃ e ∈ T, ∃ m now, e.event = .newMessage m ∧ current m.id = some now ∧ w = now.wire := by
  induction T with
  | nil => intro g w hw; exact .inl hw
  | cons e rest ih =>
    intro g w hw
    simp only [List.foldl_cons] at hw
    rcases ih hw with hw | ⟨e', he', m, now, hev, hcur, rfl⟩
    · unfold addD Gathered.add at hw
      split at hw
      · rename_i m hev
        split at hw
        · rename_i now hcur
          rcases Array.mem_push.mp hw with hw | rfl
          · exact .inl hw
          · exact .inr ⟨e, List.mem_cons_self .., m, now, hev, hcur, rfl⟩
        · exact .inl hw
      · split at hw
        · exact .inl hw
        · split at hw <;> exact .inl hw
      · exact .inl hw
    · exact .inr ⟨e', List.mem_cons_of_mem e he', m, now, hev, hcur, rfl⟩

theorem new_mono {T : List LogEntry} : ∀ {g : Gathered} {w : WireMessage}, w ∈ g.newMessages →
    w ∈ (T.foldl (addD current) g).newMessages := by
  induction T with
  | nil => intro g w hw; exact hw
  | cons e rest ih =>
    intro g w hw
    simp only [List.foldl_cons]
    apply ih
    unfold addD Gathered.add
    split
    · split
      · exact Array.mem_push_of_mem _ hw
      · exact hw
    · split
      · exact hw
      · split
        · exact hw
        · exact hw
    · exact hw

theorem new_complete {T : List LogEntry} {e : LogEntry} {m now : Message} (he : e ∈ T) (hev : e.event = .newMessage m)
    (hcur : current m.id = some now) : ∀ g : Gathered, now.wire ∈ (T.foldl (addD current) g).newMessages := by
  induction T with
  | nil => simp at he
  | cons x rest ih =>
    intro g
    simp only [List.foldl_cons]
    rcases List.mem_cons.mp he with rfl | he
    · apply new_mono
      unfold addD Gathered.add
      simp only [hev, hcur]
      exact Array.mem_push_self ..
    · exact ih he _

theorem mem_other {T : List LogEntry} : ∀ {g : Gathered} {u : WireUpdate}, u ∈ (T.foldl (addD current) g).otherUpdates →
    u ∈ g.otherUpdates ∨
      (∃ e ∈ T, ∃ m now, e.event = .edit m ∧ current m.id = some now ∧ u = .editMessage now.wire e.pts e.ptsCount) ∨
      (∃ e ∈ T, ∃ c ids, e.event = .delete c ids ∧ u = .deleteMessages ids e.pts e.ptsCount) := by
  induction T with
  | nil => intro g u hu; exact .inl hu
  | cons e rest ih =>
    intro g u hu
    simp only [List.foldl_cons] at hu
    rcases ih hu with hu | ⟨e', he', m, now, hev, hcur, rfl⟩ | ⟨e', he', c, ids, hev, rfl⟩
    · unfold addD Gathered.add at hu
      split at hu
      · exact .inl hu
      · rename_i m hev
        split at hu
        · exact .inl hu
        · split at hu
          · rename_i now hcur
            rcases Array.mem_push.mp hu with hu | rfl
            · exact .inl hu
            · exact .inr (.inl ⟨e, List.mem_cons_self .., m, now, hev, hcur, rfl⟩)
          · exact .inl hu
      · rename_i c ids hev
        rcases Array.mem_push.mp hu with hu | rfl
        · exact .inl hu
        · exact .inr (.inr ⟨e, List.mem_cons_self .., c, ids, hev, rfl⟩)
    · exact .inr (.inl ⟨e', List.mem_cons_of_mem e he', m, now, hev, hcur, rfl⟩)
    · exact .inr (.inr ⟨e', List.mem_cons_of_mem e he', c, ids, hev, rfl⟩)

theorem other_mono {T : List LogEntry} : ∀ {g : Gathered} {u : WireUpdate}, u ∈ g.otherUpdates →
    u ∈ (T.foldl (addD current) g).otherUpdates := by
  induction T with
  | nil => intro g u hu; exact hu
  | cons e rest ih =>
    intro g u hu
    simp only [List.foldl_cons]
    apply ih
    unfold addD Gathered.add
    split
    · exact hu
    · split
      · exact hu
      · split
        · exact Array.mem_push_of_mem _ hu
        · exact hu
    · exact Array.mem_push_of_mem _ hu

theorem delete_complete {T : List LogEntry} {e : LogEntry} {c : Peer} {ids : Array Nat} (he : e ∈ T)
    (hev : e.event = .delete c ids) :
    ∀ g : Gathered, WireUpdate.deleteMessages ids e.pts e.ptsCount ∈ (T.foldl (addD current) g).otherUpdates := by
  induction T with
  | nil => simp at he
  | cons x rest ih =>
    intro g
    simp only [List.foldl_cons]
    rcases List.mem_cons.mp he with rfl | he
    · apply other_mono
      unfold addD Gathered.add
      simp only [hev]
      exact Array.mem_push_self ..
    · exact ih he _

/-- The ids the gathering has seen created: the start's, and the entries' it went through. -/
theorem created_sub {T : List LogEntry} : ∀ {g : Gathered} {id : Nat}, id ∈ (T.foldl (addD current) g).created →
    id ∈ g.created ∨ ∃ e ∈ T, e.creates id = true := by
  induction T with
  | nil => intro g id h; exact .inl h
  | cons e rest ih =>
    intro g id h
    simp only [List.foldl_cons] at h
    rcases ih h with h | ⟨e', he', hcr⟩
    · unfold addD Gathered.add at h
      split at h
      · rename_i m hev
        rcases List.mem_cons.mp h with rfl | h
        · exact .inr ⟨e, List.mem_cons_self .., by simp [LogEntry.creates, hev]⟩
        · exact .inl h
      · split at h
        · exact .inl h
        · split at h <;> exact .inl h
      · exact .inl h
    · exact .inr ⟨e', List.mem_cons_of_mem e he', hcr⟩

theorem edit_complete {T : List LogEntry} {e : LogEntry} {m now : Message} (he : e ∈ T) (hev : e.event = .edit m)
    (hcur : current m.id = some now) (hnot : ∀ x ∈ T, x.creates m.id = false) :
    ∀ g : Gathered, m.id ∉ g.created →
      WireUpdate.editMessage now.wire e.pts e.ptsCount ∈ (T.foldl (addD current) g).otherUpdates := by
  induction T with
  | nil => simp at he
  | cons x rest ih =>
    intro g hg
    simp only [List.foldl_cons]
    rcases List.mem_cons.mp he with rfl | he
    · apply other_mono
      unfold addD Gathered.add
      have : g.created.contains m.id = false := by simpa using hg
      simp only [hev, this, Bool.false_eq_true, ↓reduceIte, hcur]
      exact Array.mem_push_self ..
    · apply ih he (fun y hy => hnot y (List.mem_cons_of_mem x hy))
      intro hmem
      have := created_sub current (T := [x]) hmem
      rcases this with h | ⟨y, hy, hcr⟩
      · exact hg h
      · simp at hy; subst hy; simp [hnot y (List.mem_cons_self ..)] at hcr

end Gathering

theorem LogChain.pairwise {p q : Nat} {log : List LogEntry} (h : LogChain p log q) :
    log.Pairwise (fun a b => a.pts < b.pts) := by
  induction h with
  | nil => exact .nil
  | cons _ _ rest ih => exact .cons (fun x hx => (rest.bounds.2 x hx).1) ih

/-- The last entry that touches `id`, when one does. -/
theorem exists_last_touch {log : List LogEntry} (hs : log.Pairwise (fun a b => a.pts < b.pts)) {id : Nat}
    (hx : ∃ x ∈ log, x.touches id = true) :
    ∃ e ∈ log, e.touches id = true ∧ ∀ y ∈ log, e.pts < y.pts → y.touches id = false := by
  induction log with
  | nil => simp at hx
  | cons x rest ih =>
    have hrest := hs.of_cons
    by_cases hr : ∃ y ∈ rest, y.touches id = true
    · obtain ⟨e, he, het, hlast⟩ := ih hrest hr
      refine ⟨e, List.mem_cons_of_mem x he, het, ?_⟩
      intro y hy hlt
      rcases List.mem_cons.mp hy with rfl | hy
      · have := List.rel_of_pairwise_cons hs he; omega
      · exact hlast y hy hlt
    · obtain ⟨y, hy, hyt⟩ := hx
      rcases List.mem_cons.mp hy with rfl | hy
      · refine ⟨y, List.mem_cons_self .., hyt, ?_⟩
        intro z hz _
        rcases List.mem_cons.mp hz with rfl | hz
        · omega
        · cases h : z.touches id
          · rfl
          · exact absurd ⟨z, hz, h⟩ hr
      · exact absurd ⟨y, hy, hyt⟩ hr

/-- What a difference over `T` gathers. -/
def gatheredOf (s : Server) (T : List LogEntry) : Gathered := T.foldl (addD s.accountMessage?) Gathered.empty

theorem puts_for_idL {s : Server} (g : LawfulLog s) {T : List LogEntry} {r : MessageRecord Unit}
    {id : Nat} (hr : r ∈ ((gatheredOf s T).newMessages.map WireMessage.record).toList) (hid : r.key.id = id) :
    ∃ v, s.accountMessage? id = some v ∧ StoredMessage.ofRecord r = StoredMessage.ofMessage v ∧
      ∃ e ∈ T, e.creates id = true := by
  simp only [Array.toList_map, List.mem_map] at hr
  obtain ⟨w, hw, rfl⟩ := hr
  rcases mem_new s.accountMessage? (T := T) (g := Gathered.empty)
      (by unfold gatheredOf at hw; exact Array.mem_toList_iff.mp hw) with hw | ⟨e, he, m, now, hev, hcur, rfl⟩
  · simp [Gathered.empty] at hw
  · have hnid := (g.idOk _ _ hcur)
    have : m.id = id := by rw [← hnid]; exact hid
    subst this
    exact ⟨now, hcur, rfl, e, he, by simp [LogEntry.creates, hev]⟩

theorem puts_for_id {shape : Shape} {s : Server} (g : Good shape s) {T : List LogEntry} {r : MessageRecord Unit}
    {id : Nat} (hr : r ∈ ((gatheredOf s T).newMessages.map WireMessage.record).toList) (hid : r.key.id = id) :
    ∃ v, s.accountMessage? id = some v ∧ StoredMessage.ofRecord r = StoredMessage.ofMessage v ∧
      ∃ e ∈ T, e.creates id = true :=
  puts_for_idL (lawful_of_good g) hr hid

theorem updates_for_idL {s : Server} (g : LawfulLog s) {T : List LogEntry} {u : UpdateRecord Unit}
    (hu : u ∈ ((gatheredOf s T).otherUpdates.map WireUpdate.record).toList) (id : Nat) :
    Neutral id u ∨ (∃ v, s.accountMessage? id = some v ∧ EditsTo id (StoredMessage.ofMessage v) u ∧
        ∃ e ∈ T, e.touches id = true) ∨
      (Deletes id u ∧ ∃ e ∈ T, e.deletes id = true) := by
  simp only [Array.toList_map, List.mem_map] at hu
  obtain ⟨wu, hwu, rfl⟩ := hu
  rcases mem_other s.accountMessage? (T := T) (g := Gathered.empty)
      (by unfold gatheredOf at hwu; exact Array.mem_toList_iff.mp hwu) with hwu | ⟨e, he, m, now, hev, hcur, rfl⟩ |
      ⟨e, he, c, ids, hev, rfl⟩
  · simp [Gathered.empty] at hwu
  · have hnid := (g.idOk _ _ hcur)
    by_cases hid : now.id = id
    · right; left
      have hmid : m.id = id := by rw [← hnid]; exact hid
      refine ⟨now, by rw [← hmid]; exact hcur, ?_, e, he, by simp [LogEntry.touches, LogEntry.ids, hev, hmid]⟩
      intro acc
      simp only [stepU, WireUpdate.record, WireMessage.record, Message.wire, hid, true_and]
      rfl
    · left
      intro acc
      simp only [stepU, WireUpdate.record, WireMessage.record, Message.wire]
      simp [hid]
  · by_cases hin : id ∈ ids.toList
    · right; right
      refine ⟨fun acc => by simp [stepU, WireUpdate.record, hin], e, he, ?_⟩
      simp [LogEntry.deletes, hev]; simpa using hin
    · left
      intro acc
      simp [stepU, WireUpdate.record, hin]

theorem updates_for_id {shape : Shape} {s : Server} (g : Good shape s) {T : List LogEntry} {u : UpdateRecord Unit}
    (hu : u ∈ ((gatheredOf s T).otherUpdates.map WireUpdate.record).toList) (id : Nat) :
    Neutral id u ∨ (∃ v, s.accountMessage? id = some v ∧ EditsTo id (StoredMessage.ofMessage v) u ∧
        ∃ e ∈ T, e.touches id = true) ∨
      (Deletes id u ∧ ∃ e ∈ T, e.deletes id = true) :=
  updates_for_idL (lawful_of_good g) hu id

theorem ite_true_of {α : Type} {p : Prop} [Decidable p] {a b : α} (h : p) : (if p then a else b) = a := by simp [h]

theorem ite_false_of {α : Type} {p : Prop} [Decidable p] {a b : α} (h : ¬ p) : (if p then a else b) = b := by simp [h]

theorem ite_isSome {α : Type} {p : Prop} [Decidable p] {a b : Option α} (ha : a.isSome) (hb : b.isSome) :
    (if p then a else b).isSome := by
  split
  · exact ha
  · exact hb

theorem fold_puts_none (rs : List (MessageRecord Unit)) (id : Nat) (h : ∀ r ∈ rs, r.key.id ≠ id) :
    ∀ acc, rs.foldl (fun acc r => if r.key.id = id then some (StoredMessage.ofRecord r) else acc) acc = acc := by
  induction rs with
  | nil => intro acc; rfl
  | cons r rest ih =>
    intro acc; simp only [List.foldl_cons]
    rw [ite_false_of (h r (List.mem_cons_self ..))]
    exact ih (fun x hx => h x (List.mem_cons_of_mem r hx)) acc

theorem edit_record_editsTo {v : Message} {id p c : Nat} (hv : v.id = id) :
    EditsTo id (StoredMessage.ofMessage v) (WireUpdate.editMessage v.wire p c).record := by
  intro acc
  simp only [stepU, WireUpdate.record, WireMessage.record, Message.wire, hv, true_and]
  rfl

theorem delete_record_deletes {ids : Array Nat} {id p c : Nat} (hin : id ∈ ids.toList) :
    Deletes id (WireUpdate.deleteMessages ids p c).record := by
  intro acc; simp [stepU, WireUpdate.record, hin]

open Classical in
theorem gathered_agreesAtL {s : Server} (L : LawfulLog s)
    {store : Store} {P P' : Nat} {T : List LogEntry} (ha : AgreesAt store P s)
    (hT : ∀ e ∈ T, e ∈ s.accountLog ∧ P < e.pts ∧ e.pts ≤ P')
    (hT2 : ∀ e ∈ s.accountLog, P < e.pts → e.pts ≤ P' → e ∈ T) :
    AgreesAt (((gatheredOf s T).otherUpdates.map WireUpdate.record).foldl Store.applyUpdate
      (((gatheredOf s T).newMessages.map WireMessage.record).foldl Store.put store)) P' s := by
  have g := L
  -- the final value of one id
  have final : ∀ id, (((gatheredOf s T).otherUpdates.map WireUpdate.record).foldl Store.applyUpdate
      (((gatheredOf s T).newMessages.map WireMessage.record).foldl Store.put store)).message id =
      ((gatheredOf s T).otherUpdates.map WireUpdate.record).toList.foldl (stepU id)
        (((gatheredOf s T).newMessages.map WireMessage.record).toList.foldl
          (fun acc r => if r.key.id = id then some (StoredMessage.ofRecord r) else acc) (store.message id)) := by
    intro id
    rw [← Array.foldl_toList, update_fold, ← Array.foldl_toList, put_fold]
  -- with the server holding `v`: updates edit to `v` or leave the id, puts put `v`
  have someCase : ∀ id v, s.accountMessage? id = some v →
      (∀ u ∈ ((gatheredOf s T).otherUpdates.map WireUpdate.record).toList,
        Neutral id u ∨ EditsTo id (StoredMessage.ofMessage v) u) ∧
      (∀ r ∈ ((gatheredOf s T).newMessages.map WireMessage.record).toList, r.key.id = id →
        StoredMessage.ofRecord r = StoredMessage.ofMessage v) := by
    intro id v hcur
    have hrec : s.record id = some (StoredMessage.ofMessage v) := by simp [Server.record, hcur]
    refine ⟨fun u hu => ?_, fun r hr hid => ?_⟩
    · rcases updates_for_idL g hu id with hn | ⟨v', hv', he, _⟩ | ⟨_, e, he, hdel⟩
      · exact .inl hn
      · rw [hcur] at hv'; cases hv'; exact .inr he
      · have := record_none_of_deletesL L (hT e he).1 hdel; rw [hrec] at this; cases this
    · obtain ⟨v', hv', hof, _⟩ := puts_for_idL g hr hid
      rw [hcur] at hv'; cases hv'; exact hof
  -- a creation in `T` puts the server's message
  have putOfCreation : ∀ id v, s.accountMessage? id = some v → (∃ e ∈ T, e.creates id = true) →
      ∃ r ∈ ((gatheredOf s T).newMessages.map WireMessage.record).toList, r.key.id = id := by
    intro id v hcur ⟨e, he, hcr⟩
    unfold LogEntry.creates at hcr
    split at hcr
    · rename_i m hev
      have hmid : m.id = id := by simpa using hcr
      have hw := new_complete s.accountMessage? he hev (by rw [hmid]; exact hcur) Gathered.empty
      refine ⟨v.wire.record, ?_, ?_⟩
      · simp only [Array.toList_map, List.mem_map]
        exact ⟨v.wire, Array.mem_toList_iff.mpr hw, rfl⟩
      · exact (g.idOk _ _ hcur)
    · cases hcr
  refine ⟨?_, ?_⟩
  · intro id hun
    rw [final id]
    by_cases htouch : ∃ x ∈ T, x.touches id = true
    · cases hcur : s.accountMessage? id with
      | some v =>
        have hrec : s.record id = some (StoredMessage.ofMessage v) := by simp [Server.record, hcur]
        rw [hrec]
        obtain ⟨hupd, hput⟩ := someCase id v hcur
        rw [fold_edits _ id _ hupd, fold_puts _ id _ hput]
        by_cases hcreate : ∃ e ∈ T, e.creates id = true
        · rw [ite_true_of (putOfCreation id v hcur hcreate)]
          simp
        · obtain ⟨x, hx, hxt⟩ := htouch
          obtain ⟨c, hc', hccr, hcle⟩ := g.created x (hT x hx).1 id hxt
          have hcP : c.pts ≤ P := by
            by_cases hlt : c.pts ≤ P
            · exact hlt
            · exact absurd ⟨c, hT2 c hc' (by omega) (by have := (hT x hx).2.2; omega), hccr⟩ hcreate
          have hstored : (store.message id).isSome := ha.2 id (by simp [hrec]) ⟨c, hc', hcP, hccr⟩
          have hnoPut : ¬ ∃ r ∈ ((gatheredOf s T).newMessages.map WireMessage.record).toList, r.key.id = id := by
            rintro ⟨r, hr, hid⟩
            obtain ⟨_, _, _, hcr⟩ := puts_for_idL g hr hid
            exact hcreate hcr
          -- `x` edits the id: it neither creates it nor (the server holding it) deletes it
          have hedit : ∃ u ∈ ((gatheredOf s T).otherUpdates.map WireUpdate.record).toList,
              EditsTo id (StoredMessage.ofMessage v) u := by
            cases hev : x.event with
            | newMessage m =>
              have : m.id = id := (by simpa [LogEntry.touches, LogEntry.ids, hev] using hxt : id = m.id).symm
              exact absurd ⟨x, hx, by simp [LogEntry.creates, hev, this]⟩ hcreate
            | edit m =>
              have hmid : m.id = id := (by simpa [LogEntry.touches, LogEntry.ids, hev] using hxt : id = m.id).symm
              have hu := edit_complete s.accountMessage? hx hev (by rw [hmid]; exact hcur)
                (fun y hy => by
                  cases h' : y.creates m.id
                  · rfl
                  · exact absurd ⟨y, hy, by rw [← hmid]; exact h'⟩ hcreate) Gathered.empty (by simp [Gathered.empty])
              refine ⟨(WireUpdate.editMessage v.wire x.pts x.ptsCount).record, ?_,
                edit_record_editsTo (p := x.pts) (c := x.ptsCount) ((g.idOk _ _ hcur))⟩
              simp only [Array.toList_map, List.mem_map]
              exact ⟨_, Array.mem_toList_iff.mpr hu, rfl⟩
            | delete ch ids =>
              have hdel : x.deletes id = true := by
                simpa [LogEntry.deletes, LogEntry.touches, LogEntry.ids, hev] using hxt
              have := record_none_of_deletesL L (hT x hx).1 hdel
              rw [hrec] at this; cases this
          rw [ite_false_of hnoPut, ite_true_of ⟨hstored, hedit⟩]
      | none =>
        have hrec : s.record id = none := by simp [Server.record, hcur]
        rw [hrec]
        obtain ⟨x, hx, hxt⟩ := htouch
        obtain ⟨d, hd, hdt, hlast⟩ := exists_last_touch g.chain.pairwise ⟨x, (hT x hx).1, hxt⟩
        -- the last touch leaves nothing: a deletion
        have hdel : d.deletes id = true := by
          obtain ⟨pre, post, split⟩ := List.append_of_mem hd
          have hpost : ∀ y ∈ post, y.touches id = false := fun y hy =>
            hlast y (by rw [split]; simp [hy]) ((split ▸ g.chain).split.2 y hy)
          have hlm := lastMessage_split pre post d id hdt hpost
          rw [← split, ← g.record id, hcur] at hlm
          unfold LogEntry.message? at hlm
          cases hev : d.event with
          | newMessage m => simp [hev] at hlm
          | edit m => simp [hev] at hlm
          | delete ch ids => simpa [LogEntry.deletes, LogEntry.touches, LogEntry.ids, hev] using hdt
        have hdP : P < d.pts := by
          by_cases hlt : d.pts < x.pts
          · have := hlast x (hT x hx).1 hlt; rw [hxt] at this; cases this
          · have := (hT x hx).2.1; omega
        have hdP' : d.pts ≤ P' := by
          by_cases hlt : P' < d.pts
          · have := hun d hd hlt; rw [hdt] at this; cases this
          · omega
        have hdT := hT2 d hd hdP hdP'
        have hupd : ∀ u ∈ ((gatheredOf s T).otherUpdates.map WireUpdate.record).toList,
            Neutral id u ∨ Deletes id u := by
          intro u hu
          rcases updates_for_idL g hu id with hn | ⟨v', hv', _, _⟩ | ⟨hd', _⟩
          · exact .inl hn
          · rw [hcur] at hv'; cases hv'
          · exact .inr hd'
        have hput : ∀ r ∈ ((gatheredOf s T).newMessages.map WireMessage.record).toList, r.key.id = id →
            StoredMessage.ofRecord r = StoredMessage.ofRecord r := fun _ _ _ => rfl
        apply fold_deletes _ id hupd
        cases hev : d.event with
        | newMessage m => simp [LogEntry.deletes, hev] at hdel
        | edit m => simp [LogEntry.deletes, hev] at hdel
        | delete ch ids =>
          have hu := delete_complete s.accountMessage? hdT hev Gathered.empty
          refine ⟨(WireUpdate.deleteMessages ids d.pts d.ptsCount).record, ?_,
            delete_record_deletes (p := d.pts) (c := d.ptsCount) (by simpa [LogEntry.deletes, hev] using hdel)⟩
          simp only [Array.toList_map, List.mem_map]
          exact ⟨_, Array.mem_toList_iff.mpr hu, rfl⟩
    · -- nothing in `T` touches the id: nothing changes it
      have hunP : ∀ e ∈ s.accountLog, P < e.pts → e.touches id = false := by
        intro e he hlt
        by_cases hle : e.pts ≤ P'
        · cases ht : e.touches id
          · rfl
          · exact absurd ⟨e, hT2 e he hlt hle, ht⟩ htouch
        · exact hun e he (by omega)
      rw [fold_neutral _ id (fun u hu => ?_)]
      · rw [fold_puts_none _ id (fun r hr hid => by
          obtain ⟨_, _, _, e, he, hcr⟩ := puts_for_idL g hr hid
          exact absurd ⟨e, he, creates_touches hcr⟩ htouch)]
        exact ha.1 id hunP
      · rcases updates_for_idL g hu id with hn | ⟨_, _, _, e, he, het⟩ | ⟨_, e, he, hdel⟩
        · exact hn
        · exact absurd ⟨e, he, het⟩ htouch
        · exact absurd ⟨e, he, deletes_touches hdel⟩ htouch
  · intro id hsome ⟨c, hc', hcle, hccr⟩
    rw [final id]
    obtain ⟨v, hcur⟩ : ∃ v, s.accountMessage? id = some v := by
      unfold Server.record at hsome
      cases h' : s.accountMessage? id with
      | none => simp [h'] at hsome
      | some v => exact ⟨v, rfl⟩
    obtain ⟨hupd, hput⟩ := someCase id v hcur
    rw [fold_edits _ id _ hupd, fold_puts _ id _ hput]
    have hacc : (if ∃ r ∈ ((gatheredOf s T).newMessages.map WireMessage.record).toList, r.key.id = id then
        some (StoredMessage.ofMessage v) else store.message id).isSome := by
      by_cases hcP : c.pts ≤ P
      · have hst := ha.2 id hsome ⟨c, hc', hcP, hccr⟩
        split
        · rfl
        · exact hst
      · rw [ite_true_of (putOfCreation id v hcur ⟨c, hT2 c hc' (by omega) hcle, hccr⟩)]
        rfl
    exact ite_isSome rfl hacc

theorem gathered_agreesAt {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {store : Store} {P P' : Nat} {T : List LogEntry} (ha : AgreesAt store P s)
    (hT : ∀ e ∈ T, e ∈ s.accountLog ∧ P < e.pts ∧ e.pts ≤ P')
    (hT2 : ∀ e ∈ s.accountLog, P < e.pts → e.pts ≤ P' → e ∈ T) :
    AgreesAt (((gatheredOf s T).otherUpdates.map WireUpdate.record).foldl Store.applyUpdate
      (((gatheredOf s T).newMessages.map WireMessage.record).foldl Store.put store)) P' s :=
  gathered_agreesAtL (lawful_of_reachable h) ha hT hT2

theorem mem_take_of_le_last {l : List LogEntry} (hs : l.Pairwise (fun a b => a.pts < b.pts)) {k : Nat} {e y : LogEntry}
    (he : e ∈ l) (hy : (l.take k).getLast? = some y) (hle : e.pts ≤ y.pts) : e ∈ l.take k := by
  have hyt : y ∈ l.take k := List.mem_of_getLast? hy
  rw [← List.take_append_drop k l] at he hs
  rcases List.mem_append.mp he with he | he
  · exact he
  · have := (List.pairwise_append.mp hs).2.2 y hyt e he
    omega

theorem le_last {l : List LogEntry} (hs : l.Pairwise (fun a b => a.pts < b.pts)) {e y : LogEntry}
    (he : e ∈ l) (hy : l.getLast? = some y) : e.pts ≤ y.pts := by
  obtain ⟨pre, hpre⟩ := List.getLast?_eq_some_iff.mp hy
  rw [hpre] at he hs
  rcases List.mem_append.mp he with he | he
  · have := (List.pairwise_append.mp hs).2.2 e he y (by simp); omega
  · simp at he; rw [he]; exact Nat.le_refl _

theorem gathered_noTooLong (cur : Nat → Option Message) (T : List LogEntry) :
    ∀ u ∈ (Gathered.ofEntries cur .editMessage .deleteMessages T).otherUpdates, u.isChannelTooLong = false := by
  unfold Gathered.ofEntries
  suffices ∀ (g : Gathered), (∀ u ∈ g.otherUpdates, u.isChannelTooLong = false) →
      ∀ u ∈ (T.foldl (Gathered.add cur .editMessage .deleteMessages) g).otherUpdates, u.isChannelTooLong = false from
    this _ (by simp [Gathered.empty])
  induction T with
  | nil => intro g h; exact h
  | cons e rest ih =>
    intro g h
    apply ih
    unfold Gathered.add
    split
    · exact h
    · split
      · exact h
      · split
        · intro u hu
          simp only [Array.mem_push] at hu
          rcases hu with hu | rfl
          · exact h u hu
          · rfl
        · exact h
    · intro u hu
      simp only [Array.mem_push] at hu
      rcases hu with hu | rfl
      · exact h u hu
      · rfl

/-- The account's part of a difference's other updates is what its entries gathered: the channels' notices go. -/
theorem accountUpdates_difference (s : Server) (cur : Nat → Option Message) (T : List LogEntry) :
    accountUpdates ((Gathered.ofEntries cur .editMessage .deleteMessages T).otherUpdates ++ s.channelsTooLong) =
      (Gathered.ofEntries cur .editMessage .deleteMessages T).otherUpdates := by
  have ha := gathered_noTooLong cur T
  unfold accountUpdates Server.channelsTooLong
  apply Array.toList_inj.mp
  simp only [Array.toList_filter, Array.toList_append, List.filter_append, Array.toList_map]
  rw [List.filter_eq_self.mpr (by intro u hu; simp [ha u (Array.mem_def.mpr hu)])]
  rw [List.filter_eq_nil_iff.mpr (by
    intro u hu; simp only [List.mem_map] at hu; obtain ⟨_, _, rfl⟩ := hu; simp [WireUpdate.isChannelTooLong])]
  simp

/-- The plan a difference over `T` ending in `wstate` gives. -/
def diffPlanOf (s : Server) (st : AccountState) (T : List LogEntry) (wstate : WireState) : WritePlan Unit :=
  { origin := .difference, guard := .state st, sources := #[()], merges := #[],
    messages := (gatheredOf s T).newMessages.map WireMessage.record,
    updates := (gatheredOf s T).otherUpdates.map WireUpdate.record, updatesDate := none, state := some wstate.toState }

theorem diffPlanOf_agrees {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {store : Store} {st : AccountState} (ha : AgreesAt store st.pts s) {T : List LogEntry} {P' : Nat}
    (hPP : st.pts ≤ P') (hT : ∀ e ∈ T, e ∈ s.accountLog ∧ st.pts < e.pts ∧ e.pts ≤ P')
    (hT2 : ∀ e ∈ s.accountLog, st.pts < e.pts → e.pts ≤ P' → e ∈ T) (wstate : WireState) (hw : wstate.pts = P') :
    AgreesStrict (store.apply (diffPlanOf s st T wstate)) s ∧ st.pts ≤ (store.apply (diffPlanOf s st T wstate)).pts := by
  have hpts : (store.apply (diffPlanOf s st T wstate)).pts = P' := by
    unfold Store.pts; rw [apply_state]; simp [diffPlanOf, WireState.toState, hw]
  refine ⟨agrees_iff.mpr ⟨by rw [apply_state]; rfl, ?_⟩, by rw [hpts]; exact hPP⟩
  rw [hpts]
  exact (gathered_agreesAt h ha hT hT2).congr (fun x => (apply_message _ _ x).symm)

theorem difference_agrees {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {store : Store} {st : AccountState} {limits : Limits} {a : Answer Unit} {plan : WritePlan Unit}
    (ha : AgreesStrict store s) (hst : store.state = some st) (hle : st.pts ≤ s.pts)
    (hans : (s.difference limits st.pts none).toAnswer = some a) (hplan : differencePlan st a = some plan) :
    AgreesStrict (store.apply plan) s ∧ st.pts ≤ (store.apply plan).pts := by
  have g := good_of_reachable h
  have hP := pts_of_state hst
  have hagreeP : AgreesAt store st.pts s := hP ▸ (agrees_iff.mp ha).2
  have hsorted := g.chain.pairwise
  unfold Server.difference at hans
  by_cases hge : st.pts ≥ s.pts
  · rw [ite_true_of hge] at hans
    simp only [WireAnswer.toAnswer, accountUpdates_difference, Option.some.injEq] at hans
    subst hans
    simp only [differencePlan, Option.some.injEq] at hplan
    subst hplan
    have hpts : (store.apply
        ({ origin := .difference, guard := .state st, sources := #[()], merges := #[], messages := #[], updates := #[],
           updatesDate := none, state := some { st with date := s.date, seq := s.seq } } : WritePlan Unit)).pts = st.pts := by
      unfold Store.pts; rw [apply_state]; rfl
    refine ⟨agrees_iff.mpr ⟨by rw [apply_state]; rfl, ?_⟩, by rw [hpts]; exact Nat.le_refl _⟩
    rw [hpts]
    exact hagreeP.congr (fun x => (apply_message _ _ x).symm)
  · rw [ite_false_of hge] at hans
    simp only [isTooLong, Bool.false_eq_true, ↓reduceIte] at hans
    generalize hE : s.accountLog.filter (fun x => decide (x.pts > st.pts)) = E at hans
    generalize hTk : E.take limits.differenceSlice = T at hans
    have inE : ∀ e, e ∈ E ↔ e ∈ s.accountLog ∧ st.pts < e.pts := by
      intro e; rw [← hE]; simp [List.mem_filter]
    have hsortedE : E.Pairwise (fun a b => a.pts < b.pts) := hE ▸ hsorted.filter _
    have inT : ∀ e ∈ T, e ∈ E := fun e he => by rw [← hTk] at he; exact List.mem_of_mem_take he
    have hsortedT : T.Pairwise (fun a b => a.pts < b.pts) := hTk ▸ hsortedE.sublist (List.take_sublist _ _)
    by_cases hlt : T.length < E.length
    · rw [ite_true_of hlt] at hans
      simp only [WireAnswer.toAnswer, accountUpdates_difference, Option.some.injEq] at hans
      subst hans
      simp only [differencePlan, Option.some.injEq] at hplan
      subst hplan
      obtain htl | ⟨y, htl⟩ : T.getLast? = none ∨ ∃ y, T.getLast? = some y := by cases T.getLast? <;> simp
      · have hnil := List.getLast?_eq_none_iff.mp htl
        have hres := diffPlanOf_agrees h hagreeP (T := T) (P' := st.pts) (Nat.le_refl _) (by rw [hnil]; simp)
          (fun e _ h1 h2 => absurd (Nat.lt_of_lt_of_le h1 h2) (Nat.lt_irrefl _))
          { s.state with pts := (T.getLast?.map (·.pts)).getD st.pts } (by rw [htl]; rfl)
        exact hres
      · have hyE := (inE y).mp (inT y (List.mem_of_getLast? htl))
        have hres := diffPlanOf_agrees h hagreeP (T := T) (P' := y.pts) (Nat.le_of_lt hyE.2)
          (fun e he => ⟨((inE e).mp (inT e he)).1, ((inE e).mp (inT e he)).2, le_last hsortedT he htl⟩)
          (fun e he h1 h2 => by
            rw [← hTk]
            exact mem_take_of_le_last hsortedE ((inE e).mpr ⟨he, h1⟩) (by rw [hTk]; exact htl) h2)
          { s.state with pts := (T.getLast?.map (·.pts)).getD st.pts } (by rw [htl]; rfl)
        exact hres
    · rw [ite_false_of hlt] at hans
      simp only [WireAnswer.toAnswer, accountUpdates_difference, Option.some.injEq] at hans
      subst hans
      simp only [differencePlan, Option.some.injEq] at hplan
      subst hplan
      have htake : T = E := by
        rw [← hTk]; exact List.take_of_length_le (by rw [← hTk] at hlt; simp only [List.length_take] at hlt; omega)
      have hres := diffPlanOf_agrees h hagreeP (T := T) (P' := s.pts) hle
        (fun e he => ⟨((inE e).mp (inT e he)).1, ((inE e).mp (inT e he)).2,
          (g.chain.bounds.2 e ((inE e).mp (inT e he)).1).2⟩)
        (fun e he h1 _ => by rw [htake]; exact (inE e).mpr ⟨he, h1⟩)
        s.state rfl
      exact hres

def Extends (s s' : Server) : Prop := ∃ more, s'.accountLog = s.accountLog ++ more

theorem LogChain.nil_eq {p q : Nat} (h : LogChain p [] q) : p = q := by
  generalize hl : ([] : List LogEntry) = l at h
  cases h with
  | nil => rfl
  | cons => cases hl

theorem LogChain.tail {p q : Nat} {e : LogEntry} {rest : List LogEntry} (h : LogChain p (e :: rest) q) :
    LogChain e.pts rest q := by
  generalize hl : e :: rest = l at h
  cases h with
  | nil => cases hl
  | cons _ _ r => cases hl; exact r

theorem LogChain.last_pts {log : List LogEntry} : ∀ {p q : Nat}, LogChain p log q → log ≠ [] → ∃ e ∈ log, e.pts = q := by
  induction log with
  | nil => intro p q _ hne; exact absurd rfl hne
  | cons e rest ih =>
    intro p q h _
    have ht := h.tail
    by_cases hr : rest = []
    · subst hr; exact ⟨e, List.mem_cons_self .., ht.nil_eq⟩
    · obtain ⟨y, hy, hyq⟩ := ih ht hr; exact ⟨y, List.mem_cons_of_mem _ hy, hyq⟩

/-- What a server adds to its log comes after its pts. -/
theorem more_aboveL {s s' : Server} (L : LawfulLog s) (L' : LawfulLog s') {more : List LogEntry}
    (hext : s'.accountLog = s.accountLog ++ more) : ∀ x ∈ more, s.pts < x.pts := by
  intro x hx
  have g := L
  have g' := L'
  have hpair := g'.chain.pairwise
  rw [hext] at hpair
  by_cases hne : s.accountLog = []
  · have hb := g'.chain.bounds.2 x (by rw [hext]; simp [hx])
    have := g.chain
    rw [hne] at this
    rw [← this.nil_eq]
    exact hb.1
  · obtain ⟨y, hy, hyq⟩ := g.chain.last_pts hne
    have := (List.pairwise_append.mp hpair).2.2 y hy x hx
    omega

theorem more_above {shape shape' : Shape} {s s' : Server}     (h : ServerReachable shape s) (h' : ServerReachable shape' s') {more : List LogEntry}
    (hext : s'.accountLog = s.accountLog ++ more) : ∀ x ∈ more, s.pts < x.pts :=
  more_aboveL (lawful_of_reachable h) (lawful_of_reachable h') hext

theorem lastMessage_append_untouched (log more : List LogEntry) (id : Nat) (h : ∀ x ∈ more, x.touches id = false) :
    lastMessage (log ++ more) id = lastMessage log id := by
  unfold lastMessage
  rw [List.foldl_append]
  exact foldl_untouched more id _ h

theorem agrees_extendL {s s' : Server} (L : LawfulLog s) (L' : LawfulLog s') {store : Store} (ha : AgreesStrict store s)
    (hle : store.pts ≤ s.pts) (hext : Extends s s') : AgreesStrict store s' := by
  obtain ⟨more, hmore⟩ := hext
  have g := L
  have g' := L'
  have above := more_aboveL L L' hmore
  have recordSame : ∀ id, (∀ x ∈ more, x.touches id = false) → s'.record id = s.record id := by
    intro id hun
    unfold Server.record
    rw [g'.record id, g.record id, hmore, lastMessage_append_untouched _ _ _ hun]
  obtain ⟨hstate, ha1, ha2⟩ := ha
  refine ⟨hstate, ?_, ?_⟩
  · intro id hun
    have hunMore : ∀ x ∈ more, x.touches id = false :=
      fun x hx => hun x (by rw [hmore]; simp [hx]) (by have := above x hx; omega)
    rw [recordSame id hunMore]
    exact ha1 id (fun e he hlt => hun e (by rw [hmore]; simp [he]) hlt)
  · intro id hsome ⟨c, hc', hcle, hccr⟩
    have hcOld : c ∈ s.accountLog := by
      rw [hmore] at hc'
      rcases List.mem_append.mp hc' with hc' | hc'
      · exact hc'
      · have := above c hc'; omega
    -- the server held it before too: a deletion in the old log would be the id's last touch
    have hsome' : (s.record id).isSome := by
      cases hr : s.record id with
      | some _ => rfl
      | none =>
        exfalso
        obtain ⟨d, hd, hdt, hlast⟩ := exists_last_touch g.chain.pairwise ⟨c, hcOld, creates_touches hccr⟩
        obtain ⟨pre, post, split⟩ := List.append_of_mem hd
        have hpost : ∀ y ∈ post, y.touches id = false := fun y hy =>
          hlast y (by rw [split]; simp [hy]) ((split ▸ g.chain).split.2 y hy)
        have hlm := lastMessage_split pre post d id hdt hpost
        have hnone : lastMessage s.accountLog id = none := by
          have := g.record id; unfold Server.record at hr; rw [this] at hr; simpa using hr
        rw [← split, hnone] at hlm
        have hdel : d.deletes id = true := by
          unfold LogEntry.message? at hlm
          cases hev : d.event with
          | newMessage m => simp [hev] at hlm
          | edit m => simp [hev] at hlm
          | delete ch ids => simpa [LogEntry.deletes, LogEntry.touches, LogEntry.ids, hev] using hdt
        have hd' : d ∈ s'.accountLog := by rw [hmore]; simp [hd]
        have := record_none_of_deletesL L' hd' hdel
        rw [this] at hsome; cases hsome
    exact ha2 id hsome' ⟨c, hcOld, hcle, hccr⟩

/-- A difference's plan writes nothing but its state, or a gathering over entries of the log. -/

theorem agrees_extend {shape shape' : Shape} {s s' : Server}     (h : ServerReachable shape s) (h' : ServerReachable shape' s') {store : Store} (ha : AgreesStrict store s)
    (hle : store.pts ≤ s.pts) (hext : Extends s s') : AgreesStrict store s' :=
  agrees_extendL (lawful_of_reachable h) (lawful_of_reachable h') ha hle hext

theorem difference_plan_shape {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {limits : Limits} {P : Nat} {st : AccountState} {a : Answer Unit} {plan : WritePlan Unit}
    (hans : (s.difference limits P none).toAnswer = some a) (hplan : differencePlan st a = some plan) :
    (plan.messages = #[] ∧ plan.updates = #[]) ∨
      ∃ T : List LogEntry, (∀ e ∈ T, e ∈ s.accountLog) ∧
        plan.messages = (gatheredOf s T).newMessages.map WireMessage.record ∧
        plan.updates = (gatheredOf s T).otherUpdates.map WireUpdate.record := by
  unfold Server.difference at hans
  by_cases hge : P ≥ s.pts
  · rw [ite_true_of hge] at hans
    simp only [WireAnswer.toAnswer, accountUpdates_difference, Option.some.injEq] at hans
    subst hans
    simp only [differencePlan, Option.some.injEq] at hplan
    subst hplan
    exact .inl ⟨rfl, rfl⟩
  · rw [ite_false_of hge] at hans
    simp only [isTooLong, Bool.false_eq_true, ↓reduceIte] at hans
    generalize hE : s.accountLog.filter (fun x => decide (x.pts > P)) = E at hans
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
      exact .inr ⟨T, inLog, rfl, rfl⟩
    · rw [ite_false_of hlt] at hans
      simp only [WireAnswer.toAnswer, accountUpdates_difference, Option.some.injEq] at hans
      subst hans
      simp only [differencePlan, Option.some.injEq] at hplan
      subst hplan
      exact .inr ⟨T, inLog, rfl, rfl⟩

theorem fold_keeps_some (us : List (UpdateRecord Unit)) (id : Nat)
    (h : ∀ u ∈ us, Neutral id u ∨ ∃ v, EditsTo id v u) : ∀ acc, acc.isSome → (us.foldl (stepU id) acc).isSome := by
  induction us with
  | nil => intro acc hs; exact hs
  | cons u rest ih =>
    intro acc hs
    simp only [List.foldl_cons]
    apply ih (fun w hw => h w (List.mem_cons_of_mem u hw))
    rcases h u (List.mem_cons_self ..) with hn | ⟨v, he⟩
    · rw [hn acc]; exact hs
    · rw [he acc, ite_true_of hs]; rfl

theorem puts_keep_some (rs : List (MessageRecord Unit)) (id : Nat) :
    ∀ acc : Option StoredMessage, acc.isSome →
      (rs.foldl (fun acc r => if r.key.id = id then some (StoredMessage.ofRecord r) else acc) acc).isSome := by
  induction rs with
  | nil => intro acc hs; exact hs
  | cons r rest ih =>
    intro acc hs
    simp only [List.foldl_cons]
    apply ih
    split
    · rfl
    · exact hs

theorem difference_deletes_only_gone {shape : Shape} {s : Server}     (h : ServerReachable shape s) {limits : Limits} {P : Nat} {st : AccountState} {a : Answer Unit}
    {plan : WritePlan Unit} {store : Store} {id : Nat}
    (hans : (s.difference limits P none).toAnswer = some a) (hplan : differencePlan st a = some plan)
    (before : (store.message id).isSome) (after : (store.apply plan).message id = none) : s.record id = none := by
  have g := good_of_reachable h
  rw [apply_message] at after
  rcases difference_plan_shape h hans hplan with ⟨hm, hu⟩ | ⟨T, inLog, hm, hu⟩
  · rw [hm, hu] at after
    simp only [Array.foldl_empty] at after
    rw [after] at before; cases before
  · rw [hm, hu, ← Array.foldl_toList, update_fold, ← Array.foldl_toList, put_fold] at after
    cases hr : s.record id with
    | none => rfl
    | some _ =>
      exfalso
      have hkeep := fold_keeps_some ((gatheredOf s T).otherUpdates.map WireUpdate.record).toList id (fun u hu' => by
        rcases updates_for_id g hu' id with hn | ⟨v, _, he, _⟩ | ⟨_, e, he, hdel⟩
        · exact .inl hn
        · exact .inr ⟨_, he⟩
        · have := record_none_of_deletes h (inLog e he) hdel; rw [hr] at this; cases this)
        _ (puts_keep_some ((gatheredOf s T).newMessages.map WireMessage.record).toList id _ before)
      rw [after] at hkeep; cases hkeep

end Proofs

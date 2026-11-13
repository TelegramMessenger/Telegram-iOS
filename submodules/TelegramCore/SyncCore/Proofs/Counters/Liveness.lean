import Proofs.Counters.LiveWorld
import Proofs.World.Liveness

/-!
The counters' liveness run (unread counters plan 4, Task 5): from every reachable world, quiescent steps reach one where
the account and every channel are synced (M3's run comes first), nothing of the counters' is in flight or pending, and
every shown key has an index and is confirmed.

The run is the proof's: M3's run; the host's feeds (every push applied, every local read acknowledged); a drain of
everything past its send; then macro steps between settled worlds (nothing past a send): a timer started, fired or
delivered, a stats feed, a stored read-all fed, or one operation's whole cycle with nothing else moving, so no commit is
raced. While a read-all is stored the run is directed at it; after, a potential drops with every macro step.
-/

namespace Model

open SyncCore SyncCore.Counters

/-! ### Runs of the counters' moves -/

/-- Quiescent counters moves, one after another. -/
inductive CtQRun : CounterWorld → CounterWorld → Prop
  | refl (w : CounterWorld) : CtQRun w w
  | step {w w1 w2 : CounterWorld} (c : CtChoice) : c.quiescent = true → w.move c = some w1 → CtQRun w1 w2 →
      CtQRun w w2

theorem CtQRun.trans {a b c : CounterWorld} (r1 : CtQRun a b) (r2 : CtQRun b c) : CtQRun a c := by
  induction r1 with
  | refl => exact r2
  | step c hq hm _ ih => exact .step c hq hm (ih r2)

theorem CtQRun.single {w w1 : CounterWorld} {c : CtChoice} (hq : c.quiescent = true) (hm : w.move c = some w1) :
    CtQRun w w1 :=
  .step c hq hm (.refl _)

theorem CtQRun.lift {W : UWorld} {ct' : CounterWorld} (r : CtQRun W.ct ct') : UQuiescentRun W { W with ct := ct' } := by
  suffices key : ∀ a b, CtQRun a b → ∀ W : UWorld, W.ct = a → UQuiescentRun W { W with ct := b } from key _ _ r W rfl
  intro a b r
  induction r with
  | refl => intro W hW; subst hW; exact .refl _
  | @step w0 w1 w2 c hq hm _ ih =>
    intro W hW
    subst hW
    have st : UQuiescentStep W { W with ct := w1 } := .ct c hq (by simp [UWorld.next, hm])
    exact .step st (ih { W with ct := w1 } rfl)

theorem UQuiescentRun.trans {a b c : UWorld} (r1 : UQuiescentRun a b) (r2 : UQuiescentRun b c) : UQuiescentRun a c := by
  induction r1 with
  | refl => exact r2
  | step s _ ih => exact .step s (ih r2)

theorem UQuiescentStep.reachable {w w' : UWorld} (h : UReachable w) (s : UQuiescentStep w w') : UReachable w' := by
  cases s with
  | main c _ _ hn => exact .step h (.next _ hn)
  | ct c _ hn => exact .step h (.next _ hn)

theorem UQuiescentRun.reachable {w w' : UWorld} (h : UReachable w) (r : UQuiescentRun w w') : UReachable w' := by
  induction r with
  | refl => exact h
  | step s _ ih => exact ih (s.reachable h)

theorem CtQRun.reachable {W : UWorld} (h : UReachable W) {ct' : CounterWorld} (r : CtQRun W.ct ct') :
    UReachable { W with ct := ct' } :=
  r.lift.reachable h

/-! ### Phase 1: M3's run -/

/-- An M3 quiescent run, lifted to the combined world: the counters follow it (kills, launches, resets). -/
theorem ct_lift_main {m m' : World} {n : Nat} (r : QuiescentRun m n m') :
    ∀ W : UWorld, W.main = m → ∃ W', UQuiescentRun W W' ∧ W'.main = m' := by
  induction r with
  | refl => intro W hm; exact ⟨W, .refl W, hm⟩
  | @step w0 m1 nn m2 s _ ih =>
    intro W hm
    obtain ⟨c, hq, hwat, hn⟩ := s
    subst hm
    have st : UQuiescentStep W { main := m1, ct := W.ct.noteStats (W.ct.afterMain W.main c) } :=
      .main c hq hwat (by simp [UWorld.next, hn])
    obtain ⟨W', r', hm'⟩ := ih { main := m1, ct := W.ct.noteStats (W.ct.afterMain W.main c) } rfl
    exact ⟨W', .step st r', hm'⟩

/-- The M3 run to a terminal world, lifted: the M3 world synced, every channel synced, the counters' core running. -/
theorem ct_main_phase {w : UWorld} (h : UReachable w) :
    ∃ W1, UQuiescentRun w W1 ∧ W1.ct.core.isSome = true ∧ ∀ W2 : UWorld, W2.main = W1.main → Synced W2.main ∧
      ∀ c ∈ W2.main.server.channels, ChannelSynced W2.main c.id := by
  have hm := ct_main_reachable h
  obtain ⟨_, m', r, ht⟩ := Proofs.run_to_terminal hm w.main.bound w.main 0 (.refl _) (Nat.sub_le _ _)
  have hm' := r.reachable hm
  obtain ⟨W1, r1, hm1⟩ := ct_lift_main r w rfl
  have h1 := r1.reachable h
  have hcore : m'.core.isSome = true := by
    cases hco : m'.core with
    | some _ => rfl
    | none =>
      exfalso
      exact ht m'.launched (.next .launch rfl (Or.inl (Proofs.terminal_watches ht)) (by simp [World.next, hco]))
  have hsy := Proofs.terminal_synced hm' ht
  have hch := fun c (hc : c ∈ m'.server.channels) => Proofs.channel_terminal_synced hm' ht hc
  refine ⟨W1, r1, by rw [(uInv_always h1).link, hm1]; simp [hcore, Proofs.terminal_state hm' ht], ?_⟩
  intro W2 hm2
  rw [hm2, hm1]; exact ⟨hsy, hch⟩

/-! ### What the counters' moves keep of the chats -/

/-- The pushes in flight, every key's local reads and the keys: what every quiescent move but `push` and `ack`
keeps. -/
structure ChatFrame (w w' : CounterWorld) : Prop where
  pushes : w'.pushes = w.pushes
  reads : w'.chats.map (·.pendingReads) = w.chats.map (·.pendingReads)
  keys : w'.chats.map (·.key) = w.chats.map (·.key)

theorem ChatFrame.refl (w : CounterWorld) : ChatFrame w w := ⟨rfl, rfl, rfl⟩

theorem ChatFrame.trans {w1 w2 w3 : CounterWorld} (h1 : ChatFrame w1 w2) (h2 : ChatFrame w2 w3) : ChatFrame w1 w3 :=
  ⟨h2.pushes.trans h1.pushes, h2.reads.trans h1.reads, h2.keys.trans h1.keys⟩

theorem ChatFrame.of_chats {w w' : CounterWorld} (hp : w'.pushes = w.pushes) (hc : w'.chats = w.chats) :
    ChatFrame w w' :=
  ⟨hp, by rw [hc], by rw [hc]⟩

theorem cf_update (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hk : ∀ c, (f c).key = c.key)
    (hr : ∀ c, (f c).pendingReads = c.pendingReads) : ChatFrame w (w.update k f) := by
  refine ⟨rfl, ?_, ?_⟩
  · unfold CounterWorld.update; simp only [List.map_map]
    congr 1; funext c; simp only [Function.comp]; split <;> simp [hr]
  · unfold CounterWorld.update; simp only [List.map_map]
    congr 1; funext c; simp only [Function.comp]; split <;> simp [hk]

theorem cf_changeChat (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hk : ∀ c, (f c).key = c.key)
    (hr : ∀ c, (f c).pendingReads = c.pendingReads) : ChatFrame w (w.changeChat k f) := by
  have h := cf_update w k (f := fun c => { f c with excused := excuseAll (f c).excused (w.uncovered c (f c)) })
    (fun c => hk c) (fun c => hr c)
  exact ⟨h.pushes, h.reads, h.keys⟩

theorem writeAnswer_key (c : CtChat) (kind : WriteKind) (count top : Nat) (tc : Bool) (at' : Nat) :
    (c.writeAnswer kind count top tc at').key = c.key := by
  unfold CtChat.writeAnswer CtChat.resetTo CtChat.withIndex
  split
  · rfl
  · split
    · rfl
    · split
      · split <;> rfl
      · rfl

theorem writeAnswer_reads (c : CtChat) (kind : WriteKind) (count top : Nat) (tc : Bool) (at' : Nat) :
    (c.writeAnswer kind count top tc at').pendingReads = c.pendingReads := by
  unfold CtChat.writeAnswer CtChat.resetTo CtChat.withIndex
  split
  · rfl
  · split
    · rfl
    · split
      · split <;> rfl
      · rfl

theorem cf_writePage (w : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (at' : Nat) :
    ChatFrame w (w.writePage k count top tc at') := by
  unfold CounterWorld.writePage
  refine cf_changeChat w k (fun c => ?_) (fun c => ?_)
  · dsimp only; split
    · split
      · exact writeAnswer_key ..
      · exact writeAnswer_key ..
    · exact writeAnswer_key ..
  · dsimp only; split
    · split
      · exact writeAnswer_reads ..
      · exact writeAnswer_reads ..
    · exact writeAnswer_reads ..

theorem cf_committed (w : CounterWorld) (t : Token) (r : CommitResult) : ChatFrame w (w.committed t r) :=
  ChatFrame.of_chats rfl rfl

theorem cf_foldl {α : Type} (f : CounterWorld → α → CounterWorld) (hf : ∀ acc x, ChatFrame acc (f acc x)) :
    ∀ (l : List α) (acc : CounterWorld), ChatFrame acc (l.foldl f acc)
  | [], acc => ChatFrame.refl acc
  | x :: xs, acc => by simp only [List.foldl_cons]; exact (hf acc x).trans (cf_foldl f hf xs _)

theorem cf_commitAnswer (w : CounterWorld) (t c : Token) : ChatFrame w (w.commitAnswer t c) := by
  have h0 : ChatFrame w { w with answered := w.answered.filter (·.1 != c) } := ChatFrame.of_chats rfl rfl
  unfold CounterWorld.commitAnswer
  dsimp only
  split
  · unfold CounterWorld.commitConfirm
    dsimp only
    exact h0.trans ((cf_foldl _ (fun acc r => by
      split
      · exact ChatFrame.refl _
      · exact cf_writePage ..) _ _).trans (cf_committed ..))
  · unfold CounterWorld.commitFill
    split
    · exact h0.trans (cf_committed ..)
    · split
      · exact h0.trans (cf_committed ..)
      · refine h0.trans (ChatFrame.trans (cf_changeChat _ _ ?_ ?_) (cf_committed ..))
        · intro c; rfl
        · intro c; rfl
  · unfold CounterWorld.commitRead
    split
    · exact h0.trans (cf_committed ..)
    · refine h0.trans (ChatFrame.trans (cf_changeChat _ _ ?_ ?_) (cf_committed ..))
      · intro c; dsimp only; split <;> rfl
      · intro c; dsimp only; split <;> rfl
  · exact h0.trans (cf_committed ..)

theorem cf_performEffect (w : CounterWorld) (e : Effect Token) : ChatFrame w (w.performEffect e) := by
  cases e with
  | send t r => exact ChatFrame.of_chats rfl rfl
  | commit t p =>
    simp only [CounterWorld.performEffect]
    split
    · exact cf_commitAnswer ..
    · exact cf_commitAnswer ..
    · exact cf_commitAnswer ..
    · exact cf_committed ..
  | startTimer t ms => exact ChatFrame.of_chats rfl rfl
  | cancel t => exact ChatFrame.of_chats rfl rfl

theorem cf_answerRequest (w : CounterWorld) (q : Token × Request × List (Key × Option Nat)) :
    ChatFrame w (w.answerRequest q) := by
  obtain ⟨t, r, vs⟩ := q
  cases r with
  | confirm keys => exact ChatFrame.of_chats rfl rfl
  | fill k lo hi => exact ChatFrame.of_chats rfl rfl
  | readAll k v =>
    have h := cf_update w k (f := fun c => { (c.touch c.server w.seq) with server := [], cleared := true, excused := excuseAll c.excused (((c.index.map (·.members)).getD []) ++ w.memberPushes k) }) (fun _ => rfl) (fun _ => rfl)
    exact ⟨h.pushes, h.reads, h.keys⟩

theorem cf_feed (w : CounterWorld) (x : Input Token) : ChatFrame w (w.feed x) := by
  unfold CounterWorld.feed; split
  · exact ChatFrame.of_chats rfl rfl
  · exact ChatFrame.refl _

theorem cf_noteStats (w w' : CounterWorld) : ChatFrame w' (CounterWorld.noteStats w w') :=
  ChatFrame.of_chats rfl rfl

/-- Every quiescent move but a push's and an acknowledgement's keeps the pushes, the local reads and the keys. -/
theorem cf_move {w w' : CounterWorld} {c : CtChoice} (hq : c.quiescent = true) (hp : ∀ i, c ≠ .push i)
    (ha : ∀ k id, c ≠ .ack k id) (hm : w.move c = some w') : ChatFrame w w' := by
  unfold CounterWorld.move at hm
  obtain ⟨w1, hn, rfl⟩ := Option.map_eq_some_iff.mp hm
  refine ChatFrame.trans ?_ (cf_noteStats w w1)
  cases c with
  | perform i =>
    simp only [CounterWorld.next] at hn
    obtain ⟨e, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact ChatFrame.trans (ChatFrame.of_chats (w' := { w with effects := w.effects.eraseIdx i }) rfl rfl)
      (cf_performEffect _ e)
  | answer i =>
    simp only [CounterWorld.next] at hn
    obtain ⟨q, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact ChatFrame.trans (ChatFrame.of_chats (w' := { w with requests := w.requests.eraseIdx i }) rfl rfl)
      (cf_answerRequest _ q)
  | deliver i =>
    simp only [CounterWorld.next] at hn
    split at hn
    · obtain ⟨x, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      exact ChatFrame.trans (ChatFrame.of_chats (w' := { w with inbox := w.inbox.eraseIdx i }) rfl rfl) (cf_feed _ x)
    · cases hn
  | fire i =>
    simp only [CounterWorld.next] at hn
    obtain ⟨t, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact ChatFrame.of_chats rfl rfl
  | push i => exact absurd rfl (hp i)
  | ack k id => exact absurd rfl (ha k id)
  | wantReadAll k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn
        · cases hn; exact cf_feed ..
      · cases hn
    · cases hn
  | stats k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn; refine ChatFrame.trans ?_ (cf_feed _ _); exact ChatFrame.of_chats rfl rfl
        · cases hn
      · cases hn
    · cases hn
  | _ => simp [CtChoice.quiescent] at hq

/-! ### Phase 2: the host's feeds -/

theorem sum_map_le {α : Type} : ∀ {l : List α} {a b : α → Nat}, (∀ x ∈ l, a x ≤ b x) →
    (l.map a).sum ≤ (l.map b).sum
  | [], _, _, _ => Nat.le_refl _
  | y :: l, a, b, h => by
    simp only [List.map_cons, List.sum_cons]
    exact Nat.add_le_add (h y (by simp)) (sum_map_le fun x hx => h x (List.mem_cons_of_mem _ hx))

theorem sum_map_lt {α : Type} : ∀ {l : List α} {a b : α → Nat}, (∀ x ∈ l, a x ≤ b x) → (∃ x ∈ l, a x < b x) →
    (l.map a).sum < (l.map b).sum
  | [], _, _, _, ⟨_, hx, _⟩ => by cases hx
  | y :: l, a, b, hle, ⟨x, hx, hlt⟩ => by
    simp only [List.map_cons, List.sum_cons]
    have h1 := hle y (by simp)
    have h2 := sum_map_le (l := l) (a := a) (b := b) fun x hx => hle x (List.mem_cons_of_mem _ hx)
    rcases List.mem_cons.mp hx with rfl | hx'
    · omega
    · have := sum_map_lt (l := l) (a := a) (b := b) (fun x hx => hle x (List.mem_cons_of_mem _ hx)) ⟨x, hx', hlt⟩
      omega

/-- What the host still has to feed: pushes in flight and local reads unacknowledged. -/
def CounterWorld.hostItems (w : CounterWorld) : Nat :=
  w.pushes.length + (w.chats.map (·.pendingReads.length)).sum

theorem applyPush_reads (c : CtChat) (p : CtPush) : (CounterWorld.applyPush c p).pendingReads = c.pendingReads := by
  rw [CtChat.applyPush_eq]
  have := CtChat.applyPushPre_parts c p
  split
  · simp [CtChat.withIndex, this]
  · split <;> simp [CtChat.withIndex, this]

theorem push_move {w : CounterWorld} {p : CtPush} {ps : List CtPush} (hp : w.pushes = p :: ps) :
    ∃ w', w.move (.push 0) = some w' ∧ w'.pushes = ps ∧ w'.core = w.core ∧
      w'.chats.map (·.pendingReads) = w.chats.map (·.pendingReads) := by
  have hf := cf_changeChat ({ w with pushes := ps } : CounterWorld) p.key (f := fun c => CounterWorld.applyPush c p)
    (fun c => (CtChat.frame_applyPush p).key c) (fun c => applyPush_reads c p)
  refine ⟨CounterWorld.noteStats w (({ w with pushes := ps } : CounterWorld).changeChat p.key
    (fun c => CounterWorld.applyPush c p)), by simp [CounterWorld.move, CounterWorld.next, hp], hf.pushes, rfl,
    hf.reads⟩

theorem ack_move {w : CounterWorld} (hk : (w.chats.map (·.key)).Nodup) {c : CtChat} (hc : c ∈ w.chats) {id : Nat}
    (hid : id ∈ c.pendingReads) :
    ∃ w', w.move (.ack c.key id) = some w' ∧ w'.pushes = w.pushes ∧ w'.core = w.core ∧
      (w'.chats.map (·.pendingReads.length)).sum < (w.chats.map (·.pendingReads.length)).sum := by
  have hco := CounterWorld.chatOf_of_mem hk hc
  have hcon : c.pendingReads.contains id = true := by simp [hid]
  refine ⟨CounterWorld.noteStats w { w.update c.key (fun c => { (c.touch [id] w.seq).withIndex CounterIndex.touch with pendingReads := c.pendingReads.erase id, server := c.server.erase id }) with seq := w.seq + 1 },
    by simp [CounterWorld.move, CounterWorld.next, hco, hid], rfl, rfl, ?_⟩
  simp only [CounterWorld.noteStats, CounterWorld.update, List.map_map]
  apply sum_map_lt
  · intro x _
    simp only [Function.comp]
    split
    · exact List.length_erase_le
    · exact Nat.le_refl _
  · refine ⟨c, hc, ?_⟩
    simp only [Function.comp, beq_self_eq_true, ite_true]
    rw [List.length_erase_of_mem hid]
    have := List.length_pos_of_mem hid
    omega

theorem ct_feeds {W : UWorld} (h : UReachable W) (hc : W.ct.core.isSome = true) :
    ∃ ct', CtQRun W.ct ct' ∧ ct'.core.isSome = true ∧ ct'.pushes = [] ∧ ∀ c ∈ ct'.chats, c.pendingReads = [] := by
  suffices key : ∀ n, ∀ W : UWorld, UReachable W → W.ct.core.isSome = true → W.ct.hostItems = n →
      ∃ ct', CtQRun W.ct ct' ∧ ct'.core.isSome = true ∧ ct'.pushes = [] ∧ ∀ c ∈ ct'.chats, c.pendingReads = [] from
    key _ W h hc rfl
  intro n
  induction n using Nat.strongRecOn with
  | ind n ih =>
    intro W h hc hn
    cases hp : W.ct.pushes with
    | cons p ps =>
      obtain ⟨w1, hm, hp1, hc1, hr1⟩ := push_move hp
      have h1 := (CtQRun.single rfl hm : CtQRun W.ct w1).reachable h
      have hlt : w1.hostItems < n := by
        rw [← hn]
        unfold CounterWorld.hostItems
        have : (w1.chats.map (·.pendingReads.length)) = (W.ct.chats.map (·.pendingReads.length)) := by
          have := congrArg (List.map List.length) hr1
          simp only [List.map_map] at this
          exact this
        rw [this, hp, hp1]; simp
      obtain ⟨ct', r', h'⟩ := ih _ hlt { W with ct := w1 } h1 (by rw [← hc]; exact congrArg Option.isSome hc1) rfl
      exact ⟨ct', .step (.push 0) rfl hm r', h'⟩
    | nil =>
      by_cases hr : ∀ c ∈ W.ct.chats, c.pendingReads = []
      · exact ⟨W.ct, .refl _, hc, hp, hr⟩
      · obtain ⟨c, hcm, hne⟩ : ∃ c ∈ W.ct.chats, c.pendingReads ≠ [] :=
          Classical.byContradiction fun hn' => hr fun c hc => Classical.byContradiction fun hc' => hn' ⟨c, hc, hc'⟩
        obtain ⟨id, ids, hids⟩ := List.exists_cons_of_ne_nil hne
        obtain ⟨w1, hm, hp1, hc1, hlt1⟩ := ack_move (ctBase_always h).keys hcm (id := id) (by rw [hids]; simp)
        have h1 := (CtQRun.single rfl hm : CtQRun W.ct w1).reachable h
        have hlt : w1.hostItems < n := by
          rw [← hn]; unfold CounterWorld.hostItems; rw [hp1]; omega
        obtain ⟨ct', r', h'⟩ := ih _ hlt { W with ct := w1 } h1 (by rw [← hc]; exact congrArg Option.isSome hc1) rfl
        exact ⟨ct', .step (.ack c.key id) rfl hm r', h'⟩

/-! ### Phase 3: the drain -/

/-- Nothing past a send: no push in flight, no local read unacknowledged, no request out, no commit to perform, no
answer or commit's end in the inbox. -/
structure CounterWorld.Settled (w : CounterWorld) : Prop where
  pushes : w.pushes = []
  reads : ∀ c ∈ w.chats, c.pendingReads = []
  requests : w.requests = []
  commits : ∀ t p, Effect.commit t p ∉ w.effects
  inbox : ∀ x ∈ w.inbox, inOpTok x = none


def isAnsIn : Input Token → Bool
  | .answered .. => true
  | _ => false

def isComIn : Input Token → Bool
  | .committed .. => true
  | _ => false

def isComEff : Effect Token → Bool
  | .commit .. => true
  | _ => false

/-- Everything past its send, each item weighted by the moves left to its commit's end. -/
def CounterWorld.drainW (w : CounterWorld) : Nat :=
  4 * w.requests.length + 3 * w.inbox.countP isAnsIn + 2 * w.effects.countP isComEff + w.inbox.countP isComIn

theorem countP_eraseIdx {α : Type} {l : List α} {i : Nat} {a : α} (h : l[i]? = some a) (p : α → Bool) :
    (l.eraseIdx i).countP p + (if p a then 1 else 0) = l.countP p := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at h
  rw [h2, h1]
  simp only [List.countP_append, List.countP_cons]
  omega

theorem drain_answer {w : CounterWorld} {q : Token × Request × List (Key × Option Nat)} {qs : List _}
    (hq : w.requests = q :: qs) :
    ∃ w', w.move (.answer 0) = some w' ∧ ChatFrame w w' ∧ w'.core = w.core ∧ w'.drainW < w.drainW := by
  have hf := cf_answerRequest ({ w with requests := qs } : CounterWorld) q
  obtain ⟨_, _, _, hi, he, hr, _, hco, _⟩ := answerRequest_parts ({ w with requests := qs } : CounterWorld) q
  refine ⟨CounterWorld.noteStats w (({ w with requests := qs } : CounterWorld).answerRequest q),
    by simp [CounterWorld.move, CounterWorld.next, hq], ?_, hco, ?_⟩
  · exact ⟨hf.pushes, hf.reads, hf.keys⟩
  · simp only [CounterWorld.drainW, CounterWorld.noteStats, hi, he, hr, hq, List.countP_append]
    simp [isAnsIn, isComIn]
    omega

theorem drain_deliver {w : CounterWorld} {s : State} (hc : w.core = some s) (ho : s.Ok) {i : Nat} {x : Input Token}
    (hx : w.inbox[i]? = some x) (hb : x.benign) (hk : isAnsIn x = true ∨ isComIn x = true) :
    ∃ w', w.move (.deliver i) = some w' ∧ ChatFrame w w' ∧ w'.core.isSome = true ∧ w'.drainW < w.drainW := by
  have hsome : w.core.isSome = true := by rw [hc]; rfl
  have hnext : w.next (.deliver i) = some (({ w with inbox := w.inbox.eraseIdx i } : CounterWorld).feed x) := by
    simp [CounterWorld.next, hsome, hx]
  have hfeed := ct_feed_some (w := ({ w with inbox := w.inbox.eraseIdx i } : CounterWorld)) hc x
  refine ⟨CounterWorld.noteStats w (({ w with inbox := w.inbox.eraseIdx i } : CounterWorld).feed x),
    by simp [CounterWorld.move, hnext], ?_, ?_, ?_⟩
  · exact ChatFrame.trans (ChatFrame.of_chats (w' := { w with inbox := w.inbox.eraseIdx i }) rfl rfl)
      ((cf_feed _ x).trans (cf_noteStats _ _))
  · simp only [CounterWorld.noteStats, hfeed]; rfl
  · simp only [CounterWorld.drainW, CounterWorld.noteStats, hfeed, List.countP_append]
    have e1 := countP_eraseIdx hx isAnsIn
    have e2 := countP_eraseIdx hx isComIn
    have hcm : (s.step x).effects.toList.countP isComEff ≤ (if isAnsIn x then 1 else 0) := by
      rcases (ct_step_live s x ho hb).commits with hn | ⟨o0, _, c, _, hx0, he, _⟩
      · have : (s.step x).effects.toList.countP isComEff = 0 := by
          rw [List.countP_eq_zero]
          intro e he' hce
          cases e with
          | commit t p => exact hn _ he' t p rfl
          | _ => simp [isComEff] at hce
        omega
      · rw [he, hx0]; simp [isComEff, isAnsIn]
    rcases hk with hk | hk
    · have : isComIn x = false := by cases x <;> simp_all [isAnsIn, isComIn]
      rw [hk, if_pos rfl] at e1 hcm
      rw [this, if_neg Bool.false_ne_true] at e2
      omega
    · have : isAnsIn x = false := by cases x <;> simp_all [isAnsIn, isComIn]
      rw [hk, if_pos rfl] at e2
      rw [this, if_neg Bool.false_ne_true] at e1 hcm
      omega

theorem ct_drain_perform {w : CounterWorld} {i : Nat} {t : Token} {p : Plan Token}
    (he : w.effects[i]? = some (.commit t p)) :
    ∃ w', w.move (.perform i) = some w' ∧ ChatFrame w w' ∧ w'.core = w.core ∧ w'.drainW < w.drainW := by
  have hnext : w.next (.perform i) =
      some (({ w with effects := w.effects.eraseIdx i } : CounterWorld).performEffect (.commit t p)) := by
    simp [CounterWorld.next, he]
  have e1 := countP_eraseIdx he isComEff
  simp only [isComEff, ite_true] at e1
  refine ⟨CounterWorld.noteStats w (({ w with effects := w.effects.eraseIdx i } : CounterWorld).performEffect
    (.commit t p)), by simp [CounterWorld.move, hnext], ?_, ?_, ?_⟩
  · exact ChatFrame.trans (ChatFrame.of_chats (w' := { w with effects := w.effects.eraseIdx i }) rfl rfl)
      ((cf_performEffect _ _).trans (cf_noteStats _ _))
  · simp only [CounterWorld.noteStats, CounterWorld.performEffect]
    split
    · exact (commitAnswer_parts _ _ _).1
    · exact (commitAnswer_parts _ _ _).1
    · exact (commitAnswer_parts _ _ _).1
    · rfl
  · have key : ∀ w1 : CounterWorld, w1.effects = w.effects.eraseIdx i → w1.requests = w.requests →
        (∃ r, w1.inbox = w.inbox ++ [.committed t r]) → w1.drainW < w.drainW := by
      intro w1 h1 h2 ⟨r, h3⟩
      simp only [CounterWorld.drainW, h1, h2, h3, List.countP_append]
      simp [isAnsIn, isComIn]
      omega
    simp only [CounterWorld.noteStats, CounterWorld.performEffect]
    split
    all_goals first
      | (obtain ⟨_, h1, h2, _, ⟨ag, h3⟩, _⟩ := commitAnswer_parts ({ w with effects := w.effects.eraseIdx i } : CounterWorld) t _
         exact key _ h1 h2 ⟨_, h3⟩)
      | exact key _ rfl rfl ⟨_, rfl⟩

theorem ct_drain {W : UWorld} (h : UReachable W) (hc : W.ct.core.isSome = true) (hp : W.ct.pushes = [])
    (hr : ∀ c ∈ W.ct.chats, c.pendingReads = []) : ∃ ct', CtQRun W.ct ct' ∧ ct'.core.isSome = true ∧ ct'.Settled := by
  suffices key : ∀ n, ∀ W : UWorld, UReachable W → W.ct.core.isSome = true → W.ct.pushes = [] →
      (∀ c ∈ W.ct.chats, c.pendingReads = []) → W.ct.drainW = n →
      ∃ ct', CtQRun W.ct ct' ∧ ct'.core.isSome = true ∧ ct'.Settled from key _ W h hc hp hr rfl
  intro n
  induction n using Nat.strongRecOn with
  | ind n ih =>
    intro W h hc hp hr hn
    have go : ∀ (c : CtChoice) (w1 : CounterWorld), c.quiescent = true → W.ct.move c = some w1 → ChatFrame W.ct w1 →
        w1.core.isSome = true → w1.drainW < n →
        ∃ ct', CtQRun W.ct ct' ∧ ct'.core.isSome = true ∧ ct'.Settled := by
      intro c w1 hq hm hf hc1 hlt
      have h1 := (CtQRun.single hq hm : CtQRun W.ct w1).reachable h
      have hr1 : ∀ c ∈ w1.chats, c.pendingReads = [] := by
        intro c hcm
        have : c.pendingReads ∈ w1.chats.map (·.pendingReads) := List.mem_map.mpr ⟨c, hcm, rfl⟩
        rw [hf.reads] at this
        obtain ⟨c0, hc0, he⟩ := List.mem_map.mp this
        rw [← he]; exact hr c0 hc0
      obtain ⟨ct', r', h'⟩ := ih _ hlt { W with ct := w1 } h1 hc1 (hf.pushes.trans hp) hr1 rfl
      exact ⟨ct', .step c hq hm r', h'⟩
    obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hc
    have hl := (ctLInv_always h).on s hs
    cases hq : W.ct.requests with
    | cons q qs =>
      obtain ⟨w1, hm, hf, hc1, hlt⟩ := drain_answer hq
      exact go _ w1 rfl hm hf (by rw [hc1]; exact hc) (hn ▸ hlt)
    | nil =>
      by_cases hin : ∃ (i : Nat) (x : Input Token), W.ct.inbox[i]? = some x ∧ (isAnsIn x = true ∨ isComIn x = true)
      · obtain ⟨i, x, hx, hk⟩ := hin
        have hxm : x ∈ W.ct.inbox := List.mem_of_getElem? hx
        obtain ⟨w1, hm, hf, hc1, hlt⟩ :=
          drain_deliver hs hl.1.ok hx (hl.1.inbox x hxm).benign hk
        exact go _ w1 rfl hm hf hc1 (hn ▸ hlt)
      · by_cases hef : ∃ (i : Nat) (t : Token) (p : Plan Token), W.ct.effects[i]? = some (.commit t p)
        · obtain ⟨i, t, p, he⟩ := hef
          obtain ⟨w1, hm, hf, hc1, hlt⟩ := ct_drain_perform he
          exact go _ w1 rfl hm hf (by rw [hc1]; exact hc) (hn ▸ hlt)
        · refine ⟨W.ct, .refl _, hc, ⟨hp, hr, hq, ?_, ?_⟩⟩
          · intro t p hm
            obtain ⟨i, hi⟩ := List.mem_iff_getElem?.mp hm
            exact hef ⟨i, t, p, hi⟩
          · intro x hx
            obtain ⟨i, hi⟩ := List.mem_iff_getElem?.mp hx
            cases x with
            | answered t a => exact (hin ⟨i, _, hi, Or.inl rfl⟩).elim
            | committed t r => exact (hin ⟨i, _, hi, Or.inr rfl⟩).elim
            | _ => rfl

/-! ### Settled worlds and their macro steps -/

theorem settled_facts {W : UWorld} (h : UReachable W) {s : State} (hc : W.ct.core = some s) (hs : W.ct.Settled) :
    W.ct.answered = [] ∧ (∀ o ∈ s.running, o.stage = .request ∧ Effect.send o.token o.request ∈ W.ct.effects) ∧
      (∀ x ∈ W.ct.inbox, ∃ t, x = .timerFired t) := by
  obtain ⟨hf, _⟩ := (ctLInv_always h).on s hc
  have hcont : ∀ c, c ∉ W.ct.contents := by
    intro c hc'
    obtain ⟨e, he, hce⟩ := List.mem_filterMap.mp hc'
    cases e with
    | commit t p => exact hs.commits t p he
    | _ => simp [effContent] at hce
  refine ⟨?_, ?_, ?_⟩
  · apply List.eq_nil_iff_forall_not_mem.mpr
    intro a ha
    rcases hf.owned.records a ha with ⟨o, _, _, _, hin⟩ | hcm
    · have := hs.inbox _ hin; simp at this
    · exact hcont _ hcm
  · intro o ho
    have hv := hf.ev o ho
    unfold CtEv at hv
    cases hst : o.stage with
    | request =>
      rw [hst] at hv
      rcases hv with h1 | ⟨vs, h2⟩ | ⟨e, h3⟩ | ⟨h4, _⟩
      · exact ⟨rfl, h1⟩
      · rw [hs.requests] at h2; cases h2
      · have := hs.inbox _ h3; simp at this
      · have := hs.inbox _ h4; simp at this
    | committing =>
      rw [hst] at hv
      rcases hv with ⟨c, h1, _⟩ | ⟨r, h2⟩
      · exact absurd h1 (hs.commits _ _)
      · have := hs.inbox _ h2; simp at this
  · intro x hx
    have hk := hf.inbox x hx
    have hn := hs.inbox x hx
    cases x with
    | timerFired t => exact ⟨t, rfl⟩
    | answered t a => simp at hn
    | committed t r => simp at hn
    | visible _ => exact hk.elim
    | stats _ _ => exact hk.elim
    | jump _ _ _ => exact hk.elim
    | readAll _ _ => exact hk.elim

theorem noteStats_cf {w w' : CounterWorld} (h : ∀ k, w'.confirmedOf k = w.confirmedOf k) :
    CounterWorld.noteStats w w' = w' := by
  unfold CounterWorld.noteStats
  have : w'.told.filter (fun e => w.confirmedOf e.1 == w'.confirmedOf e.1) = w'.told := by
    apply List.filter_eq_self.mpr
    intro e _
    simp [h]
  rw [this]

theorem eraseIdx_append_single {α : Type} (l : List α) (x : α) : (l ++ [x]).eraseIdx l.length = l := by
  induction l with
  | nil => rfl
  | cons a l ih => simp only [List.cons_append, List.length_cons, List.eraseIdx_cons_succ, ih]

theorem mac_startTimer {w : CounterWorld} {i : Nat} {t : Token} {ms : Nat}
    (he : w.effects[i]? = some (.startTimer t ms)) :
    w.move (.perform i) = some { w with effects := w.effects.eraseIdx i, timers := w.timers ++ [t] } := by
  simp only [CounterWorld.move, CounterWorld.next, he, Option.map_some, CounterWorld.performEffect]
  exact congrArg some (noteStats_id rfl)

theorem mac_fire {w : CounterWorld} {i : Nat} {t : Token} (ht : w.timers[i]? = some t) :
    w.move (.fire i) = some { w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired t] } := by
  simp only [CounterWorld.move, CounterWorld.next, ht, Option.map_some]
  exact congrArg some (noteStats_id rfl)

theorem mac_deliver {w : CounterWorld} {s : State} (hc : w.core = some s) {i : Nat} {x : Input Token}
    (hx : w.inbox[i]? = some x) :
    w.move (.deliver i) = some { w with inbox := w.inbox.eraseIdx i, core := some (s.step x).state, effects := w.effects ++ (s.step x).effects.toList } := by
  have hsome : w.core.isSome = true := by rw [hc]; rfl
  simp only [CounterWorld.move, CounterWorld.next, hsome, if_true, hx, Option.map_some]
  rw [ct_feed_some (w := ({ w with inbox := w.inbox.eraseIdx i } : CounterWorld)) hc x]
  exact congrArg some (noteStats_id rfl)

theorem mac_stats {w : CounterWorld} {s : State} (hc : w.core = some s) {k : Key} {c : CtChat} {i : CounterIndex}
    (hco : w.chatOf k = some c) (hi : c.index = some i) (hv : k ∈ w.visible)
    (ht : w.told.find? (·.1 == k) ≠ some (k, i.confirmed)) :
    w.move (.stats k) = some { w with told := (k, i.confirmed) :: w.told.filter (·.1 != k), core := some (s.step (H := Token) (.stats k i.confirmed)).state, effects := w.effects ++ (s.step (.stats k i.confirmed)).effects.toList } := by
  have hcond : (w.visible.contains k && w.told.find? (·.1 == k) != some (k, i.confirmed)) = true := by
    simp [hv, ht]
  simp only [CounterWorld.move, CounterWorld.next, hc, hco, hi, hcond, if_true, Option.map_some, CounterWorld.feed]
  exact congrArg some (noteStats_id rfl)

theorem mac_wantReadAll {w : CounterWorld} {s : State} (hc : w.core = some s) {k : Key} {c : CtChat} {v : Nat}
    (hco : w.chatOf k = some c) (hra : c.readAll = some v) (hh : CounterWorld.holdsReadAll s k v = false) :
    w.move (.wantReadAll k) = some { w with core := some (s.step (H := Token) (.readAll k v)).state, effects := w.effects ++ (s.step (.readAll k v)).effects.toList } := by
  simp only [CounterWorld.move, CounterWorld.next, hc, hco, hra, hh, Bool.false_eq_true, if_false, Option.map_some,
    CounterWorld.feed]
  exact congrArg some (noteStats_id rfl)

/-! ### One operation's cycle: sent, answered, its answer delivered, its commit performed, its end delivered -/

theorem cyc_send {w : CounterWorld} (hr : w.requests = []) {i : Nat} {t : Token} {r : Request}
    (he : w.effects[i]? = some (.send t r)) :
    w.move (.perform i) = some { w with effects := w.effects.eraseIdx i, requests := [(t, r, (requestKeys r).map fun k => (k, w.versionOf k))], log := w.log ++ [r] } := by
  simp only [CounterWorld.move, CounterWorld.next, he, Option.map_some, CounterWorld.performEffect,
    CounterWorld.sent, hr, List.nil_append]
  exact congrArg some (noteStats_id rfl)

theorem answerRequest_cf (w : CounterWorld) (q : Token × Request × List (Key × Option Nat)) (k : Key) :
    (w.answerRequest q).confirmedOf k = w.confirmedOf k := by
  obtain ⟨t, r, vs⟩ := q
  cases r with
  | confirm keys => rfl
  | fill k' lo hi => rfl
  | readAll k' v =>
    have e : (w.answerRequest (t, .readAll k' v, vs)).chatOf k = (w.update k' fun c => { (c.touch c.server w.seq) with server := [], cleared := true, excused := excuseAll c.excused (((c.index.map (·.members)).getD []) ++ w.memberPushes k') }).chatOf k := rfl
    unfold CounterWorld.confirmedOf
    rw [e, CounterWorld.chatOf_update w k' (f := fun c => { (c.touch c.server w.seq) with server := [], cleared := true, excused := excuseAll c.excused (((c.index.map (·.members)).getD []) ++ w.memberPushes k') }) (fun _ => rfl) k]
    cases w.chatOf k with
    | none => rfl
    | some c => simp only [Option.map_some]; split <;> rfl

theorem cyc_answer {w : CounterWorld} {q : Token × Request × List (Key × Option Nat)} (hr : w.requests = [q]) :
    w.move (.answer 0) = some (({ w with requests := [] } : CounterWorld).answerRequest q) := by
  simp only [CounterWorld.move, CounterWorld.next, hr, List.getElem?_cons_zero, Option.map_some,
    List.eraseIdx_cons_zero]
  exact congrArg some (noteStats_cf fun k => answerRequest_cf _ q k)

theorem cyc_commit {w : CounterWorld} {E : List (Effect Token)} {t c : Token} {r : Request}
    (he : w.effects = E ++ [.commit t (r.plan c)]) :
    w.move (.perform E.length) =
      some (CounterWorld.noteStats w (({ w with effects := E } : CounterWorld).commitAnswer t c)) := by
  have hg : w.effects[E.length]? = some (.commit t (r.plan c)) := by rw [he]; simp
  have hx : w.effects.eraseIdx E.length = E := by rw [he]; exact eraseIdx_append_single E _
  simp only [CounterWorld.move, CounterWorld.next, hg, Option.map_some, hx]
  cases r <;> rfl

/-- The advanced operation's commit ends: the machine's `onCommitted` for it. -/
theorem ct_step_committed (s : State) (o : Op) (ho : o ∈ s.running) (hnd : (s.running.map (·.token)).Nodup)
    (hfr : ∀ g ∈ s.running, g.token.n < s.nextToken) (r : CommitResult) :
    (s.advance o).step (H := Token) (.committed s.token r) =
      (s.advance o).onCommitted { o with token := s.token, stage := .committing } r := by
  obtain ⟨pre, post, hsplit⟩ := List.append_of_mem ho
  have hnd' := hnd
  rw [hsplit, List.map_append, List.map_cons] at hnd'
  have hnotin : o.token ∉ pre.map (·.token) := by
    intro hm
    exact (List.nodup_append.mp hnd').2.2 _ hm _ (List.mem_cons_self) rfl
  have hfind : (s.advance o).running.find? (·.token == s.token) =
      some { o with token := s.token, stage := .committing } := by
    simp only [State.advance]
    rw [hsplit, List.find?_map, List.find?_append]
    have hn : pre.find? ((·.token == s.token) ∘ fun g =>
        if g.token == o.token then { g with token := s.token, stage := .committing } else g) = none := by
      apply List.find?_eq_none.mpr
      intro g hg
      have hgo : (g.token == o.token) = false := by
        simp only [beq_eq_false_iff_ne]
        intro he; exact hnotin (List.mem_map.mpr ⟨g, hg, he⟩)
      have hgs : g.token ≠ s.token := by
        intro he
        have := hfr g (by rw [hsplit]; exact List.mem_append_left _ hg)
        rw [he] at this; exact Nat.lt_irrefl _ this
      simp [Function.comp, hgo, hgs]
    rw [hn]
    simp [List.find?_cons, Function.comp]
  unfold State.step
  dsimp only
  rw [hfind]

theorem mem_iff_idx {α : Type} {l : List α} {a : α} (h : a ∈ l) : ∃ i : Nat, l[i]? = some a :=
  List.mem_iff_getElem?.mp h

/-- The world a cycle's commit is written into: the operation's request sent and answered (the answer's record kept),
its answer delivered. -/
def cycX (w : CounterWorld) (i0 : Nat) (o : Op) (s : State) : CounterWorld :=
  { (({ w with effects := w.effects.eraseIdx i0, requests := [], log := w.log ++ [o.request] } : CounterWorld).answerRequest (o.token, o.request, (requestKeys o.request).map fun k => (k, w.versionOf k))) with inbox := w.inbox, core := some (s.advance o), effects := w.effects.eraseIdx i0 }

/-- One operation's cycle in a settled world: its send performed, its request answered, the answer delivered (the
machine moves it to its commit), the commit performed (the host writes it) and its end delivered; nothing else moves.
The world ends with the operation gone (`onCommitted`) and the chats as the commit wrote them. -/
theorem ct_cycle {W : UWorld} (h : UReachable W) {s : State} (hc : W.ct.core = some s) (hs : W.ct.Settled) {o : Op}
    (ho : o ∈ s.running) :
    ∃ ct' : CounterWorld, ∃ ag : List Key, ∃ i0 : Nat, W.ct.effects[i0]? = some (.send o.token o.request) ∧
      CtQRun W.ct ct' ∧
      ct'.core = some ((s.advance o).onCommitted (H := Token) { o with token := s.token, stage := .committing } (.done ag [])).state ∧
      ct'.effects = W.ct.effects.eraseIdx i0 ++ ((s.advance o).onCommitted (H := Token) { o with token := s.token, stage := .committing } (.done ag [])).effects.toList ∧
      ct'.inbox = W.ct.inbox ∧ ct'.timers = W.ct.timers ∧ ct'.requests = [] ∧ ct'.answered = [] ∧
      ct'.visible = W.ct.visible ∧ ChatFrame W.ct ct' ∧
      ct'.told = W.ct.told.filter (fun e => W.ct.confirmedOf e.1 == ct'.confirmedOf e.1) ∧
      ct'.chats = ((cycX W.ct i0 o s).commitAnswer s.token o.token).chats ∧
      ((cycX W.ct i0 o s).commitAnswer s.token o.token).inbox = W.ct.inbox ++ [.committed s.token (.done ag [])] ∧
      (∀ e ∈ ((s.advance o).onCommitted (H := Token) { o with token := s.token, stage := .committing } (.done ag [])).effects.toList, isComEff e = false) ∧
      (s.advance o).Ok := by
  obtain ⟨hans, hops, _⟩ := settled_facts h hc hs
  obtain ⟨hst, hsend⟩ := hops o ho
  obtain ⟨i0, hi0⟩ := mem_iff_idx hsend
  obtain ⟨hf, _⟩ := (ctLInv_always h).on s hc
  have hnd := hf.ok.base.nodup
  have hfr := hf.ok.base.fresh
  -- 1: the send
  have m1 := cyc_send hs.requests hi0
  -- 2: the answer
  have m2 := cyc_answer (w := { W.ct with effects := W.ct.effects.eraseIdx i0, requests := [(o.token, o.request, (requestKeys o.request).map fun k => (k, W.ct.versionOf k))], log := W.ct.log ++ [o.request] }) rfl
  obtain ⟨ans, _, ha2, hi2, he2, hr2, ht2, hc2, hv2, htold2⟩ := answerRequest_parts
    ({ W.ct with effects := W.ct.effects.eraseIdx i0, requests := [], log := W.ct.log ++ [o.request] } : CounterWorld)
    (o.token, o.request, (requestKeys o.request).map fun k => (k, W.ct.versionOf k))
  -- 3: the answer delivered
  have hx3 : (({ W.ct with effects := W.ct.effects.eraseIdx i0, requests := [], log := W.ct.log ++ [o.request] } : CounterWorld).answerRequest (o.token, o.request, (requestKeys o.request).map fun k => (k, W.ct.versionOf k))).inbox[W.ct.inbox.length]? = some (.answered o.token (.answered o.token)) := by
    rw [hi2]; simp
  have m3 := mac_deliver (by rw [hc2]; exact hc) hx3
  have hinb : (({ W.ct with effects := W.ct.effects.eraseIdx i0, requests := [], log := W.ct.log ++ [o.request] } : CounterWorld).answerRequest (o.token, o.request, (requestKeys o.request).map fun k => (k, W.ct.versionOf k))).inbox.eraseIdx W.ct.inbox.length = W.ct.inbox := by
    rw [hi2]; exact eraseIdx_append_single _ _
  rw [hinb, ct_step_answered s o o.token ho hst hnd, he2] at m3
  -- 4: the commit performed
  have m4 := cyc_commit (E := W.ct.effects.eraseIdx i0) (t := s.token) (c := o.token) (r := o.request)
    (w := { (({ W.ct with effects := W.ct.effects.eraseIdx i0, requests := [], log := W.ct.log ++ [o.request] } : CounterWorld).answerRequest (o.token, o.request, (requestKeys o.request).map fun k => (k, W.ct.versionOf k))) with inbox := W.ct.inbox, core := some (s.commit (H := Token) o (o.request.plan o.token)).state, effects := W.ct.effects.eraseIdx i0 ++ (s.commit (H := Token) o (o.request.plan o.token)).effects.toList }) rfl
  obtain ⟨hc4, he4, hr4, ha4, ⟨ag, hi4⟩, ht4, hv4, htold4⟩ := commitAnswer_parts (cycX W.ct i0 o s) s.token o.token
  -- 5: the commit's end delivered
  have hx5 : (CounterWorld.noteStats { (({ W.ct with effects := W.ct.effects.eraseIdx i0, requests := [], log := W.ct.log ++ [o.request] } : CounterWorld).answerRequest (o.token, o.request, (requestKeys o.request).map fun k => (k, W.ct.versionOf k))) with inbox := W.ct.inbox, core := some (s.commit (H := Token) o (o.request.plan o.token)).state, effects := W.ct.effects.eraseIdx i0 ++ (s.commit (H := Token) o (o.request.plan o.token)).effects.toList } ((cycX W.ct i0 o s).commitAnswer s.token o.token)).inbox[W.ct.inbox.length]? = some (.committed s.token (.done ag [])) := by
    show ((cycX W.ct i0 o s).commitAnswer s.token o.token).inbox[W.ct.inbox.length]? = _
    rw [hi4]; simp [cycX]
  have m5 := mac_deliver (s := s.advance o) (by show ((cycX W.ct i0 o s).commitAnswer s.token o.token).core = _; rw [hc4]; rfl) hx5
  have hinb5 : ((cycX W.ct i0 o s).commitAnswer s.token o.token).inbox.eraseIdx W.ct.inbox.length = W.ct.inbox := by
    rw [hi4]; exact eraseIdx_append_single _ _
  have hstep5 := ct_step_committed s o ho hnd hfr (.done ag [])
  obtain ⟨w4, r4, hc4'⟩ : ∃ w4, CtQRun W.ct w4 ∧ w4.core = some (s.advance o) :=
    ⟨_, .step _ rfl m1 (.step _ rfl m2 (.step _ rfl m3 (.single rfl m4))), by
      show ((cycX W.ct i0 o s).commitAnswer s.token o.token).core = _; rw [hc4]; rfl⟩
  have hok := ((ctLInv_always (r4.reachable h)).on (s.advance o) hc4').1.ok
  have hnc : ∀ e ∈ ((s.advance o).onCommitted (H := Token) { o with token := s.token, stage := .committing } (.done ag [])).effects.toList, isComEff e = false := by
    rw [← hstep5]
    rcases (ct_step_live (s.advance o) (.committed s.token (.done ag [])) hok ⟨ag, rfl⟩).commits with
      hn | ⟨_, _, _, _, hx, _⟩
    · intro e he
      cases e with
      | commit t p => exact absurd rfl (hn _ he t p)
      | _ => rfl
    · cases hx
  refine ⟨_, ag, i0, hi0, .step _ rfl m1 (.step _ rfl m2 (.step _ rfl m3 (.step _ rfl m4 (.single rfl m5)))),
    ?_, ?_, hinb5, ?_, ?_, ?_, ?_, ?_, ?_, rfl, hi4, hnc, hok⟩
  · show some ((s.advance o).step (H := Token) (.committed s.token (.done ag []))).state = _
    rw [hstep5]
  · show ((cycX W.ct i0 o s).commitAnswer s.token o.token).effects ++ ((s.advance o).step (H := Token) (.committed s.token (.done ag []))).effects.toList = _
    rw [he4, hstep5]; rfl
  · show ((cycX W.ct i0 o s).commitAnswer s.token o.token).timers = _
    rw [ht4]; exact ht2
  · show ((cycX W.ct i0 o s).commitAnswer s.token o.token).requests = _
    rw [hr4]; exact hr2
  · show ((cycX W.ct i0 o s).commitAnswer s.token o.token).answered = _
    rw [ha4]
    show ((({ W.ct with effects := W.ct.effects.eraseIdx i0, requests := [], log := W.ct.log ++ [o.request] } : CounterWorld).answerRequest (o.token, o.request, (requestKeys o.request).map fun k => (k, W.ct.versionOf k))).answered).filter _ = _
    rw [ha2]; simp [hans]
  · show ((cycX W.ct i0 o s).commitAnswer s.token o.token).visible = _
    rw [hv4]; exact hv2
  · have f0 := ChatFrame.trans (ChatFrame.of_chats (w' := { W.ct with effects := W.ct.effects.eraseIdx i0, requests := [], log := W.ct.log ++ [o.request] }) rfl rfl) (cf_answerRequest _ (o.token, o.request, (requestKeys o.request).map fun k => (k, W.ct.versionOf k)))
    have f1 : ChatFrame W.ct (cycX W.ct i0 o s) := ⟨f0.pushes, f0.reads, f0.keys⟩
    have f2 := f1.trans (cf_commitAnswer (cycX W.ct i0 o s) s.token o.token)
    exact ⟨f2.pushes, f2.reads, f2.keys⟩
  · show (((cycX W.ct i0 o s).commitAnswer s.token o.token).told.filter _) = _
    rw [htold4]
    show (({ W.ct with effects := W.ct.effects.eraseIdx i0, requests := [], log := W.ct.log ++ [o.request] } : CounterWorld).answerRequest _).told.filter _ = _
    rw [htold2]
    congr 1
    funext e
    congr 1
    exact answerRequest_cf ({ W.ct with effects := W.ct.effects.eraseIdx i0, requests := [], log := W.ct.log ++ [o.request] } : CounterWorld) (o.token, o.request, (requestKeys o.request).map fun k => (k, W.ct.versionOf k)) e.1

/-! ### What a cycle's commit writes -/

namespace CounterIndex

theorem write_confirmed (i : CounterIndex) (count : Nat) (b cm rp : Bool) : (i.write count b cm rp).confirmed = b := by
  unfold write; dsimp only
  split
  · rfl
  · split <;> rfl

theorem setConfirmed_confirmed (i : CounterIndex) (b : Bool) : (i.setConfirmed b).confirmed = b :=
  write_confirmed ..

theorem setMemberWith_confirmed (answers : List Nat) (rp : Bool) (i : CounterIndex) (id : Nat) (h : id ∈ answers) :
    (setMemberWith answers answers rp i id true).confirmed = i.confirmed := by
  have hc : answers.contains id = true := by simp [h]
  unfold setMemberWith
  split
  · rfl
  · rfl
  · rename_i hb; cases hb
  · simp only [hc, ite_true, write_confirmed]
  · simp only [write_confirmed, hc, Bool.and_true]
  · rename_i hb; cases hb

theorem finish_confirmed (i : CounterIndex) (h : i.confirmed = true) : i.finish.confirmed = true := by
  unfold finish
  split
  · exact h
  · exact h

theorem resetFrom_confirmed (v top count : Nat) (ids : List Nat) : (resetFrom v top count true ids).confirmed = true := by
  unfold resetFrom
  dsimp only
  have hf : ∀ (l : List Nat) (j : CounterIndex), (∀ id ∈ l, id ∈ ids.eraseDups) →
      (l.foldl (fun j id => setMemberWith ids.eraseDups ids.eraseDups true j id true) j).confirmed = j.confirmed := by
    intro l
    induction l with
    | nil => intro j _; rfl
    | cons a l ih =>
      intro j hl
      simp only [List.foldl_cons]
      rw [ih _ (fun id hid => hl id (List.mem_cons_of_mem _ hid)),
        setMemberWith_confirmed _ _ _ _ (hl a (List.mem_cons_self))]
  exact finish_confirmed _ (by rw [hf _ _ (fun _ h => h), write_confirmed])

end CounterIndex

/-- A write of a key's store side keeps its key, its server side, its local reads and its stored read-all. -/
structure CtChat.Keeps (c d : CtChat) : Prop where
  key : d.key = c.key
  server : d.server = c.server
  top : d.top = c.top
  reads : d.pendingReads = c.pendingReads
  readAll : d.readAll = c.readAll

theorem CtChat.Keeps.refl (c : CtChat) : CtChat.Keeps c c := ⟨rfl, rfl, rfl, rfl, rfl⟩

theorem CtChat.Keeps.trans {a b c : CtChat} (h1 : CtChat.Keeps a b) (h2 : CtChat.Keeps b c) : CtChat.Keeps a c :=
  ⟨h2.key.trans h1.key, h2.server.trans h1.server, h2.top.trans h1.top, h2.reads.trans h1.reads,
    h2.readAll.trans h1.readAll⟩

theorem CtChat.Keeps.pending {c d : CtChat} (h : CtChat.Keeps c d) : d.pending = c.pending := by
  unfold CtChat.pending; rw [h.reads, h.readAll]

theorem keeps_writeAnswer (c : CtChat) (kind : WriteKind) (count top : Nat) (tc : Bool) (at' : Nat) :
    CtChat.Keeps c (c.writeAnswer kind count top tc at') := by
  unfold CtChat.writeAnswer CtChat.resetTo CtChat.withIndex
  split
  · exact CtChat.Keeps.refl _
  · split
    · exact ⟨rfl, rfl, rfl, rfl, rfl⟩
    · split
      · split <;> exact ⟨rfl, rfl, rfl, rfl, rfl⟩
      · exact ⟨rfl, rfl, rfl, rfl, rfl⟩

theorem writeAnswer_page_confirmed (c : CtChat) (count top : Nat) (tc : Bool) (at' : Nat) (hnp : c.pending = false)
    (hz : ¬(top = 0 ∧ 0 < count)) : (c.writeAnswer .page count top tc at').confirmed = true := by
  have hz' : (top == 0 && decide (0 < count)) = false := by
    cases ht : top == 0 <;> simp_all
  unfold CtChat.writeAnswer
  simp only [hz', hnp, Bool.false_eq_true, ite_false]
  split
  · rename_i i hi
    split
    · simp [CtChat.confirmed, CtChat.withIndex, hi, CounterIndex.setConfirmed_confirmed]
    · simp [CtChat.confirmed, CtChat.resetTo, CounterIndex.resetFrom_confirmed]
  · simp [CtChat.confirmed, CtChat.resetTo, CounterIndex.resetFrom_confirmed]

def CounterWorld.readAllOf (w : CounterWorld) (k : Key) : Option Nat := (w.chatOf k).bind (·.readAll)

/-- A write of key `k` (`f` keeps the key): the other keys as they were. -/
theorem chatOf_update_other (w : CounterWorld) {k k' : Key} {f : CtChat → CtChat} (hf : ∀ c, (f c).key = c.key)
    (hk : k' ≠ k) : (w.update k f).chatOf k' = w.chatOf k' := by
  rw [CounterWorld.chatOf_update w k hf k']
  have : (k' == k) = false := by simpa using hk
  simp [this]

theorem chatOf_update_self (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hf : ∀ c, (f c).key = c.key) :
    (w.update k f).chatOf k = (w.chatOf k).map f := by
  rw [CounterWorld.chatOf_update w k hf k]
  simp

/-- A page's write of key `k`: the other keys as they were; `k` kept but for its index (and excused ids), confirmed
when nothing is pending and its count is believed. -/
theorem writePage_chatOf (w : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (at' : Nat) :
    ∃ g : CtChat → CtChat, (∀ k', k' ≠ k → (w.writePage k count top tc at').chatOf k' = w.chatOf k') ∧
      (w.writePage k count top tc at').chatOf k = (w.chatOf k).map g ∧
      ∀ c, CtChat.Keeps c (g c) ∧ (c.pending = false → ¬(top = 0 ∧ 0 < count) → (g c).confirmed = true) := by
  let F : CtChat → CtChat := fun c =>
    let c' := c.writeAnswer .page count top tc at'
    match c.index with
    | some i =>
      if !(top == 0 && 0 < count) && !c.pending && i.count == count then
        { c' with excused := excuseAll c'.excused ((w.inFlight k).filter i.known) }
      else c'
    | none => c'
  have hF : ∀ c, CtChat.Keeps c (F c) ∧ (F c).confirmed = (c.writeAnswer .page count top tc at').confirmed := by
    intro c
    have hk := keeps_writeAnswer c .page count top tc at'
    simp only [F]
    split
    · split
      · exact ⟨⟨hk.key, hk.server, hk.top, hk.reads, hk.readAll⟩, rfl⟩
      · exact ⟨hk, rfl⟩
    · exact ⟨hk, rfl⟩
  let G : CtChat → CtChat := fun c => { F c with excused := excuseAll (F c).excused (w.uncovered c (F c)) }
  have hG : ∀ c, (G c).key = c.key := fun c => (hF c).1.key
  refine ⟨G, fun k' hk => ?_, ?_, fun c => ?_⟩
  · exact chatOf_update_other w hG hk
  · exact chatOf_update_self w k hG
  · obtain ⟨hk, hc⟩ := hF c
    refine ⟨⟨hk.key, hk.server, hk.top, hk.reads, hk.readAll⟩, fun hnp hz => ?_⟩
    show (F c).confirmed = true
    rw [hc]; exact writeAnswer_page_confirmed c count top tc at' hnp hz

/-- Key `k` of `V` against `W`: missing when it was, else kept (key, server side, local reads, read-all), its confirmed
bit kept when nothing is pending. -/
def KeyRel (W V : CounterWorld) (k : Key) : Prop :=
  (W.chatOf k = none → V.chatOf k = none) ∧ ∀ c, W.chatOf k = some c → ∃ c', V.chatOf k = some c' ∧ CtChat.Keeps c c' ∧
    (c.pending = false → c.confirmed = true → c'.confirmed = true)

/-- Key `k` written by a confirmation: confirmed unless pending. -/
def Written (W V : CounterWorld) (k : Key) : Prop :=
  ∀ c, W.chatOf k = some c → c.pending = false → V.confirmedOf k = true

/-- A confirmation's rows as the world answered them: each the key's server count and top. -/
def RowsFit (W : CounterWorld) (rows : List CtRow) : Prop :=
  ∀ r ∈ rows, ∀ c, W.chatOf r.key = some c → r.count = c.server.length ∧ r.top = c.top

theorem top_pos_of_count {c : CtChat} (h : c.ServerOk) : ¬(c.top = 0 ∧ 0 < c.server.length) := by
  rintro ⟨ht, hl⟩
  obtain ⟨id, hid⟩ := List.exists_mem_of_length_pos hl
  have := (h.2 id hid); omega

theorem confirm_fold (W : CounterWorld) (hsrv : ∀ k c, W.chatOf k = some c → c.ServerOk) :
    ∀ (rows : List CtRow) (acc : CounterWorld), RowsFit W rows → (∀ k, KeyRel W acc k) →
      (∀ k, KeyRel W (rows.foldl (fun acc r => acc.writePage r.key r.count r.top r.topCounted r.answeredAt) acc) k) ∧
      (∀ k, Written W acc k → Written W (rows.foldl (fun acc r => acc.writePage r.key r.count r.top r.topCounted r.answeredAt) acc) k) ∧
      ∀ r ∈ rows, Written W (rows.foldl (fun acc r => acc.writePage r.key r.count r.top r.topCounted r.answeredAt) acc) r.key := by
  intro rows
  induction rows with
  | nil => intro acc _ hrel; exact ⟨hrel, fun _ h => h, fun r hr => by cases hr⟩
  | cons r rows ih =>
    intro acc hfit hrel
    simp only [List.foldl_cons]
    obtain ⟨g, hother, hself, hg⟩ := writePage_chatOf acc r.key r.count r.top r.topCounted r.answeredAt
    have hrel' : ∀ k, KeyRel W (acc.writePage r.key r.count r.top r.topCounted r.answeredAt) k := by
      intro k
      by_cases hk : k = r.key
      · subst hk
        refine ⟨fun hn => ?_, fun c hc => ?_⟩
        · rw [hself, (hrel r.key).1 hn]; rfl
        · obtain ⟨c', hc', hkc, hcf⟩ := (hrel r.key).2 c hc
          refine ⟨g c', by rw [hself, hc']; rfl, hkc.trans (hg c').1, fun hnp _ => ?_⟩
          obtain ⟨hcount, htop⟩ := hfit r (List.mem_cons_self) c hc
          apply (hg c').2 (by rw [hkc.pending]; exact hnp)
          rw [hcount, htop]
          exact top_pos_of_count (hsrv _ _ hc)
      · rw [KeyRel, hother k hk]; exact hrel k
    have hw' : ∀ k, Written W acc k → Written W (acc.writePage r.key r.count r.top r.topCounted r.answeredAt) k := by
      intro k hw c hc hnp
      by_cases hk : k = r.key
      · subst hk
        obtain ⟨c', hc', hkc, _⟩ := (hrel r.key).2 c hc
        obtain ⟨hcount, htop⟩ := hfit r (List.mem_cons_self) c hc
        have := (hg c').2 (by rw [hkc.pending]; exact hnp)
          (by rw [hcount, htop]; exact top_pos_of_count (hsrv _ _ hc))
        unfold CounterWorld.confirmedOf; rw [hself, hc']; simpa [CtChat.confirmed] using this
      · unfold CounterWorld.confirmedOf; rw [hother k hk]; exact hw c hc hnp
    have hwr : Written W (acc.writePage r.key r.count r.top r.topCounted r.answeredAt) r.key := by
      intro c hc hnp
      obtain ⟨c', hc', hkc, _⟩ := (hrel r.key).2 c hc
      obtain ⟨hcount, htop⟩ := hfit r (List.mem_cons_self) c hc
      have := (hg c').2 (by rw [hkc.pending]; exact hnp)
        (by rw [hcount, htop]; exact top_pos_of_count (hsrv _ _ hc))
      unfold CounterWorld.confirmedOf; rw [hself, hc']; simpa [CtChat.confirmed] using this
    obtain ⟨h1, h2, h3⟩ := ih (acc.writePage r.key r.count r.top r.topCounted r.answeredAt)
      (fun r' hr' => hfit r' (List.mem_cons_of_mem _ hr')) hrel'
    refine ⟨h1, fun k hw => h2 k (hw' k hw), fun r' hr' => ?_⟩
    rcases List.mem_cons.mp hr' with rfl | hr'
    · exact h2 _ hwr
    · exact h3 r' hr'

theorem commitAnswer_single {X : CounterWorld} {t c : Token} {a : CtAnswer} (ha : X.answered = [(c, a)]) :
    X.commitAnswer t c = (match a with
      | .confirm rows => ({ X with answered := [] } : CounterWorld).commitConfirm t rows
      | .fill k lo hi page count at' v _ => ({ X with answered := [] } : CounterWorld).commitFill t k lo hi page count at' v
      | .read k v => ({ X with answered := [] } : CounterWorld).commitRead t k v) := by
  cases a <;> simp [CounterWorld.commitAnswer, ha]

theorem sentVersion_map (f : Key → Option Nat) : ∀ (keys : List Key) (k : Key), k ∈ keys →
    CounterWorld.sentVersion (keys.map fun k => (k, f k)) k = f k
  | [], _, h => by cases h
  | k0 :: keys, k, h => by
    unfold CounterWorld.sentVersion
    simp only [List.map_cons, List.find?_cons]
    by_cases hk : k0 = k
    · subst hk; simp
    · have : (k0 == k) = false := by simpa using hk
      simp only [this]
      have hm : k ∈ keys := by
        rcases List.mem_cons.mp h with h | h
        · exact absurd h.symm hk
        · exact h
      have := sentVersion_map f keys k hm
      unfold CounterWorld.sentVersion at this
      exact this

theorem keyRel_of_eq {W V : CounterWorld} (h : ∀ k, V.chatOf k = W.chatOf k) (k : Key) : KeyRel W V k :=
  ⟨fun hn => by rw [h, hn], fun c hc => ⟨c, by rw [h, hc], CtChat.Keeps.refl c, fun _ h => h⟩⟩

theorem chatOf_of_chats {w w' : CounterWorld} (h : w'.chats = w.chats) (k : Key) : w'.chatOf k = w.chatOf k := by
  unfold CounterWorld.chatOf; rw [h]

/-- What a cycle's commit did to the chats, by the operation's request. -/
def CommitFacts (W Z : CounterWorld) (r : Request) (ag : List Key) : Prop :=
  match r with
  | .confirm _ => (∀ k, Z.readAllOf k = W.readAllOf k) ∧
      (∀ k c, W.chatOf k = some c → c.pending = false → W.confirmedOf k = true → Z.confirmedOf k = true) ∧
      ∀ k ∈ ag, W.chatOf k = none ∨ ∃ c, W.chatOf k = some c ∧ c.pending = true
  | .fill k _ _ => ag = [] ∧ (∀ k', k' ≠ k → Z.chatOf k' = W.chatOf k') ∧ Z.readAllOf k = W.readAllOf k
  | .readAll k v => ag = [] ∧ (∀ k', k' ≠ k → Z.confirmedOf k' = W.confirmedOf k' ∧ Z.readAllOf k' = W.readAllOf k') ∧
      (W.confirmedOf k = true → Z.confirmedOf k = true) ∧ (W.readAllOf k = some v → Z.readAllOf k = none) ∧
      (W.readAllOf k ≠ some v → Z.readAllOf k = W.readAllOf k)

theorem committed_ag {V : CounterWorld} {t : Token} {a b : List Key} {l : List (Input Token)}
    (hv : V.inbox = l) (h : (V.committed t (.done a [])).inbox = l ++ [.committed t (.done b [])]) : b = a := by
  simp only [CounterWorld.committed, hv] at h
  have := List.append_cancel_left h
  simp at this
  exact this.symm

theorem committed_chatOf (w : CounterWorld) (t : Token) (r : CommitResult) (k : Key) :
    (w.committed t r).chatOf k = w.chatOf k := rfl

theorem confirm_commit_facts (W V : CounterWorld) (hV : ∀ k, V.chatOf k = W.chatOf k)
    (hsrv : ∀ k c, W.chatOf k = some c → c.ServerOk) (keys : List Key) (t : Token) {ag : List Key}
    (hag : (V.commitConfirm t (keys.map (W.row (keys.map fun k => (k, W.versionOf k))))).inbox =
      V.inbox ++ [.committed t (.done ag [])]) :
    CommitFacts W (V.commitConfirm t (keys.map (W.row (keys.map fun k => (k, W.versionOf k))))) (.confirm keys) ag := by
  have hver : ∀ k, V.versionOf k = W.versionOf k := fun k => by simp [CounterWorld.versionOf, hV]
  have hraced : ((keys.map (W.row (keys.map fun k => (k, W.versionOf k)))).filter
      fun r => V.versionOf r.key != r.version) = [] := by
    apply List.filter_eq_nil_iff.mpr
    intro r hr
    obtain ⟨k, hk, rfl⟩ := List.mem_map.mp hr
    simp [CounterWorld.row, hver, sentVersion_map _ keys k hk]
  have hfit : RowsFit W (keys.map (W.row (keys.map fun k => (k, W.versionOf k)))) := by
    intro r hr c hc
    obtain ⟨k, _, rfl⟩ := List.mem_map.mp hr
    have hk' : (W.row (keys.map fun k => (k, W.versionOf k)) k).key = k := rfl
    rw [hk'] at hc
    simp [CounterWorld.row, hc]
  obtain ⟨hrel, _, hwr⟩ := confirm_fold W hsrv _ V hfit (keyRel_of_eq hV)
  unfold CounterWorld.commitConfirm at hag ⊢
  simp only [hraced, List.map_nil, List.contains_nil, Bool.false_eq_true, ite_false, List.nil_append,
    Bool.not_false, Bool.true_and] at hag ⊢
  have hin : (List.foldl (fun acc r => acc.writePage r.key r.count r.top r.topCounted r.answeredAt) V
      (keys.map (W.row (keys.map fun k => (k, W.versionOf k))))).inbox = V.inbox :=
    (keeps_foldl _ (fun acc r => keeps_writePage ..) _ _).inbox
  have hag' := committed_ag hin hag
  refine ⟨fun k => ?_, fun k c hc hnp hcf => ?_, fun k hk => ?_⟩
  · show CounterWorld.readAllOf _ k = _
    unfold CounterWorld.readAllOf
    simp only [committed_chatOf]
    cases hw : W.chatOf k with
    | none => rw [(hrel k).1 hw]
    | some c =>
      obtain ⟨c', hc', hkc, _⟩ := (hrel k).2 c hw
      rw [hc']; simp [hkc.readAll]
  · obtain ⟨c', hc', _, hcc⟩ := (hrel k).2 c hc
    have hcw : c.confirmed = true := by
      unfold CounterWorld.confirmedOf at hcf; rw [hc] at hcf; exact hcf
    show CounterWorld.confirmedOf _ k = true
    unfold CounterWorld.confirmedOf
    simp only [committed_chatOf]
    rw [hc']; exact hcc hnp hcw
  · rw [hag'] at hk
    obtain ⟨r, hr, rfl⟩ := List.mem_map.mp hk
    have hnc := (List.mem_filter.mp hr).2
    cases hw : W.chatOf r.key with
    | none => exact Or.inl rfl
    | some c =>
      right
      refine ⟨c, rfl, ?_⟩
      cases hp : c.pending with
      | true => rfl
      | false =>
        have := hwr r (List.mem_filter.mp hr).1 c hw hp
        unfold CounterWorld.confirmedOf at this
        rw [this] at hnc; cases hnc

theorem changeChat_chatOf_other (w : CounterWorld) {k k' : Key} {f : CtChat → CtChat} (hf : ∀ c, (f c).key = c.key)
    (hk : k' ≠ k) : (w.changeChat k f).chatOf k' = w.chatOf k' :=
  chatOf_update_other w (f := fun c => { f c with excused := excuseAll (f c).excused (w.uncovered c (f c)) })
    (fun c => hf c) hk

theorem changeChat_chatOf_self (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hf : ∀ c, (f c).key = c.key) :
    (w.changeChat k f).chatOf k = (w.chatOf k).map fun c =>
      { f c with excused := excuseAll (f c).excused (w.uncovered c (f c)) } :=
  chatOf_update_self w k (f := fun c => { f c with excused := excuseAll (f c).excused (w.uncovered c (f c)) })
    (fun c => hf c)

theorem fill_commit_facts (W V : CounterWorld) (hV : ∀ k, V.chatOf k = W.chatOf k) (t : Token) (k : Key)
    (lo hi : Nat) (page : List Nat) (count at' : Nat) {ag : List Key}
    (hag : (V.commitFill t k lo hi page count at' (W.versionOf k)).inbox = V.inbox ++ [.committed t (.done ag [])]) :
    CommitFacts W (V.commitFill t k lo hi page count at' (W.versionOf k)) (.fill k lo hi) ag := by
  have hver : V.versionOf k = W.versionOf k := by simp [CounterWorld.versionOf, hV]
  unfold CounterWorld.commitFill at hag ⊢
  simp only [hver, bne_self_eq_false, Bool.false_eq_true, ite_false] at hag ⊢
  split
  · rename_i hra
    rw [if_pos hra] at hag
    refine ⟨committed_ag rfl hag, fun k' _ => ?_, ?_⟩
    · rw [committed_chatOf, hV]
    · unfold CounterWorld.readAllOf; rw [committed_chatOf, hV]
  · rename_i hra
    rw [if_neg hra] at hag
    refine ⟨committed_ag (keeps_changeChat _ _ _).inbox hag, fun k' hk' => ?_, ?_⟩
    · rw [committed_chatOf, changeChat_chatOf_other _ ?_ hk', hV]
      intro c; rfl
    · unfold CounterWorld.readAllOf
      rw [committed_chatOf, changeChat_chatOf_self _ _ ?_, hV]
      · cases W.chatOf k <;> rfl
      · intro c; rfl

theorem read_commit_facts (W V : CounterWorld) (t : Token) (k : Key) (v : Nat) (g : CtChat → CtChat)
    (hg : ∀ c, (g c).key = c.key ∧ (g c).index = c.index ∧ (g c).readAll = c.readAll)
    (hVo : ∀ k', k' ≠ k → V.chatOf k' = W.chatOf k') (hVs : V.chatOf k = (W.chatOf k).map g) {ag : List Key}
    (hag : (V.commitRead t k v).inbox = V.inbox ++ [.committed t (.done ag [])]) :
    CommitFacts W (V.commitRead t k v) (.readAll k v) ag := by
  have hra : (V.chatOf k).bind (·.readAll) = W.readAllOf k := by
    rw [hVs]; unfold CounterWorld.readAllOf; cases W.chatOf k <;> simp [(hg _).2.2]
  have hcf : V.confirmedOf k = W.confirmedOf k := by
    unfold CounterWorld.confirmedOf; rw [hVs]
    cases W.chatOf k <;> simp [CtChat.confirmed, (hg _).2.1]
  unfold CounterWorld.commitRead at hag ⊢
  split
  · rename_i hn
    rw [if_pos hn] at hag
    have hnr : ∃ v', W.readAllOf k = some v' ∧ v' ≠ v := by
      unfold CounterWorld.newerReadAll at hn
      rw [hra] at hn
      split at hn
      · rename_i v' hv'; exact ⟨v', hv', by simpa using hn⟩
      · cases hn
    obtain ⟨v', hv', hne⟩ := hnr
    refine ⟨committed_ag rfl hag, fun k' hk' => ?_, fun h => ?_, fun h => ?_, fun _ => ?_⟩
    · constructor
      · unfold CounterWorld.confirmedOf; rw [committed_chatOf, hVo k' hk']
      · unfold CounterWorld.readAllOf; rw [committed_chatOf, hVo k' hk']
    · rw [← hcf] at h; exact h
    · rw [hv'] at h; cases h; exact absurd rfl hne
    · rw [← hra]; rfl
  · rename_i hn
    rw [if_neg hn] at hag
    have hnr : W.readAllOf k = none ∨ W.readAllOf k = some v := by
      unfold CounterWorld.newerReadAll at hn
      rw [hra] at hn
      split at hn
      · rename_i v' hv'
        right; rw [hv']
        have : (v' != v) = false := by simpa using hn
        simpa using this
      · left; assumption
    have hsf := changeChat_chatOf_self V k (f := fun c => { (if c.version == some v then c.withIndex (·.setConfirmed true) else c).withIndex CounterIndex.touch with readAll := none }) (fun c => by dsimp only; split <;> rfl)
    have hZk : ((V.changeChat k fun c => { (if c.version == some v then c.withIndex (·.setConfirmed true) else c).withIndex CounterIndex.touch with readAll := none }).committed t (.done [] [])).readAllOf k = none := by
      unfold CounterWorld.readAllOf; rw [committed_chatOf, hsf]
      cases V.chatOf k <;> rfl
    refine ⟨committed_ag (keeps_changeChat _ _ _).inbox hag, fun k' hk' => ?_, fun h => ?_, fun _ => hZk, fun h => ?_⟩
    · constructor
      · unfold CounterWorld.confirmedOf
        rw [committed_chatOf, changeChat_chatOf_other _ (fun c => by dsimp only; split <;> rfl) hk', hVo k' hk']
      · unfold CounterWorld.readAllOf
        rw [committed_chatOf, changeChat_chatOf_other _ (fun c => by dsimp only; split <;> rfl) hk', hVo k' hk']
    · rw [← hcf] at h
      unfold CounterWorld.confirmedOf at h ⊢
      rw [committed_chatOf, hsf]
      cases hvc : V.chatOf k with
      | none => rw [hvc] at h; cases h
      | some c =>
        rw [hvc] at h
        simp only [Option.map_some, Option.getD_some] at h ⊢
        simp only [CtChat.confirmed, CtChat.withIndex] at h ⊢
        split
        · cases hi : c.index <;> simp_all [CounterIndex.setConfirmed_confirmed, CounterIndex.touch]
        · cases hi : c.index <;> simp_all [CounterIndex.touch]
    · rw [hZk]
      rcases hnr with hnr | hnr
      · rw [hnr]
      · exact absurd hnr h

theorem cycle_commit_facts {W : UWorld} (h : UReachable W) {s : State} (hc : W.ct.core = some s) (hs : W.ct.Settled)
    {o : Op} {i0 : Nat} {ag : List Key}
    (hag : ((cycX W.ct i0 o s).commitAnswer s.token o.token).inbox = W.ct.inbox ++ [.committed s.token (.done ag [])]) :
    CommitFacts W.ct ((cycX W.ct i0 o s).commitAnswer s.token o.token) o.request ag := by
  obtain ⟨hans, _, _⟩ := settled_facts h hc hs
  have hb := ctBase_always h
  have hsrv : ∀ k c, W.ct.chatOf k = some c → c.ServerOk := fun k c hc' =>
    hb.server c (CounterWorld.chatOf_mem hc').1
  obtain ⟨t, r, fl, st⟩ := o
  cases r with
  | confirm keys =>
    have hA : (cycX W.ct i0 ⟨t, .confirm keys, fl, st⟩ s).answered =
        [(t, .confirm (keys.map (W.ct.row (keys.map fun k => (k, W.ct.versionOf k)))))] := by
      simp [cycX, CounterWorld.answerRequest, hans, requestKeys]
      intro a _; rfl
    rw [commitAnswer_single hA] at hag ⊢
    dsimp only at hag ⊢
    exact confirm_commit_facts W.ct ({ cycX W.ct i0 ⟨t, .confirm keys, fl, st⟩ s with answered := [] } : CounterWorld)
      (fun k => rfl) hsrv keys s.token hag
  | fill k lo hi =>
    obtain ⟨lo', hi', page, cnt, at', srv, hA⟩ : ∃ lo' hi' page cnt at' srv,
        (cycX W.ct i0 ⟨t, .fill k lo hi, fl, st⟩ s).answered = [(t, .fill k lo' hi' page cnt at' (W.ct.versionOf k) srv)] := by
      refine ⟨(W.ct.fillRange k lo hi (W.ct.versionOf k)).1, (W.ct.fillRange k lo hi (W.ct.versionOf k)).2,
        ((W.ct.chatOf k).getD { key := k }).server.filter
          (CounterIndex.inRange (W.ct.fillRange k lo hi (W.ct.versionOf k)).1 (W.ct.fillRange k lo hi (W.ct.versionOf k)).2),
        ((W.ct.chatOf k).getD { key := k }).server.length, W.ct.seq, ((W.ct.chatOf k).getD { key := k }).server, ?_⟩
      simp [cycX, CounterWorld.answerRequest, hans, requestKeys, CounterWorld.sentVersion]
      exact ⟨rfl, rfl, rfl, rfl, rfl⟩
    rw [commitAnswer_single hA] at hag ⊢
    dsimp only at hag ⊢
    exact fill_commit_facts W.ct ({ cycX W.ct i0 ⟨t, .fill k lo hi, fl, st⟩ s with answered := [] } : CounterWorld)
      (fun k => rfl) s.token k lo' hi' page cnt at' hag
  | readAll k v =>
    have hA : (cycX W.ct i0 ⟨t, .readAll k v, fl, st⟩ s).answered = [(t, .read k v)] := by
      simp [cycX, CounterWorld.answerRequest, hans, CounterWorld.update]
    rw [commitAnswer_single hA] at hag ⊢
    dsimp only at hag ⊢
    refine read_commit_facts W.ct _ s.token k v (fun c => { (c.touch c.server W.ct.seq) with server := [], cleared := true, excused := excuseAll c.excused (((c.index.map (·.members)).getD []) ++ W.ct.memberPushes k) }) (fun c => ⟨rfl, rfl, rfl⟩) (fun k' hk' => ?_) ?_ hag
    · exact chatOf_update_other ({ W.ct with effects := W.ct.effects.eraseIdx i0, requests := [], log := W.ct.log ++ [.readAll k v] } : CounterWorld) (f := fun c => { (c.touch c.server W.ct.seq) with server := [], cleared := true, excused := excuseAll c.excused (((c.index.map (·.members)).getD []) ++ W.ct.memberPushes k) }) (fun _ => rfl) hk'
    · exact chatOf_update_self ({ W.ct with effects := W.ct.effects.eraseIdx i0, requests := [], log := W.ct.log ++ [.readAll k v] } : CounterWorld) k (f := fun c => { (c.touch c.server W.ct.seq) with server := [], cleared := true, excused := excuseAll c.excused (((c.index.map (·.members)).getD []) ++ W.ct.memberPushes k) }) (fun _ => rfl)

/-! ### Every shown key has a chat -/

theorem keys_update (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hk : ∀ c, (f c).key = c.key) :
    (w.update k f).chats.map (·.key) = w.chats.map (·.key) := by
  unfold CounterWorld.update; simp only [List.map_map]
  congr 1; funext c; simp only [Function.comp]; split <;> simp [hk]

theorem keys_changeChat (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hk : ∀ c, (f c).key = c.key) :
    (w.changeChat k f).chats.map (·.key) = w.chats.map (·.key) :=
  keys_update w k (f := fun c => { f c with excused := excuseAll (f c).excused (w.uncovered c (f c)) }) (fun c => hk c)

theorem keys_event (w : CounterWorld) (k : Key) (id : Nat) (kind : PushKind) (d : Bool) (sv : List Nat → List Nat) :
    (w.event k id kind d sv).chats.map (·.key) = w.chats.map (·.key) := by
  unfold CounterWorld.event
  dsimp only
  split
  · exact keys_update w k (fun _ => rfl)
  · exact keys_update w k (fun _ => rfl)

theorem keys_resetKey (w : CounterWorld) (k : Key) : (w.resetKey k).chats.map (·.key) = w.chats.map (·.key) :=
  keys_changeChat w k (fun c => writeAnswer_key ..)

theorem keys_unconfirmKey (w : CounterWorld) (k : Key) : (w.unconfirmKey k).chats.map (·.key) = w.chats.map (·.key) :=
  keys_changeChat w k (fun _ => rfl)

theorem keys_resetListed (w : CounterWorld) (peers : List PeerId) :
    (w.resetListed peers).chats.map (·.key) = w.chats.map (·.key) := by
  unfold CounterWorld.resetListed
  suffices key : ∀ (l : List CtChat) (acc : CounterWorld),
      (l.foldl (fun acc c => if c.key.thread.isNone && (c.chat.map peers.contains).getD false then acc.resetKey c.key
        else acc.unconfirmKey c.key) acc).chats.map (·.key) = acc.chats.map (·.key) from key _ _
  intro l
  induction l with
  | nil => intro acc; rfl
  | cons c l ih =>
    intro acc
    simp only [List.foldl_cons]
    rw [ih]
    split
    · exact keys_resetKey ..
    · exact keys_unconfirmKey ..

theorem keys_launched (w : CounterWorld) : w.launched.chats = w.chats := CounterWorld.launched_chats w

theorem keys_next {w w' : CounterWorld} {c : CtChoice} (hn : w.next c = some w') :
    w'.chats.map (·.key) = w.chats.map (·.key) := by
  cases c with
  | perform i =>
    simp only [CounterWorld.next] at hn
    obtain ⟨e, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact (cf_performEffect _ e).keys
  | answer i =>
    simp only [CounterWorld.next] at hn
    obtain ⟨q, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact (cf_answerRequest _ q).keys
  | fail i =>
    simp only [CounterWorld.next] at hn
    obtain ⟨q, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    rfl
  | deliver i =>
    simp only [CounterWorld.next] at hn
    split at hn
    · obtain ⟨x, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      exact (cf_feed _ x).keys
    · cases hn
  | fire i =>
    simp only [CounterWorld.next] at hn
    obtain ⟨t, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    rfl
  | push i =>
    simp only [CounterWorld.next] at hn
    obtain ⟨p, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact keys_changeChat _ _ (fun c => (CtChat.frame_applyPush p).key c)
  | ack k id =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact keys_update _ _ (fun _ => rfl)
      · cases hn
    · cases hn
  | wantReadAll k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn
        · cases hn; exact (cf_feed ..).keys
      · cases hn
    · cases hn
  | stats k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn; exact (cf_feed _ _).keys
        · cases hn
      · cases hn
    · cases hn
  | member k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact keys_event ..
      · cases hn
    · cases hn
  | seen k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact keys_event ..
      · cases hn
    · cases hn
  | delete k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact keys_event ..
      · cases hn
    · cases hn
  | readLocal k id =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn; exact keys_changeChat _ _ (fun _ => rfl)
        · cases hn
      · cases hn
    · cases hn
  | readAllLocal k =>
    simp only [CounterWorld.next] at hn
    obtain ⟨_, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact keys_update _ _ (fun _ => rfl)
  | «show» keys =>
    simp only [CounterWorld.next] at hn
    split at hn
    · cases hn; exact (cf_feed _ _).keys
    · cases hn
  | jump k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact (cf_feed _ _).keys
      · cases hn
    · cases hn
  | page k =>
    simp only [CounterWorld.next] at hn
    obtain ⟨_, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact (cf_writePage ..).keys
  | reset k =>
    simp only [CounterWorld.next] at hn
    obtain ⟨_, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact keys_resetKey ..
  | lose i =>
    simp only [CounterWorld.next] at hn
    obtain ⟨p, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact keys_update _ _ (fun _ => rfl)

theorem feed_visible (w : CounterWorld) (x : Input Token) : (w.feed x).visible = w.visible := by
  unfold CounterWorld.feed; split <;> rfl

theorem performEffect_visible (w : CounterWorld) (e : Effect Token) : (w.performEffect e).visible = w.visible := by
  cases e with
  | commit t p =>
    simp only [CounterWorld.performEffect]
    split
    · exact (commitAnswer_parts ..).2.2.2.2.2.2.1
    · exact (commitAnswer_parts ..).2.2.2.2.2.2.1
    · exact (commitAnswer_parts ..).2.2.2.2.2.2.1
    · rfl
  | _ => rfl

/-- Every move but `show` keeps the screen. -/
theorem vis_next {w w' : CounterWorld} {c : CtChoice} (hn : w.next c = some w') (hc : ∀ keys, c ≠ .show keys) :
    w'.visible = w.visible := by
  cases c with
  | perform i =>
    simp only [CounterWorld.next] at hn
    obtain ⟨e, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact performEffect_visible _ e
  | answer i =>
    simp only [CounterWorld.next] at hn
    obtain ⟨q, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact (answerRequest_parts _ q).choose_spec.2.2.2.2.2.2.2.1
  | fail i =>
    simp only [CounterWorld.next] at hn
    obtain ⟨q, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    rfl
  | deliver i =>
    simp only [CounterWorld.next] at hn
    split at hn
    · obtain ⟨x, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      exact feed_visible _ x
    · cases hn
  | fire i =>
    simp only [CounterWorld.next] at hn
    obtain ⟨t, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    rfl
  | push i =>
    simp only [CounterWorld.next] at hn
    obtain ⟨p, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact (keeps_changeChat _ _ _).visible
  | ack k id =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; rfl
      · cases hn
    · cases hn
  | wantReadAll k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn
        · cases hn; exact feed_visible ..
      · cases hn
    · cases hn
  | stats k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn; exact feed_visible _ _
        · cases hn
      · cases hn
    · cases hn
  | member k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; unfold CounterWorld.event; split <;> rfl
      · cases hn
    · cases hn
  | seen k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; unfold CounterWorld.event; split <;> rfl
      · cases hn
    · cases hn
  | delete k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; unfold CounterWorld.event; split <;> rfl
      · cases hn
    · cases hn
  | readLocal k id =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn; exact (keeps_changeChat _ _ _).visible
        · cases hn
      · cases hn
    · cases hn
  | readAllLocal k =>
    simp only [CounterWorld.next] at hn
    obtain ⟨_, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    rfl
  | «show» keys => exact absurd rfl (hc keys)
  | jump k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact feed_visible _ _
      · cases hn
    · cases hn
  | page k =>
    simp only [CounterWorld.next] at hn
    obtain ⟨_, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact (keeps_writePage ..).visible
  | reset k =>
    simp only [CounterWorld.next] at hn
    obtain ⟨_, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact (keeps_changeChat _ _ _).visible
  | lose i =>
    simp only [CounterWorld.next] at hn
    obtain ⟨p, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    rfl

theorem chatOf_isSome_iff (w : CounterWorld) (k : Key) : (w.chatOf k).isSome = true ↔ k ∈ w.chats.map (·.key) := by
  unfold CounterWorld.chatOf
  rw [List.find?_isSome]
  constructor
  · rintro ⟨c, hc, he⟩; exact List.mem_map.mpr ⟨c, hc, by simpa using he⟩
  · intro hk; obtain ⟨c, hc, he⟩ := List.mem_map.mp hk; exact ⟨c, hc, by simp [he]⟩

theorem launched_visible (w : CounterWorld) : w.launched.visible = w.visible := by
  unfold CounterWorld.launched; dsimp only; split
  · rfl
  · exact feed_visible ..

theorem resetListed_visible (w : CounterWorld) (peers : List PeerId) : (w.resetListed peers).visible = w.visible := by
  unfold CounterWorld.resetListed
  suffices key : ∀ (l : List CtChat) (acc : CounterWorld),
      (l.foldl (fun acc c => if c.key.thread.isNone && (c.chat.map peers.contains).getD false then acc.resetKey c.key
        else acc.unconfirmKey c.key) acc).visible = acc.visible from key _ _
  intro l
  induction l with
  | nil => intro acc; rfl
  | cons c l ih =>
    intro acc
    simp only [List.foldl_cons]
    rw [ih]
    split
    · exact (keeps_changeChat _ _ _).visible
    · exact (keeps_unconfirmKey _ _).1.visible

theorem afterMain_vis (w : CounterWorld) (m : World) (c : Choice) (ih : ∀ k ∈ w.visible, k ∈ w.chats.map (·.key)) :
    ∀ k ∈ (w.afterMain m c).visible, k ∈ (w.afterMain m c).chats.map (·.key) := by
  have hl : ∀ x : CounterWorld, (∀ k ∈ x.visible, k ∈ x.chats.map (·.key)) →
      ∀ k ∈ x.launched.visible, k ∈ x.launched.chats.map (·.key) := by
    intro x hx k hk; rw [keys_launched]; rw [launched_visible] at hk; exact hx k hk
  have hr : ∀ (x : CounterWorld) (peers : List PeerId), (∀ k ∈ x.visible, k ∈ x.chats.map (·.key)) →
      ∀ k ∈ (x.resetListed peers).visible, k ∈ (x.resetListed peers).chats.map (·.key) := by
    intro x peers hx k hk; rw [keys_resetListed]; rw [resetListed_visible] at hk; exact hx k hk
  cases c with
  | kill => intro k hk; cases hk
  | launch =>
    simp only [CounterWorld.afterMain]
    split
    · exact hl w ih
    · exact ih
  | commitAccountReset i =>
    simp only [CounterWorld.afterMain]
    split
    · split
      · exact hr w _ ih
      · exact ih
    · exact ih
  | commitFirstLaunch i =>
    simp only [CounterWorld.afterMain]
    split
    · split
      · exact hl _ (hr w _ ih)
      · exact ih
    · exact ih
  | _ => exact ih

/-- Every shown key has a chat: `show` checks it, and no move changes the keys. -/
theorem ct_vis_always {w : UWorld} (h : UReachable w) : ∀ k ∈ w.ct.visible, k ∈ w.ct.chats.map (·.key) := by
  induction h with
  | initial => intro k hk; cases hk
  | fresh => intro k hk; cases hk
  | step _ hs ih =>
    obtain ⟨c, hn⟩ := hs
    cases c with
    | main c =>
      simp only [UWorld.next] at hn
      obtain ⟨m, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      exact afterMain_vis _ _ c ih
    | ct c =>
      simp only [UWorld.next, CounterWorld.move] at hn
      obtain ⟨ct', hm, rfl⟩ := Option.map_eq_some_iff.mp hn
      obtain ⟨w1, hn1, rfl⟩ := Option.map_eq_some_iff.mp hm
      show ∀ k ∈ w1.visible, k ∈ w1.chats.map (·.key)
      intro k hk
      rw [keys_next hn1]
      cases c with
      | «show» keys =>
        simp only [CounterWorld.next] at hn1
        split at hn1
        · rename_i hall
          cases hn1
          have hk' : k ∈ keys := by
            have := hk; simp only [CounterWorld.feed] at this; split at this <;> exact this
          have := List.all_eq_true.mp hall k hk'
          exact (chatOf_isSome_iff _ k).mp this
        · cases hn1
      | _ =>
        rw [vis_next hn1 (by intro keys h; cases h)] at hk
        exact ih k hk

/-! ### The machine's part of the potential -/

def reqIsFill : Request → Bool
  | .fill .. => true
  | _ => false

def reqIsReadAll : Request → Bool
  | .readAll .. => true
  | _ => false

def isST : Effect Token → Bool
  | .startTimer .. => true
  | _ => false

/-- Fill wants and fills running. -/
def _root_.SyncCore.Counters.State.fills (s : State) : Nat := s.wanted.countP Want.isFill + s.running.countP (fun o => reqIsFill o.request)

/-- Read-all wants and read-alls running. -/
def _root_.SyncCore.Counters.State.reads (s : State) : Nat :=
  s.wanted.countP Want.isReadAll + s.running.countP (fun o => reqIsReadAll o.request)

def _root_.SyncCore.Counters.State.tq (s : State) : Nat := s.quietTimer.isSome.toNat + s.capTimer.isSome.toNat

/-- The machine's weight: what it still has to do. -/
def _root_.SyncCore.Counters.State.mCost (s : State) : Nat :=
  10 * s.fills + 5 * s.reads + s.tq + s.arriving.length + 4 * s.unsettled.length + s.reAskTimers.length +
    s.wanted.length + s.running.length

/-- A step's weight: its state's and three per timer it starts. -/
def _root_.SyncCore.Counters.Stepped.cost (st : Stepped Token) : Nat := st.state.mCost + 3 * st.effects.toList.countP isST

theorem none_cost (s : State) : (Stepped.none s : Stepped Token).cost = s.mCost := by
  simp [Stepped.cost, Stepped.none]

theorem andThen_cost (st : Stepped Token) (f : State → Stepped Token) :
    (st.andThen f).cost = (f st.state).cost + 3 * st.effects.toList.countP isST := by
  simp only [Stepped.cost, Stepped.andThen, Array.toList_append, List.countP_append]
  omega

theorem countP_filter_le {α : Type} (l : List α) (p q : α → Bool) : (l.filter q).countP p ≤ l.countP p :=
  List.Sublist.countP_le List.filter_sublist

/-- A start takes at least one want out (the one it found) into one new operation, of its kind. -/
theorem started_cost (s : State) (r : Request) {w0 : Want} (hw0 : w0 ∈ s.wanted) (hr : w0 ∈ r.wants)
    (hf : reqIsFill r = true → w0.isFill = true) (hra : reqIsReadAll r = true → w0.isReadAll = true) :
    (s.started r).mCost ≤ s.mCost := by
  obtain ⟨as, bs, hsplit⟩ := List.append_of_mem hw0
  have hrem : (s.wanted.filter fun w => !r.wants.contains w).length + 1 ≤ s.wanted.length := by
    rw [hsplit]
    simp only [List.filter_append, List.filter_cons, List.length_append, List.length_cons]
    have h0 : r.wants.contains w0 = true := by simp [hr]
    simp only [h0, Bool.not_true, Bool.false_eq_true, ite_false]
    have := List.length_filter_le (fun w => !r.wants.contains w) as
    have := List.length_filter_le (fun w => !r.wants.contains w) bs
    omega
  have hcount : ∀ p : Want → Bool, p w0 = true →
      (s.wanted.filter fun w => !r.wants.contains w).countP p + 1 ≤ s.wanted.countP p := by
    intro p hp
    rw [hsplit]
    simp only [List.filter_append, List.filter_cons, List.countP_append, List.countP_cons]
    have h0 : r.wants.contains w0 = true := by simp [hr]
    simp only [h0, Bool.not_true, Bool.false_eq_true, ite_false, hp, ite_true]
    have := countP_filter_le as p (fun w => !r.wants.contains w)
    have := countP_filter_le bs p (fun w => !r.wants.contains w)
    omega
  have hle : ∀ p : Want → Bool, (s.wanted.filter fun w => !r.wants.contains w).countP p ≤ s.wanted.countP p :=
    fun p => countP_filter_le _ _ _
  unfold State.mCost State.fills State.reads State.tq State.started
  simp only [List.countP_append, List.countP_singleton, List.length_append, List.length_singleton]
  have e1 := hle Want.isFill
  have e2 := hle Want.isReadAll
  cases hrf : reqIsFill r
  · cases hrr : reqIsReadAll r
    · simp only [Bool.false_eq_true, ite_false]; omega
    · have := hcount Want.isReadAll (hra hrr)
      simp only [Bool.false_eq_true, ite_false, ite_true]; omega
  · have := hcount Want.isFill (hf hrf)
    cases hrr : reqIsReadAll r
    · simp only [Bool.false_eq_true, ite_false, ite_true]; omega
    · cases r <;> simp [reqIsFill, reqIsReadAll] at hrf hrr

theorem head_filter_filterMap {f : Want → Option Key} {p : Key → Bool} {as bs : List Want} {k : Key}
    (hk : f (.confirm k) = some k) (hpk : p k = true) (has : ∀ a ∈ as, ∀ c, f a = some c → p c = false) :
    ((as ++ .confirm k :: bs).filterMap f).filter p = k :: ((bs.filterMap f).filter p) := by
  rw [List.filterMap_append, List.filter_append]
  have hnil : (as.filterMap f).filter p = [] := by
    apply List.filter_eq_nil_iff.mpr
    intro c hc hpc
    obtain ⟨a, ha, hac⟩ := List.mem_filterMap.mp hc
    rw [has a ha c hac] at hpc; cases hpc
  rw [hnil, List.filterMap_cons, hk]
  simp [hpk]

theorem mem_takePeers_cons {n : Nat} (hn : 0 < n) (k : Key) (rest : List Key) : k ∈ takePeers n (k :: rest) := by
  unfold takePeers
  dsimp only
  apply List.mem_filter.mpr
  refine ⟨List.mem_cons_self, ?_⟩
  obtain ⟨m, rfl⟩ : ∃ m, n = m + 1 := ⟨n - 1, by omega⟩
  simp [List.eraseDups_cons]

theorem mem_batch (s : State) {k : Key} {p : Want → Bool} (hp : p = Want.isTopicConfirm ∨ p = Want.isChatConfirm)
    (hf : s.wanted.find? (fun w => p w && s.ready w) = some (.confirm k)) : k ∈ s.batch k := by
  obtain ⟨hpk, as, bs, hsplit, has⟩ := List.find?_eq_some_iff_append.mp hf
  simp only [Bool.and_eq_true] at hpk
  have hready : s.ready (.confirm k) = true := hpk.2
  unfold State.batch
  dsimp only
  rcases hp with rfl | rfl
  · simp only [Want.isTopicConfirm] at hpk
    obtain ⟨th, hth⟩ := Option.isSome_iff_exists.mp hpk.1
    rw [hth]
    dsimp only
    apply List.mem_filter.mpr
    refine ⟨List.mem_filterMap.mpr ⟨.confirm k, by rw [hsplit]; simp, by simp [hready]⟩, by simp [hth]⟩
  · simp only [Want.isChatConfirm] at hpk
    have hth : k.thread = none := Option.isNone_iff_eq_none.mp hpk.1
    rw [hth]
    dsimp only
    rw [hsplit, head_filter_filterMap (k := k)]
    · exact mem_takePeers_cons (by decide) _ _
    · simp [hready]
    · simp [hth]
    · intro a ha c hfa
      have hna := has a ha
      cases a with
      | confirm c' =>
        simp only at hfa
        split at hfa
        · rename_i hra
          cases hfa
          cases hcn : c.thread.isNone
          · rfl
          · simp [Want.isChatConfirm, hra, hcn] at hna
        · cases hfa
      | _ => simp at hfa

theorem confirmRequest_spec (s : State) {p : Want → Bool} (hp : p = Want.isTopicConfirm ∨ p = Want.isChatConfirm)
    {r : Request} (h : s.confirmRequest p = some r) :
    ∃ w0 ∈ s.wanted, w0 ∈ r.wants ∧ reqIsFill r = false ∧ reqIsReadAll r = false := by
  unfold State.confirmRequest at h
  split at h
  · rename_i k hf
    cases h
    refine ⟨.confirm k, List.mem_of_find?_eq_some hf, ?_, rfl, rfl⟩
    simp only [Request.wants, List.mem_map]
    exact ⟨k, mem_batch s hp hf, rfl⟩
  · cases h

theorem nextRequest_spec (s : State) {r : Request} (h : s.nextRequest = some r) :
    ∃ w0 ∈ s.wanted, w0 ∈ r.wants ∧ (reqIsFill r = true → w0.isFill = true) ∧
      (reqIsReadAll r = true → w0.isReadAll = true) := by
  unfold State.nextRequest at h
  split at h
  · rename_i k lo hi hf
    cases h
    exact ⟨.fill k lo hi, List.mem_of_find?_eq_some hf, by simp [Request.wants], by intro; rfl,
      by intro h; simp [reqIsReadAll] at h⟩
  · split at h
    · rename_i k v hf
      cases h
      exact ⟨.readAll k v, List.mem_of_find?_eq_some hf, by simp [Request.wants], by intro h; simp [reqIsFill] at h,
        by intro; rfl⟩
    · split at h
      · rename_i r' hr'
        cases h
        obtain ⟨w0, hw0, hw, h1, h2⟩ := confirmRequest_spec s (Or.inl rfl) hr'
        exact ⟨w0, hw0, hw, (by intro h; rw [h1] at h; cases h), (by intro h; rw [h2] at h; cases h)⟩
      · obtain ⟨w0, hw0, hw, h1, h2⟩ := confirmRequest_spec s (Or.inr rfl) h
        exact ⟨w0, hw0, hw, (by intro h; rw [h1] at h; cases h), (by intro h; rw [h2] at h; cases h)⟩

theorem startOne_cost {s : State} {st : Stepped Token} (h : s.startOne = some st) : st.cost ≤ s.mCost := by
  unfold State.startOne at h
  split at h
  · split at h
    · rename_i r hr
      cases h
      obtain ⟨w0, hw0, hw, h1, h2⟩ := nextRequest_spec s hr
      have := started_cost s r hw0 hw h1 h2
      simp [Stepped.cost, isST]
      exact this
    · cases h
  · cases h

theorem startAll_cost : ∀ (fuel : Nat) (s : State), (s.startAll (H := Token) fuel).cost ≤ s.mCost
  | 0, s => by simp [State.startAll, none_cost]
  | fuel + 1, s => by
    simp only [State.startAll]
    split
    · rename_i st hst
      rw [andThen_cost]
      have h1 := startOne_cost hst
      have h2 := startAll_cost fuel st.state
      have h3 : st.effects.toList.countP isST = 0 := by
        unfold State.startOne at hst
        split at hst
        · split at hst
          · cases hst; rfl
          · cases hst
        · cases hst
      unfold Stepped.cost at h1
      omega
    · rw [none_cost]; exact Nat.le_refl _

theorem start_cost (s : State) : (s.start (H := Token)).cost ≤ s.mCost := startAll_cost _ _

theorem reAskLater_cost (s : State) (k : Key) :
    (s.reAskLater (H := Token) k).cost ≤ s.mCost + (if s.visible.contains k then 4 else 0) := by
  unfold State.reAskLater
  split
  · rename_i h
    have hv : s.visible.contains k = true := by simp_all
    simp only [hv, ite_true, none_cost]
    simp [State.mCost, State.fills, State.reads, State.tq]; omega
  · split
    · rw [none_cost]; omega
    · rename_i h1 h2
      have hv : s.visible.contains k = true := by
        cases hv : s.visible.contains k
        · exfalso; apply h2
          have hk : k ∉ s.visible := by simpa using hv
          simp [hk]
        · rfl
      simp only [hv, ite_true]
      simp [Stepped.cost, State.mCost, State.fills, State.reads, State.tq, isST]; omega

theorem settleLater_cost (s : State) (k : Key) : (s.settleLater (H := Token) k).cost ≤ s.mCost + 3 := by
  unfold State.settleLater
  split
  · simp [Stepped.cost, State.mCost, State.fills, State.reads, State.tq, isST]
  · rw [none_cost]; omega

theorem onStats_cost (s : State) (k : Key) (b : Bool) : (s.onStats (H := Token) k b).cost ≤ s.mCost + 4 := by
  unfold State.onStats
  split
  · have h1 := settleLater_cost ({ s with unsettled := s.unsettled.erase k } : State) k
    have h2 : ({ s with unsettled := s.unsettled.erase k } : State).mCost ≤ s.mCost := by
      simp only [State.mCost, State.fills, State.reads, State.tq]
      have := List.length_erase_le (l := s.unsettled) (a := k)
      omega
    omega
  · have := reAskLater_cost s k
    split at this <;> omega

theorem wantConfirm_cost (s : State) (k : Key) : (s.wantConfirm k).mCost ≤ s.mCost + 1 := by
  unfold State.wantConfirm
  split
  · omega
  · simp [State.mCost, State.fills, State.reads, State.tq, Want.isFill, Want.isReadAll]; omega

theorem foldl_wantConfirm_cost : ∀ (l : List Key) (s : State), (l.foldl State.wantConfirm s).mCost ≤ s.mCost + l.length
  | [], s => by simp
  | k :: l, s => by
    simp only [List.foldl_cons, List.length_cons]
    have := foldl_wantConfirm_cost l (s.wantConfirm k)
    have := wantConfirm_cost s k
    omega

theorem foldl_wantConfirm_visible : ∀ (l : List Key) (s : State), (l.foldl State.wantConfirm s).visible = s.visible
  | [], s => rfl
  | k :: l, s => by
    simp only [List.foldl_cons]
    rw [foldl_wantConfirm_visible l]
    unfold State.wantConfirm; split <;> rfl

/-- A timer firing costs the machine nothing more: the arrival timers turn arrivals into wants, a re-ask timer into a
want, a backoff's readies its slots; the starts take wants into operations. -/
theorem onTimerFired_cost (s : State) (t : Token) : (s.onTimerFired (H := Token) t).cost ≤ s.mCost := by
  unfold State.onTimerFired
  split
  · unfold State.onArrival
    dsimp only
    refine Nat.le_trans (start_cost _) ?_
    have h1 := foldl_wantConfirm_cost (s.arriving.filter s.visible.contains)
      ({ s with arriving := [], quietTimer := none, capTimer := none, asked := s.asked ++ s.arriving.filter s.visible.contains } : State)
    have h2 := List.length_filter_le s.visible.contains s.arriving
    simp only [State.mCost, State.fills, State.reads, State.tq] at h1 ⊢
    simp at h1
    omega
  · split
    · rename_i e he
      refine Nat.le_trans (start_cost _) ?_
      have h1 := wantConfirm_cost ({ s with reAskTimers := s.reAskTimers.filter (·.2 != t) } : State) e.1
      have hlt : (s.reAskTimers.filter (·.2 != t)).length < s.reAskTimers.length := by
        have hm := List.mem_of_find?_eq_some he
        have hp := List.find?_some he
        apply List.length_filter_lt_length_iff_exists.mpr
        exact ⟨e, hm, by simpa using hp⟩
      simp only [State.mCost, State.fills, State.reads, State.tq] at h1 ⊢
      omega
    · split
      · simp [none_cost, State.mCost, State.fills, State.reads, State.tq]
      · split
        · refine Nat.le_trans (start_cost _) ?_
          simp [State.mCost, State.fills, State.reads, State.tq]
        · rw [none_cost]; exact Nat.le_refl _

theorem advance_mCost (s : State) (o : Op) : (s.advance o).mCost = s.mCost := by
  have h1 : ∀ p : Request → Bool, (s.advance o).running.countP (fun g => p g.request) =
      s.running.countP (fun g => p g.request) := by
    intro p
    simp only [State.advance, List.countP_map]
    apply List.countP_congr
    intro g _
    simp only [Function.comp]
    split <;> exact Iff.rfl
  have h2 : (s.advance o).running.length = s.running.length := by simp [State.advance]
  unfold State.mCost State.fills State.reads State.tq
  rw [h1 reqIsFill, h1 reqIsReadAll, h2]
  rfl

theorem reAskLater_visible (s : State) (k : Key) : (s.reAskLater (H := Token) k).state.visible = s.visible := by
  unfold State.reAskLater
  split
  · rfl
  · split <;> rfl

theorem reAskAll_cost : ∀ (keys : List Key) (st : Stepped Token),
    (keys.foldl (fun st k => st.andThen (·.reAskLater k)) st).cost ≤
      st.cost + 4 * keys.countP (st.state.visible.contains ·) ∧
    (keys.foldl (fun st k => st.andThen (·.reAskLater k)) st).state.visible = st.state.visible
  | [], st => by simp
  | k :: keys, st => by
    simp only [List.foldl_cons, List.countP_cons]
    obtain ⟨h1, h2⟩ := reAskAll_cost keys (st.andThen (·.reAskLater k))
    have hv : (st.andThen (·.reAskLater k)).state.visible = st.state.visible := reAskLater_visible _ _
    rw [hv] at h1
    refine ⟨?_, h2.trans hv⟩
    have h3 := andThen_cost st (·.reAskLater k)
    have h4 := reAskLater_cost st.state k
    simp only [Stepped.cost] at h1 h3 h4 ⊢
    split at h4 <;> simp_all <;> omega

theorem countP_filter_add {α : Type} (l : List α) (p q : α → Bool) {a : α} (ha : a ∈ l) (hpa : p a = false) :
    (l.filter p).countP q + (if q a then 1 else 0) ≤ l.countP q := by
  obtain ⟨as, bs, rfl⟩ := List.append_of_mem ha
  simp only [List.filter_append, List.filter_cons, hpa, Bool.false_eq_true, ite_false, List.countP_append,
    List.countP_cons]
  have := countP_filter_le as q p
  have := countP_filter_le bs q p
  split <;> omega

theorem drop_mCost (s : State) (o : Op) (ho : o ∈ s.running) (wt : List Waiting) :
    ({ s.drop o.token with waiting := wt } : State).mCost + 1 + 10 * (reqIsFill o.request).toNat +
      5 * (reqIsReadAll o.request).toNat ≤ s.mCost := by
  have hne : (o.token != o.token) = false := by simp
  have h1 := countP_filter_add s.running (fun g => g.token != o.token) (fun g => reqIsFill g.request) ho hne
  have h2 := countP_filter_add s.running (fun g => g.token != o.token) (fun g => reqIsReadAll g.request) ho hne
  have h3 := countP_filter_add s.running (fun g => g.token != o.token) (fun _ => true) ho hne
  simp only [List.countP_true, ite_true] at h3
  simp only [State.mCost, State.fills, State.reads, State.tq, State.drop]
  cases hf : reqIsFill o.request <;> cases hr : reqIsReadAll o.request <;>
    simp only [hf, hr, ite_true, ite_false, Bool.false_eq_true, Bool.toNat_true, Bool.toNat_false] at h1 h2 ⊢ <;>
    omega

theorem length_filter_split {α : Type} (l : List α) (p : α → Bool) :
    (l.filter p).length + (l.filter (fun x => !p x)).length = l.length := by
  induction l with
  | nil => rfl
  | cons a l ih => simp only [List.filter_cons]; cases p a <;> simp <;> omega

theorem endKeys_nil_mCost (s : State) : (s.endKeys []).mCost = s.mCost := rfl

theorem endKeys_nil_visible (s : State) : (s.endKeys []).visible = s.visible := rfl

/-- A confirmation's end: its unsettled keys turn into at most as many re-ask timers, the keys to ask again (off
screen) into nothing; the starts are free. -/
theorem confirm_end_cost (s2 : State) (keys ag : List Key) (hag : ∀ k ∈ ag, k ∉ s2.visible) :
    (((({ s2 with unsettled := s2.unsettled.filter (!keys.contains ·) } : State).endKeys []).reAskAll
      (ag ++ s2.unsettled.filter keys.contains)).andThen (H := Token) State.start).cost ≤ s2.mCost := by
  have hs3 : ({ s2 with unsettled := s2.unsettled.filter (!keys.contains ·) } : State).mCost +
      4 * (s2.unsettled.filter keys.contains).length = s2.mCost := by
    have := length_filter_split s2.unsettled keys.contains
    simp only [State.mCost, State.fills, State.reads, State.tq]
    omega
  obtain ⟨hr1, _⟩ := reAskAll_cost (ag ++ s2.unsettled.filter keys.contains)
    (Stepped.none (({ s2 with unsettled := s2.unsettled.filter (!keys.contains ·) } : State).endKeys []))
  have hcnt : (ag ++ s2.unsettled.filter keys.contains).countP (s2.visible.contains ·) ≤
      (s2.unsettled.filter keys.contains).length := by
    rw [List.countP_append]
    have : ag.countP (s2.visible.contains ·) = 0 := by
      rw [List.countP_eq_zero]
      intro k hk hc
      exact hag k hk (by simpa using hc)
    have := List.countP_le_length (p := (s2.visible.contains ·)) (l := s2.unsettled.filter keys.contains)
    omega
  rw [none_cost, endKeys_nil_mCost] at hr1
  simp only [State.reAskAll]
  rw [andThen_cost]
  refine Nat.le_trans (Nat.add_le_add_right (start_cost _) _) ?_
  have hv : (Stepped.none (H := Token) (({ s2 with unsettled := s2.unsettled.filter (!keys.contains ·) } : State).endKeys [])).state.visible = s2.visible := rfl
  rw [hv] at hr1
  unfold Stepped.cost at hr1
  omega

/-- A commit's end in the potential's run: the operation leaves (and a fill or read-all its weight); a confirmation's
unsettled keys turn into at most as many re-ask timers; the keys to ask again are off screen; the starts are free. -/
theorem onCommitted_cost (s : State) (o : Op) (ho : o ∈ s.running) (ag : List Key) (hag : ∀ k ∈ ag, k ∉ s.visible)
    (hfill : reqIsFill o.request = true → ag = []) :
    (s.onCommitted (H := Token) o (.done ag [])).cost + 1 + 10 * (reqIsFill o.request).toNat +
      5 * (reqIsReadAll o.request).toNat ≤ s.mCost := by
  have hd := drop_mCost s o ho (s.waiting.filter fun w => !o.request.slots.contains w.slot)
  obtain ⟨t, r, fl, st⟩ := o
  cases r with
  | fill k lo hi =>
    have hag' := hfill rfl
    subst hag'
    simp only [State.onCommitted, List.contains_nil, Bool.false_eq_true, ite_false]
    have := start_cost ({ s.drop t with waiting := s.waiting.filter fun w => !(Request.fill k lo hi).slots.contains w.slot } : State)
    dsimp only at this hd ⊢
    simp only [reqIsFill, reqIsReadAll, Bool.toNat_true, Bool.toNat_false] at hd ⊢
    omega
  | readAll k v =>
    simp only [State.onCommitted]
    have := start_cost ({ s.drop t with waiting := s.waiting.filter fun w => !(Request.readAll k v).slots.contains w.slot } : State)
    dsimp only at this hd ⊢
    simp only [reqIsFill, reqIsReadAll, Bool.toNat_true, Bool.toNat_false] at hd ⊢
    omega
  | confirm keys =>
    simp only [State.onCommitted]
    have h := confirm_end_cost ({ s.drop t with waiting := s.waiting.filter fun w => !(Request.confirm keys).slots.contains w.slot } : State) keys ag hag
    dsimp only at h hd ⊢
    simp only [reqIsFill, reqIsReadAll, Bool.toNat_false] at hd ⊢
    omega

/-! ### The world's part of the potential -/

/-- A key's screen weight: shown and not confirmed; shown with its bit to feed. -/
def CounterWorld.keyPot (w : CounterWorld) (k : Key) : Nat :=
  (w.visible.contains k && !w.confirmedOf k).toNat +
    (w.visible.contains k && (w.told.find? (·.1 == k) != some (k, w.confirmedOf k))).toNat

def CounterWorld.screenPot (w : CounterWorld) : Nat := ((w.chats.map (·.key)).map w.keyPot).sum

/-- The timers' items: a start to perform, a timer running, a firing in the inbox. -/
def CounterWorld.timerPot (w : CounterWorld) : Nat := 3 * w.effects.countP isST + 2 * w.timers.length + w.inbox.length

/-- The potential: the machine's weight, five per unit of screen weight, the timers' items. -/
def phi (w : CounterWorld) (s : State) : Nat := s.mCost + 5 * w.screenPot + w.timerPot

theorem keyPot_eq_of {X Y : CounterWorld} (hv : Y.visible = X.visible)
    (ht : Y.told = X.told.filter (fun e => X.confirmedOf e.1 == Y.confirmedOf e.1)) (k : Key)
    (hc : Y.confirmedOf k = X.confirmedOf k) : Y.keyPot k = X.keyPot k := by
  unfold CounterWorld.keyPot
  have hf : (Y.told.find? (·.1 == k)) = X.told.find? (·.1 == k) := by
    rw [ht]
    apply find?_filter_of
    intro e _ he
    have : e.1 = k := by simpa using he
    rw [this, hc]; simp
  rw [hv, hc, hf]

theorem keyPot_mono {X Y : CounterWorld} (hv : Y.visible = X.visible)
    (ht : Y.told = X.told.filter (fun e => X.confirmedOf e.1 == Y.confirmedOf e.1)) (k : Key)
    (hc : X.confirmedOf k = true → Y.confirmedOf k = true) : Y.keyPot k ≤ X.keyPot k := by
  cases hX : X.confirmedOf k with
  | true => exact Nat.le_of_eq (keyPot_eq_of hv ht k (by rw [hc hX, hX]))
  | false =>
    cases hY : Y.confirmedOf k with
    | false => exact Nat.le_of_eq (keyPot_eq_of hv ht k (by rw [hY, hX]))
    | true =>
      unfold CounterWorld.keyPot
      rw [hv, hX, hY]
      cases X.visible.contains k
      · simp
      · have := Bool.toNat_le (Y.told.find? (·.1 == k) != some (k, true))
        simp only [Bool.true_and, Bool.not_true, Bool.toNat_false, Bool.not_false, Bool.toNat_true]
        omega

theorem keyPot_le_two (w : CounterWorld) (k : Key) : w.keyPot k ≤ 2 := by
  unfold CounterWorld.keyPot
  have h1 := Bool.toNat_le (w.visible.contains k && !w.confirmedOf k)
  have h2 := Bool.toNat_le (w.visible.contains k && (w.told.find? (·.1 == k) != some (k, w.confirmedOf k)))
  omega

theorem sum_le_add_of_nodup : ∀ {l : List Key}, l.Nodup → ∀ {f g : Key → Nat} (k0 : Key) (c : Nat),
    (∀ k ∈ l, k ≠ k0 → f k ≤ g k) → f k0 ≤ g k0 + c → (l.map f).sum ≤ (l.map g).sum + c
  | [], _, _, _, _, _, _, _ => by simp
  | a :: l, hnd, f, g, k0, c, h, h0 => by
    simp only [List.map_cons, List.sum_cons]
    have ha : a ∉ l := (List.nodup_cons.mp hnd).1
    by_cases hk : a = k0
    · subst hk
      have : (l.map f).sum ≤ (l.map g).sum := sum_map_le fun k hk => h k (List.mem_cons_of_mem _ hk)
          (fun e => ha (e ▸ hk))
      omega
    · have h1 := h a (List.mem_cons_self) hk
      have := sum_le_add_of_nodup (List.nodup_cons.mp hnd).2 k0 c (fun k hk' hne => h k (List.mem_cons_of_mem _ hk') hne) h0
      omega

/-- A move that keeps the keys and the screen and feeds the host's view of every key whose bit moved: the screen weight
drops when every bit only rises. -/
theorem screenPot_mono {X Y : CounterWorld} (hk : Y.chats.map (·.key) = X.chats.map (·.key))
    (hv : Y.visible = X.visible) (ht : Y.told = X.told.filter (fun e => X.confirmedOf e.1 == Y.confirmedOf e.1))
    (hc : ∀ k, X.confirmedOf k = true → Y.confirmedOf k = true) : Y.screenPot ≤ X.screenPot := by
  unfold CounterWorld.screenPot
  rw [hk]
  exact sum_map_le fun k _ => keyPot_mono hv ht k (hc k)

/-- ... and rises by at most two when one key's bit may move either way. -/
theorem screenPot_one {X Y : CounterWorld} (hnd : (X.chats.map (·.key)).Nodup)
    (hk : Y.chats.map (·.key) = X.chats.map (·.key)) (hv : Y.visible = X.visible)
    (ht : Y.told = X.told.filter (fun e => X.confirmedOf e.1 == Y.confirmedOf e.1)) (k0 : Key)
    (hc : ∀ k, k ≠ k0 → Y.confirmedOf k = X.confirmedOf k) : Y.screenPot ≤ X.screenPot + 2 := by
  unfold CounterWorld.screenPot
  rw [hk]
  apply sum_le_add_of_nodup hnd k0 2
  · intro k _ hne; exact Nat.le_of_eq (keyPot_eq_of hv ht k (hc k hne))
  · have := keyPot_le_two Y k0; omega

/-- A stats feed of a shown key: its bit is fed, its weight drops. -/
theorem screenPot_stats {w : CounterWorld} {k : Key} {c : CtChat} {i : CounterIndex} (hco : w.chatOf k = some c)
    (hi : c.index = some i) (hv : k ∈ w.visible) (ht : w.told.find? (·.1 == k) ≠ some (k, i.confirmed))
    (Y : CounterWorld) (hYc : Y.chats = w.chats) (hYv : Y.visible = w.visible)
    (hYt : Y.told = (k, i.confirmed) :: w.told.filter (·.1 != k)) : Y.screenPot < w.screenPot := by
  have hcf : w.confirmedOf k = i.confirmed := by simp [CounterWorld.confirmedOf, hco, CtChat.confirmed, hi]
  have hcfY : ∀ k', Y.confirmedOf k' = w.confirmedOf k' := fun k' => by
    simp [CounterWorld.confirmedOf, CounterWorld.chatOf, hYc]
  unfold CounterWorld.screenPot
  rw [hYc]
  apply sum_map_lt
  · intro k' _
    by_cases hk : k' = k
    · subst hk
      unfold CounterWorld.keyPot
      rw [hYv, hcfY, hYt, hcf]
      simp
    · apply Nat.le_of_eq
      unfold CounterWorld.keyPot
      rw [hYv, hcfY, hYt]
      have : ((k, i.confirmed) :: w.told.filter (·.1 != k)).find? (·.1 == k') = w.told.find? (·.1 == k') := by
        have hne : (k == k') = false := by simpa using (Ne.symm hk)
        simp only [List.find?_cons, hne]
        apply find?_filter_of
        intro e _ he
        have : e.1 = k' := by simpa using he
        simp [this, hk]
      rw [this]
  · refine ⟨k, ?_, ?_⟩
    · exact List.mem_map.mpr ⟨c, (CounterWorld.chatOf_mem hco).1, (CounterWorld.chatOf_mem hco).2⟩
    · unfold CounterWorld.keyPot
      rw [hYv, hcfY, hYt, hcf]
      have hne : (w.told.find? (·.1 == k) != some (k, i.confirmed)) = true := by simpa using ht
      simp [hv, hne]

/-! ### The potential's run: no read-all stored -/

/-- The phase's worlds: reachable, the machine running, settled, no read-all stored. -/
structure GenOk (W : UWorld) (s : State) : Prop where
  reach : UReachable W
  core : W.ct.core = some s
  settled : W.ct.Settled
  noRA : ∀ k, W.ct.readAllOf k = none

/-- A macro step to a world of the phase with a lower potential. -/
def GenNext (W : UWorld) (s : State) : Prop :=
  ∃ ct' s', CtQRun W.ct ct' ∧ GenOk { W with ct := ct' } s' ∧ phi ct' s' < phi W.ct s

theorem eraseIdx_length_succ {α : Type} {l : List α} {i : Nat} {a : α} (h : l[i]? = some a) :
    (l.eraseIdx i).length + 1 = l.length := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at h
  rw [h2, h1]; simp; omega

theorem pending_false {W : UWorld} {s : State} (h : GenOk W s) {k : Key} {c : CtChat} (hc : W.ct.chatOf k = some c) :
    c.pending = false := by
  have hr := h.settled.reads c (CounterWorld.chatOf_mem hc).1
  have hra : c.readAll = none := by
    have := h.noRA k; unfold CounterWorld.readAllOf at this; rw [hc] at this; exact this
  simp [CtChat.pending, hr, hra]

theorem step_noCommit {W : UWorld} {s : State} (h : GenOk W s) (x : Input Token) (hb : x.benign)
    (hx : ∀ t a, x ≠ .answered t a) : ∀ e ∈ (s.step x).effects.toList, ∀ t p, e ≠ .commit t p := by
  have hok := ((ctLInv_always h.reach).on s h.core).1.ok
  rcases (ct_step_live s x hok hb).commits with hn | ⟨_, _, _, _, hx', _⟩
  · exact hn
  · exact absurd hx' (hx _ _)

theorem gen_startTimer {W : UWorld} {s : State} (h : GenOk W s) {i : Nat} {t : Token} {ms : Nat}
    (he : W.ct.effects[i]? = some (.startTimer t ms)) : GenNext W s := by
  have r := (CtQRun.single rfl (mac_startTimer he) : CtQRun W.ct _)
  refine ⟨_, s, r, ⟨r.reachable h.reach, h.core, ⟨h.settled.pushes, h.settled.reads, h.settled.requests,
    fun t p hm => h.settled.commits t p (List.mem_of_mem_eraseIdx hm), h.settled.inbox⟩, h.noRA⟩, ?_⟩
  have := countP_eraseIdx he isST
  simp only [isST, ite_true] at this
  simp only [phi, CounterWorld.timerPot, List.length_append, List.length_singleton]
  have hs : ({ W.ct with effects := W.ct.effects.eraseIdx i, timers := W.ct.timers ++ [t] } : CounterWorld).screenPot =
    W.ct.screenPot := rfl
  rw [hs]
  omega

theorem gen_fire {W : UWorld} {s : State} (h : GenOk W s) {i : Nat} {t : Token} (ht : W.ct.timers[i]? = some t) :
    GenNext W s := by
  have r := (CtQRun.single rfl (mac_fire ht) : CtQRun W.ct _)
  refine ⟨_, s, r, ⟨r.reachable h.reach, h.core, ⟨h.settled.pushes, h.settled.reads, h.settled.requests,
    h.settled.commits, fun x hx => ?_⟩, h.noRA⟩, ?_⟩
  · rcases List.mem_append.mp hx with hx | hx
    · exact h.settled.inbox x hx
    · rw [List.mem_singleton.mp hx]; rfl
  · have := eraseIdx_length_succ ht
    simp only [phi, CounterWorld.timerPot, List.length_append, List.length_singleton]
    have hs : ({ W.ct with timers := W.ct.timers.eraseIdx i, inbox := W.ct.inbox ++ [.timerFired t] } : CounterWorld).screenPot = W.ct.screenPot := rfl
    rw [hs]
    omega

theorem gen_deliver {W : UWorld} {s : State} (h : GenOk W s) {i : Nat} {t : Token}
    (hx : W.ct.inbox[i]? = some (.timerFired t)) : GenNext W s := by
  have r := (CtQRun.single rfl (mac_deliver h.core hx) : CtQRun W.ct _)
  have hnc := step_noCommit h (.timerFired t) trivial (fun _ _ h => by cases h)
  refine ⟨_, _, r, ⟨r.reachable h.reach, rfl, ⟨h.settled.pushes, h.settled.reads, h.settled.requests,
    fun t' p hm => ?_, fun x hx' => h.settled.inbox x (List.mem_of_mem_eraseIdx hx')⟩, h.noRA⟩, ?_⟩
  · rcases List.mem_append.mp hm with hm | hm
    · exact h.settled.commits t' p hm
    · exact hnc _ hm t' p rfl
  · have h1 := eraseIdx_length_succ hx
    have h2 := onTimerFired_cost s t
    have hs : ({ W.ct with inbox := W.ct.inbox.eraseIdx i, core := some (s.step (H := Token) (.timerFired t)).state, effects := W.ct.effects ++ (s.step (.timerFired t)).effects.toList } : CounterWorld).screenPot = W.ct.screenPot := rfl
    simp only [phi, CounterWorld.timerPot, List.countP_append]
    rw [hs]
    simp only [Stepped.cost] at h2
    have e : s.step (H := Token) (.timerFired t) = s.onTimerFired t := rfl
    rw [e]
    omega

theorem gen_stats {W : UWorld} {s : State} (h : GenOk W s) {k : Key} (hse : W.ct.statsEnabled k = true) :
    GenNext W s := by
  obtain ⟨c, i, hco, hi, hv, ht⟩ := (statsEnabled_iff W.ct k).mp hse
  have r := (CtQRun.single rfl (mac_stats h.core hco hi hv ht) : CtQRun W.ct _)
  have hnc := step_noCommit h (.stats k i.confirmed) trivial (fun _ _ h => by cases h)
  refine ⟨_, _, r, ⟨r.reachable h.reach, rfl, ⟨h.settled.pushes, h.settled.reads, h.settled.requests,
    fun t' p hm => ?_, h.settled.inbox⟩, h.noRA⟩, ?_⟩
  · rcases List.mem_append.mp hm with hm | hm
    · exact h.settled.commits t' p hm
    · exact hnc _ hm t' p rfl
  · have h1 := screenPot_stats hco hi hv ht ({ W.ct with told := (k, i.confirmed) :: W.ct.told.filter (·.1 != k), core := some (s.step (H := Token) (.stats k i.confirmed)).state, effects := W.ct.effects ++ (s.step (.stats k i.confirmed)).effects.toList } : CounterWorld) rfl rfl rfl
    have h2 := onStats_cost s k i.confirmed
    simp only [phi, CounterWorld.timerPot, List.countP_append]
    simp only [Stepped.cost] at h2
    have e : s.step (H := Token) (.stats k i.confirmed) = s.onStats k i.confirmed := rfl
    rw [e] at h1 ⊢
    dsimp only at h1 ⊢
    omega

theorem gen_cycle {W : UWorld} {s : State} (h : GenOk W s) {o : Op} (ho : o ∈ s.running) : GenNext W s := by
  obtain ⟨ct', ag, i0, hi0, r, hcore, heff, hinb, htim, hreq, hans, hvis, hfr, htold, hchats, hag, hnc, _⟩ :=
    ct_cycle h.reach h.core h.settled ho
  have facts := cycle_commit_facts h.reach h.core h.settled hag
  have hb := ctBase_always h.reach
  have hscr := ((ctLInv_always h.reach).on s h.core).2
  have hco : ∀ k, ct'.chatOf k = ((cycX W.ct i0 o s).commitAnswer s.token o.token).chatOf k := chatOf_of_chats hchats
  have hcf : ∀ k, ct'.confirmedOf k = ((cycX W.ct i0 o s).commitAnswer s.token o.token).confirmedOf k := fun k => by
    unfold CounterWorld.confirmedOf; rw [hco]
  have hra : ∀ k, ct'.readAllOf k = ((cycX W.ct i0 o s).commitAnswer s.token o.token).readAllOf k := fun k => by
    unfold CounterWorld.readAllOf; rw [hco]
  have hnone : ∀ k, W.ct.chatOf k = none → k ∉ W.ct.visible := fun k hk hv => by
    have := ct_vis_always h.reach k hv
    rw [← chatOf_isSome_iff, hk] at this; cases this
  have key : (∀ k ∈ ag, k ∉ W.ct.visible) ∧ (reqIsFill o.request = true → ag = []) ∧
      ct'.screenPot ≤ W.ct.screenPot + 2 * (reqIsFill o.request).toNat ∧ ∀ k, ct'.readAllOf k = none := by
    cases hrq : o.request with
    | confirm keys =>
      rw [hrq] at facts
      obtain ⟨f1, f2, f3⟩ := facts
      refine ⟨fun k hk => ?_, fun h' => (by simp [reqIsFill] at h'), ?_, fun k => (by rw [hra, f1]; exact h.noRA k)⟩
      · rcases f3 k hk with hn | ⟨c, hc, hp⟩
        · exact hnone k hn
        · rw [pending_false h hc] at hp; cases hp
      · simp only [reqIsFill, Bool.toNat_false, Nat.mul_zero, Nat.add_zero]
        apply screenPot_mono hfr.keys hvis htold
        intro k hk
        obtain ⟨c, i, hc, _, _⟩ := (confirmedOf_iff _ k).mp hk
        rw [hcf]; exact f2 k c hc (pending_false h hc) hk
    | fill k0 lo hi =>
      rw [hrq] at facts
      obtain ⟨f1, f2, f3⟩ := facts
      refine ⟨fun k hk => (by rw [f1] at hk; cases hk), fun _ => f1, ?_, fun k => ?_⟩
      · simp only [reqIsFill, Bool.toNat_true, Nat.mul_one]
        apply screenPot_one hb.keys hfr.keys hvis htold k0
        intro k hk
        rw [hcf]; unfold CounterWorld.confirmedOf; rw [f2 k hk]
      · rw [hra]
        by_cases hk : k = k0
        · subst hk; rw [f3]; exact h.noRA k
        · unfold CounterWorld.readAllOf; rw [f2 k hk]; exact h.noRA k
    | readAll k0 v =>
      rw [hrq] at facts
      obtain ⟨f1, f2, f3, f4, f5⟩ := facts
      refine ⟨fun k hk => (by rw [f1] at hk; cases hk), fun h' => (by simp [reqIsFill] at h'), ?_, fun k => ?_⟩
      · simp only [reqIsFill, Bool.toNat_false, Nat.mul_zero, Nat.add_zero]
        apply screenPot_mono hfr.keys hvis htold
        intro k hk
        rw [hcf]
        by_cases hk' : k = k0
        · subst hk'; exact f3 hk
        · rw [(f2 k hk').1]; exact hk
      · rw [hra]
        by_cases hk : k = k0
        · subst hk; rw [f5 (by rw [h.noRA k]; simp)]; exact h.noRA k
        · rw [(f2 k hk).2]; exact h.noRA k
  obtain ⟨hagv, hfill, hscreen, hnoRA⟩ := key
  have ho1 : ({ o with token := s.token, stage := .committing } : Op) ∈ (s.advance o).running :=
    List.mem_map.mpr ⟨o, ho, by simp⟩
  have hcost := onCommitted_cost (s.advance o) { o with token := s.token, stage := .committing } ho1 ag
    (fun k hk hv => hagv k hk (by rw [← hscr.vis]; exact hv)) hfill
  rw [advance_mCost] at hcost
  refine ⟨ct', _, r, ⟨r.reachable h.reach, hcore, ⟨?_, ?_, hreq, ?_, ?_⟩, hnoRA⟩, ?_⟩
  · rw [hfr.pushes]; exact h.settled.pushes
  · intro c hc
    have : c.pendingReads ∈ ct'.chats.map (·.pendingReads) := List.mem_map.mpr ⟨c, hc, rfl⟩
    rw [hfr.reads] at this
    obtain ⟨c0, hc0, he⟩ := List.mem_map.mp this
    rw [← he]; exact h.settled.reads c0 hc0
  · intro t p hm
    rw [heff] at hm
    rcases List.mem_append.mp hm with hm | hm
    · exact h.settled.commits t p (List.mem_of_mem_eraseIdx hm)
    · have := hnc _ hm; simp [isComEff] at this
  · intro x hx; rw [hinb] at hx; exact h.settled.inbox x hx
  · have e1 := countP_eraseIdx hi0 isST
    simp only [isST, Bool.false_eq_true, ite_false, Nat.add_zero] at e1
    simp only [phi, CounterWorld.timerPot, hcore, heff, hinb, htim, List.countP_append, e1]
    simp only [Stepped.cost] at hcost
    cases hfl : reqIsFill o.request <;> simp only [hfl, Bool.toNat_false, Bool.toNat_true] at hcost hscreen <;> omega

theorem confirmRequest_isSome (s : State) (p : Want → Bool) {k : Key} (hw : Want.confirm k ∈ s.wanted)
    (hp : p (.confirm k) = true) (hr : s.ready (.confirm k) = true) (hpc : ∀ w, p w = true → ∃ k', w = .confirm k') :
    (s.confirmRequest p).isSome = true := by
  unfold State.confirmRequest
  have hs : (s.wanted.find? fun w => p w && s.ready w).isSome := List.find?_isSome.mpr ⟨_, hw, by simp [hp, hr]⟩
  obtain ⟨w', hw'⟩ := Option.isSome_iff_exists.mp hs
  have hpw := List.find?_some hw'
  simp only [Bool.and_eq_true] at hpw
  obtain ⟨k', rfl⟩ := hpc w' hpw.1
  rw [hw']; rfl

/-- A ready confirmation wanted: the machine has a request to start. -/
theorem nextRequest_isSome_of_confirm (s : State) {k : Key} (hw : Want.confirm k ∈ s.wanted)
    (hr : s.ready (.confirm k) = true) : s.nextRequest.isSome = true := by
  unfold State.nextRequest
  split
  · rfl
  · split
    · rfl
    · split
      · rfl
      · rename_i htop
        cases hth : k.thread with
        | some th =>
          exfalso
          have := confirmRequest_isSome s Want.isTopicConfirm hw (by simp [Want.isTopicConfirm, hth]) hr
            (fun w hw => by cases w <;> simp [Want.isTopicConfirm] at hw ⊢)
          rw [htop] at this; cases this
        | none =>
          exact confirmRequest_isSome s Want.isChatConfirm hw (by simp [Want.isChatConfirm, hth]) hr
            (fun w hw => by cases w <;> simp [Want.isChatConfirm] at hw ⊢)

/-- No macro step left: nothing in flight, nothing pending, and every shown key confirmed (it is covered otherwise,
and every cover has something on its way). -/
theorem gen_terminal {W : UWorld} {s : State} (h : GenOk W s)
    (h1 : ∀ e ∈ W.ct.effects, isST e = false) (h2 : W.ct.timers = []) (h3 : W.ct.inbox = [])
    (h4 : ∀ k ∈ W.ct.visible, W.ct.statsEnabled k = false) (h5 : s.running = []) :
    CountersQuiet W.ct ∧ ∀ c ∈ W.ct.chats, c.key ∈ W.ct.visible → ∃ i, c.index = some i ∧ i.confirmed = true := by
  obtain ⟨hf, hscr⟩ := (ctLInv_always h.reach).on s h.core
  obtain ⟨hans, _, _⟩ := settled_facts h.reach h.core h.settled
  have hb := ctBase_always h.reach
  have he : W.ct.effects = [] := by
    apply List.eq_nil_iff_forall_not_mem.mpr
    intro e he
    cases e with
    | send t r => obtain ⟨o, ho, _⟩ := hf.owned.sends t r he; rw [h5] at ho; cases ho
    | commit t p => exact h.settled.commits t p he
    | startTimer t ms => have := h1 _ he; simp [isST] at this
    | cancel t => exact hf.noCancel _ he t rfl
  have hnt : ∀ t, ¬ s.HasTimer t := by
    intro t ht
    have := hf.timers t ht
    simp [CounterWorld.timerOnWay, he, h2, h3] at this
  have hbusy : ∀ k, s.busy (.confirm k) = false := fun k => by simp [State.busy, h5]
  have hwant : ∀ k, Want.confirm k ∈ s.wanted → False := by
    intro k hw
    have hr : s.ready (.confirm k) = true := by
      simp only [State.ready, Want.slot, hbusy, Bool.not_false, Bool.and_true]
      cases hbo : s.backingOff (.confirm k) with
      | false => rfl
      | true =>
        unfold State.backingOff at hbo
        obtain ⟨y, hy, hyc⟩ := List.any_eq_true.mp hbo
        simp only [Bool.and_eq_true] at hyc
        obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp hyc.2
        exact (hnt t (Or.inl ⟨y, hy, ht⟩)).elim
    have hsome := nextRequest_isSome_of_confirm s hw hr
    have := hf.ok.sat (by rw [h5]; decide)
    rw [this] at hsome; cases hsome
  refine ⟨⟨he, h.settled.requests, h2, h3, h.settled.pushes, hans, fun c hc => ⟨h.settled.reads c hc, ?_⟩⟩, ?_⟩
  · have := h.noRA c.key
    unfold CounterWorld.readAllOf at this
    rw [CounterWorld.chatOf_of_mem hb.keys hc] at this
    exact this
  · intro c hc hv
    rcases hscr.cover c.key hv with hcf | hse | hcov
    · obtain ⟨c', i, hc', hi, hic⟩ := (confirmedOf_iff _ _).mp hcf
      rw [CounterWorld.chatOf_of_mem hb.keys hc] at hc'
      cases hc'
      exact ⟨i, hi, hic⟩
    · rw [h4 _ hv] at hse; cases hse
    · exfalso
      rcases hcov with ha | hw | hbs | ⟨e, he', hek⟩ | hu
      · have hne : s.arriving ≠ [] := List.ne_nil_of_mem ha
        obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp (hf.ok.base.arriving hne)
        exact hnt t (Or.inr (Or.inl ht))
      · exact hwant _ hw
      · rw [hbusy] at hbs; cases hbs
      · exact hnt e.2 (Or.inr (Or.inr (Or.inr (Or.inl ⟨e, he', rfl⟩))))
      · rcases (hf.ok.unsettled c.key hu).2 with hbs | hw
        · rw [hbusy] at hbs; cases hbs
        · exact hwant _ hw

/-! ### The directed run while a read-all is stored: the machine's measures -/

def reqIsConfirm : Request → Bool
  | .confirm _ => true
  | _ => false

/-- A read-all want or operation whose version is not the one stored for its key. -/
def wantStale (ra : Key → Option Nat) : Want → Bool
  | .readAll k v => ra k != some v
  | _ => false

def reqStale (ra : Key → Option Nat) : Request → Bool
  | .readAll k v => ra k != some v
  | _ => false

def isRAslot : Slot → Bool
  | .readAll _ => true
  | _ => false

def _root_.SyncCore.Counters.State.staleRA (s : State) (ra : Key → Option Nat) : Nat :=
  s.wanted.countP (wantStale ra) + s.running.countP (fun o => reqStale ra o.request)

/-- Key `k`'s stored read-all is not held by the machine. -/
def _root_.SyncCore.Counters.State.notHeld (s : State) (ra : Key → Option Nat) (k : Key) : Bool :=
  match ra k with
  | some v => !CounterWorld.holdsReadAll s k v
  | none => false

/-- The middle measure: fills, stale read-alls, stored read-alls not held. -/
def _root_.SyncCore.Counters.State.mid (s : State) (keys : List Key) (ra : Key → Option Nat) : Nat :=
  s.fills + s.staleRA ra + keys.countP (s.notHeld ra)

/-- Read-all slots backing off. -/
def _root_.SyncCore.Counters.State.bra (s : State) : Nat :=
  s.waiting.countP (fun y => isRAslot y.slot && y.timer.isSome)

/-- Confirmations running. -/
def _root_.SyncCore.Counters.State.cc (s : State) : Nat := s.running.countP (fun o => reqIsConfirm o.request)

def HoldsMono (s s' : State) : Prop :=
  ∀ k v, CounterWorld.holdsReadAll s k v = true → CounterWorld.holdsReadAll s' k v = true

theorem notHeld_le {s s' : State} (h : HoldsMono s s') (keys : List Key) (ra : Key → Option Nat) :
    keys.countP (s'.notHeld ra) ≤ keys.countP (s.notHeld ra) := by
  apply List.countP_mono_left
  intro k _ hk
  unfold State.notHeld at hk ⊢
  cases hra : ra k with
  | none => simp [hra] at hk
  | some v =>
    simp only [hra, Bool.not_eq_true'] at hk ⊢
    cases hs : CounterWorld.holdsReadAll s k v
    · rfl
    · rw [h k v hs] at hk; cases hk

theorem countP_lt_of {α : Type} : ∀ {l : List α} {p q : α → Bool}, (∀ x ∈ l, p x = true → q x = true) →
    (∃ x ∈ l, q x = true ∧ p x = false) → l.countP p < l.countP q
  | [], _, _, _, ⟨_, hx, _⟩ => by cases hx
  | a :: l, p, q, h, ⟨x, hx, hq, hp⟩ => by
    simp only [List.countP_cons]
    have hm : l.countP p ≤ l.countP q := List.countP_mono_left fun y hy => h y (List.mem_cons_of_mem _ hy)
    rcases List.mem_cons.mp hx with rfl | hx'
    · simp [hq, hp]; omega
    · have := countP_lt_of (fun y hy => h y (List.mem_cons_of_mem _ hy)) ⟨x, hx', hq, hp⟩
      have ha := h a (List.mem_cons_self)
      cases hpa : p a <;> cases hqa : q a <;> simp_all <;> omega

theorem countP_filter_removed {l ws : List Want} {w0 : Want} (hw0 : w0 ∈ l) (hr : w0 ∈ ws) (p : Want → Bool) :
    (l.filter fun w => !ws.contains w).countP p + (p w0).toNat ≤ l.countP p := by
  have h0 : (!ws.contains w0) = false := by simp [hr]
  have := countP_filter_add l (fun w => !ws.contains w) p hw0 h0
  cases hp : p w0 <;> simp_all

/-- A start: its want leaves for an operation of its request. -/
theorem started_measures (s : State) (r : Request) (ra : Key → Option Nat) {w0 : Want} (hw0 : w0 ∈ s.wanted)
    (hr : w0 ∈ r.wants) :
    (s.started r).fills ≤ s.fills ∧ (s.started r).staleRA ra ≤ s.staleRA ra ∧ HoldsMono s (s.started r) ∧
      (s.started r).waiting = s.waiting ∧ (s.started r).cc = s.cc + (reqIsConfirm r).toNat := by
  have h1 := countP_filter_removed hw0 hr Want.isFill
  have h2 := countP_filter_removed hw0 hr (wantStale ra)
  have hw0k : (reqIsFill r).toNat ≤ (w0.isFill).toNat ∧ (reqStale ra r).toNat ≤ (wantStale ra w0).toNat := by
    cases r with
    | fill k lo hi =>
      have : w0 = .fill k lo hi := by simpa [Request.wants] using hr
      subst this; simp [reqIsFill, Want.isFill, reqStale]
    | readAll k v =>
      have : w0 = .readAll k v := by simpa [Request.wants] using hr
      subst this; simp [reqIsFill, reqStale, wantStale]
    | confirm keys => simp [reqIsFill, reqStale]
  have hfs : (s.started r).fills = (s.wanted.filter fun w => !r.wants.contains w).countP Want.isFill +
      (s.running.countP (fun o => reqIsFill o.request) + (reqIsFill r).toNat) := by
    simp only [State.fills, State.started, List.countP_append, List.countP_singleton]
    cases reqIsFill r <;> simp
  have hst : (s.started r).staleRA ra = (s.wanted.filter fun w => !r.wants.contains w).countP (wantStale ra) +
      (s.running.countP (fun o => reqStale ra o.request) + (reqStale ra r).toNat) := by
    simp only [State.staleRA, State.started, List.countP_append, List.countP_singleton]
    cases reqStale ra r <;> simp
  refine ⟨?_, ?_, ?_, rfl, ?_⟩
  · rw [hfs]; simp only [State.fills]; omega
  · rw [hst]; simp only [State.staleRA]; omega
  · intro k v hk
    simp only [CounterWorld.holdsReadAll, Bool.or_eq_true, List.contains_iff_mem, List.any_eq_true] at hk ⊢
    rcases hk with hk | ⟨o, ho, he⟩
    · by_cases hin : Want.readAll k v ∈ r.wants
      · right
        refine ⟨_, List.mem_append_right _ (List.mem_singleton_self _), ?_⟩
        cases r with
        | readAll k' v' => simp [Request.wants] at hin; simp [hin]
        | confirm keys => simp [Request.wants] at hin
        | fill _ _ _ => simp [Request.wants] at hin
      · left
        exact List.mem_filter.mpr ⟨hk, by simp [hin]⟩
    · right; exact ⟨o, List.mem_append_left _ ho, he⟩
  · simp only [State.cc, State.started, List.countP_append, List.countP_singleton]
    cases reqIsConfirm r <;> simp

theorem ct_startOne_some {s : State} {st : Stepped Token} (h : s.startOne = some st) :
    ∃ r, s.running.length < limit ∧ s.nextRequest = some r ∧ st = { state := s.started r, effects := #[.send s.token r] } := by
  unfold State.startOne at h
  split at h
  · split at h
    · rename_i r hr; cases h; exact ⟨r, by assumption, hr, rfl⟩
    · cases h
  · cases h

theorem startAll_measures (ra : Key → Option Nat) : ∀ (fuel : Nat) (s : State),
    (s.startAll (H := Token) fuel).state.fills ≤ s.fills ∧
    (s.startAll (H := Token) fuel).state.staleRA ra ≤ s.staleRA ra ∧ HoldsMono s (s.startAll (H := Token) fuel).state ∧
    (s.startAll (H := Token) fuel).state.waiting = s.waiting ∧
    (s.startAll (H := Token) fuel).state.cc + s.running.length ≤ s.cc + max s.running.length limit
  | 0, s => by
    simp only [State.startAll, Stepped.none]
    exact ⟨Nat.le_refl _, Nat.le_refl _, fun _ _ h => h, (by simp), by omega⟩
  | fuel + 1, s => by
    simp only [State.startAll]
    split
    · rename_i st hst
      obtain ⟨r, hlt, hr, rfl⟩ := ct_startOne_some hst
      obtain ⟨w0, hw0, hw, _, _⟩ := nextRequest_spec s hr
      obtain ⟨a1, a2, a3, a4, a5⟩ := started_measures s r ra hw0 hw
      obtain ⟨b1, b2, b3, b4, b5⟩ := startAll_measures ra fuel (s.started r)
      simp only [Stepped.andThen]
      have hl : (s.started r).running.length = s.running.length + 1 := by simp [State.started]
      refine ⟨Nat.le_trans b1 a1, Nat.le_trans b2 a2, fun k v h => b3 k v (a3 k v h), b4.trans a4, ?_⟩
      rw [hl, a5] at b5
      have := Bool.toNat_le (reqIsConfirm r)
      have hm : max (s.running.length + 1) limit = limit := by omega
      rw [hm] at b5
      omega
    · simp only [Stepped.none]
      exact ⟨Nat.le_refl _, Nat.le_refl _, fun _ _ h => h, (by simp), by omega⟩

theorem startAll_full : ∀ (fuel : Nat) (s : State), limit ≤ s.running.length →
    s.startAll (H := Token) fuel = Stepped.none s
  | 0, s, _ => rfl
  | fuel + 1, s, h => by
    simp only [State.startAll, State.startOne]
    have : ¬ s.running.length < limit := by omega
    simp [this]

/-- With one slot free at most and a fill or read-all to start, a start begins no confirmation. -/
theorem start_cc_one (s : State) (hl : limit ≤ s.running.length + 1)
    (hr : ∀ r, s.nextRequest = some r → reqIsConfirm r = false) : (s.start (H := Token)).state.cc ≤ s.cc := by
  unfold State.start
  cases s.wanted.length with
  | zero => exact Nat.le_refl _
  | succ n =>
    simp only [State.startAll]
    split
    · rename_i st hst
      obtain ⟨r, hlt, hnr, rfl⟩ := ct_startOne_some hst
      simp only [Stepped.andThen]
      have hfull : limit ≤ (s.started r).running.length := by simp [State.started]; omega
      rw [startAll_full n _ hfull]
      simp only [Stepped.none, State.cc, State.started, List.countP_append, List.countP_singleton, hr r hnr]
      simp
    · exact Nat.le_refl _

theorem advance_measures (s : State) (o : Op) (ra : Key → Option Nat) :
    (s.advance o).fills = s.fills ∧ (s.advance o).staleRA ra = s.staleRA ra ∧ HoldsMono s (s.advance o) ∧
      (s.advance o).waiting = s.waiting ∧ (s.advance o).cc = s.cc ∧ (s.advance o).wanted = s.wanted := by
  have h1 : ∀ p : Request → Bool, (s.advance o).running.countP (fun g => p g.request) =
      s.running.countP (fun g => p g.request) := by
    intro p
    simp only [State.advance, List.countP_map]
    apply List.countP_congr
    intro g _
    simp only [Function.comp]
    split <;> exact Iff.rfl
  refine ⟨?_, ?_, ?_, rfl, ?_, rfl⟩
  · simp only [State.fills]; rw [h1 reqIsFill]; rfl
  · simp only [State.staleRA]; rw [h1 (reqStale ra)]; rfl
  · intro k v hk
    have : (s.advance o).running.any (·.request == .readAll k v) = s.running.any (·.request == .readAll k v) := by
      simp only [State.advance, List.any_map]
      congr 1; funext g; simp only [Function.comp]; split <;> rfl
    unfold CounterWorld.holdsReadAll at hk ⊢
    rw [this]; exact hk
  · simp only [State.cc]; rw [h1 reqIsConfirm]

theorem toks_ne_of_nodup {l : List Op} (hnd : (l.map (·.token)).Nodup) {o : Op} (ho : o ∈ l) {g : Op} (hg : g ∈ l)
    (ht : g.token = o.token) : g = o :=
  Model.CounterWorld.eq_of_nodup_map hnd hg ho ht

theorem drop_measures (s : State) (o : Op) (ho : o ∈ s.running) (hnd : (s.running.map (·.token)).Nodup)
    (ra : Key → Option Nat) (wt : List Waiting) (hwt : wt.Sublist s.waiting) :
    ({ s.drop o.token with waiting := wt } : State).fills + (reqIsFill o.request).toNat ≤ s.fills ∧
    ({ s.drop o.token with waiting := wt } : State).staleRA ra + (reqStale ra o.request).toNat ≤ s.staleRA ra ∧
    ({ s.drop o.token with waiting := wt } : State).cc + (reqIsConfirm o.request).toNat ≤ s.cc ∧
    ({ s.drop o.token with waiting := wt } : State).bra ≤ s.bra ∧
    ({ s.drop o.token with waiting := wt } : State).wanted = s.wanted ∧
    ({ s.drop o.token with waiting := wt } : State).running.length + 1 = s.running.length ∧
    (∀ k v, CounterWorld.holdsReadAll s k v = true → o.request ≠ .readAll k v →
      CounterWorld.holdsReadAll ({ s.drop o.token with waiting := wt } : State) k v = true) := by
  have hne : (o.token != o.token) = false := by simp
  have key : ∀ p : Op → Bool, (s.running.filter fun g => g.token != o.token).countP p + (p o).toNat ≤
      s.running.countP p := by
    intro p
    have := countP_filter_add s.running (fun g => g.token != o.token) p ho hne
    cases hp : p o <;> simp_all
  refine ⟨?_, ?_, ?_, ?_, rfl, ?_, ?_⟩
  · have := key (fun g => reqIsFill g.request); simp only [State.fills, State.drop]; omega
  · have := key (fun g => reqStale ra g.request); simp only [State.staleRA, State.drop]; omega
  · have := key (fun g => reqIsConfirm g.request); simp only [State.cc, State.drop]; omega
  · simp only [State.bra]; exact List.Sublist.countP_le hwt
  · obtain ⟨as, bs, hsplit⟩ := List.append_of_mem ho
    have hall : ∀ g ∈ s.running, g ≠ o → (g.token != o.token) = true := by
      intro g hg hgo
      simp only [bne_iff_ne, ne_eq]
      intro he; exact hgo (toks_ne_of_nodup hnd ho hg he)
    have hnd' := hnd
    rw [hsplit] at hnd' hall
    simp only [State.drop]
    rw [hsplit, List.filter_append, List.filter_cons, hne]
    simp only [Bool.false_eq_true, ite_false, List.length_append, List.length_cons]
    have hnin : o ∉ as := by
      intro hm
      rw [List.map_append, List.map_cons] at hnd'
      exact (List.nodup_append.mp hnd').2.2 _ (List.mem_map.mpr ⟨o, hm, rfl⟩) _ (List.mem_cons_self) rfl
    have hnin' : o ∉ bs := by
      intro hm
      rw [List.map_append, List.map_cons] at hnd'
      have := (List.nodup_append.mp hnd').2.1
      exact (List.nodup_cons.mp this).1 (List.mem_map.mpr ⟨o, hm, rfl⟩)
    rw [List.filter_eq_self.mpr (fun g hg => hall g (by simp [hg]) (fun e => hnin (e ▸ hg))),
      List.filter_eq_self.mpr (fun g hg => hall g (by simp [hg]) (fun e => hnin' (e ▸ hg)))]
    omega
  · intro k v hk hne'
    unfold CounterWorld.holdsReadAll at hk ⊢
    simp only [Bool.or_eq_true, List.any_eq_true] at hk ⊢
    rcases hk with hk | ⟨g, hg, he⟩
    · exact Or.inl hk
    · right
      refine ⟨g, List.mem_filter.mpr ⟨hg, ?_⟩, he⟩
      simp only [bne_iff_ne, ne_eq]
      intro ht
      have := toks_ne_of_nodup hnd ho hg ht
      subst this
      exact hne' (by simpa using he)

theorem reAskLater_parts (s : State) (k : Key) : (s.reAskLater (H := Token) k).state.wanted = s.wanted ∧
    (s.reAskLater (H := Token) k).state.running = s.running ∧ (s.reAskLater (H := Token) k).state.waiting = s.waiting := by
  unfold State.reAskLater
  split
  · exact ⟨rfl, rfl, rfl⟩
  · split <;> exact ⟨rfl, rfl, rfl⟩

theorem reAskAll_parts : ∀ (keys : List Key) (st : Stepped Token),
    (keys.foldl (fun st k => st.andThen (·.reAskLater k)) st).state.wanted = st.state.wanted ∧
    (keys.foldl (fun st k => st.andThen (·.reAskLater k)) st).state.running = st.state.running ∧
    (keys.foldl (fun st k => st.andThen (·.reAskLater k)) st).state.waiting = st.state.waiting
  | [], st => ⟨rfl, rfl, rfl⟩
  | k :: keys, st => by
    simp only [List.foldl_cons]
    obtain ⟨h1, h2, h3⟩ := reAskAll_parts keys (st.andThen (·.reAskLater k))
    obtain ⟨g1, g2, g3⟩ := reAskLater_parts st.state k
    exact ⟨h1.trans g1, h2.trans g2, h3.trans g3⟩

/-- The measures and the next request read only the wants, the operations and the backoffs. -/
theorem measures_congr {s t : State} (hw : t.wanted = s.wanted) (hr : t.running = s.running) (hb : t.waiting = s.waiting)
    (ra : Key → Option Nat) (keys : List Key) :
    t.mid keys ra = s.mid keys ra ∧ t.bra = s.bra ∧ t.cc = s.cc ∧ t.nextRequest = s.nextRequest ∧
      HoldsMono s t ∧ HoldsMono t s ∧ t.running.length = s.running.length := by
  have hh : ∀ k v, CounterWorld.holdsReadAll t k v = CounterWorld.holdsReadAll s k v := by
    intro k v; unfold CounterWorld.holdsReadAll; rw [hw, hr]
  have hn : ∀ k, t.notHeld ra k = s.notHeld ra k := by
    intro k; unfold State.notHeld; split <;> simp [hh]
  have hcn : keys.countP (t.notHeld ra) = keys.countP (s.notHeld ra) := by
    congr 1; funext k; exact hn k
  refine ⟨?_, ?_, ?_, ?_, fun k v h => by rw [hh]; exact h, fun k v h => by rw [← hh]; exact h, by rw [hr]⟩
  · unfold State.mid State.fills State.staleRA
    rw [hw, hr, hcn]
  · unfold State.bra; rw [hb]
  · unfold State.cc; rw [hr]
  · unfold State.nextRequest State.confirmRequest State.batch State.ready State.backingOff State.busy
    rw [hw, hr, hb]

theorem start_mid_le (s : State) (keys : List Key) (ra : Key → Option Nat) :
    (s.start (H := Token)).state.mid keys ra ≤ s.mid keys ra := by
  obtain ⟨a1, a2, a3, _, _⟩ := startAll_measures ra s.wanted.length s
  have := notHeld_le a3 keys ra
  unfold State.start State.mid
  omega

/-- A stored read-all fed while the machine does not hold it: held at once; the stale ones of its slot go. -/
theorem onReadAll_mid (s : State) (keys : List Key) (ra : Key → Option Nat) {k : Key} {v : Nat}
    (hra : ra k = some v) (hk : k ∈ keys) (hnh : CounterWorld.holdsReadAll s k v = false) :
    (s.onReadAll (H := Token) k v).state.mid keys ra < s.mid keys ra := by
  have hcond : (s.running.any (·.request == .readAll k v) || s.wanted.contains (.readAll k v)) = false := by
    unfold CounterWorld.holdsReadAll at hnh
    rw [Bool.or_comm]; exact hnh
  unfold State.onReadAll
  rw [hcond]
  simp only [Bool.false_eq_true, ite_false]
  refine Nat.lt_of_le_of_lt (start_mid_le _ keys ra) ?_
  have hf : ({ s with wanted := s.wanted.filter (·.slot != .readAll k) ++ [.readAll k v] } : State).fills ≤ s.fills := by
    simp only [State.fills, List.countP_append, List.countP_singleton, Want.isFill]
    have := List.Sublist.countP_le (p := Want.isFill) (List.filter_sublist (p := fun w => w.slot != .readAll k) (l := s.wanted))
    simp; omega
  have hs : ({ s with wanted := s.wanted.filter (·.slot != .readAll k) ++ [.readAll k v] } : State).staleRA ra ≤ s.staleRA ra := by
    simp only [State.staleRA, List.countP_append, List.countP_singleton, wantStale, hra]
    have := List.Sublist.countP_le (p := wantStale ra) (List.filter_sublist (p := fun w => w.slot != .readAll k) (l := s.wanted))
    simp; omega
  have hn : keys.countP (({ s with wanted := s.wanted.filter (·.slot != .readAll k) ++ [.readAll k v] } : State).notHeld ra) < keys.countP (s.notHeld ra) := by
    apply countP_lt_of
    · intro k' _ hk'
      unfold State.notHeld at hk' ⊢
      cases hra' : ra k' with
      | none => simp [hra'] at hk'
      | some v' =>
        simp only [hra', Bool.not_eq_true'] at hk' ⊢
        cases hh : CounterWorld.holdsReadAll s k' v'
        · rfl
        · exfalso
          unfold CounterWorld.holdsReadAll at hh hk'
          simp only [Bool.or_eq_true, List.contains_iff_mem, List.any_eq_true] at hh
          simp only [Bool.or_eq_false_iff] at hk'
          obtain ⟨h1, h2⟩ := hk'
          rcases hh with hh | ⟨o, ho, he⟩
          · by_cases hkk : k' = k
            · subst hkk; rw [hra] at hra'; cases hra'
              rw [List.contains_iff_mem.mpr (List.mem_append_right _ (List.mem_singleton_self _))] at h1; cases h1
            · rw [List.contains_iff_mem.mpr (List.mem_append_left _ (List.mem_filter.mpr ⟨hh, by simp [Want.slot, hkk]⟩))] at h1
              cases h1
          · rw [List.any_eq_true.mpr ⟨o, ho, he⟩] at h2; cases h2
    · refine ⟨k, hk, ?_, ?_⟩
      · unfold State.notHeld; rw [hra]; simp [hnh]
      · unfold State.notHeld; rw [hra]
        simp [CounterWorld.holdsReadAll]
  unfold State.mid
  omega

/-- A read-all slot's backoff timer fires: the slot is ready again, then the starts. -/
theorem onTimerFired_backoff (s : State) (t : Token) (hap : s.Apart) {y : Waiting} (hy : y ∈ s.waiting)
    (hyt : y.timer = some t) :
    s.onTimerFired (H := Token) t =
      ({ s with waiting := s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w } : State).start := by
  obtain ⟨_, hra, hse, hwa⟩ := hap
  have hwt : t ∈ s.waitToks := List.mem_filterMap.mpr ⟨y, hy, hyt⟩
  have hna : t ∉ s.arrivalToks := hwa t hwt
  have hq : (s.quietTimer == some t) = false := by
    cases hq : s.quietTimer with
    | none => rfl
    | some q =>
      have : q ≠ t := fun e => hna (by simp [State.arrivalToks, hq, e])
      simpa using this
  have hc : (s.capTimer == some t) = false := by
    cases hc : s.capTimer with
    | none => rfl
    | some q =>
      have : q ≠ t := fun e => hna (by simp [State.arrivalToks, hc, e])
      simpa using this
  have hr : s.reAskTimers.find? (·.2 == t) = none := by
    apply List.find?_eq_none.mpr
    intro e he heq
    have : e.2 = t := by simpa using heq
    exact (hra e.2 (List.mem_map.mpr ⟨e, he, rfl⟩)).2.1 (this ▸ hwt)
  have hs : s.settleTimers.find? (·.2 == t) = none := by
    apply List.find?_eq_none.mpr
    intro e he heq
    have : e.2 = t := by simpa using heq
    exact (hse e.2 (List.mem_map.mpr ⟨e, he, rfl⟩)).1 (this ▸ hwt)
  have hany : s.waiting.any (·.timer == some t) = true := List.any_eq_true.mpr ⟨y, hy, by simp [hyt]⟩
  unfold State.onTimerFired
  simp only [hq, hc, Bool.or_false, Bool.false_eq_true, ite_false, hr, hs, hany, ite_true]

theorem backoff_measures (s : State) (t : Token) (ra : Key → Option Nat) (keys : List Key) {y : Waiting}
    (hy : y ∈ s.waiting) (hyt : y.timer = some t) (hys : isRAslot y.slot = true) :
    let s0 : State := { s with waiting := s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w }
    s0.mid keys ra = s.mid keys ra ∧ s0.bra + 1 ≤ s.bra ∧ s0.cc = s.cc ∧ s0.wanted = s.wanted ∧ s0.running = s.running := by
  intro s0
  refine ⟨rfl, ?_, rfl, rfl, rfl⟩
  simp only [s0, State.bra, List.countP_map]
  apply countP_lt_of
  · intro w _ hw
    simp only [Function.comp] at hw
    split at hw
    · simp at hw
    · exact hw
  · refine ⟨y, hy, by simp [hys, hyt], ?_⟩
    simp [Function.comp, hyt]

/-! ### The directed run: its worlds and macro steps -/

def CounterWorld.keysL (w : CounterWorld) : List Key := w.chats.map (·.key)

/-- The keys with a read-all stored. -/
def CounterWorld.storedA (w : CounterWorld) : Nat := w.keysL.countP (fun k => (w.readAllOf k).isSome)

/-- The directed run's worlds: reachable, the machine running, settled. -/
structure RAOk (W : UWorld) (s : State) : Prop where
  reach : UReachable W
  core : W.ct.core = some s
  settled : W.ct.Settled

theorem step_noCommit' {W : UWorld} (h : UReachable W) {s : State} (hc : W.ct.core = some s) (x : Input Token)
    (hb : x.benign) (hx : ∀ t a, x ≠ .answered t a) : ∀ e ∈ (s.step x).effects.toList, ∀ t p, e ≠ .commit t p := by
  have hok := ((ctLInv_always h).on s hc).1.ok
  rcases (ct_step_live s x hok hb).commits with hn | ⟨_, _, _, _, hx', _⟩
  · exact hn
  · exact absurd hx' (hx _ _)

/-- A timer on its way carried to its delivery: its start performed, it fired, its firing delivered; nothing else
moves. -/
theorem advance_timer {W : UWorld} (h : UReachable W) {s : State} (hc : W.ct.core = some s) (hs : W.ct.Settled)
    {t : Token} (hon : W.ct.timerOnWay t = true) :
    ∃ ct', CtQRun W.ct ct' ∧ ct'.core = some (s.onTimerFired (H := Token) t).state ∧ ct'.chats = W.ct.chats ∧
      ct'.Settled := by
  have hnc := step_noCommit' h hc (.timerFired t) trivial (fun _ _ h => by cases h)
  have hstep : s.step (H := Token) (.timerFired t) = s.onTimerFired t := rfl
  -- the delivery of a firing at the inbox's index `i`
  have fin : ∀ (w : CounterWorld) (i : Nat), w.inbox[i]? = some (.timerFired t) → w.core = some s →
      w.chats = W.ct.chats → w.pushes = [] → w.requests = [] → (∀ t p, Effect.commit t p ∉ w.effects) →
      (∀ x ∈ w.inbox.eraseIdx i, inOpTok x = none) →
      ∃ ct', CtQRun w ct' ∧ ct'.core = some (s.onTimerFired (H := Token) t).state ∧ ct'.chats = W.ct.chats ∧
        ct'.Settled := by
    intro w i hx hcw hch hp hr hcm hin
    refine ⟨_, CtQRun.single rfl (mac_deliver hcw hx), by rw [hstep], hch,
      ⟨hp, fun c hcc => hs.reads c (by rw [← hch]; exact hcc), hr, fun t' p hm => ?_, hin⟩⟩
    rcases List.mem_append.mp hm with hm | hm
    · exact hcm t' p hm
    · exact hnc _ hm t' p rfl
  unfold CounterWorld.timerOnWay at hon
  simp only [Bool.or_eq_true, List.any_eq_true] at hon
  rcases hon with (⟨e, he, hpe⟩ | ht) | ⟨x, hx, hpx⟩
  · -- its start among the effects
    cases e with
    | startTimer t' ms =>
      have : t' = t := by simpa using hpe
      subst this
      obtain ⟨i, hi⟩ := mem_iff_idx he
      have m1 := mac_startTimer hi
      have hf : ({ W.ct with effects := W.ct.effects.eraseIdx i, timers := W.ct.timers ++ [t'] } : CounterWorld).timers[W.ct.timers.length]? = some t' := by simp
      have m2 := mac_fire hf
      have hd : ({ ({ W.ct with effects := W.ct.effects.eraseIdx i, timers := W.ct.timers ++ [t'] } : CounterWorld) with timers := (W.ct.timers ++ [t']).eraseIdx W.ct.timers.length, inbox := W.ct.inbox ++ [.timerFired t'] } : CounterWorld).inbox[W.ct.inbox.length]? = some (.timerFired t') := by simp
      obtain ⟨ct', r3, h1, h2, h3⟩ := fin _ _ hd hc rfl hs.pushes hs.requests
        (fun t p hm => hs.commits t p (List.mem_of_mem_eraseIdx hm))
        (by
          intro x hx
          rw [eraseIdx_append_single] at hx
          exact hs.inbox x hx)
      exact ⟨ct', .step _ rfl m1 (.step _ rfl m2 r3), h1, h2, h3⟩
    | _ => simp at hpe
  · -- running
    obtain ⟨i, hi⟩ := mem_iff_idx (List.contains_iff_mem.mp ht)
    have m2 := mac_fire hi
    have hd : ({ W.ct with timers := W.ct.timers.eraseIdx i, inbox := W.ct.inbox ++ [.timerFired t] } : CounterWorld).inbox[W.ct.inbox.length]? = some (.timerFired t) := by simp
    obtain ⟨ct', r3, h1, h2, h3⟩ := fin _ _ hd hc rfl hs.pushes hs.requests hs.commits
      (by
        intro x hx
        rw [eraseIdx_append_single] at hx
        exact hs.inbox x hx)
    exact ⟨ct', .step _ rfl m2 r3, h1, h2, h3⟩
  · -- fired, in the inbox
    cases x with
    | timerFired t' =>
      have : t' = t := by simpa using hpx
      subst this
      obtain ⟨i, hi⟩ := mem_iff_idx hx
      exact fin _ _ hi hc rfl hs.pushes hs.requests hs.commits
        (fun x hx' => hs.inbox x (List.mem_of_mem_eraseIdx hx'))
    | _ => simp at hpx

/-- The directed run's progress: a macro step that lowers the stored read-alls, or keeps them and lowers the middle
measure, or keeps it from rising and lowers the inner one. -/
def RANext (W : UWorld) (s : State) : Prop :=
  ∃ ct' s', CtQRun W.ct ct' ∧ RAOk { W with ct := ct' } s' ∧
    (ct'.storedA < W.ct.storedA ∨ (ct'.storedA = W.ct.storedA ∧
      (s'.mid ct'.keysL ct'.readAllOf < s.mid W.ct.keysL W.ct.readAllOf ∨
        (s'.mid ct'.keysL ct'.readAllOf ≤ s.mid W.ct.keysL W.ct.readAllOf ∧ 4 * s'.bra + s'.cc < 4 * s.bra + s.cc))))

theorem notHeld_le' {s s' : State} {ra : Key → Option Nat}
    (h : ∀ k v, ra k = some v → CounterWorld.holdsReadAll s k v = true → CounterWorld.holdsReadAll s' k v = true)
    (keys : List Key) : keys.countP (s'.notHeld ra) ≤ keys.countP (s.notHeld ra) := by
  apply List.countP_mono_left
  intro k _ hk
  unfold State.notHeld at hk ⊢
  cases hra : ra k with
  | none => simp [hra] at hk
  | some v =>
    simp only [hra, Bool.not_eq_true'] at hk ⊢
    cases hs : CounterWorld.holdsReadAll s k v
    · rfl
    · rw [h k v hra hs] at hk; cases hk

theorem mem_keysL {w : CounterWorld} {k : Key} {c : CtChat} (h : w.chatOf k = some c) : k ∈ w.keysL :=
  List.mem_map.mpr ⟨c, (CounterWorld.chatOf_mem h).1, (CounterWorld.chatOf_mem h).2⟩

theorem readAllOf_eq {w w' : CounterWorld} (h : w'.chats = w.chats) (k : Key) : w'.readAllOf k = w.readAllOf k := by
  unfold CounterWorld.readAllOf; rw [chatOf_of_chats h]

theorem storedA_eq {w w' : CounterWorld} (hk : w'.keysL = w.keysL) (hr : ∀ k, w'.readAllOf k = w.readAllOf k) :
    w'.storedA = w.storedA := by
  unfold CounterWorld.storedA; rw [hk]; congr 1; funext k; rw [hr]

theorem ra_want {W : UWorld} {s : State} (h : RAOk W s) {k : Key} {c : CtChat} {v : Nat} (hco : W.ct.chatOf k = some c)
    (hra : c.readAll = some v) (hnh : CounterWorld.holdsReadAll s k v = false) : RANext W s := by
  have r := (CtQRun.single rfl (mac_wantReadAll h.core hco hra hnh) : CtQRun W.ct _)
  have hnc := step_noCommit' h.reach h.core (.readAll k v) trivial (fun _ _ h => by cases h)
  refine ⟨_, _, r, ⟨r.reachable h.reach, rfl, ⟨h.settled.pushes, h.settled.reads, h.settled.requests,
    fun t p hm => ?_, h.settled.inbox⟩⟩, Or.inr ⟨rfl, Or.inl ?_⟩⟩
  · rcases List.mem_append.mp hm with hm | hm
    · exact h.settled.commits t p hm
    · exact hnc _ hm t p rfl
  · have hrk : W.ct.readAllOf k = some v := by unfold CounterWorld.readAllOf; rw [hco]; exact hra
    exact onReadAll_mid s W.ct.keysL W.ct.readAllOf hrk (mem_keysL hco) hnh

theorem onCommitted_fr (s1 : State) (o1 : Op) (ag : List Key)
    (hk : reqIsFill o1.request = true ∨ reqIsReadAll o1.request = true) (hfill : reqIsFill o1.request = true → ag = []) :
    (s1.onCommitted (H := Token) o1 (.done ag [])) =
      ({ s1.drop o1.token with waiting := s1.waiting.filter fun w => !o1.request.slots.contains w.slot } : State).start := by
  obtain ⟨t, rq, fl, st⟩ := o1
  cases rq with
  | fill k lo hi =>
    have := hfill rfl
    subst this
    simp [State.onCommitted]
  | readAll k v => simp [State.onCommitted]
  | confirm keys => simp [reqIsFill, reqIsReadAll] at hk

theorem onCommitted_confirm (s1 : State) (o1 : Op) {keys : List Key} (hrq : o1.request = .confirm keys) (ag : List Key) :
    ∃ Y : State, Y.wanted = s1.wanted ∧
      Y.running = ({ s1.drop o1.token with waiting := s1.waiting.filter fun w => !o1.request.slots.contains w.slot } : State).running ∧
      Y.waiting = s1.waiting.filter (fun w => !o1.request.slots.contains w.slot) ∧
      (s1.onCommitted (H := Token) o1 (.done ag [])).state = (Y.start (H := Token)).state := by
  obtain ⟨t, rq, fl, st⟩ := o1
  simp only at hrq
  subst hrq
  simp only [State.onCommitted, State.reAskAll]
  obtain ⟨p1, p2, p3⟩ := reAskAll_parts (ag ++ ({ s1.drop t with waiting := s1.waiting.filter fun w => !(Request.confirm keys).slots.contains w.slot } : State).unsettled.filter keys.contains)
    (Stepped.none ((({ s1.drop t with waiting := s1.waiting.filter fun w => !(Request.confirm keys).slots.contains w.slot } : State) |> fun s2 => ({ s2 with unsettled := s2.unsettled.filter (!keys.contains ·) } : State)).endKeys []))
  exact ⟨_, p1, p2, p3, rfl⟩

theorem readAllOf_some {w : CounterWorld} {k : Key} {v : Nat} (h : w.readAllOf k = some v) :
    ∃ c, w.chatOf k = some c ∧ c.readAll = some v := by
  unfold CounterWorld.readAllOf at h
  cases hc : w.chatOf k with
  | none => rw [hc] at h; cases h
  | some c => rw [hc] at h; exact ⟨c, rfl, h⟩

/-- The cycle's world is settled. -/
theorem cycle_settled {W : CounterWorld} (hs : W.Settled) {ct' : CounterWorld} {i0 : Nat} {E : List (Effect Token)}
    (hfr : ChatFrame W ct') (hreq : ct'.requests = []) (heff : ct'.effects = W.effects.eraseIdx i0 ++ E)
    (hnc : ∀ e ∈ E, isComEff e = false) (hinb : ct'.inbox = W.inbox) : ct'.Settled := by
  refine ⟨by rw [hfr.pushes]; exact hs.pushes, fun c hc => ?_, hreq, fun t p hm => ?_, fun x hx => ?_⟩
  · have : c.pendingReads ∈ ct'.chats.map (·.pendingReads) := List.mem_map.mpr ⟨c, hc, rfl⟩
    rw [hfr.reads] at this
    obtain ⟨c0, hc0, he⟩ := List.mem_map.mp this
    rw [← he]; exact hs.reads c0 hc0
  · rw [heff] at hm
    rcases List.mem_append.mp hm with hm | hm
    · exact hs.commits t p (List.mem_of_mem_eraseIdx hm)
    · have := hnc _ hm; simp [isComEff] at this
  · rw [hinb] at hx; exact hs.inbox x hx

theorem ra_cycleFR {W : UWorld} {s : State} (h : RAOk W s) {o : Op} (ho : o ∈ s.running)
    (hk : reqIsFill o.request = true ∨ reqIsReadAll o.request = true) : RANext W s := by
  obtain ⟨ct', ag, i0, hi0, r, hcore, heff, hinb, htim, hreq, hans, hvis, hfr, htold, hchats, hag, hnc, hok⟩ :=
    ct_cycle h.reach h.core h.settled ho
  have facts := cycle_commit_facts h.reach h.core h.settled hag
  have hra : ∀ k, ct'.readAllOf k = ((cycX W.ct i0 o s).commitAnswer s.token o.token).readAllOf k := readAllOf_eq hchats
  have hkeys : ct'.keysL = W.ct.keysL := hfr.keys
  have hset := cycle_settled h.settled hfr hreq heff hnc hinb
  have hfill : reqIsFill o.request = true → ag = [] := by
    intro hf
    cases hrq : o.request with
    | fill k0 lo hi => rw [hrq] at facts; exact facts.1
    | _ => rw [hrq] at hf; simp [reqIsFill] at hf
  have ho1 : ({ o with token := s.token, stage := .committing } : Op) ∈ (s.advance o).running :=
    List.mem_map.mpr ⟨o, ho, by simp⟩
  have hoc := onCommitted_fr (s.advance o) { o with token := s.token, stage := .committing } ag hk hfill
  obtain ⟨a1, a2, a3, _, _, _⟩ := advance_measures s o W.ct.readAllOf
  obtain ⟨d1, d2, _, _, _, _, d7⟩ := drop_measures (s.advance o) { o with token := s.token, stage := .committing } ho1
    hok.base.nodup W.ct.readAllOf ((s.advance o).waiting.filter fun w => !o.request.slots.contains w.slot)
    List.filter_sublist
  have hst := start_mid_le ({ (s.advance o).drop s.token with waiting := (s.advance o).waiting.filter fun w => !o.request.slots.contains w.slot } : State) W.ct.keysL W.ct.readAllOf
  have hn1 := notHeld_le a3 W.ct.keysL W.ct.readAllOf
  refine ⟨ct', _, r, ⟨r.reachable h.reach, hcore, hset⟩, ?_⟩
  rw [hoc]
  dsimp only at d1 d2 d7 hst ⊢
  cases hrq : o.request with
  | confirm keys => rw [hrq] at hk; simp [reqIsFill, reqIsReadAll] at hk
  | fill k0 lo hi =>
    rw [hrq] at facts d1 d2 d7 hst
    obtain ⟨f1, f2, f3⟩ := facts
    have hraf : ct'.readAllOf = W.ct.readAllOf := by
      funext k
      rw [hra]
      by_cases hk0 : k = k0
      · subst hk0; exact f3
      · unfold CounterWorld.readAllOf; rw [f2 k hk0]
    refine Or.inr ⟨storedA_eq hkeys (fun k => by rw [hraf]), Or.inl ?_⟩
    rw [hkeys, hraf]
    have hn2 := notHeld_le' (s := s.advance o) (ra := W.ct.readAllOf)
      (fun k v _ hh => d7 k v hh (by simp)) W.ct.keysL
    simp only [reqIsFill, reqStale, Bool.toNat_true, Bool.toNat_false] at d1 d2
    unfold State.mid at hst ⊢
    rw [a1, a2] at *
    omega
  | readAll k0 v0 =>
    rw [hrq] at facts d1 d2 d7 hst
    obtain ⟨f1, f2, f3, f4, f5⟩ := facts
    by_cases hv : W.ct.readAllOf k0 = some v0
    · left
      have h4 := f4 hv
      obtain ⟨c0, hc0, _⟩ := readAllOf_some hv
      unfold CounterWorld.storedA
      rw [hkeys]
      apply countP_lt_of
      · intro k _ hk'
        by_cases hk0 : k = k0
        · subst hk0; rw [hra, h4] at hk'; cases hk'
        · rw [hra, (f2 k hk0).2] at hk'; exact hk'
      · exact ⟨k0, mem_keysL hc0, by rw [hv]; rfl, by rw [hra, h4]; rfl⟩
    · have hraf : ct'.readAllOf = W.ct.readAllOf := by
        funext k
        rw [hra]
        by_cases hk0 : k = k0
        · subst hk0; exact f5 hv
        · exact (f2 k hk0).2
      refine Or.inr ⟨storedA_eq hkeys (fun k => by rw [hraf]), Or.inl ?_⟩
      rw [hkeys, hraf]
      have hn2 := notHeld_le' (s := s.advance o) (ra := W.ct.readAllOf)
        (fun k v hkv hh => d7 k v hh (by
          intro he
          simp only [Request.readAll.injEq] at he
          obtain ⟨rfl, rfl⟩ := he
          exact hv hkv)) W.ct.keysL
      have hstale : reqStale W.ct.readAllOf (.readAll k0 v0) = true := by simp [reqStale, hv]
      simp only [hstale, reqIsFill, Bool.toNat_true, Bool.toNat_false] at d1 d2
      unfold State.mid at hst ⊢
      rw [a1, a2] at *
      omega

theorem nextRequest_of_readAll (s : State) {k : Key} {v : Nat} (hw : Want.readAll k v ∈ s.wanted)
    (hr : s.ready (.readAll k v) = true) : ∃ r, s.nextRequest = some r ∧ reqIsConfirm r = false := by
  unfold State.nextRequest
  split
  · exact ⟨_, rfl, rfl⟩
  · split
    · exact ⟨_, rfl, rfl⟩
    · rename_i hnone
      exfalso
      have hs : (s.wanted.find? fun w => w.isReadAll && s.ready w).isSome :=
        List.find?_isSome.mpr ⟨_, hw, by simp [Want.isReadAll, hr]⟩
      obtain ⟨w', hw'⟩ := Option.isSome_iff_exists.mp hs
      have hp := List.find?_some hw'
      simp only [Bool.and_eq_true] at hp
      cases w' with
      | readAll k' v' => exact hnone k' v' hw'
      | _ => simp [Want.isReadAll] at hp

theorem ready_of_sub {s t : State} (hb : ∀ y ∈ t.waiting, y ∈ s.waiting)
    (hr : ∀ o ∈ t.running, ∃ o' ∈ s.running, o'.request = o.request) {w : Want} (h : s.ready w = true) :
    t.ready w = true := by
  unfold State.ready State.backingOff State.busy at h ⊢
  simp only [Bool.and_eq_true, Bool.not_eq_true', List.any_eq_false] at h ⊢
  refine ⟨fun y hy => h.1 y (hb y hy), fun o ho => ?_⟩
  obtain ⟨o', ho', he⟩ := hr o ho
  rw [← he]; exact h.2 o' ho'

/-- The machine once a commit's end dropped its operation and the backoffs of its slots. -/
def dropW (s : State) (o : Op) : State :=
  { s.drop o.token with waiting := s.waiting.filter fun w => !o.request.slots.contains w.slot }

theorem ra_cycleC {W : UWorld} {s : State} (h : RAOk W s)
    (hnfr : ∀ o ∈ s.running, reqIsFill o.request = false ∧ reqIsReadAll o.request = false)
    {k : Key} {v : Nat} (hw : Want.readAll k v ∈ s.wanted) (hrdy : s.ready (.readAll k v) = true) : RANext W s := by
  have hok0 := ((ctLInv_always h.reach).on s h.core).1.ok
  obtain ⟨r0, hr0, _⟩ := nextRequest_of_readAll s hw hrdy
  have hlen : limit ≤ s.running.length := by
    apply Nat.le_of_not_lt; intro hlt; rw [hok0.sat hlt] at hr0; cases hr0
  obtain ⟨o, ho⟩ : ∃ o, o ∈ s.running := by
    cases hrun : s.running with
    | nil => rw [hrun] at hlen; simp [limit] at hlen
    | cons o _ => exact ⟨o, List.mem_cons_self⟩
  obtain ⟨keys, hrq⟩ : ∃ keys, o.request = .confirm keys := by
    obtain ⟨h1, h2⟩ := hnfr o ho
    cases hq : o.request with
    | confirm keys => exact ⟨keys, rfl⟩
    | fill _ _ _ => rw [hq] at h1; simp [reqIsFill] at h1
    | readAll _ _ => rw [hq] at h2; simp [reqIsReadAll] at h2
  obtain ⟨ct', ag, i0, hi0, r, hcore, heff, hinb, htim, hreq, hans, hvis, hfr, htold, hchats, hag, hnc, hok⟩ :=
    ct_cycle h.reach h.core h.settled ho
  have facts := cycle_commit_facts h.reach h.core h.settled hag
  rw [hrq] at facts
  obtain ⟨f1, _, _⟩ := facts
  have hraf : ct'.readAllOf = W.ct.readAllOf := by funext k'; rw [readAllOf_eq hchats, f1]
  have hkeys : ct'.keysL = W.ct.keysL := hfr.keys
  have hset := cycle_settled h.settled hfr hreq heff hnc hinb
  obtain ⟨o1, ho1d⟩ : ∃ o1 : Op, o1 = { o with token := s.token, stage := .committing } := ⟨_, rfl⟩
  have ho1 : o1 ∈ (s.advance o).running := by rw [ho1d]; exact List.mem_map.mpr ⟨o, ho, by simp⟩
  have ho1r : o1.request = .confirm keys := by rw [ho1d]; exact hrq
  have ho1t : o1.token = s.token := by rw [ho1d]
  rw [← ho1d] at hcore
  obtain ⟨Y, hYw, hYr, hYb, hYs⟩ := onCommitted_confirm (s.advance o) o1 ho1r ag
  obtain ⟨a1, a2, a3, a4, a5, a6⟩ := advance_measures s o W.ct.readAllOf
  obtain ⟨d1, d2, d3, d4, d5, d6, d7⟩ : (dropW (s.advance o) o1).fills + (reqIsFill o1.request).toNat ≤ (s.advance o).fills ∧
      (dropW (s.advance o) o1).staleRA W.ct.readAllOf + (reqStale W.ct.readAllOf o1.request).toNat ≤ (s.advance o).staleRA W.ct.readAllOf ∧
      (dropW (s.advance o) o1).cc + (reqIsConfirm o1.request).toNat ≤ (s.advance o).cc ∧
      (dropW (s.advance o) o1).bra ≤ (s.advance o).bra ∧ (dropW (s.advance o) o1).wanted = (s.advance o).wanted ∧
      (dropW (s.advance o) o1).running.length + 1 = (s.advance o).running.length ∧
      (∀ k v, CounterWorld.holdsReadAll (s.advance o) k v = true → o1.request ≠ .readAll k v →
        CounterWorld.holdsReadAll (dropW (s.advance o) o1) k v = true) :=
    drop_measures (s.advance o) o1 ho1 hok.base.nodup W.ct.readAllOf _ List.filter_sublist
  rw [ho1r] at d1 d2 d3 d7
  simp only [reqIsFill, reqStale, reqIsConfirm, Bool.toNat_false, Bool.toNat_true] at d1 d2 d3
  obtain ⟨m1, m2, m3, m4, m5, m6, m7⟩ := measures_congr (s := dropW (s.advance o) o1) (t := Y) (by rw [hYw]; rfl)
    hYr hYb W.ct.readAllOf W.ct.keysL
  have hrdy2 : (dropW (s.advance o) o1).ready (.readAll k v) = true := by
    apply ready_of_sub (s := s) _ _ hrdy
    · intro y hy; unfold dropW at hy; exact (List.mem_filter.mp hy).1
    · intro g hg
      unfold dropW State.drop at hg
      have hg1 := (List.mem_filter.mp hg).1
      simp only [State.advance, List.mem_map] at hg1
      obtain ⟨g0, hg0, he⟩ := hg1
      refine ⟨g0, hg0, ?_⟩
      rw [← he]; split <;> rfl
  have hw2 : Want.readAll k v ∈ (dropW (s.advance o) o1).wanted := hw
  have hadv : (s.advance o).running.length = s.running.length := by simp [State.advance]
  have hlenY : limit ≤ Y.running.length + 1 := by rw [m7]; omega
  have hnrY : ∀ r', Y.nextRequest = some r' → reqIsConfirm r' = false := by
    intro r' hr'
    rw [m4] at hr'
    obtain ⟨r2, hr2, hc2⟩ := nextRequest_of_readAll _ hw2 hrdy2
    rw [hr2] at hr'; cases hr'; exact hc2
  have hcc := start_cc_one Y hlenY hnrY
  obtain ⟨_, _, _, c4, _⟩ := startAll_measures W.ct.readAllOf Y.wanted.length Y
  have hmid := start_mid_le Y W.ct.keysL W.ct.readAllOf
  have hn2 := notHeld_le' (s := s.advance o) (ra := W.ct.readAllOf) (fun k' v' _ hh => d7 k' v' hh (by simp))
    W.ct.keysL
  have hn1 := notHeld_le a3 W.ct.keysL W.ct.readAllOf
  have hbra : (Y.start (H := Token)).state.bra = Y.bra := by unfold State.bra State.start; rw [c4]
  have hb1 : (s.advance o).bra = s.bra := by unfold State.bra; rw [a4]
  refine ⟨ct', _, r, ⟨r.reachable h.reach, hcore, hset⟩, Or.inr ⟨storedA_eq hkeys (fun k => by rw [hraf]), Or.inr ⟨?_, ?_⟩⟩⟩
  · rw [hkeys, hraf, hYs]
    unfold State.mid at hmid m1 ⊢
    omega
  · rw [hYs, hbra]
    omega

/-- The machine once a backoff timer readied its slots. -/
def backW (s : State) (t : Token) : State :=
  { s with waiting := s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w }

theorem ra_timer {W : UWorld} {s : State} (h : RAOk W s) {y : Waiting} {t : Token} (hy : y ∈ s.waiting)
    (hyt : y.timer = some t) (hys : isRAslot y.slot = true) : RANext W s := by
  obtain ⟨hf, _⟩ := (ctLInv_always h.reach).on s h.core
  have hon := hf.timers t (Or.inl ⟨y, hy, hyt⟩)
  obtain ⟨ct', r, hc', hch, hset⟩ := advance_timer h.reach h.core h.settled hon
  have hbo : s.onTimerFired (H := Token) t = (backW s t).start := onTimerFired_backoff s t hf.ok.base.apart hy hyt
  rw [hbo] at hc'
  obtain ⟨b1, b2, b3, b4, b5⟩ : (backW s t).mid W.ct.keysL W.ct.readAllOf = s.mid W.ct.keysL W.ct.readAllOf ∧
      (backW s t).bra + 1 ≤ s.bra ∧ (backW s t).cc = s.cc ∧ (backW s t).wanted = s.wanted ∧
      (backW s t).running = s.running := backoff_measures s t W.ct.readAllOf W.ct.keysL hy hyt hys
  obtain ⟨_, _, _, c4, c5⟩ := startAll_measures W.ct.readAllOf (backW s t).wanted.length (backW s t)
  have hmid := start_mid_le (backW s t) W.ct.keysL W.ct.readAllOf
  have hkeys : ct'.keysL = W.ct.keysL := by unfold CounterWorld.keysL; rw [hch]
  have hraf : ct'.readAllOf = W.ct.readAllOf := funext (readAllOf_eq hch)
  have hbra : ((backW s t).start (H := Token)).state.bra = (backW s t).bra := by
    unfold State.bra State.start; rw [c4]
  have hlen : (backW s t).running.length = s.running.length := by rw [b5]
  refine ⟨ct', _, r, ⟨r.reachable h.reach, hc', hset⟩, Or.inr ⟨storedA_eq hkeys (fun k => by rw [hraf]), Or.inr ⟨?_, ?_⟩⟩⟩
  · rw [hkeys, hraf, ← b1]; exact hmid
  · rw [hbra]
    unfold State.start
    have hmax : max (backW s t).running.length limit ≤ (backW s t).running.length + limit := by omega
    simp only [limit] at hmax c5
    omega

/-- While a read-all is stored, the directed run always has a step: feed a stored read-all the machine does not
hold; else cycle a fill or read-all running; else, a stored read-all ready, cycle a confirmation (the slots are full);
else carry a stored read-all's backoff timer to its delivery. -/
theorem ra_step {W : UWorld} {s : State} (h : RAOk W s) (hA : 0 < W.ct.storedA) : RANext W s := by
  by_cases c1 : ∃ k c v, W.ct.chatOf k = some c ∧ c.readAll = some v ∧ CounterWorld.holdsReadAll s k v = false
  · obtain ⟨k, c, v, hco, hra, hnh⟩ := c1; exact ra_want h hco hra hnh
  by_cases c2 : ∃ o ∈ s.running, reqIsFill o.request = true ∨ reqIsReadAll o.request = true
  · obtain ⟨o, ho, hk⟩ := c2; exact ra_cycleFR h ho hk
  have hnfr : ∀ o ∈ s.running, reqIsFill o.request = false ∧ reqIsReadAll o.request = false := by
    intro o ho
    cases h1 : reqIsFill o.request <;> cases h2 : reqIsReadAll o.request
    · exact ⟨rfl, rfl⟩
    all_goals exact (c2 ⟨o, ho, by simp [h1, h2]⟩).elim
  by_cases c3 : ∃ k v, W.ct.readAllOf k = some v ∧ Want.readAll k v ∈ s.wanted ∧ s.ready (.readAll k v) = true
  · obtain ⟨k, v, _, hw, hr⟩ := c3; exact ra_cycleC h hnfr hw hr
  obtain ⟨k, _, hks⟩ : ∃ k ∈ W.ct.keysL, (W.ct.readAllOf k).isSome = true := by
    unfold CounterWorld.storedA at hA
    exact List.countP_pos_iff.mp hA
  obtain ⟨v, hv⟩ := Option.isSome_iff_exists.mp hks
  obtain ⟨c, hco, hra⟩ := readAllOf_some hv
  have hheld : CounterWorld.holdsReadAll s k v = true := by
    cases hh : CounterWorld.holdsReadAll s k v
    · exact (c1 ⟨k, c, v, hco, hra, hh⟩).elim
    · rfl
  have hw : Want.readAll k v ∈ s.wanted := by
    unfold CounterWorld.holdsReadAll at hheld
    simp only [Bool.or_eq_true, List.contains_iff_mem, List.any_eq_true] at hheld
    rcases hheld with hw | ⟨o, ho, he⟩
    · exact hw
    · exfalso
      have := (hnfr o ho).2
      simp only [beq_iff_eq] at he
      rw [he] at this; simp [reqIsReadAll] at this
  have hnr : s.ready (.readAll k v) = false := by
    cases hr : s.ready (.readAll k v)
    · rfl
    · exact (c3 ⟨k, v, hv, hw, hr⟩).elim
  unfold State.ready at hnr
  simp only [Want.slot, Bool.and_eq_false_iff, Bool.not_eq_false'] at hnr
  rcases hnr with hbo | hbusy
  · unfold State.backingOff at hbo
    obtain ⟨y, hy, hyc⟩ := List.any_eq_true.mp hbo
    simp only [Bool.and_eq_true, beq_iff_eq] at hyc
    obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp hyc.2
    exact ra_timer h hy ht (by rw [hyc.1]; rfl)
  · exfalso
    unfold State.busy at hbusy
    obtain ⟨o, ho, hos⟩ := List.any_eq_true.mp hbusy
    have := hnfr o ho
    cases hq : o.request with
    | readAll _ _ => rw [hq] at this; simp [reqIsReadAll] at this
    | fill _ _ _ => rw [hq] at hos; simp [Request.slots, Request.wants, Want.slot] at hos
    | confirm keys => rw [hq] at hos; simp [Request.slots, Request.wants, Want.slot] at hos

/-! ### The rest of the run (stated) -/

/-- Phases 2 and 3: the host's feeds, then a drain of everything past its send. -/
theorem ct_settle {W : UWorld} (h : UReachable W) (hc : W.ct.core.isSome = true) :
    ∃ ct', CtQRun W.ct ct' ∧ ct'.core.isSome = true ∧ ct'.Settled := by
  obtain ⟨c1, r1, hc1, hp1, hr1⟩ := ct_feeds h hc
  have h1 := r1.reachable h
  obtain ⟨c2, r2, hc2, hs2⟩ := ct_drain h1 hc1 hp1 hr1
  exact ⟨c2, r1.trans r2, hc2, hs2⟩

/-- The stored read-alls committed. -/
theorem ct_readAll_phase {W : UWorld} (h : UReachable W) (hc : W.ct.core.isSome = true) (hs : W.ct.Settled) :
    ∃ ct', CtQRun W.ct ct' ∧ ct'.core.isSome = true ∧ ct'.Settled ∧ ∀ c ∈ ct'.chats, c.readAll = none := by
  obtain ⟨s, hs0⟩ := Option.isSome_iff_exists.mp hc
  suffices key : ∀ a m i, ∀ W' : UWorld, ∀ s', RAOk W' s' → W'.ct.storedA = a →
      s'.mid W'.ct.keysL W'.ct.readAllOf = m → 4 * s'.bra + s'.cc = i →
      ∃ ct', CtQRun W'.ct ct' ∧ ct'.core.isSome = true ∧ ct'.Settled ∧ ∀ c ∈ ct'.chats, c.readAll = none from
    key _ _ _ W s ⟨h, hs0, hs⟩ rfl rfl rfl
  intro a
  induction a using Nat.strongRecOn with
  | ind a iha =>
  intro m
  induction m using Nat.strongRecOn with
  | ind m ihm =>
  intro i
  induction i using Nat.strongRecOn with
  | ind i ihi =>
  intro W' s' hok ha hm hi
  by_cases hA : W'.ct.storedA = 0
  · refine ⟨W'.ct, .refl _, by rw [hok.core]; rfl, hok.settled, fun c hc => ?_⟩
    have hb := ctBase_always hok.reach
    have hco := CounterWorld.chatOf_of_mem hb.keys hc
    unfold CounterWorld.storedA at hA
    have := List.countP_eq_zero.mp hA c.key (mem_keysL hco)
    unfold CounterWorld.readAllOf at this
    rw [hco] at this
    simpa using this
  · obtain ⟨ct', s'', r, hok', hlt⟩ := ra_step hok (Nat.pos_of_ne_zero hA)
    rcases hlt with hlt | ⟨heq, hlt | ⟨hle, hlt⟩⟩
    · obtain ⟨c3, r3, h1, h2, h3⟩ := iha _ (ha ▸ hlt) _ _ { W' with ct := ct' } s'' hok' rfl rfl rfl
      exact ⟨c3, r.trans r3, h1, h2, h3⟩
    · obtain ⟨c3, r3, h1, h2, h3⟩ := ihm _ (hm ▸ hlt) _ { W' with ct := ct' } s'' hok' (heq.trans ha) rfl rfl
      exact ⟨c3, r.trans r3, h1, h2, h3⟩
    · by_cases hlt' : s''.mid ct'.keysL ct'.readAllOf < m
      · obtain ⟨c3, r3, h1, h2, h3⟩ := ihm _ hlt' _ { W' with ct := ct' } s'' hok' (heq.trans ha) rfl rfl
        exact ⟨c3, r.trans r3, h1, h2, h3⟩
      · obtain ⟨c3, r3, h1, h2, h3⟩ := ihi _ (hi ▸ hlt) { W' with ct := ct' } s'' hok' (heq.trans ha) (by dsimp only; omega) rfl
        exact ⟨c3, r.trans r3, h1, h2, h3⟩

/-- With no read-all stored, the potential's run to a quiet world with every shown key confirmed. -/
theorem ct_quiet_phase {W : UWorld} (h : UReachable W) (hc : W.ct.core.isSome = true) (hs : W.ct.Settled)
    (hra : ∀ c ∈ W.ct.chats, c.readAll = none) :
    ∃ ct', CtQRun W.ct ct' ∧ CountersQuiet ct' ∧
      ∀ c ∈ ct'.chats, c.key ∈ ct'.visible → ∃ i, c.index = some i ∧ i.confirmed = true := by
  obtain ⟨s, hs0⟩ := Option.isSome_iff_exists.mp hc
  have hg : GenOk W s := ⟨h, hs0, hs, fun k => by
    unfold CounterWorld.readAllOf
    cases hk : W.ct.chatOf k with
    | none => rfl
    | some c => exact hra c (CounterWorld.chatOf_mem hk).1⟩
  suffices key : ∀ n, ∀ W : UWorld, ∀ s, GenOk W s → phi W.ct s = n → ∃ ct', CtQRun W.ct ct' ∧ CountersQuiet ct' ∧
      ∀ c ∈ ct'.chats, c.key ∈ ct'.visible → ∃ i, c.index = some i ∧ i.confirmed = true from key _ W s hg rfl
  intro n
  induction n using Nat.strongRecOn with
  | ind n ih =>
    intro W s hg hn
    have go : GenNext W s → ∃ ct', CtQRun W.ct ct' ∧ CountersQuiet ct' ∧
        ∀ c ∈ ct'.chats, c.key ∈ ct'.visible → ∃ i, c.index = some i ∧ i.confirmed = true := by
      rintro ⟨ct', s', r, hg', hlt⟩
      obtain ⟨ct'', r', hq, hv⟩ := ih _ (hn ▸ hlt) { W with ct := ct' } s' hg' rfl
      exact ⟨ct'', r.trans r', hq, hv⟩
    by_cases h1 : ∃ (i : Nat) (t : Token) (ms : Nat), W.ct.effects[i]? = some (.startTimer t ms)
    · obtain ⟨i, t, ms, he⟩ := h1; exact go (gen_startTimer hg he)
    by_cases h2 : ∃ (i : Nat) (t : Token), W.ct.timers[i]? = some t
    · obtain ⟨i, t, ht⟩ := h2; exact go (gen_fire hg ht)
    by_cases h3 : ∃ (i : Nat) (t : Token), W.ct.inbox[i]? = some (.timerFired t)
    · obtain ⟨i, t, hx⟩ := h3; exact go (gen_deliver hg hx)
    by_cases h4 : ∃ k ∈ W.ct.visible, W.ct.statsEnabled k = true
    · obtain ⟨k, _, hk⟩ := h4; exact go (gen_stats hg hk)
    by_cases h5 : ∃ o, o ∈ s.running
    · obtain ⟨o, ho⟩ := h5; exact go (gen_cycle hg ho)
    obtain ⟨_, _, hinb⟩ := settled_facts hg.reach hg.core hg.settled
    refine ⟨W.ct, .refl _, gen_terminal hg ?_ ?_ ?_ ?_ ?_⟩
    · intro e he
      cases e with
      | startTimer t ms => obtain ⟨i, hi⟩ := mem_iff_idx he; exact absurd ⟨i, t, ms, hi⟩ h1
      | _ => rfl
    · cases ht : W.ct.timers with
      | nil => rfl
      | cons t ts => exact absurd ⟨0, t, by rw [ht]; rfl⟩ h2
    · apply List.eq_nil_iff_forall_not_mem.mpr
      intro x hx
      obtain ⟨t, rfl⟩ := hinb x hx
      obtain ⟨i, hi⟩ := mem_iff_idx hx
      exact h3 ⟨i, t, hi⟩
    · intro k hk
      cases hse : W.ct.statsEnabled k with
      | false => rfl
      | true => exact absurd ⟨k, hk, hse⟩ h4
    · apply List.eq_nil_iff_forall_not_mem.mpr
      intro o ho; exact h5 ⟨o, ho⟩

/-! ### The theorem -/

/-- The counters' liveness: from every reachable world, quiescent steps reach one where the account and every channel
are synced (M3), nothing of the counters' is in flight or pending, and every shown key has an index and is
confirmed. -/
theorem counters_visible_confirmed_run {w : UWorld} (h : UReachable w) :
    ∃ w', UQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      CountersQuiet w'.ct ∧ ∀ c ∈ w'.ct.chats, c.key ∈ w'.ct.visible → ∃ i, c.index = some i ∧ i.confirmed = true := by
  obtain ⟨W1, r1, hc1, hsync⟩ := ct_main_phase h
  have h1 := r1.reachable h
  obtain ⟨c2, r2, hc2, hs2⟩ := ct_settle h1 hc1
  have h2 := r2.reachable h1
  obtain ⟨c3, r3, hc3, hs3, hra3⟩ := ct_readAll_phase h2 hc2 hs2
  have h3 := r3.reachable h2
  obtain ⟨c4, r4, hq4, hv4⟩ := ct_quiet_phase h3 hc3 hs3 hra3
  refine ⟨{ W1 with ct := c4 }, r1.trans (r2.lift.trans (r3.lift.trans r4.lift)), ?_, ?_, hq4, hv4⟩
  · exact (hsync { W1 with ct := c4 } rfl).1
  · exact (hsync { W1 with ct := c4 } rfl).2

end Model

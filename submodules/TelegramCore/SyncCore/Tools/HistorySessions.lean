import Model.HistoryWorld
import Model.HoleStoreRun
import Model.Run

/-! A copy of the history world's seeded sessions (`Model/Tests/HistoryWorldTests.lean`: its chats and start, its quiesce,
the liveness measure, `sessionSpaces`, `randomChoice`, `randomStep`, `emptyChannelStart`) without its `#guard`s, for the
native runner (`Tools/HistorySpacesRun.lean`): importing the tests module compiles its guards' sessions, more than 20
minutes under lake. Keep it the tests' copy: a change there is made here too. -/

open SyncCore SyncCore.History Model

namespace Tools.HistorySessions
def chats : List HChat := [{ peer := 1, server := [1, 2, 3, 5, 8], reconciles := false },
  { peer := 2, server := [2, 4, 6], reconciles := true }]

def start : HistoryWorld := ({ chats, nextId := 10, stores := [] } : HistoryWorld).launched

def quiescentChoice? (w : HistoryWorld) : Option HChoice :=
  let candidates := [HChoice.unwant, HChoice.unlink] ++ w.chats.map (HChoice.deliverOwed ·.peer 0) ++
    w.viewing.map (fun v => HChoice.want v.1 v.2) ++ w.viewing.map (fun v => HChoice.validate v.1 v.2) ++
    (List.range w.inbox.length).map .deliver ++
    (List.range w.effects.length).map .perform ++ (List.range w.requests.length).map .answer ++
    (List.range w.confirms.length).map .confirmAnswer ++ (List.range w.timers.length).map .fire
  candidates.find? fun c => (w.next c).isSome

def quiesce : Nat → HistoryWorld → HistoryWorld
  | 0, w => w
  | n + 1, w =>
    match quiescentChoice? w with
    | some c => quiesce n ((w.next c).getD w)
    | none => w

def go (w : HistoryWorld) : List HChoice → HistoryWorld
  | [] => w
  | c :: cs => go ((w.next c).getD w) cs

/-- How many ids lie under some hole of `holes` (the proof's `holeCount`, from the ranges' union). -/
def coveredB (holes : List (Nat × Nat)) : Nat :=
  let sorted := (holes.filter fun h => h.1 ≤ h.2).mergeSort fun a b => a.1 ≤ b.1
  let r := sorted.foldl (fun (acc : Nat × Option (Nat × Nat)) h =>
    match acc.2 with
    | none => (acc.1, some h)
    | some (lo, hi) => if h.1 ≤ hi + 1 then (acc.1, some (lo, max hi h.2)) else (acc.1 + (hi + 1 - lo), some h))
    (0, none)
  r.1 + match r.2 with | some (lo, hi) => hi + 1 - lo | none => 0


def liveMeasure (w : HistoryWorld) : Nat × Nat × Nat × Nat × Nat :=
  ((w.requests.filter fun q => q.2.2.2 != w.gaps).length + (w.answered.filter fun r => r.gaps != w.gaps).length,
   (w.chats.filter fun c => !(w.store c.peer).behind.isEmpty).length,
   (w.chats.map fun c => (c.server.filter fun i => !(w.store c.peer).stored.contains i).length).sum,
   (w.viewing.map fun v => w.nextId - (w.store v.1).anchor).sum,
   (w.viewing.map fun v => coveredB ((w.store v.1).holesIn v.2)).sum)

def measureLt (a b : Nat × Nat × Nat × Nat × Nat) : Bool :=
  a.1 < b.1 || (a.1 == b.1 && (a.2.1 < b.2.1 || (a.2.1 == b.2.1 && (a.2.2.1 < b.2.2.1 ||
    (a.2.2.1 == b.2.2.1 && (a.2.2.2.1 < b.2.2.2.1 || (a.2.2.2.1 == b.2.2.2.1 && a.2.2.2.2 < b.2.2.2.2)))))))

/-- Whether `c` is a fill commit that must lower the measure: applied, not a revalidation's, on a viewed space that
proves what it proved when the fill went out, its closed range meeting a hole of the space. -/
def progressCommitAt (w : HistoryWorld) (c : HChoice) : Bool :=
  match c with
  | .perform i =>
    match w.effects[i]? with
    | some (.commit _ plan) =>
      match plan.content.bind w.record? with
      | some r =>
        let s := w.store r.entry.key.peer
        let sp := r.entry.sp
        w.viewing.contains (r.entry.key.peer, sp) && !r.entry.shape.validates && r.newest == s.provenIn w.spacesOf sp &&
          (s.holesIn sp).any (fun h => h.1 ≤ plan.closed.2 && plan.closed.1 ≤ h.2 && h.1 ≤ h.2) &&
          (if r.gaps != w.gaps then w.staleCloseOk r plan.closed else w.closeOk r plan.closed)
      | none => false
    | _ => false
  | _ => false

/-- Whether the step `c` takes `w` to `w'` within the measure: a quiescent step does not raise it, and a progress commit
lowers it. -/
def measuredStep (w w' : HistoryWorld) (c : HChoice) : Bool :=
  let m := liveMeasure w
  let m' := liveMeasure w'
  !c.quiescent || (if progressCommitAt w c then measureLt m' m else m' == m || measureLt m' m)

/-- `quiesce`, checking every step's measure. -/
def quiesceChecked : Nat → HistoryWorld → Bool × HistoryWorld
  | 0, w => (true, w)
  | n + 1, w =>
    match quiescentChoice? w with
    | some c =>
      let w' := (w.next c).getD w
      if measuredStep w w' c then quiesceChecked n w' else (false, w')
    | none => (true, w)


/-- The session's spaces (Task 3): two threads and two tags, by the id's residues, most ids in a thread and a tag. -/
def sessionSpaces : List (Nat × MsgSpaces) :=
  (List.range 90).filterMap fun i =>
    let ms : MsgSpaces := { thread := if i % 2 == 0 then some 5 else if i % 3 == 0 then some 7 else none,
                            tags := (if i % 2 == 1 then [1] else []) ++ (if i % 3 == 0 then [2] else []) }
    if ms == ({} : MsgSpaces) then none else some (i, ms)

/-- The spaces a session views and links. -/
def sessionViews : List Space := [Space.main, (none, 1), (none, 2), (some 5, 0), (some 7, 0)]

/-- One random step's move: the kill and the launch, a drain (the host settles what it can: quiescent moves only, so
filled chats meet the other moves), or a choice; `sp` a space of the session's. -/
def randomChoice (w : HistoryWorld) (kind n peer lo : Nat) (sp : Space) : Option HChoice :=
  match kind with
  -- A push of one message, or of two or four as one batch.
  | 2 => some (if n % 2 == 0 then .newMessage peer else .newMessages peer n)
  | 3 => some (.delete peer ((w.serverIds peer).getD n 0))
  | 4 => some (.gap peer lo (lo + n + 1) ((w.serverIds peer).filter fun i => lo ≤ i && i ≤ lo + n + 1 && i % 2 == 0))
  -- A view opened or closed; one draw in four a read of a thread's tag space instead, which seeds it (lazy seeding).
  | 5 => if n == 3 then some (.seed peer (some (if lo % 2 == 0 then 5 else 7), if lo % 3 == 0 then 2 else 1))
    else some (if w.viewing.contains (peer, sp) then .viewOff peer sp else .viewOn peer sp)
  | 6 => some (.answer n)
  | 7 => some (.fail n)
  | 8 => some (.confirmAnswer n)
  | 9 => some (.confirmFail n)
  | 10 | 11 => some (.perform n)
  | 12 | 13 => some (.deliver n)
  | 14 => some (.fire n)
  | 15 => some (.want peer sp)
  -- A gap at the chat's newest ids, where pages are in flight: it drops the newest.
  | 16 => (w.serverIds peer).getLast?.map fun top => .gap peer (top - min top n) top [top]
  | 17 => some .unwant
  | 18 => some (.validate peer sp)
  | 19 => some .unvalidate
  | 20 => some (.missed peer)
  | 21 => some (.foreignWrite peer ((w.serverIds peer).getD ((w.serverIds peer).length - 1 - n) 0))
  -- A page of the difference: the lowest one to three owed ids, one batch.
  | 22 => some (.deliverOwed peer (n % 3))
  -- A link (a comment link, the thread opener) around one of the space's ids, and its want withdrawn.
  | 24 => some (.link peer sp ((w.serverIn peer sp).getD ((w.serverIn peer sp).length - 1 - n) 0))
  | 25 => some .unlink
  | 29 => some (.dialogTop peer (n % 2 == 0))
  -- The account reset. On confirming chat 2: its own write (`tooLong`), or with an answer older than the store, its top
  -- one of the newest server ids (applies only where every server id above it is stored or owed) or none. On channel 1:
  -- the channel's too-long answer, or each way the reset meets the channel, its top one of the newest server ids
  -- (applies only where the way's condition holds).
  | 26 => if n == 3 then
        if lo % 2 == 0 then
          some (.resetPast peer ((w.serverIds peer).getD ((w.serverIds peer).length - 1 - (lo / 2) % 3) 0))
        else some (.resetPastNoTop peer)
      else if n == 0 then
        let top := (w.serverIds peer).getD
          ((w.serverIds peer).length - 1 - ((sessionViews.findIdx? (· == sp)).getD 0) % 3) 0
        -- With every server id owed (`dropAnchor`'s condition), half the draws take that way.
        if lo % 2 == 0 && (w.serverIds peer).all (w.store peer).behind.contains then some (.channelReset peer .dropAnchor)
        else some (.channelReset peer (match lo % 6 with
          | 0 => .unlisted | 1 => .past top | 2 => .atAnswer top | 3 => .ahead top | 4 => .fresh top | _ => .dropAnchor))
      else some (.tooLong peer ((w.serverIds peer).filter fun i => i % 3 == n))
  | _ => some (.tooLong peer ((w.serverIds peer).filter fun i => i % 3 == n))

/-- The machine's quiescent steps but the channel's difference and the withdrawals (`deliverOwed`, `unlink`,
`unwant`): the fills run while the chat still owes ids. -/
def quiescentNoOwed? (w : HistoryWorld) : Option HChoice :=
  let candidates := w.viewing.map (fun v => HChoice.want v.1 v.2) ++ (List.range w.inbox.length).map .deliver ++
    (List.range w.effects.length).map .perform ++ (List.range w.requests.length).map .answer ++
    (List.range w.confirms.length).map .confirmAnswer ++ (List.range w.timers.length).map .fire
  candidates.find? fun c => (w.next c).isSome

/-- The view world's steps over `cs`, the enabled ones taken, every open view's G after each. -/
def vgoChecked : List HChoice → HViewWorld → Bool × HViewWorld
  | [], w => (true, w)
  | c :: cs, w =>
    match w.next c with
    | some w' => if w'.viewsOkB then vgoChecked cs w' else (false, w')
    | none => vgoChecked cs w

/-- `quiesceChecked` on the view world: every step's measure and every open view's G. -/
def vquiesceChecked : Nat → HViewWorld → Bool × HViewWorld
  | 0, w => (true, w)
  | n + 1, w =>
    match quiescentChoice? w.h with
    | some c =>
      let w' := (w.next c).getD w
      if measuredStep w.h w'.h c && w'.viewsOkB then vquiesceChecked n w' else (false, w')
    | none => (true, w)

/-- `quiescentNoOwed?` for up to `n` steps on the view world, checking every step's measure and every open view's G. -/
def drainNoOwed : Nat → HViewWorld → Bool × HViewWorld
  | 0, w => (true, w)
  | n + 1, w =>
    match quiescentNoOwed? w.h with
    | some c =>
      let w' := (w.next c).getD w
      if measuredStep w.h w'.h c && w'.viewsOkB then drainNoOwed n w' else (false, w')
    | none => (true, w)

/-- One random step of the view world, and whether it kept the liveness measure (every quiescent step it takes) and
every open view's G (after every step it takes). -/
def randomStep (w : HViewWorld) (r : Rng) : HViewWorld × Rng × Bool :=
  let kind := r.below 30
  let pick := kind.rng.below 4
  let n := pick.value
  let peer := n % 2 + 1
  let span := pick.rng.below 9
  let lo := span.value + 1
  let space := span.rng.below 5
  let sp := sessionViews.getD space.value Space.main
  match kind.value with
  | 0 => ({ w with h := w.h.killed }, space.rng, true)
  | 1 => (if w.h.core.isNone then { w with h := w.h.launched } else w, space.rng, true)
  | 23 => let (ok, w') := vquiesceChecked 40 w; (w', space.rng, ok)
  -- A burst (Task 3): the channel misses `n + 2` messages, then another writer stores the newest of them, above the
  -- others in whatever spaces they share (every id but a few lies in a thread and a tag).
  | 27 =>
    let (ok, w') :=
      vgoChecked ((List.replicate (n + 2) (HChoice.missed peer)) ++ [.foreignWrite peer (w.h.nextId + n + 1)]) w
    (w', space.rng, ok)
  -- A link burst (Task 3): the channel misses `n + 3` messages, a link opens around the newest of the space's, and the
  -- machine fills before the channel's difference comes (its page lands above owed ids; a main page may reach the top).
  | 28 =>
    let (ok1, w1) := vgoChecked (List.replicate (n + 3) (HChoice.missed peer)) w
    match (w1.h.serverIn peer sp).getLast? with
    | some top =>
      let (ok2, w2) := vgoChecked [.link peer sp top] w1
      let (ok3, w') := drainNoOwed 40 w2
      (w', space.rng, ok1 && ok2 && ok3)
    | none => (w1, space.rng, ok1)
  | k =>
    match (randomChoice w.h k n peer lo sp).bind fun c => (w.next c).map (c, ·) with
    | some (c, w') => (w', space.rng, measuredStep w.h w'.h c && w'.viewsOkB)
    | none => (w, space.rng, true)

/-- A channel the server made nothing in before the session (Task 2): what it makes while behind is owed, so its account
reset with no top (`dropAnchor`, every server id owed) applies until the channel's difference delivers it. -/
def emptyChannelStart : HistoryWorld :=
  { ({ chats := [{ peer := 1, server := [], reconciles := false }, { peer := 2, server := [2, 4, 6], reconciles := true }],
       nextId := 10, stores := [] } : HistoryWorld).launched with spaces := sessionSpaces }


end Tools.HistorySessions

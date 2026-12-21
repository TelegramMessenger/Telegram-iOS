import SyncCore.Writes.Types
import SyncCore.History.Boundary
import SyncCore.Index.Anchor

/-!
A fill's commit as a linked write (phase C4b.1, Task 6): the guard `syncCoreHistoryCommit` and `historyFillStore`'s
writes, over what the commit reads of its page's record and the store (`FillCommitView`). `writeFill` decides whether the
commit writes (`closeOk`; a page sent before a gap, `staleOk`) and returns its steps: the page stored as a fill of its
space, the confirmation's deletions (a stale page's ids left unverified instead), the close with a channel thread's mark,
a confirming chat's re-holes (what a partial close leaves of the filled range, and the ids written again while the
confirmation was in flight), and a channel's fill-to-top raise. Proved against the model's commit in
`Proofs/Writes/Fill.lean`.
-/

namespace SyncCore.Writes

open SyncCore.Index (Space)
open SyncCore.History (topId int32Max listMax)

/-- What a fill's commit reads (its page's record, the gap epoch, the chat). -/
structure FillCommitView where
  /-- A gap was written since the request went out (the epoch moved, or a hole was added inside the range). -/
  gapMoved : Bool
  /-- The gap invalidated the page (a channel's `invalidatedPts` moved past it or since its send; a live location's page
  never is: `syncCoreHistoryStaleCommitAllowed`). The world's gaps always do. -/
  invalidated : Bool
  /-- The record is the host's own (its shape asks a page and its bounds are the shape's): the Swift host's always is. -/
  shapeOk : Bool
  /-- What the page justifies closing (`filledRange`). -/
  filled : Nat × Nat
  /-- The chat's fills confirm (a private chat or a basic group). -/
  reconciles : Bool
  /-- The stored ids the host read inside the window (`candidates`), none when it read none. -/
  cands : Option (List Nat)
  /-- The candidates the confirmation asked. -/
  batch : List Nat
  /-- A confirmation was answered. -/
  confirmed : Bool
  /-- The answer's ids. -/
  answer : List Nat
  /-- The store's next id when the page was answered (a stale page closes only below it). -/
  next : Nat
  /-- The fill's space. -/
  sp : Space
  /-- The answer's ids not deleted since (D2): what the commit stores. -/
  page : List Nat
  /-- What the confirmation found gone. -/
  gone : List Nat
  /-- The newest id the fill's space proved when the request went out (I-2). -/
  newestAtSend : Nat
  /-- Candidates answered as gone but written again while the confirmation was in flight (kept stored, holed again). -/
  reopened : List Nat
  deriving DecidableEq, Repr, Inhabited

/-- What a commit does. -/
inductive FillOutcome where
  /-- Its page does not justify the plan's range: nothing written. -/
  | guarded
  /-- A gap since it was sent: nothing written, asked again after the backoff. -/
  | raced
  /-- A gap since it was sent, but a channel's page closes below what existed then: written, its ids unverified. -/
  | stale (steps : List WriteStep)
  | applied (steps : List WriteStep)
  deriving DecidableEq, Repr, Inhabited

/-- The range starts at or below the answer, unless the chat confirms (`syncCoreHistoryClosesFromAnswer`). -/
def fromAnswer (v : FillCommitView) (closed : Nat × Nat) : Bool := v.reconciles || v.answer.all (closed.1 ≤ ·)

/-- The host's guard on a plan's range: inside what the page justifies, a range of the host's ids, from the answer; on a
confirming chat every candidate inside it confirmed. -/
def closeOk (v : FillCommitView) (closed : Nat × Nat) : Bool :=
  v.shapeOk && v.filled.1 ≤ closed.1 && closed.2 ≤ v.filled.2 &&
    (!v.reconciles ||
      match v.cands with
      | some cs => cs.all fun x => !(closed.1 ≤ x && x ≤ closed.2) || (v.batch.contains x && v.confirmed)
      | none => false) &&
    closed.1 ≤ closed.2 && fromAnswer v closed && closed.2 ≤ int32Max

/-- The host's guard on a page sent before a gap: a channel's, inside what it justifies, below the next id when it was
answered, from the answer. -/
def staleOk (v : FillCommitView) (closed : Nat × Nat) : Bool :=
  !v.reconciles && v.invalidated && v.shapeOk && v.filled.1 ≤ closed.1 && closed.2 ≤ v.filled.2 && closed.1 ≤ closed.2 &&
    closed.2 < v.next && fromAnswer v closed

/-- A channel's main fill whose page justifies a range up to the top raises the anchor to its newest stored id. -/
def topSteps (v : FillCommitView) : List WriteStep :=
  if !v.reconciles && v.sp == ⟨0, 0, 0⟩ && v.filled.2 == topId then
    (listMax v.page).toList.map WriteStep.raiseOverMainHoles
  else []

/-- A confirming chat's re-holes after its close: what a partial close leaves of the filled range, and each reopened id
inside the close. -/
def reholeSteps (v : FillCommitView) (closed : Nat × Nat) : List WriteStep :=
  ((if v.reconciles then
      (if v.filled.1 < closed.1 then [L1Call.addHole v.sp (max 1 v.filled.1) (min topId (closed.1 - 1))] else []) ++
        (if closed.2 < v.filled.2 then [L1Call.addHole v.sp (closed.2 + 1) (min topId v.filled.2)] else [])
    else []) ++
    v.reopened.filterMap fun i =>
      if closed.1 ≤ i && i ≤ closed.2 && 1 ≤ i && i ≤ topId then some (L1Call.addHole v.sp i i) else none).map
    WriteStep.call

/-- A stale page's commit: the page stored, its ids left unverified, the close, the fill to the top. -/
def staleSteps (v : FillCommitView) (closed : Nat × Nat) : List WriteStep :=
  [WriteStep.call (.storeFill v.sp v.page closed), .call (.markUnverified v.page),
    .closeFill v.sp v.answer closed v.newestAtSend (!v.reconciles)] ++ topSteps v

/-- A commit: the page stored, the confirmation's deletions, the close, a confirming chat's re-holes, the fill to the
top. The old path's fill (`Holes.swift`, which has no guard: §4.6 of the proved store's design) writes these whatever
the guard would say (`Host.writesFillUnguarded`). -/
def appliedSteps (v : FillCommitView) (closed : Nat × Nat) : List WriteStep :=
  [WriteStep.call (.storeFill v.sp v.page closed), .call (.deleteIds v.gone),
    .closeFill v.sp v.answer closed v.newestAtSend (!v.reconciles)] ++ reholeSteps v closed ++ topSteps v

/-- A fill's commit. -/
def writeFill (v : FillCommitView) (closed : Nat × Nat) : FillOutcome :=
  if v.gapMoved then
    if staleOk v closed then .stale (staleSteps v closed) else .raced
  else if closeOk v closed then .applied (appliedSteps v closed)
  else .guarded

/-! ### The steps that read the store where the host reads it

`closeFill` and `raiseOverMainHoles` read the store when they run, as `historyFillStore` does today: the close after the
page is stored (the newest id the space proves then, and its holes in I-2's window), the raise after the close (the
anchor, and the main holes it passes). Each expands there into index moves (`expandClose`, `expandRaise`), proved to
write what the step's model write does up to the covered ids (`Proofs/Writes/Expand.lean`). -/

/-- What a fill's close reads when it runs (`historyFillHolesKeptBelowNewerStore`): the newest id its space proves
(`historyFillSpaceProvenTop`), and the space's holes inside I-2's window (`getHoles`), read only when there is one. -/
structure CloseView where
  proven : Nat
  keptHoles : List (Nat × Nat)
  deriving DecidableEq, Repr, Inhabited

/-- I-2's window: the part of the closed range between the answer's newest id and an id the space proves since the send. -/
def keptWindow (proven : Nat) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) : Option (Nat × Nat) :=
  let t := (listMax answer).getD (closed.1 - 1)
  let lo := max (t + 1) closed.1
  let hi := min (proven - 1) closed.2
  if n₀ < proven && t + 1 < proven && lo ≤ hi then some (lo, hi) else none

/-- What the close takes: the closed range but the space's holes in I-2's window. -/
def closeParts (v : CloseView) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) : List (Nat × Nat) :=
  SyncCore.Index.notCovered (if (keptWindow v.proven answer closed n₀).isSome then v.keptHoles else []) closed.1 closed.2

/-- A fill's close (`historyFillStore`, a `.direct` fill): `closeHistoryRange` of each part it takes, then a channel
thread's fill mark raised over them (`raiseHistoryThreadFillMark`, a thread's own space only). -/
def expandClose (v : CloseView) (sp : Space) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) (channel : Bool) :
    List L1Call :=
  let parts := closeParts v answer closed n₀
  parts.map (fun p => L1Call.closeRange sp p.1 p.2) ++
    (if channel && sp.thread != 0 && sp.tag == 0 && sp.custom == 0 then
      (listMax answer).toList.map fun top => L1Call.raiseMark sp.thread parts top
    else [])

/-- The comments opener's close (`ReplyThreadHistory.swift`: `replyThreadCloseFilledHoles`, and the old path's close
after a `.threadFromChannel` fill), its parts in a thread's space: each part closed (`closeHistoryRange`), then a channel
thread's fill mark raised over them (`raiseHistoryThreadFillMark`). One part, with no hole kept below a newer id, is a
fill's close (`expandClose`; `Proofs/Writes/Runs.lean`, `writeThreadClose_same`). -/
def writeThreadClose (sp : Space) (parts : List (Nat × Nat)) (answer : List Nat) (channel : Bool) : List L1Call :=
  parts.map (fun p => L1Call.closeRange sp p.1 p.2) ++
    (if channel then (listMax answer).toList.map fun top => L1Call.raiseMark sp.thread parts top else [])

/-- What the fill-to-top raise reads when it runs (`raiseHistoryAnchorOverMainHoles`): the anchor, and the main
history's holes between it and the raise's target (`getHoles`), read only when the anchor is below it. -/
structure RaiseView where
  anchor : Option Nat
  passed : List (Nat × Nat)
  deriving DecidableEq, Repr, Inhabited

/-- The fill-to-top raise to `n`: each main hole it passes in every space (`addHoleInEverySpace`), then the anchor
(`raiseHistoryAnchor`: nothing when the anchor is at or above `n`). -/
def expandRaise (v : RaiseView) (n : Nat) : List L1Call :=
  match v.anchor with
  | some a => if n ≤ a then [] else
      (if a + 1 ≤ n then v.passed.map fun p => L1Call.addHoleEverywhere p.1 p.2 else []) ++ [L1Call.setAnchor n]
  | none => (if 1 ≤ n then v.passed.map fun p => L1Call.addHoleEverywhere p.1 p.2 else []) ++ [L1Call.setAnchor n]

end SyncCore.Writes

import SyncCore.Writes.Top
import SyncCore.Writes.Fill
import SyncCore.Writes.Reset
import SyncCore.Writes.Prev
import SyncCore.Index.Host

/-!
The history writes as TelegramCore calls them (phase C4b.1, Task 7), for the bindings (`Bindings/Spec.lean`). The
bindings carry no pairs, so a range crosses as an `IdRange` and the calls and steps as `Call` and `Step`, each the
write's own `L1Call` and `WriteStep` with its ranges so (`Call.ofCall`, `Step.ofStep`: field by field, nothing else).
A fill's view crosses as a `FillRead`, its candidates' absence as a flag.
-/

namespace SyncCore.Writes

open SyncCore.Index (Space IdRange)

/-- An `L1Call` as it crosses the bindings. -/
inductive Call where
  | storeUpper (ids : List Nat)
  | addHole (sp : Space) (lo hi : Nat)
  | addHoleEverywhere (lo hi : Nat)
  | setAnchor (a : Nat)
  | storeFill (sp : Space) (page : List Nat) (closed : IdRange)
  | deleteIds (ids : List Nat)
  | markUnverified (ids : List Nat)
  | closeRange (sp : Space) (lo hi : Nat)
  | raiseMark (thread : Nat) (closed : List IdRange) (top : Nat)
  | storeRandom (ids : List Nat)
  | deleteAsReceived (ids : List Nat)
  | dropAnchor
  | markUnverifiedAll
  deriving DecidableEq, Repr, Inhabited

/-- A `WriteStep` as it crosses the bindings: a close and a raise the host expands where they run (`writesCloseSteps`,
`writesRaiseSteps`). -/
inductive Step where
  | call (c : Call)
  | closeFill (sp : Space) (answer : List Nat) (closed : IdRange) (newestAtSend : Nat) (channel : Bool)
  | raiseOverMainHoles (n : Nat)
  deriving DecidableEq, Repr, Inhabited

/-- A `FillOutcome` as it crosses the bindings. -/
inductive Outcome where
  | guarded
  | raced
  | stale (steps : List Step)
  | applied (steps : List Step)
  deriving DecidableEq, Repr, Inhabited

def toRange (p : Nat × Nat) : IdRange := { lo := p.1, hi := p.2 }

def Call.ofCall : L1Call → Call
  | .storeUpper ids => .storeUpper ids
  | .addHole sp lo hi => .addHole sp lo hi
  | .addHoleEverywhere lo hi => .addHoleEverywhere lo hi
  | .setAnchor a => .setAnchor a
  | .storeFill sp page closed => .storeFill sp page (toRange closed)
  | .deleteIds ids => .deleteIds ids
  | .markUnverified ids => .markUnverified ids
  | .closeRange sp lo hi => .closeRange sp lo hi
  | .raiseMark th closed top => .raiseMark th (closed.map toRange) top
  | .storeRandom ids => .storeRandom ids
  | .deleteAsReceived ids => .deleteAsReceived ids
  | .dropAnchor => .dropAnchor
  | .markUnverifiedAll => .markUnverifiedAll

def Step.ofStep : WriteStep → Step
  | .call c => .call (.ofCall c)
  | .closeFill sp answer closed n₀ channel => .closeFill sp answer (toRange closed) n₀ channel
  | .raiseOverMainHoles n => .raiseOverMainHoles n

def Outcome.ofOutcome : FillOutcome → Outcome
  | .guarded => .guarded
  | .raced => .raced
  | .stale steps => .stale (steps.map Step.ofStep)
  | .applied steps => .applied (steps.map Step.ofStep)

/-- A fill's commit view as TelegramCore builds it (`FillCommitView`, the candidates' absence as `candsRead`). -/
structure FillRead where
  gapMoved : Bool
  invalidated : Bool
  shapeOk : Bool
  filled : IdRange
  reconciles : Bool
  candsRead : Bool
  cands : List Nat
  batch : List Nat
  confirmed : Bool
  answer : List Nat
  next : Nat
  sp : Space
  page : List Nat
  gone : List Nat
  newestAtSend : Nat
  reopened : List Nat
  deriving DecidableEq, Repr, Inhabited

def FillRead.view (r : FillRead) : FillCommitView :=
  { gapMoved := r.gapMoved, invalidated := r.invalidated, shapeOk := r.shapeOk, filled := r.filled.pair,
    reconciles := r.reconciles, cands := if r.candsRead then some r.cands else none, batch := r.batch,
    confirmed := r.confirmed, answer := r.answer, next := r.next, sp := r.sp, page := r.page, gone := r.gone,
    newestAtSend := r.newestAtSend, reopened := r.reopened }

/-- What a fill's close reads where it runs (`CloseView`, its kept holes as `IdRange`s). -/
structure CloseRead where
  proven : Nat
  keptHoles : List IdRange
  deriving DecidableEq, Repr, Inhabited

/-- What the fill-to-top raise reads where it runs (`RaiseView`). -/
structure RaiseRead where
  anchor : Option Nat
  passed : List IdRange
  deriving DecidableEq, Repr, Inhabited

/-- The account reset's write of one chat as it crosses the bindings (`ResetWrite`, its passes apart). -/
structure ResetCalls where
  holes : Array Call
  tops : Array Call
  tail : Array Call
  anchor : Array Call
  close : Array Call
  deriving DecidableEq, Repr, Inhabited

namespace Host

/-- A fill's commit (`writeFill`, proved in `Proofs/Writes/Fill.lean` and `Runs.lean`) of `[lo, hi]`. -/
def writesFillCommit (r : FillRead) (lo hi : Nat) : Outcome := .ofOutcome (writeFill r.view (lo, hi))

/-- The old path's fill commit (`Holes.swift`, no guard: §4.6), its steps `appliedSteps`, proved in
`Proofs/Writes/Runs.lean` (`fillSteps_runs_same`). -/
def writesFillUnguarded (r : FillRead) (lo hi : Nat) : Outcome := .ofOutcome (.applied (appliedSteps r.view (lo, hi)))

/-- The comments opener's close (`writeThreadClose`, proved in `Proofs/Writes/Runs.lean`). -/
def writesThreadClose (sp : Space) (parts : Array IdRange) (answer : Array Nat) (channel : Bool) : Array Call :=
  ((writeThreadClose sp (parts.toList.map IdRange.pair) answer.toList channel).map Call.ofCall).toArray

/-- A fill's close where it runs (`expandClose`, proved in `Proofs/Writes/Expand.lean`). -/
def writesCloseSteps (v : CloseRead) (sp : Space) (answer : Array Nat) (lo hi newestAtSend : Nat) (channel : Bool) :
    Array Call :=
  ((expandClose { proven := v.proven, keptHoles := v.keptHoles.map IdRange.pair } sp answer.toList (lo, hi)
    newestAtSend channel).map Call.ofCall).toArray

/-- The fill-to-top raise where it runs (`expandRaise`, proved in `Proofs/Writes/Expand.lean`). -/
def writesRaiseSteps (v : RaiseRead) (n : Nat) : Array Call :=
  ((expandRaise { anchor := v.anchor, passed := v.passed.map IdRange.pair } n).map Call.ofCall).toArray

/-- A dialog's top's moves (`writeDialogTop`, proved in `Proofs/Writes/Top.lean`). -/
def writesDialogTop (v : TopView) (a : TopArgs) : Array Call := ((writeDialogTop v a).map Call.ofCall).toArray

/-- The account reset's write of one chat (`writeResetChat`, proved in `Proofs/Writes/Reset.lean`), by its passes. -/
def writesResetChat (v : ResetView) (a : ResetArgs) : ResetCalls :=
  let w := writeResetChat v a
  { holes := (w.holes.map Call.ofCall).toArray, tops := (w.tops.map Call.ofCall).toArray,
    tail := (w.tail.map Call.ofCall).toArray, anchor := (w.anchor.map Call.ofCall).toArray,
    close := (w.close.map Call.ofCall).toArray }

/-- A channel's previous-state write after a batch whose top is `top` (0 without one): `writePreviousState`, proved in
`Proofs/Writes/Prev.lean`. -/
def writesPreviousState (v : PrevView) (top : Nat) : Array Call :=
  ((writePreviousState v top).map Call.ofCall).toArray

/-- A forum topic's holes in a topic list reset (`topicReset`, `tags` the host's `MessageTags.all`). -/
def writesTopicReset (tags : Array Nat) (th lower : Nat) : Array Call :=
  ((topicReset tags.toList th lower).map Call.ofCall).toArray

end Host

end SyncCore.Writes

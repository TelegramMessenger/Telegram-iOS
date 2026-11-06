import SyncCore.Types

/-!
A pushed batch's sequencing, as `finalStateWithUpdateGroups` does it (`Sources/State/Sync/SyncSequencing.swift`, the
map's "Interpretation and sequencing"): the pts spans sorted by end, then the qts spans by end, then the seq
containers by end, each kind classified with `classify` against its own component; then the date groups by date.
Swift's sorts are not stable; these are (`List.mergeSort`), so spans with one end keep their arrival order.
-/

namespace SyncCore.Account

/-- What the batch's commit is followed by (`AccountFinalState.FollowUp` without `discard`, invariant 24). -/
inductive FollowUp where
  | apply
  | awaitGap
  | poll
  deriving DecidableEq, Repr, Inhabited

structure Sequenced (H : Type) where
  /-- In order: applied pts updates (and already-applied web pages), applied qts updates, applied seq containers'
  updates, date groups' updates. -/
  updates : Array (UpdateRecord H)
  /-- The chats and users merged, in `finalStateWithUpdateGroups`' order: each applied pts or qts span's group, each
  applied container, then every date group (by date). An already-applied web page merges nothing. -/
  merges : Array H
  /-- The earliest date group's date (`updatesDate`); none without a date group. -/
  updatesDate : Option Nat
  state : AccountState
  /-- Some span applied: the plan writes the state and is guarded by the one it started from. -/
  advanced : Bool
  /-- Some span was a gap. -/
  missingUpdates : Bool
  hadReset : Bool
  deriving DecidableEq, Repr, Inhabited

def Sequenced.followUp (s : Sequenced H) : FollowUp :=
  if s.hadReset then .poll else if s.missingUpdates then .awaitGap else .apply

/-- A span to sequence with the update it carries (`updatePts` carries none) and its group's chats and users. -/
structure Spanned (H : Type) where
  span : Span
  update : Option (UpdateRecord H)
  peers : H

/-- A seq container: its span, its date, its other updates and its chats and users. -/
structure Container (H : Type) where
  span : Span
  date : Nat
  updates : Array (UpdateRecord H)
  peers : H

/-- A date group: its date, its updates and its chats and users. -/
structure Dated (H : Type) where
  date : Nat
  updates : Array (UpdateRecord H)
  peers : H

def bySpanEnd (a b : Spanned H) : Bool := decide (a.span.last ≤ b.span.last)

def spannedOf (peers : H) (update : UpdateRecord H) : List (Spanned H) :=
  match update.span with
  | some span => [{ span, update := some update, peers }]
  | none => []

def groupPtsSpans : UpdateGroup H → List (Spanned H)
  | .withPts updates peers => updates.toList.flatMap (spannedOf peers)
  | .updatePts span peers => [{ span, update := none, peers }]
  | _ => []

def groupQtsSpans : UpdateGroup H → List (Spanned H)
  | .withQts updates peers => updates.toList.flatMap (spannedOf peers)
  | _ => []

def groupContainers : UpdateGroup H → List (Container H)
  | .withSeq updates span date peers => [{ span, date, updates, peers }]
  | _ => []

def groupDated : UpdateGroup H → List (Dated H)
  | .withDate updates date peers => [{ date, updates, peers }]
  | _ => []

def ptsSpans (groups : Array (UpdateGroup H)) : List (Spanned H) :=
  (groups.toList.flatMap groupPtsSpans).mergeSort bySpanEnd

def qtsSpans (groups : Array (UpdateGroup H)) : List (Spanned H) :=
  (groups.toList.flatMap groupQtsSpans).mergeSort bySpanEnd

def containers (groups : Array (UpdateGroup H)) : List (Container H) :=
  (groups.toList.flatMap groupContainers).mergeSort fun a b => decide (a.span.last ≤ b.span.last)

/-- The date groups by date (a stable sort: groups with one date keep their arrival order). -/
def datedGroups (groups : Array (UpdateGroup H)) : List (Dated H) :=
  (groups.toList.flatMap groupDated).mergeSort fun a b => decide (a.date ≤ b.date)

def datedUpdates (groups : Array (UpdateGroup H)) : Array (UpdateRecord H) :=
  (datedGroups groups).foldl (fun acc g => acc ++ g.updates) #[]

def datedPeers (groups : Array (UpdateGroup H)) : Array H :=
  (datedGroups groups).foldl (fun acc g => acc.push g.peers) #[]

def firstDate (groups : Array (UpdateGroup H)) : Option Nat :=
  ((datedGroups groups).head?).map (·.date)

/-- One kind's sequencing so far: its value, the date (seq containers set it), whether a gap was seen, what applied
and the chats and users it merged. -/
structure Run (H : Type) where
  value : Nat
  date : Nat
  afterHole : Bool
  collected : Array (UpdateRecord H)
  merged : Array H
  advanced : Bool

def Run.start (value date : Nat) : Run H :=
  { value, date, afterHole := false, collected := #[], merged := #[], advanced := false }

/-- An already-applied pts span keeps only a web page. -/
def keptWhenApplied : Option (UpdateRecord H) → Array (UpdateRecord H)
  | some update => if update.kind.isWebPage then #[update] else #[]
  | none => #[]

def Run.applySpan (r : Run H) (span : Span) (updates : Array (UpdateRecord H)) (peers : H) : Run H :=
  { r with value := span.last, collected := r.collected ++ updates, merged := r.merged.push peers, advanced := true }

def Run.ptsStep (r : Run H) (s : Spanned H) : Run H :=
  match classify r.value r.afterHole s.span with
  | .alreadyApplied => { r with collected := r.collected ++ keptWhenApplied s.update }
  | .apply => r.applySpan s.span s.update.toArray s.peers
  | .gap => { r with afterHole := true }

def Run.qtsStep (r : Run H) (s : Spanned H) : Run H :=
  match classify r.value r.afterHole s.span with
  | .alreadyApplied => r
  | .apply => r.applySpan s.span s.update.toArray s.peers
  | .gap => { r with afterHole := true }

def Run.seqStep (r : Run H) (c : Container H) : Run H :=
  match classify r.value r.afterHole c.span with
  | .alreadyApplied => r
  | .apply => { r.applySpan c.span c.updates c.peers with date := c.date }
  | .gap => { r with afterHole := true }

/-- A stored field crosses as its 32 bits (`syncCoreField`), so one at or above `2^31` is a negative Int32: below every
value the server sends, so nothing applies on it and its first span is a gap, as the old path's Int32 comparison finds
(`SeqContainerEdgeTests.testANegativeLocalSeqMakesAContainerAHole`); taken as the large number it is, every span would
be already applied and dropped. qts and seq only: the server's pts is positive and the proofs order it. -/
def Run.startSigned (value date : Nat) (spans : Bool) : Run H :=
  { Run.start value date with afterHole := spans && decide (2 ^ 31 ≤ value) }

def sequence (state : AccountState) (groups : Array (UpdateGroup H)) : Sequenced H :=
  let pts := (ptsSpans groups).foldl Run.ptsStep (Run.start state.pts state.date)
  let qtsStart : Run H := Run.startSigned state.qts state.date !(qtsSpans groups).isEmpty
  let qts := if qtsStart.afterHole then qtsStart else (qtsSpans groups).foldl Run.qtsStep qtsStart
  let seqStart : Run H := Run.startSigned state.seq state.date !(containers groups).isEmpty
  let seq := if seqStart.afterHole then seqStart else (containers groups).foldl Run.seqStep seqStart
  { updates := pts.collected ++ qts.collected ++ seq.collected ++ datedUpdates groups,
    merges := pts.merged ++ qts.merged ++ seq.merged ++ datedPeers groups,
    updatesDate := firstDate groups,
    state := { pts := pts.value, qts := qts.value, date := seq.date, seq := seq.value },
    advanced := pts.advanced || qts.advanced || seq.advanced,
    missingUpdates := pts.afterHole || qts.afterHole || seq.afterHole,
    hadReset := groups.any UpdateGroup.isReset }

end SyncCore.Account

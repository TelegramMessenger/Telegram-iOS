/-!
The span rule of pushed updates, the same for pts, qts and seq (`SequenceSpan.classify`,
`Sources/State/Sync/SyncSequencing.swift`). A span covers `count` updates ending at `last`; the local value is what
is applied so far. Written with `localValue + span.count = span.last` because `Nat` subtraction truncates.
-/

namespace SyncCore

structure Span where
  last : Nat
  count : Nat
  deriving DecidableEq, Repr, Inhabited

inductive SpanClass where
  /-- `localValue ≥ last`: already applied, an exact duplicate included. -/
  | alreadyApplied
  /-- The next span and no hole seen before it in the batch: applying it moves the local value to `last`. -/
  | apply
  /-- Anything else: updates are missing below the span, or a hole was seen earlier in the batch. -/
  | gap

def classify (localValue : Nat) (afterHole : Bool) (span : Span) : SpanClass :=
  if span.last ≤ localValue then .alreadyApplied
  else if !afterHole && localValue + span.count = span.last then .apply
  else .gap

end SyncCore

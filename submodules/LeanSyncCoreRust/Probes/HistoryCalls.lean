import SyncCore.History.Host

open SyncCore SyncCore.History

namespace HistoryCallsProbe

private def optionalNat (text : String) : Option (Option Nat) :=
  if text == "-" then some none else text.toNat?.map some

private def numbers (text : String) : Option (List Nat) :=
  if text == "-" then some [] else (text.splitOn ",").mapM String.toNat?

private def numberText (items : List Nat) : String :=
  if items.isEmpty then "-" else String.intercalate "," (items.map toString)

private def optionText (render : α → String) (value : Option α) : String :=
  (value.map render).getD "-"

private def rangeOf (text : String) : Option (Nat × Nat) := do
  let [lo, hi] := text.splitOn ".." | none
  return (← lo.toNat?, ← hi.toNat?)

private def rangeText (r : Nat × Nat) : String := s!"{r.1}..{r.2}"

private def directionOf (text : String) : Option Direction :=
  match text.splitOn ".." with
  | [anchor] => anchor.toNat?.map Direction.around
  | _ => (rangeOf text).map fun (start, finish) => .range start finish

private def directionText : Direction → String
  | .around anchor => toString anchor
  | .range start finish => rangeText (start, finish)

private def sourceOf : String → Option Source
  | "opener" => some .opener
  | "view" => some .view
  | "sparse" => some .sparse
  | "thread" => some .thread
  | "preload" => some .preload
  | "validation" => some .validation
  | _ => none

private def shapeOf (text : String) : Shape :=
  let flags := text.splitOn "+"
  { aroundInfers := flags.contains "infer", sparseAround := flags.contains "sparse",
    implicit := flags.contains "implicit", reconciles := flags.contains "check",
    validates := flags.contains "validate", occupied := flags.contains "occupied" }

private def shapeText (shape : Shape) : String :=
  let flags := [(shape.aroundInfers, "infer"), (shape.sparseAround, "sparse"),
    (shape.implicit, "implicit"), (shape.reconciles, "check"),
    (shape.validates, "validate"), (shape.occupied, "occupied")]
  let names := (flags.filter Prod.fst).map Prod.snd
  if names.isEmpty then "-" else String.intercalate "+" names

private def entryOf (text : String) : Option Entry := do
  let [peer, thread, space, direction, count, shape] := text.splitOn "/" | none
  return ⟨⟨← peer.toNat?, ← optionalNat thread, ← space.toNat?⟩, ← directionOf direction, ← count.toNat?, shapeOf shape⟩

private def entryText (entry : Entry) : String :=
  let key := entry.key
  s!"{key.peer}/{optionText toString key.thread}/{key.space}/{directionText entry.direction}/{entry.count}/{shapeText entry.shape}"

private def boundsText (b : Bounds) : String :=
  s!"{b.offsetId},{b.addOffset},{b.limit},{b.maxId},{b.minId},{b.lo},{b.hi}"

private def accuracyOf : String → Option Bool
  | "exact" => some false
  | "inexact" => some true
  | _ => none

private def errorOf : List String → Option RequestError
  | ["transient"] => some .transient
  | ["flood", seconds] => seconds.toNat?.map RequestError.floodWait
  | ["definite", code, reason] => code.toNat?.map fun value => .definite value reason
  | _ => none

private def commitOf : String → Option CommitResult
  | "applied" => some .applied
  | "guarded" => some .guarded
  | "stale" => some .stale
  | "raced" => some .raced
  | _ => none

private def tokenOf (text : String) : Option Token := text.toNat?.map Token.mk

private def inputOf (payloadOf : String → Option H) (fields : List String) : Option (Input H) := do
  match fields with
  | ["want", source, entry] => return .wanted (← sourceOf source) (← entryOf entry)
  | ["drop", source, entry] => return .unwanted (← sourceOf source) (← entryOf entry)
  | ["page", token, payload, ids, total, position, accuracy] =>
    return .answered (← tokenOf token)
      (.page (← payloadOf payload) (← numbers ids) (← optionalNat total) (← optionalNat position) (← accuracyOf accuracy))
  | ["unchanged", token] => return .answered (← tokenOf token) .notModified
  | ["unavailable", token] => return .answered (← tokenOf token) .unavailable
  | "failed" :: token :: error => return .answered (← tokenOf token) (.failed (← errorOf error))
  | ["candidates", token, ids] => return .candidates (← tokenOf token) (← numbers ids)
  | ["confirmed", token, gone] => return .confirmed (← tokenOf token) (← numbers gone)
  | "confirmFailed" :: token :: error => return .confirmFailed (← tokenOf token) (← errorOf error)
  | ["committed", token, result] => return .committed (← tokenOf token) (← commitOf result)
  | ["fire", token] => return .timerFired (← tokenOf token)
  | ["reset", peer] => return .resetPeer (← peer.toNat?)
  | _ => none

private def effectText (render : H → String) : HostEffect H → String
  | .send t entry request => s!"send:{t.n}:{entryText entry}:{boundsText request}"
  | .readCandidates t entry r ids content =>
    s!"read:{t.n}:{entryText entry}:{r.lo}..{r.hi}:{numberText ids}:{optionText render content}"
  | .confirm t entry batch content =>
    s!"confirm:{t.n}:{entryText entry}:{numberText batch}:{optionText render content}"
  | .commit t plan =>
    s!"commit:{t.n}:{entryText plan.entry}:{plan.closed.lo}..{plan.closed.hi}:{numberText plan.gone}:{optionText render plan.content}"
  | .startTimer t delay => s!"timer:{t.n}:{delay}"
  | .cancel t => s!"cancel:{t.n}"

private def direct (fields : List String) : Option String := do
  match fields with
  | ["bounds", direction, count] =>
    return boundsText (bounds (← directionOf direction) (← count.toNat?))
  | ["around", anchor, ids, total, position, accuracy] =>
    return optionText rangeText
      (aroundRange (← anchor.toNat?) (← numbers ids) (← optionalNat total) (← optionalNat position) (← accuracyOf accuracy))
  | ["closed", entry, ids, total, position, accuracy] =>
    let entry ← entryOf entry
    return rangeText (closedBy entry (bounds entry.direction entry.count)
      (← numbers ids) (← optionalNat total) (← optionalNat position) (← accuracyOf accuracy))
  | ["insert", anchor, candidate, ids] =>
    return numberText (insertByDistance (← anchor.toNat?) (← candidate.toNat?) (← numbers ids))
  | ["order", anchor, ids] =>
    return numberText (orderByDistance (← anchor.toNat?) (← numbers ids))
  | ["plan", direction, range, candidates, limit] =>
    let (batch, closed) := confirmPlan (← directionOf direction) (← rangeOf range) (← numbers candidates) (← limit.toNat?)
    return s!"{numberText batch}:{rangeText closed}"
  | _ => none

private def run (initialState : State H) (step : State H → Input H → State H × Array (HostEffect H))
    (payloadOf : String → Option H) (render : H → String) (commands : List String) : Option String := do
  let mut state := initialState
  let mut trace := #[]
  for command in commands do
    let fields := command.splitOn ":"
    match fields with
    | ["status", source, entry] =>
      let source ← sourceOf source
      let entry ← entryOf entry
      trace := trace.push s!"{state.token.n}:{state.busy entry.key}:{state.isPaused entry}:{state.backingOff entry}:{state.failuresOf entry}:{state.preloading}:{state.ready source entry}"
    | _ =>
      let (next, effects) := step state (← inputOf payloadOf fields)
      state := next
      trace := trace.push ("[" ++ String.intercalate "&" (effects.toList.map (effectText render)) ++ "]")
  return String.intercalate "|" trace.toList

private def projectedStep (state : State Nat) (input : Input Nat) : State Nat × Array (HostEffect Nat) :=
  let stepped := state.step input
  (stepped.state, stepped.effects.map Effect.toHost)

private def observe (arg : String) : Option String := do
  let mode :: commands := arg.splitOn ";" | none
  match mode with
  | "host" => run Host.historyInitial Host.historyStep (fun _ => none) (fun _ => "present") commands
  | "project" => run initial projectedStep String.toNat? toString commands
  | "direct" => return String.intercalate "|" (← commands.mapM fun command => direct (command.splitOn ":"))
  | _ => none

end HistoryCallsProbe

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := HistoryCallsProbe.observe arg | throw (IO.userError arg)
    IO.println result

import SyncCore.One.Step
import SyncCore.Writes.Host

open SyncCore
open SyncCore.Index (Space IdRange)
open SyncCore.Writes

namespace WriteCallsProbe

private def flag : String → Option Bool
  | "1" => some true
  | "0" => some false
  | _ => none

private def optNat (s : String) : Option (Option Nat) :=
  if s == "-" then some none else s.toNat?.map some

private def optText (v : Option Nat) : String := (v.map toString).getD "-"

private def nums (s : String) : Option (List Nat) :=
  if s == "-" then some [] else (s.splitOn ",").mapM String.toNat?

private def numText (xs : List Nat) : String := String.intercalate "," (xs.map toString)

private def range (s : String) : Option IdRange := do
  let [lo, hi] := s.splitOn "-" | none
  return ⟨← lo.toNat?, ← hi.toNat?⟩

private def rangeText (r : IdRange) : String := s!"{r.lo}-{r.hi}"

private def ranges (s : String) : Option (List IdRange) :=
  if s == "-" then some [] else (s.splitOn ",").mapM range

private def space (s : String) : Option Space := do
  let [thread, tag, custom] := s.splitOn "." | none
  return ⟨← thread.toNat?, ← tag.toNat?, ← custom.toNat?⟩

private def spaceText (s : Space) : String := s!"{s.thread}.{s.tag}.{s.custom}"

private def fillRead (fields : List String) : Option FillRead := do
  let [gap, invalidated, shape, filled, reconciles, candidatesRead, candidates, batch, confirmed,
       answer, next, sp, page, gone, newest, reopened] := fields | none
  return ⟨← flag gap, ← flag invalidated, ← flag shape, ← range filled, ← flag reconciles,
    ← flag candidatesRead, ← nums candidates, ← nums batch, ← flag confirmed, ← nums answer,
    ← next.toNat?, ← space sp, ← nums page, ← nums gone, ← newest.toNat?, ← nums reopened⟩

private def closeRead (s : String) : Option CloseRead := do
  let [proven, holes] := s.splitOn "/" | none
  return ⟨← proven.toNat?, ← ranges holes⟩

private def raiseRead (s : String) : Option RaiseRead := do
  let [anchor, holes] := s.splitOn "/" | none
  return ⟨← optNat anchor, ← ranges holes⟩

private def callText : Call → String
  | .storeUpper ids => s!"upper({numText ids})"
  | .addHole sp lo hi => s!"hole({spaceText sp},{lo}-{hi})"
  | .addHoleEverywhere lo hi => s!"all({lo}-{hi})"
  | .setAnchor top => s!"anchor({top})"
  | .storeFill sp ids closed => s!"store({spaceText sp},{rangeText closed},{numText ids})"
  | .deleteIds ids => s!"delete({numText ids})"
  | .markUnverified ids => s!"stale({numText ids})"
  | .closeRange sp lo hi => s!"close({spaceText sp},{lo}-{hi})"
  | .raiseMark th rs top => s!"mark({th},{top},{String.intercalate "," (rs.map rangeText)})"
  | .storeRandom ids => s!"random({numText ids})"
  | .deleteAsReceived ids => s!"received({numText ids})"
  | .dropAnchor => "drop"
  | .markUnverifiedAll => "invalidate"

private def callsText (cs : Array Call) : String :=
  "[" ++ String.intercalate ";" (cs.toList.map callText) ++ "]"

private def expand (close : CloseRead) (raise : RaiseRead) : Step → Array Call
  | .call c => #[c]
  | .closeFill sp answer closed newest channel =>
    Host.writesCloseSteps close sp answer.toArray closed.lo closed.hi newest channel
  | .raiseOverMainHoles top => Host.writesRaiseSteps raise top

private def writeText (close : CloseRead) (raise : RaiseRead) : Outcome → String
  | .guarded => "guarded"
  | .raced => "raced"
  | .stale steps => "stale" ++ callsText (steps.toArray.flatMap (expand close raise))
  | .applied steps => "applied" ++ callsText (steps.toArray.flatMap (expand close raise))

private def resetArgs : List String → Option ResetArgs
  | ["unlisted", confirms] => (flag confirms).map .unlisted
  | ["noTop"] => some .channelNoTop
  | ["chat", top, ids, past] => do return .chat (← top.toNat?) (← nums ids) (← flag past)
  | ["past", top, ids] => do return .channelPast (← top.toNat?) (← nums ids)
  | ["at", top, ids] => do return .channelAt (← top.toNat?) (← nums ids)
  | ["moved", top, ids, fresh, stored] => do
    return .channelMoved (← top.toNat?) (← nums ids) (← flag fresh) (← flag stored)
  | _ => none

private def direct (fields : List String) : Option String := do
  match fields with
  | "fill" :: closed :: close :: raise :: fields =>
    let closed ← range closed
    return writeText (← closeRead close) (← raiseRead raise) (Host.writesFillCommit (← fillRead fields) closed.lo closed.hi)
  | "reset" :: anchor :: newest :: above :: args =>
    let calls := Host.writesResetChat ⟨← optNat anchor, ← optNat newest, ← nums above⟩ (← resetArgs args)
    return String.intercalate "/" ([calls.holes, calls.tops, calls.tail, calls.anchor, calls.close].map callsText)
  | ["previous", start, anchor, top] =>
    return callsText (Host.writesPreviousState ⟨← start.toNat?, ← optNat anchor⟩ (← top.toNat?))
  | ["top", anchor, lowest, top, confirms, newState] =>
    return callsText (Host.writesDialogTop ⟨← optNat anchor, ← optNat lowest⟩ ⟨← top.toNat?, ← flag confirms, ← flag newState⟩)
  | _ => none

private def source : String → Option History.Source
  | "view" => some .view
  | "preload" => some .preload
  | "thread" => some .thread
  | _ => none

private def sourceText : History.Source → String
  | .view => "view"
  | .preload => "preload"
  | .thread => "thread"
  | .opener => "opener"
  | .sparse => "sparse"
  | .validation => "validation"

private def entry (s : String) : Option History.Entry := do
  let [peer, th, sp, start, stop, count, shape] := s.splitOn "/" | none
  let [infers, sparse, implicit, reconciles, validates, occupied] ← (shape.splitOn ".").mapM flag | none
  return ⟨⟨← peer.toNat?, ← optNat th, ← sp.toNat?⟩, .range (← start.toNat?) (← stop.toNat?), ← count.toNat?,
    ⟨infers, sparse, implicit, reconciles, validates, occupied⟩⟩

private def keyText (key : History.Key) : String := s!"{key.peer}/{optText key.thread}/{key.space}"

private def entryText (e : History.Entry) : String :=
  let direction := match e.direction with
    | .range a b => s!"{a}-{b}"
    | .around a => toString a
  s!"{keyText e.key}/{direction}/{e.count}"

private def historyText : History.HostEffect Nat → String
  | .send t e b => s!"send({t.n},{entryText e},{b.offsetId},{b.addOffset},{b.limit},{b.maxId},{b.minId},{b.lo}-{b.hi})"
  | .readCandidates t e closed ids content =>
    s!"candidates({t.n},{entryText e},{closed.lo}-{closed.hi},{optText content},{numText ids})"
  | .confirm t e ids content => s!"confirm({t.n},{entryText e},{optText content},{numText ids})"
  | .commit t p => s!"commit({t.n},{entryText p.entry},{p.closed.lo}-{p.closed.hi},{optText p.content},{numText p.gone})"
  | .startTimer t millis => s!"historyTimer({t.n},{millis})"
  | .cancel t => s!"cancel({t.n})"

private def effectText : One.Effect Nat → String
  | .machine (.history e) => historyText e
  | .machine (.priority (.hold _)) => "hold"
  | .machine (.priority (.release _ capped)) => s!"release({capped})"
  | .machine (.priority (.status s)) => reprStr s
  | .machine (.priority (.startTimer t millis)) => s!"priorityTimer({t.n},{millis})"
  | .readStoredStateForStart => "readStored"
  | .more => "more"
  | .wake up connected => s!"wake({optText up},{optText connected})"
  | .reoffer (.history src e) => s!"offer({sourceText src},{entryText e})"
  | .released capped => s!"released({capped})"
  | e => s!"other({e.ctorIdx})"

private def effectsText (es : Array (One.Effect Nat)) : String :=
  "[" ++ String.intercalate ";" (es.toList.map effectText) ++ "]"

private def resultOf : String → Option History.CommitResult
  | "guarded" => some .guarded
  | "raced" => some .raced
  | "stale" => some .stale
  | "applied" => some .applied
  | _ => none

private def historyInput (fields : List String) : Option (History.Input Nat) := do
  match fields with
  | ["want", src, e] => return .wanted (← source src) (← entry e)
  | ["drop", src, e] => return .unwanted (← source src) (← entry e)
  | ["page", token, content, ids, total, position, inexact] =>
    return .answered ⟨← token.toNat?⟩ (.page (← content.toNat?) (← nums ids) (← optNat total) (← optNat position) (← flag inexact))
  | ["candidates", token, ids] => return .candidates ⟨← token.toNat?⟩ (← nums ids)
  | ["confirmed", token, ids] => return .confirmed ⟨← token.toNat?⟩ (← nums ids)
  | ["done", token, result] => return .committed ⟨← token.toNat?⟩ (← resultOf result)
  | _ => none

private def config (s : String) : Option One.Config := do
  let [kind, gap, limit, cap, scale] := s.splitOn ":" | none
  let kind ← match kind with
    | "main" => some Account.PolicyKind.mainApp
    | "ext" => some Account.PolicyKind.notificationExtension
    | _ => none
  return ⟨kind, ← gap.toNat?, ← limit.toNat?, ← cap.toNat?, ← scale.toNat?⟩

private def clock (s : String) : Option One.Clock := do
  let [wall, up, connected] := s.splitOn ":" | none
  return ⟨← wall.toNat?, ← up.toNat?, ← connected.toNat?⟩

private def inputOf (fields : List String) : Option (One.Input Nat) := do
  match fields with
  | ["run"] => return .run
  | ["stored", present] => return .host (.storedStateRead (← flag present) none)
  | ["chain", tag] => return .post (.priority .chainStarted) (← tag.toNat?)
  | "history" :: tag :: fields => return .post (.history (← historyInput fields)) (← tag.toNat?)
  | _ => none

private def nextInput (now : One.Clock) (fields : List String) : Option (One.Clock × One.Input Nat) := do
  match fields with
  | ["wake", wall, up, connected] => return (⟨← wall.toNat?, ← up.toNat?, ← connected.toNat?⟩, .host .wake)
  | _ => return (now, ← inputOf fields)

private def stageText : History.Stage Nat → String
  | .request n => s!"request/{n}"
  | .reading content closed n => s!"reading/{closed.1}-{closed.2}/{optText content}/{n}"
  | .confirming content closed n => s!"confirming/{closed.1}-{closed.2}/{optText content}/{n}"
  | .committing => "committing"

private def snapshot (s : One.State Nat) : String :=
  let h := s.sync.history
  let running := h.running.map fun f => s!"{f.token.n}/{sourceText f.source}/{stageText f.stage}"
  let waiting := h.waiting.map fun w => s!"{entryText w.entry}/{optText (w.timer.map (·.n))}/{w.failures}"
  let paused := h.paused.map fun p => s!"{entryText p.1}/{p.2.n}"
  s!"{s.glue.started}/{s.held}/{s.glue.kept.history.length}/{h.nextToken};run={String.intercalate "," running};wait={String.intercalate "," waiting};pause={String.intercalate "," paused}"

private def flow (initial : One.State Nat) (initialClock : One.Clock) (commands : List String) : Option String := do
  let mut state := initial
  let mut now := initialClock
  let mut plans : List (Token × History.HostPlan Nat) := []
  let mut observations := #[]
  for command in commands do
    let fields := command.splitOn ":"
    match fields with
    | ["state"] =>
      observations := observations.push (snapshot state)
    | "write" :: token :: close :: raise :: read =>
      let token ← token.toNat?
      let seen ← fillRead read
      let close ← closeRead close
      let raise ← raiseRead raise
      let text := match plans.find? (fun p => p.1.n == token) with
        | none => "no-plan"
        | some (_, plan) =>
          writeText close raise (Host.writesFillCommit { seen with gone := plan.gone } plan.closed.lo plan.closed.hi)
      observations := observations.push text
    | _ =>
      let (time, input) ← nextInput now fields
      now := time
      let step := state.step now input
      state := step.state
      plans := step.effects.foldl (fun acc e =>
        match e with
        | .machine (.history (.commit t plan)) => (t, plan) :: acc
        | _ => acc) plans
      observations := observations.push (effectsText step.effects)
  return String.intercalate "|" observations.toList

private def observe (s : String) : Option String := do
  match s.splitOn ";" with
  | "direct" :: commands => return String.intercalate "|" (← commands.mapM fun call => direct (call.splitOn ":"))
  | "flow" :: policy :: time :: commands => flow (One.initial (← config policy)) (← clock time) commands
  | _ => none

def run (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result

end WriteCallsProbe

def main (args : List String) : IO Unit := WriteCallsProbe.run args

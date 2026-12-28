import Lean
import Model.SyncWorld
open Lean Model
deriving instance FromJson for Peer, Mutation, Choice, ChannelResetHow, MsgSpaces, HChoice
inductive Event where
  | move (choice : Choice)
  | page (channels : List Nat)
  | cap
  | chain
  | tick (wall up connected : Nat)
  | run
  | answer (channel : Nat)
  | observe
  | history (choice : Option HChoice)
  deriving FromJson

structure Script where
  mode : String
  fresh : Bool
  limit : Option Nat
  resetPage : Nat
  events : Array Event
  deriving FromJson

private def pending (es : List (Nat × Option SyncCore.Token)) : String :=
  String.intercalate "," (es.map fun (kind, token) => s!"{kind}@{(token.map fun t => toString t.n).getD "-"}")

private def snapshot (w : World) (accepted held : Bool) : String :=
  let account := pending (w.effects.map fun e => (e.ctorIdx, e.token?))
  let channels := pending (w.chan.effects.map fun e => (e.ctorIdx, e.token?))
  let requests := String.intercalate "," (w.requests.map fun r => toString r.1.n)
  let timers := String.intercalate "," (w.timers.map fun t => toString t.n)
  let pts := (w.store.state.map fun s => toString s.pts).getD "-"
  s!"{accepted}:{w.core.isSome}:{held}:{pts}:{w.server.pts}:{account}:{requests}:{timers}:{channels}:{w.inbox.length}"

private def priorityView (w : World) (p : SyncCore.Priority.State) (known hole : Bool)
    (page : List SyncCore.ChannelId) : String :=
  let timer := (p.timer.map fun t => toString t.n).getD "-"
  let channels := String.intercalate "," (page.map fun id =>
    match w.chan.core with
    | none => s!"{id.id}"
    | some core =>
      let c := core.get id
      s!"{id.id}/{c.excluded}/{c.running.isSome}/{c.wantReset}/{c.wantPoll}/{c.held.size}")
  s!"{p.phase.ctorIdx}:{p.committed}:{known}:{hole}:{channels}:{timer}:{p.nextToken}"

private def readView (e : SyncCore.Channels.Effect Unit) : String :=
  match e with
  | .readState t c => s!"{t.n}@{c.id}"
  | _ => s!"other{e.ctorIdx}"

private def integrated (event : Event) : Option SChoice :=
  match event with
  | .move c => some (.main c)
  | .page cs => some (.firstPage cs false)
  | .chain => some (.chainEnd 0)
  | .tick wall up connected => some (.tick ⟨wall, up, connected⟩)
  | .run => some .run
  | .answer ch => some (.answerPage ch)
  | .observe => some (.observe 0)
  | .history c => c.map SChoice.hs
  | .cap => none

private def replay (script : Script) : IO String := do
  let shape := if script.mode == "account" then Shape.account else Shape.small
  let initial := if script.fresh then World.fresh shape 1700000000 Limits.small {} script.limit script.resetPage
                 else { World.initial shape 1700000000 Limits.small {} script.limit with resetPage := script.resetPage }
  let mut rows := #[]
  if script.mode == "account" || script.mode == "channels" then
    let mut w := initial
    for event in script.events do
      let .move c := event | throw (IO.userError "expected main event")
      let next := w.next c
      w := next.getD w
      rows := rows.push (snapshot w next.isSome false)
  else if script.mode == "priority" then
    let mut w : PWorld := { main := initial }
    for event in script.events do
      let c ← match event with
        | .move c => pure (PChoice.main c)
        | .page cs => pure (PChoice.firstPage cs false)
        | .cap => pure (PChoice.fireCap 0)
        | _ => throw (IO.userError "expected priority event")
      let next := w.next c
      w := next.getD w
      let priority := priorityView w.main w.prio w.prio.known w.prio.holeAbove w.prio.firstPage
      let timers := String.intercalate "," (w.timers.map fun t => toString t.n)
      rows := rows.push (snapshot w.main next.isSome w.prio.held ++ ":" ++ priority ++ ":" ++ timers)
  else
    let mut w : SyncWorld := { main := initial, rstore := { RStore.ofStore initial.store with spaces := oneRunSpaces } }
    for event in script.events do
      let next := (integrated event).bind w.next
      w := next.getD w
      let page := w.glue.page
      let priority := priorityView w.main w.prio page.known page.holeAbove page.channels
      let kept := String.intercalate "," (w.glue.kept.channelEffects.map readView)
      let effects := String.intercalate "," (w.main.chan.effects.map readView)
      let running := String.intercalate "," ((w.main.chan.core.map (·.channels)).getD [] |>.filterMap fun (id, c) =>
        match c.running with
        | some (.read t reset) => some s!"{t.n}@{id.id}/{reset}"
        | _ => none)
      rows := rows.push (snapshot w.main next.isSome w.prio.held ++ ":" ++ priority ++
        s!":{w.glue.started}:{w.glue.launchHold}:{kept}:{effects}:{running}")
  return String.intercalate ";" rows.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    let .ok script := (Json.parse arg).bind (fromJson? (α := Script)) | throw (IO.userError "invalid world script")
    IO.println (← replay script)

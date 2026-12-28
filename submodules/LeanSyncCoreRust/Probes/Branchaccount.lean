import Lean
import Model.World
import SyncCore.Writes.Reset

open Lean Model SyncCore

deriving instance FromJson, ToJson for AccountState, Token
deriving instance FromJson for Peer, Mutation, Choice
deriving instance FromJson, ToJson for StateGuard, Account.Request, RequestError
deriving instance ToJson for Index.Space, Writes.L1Call
deriving instance FromJson for Writes.ResetView

private def fields (name : String) (values : Array Json := #[]) : Json :=
  .arr (#[toJson name] ++ values)

private def status : SyncStatus → String
  | .idle => "idle"
  | .catchingUp => "catchingUp"

private def peerView : PeerId → Json
  | .user id => toJson (0, id.id)
  | .chat id => toJson (1, id.id)
  | .channel id => toJson (2, id.id)

private def payload [ToJson H] (m : MessageRecord H) : Json :=
  .arr #[peerView m.key.peer, toJson m.key.id, toJson m.date, toJson m.editDate, toJson m.content]

private def plan [ToJson H] (p : Account.WritePlan H) : Json :=
  Json.mkObj [("origin", toJson p.origin.ctorIdx), ("guard", toJson p.guard), ("state", toJson p.state),
    ("source", toJson p.sources), ("merges", toJson p.merges), ("messages", toJson (p.messages.map payload)),
    ("updates", toJson (p.updates.map fun u => (u.kind.ctorIdx, u.content))),
    ("updatesDate", toJson p.updatesDate)]

private def effect [ToJson H] : Account.Effect H → Json
  | .readPollInputs t => fields "read" #[toJson t.n]
  | .send t req => fields "send" #[toJson t.n, toJson req]
  | .commit t p => fields "commit" #[toJson t.n, plan p]
  | .replayPrebuilt t h => fields "prebuilt" #[toJson t.n, toJson h]
  | .startTimer t delay => fields "timer" #[toJson t.n, toJson delay]
  | .waitBeforeReset t count => fields "waitReset" #[toJson t.n, toJson count]
  | .resetAccount t pts => fields "reset" #[toJson t.n, toJson pts]
  | .firstLaunchCommit t batch s => fields "install" #[toJson t.n, toJson batch.n, toJson s]
  | .dispatch t hs => fields "dispatch" #[toJson t.n, toJson hs]
  | .endChain t hs => fields "end" #[toJson t.n, toJson hs]
  | .runCustom t id => fields "custom" #[toJson t.n, toJson id]
  | .probe t => fields "probe" #[toJson t.n]
  | .barrierPassed subscribers hs => fields "passed" #[toJson subscribers, toJson hs]
  | .status s => fields "status" #[toJson (status s)]

private def result [ToJson H] : Account.CommitResult H → Json
  | .applied events poll => fields "applied" #[toJson events, toJson poll]
  | .rejected found => fields "rejected" #[toJson found]
  | .discarded => fields "discarded"

private def inboxItem (i : Account.Input Unit) : Json :=
  match i with
  | .committed t r => fields "committed" #[toJson t.n, result r]
  | .pollInputs t p => fields "read" #[toJson t.n, toJson p.stored, toJson p.ptsTotalLimit]
  | .resetDone t s => fields "resetDone" #[toJson t.n, toJson s]
  | .answered t a => fields "answer" #[toJson t.n, toJson a.ctorIdx]
  | .chainEnded t taken => fields "chainEnded" #[toJson t.n, toJson taken]
  | .dispatched t _ => fields "dispatched" #[toJson t.n]
  | .timerFired t => fields "timer" #[toJson t.n]
  | _ => toJson i.ctorIdx

private def operation [ToJson H] : Account.Op H → Json
  | .fetchDifference hs => fields "poll" #[toJson hs]
  | .batchUpdates groups hs => fields "batch" #[toJson groups.size, toJson hs]
  | .gapWait => fields "gap"
  | .processBatch groups hs => fields "process" #[toJson groups.size, toJson hs]
  | .dispatchEvents hs => fields "dispatch" #[toJson hs]
  | .custom id => fields "custom" #[toJson id]
  | .stateBarrier subs hs => fields "barrier" #[toJson subs, toJson hs]
  | .replayPrebuilt h => fields "prebuilt" #[toJson h]

private def running [ToJson H] : Account.Running H → Json
  | .readInputs t => fields "read" #[toJson t.n]
  | .timer t => fields "timer" #[toJson t.n]
  | .request t r failures => fields "request" #[toJson t.n, toJson r, toJson failures]
  | .retry t r failures => fields "retry" #[toJson t.n, toJson r, toJson failures]
  | .commit t (.difference slice gathered st) => fields "difference" #[toJson t.n, toJson slice, toJson gathered, toJson st]
  | .commit t (.batch followUp st) => fields "batch" #[toJson t.n, toJson followUp.ctorIdx, toJson st]
  | .commit t .prebuilt => fields "prebuilt" #[toJson t.n]
  | .resetWait t pts => fields "resetWait" #[toJson t.n, toJson pts]
  | .reset t pts => fields "reset" #[toJson t.n, toJson pts]
  | .firstLaunchCommit t batch st fails => fields "install" #[toJson t.n, toJson batch.n, toJson st, toJson fails]
  | .endChain t hs => fields "end" #[toJson t.n, toJson hs]
  | .dispatch t => fields "dispatch" #[toJson t.n]
  | .custom t => fields "custom" #[toJson t.n]
  | .probe t => fields "probe" #[toJson t.n]

private def core [ToJson H] (s : Account.State H) : Json :=
  Json.mkObj [("state", toJson s.stored), ("status", toJson (status s.status)),
    ("next", toJson s.nextToken), ("resets", toJson s.resets),
    ("channels", match s.channelResets with
      | .none => fields "none"
      | .awaiting => fields "awaiting"
      | .endedEarly events => fields "endedEarly" #[toJson events]),
    ("queue", toJson (s.queue.map fun e => (operation e.op, toJson (e.running.map running))))]

private def world (w : World) : Json :=
  Json.mkObj [("state", toJson w.store.state), ("pts", toJson w.server.pts),
    ("messages", toJson (w.store.messages.map fun (id, m) => Json.arr #[toJson id, peerView m.peer, toJson m.date, toJson m.editDate])),
    ("holes", toJson (w.store.holes.map fun (peer, top) => (peerView peer, top))), ("app", toJson (w.core.map core)), ("ext", toJson (w.ext.map core)),
    ("effects", toJson (w.effects.map effect)), ("extEffects", toJson (w.extEffects.map effect)),
    ("inbox", toJson (w.inbox.map inboxItem)), ("extInbox", toJson (w.extInbox.map inboxItem)),
    ("requests", toJson (w.requests.map fun (t, r) => (t.n, r))),
    ("extRequests", toJson (w.extRequests.map fun (t, r) => (t.n, r))),
    ("resetRequests", toJson (w.accountResets.map fun (t, pts) => (t.n, pts))),
    ("resetAnswers", toJson (w.accountResetAnswers.map fun (t, pts, tops) =>
      Json.arr #[toJson t.n, toJson pts, toJson (tops.map fun (top : ResetTop) =>
        Json.arr #[peerView top.peer, toJson top.top, toJson top.listed])])),
    ("rejections", toJson w.rejections)]

private structure History where
  slice : Nat
  limit : Option Nat
  moves : List Choice
  deriving FromJson

private def traceWorld (input : History) : Except String Json := do
  let mut w := World.initial Shape.oneChat 1000 { Limits.standard with differenceSlice := input.slice } {} input.limit
  let mut rows := #[world w]
  for (move, index) in input.moves.zipIdx do
    let some next := w.next move | throw s!"disabled move {index}: {repr move}"
    w := next
    rows := rows.push (world w)
  return toJson rows

private def message (id : Nat) : MessageRecord Nat :=
  ⟨⟨.user ⟨201⟩, id⟩, 1100 + id, none, id⟩

private inductive Drive where
  | launch
  | store (state : Option AccountState)
  | read (token : Token) (state : Option AccountState) (limit : Option Nat)
  | empty (token : Token) (date seq handle : Nat)
  | difference (token : Token) (slice : Bool) (state : AccountState) (handle : Nat) (ids : Array Nat)
  | long (token : Token) (pts : Nat)
  | fail (token : Token) (error : RequestError)
  | push (pts count id merge source : Nat)
  | timer (token : Token)
  | resetDone (token : Token) (state : Option AccountState)
  | applied (token : Token) (event : Option Nat) (forcesPoll : Bool)
  | rejected (token : Token) (state : Option AccountState)
  | discarded (token : Token)
  | ended (token : Token) (taken : Bool)
  | channelsEnded (events : Option Nat)
  | dispatched (token : Token) (incoming : Option Nat)
  | custom (id : Nat)
  | customDone (token : Token)
  | barrier (id : Nat)
  | cancelBarrier (id : Nat)
  | probed (token : Token)
  | prebuilt (handle : Nat)
  deriving FromJson

private def Drive.input : Drive → Account.Input Nat
  | .launch => .launched
  | .store st => .storeChanged st
  | .read t st limit => .pollInputs t ⟨st, limit⟩
  | .empty t date seq h => .answered t (.differenceEmpty date seq h)
  | .difference t slice st h ids =>
    .answered t (if slice then .differenceSlice (ids.map message) #[] st h else .difference (ids.map message) #[] st h)
  | .long t pts => .answered t (.differenceTooLong pts)
  | .fail t error => .answered t (.failed error)
  | .push pts count id merge source => .pushed #[.withPts #[⟨some ⟨pts, count⟩, .newMessage (message id), id⟩] merge] source
  | .timer t => .timerFired t
  | .resetDone t st => .resetDone t st
  | .applied t event force => .committed t (.applied event force)
  | .rejected t st => .committed t (.rejected st)
  | .discarded t => .committed t .discarded
  | .ended t taken => .chainEnded t taken
  | .channelsEnded event => .channelResetsEnded event
  | .dispatched t incoming => .dispatched t incoming
  | .custom id => .customAdded id
  | .customDone t => .customDone t
  | .barrier id => .barrierAdded id
  | .cancelBarrier id => .barrierRemoved id
  | .probed t => .probed t
  | .prebuilt h => .prebuiltAdded h

private structure Direct where
  extension : Bool
  inputs : List Drive
  deriving FromJson

private def traceDirect (input : Direct) : Json := Id.run do
  let mut s : Account.State Nat := Account.initial
    { kind := if input.extension then .notificationExtension else .mainApp }
  let mut rows := #[]
  for move in input.inputs do
    let next := s.stepByPolicy move.input
    s := next.state
    rows := rows.push (Json.mkObj [("core", core s), ("effects", toJson (next.effects.map effect))])
  return toJson rows

private structure FinishInput where
  stored : AccountState
  events : Array Nat
  custom : Nat
  retain : Bool
  deriving FromJson

@[noinline] private def finishRetained (s : Account.State Nat) (events : Array Nat) : Json :=
  let out := s.finish events
  Json.mkObj [("core", core out.state), ("effects", toJson (out.effects.map effect)), ("previous", core s)]

private def finishTrace (i : FinishInput) : Json :=
  let baseline := ((Account.initial {} : Account.State Nat).stepByPolicy (.storeChanged (some i.stored))).state
  let running := (baseline.stepByPolicy (.customAdded i.custom)).state
  if i.retain then finishRetained running i.events
  else
    let out := running.finish i.events
    Json.mkObj [("core", core out.state), ("effects", toJson (out.effects.map effect)), ("previous", Json.null)]

private structure ResetWriterInput where
  view : Writes.ResetView
  top : Nat
  tops : List Nat
  past : Bool
  deriving FromJson

private def resetWrites (i : ResetWriterInput) : Json :=
  let p := Writes.writeResetChat i.view (.chat i.top i.tops i.past)
  Json.mkObj [("holes", toJson p.holes), ("tops", toJson p.tops), ("tail", toJson p.tail),
    ("anchor", toJson p.anchor), ("close", toJson p.close)]

private inductive Scenario where
  | history (input : History)
  | direct (input : Direct)
  | finish (input : FinishInput)
  | resetWriter (input : ResetWriterInput)
  deriving FromJson

def main (args : List String) : IO Unit := do
  for arg in args do
    let observed := do
      let scenario : Scenario ← fromJson? (← Json.parse arg)
      match scenario with
      | .history input => traceWorld input
      | .direct input => pure (traceDirect input)
      | .finish input => pure (toJson [finishTrace input])
      | .resetWriter input => pure (toJson [resetWrites input])
    match observed with
    | .ok row => IO.println row.compress
    | .error error => throw (IO.userError error)

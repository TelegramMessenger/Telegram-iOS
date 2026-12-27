import SyncCore.Channels.Step

open SyncCore SyncCore.Channels

namespace ChannelCallsProbe

private def channel (text : String) : ChannelId := ⟨text.toNat!⟩

private def token (text : String) : Token := ⟨text.toNat!⟩

private def optionalNat (value : Option Nat) : String := (value.map toString).getD "-"

private def listText (items : List String) : String :=
  if items.isEmpty then "-" else String.intercalate "+" items

private def parseState : String → Option ChannelState
  | "-" => none
  | text =>
    match text.splitOn "." with
    | [pts, invalidated] => some ⟨pts.toNat!, invalidated.toNat?⟩
    | _ => none

private def stateText (value : Option ChannelState) : String :=
  (value.map fun state => s!"{state.pts}.{optionalNat state.invalidated}").getD "-"

private def parseRequest (text : String) : Option Request :=
  match text.splitOn "/" with
  | ["difference", id, pts, limit] => some (.difference (channel id) pts.toNat! limit.toNat!)
  | ["dialog", id] => some (.dialog (channel id))
  | _ => none

private def requestText (request : Request) : String :=
  let id := request.channel.id
  match request with
  | .difference _ pts limit => s!"difference/{id}/{pts}/{limit}"
  | .dialog _ => s!"dialog/{id}"

private def parseMessage (text : String) : Option (MessageRecord Nat) :=
  match text.splitOn "/" with
  | [peer, id, date, editDate, content] =>
    some { key := ⟨.channel (channel peer), id.toNat!⟩, date := date.toNat!, editDate := editDate.toNat?, content := content.toNat! }
  | _ => none

private def parseUpdate (text : String) : Option (UpdateRecord Nat) := do
  let [last, count, kind, content] := text.splitOn "/" | none
  let kind : UpdateKind Nat ← match kind with
    | "other" => some .other
    | "web" => some .webPage
    | _ => none
  let span : Option Span := last.toNat?.map fun value => ⟨value, count.toNat!⟩
  return { span, kind, content := content.toNat! }

private def parseRecords (parse : String → Option α) (text : String) : Option (Array α) :=
  if text == "-" then some #[] else ((text.splitOn "+").mapM parse).map List.toArray

private def parseAnswer : List String → Option (Answer Nat)
  | ["unavailable"] => some .unavailable
  | ["transient"] => some (.failed .transient)
  | ["definite", code, description] => some (.failed (.definite code.toNat! description))
  | ["difference", pts, final, timeout, messages, updates, source] => do
    return .difference pts.toNat! (final == "true") timeout.toNat? (← parseRecords parseMessage messages)
      (← parseRecords parseUpdate updates) source.toNat!
  | ["tooLong", pts, top, timeout, messages, source] => do
    return .tooLong pts.toNat? top.toNat? timeout.toNat? (← parseRecords parseMessage messages) source.toNat!
  | ["dialog", pts, top, messages, source] => do
    return .dialog pts.toNat? top.toNat? (← parseRecords parseMessage messages) source.toNat!
  | _ => none

private def parseInput : List String → Option (Input Nat)
  | ["watch", id] => some (.watched (channel id))
  | ["unwatch", id] => some (.unwatched (channel id))
  | ["open", id] => some (.opened (channel id))
  | ["sight", id] => some (.sighted (channel id))
  | ["store", id, state] => some (.storeChanged (channel id) (parseState state))
  | ["read", t, state] => some (.stateRead (token t) (parseState state))
  | ["done", t] => some (.committed (token t) .applied)
  | ["reject", t, found] => some (.committed (token t) (.rejected (parseState found)))
  | ["timer", t] => some (.timerFired (token t))
  | ["reset", ids, context] => some (.resetAsked ((ids.splitOn "+").map channel) (context == "account"))
  | ["push", id, state, reachable, source, updates] => do
    return .pushed (.updates (channel id) (parseState state) (reachable == "true") (← parseRecords parseUpdate updates)) source.toNat!
  | ["hint", id, state, reachable, source, pts] =>
    some (.pushed (.tooLong (channel id) (parseState state) (reachable == "true") pts.toNat?) source.toNat!)
  | "answer" :: t :: request :: answer => do
    return .answered (token t) (← parseRequest request) (← parseAnswer answer)
  | _ => none

private def messageText (message : MessageRecord Nat) : String :=
  let peer := match message.key.peer with
    | .user id => s!"u{id.id}"
    | .chat id => s!"g{id.id}"
    | .channel id => s!"c{id.id}"
  s!"{peer}/{message.key.id}/{message.date}/{optionalNat message.editDate}/{message.content}"

private def updateText (update : UpdateRecord Nat) : String :=
  let span := (update.span.map fun span => s!"{span.last}/{span.count}").getD "-/-"
  let kind := match update.kind with
    | .other => "other"
    | .webPage => "web"
    | .newMessage m => s!"new({messageText m})"
    | .edit m => s!"edit({messageText m})"
    | .delete ids => s!"delete({listText (ids.toList.map toString)})"
  s!"{span}/{kind}/{update.content}"

private def originText : PlanOrigin → String
  | .push => "push"
  | .difference => "difference"
  | .tooLong => "tooLong"
  | .reset => "reset"

private def holeText : Option (Option Nat) → String
  | none => "-"
  | some none => "*"
  | some (some top) => toString top

private def effectText (effect : Effect Nat) : String :=
  let t := optionalNat (effect.token?.map (·.n))
  match effect with
  | .readState _ id => s!"read:{t}:{id.id}"
  | .send _ request => s!"send:{t}:{requestText request}"
  | .startTimer _ delay => s!"timer:{t}:{delay}"
  | .resetsSettled => s!"settled:{t}"
  | .commit _ plan =>
    let sources := listText (plan.sources.toList.map toString)
    let messages := listText (plan.messages.toList.map messageText)
    let updates := listText (plan.updates.toList.map updateText)
    s!"commit:{t}:{originText plan.origin}:{plan.channel.id}:{stateText plan.guard}>{stateText (some plan.state)}:hole={holeText plan.hole}:src={sources}:msg={messages}:upd={updates}"

private def afterText : After → String
  | .push poll => s!"push/{poll}"
  | .difference again => s!"difference/{again}"
  | .tooLong => "tooLong"
  | .reset => "reset"

private def runningText : Running → String
  | .read t reset => s!"read/{t.n}/{reset}"
  | .request t req basis failures => s!"request/{t.n}/{requestText req}/{stateText basis}/{failures}"
  | .retry t req basis failures => s!"retry/{t.n}/{requestText req}/{stateText basis}/{failures}"
  | .commit t planned after => s!"commit/{t.n}/{stateText (some planned)}/{afterText after}"

private def stateField (s : State Nat) (row : Channel Nat) : String → String
  | "stored" => stateText row.stored
  | "running" => (row.running.map runningText).getD "-"
  | "timer" => optionalNat (row.viewTimer.map (·.n))
  | "held" => listText (row.held.toList.map updateText)
  | "sources" => listText (row.sources.toList.map toString)
  | "wantPoll" => toString row.wantPoll
  | "wantReset" => toString row.wantReset
  | "viewWant" => toString row.viewWant
  | "viewOnly" => toString row.viewOnly
  | "watchers" => toString row.watchers
  | "timeout" => toString row.timeout
  | "excluded" => toString row.excluded
  | "reachable" => toString row.reachable
  | "asked" => listText (s.accountAsked.map fun id => toString id.id)
  | "pending" => toString s.contextPending
  | "next" => toString s.nextToken
  | _ => "invalid field"

private def observe (arg : String) : String := Id.run do
  let [policy, limit, actions] := arg.splitOn "|" | return "invalid input"
  let kind := if policy == "extension" then PolicyKind.notificationExtension else .mainApp
  let mut state : State Nat := initial { kind, limit := limit.toNat! }
  let mut observations : Array String := #[]
  for action in actions.splitOn ";" do
    let fields := action.splitOn "~"
    match fields with
    | ["peek", id, keys] =>
      let row := state.get (channel id)
      observations := observations.push (String.intercalate "/" ((keys.splitOn ",").map (stateField state row)))
    | ["await", t] =>
      observations := observations.push (optionalNat ((state.awaiting (token t)).map (·.1.id)))
    | _ =>
      let some input := parseInput fields | return s!"invalid action {action}"
      let stepped := state.step input
      state := stepped.state
      let effects := stepped.effects.toList.map effectText
      observations := observations.push (if effects.isEmpty then "-" else String.intercalate "|" effects)
  return String.intercalate ";" observations.toList

end ChannelCallsProbe

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (ChannelCallsProbe.observe arg)

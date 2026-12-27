import SyncCore.Channels.Step

open SyncCore SyncCore.Channels

private def channel : ChannelId := ⟨7⟩
private def basis : ChannelState := ⟨40, some 12⟩
private def record : MessageRecord Nat := ⟨⟨.channel channel, 21⟩, 100, none, 101⟩
private def later : MessageRecord Nat := ⟨⟨.channel channel, 22⟩, 102, some 103, 105⟩
private def message : UpdateRecord Nat := ⟨some ⟨41, 1⟩, .newMessage record, 201⟩
private def deletion : UpdateRecord Nat := ⟨some ⟨42, 1⟩, .delete #[22, 23], 202⟩
private def messages : Array (MessageRecord Nat) := #[record, later]
private def updates : Array (UpdateRecord Nat) := #[message, deletion]

private def requestOf (text : String) : Option Request := do
  match text.splitOn "/" with
  | ["diff", id, pts, limit] => return .difference ⟨← id.toNat?⟩ (← pts.toNat?) (← limit.toNat?)
  | ["dialog", id] => return .dialog ⟨← id.toNat?⟩
  | _ => none

private def planOf (name : String) : Option (WritePlan Nat) :=
  let base : WritePlan Nat := ⟨.push, channel, some basis, #[700, 701], messages, updates, none, ⟨42, some 12⟩⟩
  match name with
  | "original" => some base
  | "difference" => some { base with origin := .difference }
  | "long" => some { base with origin := .tooLong }
  | "reset" => some { base with origin := .reset }
  | "channel" => some { base with channel := ⟨8⟩ }
  | "unguarded" => some { base with guard := none }
  | "guardPts" => some { base with guard := some ⟨39, some 12⟩ }
  | "guardInvalidated" => some { base with guard := some ⟨40, none⟩ }
  | "sourcesOrder" => some { base with sources := #[701, 700] }
  | "messageOrder" => some { base with messages := #[later, record] }
  | "messagePeer" => some { base with messages := #[{ record with key := ⟨.chat ⟨7⟩, 21⟩ }, later] }
  | "messageId" => some { base with messages := #[{ record with key := ⟨.channel channel, 19⟩ }, later] }
  | "messageDate" => some { base with messages := #[{ record with date := 104 }, later] }
  | "messageEdit" => some { base with messages := #[{ record with editDate := some 0 }, later] }
  | "messageValue" => some { base with messages := #[{ record with content := 109 }, later] }
  | "updateOrder" => some { base with updates := #[deletion, message] }
  | "spanEnd" => some { base with updates := #[{ message with span := some ⟨42, 1⟩ }, deletion] }
  | "spanCount" => some { base with updates := #[{ message with span := some ⟨41, 2⟩ }, deletion] }
  | "updateNested" => some { base with updates := #[{ message with kind := .newMessage { record with editDate := some 107 } }, deletion] }
  | "updateKind" => some { base with updates := #[{ message with kind := .edit record }, deletion] }
  | "updateValue" => some { base with updates := #[{ message with content := 209 }, deletion] }
  | "deleteOrder" => some { base with updates := #[message, { deletion with kind := .delete #[23, 22] }] }
  | "wholeHole" => some { base with hole := some none }
  | "topHole" => some { base with hole := some (some 21) }
  | "zeroHole" => some { base with hole := some (some 0) }
  | "statePts" => some { base with state := ⟨43, some 12⟩ }
  | "stateInvalidated" => some { base with state := ⟨42, some 0⟩ }
  | _ => none

private def answerOf (name : String) : Option (Answer Nat) :=
  match name with
  | "diff" => some (.difference 42 true (some 9) messages updates 901)
  | "diffPts" => some (.difference 43 true (some 9) messages updates 901)
  | "diffPartial" => some (.difference 42 false (some 9) messages updates 901)
  | "diffTimeout" => some (.difference 42 true none messages updates 901)
  | "diffMessages" => some (.difference 42 true (some 9) #[later, record] updates 901)
  | "diffUpdates" => some (.difference 42 true (some 9) messages #[message, { deletion with content := 203 }] 901)
  | "diffContent" => some (.difference 42 true (some 9) messages updates 902)
  | "long" => some (.tooLong (some 42) (some 21) (some 9) messages 902)
  | "longNoPts" => some (.tooLong none (some 21) (some 9) messages 902)
  | "longNoTop" => some (.tooLong (some 42) none (some 9) messages 902)
  | "longNoTimeout" => some (.tooLong (some 42) (some 21) none messages 902)
  | "longMessages" => some (.tooLong (some 42) (some 21) (some 9) #[later] 902)
  | "longContent" => some (.tooLong (some 42) (some 21) (some 9) messages 903)
  | "dialog" => some (.dialog (some 42) (some 21) messages 903)
  | "dialogNoPts" => some (.dialog none (some 21) messages 903)
  | "dialogZeroTop" => some (.dialog (some 42) (some 0) messages 903)
  | "dialogMessage" => some (.dialog (some 42) (some 21) #[record, { later with content := 106 }] 903)
  | "dialogContent" => some (.dialog (some 42) (some 21) messages 904)
  | "unavailable" => some .unavailable
  | "transient" => some (.failed .transient)
  | "flood" => some (.failed (.floodWait 30))
  | "floodLater" => some (.failed (.floodWait 31))
  | "error" => some (.failed (.definite 400 "CHANNEL_INVALID"))
  | "errorCode" => some (.failed (.definite 401 "CHANNEL_INVALID"))
  | "errorText" => some (.failed (.definite 400 "CHANNEL_PRIVATE"))
  | _ => none

private def groupOf (name : String) (id : ChannelId) : Option (ChannelGroup Nat) :=
  match name with
  | "updates" => some (.updates id (some basis) true updates)
  | "changed" => some (.updates id (some basis) true #[message, { deletion with kind := .delete #[22, 24] }])
  | "noState" => some (.updates id none true updates)
  | "unreachable" => some (.updates id (some basis) false updates)
  | "long" => some (.tooLong id (some basis) true (some 42))
  | "noHint" => some (.tooLong id (some basis) true none)
  | _ => none

private def effect (kind : String) (token : Token) : Option (Effect Nat) := do
  match kind with
  | "read" => return .readState token channel
  | "send" => return .send token (.dialog channel)
  | "commit" => return .commit token (← planOf "original")
  | "timer" => return .startTimer token 200
  | "settled" => return .resetsSettled
  | _ => none

private def opt (value : Option Nat) : String := (value.map toString).getD "-"

private def storedOf (text : String) : Option ChannelState := do
  match text.splitOn "." with
  | [pts, invalidated] => return ⟨← pts.toNat?, invalidated.toNat?⟩
  | _ => none

private def storedText (value : Option ChannelState) : String :=
  (value.map fun s => s!"{s.pts}.{opt s.invalidated}").getD "-"

private def requestText : Request → String
  | .difference channel pts limit => s!"diff/{channel.id}/{pts}/{limit}"
  | .dialog channel => s!"dialog/{channel.id}"

private def originText : PlanOrigin → String
  | .push => "push"
  | .difference => "diff"
  | .tooLong => "long"
  | .reset => "reset"

private def peerText : PeerId → String
  | .user id => s!"u{id.id}"
  | .chat id => s!"g{id.id}"
  | .channel id => s!"c{id.id}"

private def recordText (value : MessageRecord Nat) : String :=
  s!"{peerText value.key.peer}/{value.key.id}/{value.date}/{opt value.editDate}/{value.content}"

private def kindText : UpdateKind Nat → String
  | .newMessage value => s!"new({recordText value})"
  | .edit value => s!"edit({recordText value})"
  | .delete ids => "delete(" ++ String.intercalate "." (ids.toList.map toString) ++ ")"
  | .webPage => "web"
  | .other => "other"

private def updateText (value : UpdateRecord Nat) : String :=
  let span := (value.span.map fun s => s!"{s.last}/{s.count}").getD "-"
  s!"{span}/{kindText value.kind}/{value.content}"

private def holeText : Option (Option Nat) → String
  | none => "-"
  | some none => "*"
  | some (some value) => toString value

private def planText (plan : WritePlan Nat) : String :=
  let sources := String.intercalate "+" (plan.sources.toList.map toString)
  let records := String.intercalate "+" (plan.messages.toList.map recordText)
  let changes := String.intercalate "+" (plan.updates.toList.map updateText)
  s!"{originText plan.origin}/{plan.channel.id}/{storedText plan.guard}>{storedText (some plan.state)}:hole={holeText plan.hole}:sources=[{sources}]:messages=[{records}]:updates=[{changes}]"

private def effectText : Effect Nat → String
  | .readState token id => s!"read:{token.n}:{id.id}"
  | .send token request => s!"send:{token.n}:{requestText request}"
  | .commit token plan => s!"commit:{token.n}:{planText plan}"
  | .startTimer token ms => s!"timer:{token.n}:{ms}"
  | .resetsSettled => "settled"

private def runningText : Option Running → String
  | none => "-"
  | some (.read token reset) => s!"read:{token.n}:{reset}"
  | some (.request token request basis failures) => s!"request:{token.n}:{requestText request}:{storedText basis}:{failures}"
  | some (.retry token request basis failures) => s!"retry:{token.n}:{requestText request}:{storedText basis}:{failures}"
  | some (.commit token planned _) => s!"commit:{token.n}:{storedText (some planned)}"

private def eventOf (text : String) : Option (Input Nat) := do
  match text.splitOn "~" with
  | ["open", id] => return .opened ⟨← id.toNat?⟩
  | ["reset", id] => return .resetAsked [⟨← id.toNat?⟩] true
  | ["read", token, stored] => return .stateRead ⟨← token.toNat?⟩ (storedOf stored)
  | ["answer", token, request, answer] => return .answered ⟨← token.toNat?⟩ (← requestOf request) (← answerOf answer)
  | ["done", token] => return .committed ⟨← token.toNat?⟩ .applied
  | ["reject", token, stored] => return .committed ⟨← token.toNat?⟩ (.rejected (storedOf stored))
  | ["timer", token] => return .timerFired ⟨← token.toNat?⟩
  | _ => none

private def flow (limit : Nat) (inputs : List (Input Nat)) : String :=
  let result := inputs.foldl (fun acc event => acc.andThen (·.step event)) (Stepped.none (initial { limit }))
  let state := result.state
  let observed := state.get channel
  let effects := String.intercalate ";" (result.effects.toList.map effectText)
  let asked := String.intercalate "," (state.accountAsked.map fun id => toString id.id)
  s!"{effects}|stored={storedText observed.stored};waiting={runningText observed.running};excluded={observed.excluded};next={state.nextToken};asked=[{asked}]"

private def observe (text : String) : Option String := do
  match text.splitOn ":" with
  | ["request", value] => return toString (← requestOf value).channel.id
  | ["reqeq", left, right] => return toString (decide ((← requestOf left) = (← requestOf right)))
  | ["group", kind, id] => return toString (← groupOf kind ⟨← id.toNat?⟩).channel.id
  | ["groupeq", a, aid, b, bid] => return toString (decide ((← groupOf a ⟨← aid.toNat?⟩) = (← groupOf b ⟨← bid.toNat?⟩)))
  | ["effect", kind, nonce] =>
    let value ← effect kind ⟨← nonce.toNat?⟩
    return opt (value.token?.map (·.n))
  | ["plan", a, b] => return toString (decide ((← planOf a) = (← planOf b)))
  | ["answer", a, b] => return toString (decide ((← answerOf a) = (← answerOf b)))
  | ["inputeq", a, b] => return toString (decide ((← eventOf a) = (← eventOf b)))
  | ["decision", kind, old, pts, top] =>
    let pts ← pts.toNat?
    let old := storedOf old
    match kind with
    | "diff" => return planText (differencePlan channel old pts messages updates 901)
    | "long" => return planText (tooLongPlan channel old pts top.toNat? messages 902)
    | "reset" => return planText (resetPlan channel old pts top.toNat? messages 903)
    | _ => none
  | ["flow", limit, inputs] => return flow (← limit.toNat?) (← (inputs.splitOn ",").mapM eventOf)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result

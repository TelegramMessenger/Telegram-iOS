import SyncCore.One.Step

open SyncCore

private def channelInput (text : String) : Option (Channels.Input Nat) := do
  match text.splitOn ":" with
  | ["watch", id] => return .watched ⟨← id.toNat?⟩
  | ["unwatch", id] => return .unwatched ⟨← id.toNat?⟩
  | ["open", id] => return .opened ⟨← id.toNat?⟩
  | ["sight", id] => return .sighted ⟨← id.toNat?⟩
  | ["timer", token] => return .timerFired ⟨← token.toNat?⟩
  | ["read", token, pts, invalidated] =>
    return .stateRead ⟨← token.toNat?⟩ (some ⟨← pts.toNat?, some (← invalidated.toNat?)⟩)
  | ["push", id, pts, invalidated, last, count, content, source] =>
    let record : UpdateRecord Nat := ⟨some ⟨← last.toNat?, ← count.toNat?⟩, .other, ← content.toNat?⟩
    return .pushed (.updates ⟨← id.toNat?⟩ (some ⟨← pts.toNat?, some (← invalidated.toNat?)⟩) true #[record])
      (← source.toNat?)
  | ["reset", ids] =>
    return .resetAsked (← (ids.splitOn ",").mapM fun id => ChannelId.mk <$> id.toNat?) true
  | ["private", token, id, pts, limit] =>
    return .answered ⟨← token.toNat?⟩ (.difference ⟨← id.toNat?⟩ (← pts.toNat?) (← limit.toNat?)) .unavailable
  | ["stale", token, id, pts, limit, timeout, source] =>
    let pts ← pts.toNat?
    return .answered ⟨← token.toNat?⟩ (.difference ⟨← id.toNat?⟩ pts (← limit.toNat?))
      (.difference pts true (some (← timeout.toNat?)) #[] #[] (← source.toNat?))
  | ["dialog", token, id, pts, top, date, edit, content, source] =>
    let id : ChannelId := ⟨← id.toNat?⟩
    let top ← top.toNat?
    let message : MessageRecord Nat := ⟨⟨.channel id, top⟩, ← date.toNat?, some (← edit.toNat?), ← content.toNat?⟩
    return .answered ⟨← token.toNat?⟩ (.dialog id)
      (.dialog (some (← pts.toNat?)) (some top) #[message] (← source.toNat?))
  | ["applied", token] => return .committed ⟨← token.toNat?⟩ .applied
  | ["dialogPrivate", token, id] => return .answered ⟨← token.toNat?⟩ (.dialog ⟨← id.toNat?⟩) .unavailable
  | _ => none

@[noinline, nospecialize]
private def stepped (step : σ → ι → α) (state : σ) (input : ι) : α := step state input

private def wire [Repr α] (value : α) : String :=
  String.intercalate " " ((((repr value).pretty 1000000).replace "\n" " ").splitOn " " |>.filter (· != ""))

private def replay (limit : Nat) (events : List String) : Option String := do
  let mut state : Channels.State Nat := Channels.initial { limit }
  let mut frames := #[]
  for event in events do
    let input ← channelInput event
    let result := stepped Channels.State.step state input
    state := result.state
    frames := frames.push (wire result)
  return String.intercalate "\t" frames.toList

private def accountOrChannelInput (event : String) : Option (Sync.Input Nat) := do
  match event.splitOn ":" with
  | ["launch"] => return .account .launched
  | ["poll", token, pts, qts, date, seq, limit] =>
    let stored : AccountState := ⟨← pts.toNat?, ← qts.toNat?, ← date.toNat?, ← seq.toNat?⟩
    return .account (.pollInputs ⟨← token.toNat?⟩ ⟨some stored, some (← limit.toNat?)⟩)
  | ["empty", token, date, seq, source] =>
    return .account (.answered ⟨← token.toNat?⟩ (.differenceEmpty (← date.toNat?) (← seq.toNat?) (← source.toNat?)))
  | ["accountCommit", token, events] =>
    return .account (.committed ⟨← token.toNat?⟩ (.applied (some (← events.toNat?)) false))
  | ["ack", token, taken] =>
    if taken != "true" && taken != "false" then none
    else return .account (.chainEnded ⟨← token.toNat?⟩ (taken == "true"))
  | ["settled"] => return .account (.channelResetsEnded none)
  | ["dispatched", token] => return .account (.dispatched ⟨← token.toNat?⟩ none)
  | _ => return .channels (← channelInput event)

private def coordinatorEffect (effect : One.Effect Nat) : Option String :=
  match effect with
  | .machine (.channels effect) => some (wire effect)
  | .machine (.account effect) => some (wire effect)
  | .machine (.priority effect) => some (wire effect)
  | .chainStarted => some "chainStarted"
  | .readFirstPage chain => some s!"readFirstPage {wire chain}"
  | .chainEnded token taken => some s!"chainEnded {wire token} {taken}"
  | .channelResetsEnded => some "channelResetsEnded"
  | .released capped => some s!"released {capped}"
  | _ => none

private def replayCoordinator (limit gap : Nat) (events : List String) : Option String := do
  let mut state : One.State Nat := One.initial { kind := .mainApp, channelLimit := limit, gapWaitMillis := gap }
  if events.isEmpty then return wire state
  let mut frames := #[]
  for event in events do
    let input ← accountOrChannelInput event
    let result := stepped One.State.stepNow state input
    state := result.state
    let effects ← result.effects.toList.mapM coordinatorEffect
    frames := frames.push (String.intercalate " ^ " (wire state :: effects))
  return String.intercalate "\t" frames.toList

private def evaluate (arg : String) : Option String := do
  match arg.splitOn ";" with
  | "coordinator" :: limit :: gap :: events => replayCoordinator (← limit.toNat?) (← gap.toNat?) events
  | limit :: events => replay (← limit.toNat?) events
  | [] => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := evaluate arg | throw (IO.userError s!"Invalid peer history {arg}")
    IO.println result

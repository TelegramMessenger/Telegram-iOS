import SyncCore.Sync

open SyncCore

private def pieces (s sep : String) : List String :=
  if s == "-" then [] else s.splitOn sep

private def readOptional (parse : String → Option α) (s : String) : Option (Option α) :=
  if s == "-" then some none else some <$> parse s

private def flag : String → Option Bool
  | "1" => some true
  | "0" => some false
  | _ => none

private def accountState (s : String) : Option AccountState := do
  match s.splitOn "." with
  | [p, q, d, n] => return ⟨← p.toNat?, ← q.toNat?, ← d.toNat?, ← n.toNat?⟩
  | _ => none

private def channelState (s : String) : Option Channels.ChannelState := do
  match s.splitOn "." with
  | [p] => return ⟨← p.toNat?, none⟩
  | [p, i] => return ⟨← p.toNat?, some (← i.toNat?)⟩
  | _ => none

private def message (n : Nat) : MessageRecord Nat :=
  ⟨⟨.user ⟨201⟩, n⟩, 0, none, n⟩

private def update (s : String) : Option (UpdateRecord Nat) := do
  match s.splitOn "." with
  | ["m", n, count] =>
    let n ← n.toNat?
    return ⟨some ⟨n, ← count.toNat?⟩, .newMessage (message n), n⟩
  | ["w", n] =>
    let n ← n.toNat?
    return ⟨some ⟨n, 1⟩, .webPage, 1000 + n⟩
  | ["q", n] =>
    let n ← n.toNat?
    return ⟨some ⟨n, 1⟩, .other, 2000 + n⟩
  | ["u", n] =>
    let n ← n.toNat?
    return ⟨some ⟨n, 1⟩, .other, n⟩
  | ["o", n] => return ⟨none, .other, 3000 + (← n.toNat?)⟩
  | ["d", n] => return ⟨none, .other, 4000 + (← n.toNat?)⟩
  | _ => none

private def updates (s : String) : Option (Array (UpdateRecord Nat)) :=
  List.toArray <$> (pieces s ",").mapM update

private def group (s : String) : Option (UpdateGroup Nat) := do
  match s.splitOn "/" with
  | ["p", us, h] => return .withPts (← updates us) (← h.toNat?)
  | ["q", us, h] => return .withQts (← updates us) (← h.toNat?)
  | ["s", us, last, count, date, h] =>
    return .withSeq (← updates us) ⟨← last.toNat?, ← count.toNat?⟩ (← date.toNat?) (← h.toNat?)
  | ["d", us, date, h] => return .withDate (← updates us) (← date.toNat?) (← h.toNat?)
  | ["pts", last, count, h] => return .updatePts ⟨← last.toNat?, ← count.toNat?⟩ (← h.toNat?)
  | ["reset"] => return .reset
  | ["covered"] => return .coveredReset
  | _ => none

private def groups (s : String) : Option (Array (UpdateGroup Nat)) :=
  List.toArray <$> (pieces s "+").mapM group

private def failure (s : List String) : Option RequestError := do
  match s with
  | ["transient"] => return .transient
  | ["flood", seconds] => return .floodWait (← seconds.toNat?)
  | ["definite", code, text] => return .definite (← code.toNat?) text
  | _ => none

private def channelRequest (id pts : String) : Option Channels.Request := do
  let id : ChannelId := ⟨← id.toNat?⟩
  if pts == "-" then return .dialog id
  return .difference id (← pts.toNat?) 100

private def channelAnswer (s : List String) : Option (Channels.Answer Nat) := do
  match s with
  | ["unavailable"] => return .unavailable
  | ["diff", pts, final, timeout, source] =>
    return .difference (← pts.toNat?) (← flag final) (← readOptional String.toNat? timeout) #[] #[] (← source.toNat?)
  | ["long", pts, top, source] =>
    return .tooLong (← readOptional String.toNat? pts) (← readOptional String.toNat? top) none #[] (← source.toNat?)
  | ["dialog", pts, source] =>
    return .dialog (← readOptional String.toNat? pts) none #[] (← source.toNat?)
  | "fail" :: error => return .failed (← failure error)
  | _ => none

private def channelInput (s : String) : Option (Channels.Input Nat) := do
  match s.splitOn ":" with
  | ["push", id, stored, reachable, us, source] =>
    return .pushed (.updates ⟨← id.toNat?⟩ (← readOptional channelState stored) (← flag reachable) (← updates us)) (← source.toNat?)
  | ["hint", id, stored, hint, source] =>
    return .pushed (.tooLong ⟨← id.toNat?⟩ (← readOptional channelState stored) true (← readOptional String.toNat? hint)) (← source.toNat?)
  | ["read", t, stored] => return .stateRead ⟨← t.toNat?⟩ (← readOptional channelState stored)
  | "answer" :: t :: id :: pts :: answer =>
    return .answered ⟨← t.toNat?⟩ (← channelRequest id pts) (← channelAnswer answer)
  | ["applied", t] => return .committed ⟨← t.toNat?⟩ .applied
  | ["rejected", t, found] => return .committed ⟨← t.toNat?⟩ (.rejected (← readOptional channelState found))
  | ["reset", ids, context] => return .resetAsked (← (pieces ids ",").mapM fun id => ChannelId.mk <$> id.toNat?) (← flag context)
  | ["timer", t] => return .timerFired ⟨← t.toNat?⟩
  | ["watch", id] => return .watched ⟨← id.toNat?⟩
  | ["unwatch", id] => return .unwatched ⟨← id.toNat?⟩
  | ["sight", id] => return .sighted ⟨← id.toNat?⟩
  | ["open", id] => return .opened ⟨← id.toNat?⟩
  | ["store", id, stored] => return .storeChanged ⟨← id.toNat?⟩ (← readOptional channelState stored)
  | _ => none

private def accountAnswer (s : List String) : Option (Account.Answer Nat) := do
  match s with
  | ["empty", date, seq, h] => return .differenceEmpty (← date.toNat?) (← seq.toNat?) (← h.toNat?)
  | ["long", pts] => return .differenceTooLong (← pts.toNat?)
  | ["first", state] => return .firstPage (← accountState state)
  | "fail" :: error => return .failed (← failure error)
  | [kind, state, h, messages] =>
    let state ← accountState state
    let h ← h.toNat?
    let ms := (← (pieces messages ",").mapM String.toNat?).toArray.map message
    if kind == "full" then return .difference ms #[] state h
    if kind == "slice" then return .differenceSlice ms #[] state h
    none
  | _ => none

private def accountInput (s : String) : Option (Account.Input Nat) := do
  match s.splitOn ":" with
  | ["launch"] => return .launched
  | ["store", state] => return .storeChanged (← readOptional accountState state)
  | ["poll", t, state, limit] =>
    return .pollInputs ⟨← t.toNat?⟩ ⟨← readOptional accountState state, ← readOptional String.toNat? limit⟩
  | ["push", gs, h] => return .pushed (← groups gs) (← h.toNat?)
  | "answer" :: t :: answer => return .answered ⟨← t.toNat?⟩ (← accountAnswer answer)
  | ["applied", t, e, force] => return .committed ⟨← t.toNat?⟩ (.applied (← readOptional String.toNat? e) (← flag force))
  | ["rejected", t, state] => return .committed ⟨← t.toNat?⟩ (.rejected (← readOptional accountState state))
  | ["discarded", t] => return .committed ⟨← t.toNat?⟩ .discarded
  | ["timer", t] => return .timerFired ⟨← t.toNat?⟩
  | ["resetDone", t, state] => return .resetDone ⟨← t.toNat?⟩ (← readOptional accountState state)
  | ["ended", t, taken] => return .chainEnded ⟨← t.toNat?⟩ (← flag taken)
  | ["settled", e] => return .channelResetsEnded (← readOptional String.toNat? e)
  | ["dispatched", t, e] => return .dispatched ⟨← t.toNat?⟩ (← readOptional String.toNat? e)
  | ["custom", n] => return .customAdded (← n.toNat?)
  | ["customDone", t] => return .customDone ⟨← t.toNat?⟩
  | ["barrier", n] => return .barrierAdded (← n.toNat?)
  | ["remove", n] => return .barrierRemoved (← n.toNat?)
  | ["probed", t] => return .probed ⟨← t.toNat?⟩
  | ["prebuilt", n] => return .prebuiltAdded (← n.toNat?)
  | _ => none

@[noinline, nospecialize]
private def call (f : α → β → γ) (a : α) (b : β) : γ := f a b

@[noinline, nospecialize]
private def wire [Repr α] (value : α) : String :=
  let raw := ((repr value).pretty 1000000).replace "\n" " " |>.replace "SyncCore." ""
  String.intercalate " " ((raw.splitOn " ").filter (· != ""))

private def accountFrames (mode : String) (events : List String) : Option String := do
  let mut state : Account.State Nat := Account.initial { kind := if mode == "ext" then .notificationExtension else .mainApp }
  let mut frames := #[wire state]
  for event in events do
    if event == "extensionPolicy" then
      state := {state with policy := {kind := .notificationExtension}}
      frames := frames.push (wire state)
    else if let ["seedDispatch", payload] := event.splitOn ":" then
      let payload ← payload.toNat?
      state := {state with queue := state.queue ++ [{op := .dispatchEvents #[payload], running := none}]}
      frames := frames.push (wire state)
    else
      let input ← accountInput event
      let step := if mode == "direct" then Account.State.step else Account.State.stepByPolicy
      let result := call step state input
      state := result.state
      frames := frames.push (String.intercalate "~" ([wire state, wire state.stored,
        wire (state.queue.map (·.op)), wire state.status, toString state.resets] ++ result.effects.toList.map wire))
  return String.intercalate "\t" frames.toList

private def channelFrames (mode seed watched : String) (events : List String) : Option String := do
  let watched : ChannelId := ⟨← watched.toNat?⟩
  let mut state : Channels.State Nat := Channels.initial { kind := if mode == "ext" then .notificationExtension else .mainApp }
  if seed != "-" then
    state := state.set watched { stored := some (← channelState seed) }
  let mut frames := #[wire state]
  for event in events do
    let input ← channelInput event
    let result := call Channels.State.step state input
    state := result.state
    let row := state.get watched
    frames := frames.push (String.intercalate "~" ([wire state, wire row.stored, wire state.accountAsked,
      toString row.excluded, toString row.idle] ++ result.effects.toList.map wire))
  return String.intercalate "\t" frames.toList

private def evaluate (s : String) : Option String := do
  match s.splitOn ";" with
  | ["sequence", stored, input] =>
    let result := call Account.sequence (← accountState stored) (← groups input)
    return String.intercalate "~" [wire result.updates, wire result.merges, wire result.updatesDate,
      wire result.state, toString result.advanced, toString result.missingUpdates, toString result.hadReset,
      wire result.followUp]
  | "account" :: mode :: events => accountFrames mode events
  | "channel" :: mode :: seed :: watched :: events => channelFrames mode seed watched events
  | ["channelDelay", n] => return toString (Channels.retryDelay (← n.toNat?))
  | ["launchBatch"] => return wire Account.Request.firstLaunchBatch
  | ["syncChannel", event] =>
    return wire ((call Sync.State.step (Sync.initial {} {}) (.channels (← channelInput event))).effects)
  | ["syncAccount", event] =>
    return wire ((call Sync.State.step (Sync.initial {} {}) (.account (← accountInput event))).effects)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := evaluate arg | throw (IO.userError s!"Invalid guard probe input {arg}")
    IO.println result

import SyncCore.Outbox.Host

open SyncCore SyncCore.Outbox

private def tagOf : String → Option Tag
  | "pinnedChats" => some .pinnedChats
  | "pinnedSavedChats" => some .pinnedSavedChats
  | "groupedPeers" => some .groupedPeers
  | "installedStickers" => some .installedStickers
  | "installedMasks" => some .installedMasks
  | "installedEmoji" => some .installedEmoji
  | "featuredSeen" => some .featuredSeen
  | "savedStickers" => some .savedStickers
  | "savedGifs" => some .savedGifs
  | "recentStickers" => some .recentStickers
  | "consumeContents" => some .consumeContents
  | "drafts" => some .drafts
  | "cloudRemove" => some .cloudRemove
  | "viewedStories" => some .viewedStories
  | "chatListFilters" => some .chatListFilters
  | "appLog" => some .appLog
  | "peerStories" => some .peerStories
  | "localization" => some .localization
  | "emojiKeywords" => some .emojiKeywords
  | _ => none

private def threadOf (peer thread : String) : Option EntryKey := do
  let thread ← if thread == "-" then some none else thread.toNat?.map some
  return .thread (← peer.toNat?) thread

private def slotOf (s : String) : Option Slot := do
  let tag :: fields := s.splitOn "." | none
  let key ← match fields with
    | ["global"] => some EntryKey.global
    | ["peer", peer] => peer.toNat?.map EntryKey.peer
    | ["thread", peer, thread] => threadOf peer thread
    | ["folder", folder] => folder.toNat?.map EntryKey.folder
    | ["language", code] => code.toNat?.map EntryKey.language
    | _ => none
  return ⟨← tagOf tag, key⟩

private def entryOf (slot first last : String) : Option Entry := do
  return ⟨← slotOf slot, ← first.toNat?, ← last.toNat?⟩

private def changeOf : String → Option Bool
  | "edit" => some false
  | "pull" => some true
  | _ => none

private def tokenOf (s : String) : Option Token := s.toNat?.map Token.mk

private def inputOf (payloadOf : String → Option H) (fields : List String) : Option (Input H) := do
  match fields with
  | ["add", slot, first, last, kind] =>
    return .added (← entryOf slot first last) (← changeOf kind)
  | ["remove", slot] => return .removed (← slotOf slot)
  | "ok" :: token :: payload => return .answered (← tokenOf token) (.ok (← payloadOf (String.intercalate ":" payload)))
  | ["transient", token] => return .answered (← tokenOf token) (.failed .transient)
  | ["flood", token, seconds] => return .answered (← tokenOf token) (.failed (.floodWait (← seconds.toNat?)))
  | "reject" :: token :: code :: reason =>
    return .answered (← tokenOf token) (.failed (.definite (← code.toNat?) (String.intercalate ":" reason)))
  | ["committed", token] => return .committed (← tokenOf token)
  | ["timer", token] => return .timerFired (← tokenOf token)
  | _ => none

private def keyText : EntryKey → String
  | .global => "global"
  | .peer peer => s!"peer.{peer}"
  | .thread peer thread => s!"thread.{peer}.{(thread.map toString).getD "-"}"
  | .folder folder => s!"folder.{folder}"
  | .language code => s!"language.{code}"

private def slotText (slot : Slot) : String :=
  let tag := ((reprStr slot.tag).splitOn ".").getLastD ""
  s!"{tag}.{keyText slot.key}"

private def entryText (entry : Entry) : String :=
  s!"{slotText entry.slot}/{entry.first}/{entry.last}"

private def errorText : RequestError → String
  | .transient => "transient"
  | .floodWait seconds => s!"flood/{seconds}"
  | .definite code reason => s!"definite/{code}/{reason}"

private def effectText (payloadText : H → String) : Effect H → String
  | .send token entry => s!"send:{token.n}:{entryText entry}"
  | .commit token request (.applied entry payload) =>
    s!"commit:{token.n}:{request.n}:{entryText entry}:applied/{payloadText payload}"
  | .commit token request (.rejected entry error) =>
    s!"commit:{token.n}:{request.n}:{entryText entry}:rejected/{errorText error}"
  | .startTimer token delay => s!"timer:{token.n}:{delay}"
  | .cancel token => s!"cancel:{token.n}"

private def call (step : State → Input H → State × Array (Effect H))
    (payloadOf : String → Option H) (payloadText : H → String) (state : State)
    (command : String) : Option (State × String) := do
  match command.splitOn ":" with
  | ["status", slot] =>
    let slot ← slotOf slot
    return (state, s!"{state.token.n}:{state.busy slot}:{state.backingOff slot}:{state.failuresOf slot}:{state.foreground}")
  | ["want"] => return (state, (state.nextWant.map entryText).getD "-")
  | ["entry", slot, first, last] =>
    let entry ← entryOf slot first last
    return (state, s!"{state.covers entry}:{state.ready entry}")
  | fields =>
    let (next, effects) := step state (← inputOf payloadOf fields)
    return (next, "[" ++ String.intercalate "," (effects.toList.map (effectText payloadText)) ++ "]")

private def run (initialState : State) (step : State → Input H → State × Array (Effect H))
    (payloadOf : String → Option H) (payloadText : H → String) (commands : List String) : Option String := do
  let mut state := initialState
  let mut trace := #[]
  for command in commands do
    let (next, result) ← call step payloadOf payloadText state command
    state := next
    trace := trace.push result
  return String.intercalate "|" trace.toList

private def observe (arg : String) : Option String := do
  let mode :: commands := arg.splitOn ";" | none
  match mode with
  | "step" =>
    run initial (fun state input => let result := state.step input; (result.state, result.effects))
      some id commands
  | "host" =>
    run Host.outboxInitial Host.outboxStep (fun _ => none) (fun _ => "handle") commands
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result

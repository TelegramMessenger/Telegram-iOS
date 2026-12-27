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

private def event (s : String) : Option (Input String) :=
  inputOf some (s.splitOn ":")

private def run (s : String) : Option (Stepped String) := do
  let events ← (s.splitOn ";").mapM event
  return events.foldl (fun st e => st.state.step e) (Stepped.none initial)

@[noinline, nospecialize]
private def equal [DecidableEq α] (a b : α) : String :=
  toString (decide (a = b))

private def trace (script : String) : Option String := do
  let mut s := initial
  let mut rows := #[]
  for command in script.splitOn ";" do
    match command with
    | "queue" => rows := rows.push (String.intercalate "," (s.wanted.map entryText))
    | "waiting" =>
      rows := rows.push (String.intercalate "," (s.waiting.map fun w =>
        s!"{slotText w.slot}/{(w.timer.map fun t => toString t.n).getD "-"}/{w.failures}"))
    | "running" =>
      rows := rows.push (String.intercalate "," (s.running.map fun o =>
        s!"{entryText o.entry}/{o.token.n}/{o.request.n}/{o.failures}"))
    | _ =>
      let next := s.step (← event command)
      rows := rows.push (String.intercalate "," (next.effects.toList.map (effectText id)))
      s := next.state
  return String.intercalate "|" rows.toList

private def observe (arg : String) : Option String := do
  match arg.splitOn "|" with
  | ["trace", script] => trace script
  | ["policy", tag] =>
    let rule := (← tagOf tag).rule
    return s!"{rule.coalescing.merges}/{rule.coalescing.supersedes}/{rule.cancels}"
  | ["rule", a, b] => return equal (← tagOf a).rule (← tagOf b).rule
  | ["key", a, b] => return equal (← slotOf a).key (← slotOf b).key
  | ["input", a, b] => return equal (← event a) (← event b)
  | ["answer", a, b] =>
    let .answered _ x ← event a | none
    let .answered _ y ← event b | none
    return equal x y
  | ["result", a, b] => return equal (← run a) (← run b)
  | ["state", a, b] => return equal (← run a).state (← run b).state
  | ["effect", a, b] => return equal (← run a).effects (← run b).effects
  | ["plan", a, b] =>
    let .commit _ _ x ← (← run a).effects[0]? | none
    let .commit _ _ y ← (← run b).effects[0]? | none
    return equal x y
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result

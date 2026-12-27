import SyncCore.Priority.Host
import SyncCore.Outbox.Host

open SyncCore

private def num (s : String) : Nat := s.toNat?.getD 0

private def labels (items : List String) : String :=
  if items.isEmpty then "-" else String.intercalate "+" items

private def channels : Channels.State Handle :=
  { policy := {}, accountAsked := [], nextToken := 32,
    channels := [(⟨2⟩, { running := some (.read ⟨30⟩ true) }),
                 (⟨3⟩, { running := some (.read ⟨31⟩ false) }),
                 (⟨4⟩, { excluded := true, wantPoll := true }),
                 (⟨5⟩, { wantReset := true }),
                 (⟨6⟩, { viewTimer := some ⟨29⟩ })] }

private def showPriority : Priority.Effect → String
  | .hold .background => "hold"
  | .release .background capped => if capped then "timeout" else "release"
  | .startTimer t ms => s!"timer{t.n}:{ms}"
  | .status .catchingUp => "catch"
  | .status .chatListCurrent => "current"
  | .status .idle => "idle"
  | _ => "other"

private def priorityFlow (mode cap : String) (steps : List String) : String := Id.run do
  let mut state := Priority.Host.priorityInitial (mode == "ext") (num cap)
  let mut events : Array String := #[]
  for item in steps do
    let input : Priority.Input := match item with
      | "begin" => .chainStarted
      | "end" => .chainEnded
      | "idle" => .idle
      | "clear" => .pending []
      | "busy" => .firstPage [⟨3⟩] false (Priority.Host.channelsPending channels #[⟨3⟩]).toList
      | "quiet" => .firstPage [⟨4⟩, ⟨6⟩] false (Priority.Host.channelsPending channels #[⟨4⟩, ⟨6⟩]).toList
      | value => .timerFired ⟨num value⟩
    let (next, effects) := Priority.Host.priorityStep state input
    state := next
    events := events.push (labels (effects.toList.map showPriority))
  return String.intercalate "|" events.toList ++ s!"/{state.held}/{state.nextToken}"

private def showOutbox : Outbox.Effect Handle → String
  | .send t e => s!"send{t.n}:{e.first}-{e.last}"
  | .commit t request _ => s!"commit{t.n}:{request.n}"
  | .cancel t => s!"cancel{t.n}"
  | .startTimer t ms => s!"timer{t.n}:{ms}"

private def outboxFlow (kind : String) (steps : List String) : String := Id.run do
  let slot : Outbox.Slot := if kind == "draft" then ⟨.drafts, .thread 33 none⟩ else ⟨.chatListFilters, .global⟩
  let mut state := Outbox.Host.outboxInitial
  let mut events : Array String := #[]
  for item in steps do
    let input : Outbox.Input Handle := match item.splitOn ":" with
      | ["fire", n] => .timerFired ⟨num n⟩
      | ["fail", n] => .answered ⟨num n⟩ (.failed .transient)
      | ["drop"] => .removed slot
      | _ => .added ⟨slot, num item, num item⟩ false
    let (next, effects) := Outbox.Host.outboxStep state input
    state := next
    events := events.push (labels (effects.toList.map showOutbox))
  return String.intercalate "|" events.toList ++ s!"/{state.running.length}/{state.wanted.length}/{state.waiting.length}"

private def observe (arg : String) : String :=
  match arg.splitOn " " with
  | "page" :: token :: ids =>
    let page := (ids.map fun id => ChannelId.mk (num id)).toArray
    let pending := Priority.Host.channelsPending channels page
    let reads := page.toList.map fun id => toString (Priority.Host.resetRead channels ⟨num token⟩ id)
    labels (pending.toList.map fun c => toString c.id) ++ "/" ++ labels reads
  | ["held", kind] =>
    let sources : List History.Source := [.opener, .preload, .view, .thread, .validation, .sparse]
    let tags : List Outbox.Tag := [.drafts, .installedMasks, .savedStickers, .installedEmoji, .appLog, .pinnedChats]
    let history := sources.map fun src => toString (Priority.Host.historySourceHeld src)
    let outbox := tags.map fun tag => toString (Priority.Host.outboxEntryHeld tag (kind == "pull"))
    labels history ++ "/" ++ labels outbox
  | "outbox" :: kind :: steps => outboxFlow kind steps
  | mode :: cap :: steps => priorityFlow mode cap steps
  | _ => "invalid"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)

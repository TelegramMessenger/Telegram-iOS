import SyncCore.Priority.Boundary
import SyncCore.Outbox.Step

open SyncCore SyncCore.Outbox

private def namedTag : String → Option Tag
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

private def ruleText (tag : Tag) : String :=
  let rule := tag.rule
  let key := match rule.key with
    | .global => "global"
    | .peer => "peer"
    | .thread => "thread"
    | .folder => "folder"
    | .language => "language"
  let mode := match rule.coalescing with
    | .replace => "replace"
    | .replaceKeepBase => "replaceKeepBase"
    | .keepHighest => "keepHighest"
    | .union => "union"
    | .append => "append"
    | .keepExisting => "keepExisting"
    | .onePendingSync => "onePendingSync"
  let merge := match rule.merge with
    | .threeWay => "threeWay"
    | .serverWins => "serverWins"
    | .lastWriter => "lastWriter"
    | .fireAndForget => "fireAndForget"
    | .apply => "apply"
  s!"{key} {mode} {rule.cancelRunning} {rule.delay} {merge} {rule.background}"

private def parseEntry (arg : String) : Option Entry := do
  let [name, id, thread, first, last] := arg.splitOn "/" | none
  let tag ← namedTag name
  let n ← id.toNat?
  let key : EntryKey := match tag.rule.key with
    | .global => .global
    | .peer => .peer n
    | .thread => .thread n thread.toNat?
    | .folder => .folder n
    | .language => .language n
  return ⟨⟨tag, key⟩, ← first.toNat?, ← last.toNat?⟩

private def observe (arg : String) : Option String := do
  match arg.splitOn " " with
  | [tag] => return ruleText (← namedTag tag)
  | ["hold", name] =>
    let tag ← namedTag name
    let cls := match Priority.outboxClass tag with
      | .background => "background"
      | .outbox => "outbox"
      | _ => "other"
    return s!"{cls} {Priority.outboxEntryHeld tag false} {Priority.outboxEntryHeld tag true}"
  | [a,b] =>
    let x ← parseEntry a
    let y ← parseEntry b
    let same := decide (x.queue = y.queue)
    let range := if x.slot == y.slot then
      let combined := x.merge y
      s!"{combined.first}-{combined.last}"
    else "-"
    return s!"{same} {x.within y} {y.within x} {range}"
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result

import SyncCore.Outbox.Step

open SyncCore.Outbox

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  (repr value).pretty 100000

@[noinline, nospecialize]
private def equal [DecidableEq α] (a b : α) : String :=
  toString (decide (a = b))

private def slotOf : String → Option Slot
  | "stickers" => some ⟨.installedStickers, .global⟩
  | "masks" => some ⟨.installedMasks, .global⟩
  | "filters" => some ⟨.chatListFilters, .global⟩
  | "draft" => some ⟨.drafts, .thread 19 (some 0)⟩
  | "chat" => some ⟨.drafts, .thread 19 none⟩
  | "pin" => some ⟨.pinnedChats, .folder 7⟩
  | "story" => some ⟨.viewedStories, .peer 19⟩
  | "read" => some ⟨.consumeContents, .peer 19⟩
  | "remove" => some ⟨.cloudRemove, .peer 19⟩
  | "keywords" => some ⟨.emojiKeywords, .language 7⟩
  | "gifs" => some ⟨.savedGifs, .global⟩
  | "log" => some ⟨.appLog, .global⟩
  | _ => none

private abbrev Payload := List Nat

private def eventOf (s : String) : Option (Input Payload) := do
  match s.splitOn "/" with
  | ["add", slot, first, last] => return .added ⟨← slotOf slot, ← first.toNat?, ← last.toNat?⟩ false
  | ["pull", slot, id] =>
    let i ← id.toNat?
    return .added ⟨← slotOf slot, i, i⟩ true
  | ["drop", slot] => return .removed (← slotOf slot)
  | [op, n] =>
    let t : SyncCore.Token := ⟨← n.toNat?⟩
    match op with
    | "ok" => return .answered t (.ok [17, 8, 17])
    | "other" => return .answered t (.ok [17, 17, 8])
    | "fail" => return .answered t (.failed .transient)
    | "flood" => return .answered t (.failed (.floodWait 9))
    | "denied" => return .answered t (.failed (.definite 403 "FORBIDDEN"))
    | "done" => return .committed t
    | "fire" => return .timerFired t
    | _ => none
  | _ => none

private def runOf (s : String) : Option (Stepped Payload) := do
  let events ← (s.splitOn ",").mapM eventOf
  return events.foldl (fun result event => result.state.step event) (Stepped.none initial)

private def planOf (s : String) : Option (Plan Payload) := do
  let .commit _ _ plan ← (← runOf s).effects[0]? | none
  return plan

private def observe (s : String) : Option String := do
  match s.splitOn ":" with
  | ["rule", tag] => return render (← slotOf tag).tag.rule
  | ["slot", tag] => return render (← slotOf tag)
  | ["input", e] => return render (← eventOf e)
  | ["result", flow] => return render (← runOf flow)
  | ["effects", flow] => return render (← runOf flow).effects
  | ["plan", flow] => return render (← planOf flow)
  | ["rules", a, b] => return equal (← slotOf a).tag.rule (← slotOf b).tag.rule
  | ["keys", a, b] => return equal (← slotOf a).key (← slotOf b).key
  | ["slots", a, b] => return equal (← slotOf a) (← slotOf b)
  | ["plans", a, b] => return equal (← planOf a) (← planOf b)
  | ["states", a, b] => return equal (← runOf a).state (← runOf b).state
  | ["results", a, b] => return equal (← runOf a) (← runOf b)
  | ["ops", a, b] =>
    let x ← (← runOf a).state.running.head?
    let y ← (← runOf b).state.running.head?
    return equal x y
  | ["waits", a, b] =>
    let x ← (← runOf a).state.waiting.head?
    let y ← (← runOf b).state.waiting.head?
    return equal x y
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some output := observe arg | throw (IO.userError arg)
    IO.println output

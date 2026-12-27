import SyncCore.Outbox.Step

open SyncCore SyncCore.Outbox

private abbrev Content := Nat × List Nat

private def slotOf (value : String) : Option Slot := do
  match value.splitOn "." with
  | ["draft", peer, "-"] => return ⟨.drafts, .thread (← peer.toNat?) none⟩
  | ["draft", peer, thread] => return ⟨.drafts, .thread (← peer.toNat?) (some (← thread.toNat?))⟩
  | ["remove", peer] => return ⟨.cloudRemove, .peer (← peer.toNat?)⟩
  | ["pin", folder] => return ⟨.pinnedChats, .folder (← folder.toNat?)⟩
  | ["story", peer] => return ⟨.peerStories, .peer (← peer.toNat?)⟩
  | ["keywords", code] => return ⟨.emojiKeywords, .language (← code.toNat?)⟩
  | ["locale"] => return ⟨.localization, .global⟩
  | ["gifs"] => return ⟨.savedGifs, .global⟩
  | _ => none

private def slotText : Slot → String
  | ⟨.drafts, .thread peer thread⟩ => s!"draft.{peer}.{(thread.map toString).getD "-"}"
  | ⟨.cloudRemove, .peer peer⟩ => s!"remove.{peer}"
  | ⟨.pinnedChats, .folder folder⟩ => s!"pin.{folder}"
  | ⟨.peerStories, .peer peer⟩ => s!"story.{peer}"
  | ⟨.emojiKeywords, .language code⟩ => s!"keywords.{code}"
  | ⟨.localization, .global⟩ => "locale"
  | ⟨.savedGifs, .global⟩ => "gifs"
  | _ => "unknown slot"

private def entryOf (value : String) : Option Entry := do
  let [slot, first, last] := value.splitOn "/" | none
  return ⟨← slotOf slot, ← first.toNat?, ← last.toNat?⟩

private def entryText (value : Entry) : String :=
  s!"{slotText value.slot}/{value.first}/{value.last}"

private def contentOf (value : String) : Option Content := do
  let revision :: ids := value.splitOn "." | none
  return (← revision.toNat?, ← ids.mapM String.toNat?)

private def contentText (value : Content) : String :=
  String.intercalate "." ((value.1 :: value.2).map toString)

private def answerOf (value : String) : Option (Answer Content) := do
  match value.splitOn "/" with
  | ["ok", content] => return .ok (← contentOf content)
  | ["transient"] => return .failed .transient
  | ["flood", seconds] => return .failed (.floodWait (← seconds.toNat?))
  | ["definite", code, description] => return .failed (.definite (← code.toNat?) description)
  | _ => none

private def inputOf (value : String) : Option (Input Content) := do
  match value.splitOn ":" with
  | ["add", entry, "change"] => return .added (← entryOf entry) false
  | ["add", entry, "pull"] => return .added (← entryOf entry) true
  | ["remove", slot] => return .removed (← slotOf slot)
  | ["answer", token, answer] => return .answered ⟨← token.toNat?⟩ (← answerOf answer)
  | ["done", token] => return .committed ⟨← token.toNat?⟩
  | ["timer", token] => return .timerFired ⟨← token.toNat?⟩
  | _ => none

private def planOf (entry : Entry) (answer : Answer Content) : Plan Content :=
  match answer with
  | .ok content => .applied entry content
  | .failed error => .rejected entry error

private def effectOf (value : String) : Option (Effect Content) := do
  match value.splitOn ":" with
  | ["send", token, entry] => return .send ⟨← token.toNat?⟩ (← entryOf entry)
  | ["commit", token, request, entry, answer] =>
    return .commit ⟨← token.toNat?⟩ ⟨← request.toNat?⟩ (planOf (← entryOf entry) (← answerOf answer))
  | ["timer", token, ms] => return .startTimer ⟨← token.toNat?⟩ (← ms.toNat?)
  | ["cancel", token] => return .cancel ⟨← token.toNat?⟩
  | _ => none

private def errorText : RequestError → String
  | .transient => "transient"
  | .floodWait seconds => s!"flood/{seconds}"
  | .definite code description => s!"definite/{code}/{description}"

private def effectText : Effect Content → String
  | .send token entry => s!"send:{token.n}:{entryText entry}"
  | .commit token request (.applied entry content) =>
    s!"commit:{token.n}:{request.n}:{entryText entry}:ok/{contentText content}"
  | .commit token request (.rejected entry error) =>
    s!"commit:{token.n}:{request.n}:{entryText entry}:{errorText error}"
  | .startTimer token ms => s!"timer:{token.n}:{ms}"
  | .cancel token => s!"cancel:{token.n}"

private def runningText (op : Op) : String :=
  let stage := match op.stage with
    | .request => "request"
    | .committing => "commit"
  s!"{stage}:{op.token.n}:{op.request.n}:{entryText op.entry}"

private def flow (events : List (Input Content)) : String :=
  let result := events.foldl (fun acc event => acc.andThen (·.step event)) (Stepped.none initial)
  let effects := String.intercalate "," (result.effects.toList.map effectText)
  let queue := String.intercalate "," (result.state.wanted.map entryText)
  let running := String.intercalate "," (result.state.running.map runningText)
  s!"{effects}|queue={queue}|running={running}|next={result.state.nextToken}"

private def observe (value : String) : Option String := do
  match value.splitOn " " with
  | ["slot", a, b] => return toString (decide ((← slotOf a) = (← slotOf b)))
  | ["entry", a, b] => return toString (decide ((← entryOf a) = (← entryOf b)))
  | ["answer", a, b] => return toString (decide ((← answerOf a) = (← answerOf b)))
  | ["input", a, b] => return toString (decide ((← inputOf a) = (← inputOf b)))
  | ["effect", a, b] => return toString (decide ((← effectOf a) = (← effectOf b)))
  | ["flow", events] => return flow (← (events.splitOn ",").mapM inputOf)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result

import SyncCore.Outbox.Step

open SyncCore.Outbox

@[noinline, nospecialize]
private def same [DecidableEq α] (a b : α) : Bool := decide (a = b)

private def tags : List Tag := [
  .pinnedChats, .pinnedSavedChats, .groupedPeers, .installedStickers, .installedMasks, .installedEmoji,
  .featuredSeen, .savedStickers, .savedGifs, .recentStickers, .consumeContents, .drafts, .cloudRemove,
  .viewedStories, .chatListFilters, .appLog, .peerStories, .localization, .emojiKeywords
]

@[noinline, nospecialize]
private def peers [DecidableEq α] (classify : Tag → α) (t : Tag) : String :=
  let others := tags.filter fun u => !same u t && same (classify u) (classify t)
  String.intercalate "," (others.map fun u => toString u.ctorIdx)

private def profile (t : Tag) : String :=
  String.intercalate "|" [peers (·.rule.key) t, peers (·.rule.coalescing) t, peers (·.rule.merge) t]

private def keyText (k : EntryKey) : String :=
  match h : k.ctorIdx with
  | 0 => EntryKey.global.elim (motive := fun _ => String) k h "global"
  | 1 => EntryKey.peer.elim (motive := fun _ => String) k h fun p => s!"peer/{p}"
  | 2 => EntryKey.thread.elim (motive := fun _ => String) k h fun p th => s!"thread/{p}/{(th.map toString).getD "-"}"
  | 3 => EntryKey.folder.elim (motive := fun _ => String) k h fun f => s!"folder/{f}"
  | 4 => EntryKey.language.elim (motive := fun _ => String) k h fun l => s!"language/{l}"
  | _ => panic! "Unknown entry key"

private def slotText (s : Slot) := s!"{s.tag.ctorIdx}@{keyText s.key}"
private def entryText (e : Entry) := s!"{slotText e.slot}[{e.first}-{e.last}]"

private def answerText (a : Answer Nat) : String :=
  match h : a.ctorIdx with
  | 0 => Answer.ok.elim (motive := fun _ => String) a h fun value => s!"ok/{value}"
  | 1 => Answer.failed.elim (motive := fun _ => String) a h fun err => reprStr err
  | _ => panic! "Unknown answer"

private def planText (p : Plan Nat) : String :=
  match h : p.ctorIdx with
  | 0 => Plan.applied.elim (motive := fun _ => String) p h fun e value => s!"apply/{entryText e}/{value}"
  | 1 => Plan.rejected.elim (motive := fun _ => String) p h fun e err => s!"reject/{entryText e}/{reprStr err}"
  | _ => panic! "Unknown plan"

private def inputText (i : Input Nat) : String :=
  match h : i.ctorIdx with
  | 0 => Input.added.elim (motive := fun _ => String) i h fun e pull => s!"add/{entryText e}/{pull}"
  | 1 => Input.removed.elim (motive := fun _ => String) i h fun s => s!"drop/{slotText s}"
  | 2 => Input.answered.elim (motive := fun _ => String) i h fun t a => s!"reply/{t.n}/{answerText a}"
  | 3 => Input.committed.elim (motive := fun _ => String) i h fun t => s!"done/{t.n}"
  | 4 => Input.timerFired.elim (motive := fun _ => String) i h fun t => s!"fire/{t.n}"
  | _ => panic! "Unknown input"

private def effectText (fx : Effect Nat) : String :=
  match h : fx.ctorIdx with
  | 0 => Effect.send.elim (motive := fun _ => String) fx h fun t e => s!"send/{t.n}/{entryText e}"
  | 1 => Effect.commit.elim (motive := fun _ => String) fx h fun t req p => s!"commit/{t.n}/{req.n}/{planText p}"
  | 2 => Effect.startTimer.elim (motive := fun _ => String) fx h fun t ms => s!"timer/{t.n}/{ms}"
  | 3 => Effect.cancel.elim (motive := fun _ => String) fx h fun t => s!"cancel/{t.n}"
  | _ => panic! "Unknown effect"

private def slotOf : String → Option Slot
  | "seen" => some ⟨.featuredSeen, .global⟩
  | "read" => some ⟨.consumeContents, .peer 7⟩
  | "pins" => some ⟨.pinnedChats, .folder 7⟩
  | "draft" => some ⟨.drafts, .thread 7 (some 0)⟩
  | "chat" => some ⟨.drafts, .thread 7 none⟩
  | "words" => some ⟨.emojiKeywords, .language 7⟩
  | _ => none

private def inputOf (s : String) : Option (Input Nat) := do
  match s.splitOn "/" with
  | ["drop", tag] => return .removed (← slotOf tag)
  | ["ok", token, value] => return .answered ⟨← token.toNat?⟩ (.ok (← value.toNat?))
  | ["deny", token] => return .answered ⟨← token.toNat?⟩ (.failed (.definite 400 "DENIED"))
  | ["done", token] => return .committed ⟨← token.toNat?⟩
  | ["fire", token] => return .timerFired ⟨← token.toNat?⟩
  | [tag, id] =>
    let n ← id.toNat?
    return .added ⟨← slotOf tag, n, n⟩ (tag == "words")
  | _ => none

private def observe (s : String) : Option String := do
  if let ["peers", n] := s.splitOn "/" then
    return profile (← tags[← n.toNat?]?)
  let events ← (s.splitOn ",").mapM inputOf
  let mut state := initial
  let mut trace := #[]
  for event in events do
    let next := state.step event
    state := next.state
    let actions := String.intercalate "+" (next.effects.toList.map effectText)
    trace := trace.push (inputText event ++ ">" ++ actions)
  return String.intercalate ";" trace.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result

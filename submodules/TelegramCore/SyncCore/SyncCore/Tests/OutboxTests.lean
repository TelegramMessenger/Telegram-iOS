import SyncCore.Outbox.Step

/-! `SyncCore.Outbox.State.step` against today's operation-log loops after Part 0's fixes (`OutboxFixesTests`: O-1 to
O-6 on both paths) and the M6b addendum (A1-A6). Content is `Nat`: answers from 90. A failing `#guard` fails the build
of `SyncCoreLeanTests`. -/

open SyncCore SyncCore.Outbox

namespace SyncCore.Tests.OutboxTests

def t (n : Nat) : Token := ⟨n⟩
def slot (tag : Tag) (key : EntryKey) : Slot := { tag, key }
def entry (k : Slot) (first : Nat) (last : Nat := first) : Entry := { slot := k, first, last }
def consume := slot .consumeContents (.peer 1)
def consume2 := slot .consumeContents (.peer 2)
def removes := slot .cloudRemove (.peer 1)
def viewed (peer : Nat) := slot .viewedStories (.peer peer)
def pinned := slot .pinnedChats (.folder 0)
def drafts := slot .drafts (.thread 1 none)
def stories := slot .peerStories (.peer 1)
def log := slot .appLog .global
def fresh : State := initial
def go (s : State) (i : Input Nat) : Stepped Nat := s.step i
def feed (s : State) (inputs : List (Input Nat)) : Stepped Nat :=
  inputs.foldl (fun acc i => acc.andThen (go · i)) (Stepped.none s)

-- The table is the addendum's: a few rows.
def pinnedRule : TagRule :=
  { key := .folder, coalescing := .replaceKeepBase, cancelRunning := true, delay := 2000, merge := .threeWay,
    background := false }
#guard Tag.pinnedChats.rule == pinnedRule
#guard Tag.drafts.rule.key == .thread && Tag.viewedStories.rule.key == .peer
#guard [Tag.appLog, .peerStories, .localization, .emojiKeywords].all (·.rule.background)
#guard [Tag.cloudRemove, .groupedPeers, .savedStickers].all (!·.rule.coalescing.merges)

-- A change goes out at once; the server's answer commits it (the host removes what the request carried); done.
def one := go fresh (.added (entry consume 5) false)
#guard one.effects == #[.send (t 0) (entry consume 5)]
def oneOk := go one.state (.answered (t 0) (.ok 90))
#guard oneOk.effects == #[.commit (t 1) (t 0) (.applied (entry consume 5) 90)]
def oneDone := go oneOk.state (.committed (t 1))
#guard oneDone.effects == #[] && oneDone.state.wanted == [] && oneDone.state.running == []

-- One request per slot: a newer entry of a tag that does not cancel waits as a want, and the next ones merge into it
-- (consume: union of ids); the running request already carrying an entry is not asked again.
def unioned := feed one.state [.added (entry consume 6) false, .added (entry consume 7) false, .added (entry consume 5) false]
#guard unioned.effects == #[] && unioned.state.wanted == [entry consume 6 7]
#guard (feed unioned.state [.answered (t 0) (.ok 90), .committed (t 1)]).effects ==
  #[.commit (t 1) (t 0) (.applied (entry consume 5) 90), .send (t 2) (entry consume 6 7)]

-- A tag that cancels a superseded request cancels it and sends the newer with the old range folded in (viewed
-- stories: keep the highest).
def marking := go fresh (.added (entry (viewed 7) 3) false)
#guard (go marking.state (.added (entry (viewed 7) 4) false)).effects ==
  #[.cancel (t 0), .send (t 1) (entry (viewed 7) 3 4)]
-- O-1: another thread's mark-read is a slot of its own, never folded into this one.
#guard (go marking.state (.added (entry (viewed 8) 4) false)).effects == #[.send (t 1) (entry (viewed 8) 4)]
-- A running commit is not cancelled: the newer entry waits for it.
def markCommitting := go marking.state (.answered (t 0) (.ok 90))
#guard (go markCommitting.state (.added (entry (viewed 7) 4) false)).effects == #[]

-- The installed sets' syncs (the truth server's stickers, core 198 and 13; owner, 2026-11-04: "Don't cancel sent syncs
-- (Recommended)"): a newer entry does not cancel the running sync, whose calls may be out (an install the server
-- applied but whose answer was never handled left the base without it); it waits, and goes out after.
def stickers := slot .installedStickers .global
#guard [Tag.installedStickers, .installedMasks, .installedEmoji].all (!·.rule.cancelRunning)
def stickerRunning := go fresh (.added (entry stickers 3) false)
#guard stickerRunning.effects == #[.send (t 0) (entry stickers 3)]
#guard (go stickerRunning.state (.added (entry stickers 4) false)).effects == #[]
#guard (feed stickerRunning.state [.added (entry stickers 4) false, .answered (t 0) (.ok 90), .committed (t 1)]).effects ==
  #[.commit (t 1) (t 0) (.applied (entry stickers 3) 90), .send (t 2) (entry stickers 4)]

-- Append: each entry its own, in order, one at a time per slot.
def appended := feed fresh [.added (entry removes 1) false, .added (entry removes 2) false]
#guard appended.effects == #[.send (t 0) (entry removes 1)]
#guard appended.state.wanted == [entry removes 2]
#guard (feed appended.state [.answered (t 0) (.ok 90), .committed (t 1)]).effects ==
  #[.commit (t 1) (t 0) (.applied (entry removes 1) 90), .send (t 2) (entry removes 2)]

-- A transient failure backs off with the account's curve (O-6) and the want goes back first among its slot's: the
-- order holds when its timer fires.
def failed := go appended.state (.answered (t 0) (.failed .transient))
#guard failed.effects == #[.startTimer (t 1) 200]
#guard failed.state.wanted == [entry removes 1, entry removes 2]
#guard (go failed.state (.timerFired (t 1))).effects == #[.send (t 2) (entry removes 1)]
#guard (feed fresh [.added (entry consume 3) false, .answered (t 0) (.failed (.floodWait 2)), .timerFired (t 1),
  .answered (t 2) (.failed .transient)]).effects ==
  #[.send (t 0) (entry consume 3), .startTimer (t 1) 200, .send (t 2) (entry consume 3), .startTimer (t 3) 400]
-- A failure frees the slot for another want (D-b).
#guard (feed fresh [.added (entry consume 1) false, .added (entry consume2 1) false, .added (entry removes 1) false,
  .added (entry (viewed 7) 1) false, .answered (t 0) (.failed .transient)]).effects ==
  #[.send (t 0) (entry consume 1), .send (t 1) (entry consume2 1), .send (t 2) (entry removes 1), .startTimer (t 3) 200,
    .send (t 4) (entry (viewed 7) 1)]
-- A definite answer ends the entry, committed as rejected (the host removes it and logs the reason); no backoff.
def rejected := go one.state (.answered (t 0) (.failed (.definite 400 "MESSAGE_ID_INVALID")))
#guard rejected.effects == #[.commit (t 1) (t 0) (.rejected (entry consume 5) (.definite 400 "MESSAGE_ID_INVALID"))]
#guard (go rejected.state (.committed (t 1))).state == { fresh with nextToken := 2 }

-- At most three requests at once across slots, the oldest want first.
def four := feed fresh [.added (entry consume 1) false, .added (entry consume2 1) false, .added (entry removes 1) false,
  .added (entry (viewed 7) 1) false]
#guard four.effects == #[.send (t 0) (entry consume 1), .send (t 1) (entry consume2 1), .send (t 2) (entry removes 1)]
#guard (feed four.state [.answered (t 1) (.ok 90), .committed (t 3)]).effects ==
  #[.commit (t 3) (t 1) (.applied (entry consume2 1) 90), .send (t 4) (entry (viewed 7) 1)]

-- A pre-send delay: a new want of pinned chats waits 2 s; changes meanwhile merge, no second timer.
def pinning := feed fresh [.added (entry pinned 1) false, .added (entry pinned 2) false]
#guard pinning.effects == #[.startTimer (t 0) 2000] && pinning.state.wanted == [entry pinned 1 2]
#guard (go pinning.state (.timerFired (t 0))).effects == #[.send (t 1) (entry pinned 1 2)]
-- Drafts, 2 s as well; a draft of another thread is another slot.
#guard (feed fresh [.added (entry drafts 1) false, .added (entry (slot .drafts (.thread 1 (some 7))) 2) false]).effects ==
  #[.startTimer (t 0) 2000, .startTimer (t 1) 2000]

-- Background (A2): a pull waits while anything else is queued or running, then runs.
def pulling := feed one.state [.added (entry stories 2) false]
#guard pulling.effects == #[]
#guard (feed pulling.state [.answered (t 0) (.ok 90), .committed (t 1)]).effects ==
  #[.commit (t 1) (t 0) (.applied (entry consume 5) 90), .send (t 2) (entry stories 2)]
-- A pull already queued stands (keep existing): another one merges into it.
#guard (feed pulling.state [.added (entry stories 3) false]).state.wanted == [entry stories 2 3]
-- The app log: background, 30 s, append.
#guard (go fresh (.added (entry log 1) false)).effects == #[.startTimer (t 0) 30000]

-- A slot that is gone drops its request; a running commit ends on its own.
#guard (go one.state (.removed consume)).effects == #[.cancel (t 0)]
#guard (go oneOk.state (.removed consume)).effects == #[]
#guard (go failed.state (.removed removes)).state.wanted == []

-- Answers and results for a token no operation holds, or at another stage, change nothing.
#guard (go one.state (.committed (t 0))).effects == #[]
#guard (go oneOk.state (.answered (t 1) (.ok 90))).effects == #[]
#guard (go one.state (.answered (t 9) (.ok 90))).effects == #[]
#guard (go one.state (.timerFired (t 0))).effects == #[]

end SyncCore.Tests.OutboxTests

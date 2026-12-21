import Model.HistoryWorld
import Model.HoleStoreRun
import Model.Run

/-! History's world (M5 Task 2): a view fills its chat page by page to the bottom; a confirming chat confirms what a
page leaves out; a page sent before a gap closes nothing (the epoch, H-d); seeded random sessions (new messages,
deletions, gaps, faults, kills, launches, views on and off, revalidations wanted and withdrawn, and, F-1, messages a
channel missed, other fills' writes and too-long answers) check `HistoryAgrees`
after every step, and a session ended with every chat viewed and only quiescent steps leaves no hole and, M5b, no
stored id unverified. A failing `#guard` fails the build of `ModelLeanTests`. -/

open SyncCore SyncCore.History Model

namespace Model.Tests.HistoryWorldTests

def chats : List HChat := [{ peer := 1, server := [1, 2, 3, 5, 8], reconciles := false },
  { peer := 2, server := [2, 4, 6], reconciles := true }]

def start : HistoryWorld := ({ chats, nextId := 10, stores := [] } : HistoryWorld).launched

def quiescentChoice? (w : HistoryWorld) : Option HChoice :=
  let candidates := [HChoice.unwant, HChoice.unlink] ++ w.chats.map (HChoice.deliverOwed ·.peer 0) ++
    w.viewing.map (fun v => HChoice.want v.1 v.2) ++ w.viewing.map (fun v => HChoice.validate v.1 v.2) ++
    (List.range w.inbox.length).map .deliver ++
    (List.range w.effects.length).map .perform ++ (List.range w.requests.length).map .answer ++
    (List.range w.confirms.length).map .confirmAnswer ++ (List.range w.timers.length).map .fire
  candidates.find? fun c => (w.next c).isSome

def quiesce : Nat → HistoryWorld → HistoryWorld
  | 0, w => w
  | n + 1, w =>
    match quiescentChoice? w with
    | some c => quiesce n ((w.next c).getD w)
    | none => w

def go (w : HistoryWorld) : List HChoice → HistoryWorld
  | [] => w
  | c :: cs => go ((w.next c).getD w) cs

-- A view fills its chat to the bottom, two ids a page.
def viewed := quiesce 300 (go start [.viewOn 1 Space.main])
#guard (viewed.store 1).holes == []
#guard (viewed.store 1).stored.mergeSort (· ≤ ·) == [1, 2, 3, 5, 8]
#guard HistoryAgrees.b viewed
-- Nothing is asked without a view.
#guard (quiesce 300 start).requests == []
-- A confirming chat: a stored message the server no longer has (a gap's missed deletion) is confirmed gone.
def ghost := go start [.newMessage 2, .gap 2 1 10 [4]]
#guard (ghost.store 2).stored == [10]
def ghostViewed := quiesce 300 (go ghost [.viewOn 2 Space.main])
#guard (ghostViewed.store 2).holes == []
#guard HistoryAgrees.b ghostViewed
-- The epoch (H-d): a page sent before a gap closes nothing; the hole stays and is filled again.
def sentBefore := go start [.viewOn 1 Space.main, .want 1 Space.main, .deliver 0, .perform 0]
#guard sentBefore.requests.length == 1
def gapped := go sentBefore [.gap 1 1 3 [2], .answer 0, .deliver 0, .perform 0]
#guard (gapped.store 1).holes.length == 2
#guard HistoryAgrees.b gapped
#guard HistoryAgrees.b (quiesce 300 gapped)
#guard ((quiesce 300 gapped).store 1).holes == []

-- The epoch's case exactly (H-d): the page [5, 8] is answered, then a gap drops 8 (the store does not hear of it), then
-- the page commits. Without the guard it stored 8 and closed the gap's hole over it: a message the server no longer has,
-- outside every hole. With it, the hole stays (8 is under it and unverified) and the next fill settles it.
def answeredThenGap := go start [.viewOn 1 Space.main, .want 1 Space.main, .deliver 0, .perform 0, .answer 0, .gap 1 5 8 [8], .deliver 0,
  .perform 0]
#guard (answeredThenGap.store 1).holes.any fun h => h.1 ≤ 8 && 8 ≤ h.2
#guard HistoryAgrees.b answeredThenGap
#guard HistoryAgrees.b (quiesce 300 answeredThenGap)

-- The host's guard against a wrong plan: on a confirming chat, a plan that closes over a stored id it never confirmed
-- (5, which the server no longer has) writes nothing (`syncCoreHistoryCommit` returns before the store).
def e2 : Entry := { key := { peer := 2, thread := none, space := 0 }, direction := .range topId 1, count := 2, shape := { reconciles := true } }
def rec99 : PageRec := { token := ⟨99⟩, gaps := 0, entry := e2, b := bounds e2.direction e2.count, ids := [4, 6], cands := some [5] }
def store2 : HStore := { stored := [5], holes := [(1, topId)] }
def wrongPlanWorld : HistoryWorld := { chats := [{ peer := 2, server := [2, 4, 6], reconciles := true }], nextId := 10, stores := [(2, store2)], answered := [rec99] }
def wrongPlan : Plan Token := { entry := e2, content := some ⟨99⟩, closed := (4, topId), gone := [] }
def afterWrongPlan := wrongPlanWorld.commit ⟨100⟩ wrongPlan
#guard HistoryAgrees.b wrongPlanWorld
#guard HistoryAgrees.b afterWrongPlan
#guard (afterWrongPlan.store 2).holes == [(1, topId)]
#guard (afterWrongPlan.store 2).stored == [5]

-- A confirming chat's partial close (P4a, `HStore.reholeAfter`): what the fill's range leaves outside the closed part is
-- a hole of its space again, also where none was; a reopened id (written again while its confirmation was in flight)
-- inside the closed range is holed alone, one outside it writes nothing; a channel re-holes nothing.
def noHoles : HStore := { holes := [] }
#guard (noHoles.reholeAfter Space.main false (2, 9) (4, 6) []).holes.mergeSort (·.1 ≤ ·.1) == [(2, 3), (7, 9)]
#guard (noHoles.reholeAfter Space.main true (2, 9) (4, 6) []).holes == []
#guard (noHoles.reholeAfter Space.main false (2, 9) (2, 9) [5]).holes == [(5, 5)]
#guard (noHoles.reholeAfter Space.main false (2, 9) (4, 6) [8]).holes.mergeSort (·.1 ≤ ·.1) == [(2, 3), (7, 9)]
#guard (noHoles.reholeAfter Space.main false (2, 9) (2, 9) [12]).holes == []
-- In the world: the page [4, 6] justifies [4, topId]; the plan closes only [6, topId] (cut above the candidate 5, not
-- yet confirmed), so [4, 5] is holed again though no hole covered it.
def rec96 : PageRec := { rec99 with token := ⟨96⟩, cands := some [5] }
def partialWorld : HistoryWorld := { wrongPlanWorld with stores := [(2, { stored := [5], holes := [(6, topId)] })], answered := [rec96] }
def afterPartial := partialWorld.commit ⟨105⟩ { entry := e2, content := some ⟨96⟩, closed := (6, topId), gone := [] }
#guard afterPartial.inbox == [.committed ⟨105⟩ .applied]
#guard (afterPartial.store 2).holes == [(4, 5)]
-- The whole range closed: nothing re-holed.
def afterWhole := { partialWorld with answered := [{ rec96 with cands := some [] }] }.commit ⟨106⟩
  { entry := e2, content := some ⟨96⟩, closed := (4, topId), gone := [] }
#guard afterWhole.inbox == [.committed ⟨106⟩ .applied]
#guard (afterWhole.store 2).holes == []

-- A page sent before a gap on a chat that does not confirm (a channel): the page [2, 3] of the hole [1, 4] below the
-- stored 5 was answered, then a gap dropped 2 unheard. Its range ends below the store's next id when it was answered,
-- so it writes: 2 and 3 stored and unverified (the channel's `invalidatedPts`: 2 is a ghost, revalidated), [2, 4]
-- closed, and the chat still agrees. A page whose range reaches the top could hide an id made since: it writes nothing.
def e1 : Entry := { key := { peer := 1, thread := none, space := 0 }, direction := .range 4 1, count := 2 }
def rec98 : PageRec := { token := ⟨98⟩, gaps := 0, entry := e1, b := bounds e1.direction e1.count, ids := [2, 3], next := 10, newest := 8 }
def store1 : HStore := { stored := [5, 8], holes := [(1, 4)] }
def staleWorld : HistoryWorld := { chats := [{ peer := 1, server := [1, 3, 5, 8], reconciles := false }], nextId := 10, stores := [(1, store1)], answered := [rec98], gaps := 1 }
def stalePlan : Plan Token := { entry := e1, content := some ⟨98⟩, closed := (2, 4), gone := [] }
def afterStale := staleWorld.commit ⟨101⟩ stalePlan
#guard HistoryAgrees.b staleWorld
#guard HistoryAgrees.b afterStale
#guard (afterStale.store 1).holes == [(1, 1)]
#guard (afterStale.store 1).stored == [5, 8, 2, 3]
#guard (afterStale.store 1).unverified == [2, 3]
#guard afterStale.inbox == [.committed ⟨101⟩ .applied]
-- ... not on a chat that confirms, and not when the range reaches the top.
def e1top : Entry := { e1 with direction := .range topId 1 }
def rec97 : PageRec := { rec98 with token := ⟨97⟩, entry := e1top, b := bounds e1top.direction e1top.count, ids := [5, 8] }
def staleTopWorld : HistoryWorld := { staleWorld with stores := [(1, { stored := [], holes := [(1, topId)] })], answered := [rec97] }
def afterStaleTop := staleTopWorld.commit ⟨102⟩ { entry := e1top, content := some ⟨97⟩, closed := (5, topId), gone := [] }
#guard (afterStaleTop.store 1).holes == [(1, topId)]
#guard afterStaleTop.inbox == [.committed ⟨102⟩ .raced]
-- A fill to the top raises the anchor to the newest id it stored, never past its answer's ids deleted since (below one
-- may lie an id another fill closed over meanwhile, which the anchor above it would leave under no hole).
def deletedTopWorld : HistoryWorld := { staleTopWorld with gaps := 0, chats := [{ peer := 1, server := [1, 3], reconciles := false }], deleted := [(1, 5), (1, 8)] }
def afterDeletedTop := deletedTopWorld.commit ⟨104⟩ { entry := e1top, content := some ⟨97⟩, closed := (5, topId), gone := [] }
#guard afterDeletedTop.inbox == [.committed ⟨104⟩ .applied]
#guard (afterDeletedTop.store 1).synced == none
def newestDeletedTop := ({ deletedTopWorld with chats := [{ peer := 1, server := [1, 3, 5], reconciles := false }], deleted := [(1, 8)] } : HistoryWorld).commit ⟨105⟩ { entry := e1top, content := some ⟨97⟩, closed := (5, topId), gone := [] }
#guard (newestDeletedTop.store 1).synced == some 5
-- On a chat that does not confirm, a plan whose closed range starts above its answer's lowest id writes nothing (the
-- core closes from the page's start; the host's guard holds whatever it plans): fresh, guarded; stale, raced.
def channelTopWorld : HistoryWorld := { deletedTopWorld with chats := [{ peer := 1, server := [1, 3, 5, 8], reconciles := false }], deleted := [] }
#guard (channelTopWorld.commit ⟨106⟩ { entry := e1top, content := some ⟨97⟩, closed := (5, topId), gone := [] }).inbox == [.committed ⟨106⟩ .applied]
#guard (channelTopWorld.commit ⟨107⟩ { entry := e1top, content := some ⟨97⟩, closed := (6, topId), gone := [] }).inbox == [.committed ⟨107⟩ .guarded]
#guard (staleWorld.commit ⟨108⟩ { stalePlan with closed := (3, 4) }).inbox == [.committed ⟨108⟩ .raced]
def staleConfirming : HistoryWorld := { staleWorld with chats := [{ peer := 1, server := [1, 3, 5, 8], reconciles := true }] }
#guard (staleConfirming.commit ⟨103⟩ stalePlan).inbox == [.committed ⟨103⟩ .raced]

-- Revalidation (M5b): a channel's gap leaves its stored ids unverified, and a ghost (2, dropped in the gap) among them.
-- Viewed, the hole fills and then its unverified ids are revalidated: the ghost is deleted, the rest settled.
def channelGapped := go start [.viewOn 1 Space.main]
def channelSynced := quiesce 300 channelGapped
def channelGap := go channelSynced [.gap 1 1 4 [2]]
#guard (channelGap.store 1).unverified.mergeSort (· ≤ ·) == [1, 2, 3]
def revalidated := quiesce 600 channelGap
#guard (revalidated.store 1).unverified == []
#guard (revalidated.store 1).stored.mergeSort (· ≤ ·) == [1, 3, 5, 8]
#guard (revalidated.store 1).holes == []
#guard HistoryAgrees.b revalidated
-- Its batch and range: the unverified ids outside holes, from the highest down to below the lowest.
def unverifiedWorld : HistoryWorld := { start with stores := [(1, { stored := [1, 3, 5, 8], holes := [(1, 1)], unverified := [1, 3, 5] })], viewing := [(1, Space.main)] }
#guard (unverifiedWorld.validationEntry 1).map (·.direction) == some (.range 5 2)
#guard ((unverifiedWorld.validationEntry 1).map (·.shape.validates)) == some true
-- Per space (C4b.2c, C4j): the app's validated spaces (every tag but live locations), and a pinned and a thread view's batches of their own ids.
#guard Space.main.validated && pinnedSpace.validated && Space.validated (some 7, 0) && Space.validated (some 7, 4)
#guard Space.validated (none, 2) && Space.validated (some 7, 1) && !Space.validated (none, 64) && !Space.validated (some 7, 64)
#guard !(Space.custom none 1 0).validated && !(Space.custom none 1 1024).validated
def perSpaceStore : HStore :=
  { stored := [1, 3, 5, 8], holes := [(1, 1)], unverified := [1, 3, 5],
    spaceHoles := [(pinnedSpace, []), ((some 7, 0), [])] }
def perSpaceWorld : HistoryWorld :=
  { unverifiedWorld with
    spaces := [(5, ({ tags := [1024] } : MsgSpaces)), (3, ({ thread := some 7 } : MsgSpaces))]
    stores := [(1, perSpaceStore)]
    viewing := [(1, pinnedSpace), (1, (some 7, 0))] }
#guard (perSpaceWorld.store 1).toValidateIn perSpaceWorld.spacesOf Space.main == (perSpaceWorld.store 1).toValidate
#guard (perSpaceWorld.store 1).toValidateIn perSpaceWorld.spacesOf pinnedSpace == [5]
#guard (perSpaceWorld.store 1).toValidateIn perSpaceWorld.spacesOf ((some 7, 0) : Space) == [3]
#guard (perSpaceWorld.validationEntryIn 1 pinnedSpace).map (fun e => (e.key.space, e.direction)) == some (1024, .range 5 4)
#guard (perSpaceWorld.validationEntryIn 1 ((some 7, 0) : Space)).map (fun e => (e.key.thread, e.direction)) ==
  some (some 7, .range 3 2)
#guard (perSpaceWorld.validationEntryIn 1 Space.main) == perSpaceWorld.validationEntry 1
-- A revalidation sent before a gap writes nothing and is asked again.
def eV : Entry := { key := { peer := 1, thread := none, space := 0 }, direction := .range 5 2, count := hCount, shape := { reconciles := true, validates := true } }
def recV : PageRec := { token := ⟨96⟩, gaps := 0, entry := eV, b := bounds eV.direction eV.count, ids := [3, 5], gone := some [], found := some [3, 5], next := 10 }
def validWorld : HistoryWorld := { unverifiedWorld with chats := [{ peer := 1, server := [1, 3, 5, 8], reconciles := false }], answered := [recV] }
def afterValid := validWorld.commit ⟨104⟩ { entry := eV, content := some ⟨96⟩, closed := (3, 5), gone := [] }
#guard (afterValid.store 1).unverified == [1]
#guard (afterValid.store 1).holes == [(1, 1)]
#guard afterValid.inbox == [.committed ⟨104⟩ .applied]
#guard (({ validWorld with gaps := 1 } : HistoryWorld).commit ⟨105⟩ { entry := eV, content := some ⟨96⟩, closed := (3, 5), gone := [] }).inbox == [.committed ⟨105⟩ .raced]

-- A channel's too-long answer (F-1). The store is synced to 10 by in-order delivery; the channel then misses 11, 12 and
-- 13 (its difference owes them); a thread's fill stores 13; the too-long answer stores the newest (13, 12) and adds the
-- hole from just above the anchor: 11 is under it.
def behindWorld := go (quiesce 300 (go start [.viewOn 1 Space.main])) [.viewOff 1 Space.main, .newMessage 1, .missed 1, .missed 1, .missed 1, .foreignWrite 1 13]
#guard (behindWorld.store 1).synced == some 10
#guard (behindWorld.store 1).behind == [11, 12, 13]
#guard HistoryAgrees.b behindWorld
def tooLongWorld := go behindWorld [.tooLong 1 []]
#guard (tooLongWorld.store 1).holes == [(11, 12)]
#guard (tooLongWorld.store 1).synced == some 13
#guard (tooLongWorld.store 1).behind == []
#guard HistoryAgrees.b tooLongWorld
#guard HistoryAgrees.b (quiesce 600 { tooLongWorld with viewing := [(1, Space.main)] })
#guard ((quiesce 600 { tooLongWorld with viewing := [(1, Space.main)] }).store 1).holes == []
-- The anchor the app used before (the newest stored id when `synchronizedUntilMessageId` is nil, here as if it were
-- always so), on the store as it was before R2 (the thread's 13 stored with no hole below it): 13 sets it, the hole
-- would start at 14, above the server's top, so none is added and 11 is lost: not stored, under no hole, not
-- unverified. R2's hole below 13 now covers it whatever the anchor (`tooLongWorld`).
def oldAnchorStore (s : HStore) (server : List Nat) : HStore :=
  { tooLongStore s server with holes := s.holes ++ (tooLongHole (listMax s.stored) server).toList }
def oldAnchorWorld : HistoryWorld :=
  let s := { behindWorld.store 1 with holes := [] }
  let w' := behindWorld.setStore 1 (oldAnchorStore s (behindWorld.serverIds 1))
  { w' with gaps := behindWorld.gaps + 1 }
#guard (oldAnchorWorld.store 1).holes == []
#guard !HistoryAgrees.b oldAnchorWorld
-- The view's fill to the top gave the channel its anchor (8): the hole starts at 9, the thread's 10 holed below it by
-- R2 already. An unknown anchor starts it at 1.
def anchoredWorld := go (quiesce 300 (go start [.viewOn 1 Space.main])) [.viewOff 1 Space.main, .missed 1, .foreignWrite 1 10, .missed 1, .tooLong 1 []]
#guard (anchoredWorld.store 1).holes == [(9, 9), (10, 10)]
#guard HistoryAgrees.b anchoredWorld
#guard tooLongHole none [1, 2, 3, 5, 8, 10, 11] == some (1, 10)
-- Private chats, basic groups and dialog tops (Task 5).
-- A chat with no message yet: `rc` a confirming one (a private chat or basic group), else a channel.
def freshChat (rc : Bool) : HistoryWorld :=
  ({ chats := [{ peer := 1, server := [], reconciles := rc }], nextId := 1, stores := [] } : HistoryWorld).launched
-- The spec's incident exactly: 1, 2 and 3 in order, 4 and 5 owed (the channel's difference, or the account's), a
-- chat-list page stores the top 5: 4 ends under a hole, on a channel and on a private chat.
def incidentByDialog (rc : Bool) : HistoryWorld :=
  go (freshChat rc) [.newMessage 1, .newMessage 1, .newMessage 1, .missed 1, .missed 1, .dialogTop 1 true]
#guard [false, true].all fun rc =>
  ((incidentByDialog rc).store 1).inHole 4 && ((incidentByDialog rc).store 1).stored.contains 5 &&
    HistoryAgrees.b (incidentByDialog rc)
-- A top that gives a chat its first anchor holds what lies below it under holes: 3 stored out of order, then the dialog's
-- top 8 is the anchor, [1, 7] holed.
def dialogFirstAnchor := go start [.foreignWrite 1 3, .dialogTop 1 true]
#guard (dialogFirstAnchor.store 1).anchor == 8 && (dialogFirstAnchor.store 1).inHole 5 &&
  (dialogFirstAnchor.store 1).inHole 7 && HistoryAgrees.b dialogFirstAnchor
-- The account reset (`.tooLong` on a confirming chat) deletes a stored id above the chat's top: 6, gone from the server
-- in a gap the store did not hear of; the top 4 is the anchor.
def accountResetDeletesAbove := go (quiesce 300 (go start [.viewOn 2 Space.main]))
  [.viewOff 2 Space.main, .gap 2 5 6 [6], .tooLong 2 []]
#guard !(accountResetDeletesAbove.store 2).stored.contains 6 && (accountResetDeletesAbove.store 2).anchor == 4 &&
  HistoryAgrees.b accountResetDeletesAbove

-- The account reset with an answer older than the store (`.resetPast`: another writer moved the account past it, the core
-- path keeping the newer pts): confirming chat 2 stores 1...8 in order and 11 out of order (a fill: [9, 10] under R2's
-- hole) and owes 9 and 12; the reset's answer has top 10. It keeps 11, which nothing would deliver again, under its hole,
-- anchored at it, so 9, delivered next, clears no hole and 12 clears only above 11: 11 waits for the chat's fill to
-- confirm it (the host's `testAnAccountResetKeepsAMessageAboveItsTopUnderAHoleBelowLaterInOrderDelivery`).
def pastStore : HStore := { stored := [1, 2, 3, 4, 5, 6, 7, 8, 11], holes := [(9, 10)], synced := some 8, behind := [9, 12] }
def pastWorld : HistoryWorld :=
  { chats := [{ peer := 2, server := List.range' 1 12, reconciles := true }], nextId := 13, stores := [(2, pastStore)] }
#guard HistoryAgrees.b pastWorld
def pastReset := go pastWorld [.resetPast 2 10]
#guard (pastReset.store 2).stored.contains 11 && (pastReset.store 2).stored.contains 10 &&
  (pastReset.store 2).anchor == 11 && (pastReset.store 2).inHole 11 && (pastReset.store 2).behind == [9, 12]
#guard HistoryAgrees.b pastReset
def pastThen9 := go pastReset [.deliverOwed 2 0]
#guard (pastThen9.store 2).stored.contains 9 && (pastThen9.store 2).inHole 11 && HistoryAgrees.b pastThen9
def pastThen12 := go pastThen9 [.deliverOwed 2 0]
#guard (pastThen12.store 2).stored.contains 12 && (pastThen12.store 2).inHole 11 && (pastThen12.store 2).anchor == 12 &&
  HistoryAgrees.b pastThen12
-- The move needs every server id above the top stored or owed: with 12 neither, the answer is not older than the store.
#guard (pastWorld.next (.resetPast 2 10)).isSome
#guard ({ pastWorld with stores := [(2, { pastStore with behind := [9] })] }.next (.resetPast 2 10)).isNone
-- With nothing kept above the top the top is the newest stored id and the anchor, but under the reset's hole with
-- everything above it, for the chat's next fill to confirm (the writer past the answer may have deleted it since; the
-- host's `testAnAccountResetPastTheAnswerLeavesAChatsTopForItsNextFillToConfirm`); 9, 11 and 12 still owed.
def pastNoKept : HistoryWorld :=
  { pastWorld with stores := [(2, { stored := [1, 2, 3, 4, 5, 6, 7, 8], synced := some 8, behind := [9, 11, 12] })] }
#guard HistoryAgrees.b pastNoKept
def pastNoKeptReset := go pastNoKept [.resetPast 2 10]
#guard (pastNoKeptReset.store 2).anchor == 10 && (pastNoKeptReset.store 2).inHole 10 &&
  (pastNoKeptReset.store 2).inHole 11 && (pastNoKeptReset.store 2).inHole 9 &&
  (pastNoKeptReset.store 2).behind == [9, 11, 12] && HistoryAgrees.b pastNoKeptReset

-- With no top in the answer's dialog (`.resetPastNoTop`, `top_message` 0, the server having nothing when it answered):
-- chat 2 stores 1...8 in order and 11 out of order, owes 9 and 12, and every server id is stored or owed. The reset keeps
-- everything under its hole, anchored at 11, so 9 and then 12 leave 11 under its hole for the chat's fill to confirm (the
-- host's `testAnAccountResetAnchorsAChatWithoutATopThatKeepsMessages`).
def noTopWorld : HistoryWorld :=
  { pastWorld with chats := [{ peer := 2, server := [1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12], reconciles := true }] }
#guard HistoryAgrees.b noTopWorld
def noTopReset := go noTopWorld [.resetPastNoTop 2]
#guard (noTopReset.store 2).anchor == 11 && (noTopReset.store 2).inHole 11 && (noTopReset.store 2).inHole 1 &&
  (noTopReset.store 2).behind == [9, 12] && HistoryAgrees.b noTopReset
def noTopThen := go noTopReset [.deliverOwed 2 0, .deliverOwed 2 0]
#guard (noTopThen.store 2).stored.contains 12 && (noTopThen.store 2).inHole 11 && HistoryAgrees.b noTopThen
-- It needs every server id stored or owed: with 10 the server's and neither, it does not apply.
#guard (pastWorld.next (.resetPastNoTop 2)).isNone
-- A chat that stores nothing keeps no anchor.
def noTopEmpty : HistoryWorld :=
  { pastWorld with chats := [{ peer := 2, server := [12], reconciles := true }], stores := [(2, { behind := [12] })] }
#guard ((go noTopEmpty [.resetPastNoTop 2]).store 2).synced == none && HistoryAgrees.b (go noTopEmpty [.resetPastNoTop 2])

-- A channel's account reset (`.channelReset`, `ResetState.swift`), each way it meets the channel (the host's
-- `HiddenGapTests`, "A channel's account reset, each way the reset meets it"). Channel 1 stores 1...5 in order, anchored
-- at 5 (`seedChannelUpTo5`).
def chanStore : HStore := { stored := [1, 2, 3, 4, 5], holes := [], synced := some 5 }
def chanWorld : HistoryWorld :=
  { chats := [{ peer := 1, server := [1, 2, 3, 4, 5], reconciles := false }], nextId := 6, stores := [(1, chanStore)] }
#guard HistoryAgrees.b chanWorld
-- Not in the answer (`unlisted`): the anchor and every post kept, all under the reset's hole from 1.
def unlistedReset := go chanWorld [.channelReset 1 .unlisted]
#guard (unlistedReset.store 1).anchor == 5 && (unlistedReset.store 1).stored == [1, 2, 3, 4, 5] &&
  [1, 2, 3, 4, 5].all (unlistedReset.store 1).inHole && (unlistedReset.store 1).unverified == [] &&
  unlistedReset.gaps == 1 && HistoryAgrees.b unlistedReset
-- Moved (`ahead`, the top 5): what it stores unverified, the top the anchor, 1...4 under the reset's hole, nothing above
-- the top holed (nothing stored above it). It owed nothing at or below the top.
def aheadReset := go chanWorld [.channelReset 1 (.ahead 5)]
#guard (aheadReset.store 1).anchor == 5 && [1, 2, 3, 4, 5].all (aheadReset.store 1).unverified.contains &&
  [1, 2, 3, 4].all (aheadReset.store 1).inHole && !(aheadReset.store 1).inHole 6 && (aheadReset.store 1).behind == [] &&
  HistoryAgrees.b aheadReset
-- Past the answer (`past`, the top 5) and at it (`atAnswer`): nothing marked, the anchor kept.
def chPastReset := go chanWorld [.channelReset 1 (.past 5)]
#guard (chPastReset.store 1).anchor == 5 && (chPastReset.store 1).unverified == [] && [1, 2, 3, 4].all (chPastReset.store 1).inHole &&
  HistoryAgrees.b chPastReset
def atAnswerReset := go chanWorld [.channelReset 1 (.atAnswer 5)]
#guard (atAnswerReset.store 1).anchor == 5 && (atAnswerReset.store 1).unverified == [] &&
  [1, 2, 3, 4].all (atAnswerReset.store 1).inHole && !(atAnswerReset.store 1).inHole 6 && HistoryAgrees.b atAnswerReset
-- No stored state (`fresh`, the top 7) with posts 1...3 stored and no anchor: the top stored and the anchor, 1...6 under
-- the reset's hole, what it stores unverified.
def freshStore : HStore := { stored := [1, 2, 3], holes := [(4, topId)] }
def freshWorld : HistoryWorld :=
  { chats := [{ peer := 1, server := List.range' 1 7, reconciles := false }], nextId := 8, stores := [(1, freshStore)] }
#guard HistoryAgrees.b freshWorld
def freshReset := go freshWorld [.channelReset 1 (.fresh 7)]
#guard (freshReset.store 1).anchor == 7 && (freshReset.store 1).stored.contains 7 &&
  (List.range' 1 6).all (freshReset.store 1).inHole && [1, 2, 3].all (freshReset.store 1).unverified.contains &&
  HistoryAgrees.b freshReset
-- Storing nothing (every channel of a first launch): nothing marked; a moved channel's write marks the top it stores.
def freshEmpty : HistoryWorld := { freshWorld with stores := [] }
def freshEmptyReset := go freshEmpty [.channelReset 1 (.fresh 7)]
#guard (freshEmptyReset.store 1).anchor == 7 && (freshEmptyReset.store 1).stored == [7] &&
  (freshEmptyReset.store 1).unverified == [] && HistoryAgrees.b freshEmptyReset
#guard ((go freshEmpty [.channelReset 1 (.ahead 7)]).store 1).unverified == [7]
-- A forum's thread with fill mark 4: the model holes it from above the mark (`addOthersEvery`); the host from 1, more.
def forumStore : HStore := { chanStore with spaceHoles := [((some 5, 0), [])], marks := [(5, 4)] }
def forumWorld : HistoryWorld := { chanWorld with stores := [(1, forumStore)] }
#guard HistoryAgrees.b forumWorld
def forumReset := go forumWorld [.channelReset 1 .unlisted]
#guard (forumReset.store 1).inHoleIn (some 5, 0) 5 && !(forumReset.store 1).inHoleIn (some 5, 0) 4 &&
  HistoryAgrees.b forumReset
-- Moved with no top (`dropAnchor`): everything 1...5 deleted on the server in a gap the store did not hear of (each
-- unverified), then 6 made and owed. Every post kept, unverified, under the reset's hole; no anchor; 6 still owed.
def chNoTopWorld := go chanWorld [.gap 1 1 5 [1, 2, 3, 4, 5], .missed 1]
#guard (chNoTopWorld.chat? 1).map (·.server) == some [6] && (chNoTopWorld.store 1).behind == [6] && HistoryAgrees.b chNoTopWorld
def chNoTopReset := go chNoTopWorld [.channelReset 1 .dropAnchor]
#guard (chNoTopReset.store 1).synced == none && (chNoTopReset.store 1).stored == [1, 2, 3, 4, 5] &&
  [1, 2, 3, 4, 5].all (chNoTopReset.store 1).unverified.contains && [1, 2, 3, 4, 5, 6].all (chNoTopReset.store 1).inHole &&
  (chNoTopReset.store 1).behind == [6] && HistoryAgrees.b chNoTopReset
-- Decision 1, at the answer: 6 made after the answer (owed), stored by a fill of the top (the anchor raised to 6); the
-- answer's top 5. 6 kept under the reset's hole, nothing cleared above the top, the anchor kept.
def keptWorld := go chanWorld [.missed 1, .foreignWrite 1 6]
#guard (keptWorld.store 1).anchor == 6 && (keptWorld.store 1).behind == [6] && HistoryAgrees.b keptWorld
def keptAtAnswer := go keptWorld [.channelReset 1 (.atAnswer 5)]
#guard (keptAtAnswer.store 1).stored.contains 6 && (keptAtAnswer.store 1).inHole 6 && (keptAtAnswer.store 1).inHole 5 &&
  (keptAtAnswer.store 1).anchor == 6 && HistoryAgrees.b keptAtAnswer
-- The difference then delivers 6 at the anchor: it clears nothing, 6 waits under its hole for the channel's fill.
def keptAtAnswerThen := go keptAtAnswer [.deliverOwed 1 0]
#guard (keptAtAnswerThen.store 1).inHole 6 && (keptAtAnswerThen.store 1).behind == [] && HistoryAgrees.b keptAtAnswerThen
-- Decision 1, moved: the same with the reset moving the pts. 6 kept, unverified, under the hole; the anchor the top 5, 6
-- still owed, its in-order delivery clearing above 5.
def keptAhead := go keptWorld [.channelReset 1 (.ahead 5)]
#guard (keptAhead.store 1).stored.contains 6 && (keptAhead.store 1).inHole 6 && (keptAhead.store 1).unverified.contains 6 &&
  (keptAhead.store 1).anchor == 5 && (keptAhead.store 1).behind == [6] && HistoryAgrees.b keptAhead
def keptAheadThen := go keptAhead [.deliverOwed 1 0]
#guard !(keptAheadThen.store 1).inHole 6 && (keptAheadThen.store 1).anchor == 6 && HistoryAgrees.b keptAheadThen
-- Past the answer, a store without an anchor (`past`, `unlisted`): none stays none.
def noAnchorWorld : HistoryWorld := { freshWorld with chats := [{ peer := 1, server := List.range' 1 5, reconciles := false }] }
#guard HistoryAgrees.b noAnchorWorld
#guard ((go noAnchorWorld [.channelReset 1 (.past 5)]).store 1).synced == none &&
  HistoryAgrees.b (go noAnchorWorld [.channelReset 1 (.past 5)])
#guard ((go noAnchorWorld [.channelReset 1 .unlisted]).store 1).synced == none &&
  HistoryAgrees.b (go noAnchorWorld [.channelReset 1 .unlisted])
-- The conditions: 5, above the top 4, stored and not owed: the answer is not at or ahead of the store, nor without a
-- top; past it, yes.
#guard (chanWorld.next (.channelReset 1 (.atAnswer 4))).isNone && (chanWorld.next (.channelReset 1 (.ahead 4))).isNone &&
  (chanWorld.next (.channelReset 1 (.fresh 4))).isNone && (chanWorld.next (.channelReset 1 .dropAnchor)).isNone &&
  (chanWorld.next (.channelReset 1 (.past 4))).isSome
-- 5 neither stored nor owed: not past the answer either; a top not on the server never applies.
def unheld5 : HistoryWorld := { chanWorld with stores := [(1, { stored := [1, 2, 3, 4], holes := [(5, topId)], synced := some 4 })] }
#guard (unheld5.next (.channelReset 1 (.past 4))).isNone && (chanWorld.next (.channelReset 1 (.atAnswer 7))).isNone
-- A confirming chat's reset is `tooLong`'s (`accountResetStoreAll`), never this one.
#guard (({ chanWorld with chats := chanWorld.chats ++ [{ peer := 2, server := [1], reconciles := true }] } : HistoryWorld).next
  (.channelReset 2 .unlisted)).isNone

-- At the answer with the anchor above the top (the host's
-- `testAnAccountResetAtTheAnswerLeavesNoOwedPostBelowAnAnchorAboveItsTopUnheld`): channel 1 without an anchor owes 10,
-- 11 and 12; a dialog's top, 12, gives it its first anchor with [1, 11] holed; 12 is deleted. The reset's answer has
-- top 8: nothing is stored above it, so the holes from it up go and the anchor comes down to 8. Another writer's store
-- of 11 then holes [9, 10] below itself.
def chAnchorAbove := go start [.missed 1, .missed 1, .missed 1, .dialogTop 1 true, .delete 1 12]
#guard (chAnchorAbove.store 1).anchor == 12 && (chAnchorAbove.store 1).behind == [10, 11, 12] &&
  HistoryAgrees.b chAnchorAbove
def chAnchorAboveReset := go chAnchorAbove [.channelReset 1 (.atAnswer 8)]
#guard (chAnchorAboveReset.store 1).anchor == 8 && !(chAnchorAboveReset.store 1).inHole 10 &&
  HistoryAgrees.b chAnchorAboveReset
def chAnchorAboveThen := go chAnchorAboveReset [.foreignWrite 1 11]
#guard (chAnchorAboveThen.store 1).inHole 10 && HistoryAgrees.b chAnchorAboveThen
-- A forum's topic tops and the reply targets, stored `.Random` in the reset's transaction under its hole: another
-- writer's store after the move (`foreignWrite`), here 5 below the fresh channel's top 7.
def chTopicTop := go freshWorld [.channelReset 1 (.fresh 7), .foreignWrite 1 5]
#guard (chTopicTop.store 1).stored.contains 5 && (chTopicTop.store 1).anchor == 7 && HistoryAgrees.b chTopicTop
-- D2, the top deleted while the answer was in flight: the host stores no top and clears nothing above it, yet a moved
-- channel takes it as its anchor. The model's move, the deletion and the reset's hole again reach the host's state:
-- the anchor 7, nothing stored anew, everything holed.
def chTopDeleted := go chanWorld [.missed 1, .missed 1, .channelReset 1 (.ahead 7), .delete 1 7, .channelReset 1 .unlisted]
#guard !(chTopDeleted.store 1).stored.contains 7 && (chTopDeleted.store 1).anchor == 7 &&
  [6, 7, 8].all (chTopDeleted.store 1).inHole && HistoryAgrees.b chTopDeleted
-- At the answer: the deletion, then the reset's hole.
def chTopDeletedAt := go chanWorld [.missed 1, .missed 1, .delete 1 7, .channelReset 1 .unlisted]
#guard (chTopDeletedAt.store 1).anchor == 5 && [6, 7].all (chTopDeletedAt.store 1).inHole && HistoryAgrees.b chTopDeletedAt
-- A forum's topic top newer than the dialog's (the topics' answer comes after the dialogs'), stored `.Random` in the
-- reset's transaction after its hole and before the clear: the reset's hole, the store, then the move. Nothing clears
-- above the dialog's top 5, and the anchor stays 5 under the store of 6.
def chTopicNewer := go chanWorld [.missed 1, .channelReset 1 .unlisted, .foreignWrite 1 6, .channelReset 1 (.atAnswer 5)]
#guard (chTopicNewer.store 1).anchor == 5 && (chTopicNewer.store 1).stored.contains 6 && (chTopicNewer.store 1).inHole 6 &&
  HistoryAgrees.b chTopicNewer
-- A channel a too-long answer moved past the reset's answer (the host's `past`) with more ids above the answer's top 5
-- than the too-long answer stored: 6 and 7 lie under its hole, neither stored nor owed, so `past` does not apply. The
-- host's write is the reset's hole and its top's store: `unlisted`, then for a top it did not store (6) `foreignWrite`.
def chPastTooLong := go chanWorld [.missed 1, .missed 1, .missed 1, .missed 1, .tooLong 1 []]
#guard (chPastTooLong.store 1).behind == [] && !(chPastTooLong.store 1).stored.contains 6 &&
  (chPastTooLong.next (.channelReset 1 (.past 5))).isNone && HistoryAgrees.b chPastTooLong
#guard HistoryAgrees.b (go chPastTooLong [.channelReset 1 .unlisted])
def chPastTooLongTop := go chPastTooLong [.channelReset 1 .unlisted, .foreignWrite 1 6]
#guard (chPastTooLongTop.store 1).anchor == 9 && (chPastTooLongTop.store 1).inHole 6 && HistoryAgrees.b chPastTooLongTop
-- On chat 2: an owed id (12) stored by a dialog top above the anchor (10, 11 owed below it), then deleted unheard in a
-- gap, then a push in order (13): the deleted message stays under a hole, and the extras clause holds.
def gapThenInOrder := go start [.newMessage 2, .missed 2, .missed 2, .dialogTop 2 false, .gap 2 12 12 [12], .newMessage 2]
#guard (gapThenInOrder.store 2).inHole 12 && (gapThenInOrder.store 2).stored.contains 12 &&
  (gapThenInOrder.store 2).stored.contains 13 && HistoryAgrees.b gapThenInOrder

-- Holes per space (Task 1): an untouched space is one hole over every id; setting one space's holes leaves the others.
#guard ({} : HStore).holesIn (some 7, 0) == [(1, topId)]
#guard (({} : HStore).withHolesIn (some 7, 0) []).holesIn (some 7, 0) == []
#guard (({} : HStore).withHolesIn (some 7, 0) []).holes == [(1, topId)]
#guard (({} : HStore).withHoles [(3, 4)]).holesIn (none, 1) == [(1, topId)]

-- G and the writers' rules on the main history (Task 2).
-- The incident (spec, Goal 2): 10 in order, 11 and 12 owed, another writer stores 12: 11 ends under a hole.
def incident := go viewed [.viewOff 1 Space.main, .newMessage 1, .missed 1, .missed 1, .foreignWrite 1 12]
#guard (incident.store 1).inHole 11
#guard HistoryAgrees.b incident
-- A fill of the whole history, answered ([5, 8]) before 10 and 11 were owed, commits its close (5, top) after another
-- writer stored 11: 10 stays a hole (I-2: [max 9 (A + 1), 10]); without the rule 10 is missing below 11.
def keptBelow := go start [.viewOn 1 Space.main, .want 1 Space.main, .deliver 0, .perform 0, .answer 0, .missed 1, .missed 1,
  .foreignWrite 1 11, .deliver 0, .perform 0]
#guard (keptBelow.store 1).inHole 10
#guard HistoryAgrees.b keptBelow
#guard ((quiesce 600 keptBelow).store 1).holes.all fun h => h.2 < 10 || 11 < h.1
-- Two fills of one chat's top in flight (the old path's preloader and view; the host's
-- `testAFillAnsweredBeforeAnotherFillsPageKeepsTheHoleBelowIt`): 1...5 stored, anchor 5, 6... a hole. The second fill,
-- answered after 41 (unseen) and 42, 43 were made, stored 42 and 43, closed 42... and raised the anchor to 43. The first
-- fill's answer (30...40) was taken before 41: its close keeps the hole over 41, whatever the anchor.
def afterSecondFill : HStore := { stored := [1, 2, 3, 4, 5, 42, 43], holes := [(6, 41)], synced := some 43 }
#guard ((afterSecondFill.storePage (List.range' 30 11) (6, topId)).closeFill (List.range' 30 11) (6, topId) 5).inHole 41
-- The same, with the second fill's page deleted before the first commits (nothing stored above 41 then, the anchor
-- still 43): the anchor's rise past 41 since the first fill went out keeps its hole, so a later store above it (44,
-- R2's hole from 44) never stands beside 40 over it.
def secondPageDeleted : HStore := { afterSecondFill with stored := [1, 2, 3, 4, 5] }
def firstClosesOverDeleted := (secondPageDeleted.storePage (List.range' 30 11) (6, topId)).closeFill (List.range' 30 11) (6, topId) 5
#guard firstClosesOverDeleted.inHole 41
#guard (firstClosesOverDeleted.storeOutFresh 44).inHole 41
-- Owed ids delivered one at a time (a push each, Postbox's `testInOrderDeliveryBelowTheAnchorKeepsTheHoleOverTheNextOwedId`):
-- owed 10...13, a fill of the top (12, 13) raises the anchor to 13 past 10 and 11 (still under the hole below its page),
-- 12 and 13 are deleted, then 10 comes alone. It clears no hole at or below the anchor: 11 stays under its hole beside
-- the next store above the anchor (15), until it comes too.
def owedPassedByTopFill := go start [.missed 1, .missed 1, .missed 1, .missed 1, .viewOn 1 Space.main, .want 1 Space.main, .deliver 0,
  .perform 0, .answer 0, .deliver 0, .perform 0, .viewOff 1 Space.main, .delete 1 12, .delete 1 13, .deliverOwed 1 0]
#guard (owedPassedByTopFill.store 1).synced == some 13
#guard (owedPassedByTopFill.store 1).stored.contains 10 && !(owedPassedByTopFill.store 1).stored.contains 11
#guard (owedPassedByTopFill.store 1).inHole 11
#guard HistoryAgrees.b owedPassedByTopFill
#guard HistoryAgrees.b (go owedPassedByTopFill [.newMessage 1, .missed 1, .foreignWrite 1 15])
-- A batch below the anchor clears nothing above it either: 14, stored just above the anchor 13 under a hole for its next
-- fill, keeps its hole when 10 comes alone (Postbox's `testInOrderDeliveryBelowTheAnchorKeepsTheHoleOverAStoredMessageAboveIt`).
def storedAboveAnchor : HStore := { stored := [1, 2, 3, 4, 5, 6, 7, 8, 9, 14], holes := [(10, 11), (14, 14)], synced := some 13 }
#guard (storedAboveAnchor.deliverInOrder [10]).inHole 14 && (storedAboveAnchor.deliverInOrder [10]).inHole 11
#guard (storedAboveAnchor.dialogTopAll (fun _ => [Space.main]) false false 10).inHole 14
def owedPassedCaughtUp := go owedPassedByTopFill [.newMessage 1, .missed 1, .foreignWrite 1 15, .deliverOwed 1 0]
#guard [10, 11, 15].all (owedPassedCaughtUp.store 1).stored.contains && HistoryAgrees.b owedPassedCaughtUp
-- A fill below a message stored before it went out keeps nothing (the host's
-- `testAFillBelowAMessageStoredBeforeItWentOutClosesItsRange`): 6...49 under 50, a fill of 49 down answered empty.
def under50 : HStore := { stored := [1, 2, 3, 4, 5, 50], holes := [(6, 49)], synced := some 5 }
#guard (under50.closeFill [] (1, 49) 50).holes == []
-- A push while behind is held: owed, not stored.
def held := go incident [.newMessage 1]
#guard (held.store 1).behind == [11, 12, 13]
#guard !(held.store 1).stored.contains 13
-- The difference delivers the owed in order: the anchor follows, and the hole below 12 goes once 11 is stored.
def caughtUp := go held [.deliverOwed 1 0, .deliverOwed 1 0, .deliverOwed 1 0]
#guard (caughtUp.store 1).synced == some 13
#guard !(caughtUp.store 1).inHole 11
#guard HistoryAgrees.b caughtUp
-- An owed id deleted before the difference delivers it stores nothing and proves nothing; the next one delivered (12)
-- moves the anchor past it, with no hole above 11.
def deliverOwedDeletedFirst := go incident [.delete 1 11, .deliverOwed 1 0]
#guard (deliverOwedDeletedFirst.store 1).synced == some 10 && (deliverOwedDeletedFirst.store 1).inHole 11
#guard HistoryAgrees.b deliverOwedDeletedFirst
def deliverOwedDeleted := go deliverOwedDeletedFirst [.deliverOwed 1 0]
#guard (deliverOwedDeleted.store 1).synced == some 12
#guard !(deliverOwedDeleted.store 1).stored.contains 11
#guard HistoryAgrees.b deliverOwedDeleted
-- Batches (the owner's batch move, 2026-11-19): a page of the difference delivers the lowest owed ids as one batch, and
-- a push of several messages of one chat is one batch too (`StateReplayBatching` merges a final state's adds; the host's
-- `testAPageOfTheDifferenceIsStoredAsOneBatch`, `testAPushOfSeveralMessagesIsStoredAsOneBatch`).
-- A page of all three owed (11, 12, 13) ends where three pages of one do (`caughtUp`).
def caughtUpAtOnce := go held [.deliverOwed 1 2]
#guard (caughtUpAtOnce.store 1).synced == some 13 && !(caughtUpAtOnce.store 1).inHole 11 &&
  (caughtUpAtOnce.store 1).behind == [] && HistoryAgrees.b caughtUpAtOnce
-- A page of the lowest two (11, 12) keeps the hole over the rest (13, under 14's R2 hole): the anchor at 12.
def restUnderHole := go incident [.missed 1, .missed 1, .foreignWrite 1 14, .deliverOwed 1 1]
#guard (restUnderHole.store 1).synced == some 12 && (restUnderHole.store 1).behind == [13, 14] &&
  (restUnderHole.store 1).inHole 13 && HistoryAgrees.b restUnderHole
-- A page skips an owed id deleted since (12): the anchor at 13, 12 gone.
def pageSkipsDeleted := go held [.delete 1 12, .deliverOwed 1 2]
#guard (pageSkipsDeleted.store 1).synced == some 13 && !(pageSkipsDeleted.store 1).stored.contains 12 &&
  [11, 13].all (pageSkipsDeleted.store 1).stored.contains && HistoryAgrees.b pageSkipsDeleted
-- A page whose every id was deleted (11, 12) stores nothing and proves nothing: the anchor stays at 10.
def pageAllDeleted := go held [.delete 1 11, .delete 1 12, .deliverOwed 1 1]
#guard (pageAllDeleted.store 1).synced == some 10 && (pageAllDeleted.store 1).behind == [13] &&
  HistoryAgrees.b pageAllDeleted
#guard ((go pageAllDeleted [.deliverOwed 1 0]).store 1).synced == some 13
-- A page spanning the anchor 13 (owed 10 and 11 below it, 14 above, 12 and 13 gone) clears from just above the anchor and,
-- nothing stored above it, every hole above; 10 and 11 keep their hole (Postbox's
-- `testAnInOrderBatchSpanningTheAnchorClearsFromJustAboveIt`).
def owedBeforeTopFill := go start [.missed 1, .missed 1, .missed 1, .missed 1, .viewOn 1 Space.main, .want 1 Space.main,
  .deliver 0, .perform 0, .answer 0, .deliver 0, .perform 0, .viewOff 1 Space.main, .delete 1 12, .delete 1 13]
def pageSpanningAnchor := go owedBeforeTopFill [.newMessage 1, .deliverOwed 1 4]
#guard (pageSpanningAnchor.store 1).synced == some 14 && [10, 11, 14].all (pageSpanningAnchor.store 1).stored.contains &&
  (pageSpanningAnchor.store 1).inHole 11 && HistoryAgrees.b pageSpanningAnchor
def owedAroundAnchor : HStore := { stored := [1, 2, 3, 4, 5, 6, 7, 8, 9], holes := [(10, 11), (14, topId)], synced := some 13 }
#guard (owedAroundAnchor.deliverInOrder [10, 11, 15]).holes == [(10, 11)] &&
  (owedAroundAnchor.deliverInOrder [10, 11, 15]).synced == some 15
-- A page wholly below the anchor 14 (owed 10, 11 and 12 passed by a fill to the top, 13 and 14 gone) proves nothing of the
-- next owed id: 12 keeps its hole, also beside a later store above the anchor (Postbox's
-- `testAnInOrderBatchBelowTheAnchorKeepsTheHoleOverTheNextOwedId`).
def pageBelowAnchor := go start [.missed 1, .missed 1, .missed 1, .missed 1, .missed 1, .viewOn 1 Space.main,
  .want 1 Space.main, .deliver 0, .perform 0, .answer 0, .deliver 0, .perform 0, .viewOff 1 Space.main, .delete 1 13,
  .delete 1 14, .deliverOwed 1 1]
#guard (pageBelowAnchor.store 1).synced == some 14 && [10, 11].all (pageBelowAnchor.store 1).stored.contains &&
  (pageBelowAnchor.store 1).inHole 12 && HistoryAgrees.b pageBelowAnchor
def pageBelowAnchorThenAbove := go pageBelowAnchor [.newMessage 1, .missed 1, .foreignWrite 1 16]
#guard (pageBelowAnchorThenAbove.store 1).inHole 12 && HistoryAgrees.b pageBelowAnchorThenAbove
-- A batch onto no anchor keeps the holes inside it (Postbox's `testAnInOrderBatchOntoNoAnchorKeepsTheHolesInsideIt`).
#guard (({} : HStore).deliverInOrder [14, 15, 16]).holes == [(1, 15)] &&
  (({} : HStore).deliverInOrder [14, 15, 16]).synced == some 16
-- A push of three messages onto a chat that owes nothing is one batch: the world `missed` for each, then a page of all
-- three, makes (`newMessages_chain`); while the chat owes, every message of it is owed, as `missed` for each.
def pushThree := go viewed [.newMessages 1 2]
#guard (pushThree.store 1).synced == some 12 && [10, 11, 12].all (pushThree.store 1).stored.contains &&
  HistoryAgrees.b pushThree
#guard pushThree == go viewed [.missed 1, .missed 1, .missed 1, .deliverOwed 1 2]
def pushHeld := go incident [.newMessages 1 1]
#guard (pushHeld.store 1).behind == [11, 12, 13, 14] && pushHeld == go incident [.missed 1, .missed 1] &&
  HistoryAgrees.b pushHeld
-- In order onto no anchor: [1, x − 1] holed (R1's note), x itself clear.
def firstInOrder := go start [.newMessage 1]
#guard (firstInOrder.store 1).inHole 9 && !(firstInOrder.store 1).inHole 10
#guard HistoryAgrees.b firstInOrder
-- A gap above the anchor raises it, with its hole from just above the old one (R4's shape).
def gapAbove := go viewed [.gap 1 9 9 []]
#guard (gapAbove.store 1).synced == some 9 && (gapAbove.store 1).inHole 9
-- A fill to the top of a channel raises its anchor; a confirming chat's does not.
#guard (viewed.store 1).synced == some 8
#guard ((quiesce 300 (go start [.viewOn 2 Space.main])).store 2).synced == none

-- Spaces (Task 3): a message lies in the main history, in its thread and in its tags (`spaces`, fixed with the world);
-- each space keeps its own holes, G holds in each, and every writer holes the spaces it writes as Postbox does.
/-- Thread 5 holds 6...12 and 18...22; tag 1 holds 6 and 12. -/
def mT (i : Nat) : List Space :=
  Space.main :: (if 6 ≤ i && i ≤ 22 && !(13 ≤ i && i ≤ 17) then [((some 5, 0) : Space)] else []) ++
    (if i == 6 || i == 12 then [((none, 1) : Space)] else [])
def th5 : Space := (some 5, 0)
def tag1 : Space := (none, 1)
/-- Synced to 4: 1...4 stored, no hole anywhere; thread 5 and tag 1 written down with none. -/
def synced4 : HStore := { stored := [1, 2, 3, 4], holes := [], synced := some 4, spaceHoles := [(th5, []), (tag1, [])] }
-- A thread fill storing 12 holes the main history (and 12's tag) below it from just above the anchor: [5, 11].
def threadFillHolesMain := synced4.storePageIn mT th5 [12] (12, topId)
#guard [5, 11].all threadFillHolesMain.inHole && !threadFillHolesMain.inHole 12
#guard [5, 11].all (threadFillHolesMain.inHoleIn tag1)
-- A main fill storing 12 (thread 5's and tag 1's) holes thread 5 and tag 1 below its range: [5, 11].
def mainFillHolesBelowPage := ({ synced4 with holes := [(5, topId)] } : HStore).storePageIn mT Space.main [12] (12, topId)
#guard [5, 11].all (mainFillHolesBelowPage.inHoleIn th5) && [5, 11].all (mainFillHolesBelowPage.inHoleIn tag1)
#guard !mainFillHolesBelowPage.inHoleIn th5 12
-- A link's page above a thread closed to its top earlier (6...10 stored, no hole, the anchor 4): the fill closing
-- 18...22 holes the thread between its newest, 10, and the page: [11, 17]; with the thread's fill mark at 12, [13, 17].
def thread6to10 : HStore := { synced4 with stored := [1, 2, 3, 4, 6, 7, 8, 9, 10] }
def linkPage := thread6to10.storePageIn mT th5 [18, 19, 20, 21, 22] (18, 22)
#guard (linkPage.holesIn th5).filter (fun h => h.1 ≤ 17) == [(11, 17)]
def linkPageMarked := ({ thread6to10 with marks := [(5, 12)] } : HStore).storePageIn mT th5 [18, 19, 20, 21, 22] (18, 22)
#guard (linkPageMarked.holesIn th5).filter (fun h => h.1 ≤ 17) == [(13, 17)]
-- A too-long answer holes every space from just above the anchor, a thread's from above its fill mark.
def tooLongEverySpace := tooLongStoreAll mT synced4 [1, 2, 3, 4, 6, 9]
#guard [5, 8].all (tooLongEverySpace.inHoleIn tag1) && [5, 8].all (tooLongEverySpace.inHoleIn th5)
def tooLongMarked := tooLongStoreAll mT { synced4 with stored := [1, 2, 3, 4, 6], marks := [(5, 6)] } [1, 2, 3, 4, 6, 30, 31]
#guard !tooLongMarked.inHoleIn th5 6 && tooLongMarked.inHoleIn th5 7
-- C4b.2a, Q4(a): the pinned tag from 1, not from above the anchor.
#guard tooLongEverySpace.inHoleIn pinnedSpace 1 && tooLongEverySpace.inHoleIn pinnedSpace 8 &&
  !tooLongEverySpace.inHoleIn pinnedSpace 9
-- Q4(c): the host stores every message the answer carries (`n`); the world's server answers the newest `hCount`.
#guard [5, 6, 9].all (tooLongStoreAll mT synced4 [5, 6, 9] 3).stored.contains
#guard [6, 9].all (tooLongStoreAll mT synced4 [5, 6, 9]).stored.contains && !(tooLongStoreAll mT synced4 [5, 6, 9]).stored.contains 5
-- Q4(d): a dialogs reset with no top writes no hole and stores nothing.
#guard dialogsResetStoreAll mT synced4 0 [] == synced4
-- Q4(f): an account reset's chat listed with no top deletes everything it stored, its history holed from 1.
#guard (accountResetNoTopAll mT synced4).stored == [] && [1, 4, 9].all ((accountResetNoTopAll mT synced4).inHoleIn Space.main)
-- Q4(b): a topic's top valid range starts at its merged run of holes, or just above its newest stored message.
#guard holeRunStart [(5, 9), (10, 20)] 10 == 5 && holeRunStart [(5, 9), (11, 20)] 11 == 11 && holeRunStart [] 1 == 1
def topicHoled : HStore := { synced4 with stored := [1, 2, 3, 4, 6], spaceHoles := [(th5, [(7, 9), (10, topId)])] }
#guard topicHoled.topicLower mT 5 == 7
#guard ({ topicHoled with spaceHoles := [(th5, [])] } : HStore).topicLower mT 5 == 7
-- The reset holes the topic's own space and seeds and holes each of its tag spaces from there up.
def topicReset := ({ topicHoled with spaceHoles := [(th5, [(8, 9)])] } : HStore).topicListReset mT [5]
#guard topicReset.inHoleIn th5 8 && topicReset.inHoleIn th5 100 && !topicReset.inHoleIn th5 7 && topicReset.seeded ((some 5, 1) : Space) &&
  topicReset.inHoleIn ((some 5, 1) : Space) 1
-- Phase C2 (H1, H2): the too-long answer as the host makes it, from its primitive writes (`HoleRunConfig.apply`, which
-- differential test 5 ties to Postbox): the answer's messages, its top `.UpperHistoryBlock` (the holes from it up cleared
-- when it lies above the anchor and nothing is stored above it), the hole from just above the anchor to below the top in
-- every space, then the anchor raised to the top, never lowered (`raiseHistoryAnchor`: `setAnchor` at the higher one).
def plainRun : HoleRunConfig := { channel := true, threads := #[], msgs := #[] }
def tooLongAsHost (s : HStore) (server : List Nat) (ops : List HoleOp) : Bool :=
  plainRun.canonical (tooLongStoreAll plainRun.spacesOf s server).raised 10 == plainRun.canonical (ops.foldl plainRun.apply s) 10
-- Since C4b.2a the pinned tag is holed from 1 too (`addHolesFromPreviousState`).
#guard tooLongAsHost plainRun.initial [1, 2, 3, 5] [.upper 5, .random 3, .holeEvery 1 4, .addHole 0 1024 0 1 4, .setAnchor true 5]
-- A post kept above the top: nothing cleared.
#guard tooLongAsHost { plainRun.initial with stored := [7] } [1, 2, 3, 5]
  [.upper 5, .random 3, .holeEvery 1 4, .addHole 0 1024 0 1 4, .setAnchor true 5]
-- The top below the anchor (7 and 8 gone from the server, 7 under a hole): nothing cleared, the anchor stays at 8.
def anchor8 : HStore :=
  { stored := [1, 2, 3, 4, 5, 6, 8], holes := [(7, 7)], synced := some 8, spaceHoles := [((none, 1), [(7, 7)]), ((none, 2), [(7, 7)])] }
#guard tooLongAsHost anchor8 [1, 2, 3, 4, 5, 6] [.upper 6, .random 5, .setAnchor true 8]
-- Phase C2 (H4): a forum's account reset holes each topic from 1, its fill mark set aside (`ResetState.swift`'s
-- `addHole(threadId:, .everywhere, 1 ... max)` after `addHoleInEverySpace`, which holes a topic from above its mark); a
-- plain channel's topic stays holed from above its mark (topic 5, filled to its mark 4).
def forumRun : HoleRunConfig := { channel := true, threads := #[5], msgs := #[] }
def forumMarked : HStore :=
  { stored := [1, 2, 3, 4], holes := [], synced := some 4, spaceHoles := [(th5, []), (tag1, []), (((none, 2) : Space), [])],
    marks := [(5, 4)] }
def resetAsHost (forum : Bool) (ops : List HoleOp) : Bool :=
  forumRun.canonical (channelResetWrite forumRun.spacesOf forumMarked .unlisted forum).raised 10 ==
    forumRun.canonical (ops.foldl forumRun.apply forumMarked) 10
#guard resetAsHost true [.holeEvery 1 topId, .addHole 5 0 0 1 topId]
#guard resetAsHost false [.holeEvery 1 topId]
-- Phase C2 (H3): a dialog's top writes no anchor a chat has, so the account reset's hole over what a channel stores
-- above the top (posts the server may have deleted) stays through in-order delivery; the host's
-- `setHistoryAnchorFromDialogTop` keeps an anchor above the top since the owner's fix of 2026-12-02
-- (`HistoryAnchorLagTests.testAStatelessChannelsDialogTopKeepsTheHoleOverWhatItStoresAbove`).
def ghostsHeld : HStore := { stored := [1, 2, 3, 4, 5, 6, 7, 8, 9, 10], holes := [(1, topId)], synced := some 10 }
def mainOnly (_ : Nat) : List Space := [Space.main]
#guard [6, 7, 8, 9, 10].all ((ghostsHeld.dialogTopAll mainOnly false true 5).raised.deliverAll mainOnly [11]).raised.inHole
-- A channel's dialog top (C4b.1's P5 and B, the app's rules): with its new state, an anchor below the top rises to it
-- over `(anchor, top − 1]` holed in every space, the ids at or below the anchor not holed again; with a state it had, no
-- anchor is written, neither a first one nor a raise.
def chAnchored4 : HStore := { stored := [1, 2, 3, 4], holes := [], synced := some 4, spaceHoles := [(tag1, [])] }
def chTop9New := (chAnchored4.dialogTopAll (fun i => if i == 7 then [Space.main, tag1] else [Space.main]) false true 9).raised
#guard chTop9New.anchor == 9 && [5, 6, 7, 8].all chTop9New.inHole && [5, 8].all (chTop9New.inHoleIn tag1) &&
  ![1, 4, 9].any chTop9New.inHole && !chTop9New.inHoleIn tag1 3
def chTop9Kept := chAnchored4.dialogTopAll mainOnly false false 9
#guard chTop9Kept.synced == some 4
#guard (({ stored := [], holes := [(1, topId)] } : HStore).dialogTopAll mainOnly false false 9).synced == none
#guard (({ stored := [], holes := [(1, topId)] } : HStore).dialogTopAll mainOnly false true 9).synced == some 9
-- A confirming chat ignores `newState`: its first anchor from the top, none with a stored id above it.
#guard (({ stored := [], holes := [(1, topId)] } : HStore).dialogTopAll mainOnly true false 9).synced == some 9
#guard (({ stored := [12], holes := [(1, topId)] } : HStore).dialogTopAll mainOnly true true 9).synced == none
-- In-order delivery clears what it proves in the delivered message's thread: (4, 6] in thread 5.
def inOrderClearsItsThread := ({ synced4 with spaceHoles := [(th5, [(5, topId)])] } : HStore).deliverAll mT [6]
#guard !inOrderClearsItsThread.inHoleIn th5 5 && !inOrderClearsItsThread.inHoleIn th5 6 && inOrderClearsItsThread.inHoleIn th5 7
-- One batch clears each delivered thread over all of it (Postbox's
-- `testAnInOrderBatchClearsEachDeliveredThreadOverTheWholeBatch`): 4 and 6 in thread 5, 5 in none, from the anchor 3.
-- Thread 5 loses its hole over 5 too; delivered one at a time, 5 stays under it.
def m46 (i : Nat) : List Space := Space.main :: (if i == 4 || i == 6 then [th5] else [])
def thread5From4 : HStore := { stored := [1, 2, 3], holes := [], synced := some 3, spaceHoles := [(th5, [(4, topId)])] }
#guard (thread5From4.deliverAll m46 [4, 5, 6]).holesIn th5 == [(7, topId)]
#guard (((thread5From4.deliverAll m46 [4]).deliverAll m46 [5]).deliverAll m46 [6]).inHoleIn th5 5
-- A thread no store touched is one hole over every id, and G holds in it.
def newThreadWorld : HistoryWorld := { start with spaces := [(3, { thread := some 9 }), (5, { thread := some 9 })] }
#guard (newThreadWorld.store 1).holesIn (some 9, 0) == [(1, topId)]
#guard HistoryAgrees.b newThreadWorld && HistoryAgrees.b (quiesce 300 (go newThreadWorld [.viewOn 1 Space.main]))
-- A main fill's close takes from every tag what it takes from the main history: I-2's window keeps only the main
-- history's holes there (41, not 42, which the main history holds no hole over).
def tagCloseKeepsMainHoles := commitStoreIn (fun _ => [Space.main]) Space.main true afterSecondFill (List.range' 30 11) []
  (List.range' 30 11) (6, topId) 5
#guard tagCloseKeepsMainHoles.inHoleIn tag1 41 && !tagCloseKeepsMainHoles.inHoleIn tag1 42
-- A channel thread's fill to its top raises the thread's fill mark to its page's newest when nothing below it, above the
-- floor, is unproven (5 under the thread's hole, 6...10 closed).
def threadTopFill := commitStoreIn mT th5 true { synced4 with spaceHoles := [] } [6, 7, 8, 9, 10] [] [6, 7, 8, 9, 10] (6, topId) 4
#guard threadTopFill.markOf 5 == 10
#guard (commitStoreIn mT th5 false { synced4 with spaceHoles := [] } [6, 7, 8, 9, 10] [] [6, 7, 8, 9, 10] (6, topId) 4).markOf 5 == 0
-- A link on the main history lands above ids its space has not seen (Task 2's own-space rule, reachable now): synced to
-- 8, then 10...14 made unseen; a link around 14 stores 12...14 and holes below them down to the anchor: 10 and 11.
def linkAbove := go viewed [.viewOff 1 Space.main, .missed 1, .missed 1, .missed 1, .missed 1, .missed 1,
  .link 1 Space.main 14, .perform 0, .answer 0, .deliver 0, .perform 0]
#guard (linkAbove.store 1).stored.contains 14
#guard (linkAbove.store 1).inHole 10 && (linkAbove.store 1).inHole 11
#guard HistoryAgrees.b linkAbove
-- A fill to the top raises the anchor every space shares, so it holes every space first: thread 3 (or tag 1) filled to its top earlier,
-- 6 (its) and 7, 8 made unseen; a main fill from the top answered [7, 8] raises the anchor to 8 and first holes the
-- space over the main history's hole it passes (6), so 9, stored there out of order later, stands above a hole, not
-- beside 4 with 6 missing.
def recTop : PageRec := { token := ⟨90⟩, gaps := 0, entry := e1top, b := bounds e1top.direction e1top.count, ids := [7, 8], next := 9, newest := 5 }
def topRaiseWorld (sp : Space) (ms : MsgSpaces) : HistoryWorld :=
  { chats := [{ peer := 1, server := [1, 2, 3, 4, 5, 6, 7, 8], reconciles := false }], nextId := 9,
    stores := [(1, { stored := [1, 2, 3, 4, 5], holes := [(6, topId)], synced := some 5, behind := [6, 7, 8], spaceHoles := [(sp, [])] })],
    spaces := [(4, ms), (6, ms), (9, ms)], answered := [recTop] }
def topRaised (sp : Space) (ms : MsgSpaces) : HistoryWorld :=
  (topRaiseWorld sp ms).commit ⟨91⟩ { entry := e1top, content := some ⟨90⟩, closed := (7, topId), gone := [] }
#guard ((topRaised (some 3, 0) { thread := some 3 }).store 1).synced == some 8
#guard ((topRaised (some 3, 0) { thread := some 3 }).store 1).inHoleIn (some 3, 0) 6
#guard HistoryAgrees.b (go (topRaised (some 3, 0) { thread := some 3 }) [.missed 1, .foreignWrite 1 9])
#guard ((topRaised (none, 1) { tags := [1] }).store 1).inHoleIn (none, 1) 6
#guard HistoryAgrees.b (go (topRaised (none, 1) { tags := [1] }) [.missed 1, .foreignWrite 1 9])
-- A retag (P5 of the C4a.2 plan): 8, stored out of order above the anchor 3 with 4–7 unheld, is pinned (tag 1, whose
-- space held nothing and no hole). Tag 1's space holes 4–7 below it, so 5, pinned and unheld, is under a hole there
-- and G holds; an unpin writes nothing; a message not stored, or another chat's, cannot be retagged.
def pinWorld : HistoryWorld :=
  { chats := [{ peer := 1, server := [1, 2, 3, 5, 8], reconciles := false }, { peer := 2, server := [4], reconciles := false }],
    nextId := 10, stores := [(1, { stored := [1, 2, 3, 8], holes := [(4, 7)], synced := some 3, spaceHoles := [((none, 1), [])] })],
    spaces := [(5, { tags := [1] })] }
#guard HistoryAgrees.b pinWorld
#guard HistoryAgrees.b (go pinWorld [.retag 1 8 { tags := [1] }])
#guard ((go pinWorld [.retag 1 8 { tags := [1] }]).store 1).inHoleIn (none, 1) 5
#guard ((go pinWorld [.retag 1 8 { tags := [1] }, .retag 1 8 {}]).store 1).holesIn (none, 1) ==
  ((go pinWorld [.retag 1 8 { tags := [1] }]).store 1).holesIn (none, 1)
#guard HistoryAgrees.b (go pinWorld [.retag 1 8 { tags := [1] }, .retag 1 8 {}])
#guard (pinWorld.next (.retag 1 5 {})).isNone && (pinWorld.next (.retag 2 8 { tags := [1] })).isNone

-- The clears (P3 of the C4a.2 plan). The interactive clear's store write waits for the server's deletions (the
-- `deleteHistory` law): with them every space is clear up to the top 8 and the chat anchored there, G holding.
def clearedPin : HistoryWorld := go pinWorld [.delete 1 1, .delete 1 2, .delete 1 3, .delete 1 5, .delete 1 8]
#guard (pinWorld.next (.clearedTo 1 8)).isNone
-- Not while the store holds an id above the top (8, still the server's too).
#guard ((go pinWorld [.delete 1 1, .delete 1 2, .delete 1 3, .delete 1 5]).next (.clearedTo 1 7)).isNone
#guard HistoryAgrees.b (go clearedPin [.clearedTo 1 8])
#guard ((go clearedPin [.clearedTo 1 8]).store 1).anchor == 8 &&
  ((go clearedPin [.clearedTo 1 8]).store 1).holes.all (fun h => 8 < h.1 || h.2 < h.1)
-- A claim-less clear deletes only what the server no longer has: with 5 still the server's and unstored, the chat's
-- clear holes up to the anchor and keeps it, G holding.
#guard (pinWorld.next (.clear 1 none)).isNone
#guard HistoryAgrees.b (go pinWorld [.delete 1 1, .delete 1 2, .delete 1 3, .delete 1 8, .clear 1 none])
#guard ((go pinWorld [.delete 1 1, .delete 1 2, .delete 1 3, .delete 1 8, .clear 1 none]).store 1).anchor == 3
#guard (pinWorld.next (.clear 1 (some 0))).isNone

-- A history's start (Task 6): while its law holds of the server (no server id below the start), the holes below it go,
-- G holding; with a server id below it, it is not enabled.
def startWorld : HistoryWorld :=
  { chats := [{ peer := 1, server := [4, 6], reconciles := false }], nextId := 7,
    stores := [(1, { stored := [6], holes := [(1, 5)] })] }
#guard HistoryAgrees.b startWorld
#guard HistoryAgrees.b (go startWorld [.historyStart 1 none 4])
#guard ((go startWorld [.historyStart 1 none 4]).store 1).holes == [(4, 5)]
#guard (startWorld.next (.historyStart 1 none 5)).isNone

-- A sent message taking its id in place (Task 7, P2): with nothing owed and an anchor (chat 1), or on a confirming chat
-- without one (chat 3), the server makes the id and the store holds it, nothing else written, G holding. Not while the chat
-- owes (that is `newMessage`'s R5: the copy waits), nor on a chat that does not confirm without an anchor (chat 2).
def sentWorld : HistoryWorld :=
  { chats := [{ peer := 1, server := [1, 2, 3], reconciles := false }, { peer := 2, server := [], reconciles := false },
              { peer := 3, server := [], reconciles := true }], nextId := 4,
    stores := [(1, { stored := [1, 2, 3], holes := [], synced := some 3 })] }
#guard HistoryAgrees.b sentWorld
#guard HistoryAgrees.b (go sentWorld [.sentInPlace 1])
#guard ((go sentWorld [.sentInPlace 1]).store 1).stored == [1, 2, 3, 4]
#guard ((go sentWorld [.sentInPlace 1]).store 1).holes == [] && ((go sentWorld [.sentInPlace 1]).store 1).anchor == 4
#guard (go sentWorld [.sentInPlace 1]).serverIds 1 == [1, 2, 3, 4]
#guard ((go sentWorld [.missed 1]).next (.sentInPlace 1)).isNone
#guard (sentWorld.next (.sentInPlace 2)).isNone
#guard HistoryAgrees.b (go sentWorld [.sentInPlace 3])
#guard ((go sentWorld [.sentInPlace 3]).store 3).stored == [4] && ((go sentWorld [.sentInPlace 3]).store 3).holes == [(1, topId)]

-- The fill mark counts in what a thread's fill proves (owner "Go with A", 2026-11-18; the host's
-- `testAThreadsFillMarkOverADeletedPageLeavesNoCommentUnheld`): two fills of thread 5 in flight, on a chat without an
-- anchor. The later one, answered [11, 12] and committed first, raises the mark to 12 over 10, left under the thread's
-- hole; 11 and 12 are deleted; the earlier one, answered [6, 7] while the thread proved nothing, keeps the thread's hole
-- over 10 (the mark rose above what the thread proved when it went out). A too-long answer (its top outside the thread)
-- and a comment delivered in order then leave G in the thread.
def mMark (i : Nat) : List Space := Space.main :: (if (6 ≤ i && i ≤ 19) || i == 22 then [th5] else [])
def gInB (m : Nat → List Space) (server : List Nat) (s : HStore) (sp : Space) : Bool :=
  let storedIn := s.stored.filter fun j => (m j).contains sp
  (server.filter fun i => (m i).contains sp).all fun i => s.stored.contains i || s.inHoleIn sp i || storedIn.all (· < i)
def markF2 := commitStoreIn mMark th5 true { stored := [1, 2, 3, 4, 5], holes := [(6, topId)] } [11, 12] [] [11, 12]
  (11, topId) 0
#guard markF2.markOf 5 == 12 && markF2.inHoleIn th5 10
def markF1 := commitStoreIn mMark th5 true { markF2 with stored := markF2.stored.filter fun i => i != 11 && i != 12 }
  [6, 7] [] [6, 7] (6, topId) 0
#guard markF1.inHoleIn th5 10
def markLater := (tooLongStoreAll mMark markF1 [1, 2, 3, 4, 5, 6, 7, 10, 20, 21]).deliverAll mMark [22]
#guard gInB mMark [1, 2, 3, 4, 5, 6, 7, 10, 20, 21, 22] markLater th5

/-- The agreement the safety proof carries (`HMatch`): outside a chat's holes, its unverified ids and its owed ids, an
id is stored exactly when the server has it; and every unverified id is stored. -/
def matchB (w : HistoryWorld) : Bool :=
  w.chats.all fun c =>
    let s := w.store c.peer
    let outside := fun i => !s.inHole i && !s.unverified.contains i && !s.behind.contains i
    (c.server.all fun i => !outside i || s.stored.contains i) &&
      (s.stored.all fun i => !outside i || c.server.contains i) &&
      s.unverified.all s.stored.contains

/-- `AnchorOk`'s clauses as one Boolean, for every chat: `r1` (a server id at or below the anchor is stored or under a
hole), `above` (with an anchor, a server id above it is stored or owed), `owed` (an owed server id is stored, under a
hole or above every stored id; the owed ascending, below the next id and at most `topId`), `ghosts`
(with an anchor, a stored id the server does not have is unverified or at most the anchor), `synced` (the anchor below
the next id). -/
def anchorOkB (w : HistoryWorld) : Bool :=
  w.chats.all fun c =>
    let s := w.store c.peer
    let a := s.anchor
    (c.server.all fun i => decide (a < i) || s.stored.contains i || s.inHole i) &&
      (s.synced.isNone || c.server.all fun i => decide (i ≤ a) || s.stored.contains i || s.behind.contains i) &&
      (s.behind.all fun b => !c.server.contains b || s.stored.contains b || s.inHole b || s.stored.all (· < b)) &&
      decide (s.behind.Pairwise (· < ·)) &&
      (s.behind.all fun b => decide (b < w.nextId) && decide (b ≤ topId)) &&
      (s.synced.isNone || s.stored.all fun i => c.server.contains i || s.unverified.contains i || decide (i ≤ a)) &&
      decide (a < w.nextId) &&
      -- anchorTop, aboveOwed
      (s.synced.isNone || !c.server.contains a || !s.behind.contains a || s.stored.contains a) &&
      (s.behind.all fun b => c.server.all fun i => decide (i ≤ b) || s.stored.contains i || s.behind.contains i) &&
      -- a confirming chat's stored id the server lacks waits under a hole for a fill's confirmation, and without an
      -- anchor lies below every owed id (Task 5, `ChatOk.confGhosts`)
      (!c.reconciles || s.stored.all fun i => c.server.contains i || s.inHole i) &&
      (!c.reconciles || !s.synced.isNone || s.stored.all fun i => c.server.contains i || s.behind.all (i < ·))

/-! What an open view shows (R6, Task 4): the history world with its views (`HViewWorld`), each kept, grown and held
back after every move. -/

def vgo (w : HViewWorld) : List HChoice → HViewWorld
  | [] => w
  | c :: cs => vgo ((w.next c).getD w) cs

def shownOf (w : HViewWorld) (v : Nat × Space) : List Nat := (w.shown.lookup v).getD []

-- The incident with a view open: 10, delivered in order, shows; 12, stored above 11's hole, is held back.
def incidentViewOpen := vgo { h := viewed } [.newMessage 1, .missed 1, .missed 1, .foreignWrite 1 12]
#guard shownOf incidentViewOpen (1, Space.main) == [1, 2, 3, 5, 8, 10] && incidentViewOpen.viewsOkB
-- A view opened after it shows 12: from the top down to the hole.
#guard shownOf (vgo incidentViewOpen [.viewOff 1 Space.main, .viewOn 1 Space.main]) (1, Space.main) == [12]
-- A message stored below what a view shows, beyond a hole, is held back (seed 211's shape): the view opened on 10 and
-- 11 delivered in order (R1 holes [1, 9]); another writer stores 5 under the hole, 8 missing between.
def heldBelow := vgo { h := go start [.viewOn 1 Space.main] } [.newMessage 1, .newMessage 1, .foreignWrite 1 5]
#guard shownOf heldBelow (1, Space.main) == [10, 11] && (heldBelow.h.store 1).stored.contains 5 && heldBelow.viewsOkB
-- A hole added under a view hides nothing it showed (a gap over 2...6 under the view of 1...10); a view opened after it
-- shows what lies above the hole.
def keptAcrossHole := vgo { h := viewed } [.newMessage 1, .gap 1 2 6 []]
#guard shownOf keptAcrossHole (1, Space.main) == [1, 2, 3, 5, 8, 10] && (keptAcrossHole.h.store 1).inHole 3
#guard shownOf (vgo keptAcrossHole [.viewOff 1 Space.main, .viewOn 1 Space.main]) (1, Space.main) == [8, 10]

/-- `AnchorOk`'s clauses over requests and records: what a request's store proved is below the next id, and below its
page's next; a page sent under the current gaps, or any page of a chat without an anchor, finds every server id made
after its answer stored or owed; and a page of a shape the host can justify lies in the range it justifies. -/
def recordsOkB (w : HistoryWorld) : Bool :=
  (w.sentNewest.all fun q => decide (q.2 < w.nextId)) &&
    (w.answered.all fun r => decide (r.newest < r.next)) &&
    -- after; afterNone (a chat that does not confirm: a confirming chat's page sent before a gap writes nothing)
    (w.answered.all fun r => (r.gaps != w.gaps && (!(w.store r.entry.key.peer).synced.isNone || w.reconciles r.entry.key.peer)) ||
      (w.serverIds r.entry.key.peer).all fun i =>
        decide (i < r.next) || (w.store r.entry.key.peer).stored.contains i || (w.store r.entry.key.peer).behind.contains i) &&
    (w.answered.all fun r => !safeShape r.entry || r.b != bounds r.entry.direction r.entry.count ||
      r.ids.all (inRange r.justified))

/-- What Task 3's safety proof carries in every space but the main history (`SpacesOk`, `Proofs/History/Spaces.lean`):
P (a server id of the space that is not stored and under no hole of the space is above what the space proves,
`provenIn`: its newest stored id, the anchor and a thread's fill mark), every fill mark 0, stored or not the server's
(`MarkOk`), and a confirming chat without an anchor holding every unstored server id of a space under a hole of it
(`ConfOk`); every mark below the next id (`AnchorOk.marks`). G per space follows from P. -/
def spaceOkB (w : HistoryWorld) : Bool :=
  w.chats.all fun c =>
    let s := w.store c.peer
    (s.marks.all fun e => decide (e.2 < w.nextId)) &&
      (s.marks.all fun e => s.markOf e.1 == 0 || s.stored.contains (s.markOf e.1) || !c.server.contains (s.markOf e.1)) &&
      w.knownSpaces.all fun sp => sp == Space.main ||
        (w.serverIn c.peer sp).all fun i =>
          (s.stored.contains i || s.inHoleIn sp i || decide (s.provenIn w.spacesOf sp < i)) &&
            (!c.reconciles || !s.synced.isNone || s.stored.contains i || s.inHoleIn sp i || s.behind.contains i)

-- P in a thread: chat 1 storing thread 9's 5 with no hole in the thread hides its 3, which a hole over it keeps.
def threadStored (holes : List (Nat × Nat)) : HistoryWorld :=
  newThreadWorld.setStore 1 { (newThreadWorld.store 1) with stored := [5], spaceHoles := [((some 9, 0), holes)] }
#guard spaceOkB newThreadWorld && !spaceOkB (threadStored []) && spaceOkB (threadStored [(1, 4)])

/-- What `session` checks after every step: G, the proof's agreement, `AnchorOk` and the per-space facts. -/
def stepOk (w : HistoryWorld) : Bool := HistoryAgrees.b w && matchB w && anchorOkB w && recordsOkB w && spaceOkB w

#guard stepOk owedPassedByTopFill && stepOk (go owedPassedByTopFill [.newMessage 1, .missed 1, .foreignWrite 1 15])

/-! The liveness measure (`mu`, `Proofs/History/Liveness.lean`), compared lexicographically: the requests and page
records sent before a gap since; the chats that owe ids; the server's ids no store holds; how far the viewed chats'
anchors are below the next id, once per view; the ids the viewed spaces hold under holes. No quiescent step raises it:
only a stale commit stores an id a gap dropped (and it uses up its record), only the channel's difference delivering
what a chat owes adds R1's hole below its batch (and it leaves the chat owing nothing), a fill's holes below its page and
in its ids' other spaces and a revalidation's R2 hole come only with a server id stored above them, a fill to the top's
copy of the main holes into every space only with the chat's anchor raised, and a commit's deletions take only ids the server
has not. A fill commit lowers it when it lands on a viewed space's hole and its space proves what it proved when the fill
went out (I-2 keeps nothing then), as the next fill of a settled space's hole does; another can lower nothing (its hole
closed by another write meanwhile, or kept by I-2 below a newer id). -/

/-- How many ids lie under some hole of `holes` (the proof's `holeCount`, from the ranges' union). -/
def coveredB (holes : List (Nat × Nat)) : Nat :=
  let sorted := (holes.filter fun h => h.1 ≤ h.2).mergeSort fun a b => a.1 ≤ b.1
  let r := sorted.foldl (fun (acc : Nat × Option (Nat × Nat)) h =>
    match acc.2 with
    | none => (acc.1, some h)
    | some (lo, hi) => if h.1 ≤ hi + 1 then (acc.1, some (lo, max hi h.2)) else (acc.1 + (hi + 1 - lo), some h))
    (0, none)
  r.1 + match r.2 with | some (lo, hi) => hi + 1 - lo | none => 0

#guard coveredB [(3, 5), (1, 2), (4, 9), (12, 12)] == 10 && coveredB [] == 0 && coveredB [(2, 4), (2, 4)] == 3

def liveMeasure (w : HistoryWorld) : Nat × Nat × Nat × Nat × Nat :=
  ((w.requests.filter fun q => q.2.2.2 != w.gaps).length + (w.answered.filter fun r => r.gaps != w.gaps).length,
   (w.chats.filter fun c => !(w.store c.peer).behind.isEmpty).length,
   (w.chats.map fun c => (c.server.filter fun i => !(w.store c.peer).stored.contains i).length).sum,
   (w.viewing.map fun v => w.nextId - (w.store v.1).anchor).sum,
   (w.viewing.map fun v => coveredB ((w.store v.1).holesIn v.2)).sum)

def measureLt (a b : Nat × Nat × Nat × Nat × Nat) : Bool :=
  a.1 < b.1 || (a.1 == b.1 && (a.2.1 < b.2.1 || (a.2.1 == b.2.1 && (a.2.2.1 < b.2.2.1 ||
    (a.2.2.1 == b.2.2.1 && (a.2.2.2.1 < b.2.2.2.1 || (a.2.2.2.1 == b.2.2.2.1 && a.2.2.2.2 < b.2.2.2.2)))))))

/-- Whether `c` is a fill commit that must lower the measure: applied, not a revalidation's, on a viewed space that
proves what it proved when the fill went out, its closed range meeting a hole of the space. -/
def progressCommitAt (w : HistoryWorld) (c : HChoice) : Bool :=
  match c with
  | .perform i =>
    match w.effects[i]? with
    | some (.commit _ plan) =>
      match plan.content.bind w.record? with
      | some r =>
        let s := w.store r.entry.key.peer
        let sp := r.entry.sp
        w.viewing.contains (r.entry.key.peer, sp) && !r.entry.shape.validates && r.newest == s.provenIn w.spacesOf sp &&
          (s.holesIn sp).any (fun h => h.1 ≤ plan.closed.2 && plan.closed.1 ≤ h.2 && h.1 ≤ h.2) &&
          (if r.gaps != w.gaps then w.staleCloseOk r plan.closed else w.closeOk r plan.closed)
      | none => false
    | _ => false
  | _ => false

/-- Whether the step `c` takes `w` to `w'` within the measure: a quiescent step does not raise it, and a progress commit
lowers it. -/
def measuredStep (w w' : HistoryWorld) (c : HChoice) : Bool :=
  let m := liveMeasure w
  let m' := liveMeasure w'
  !c.quiescent || (if progressCommitAt w c then measureLt m' m else m' == m || measureLt m' m)

/-- `quiesce`, checking every step's measure. -/
def quiesceChecked : Nat → HistoryWorld → Bool × HistoryWorld
  | 0, w => (true, w)
  | n + 1, w =>
    match quiescentChoice? w with
    | some c =>
      let w' := (w.next c).getD w
      if measuredStep w w' c then quiesceChecked n w' else (false, w')
    | none => (true, w)

#guard (quiesceChecked 600 { keptBelow with viewing := [(1, Space.main)] }).1

/-- The session's spaces (Task 3): two threads and two tags, by the id's residues, most ids in a thread and a tag. -/
def sessionSpaces : List (Nat × MsgSpaces) :=
  (List.range 90).filterMap fun i =>
    let ms : MsgSpaces := { thread := if i % 2 == 0 then some 5 else if i % 3 == 0 then some 7 else none,
                            tags := (if i % 2 == 1 then [1] else []) ++ (if i % 3 == 0 then [2] else []) }
    if ms == ({} : MsgSpaces) then none else some (i, ms)

/-- The spaces a session views and links. -/
def sessionViews : List Space := [Space.main, (none, 1), (none, 2), (some 5, 0), (some 7, 0)]

/-- One random step's move: the kill and the launch, a drain (the host settles what it can: quiescent moves only, so
filled chats meet the other moves), or a choice; `sp` a space of the session's. -/
def randomChoice (w : HistoryWorld) (kind n peer lo : Nat) (sp : Space) : Option HChoice :=
  match kind with
  -- A push of one message, or of two or four as one batch.
  | 2 => some (if n % 2 == 0 then .newMessage peer else .newMessages peer n)
  | 3 => some (.delete peer ((w.serverIds peer).getD n 0))
  | 4 => some (.gap peer lo (lo + n + 1) ((w.serverIds peer).filter fun i => lo ≤ i && i ≤ lo + n + 1 && i % 2 == 0))
  -- A view opened or closed; one draw in four a read of a thread's tag space instead, which seeds it (lazy seeding).
  | 5 => if n == 3 then some (.seed peer (some (if lo % 2 == 0 then 5 else 7), if lo % 3 == 0 then 2 else 1))
    else some (if w.viewing.contains (peer, sp) then .viewOff peer sp else .viewOn peer sp)
  | 6 => some (.answer n)
  | 7 => some (.fail n)
  | 8 => some (.confirmAnswer n)
  | 9 => some (.confirmFail n)
  | 10 | 11 => some (.perform n)
  | 12 | 13 => some (.deliver n)
  | 14 => some (.fire n)
  | 15 => some (.want peer sp)
  -- A gap at the chat's newest ids, where pages are in flight: it drops the newest.
  | 16 => (w.serverIds peer).getLast?.map fun top => .gap peer (top - min top n) top [top]
  | 17 => some .unwant
  | 18 => some (.validate peer sp)
  | 19 => some .unvalidate
  | 20 => some (.missed peer)
  | 21 => some (.foreignWrite peer ((w.serverIds peer).getD ((w.serverIds peer).length - 1 - n) 0))
  -- A page of the difference: the lowest one to three owed ids, one batch.
  | 22 => some (.deliverOwed peer (n % 3))
  -- A link (a comment link, the thread opener) around one of the space's ids, and its want withdrawn.
  | 24 => some (.link peer sp ((w.serverIn peer sp).getD ((w.serverIn peer sp).length - 1 - n) 0))
  | 25 => some .unlink
  | 29 => some (.dialogTop peer (n % 2 == 0))
  -- The account reset. On confirming chat 2: its own write (`tooLong`), or with an answer older than the store, its top
  -- one of the newest server ids (applies only where every server id above it is stored or owed) or none. On channel 1:
  -- the channel's too-long answer, or each way the reset meets the channel, its top one of the newest server ids
  -- (applies only where the way's condition holds).
  | 26 => if n == 3 then
        if lo % 2 == 0 then
          some (.resetPast peer ((w.serverIds peer).getD ((w.serverIds peer).length - 1 - (lo / 2) % 3) 0))
        else some (.resetPastNoTop peer)
      else if n == 0 then
        let top := (w.serverIds peer).getD
          ((w.serverIds peer).length - 1 - ((sessionViews.findIdx? (· == sp)).getD 0) % 3) 0
        -- With every server id owed (`dropAnchor`'s condition), half the draws take that way.
        if lo % 2 == 0 && (w.serverIds peer).all (w.store peer).behind.contains then some (.channelReset peer .dropAnchor)
        else some (.channelReset peer (match lo % 6 with
          | 0 => .unlisted | 1 => .past top | 2 => .atAnswer top | 3 => .ahead top | 4 => .fresh top | _ => .dropAnchor))
      else some (.tooLong peer ((w.serverIds peer).filter fun i => i % 3 == n))
  | _ => some (.tooLong peer ((w.serverIds peer).filter fun i => i % 3 == n))

/-- The machine's quiescent steps but the channel's difference and the withdrawals (`deliverOwed`, `unlink`,
`unwant`): the fills run while the chat still owes ids. -/
def quiescentNoOwed? (w : HistoryWorld) : Option HChoice :=
  let candidates := w.viewing.map (fun v => HChoice.want v.1 v.2) ++ (List.range w.inbox.length).map .deliver ++
    (List.range w.effects.length).map .perform ++ (List.range w.requests.length).map .answer ++
    (List.range w.confirms.length).map .confirmAnswer ++ (List.range w.timers.length).map .fire
  candidates.find? fun c => (w.next c).isSome

/-- The view world's steps over `cs`, the enabled ones taken, every open view's G after each. -/
def vgoChecked : List HChoice → HViewWorld → Bool × HViewWorld
  | [], w => (true, w)
  | c :: cs, w =>
    match w.next c with
    | some w' => if w'.viewsOkB then vgoChecked cs w' else (false, w')
    | none => vgoChecked cs w

/-- `quiesceChecked` on the view world: every step's measure and every open view's G. -/
def vquiesceChecked : Nat → HViewWorld → Bool × HViewWorld
  | 0, w => (true, w)
  | n + 1, w =>
    match quiescentChoice? w.h with
    | some c =>
      let w' := (w.next c).getD w
      if measuredStep w.h w'.h c && w'.viewsOkB then vquiesceChecked n w' else (false, w')
    | none => (true, w)

/-- `quiescentNoOwed?` for up to `n` steps on the view world, checking every step's measure and every open view's G. -/
def drainNoOwed : Nat → HViewWorld → Bool × HViewWorld
  | 0, w => (true, w)
  | n + 1, w =>
    match quiescentNoOwed? w.h with
    | some c =>
      let w' := (w.next c).getD w
      if measuredStep w.h w'.h c && w'.viewsOkB then drainNoOwed n w' else (false, w')
    | none => (true, w)

/-- One random step of the view world, and whether it kept the liveness measure (every quiescent step it takes) and
every open view's G (after every step it takes). -/
def randomStep (w : HViewWorld) (r : Rng) : HViewWorld × Rng × Bool :=
  let kind := r.below 30
  let pick := kind.rng.below 4
  let n := pick.value
  let peer := n % 2 + 1
  let span := pick.rng.below 9
  let lo := span.value + 1
  let space := span.rng.below 5
  let sp := sessionViews.getD space.value Space.main
  match kind.value with
  | 0 => ({ w with h := w.h.killed }, space.rng, true)
  | 1 => (if w.h.core.isNone then { w with h := w.h.launched } else w, space.rng, true)
  | 23 => let (ok, w') := vquiesceChecked 40 w; (w', space.rng, ok)
  -- A burst (Task 3): the channel misses `n + 2` messages, then another writer stores the newest of them, above the
  -- others in whatever spaces they share (every id but a few lies in a thread and a tag).
  | 27 =>
    let (ok, w') :=
      vgoChecked ((List.replicate (n + 2) (HChoice.missed peer)) ++ [.foreignWrite peer (w.h.nextId + n + 1)]) w
    (w', space.rng, ok)
  -- A link burst (Task 3): the channel misses `n + 3` messages, a link opens around the newest of the space's, and the
  -- machine fills before the channel's difference comes (its page lands above owed ids; a main page may reach the top).
  | 28 =>
    let (ok1, w1) := vgoChecked (List.replicate (n + 3) (HChoice.missed peer)) w
    match (w1.h.serverIn peer sp).getLast? with
    | some top =>
      let (ok2, w2) := vgoChecked [.link peer sp top] w1
      let (ok3, w') := drainNoOwed 40 w2
      (w', space.rng, ok1 && ok2 && ok3)
    | none => (w1, space.rng, ok1)
  | k =>
    match (randomChoice w.h k n peer lo sp).bind fun c => (w.next c).map (c, ·) with
    | some (c, w') => (w', space.rng, measuredStep w.h w'.h c && w'.viewsOkB)
    | none => (w, space.rng, true)

/-- `steps` random steps over the session's spaces on the view world, G per space, the proof's agreement and
`AnchorOk` after each, every open view's G after every step, and the liveness measure over every quiescent step; then the
core launched, every chat's every space viewed, and quiescence, which keeps the measure and must leave no hole in a
viewed space and no stored id unverified (revalidation settles). -/
def sessionFrom (w0 : HistoryWorld) (seed steps : Nat) (viewAll : Bool) : Bool :=
  let rec loop : Nat → HViewWorld → Rng → Bool × HViewWorld
    | 0, w, _ => (stepOk w.h && w.viewsOkB, w)
    | n + 1, w, r =>
      if stepOk w.h && w.viewsOkB then
        let (w', r', measured) := randomStep w r
        if measured then loop n w' r' else (false, w')
      else (false, w)
  let views := [1, 2].flatMap fun p => sessionViews.map fun sp => (p, sp)
  let (ok, w) := loop steps { h := { w0 with viewing := if viewAll then views else [] } } { state := seed.toUInt64 }
  let w := if w.h.core.isNone then { w with h := w.h.launched } else w
  let (measured, ended) := vquiesceChecked 4000 { w with h := { w.h with viewing := views } }
  ok && measured && HistoryAgrees.b ended.h && HistorySynced.b ended.h &&
    [1, 2].all fun p => (ended.h.store p).toValidate.isEmpty

def session (seed steps : Nat) (viewAll : Bool) : Bool := sessionFrom { start with spaces := sessionSpaces } seed steps viewAll

/-- Both chats filled in every session space, views closed: a confirming chat filled with no anchor (Task 5). -/
def filledStart : HistoryWorld :=
  let views := [1, 2].flatMap fun p => sessionViews.map fun sp => (p, sp)
  { quiesce 2000 { start with spaces := sessionSpaces, viewing := views } with viewing := [] }

#guard (filledStart.store 2).synced.isNone && !(filledStart.store 2).stored.isEmpty

-- The seeds per guard were cut to about a third in phase C4a (thirteen tags and each thread's tag spaces made each step
-- about three times as dear; the history theorems carry the guarantee, these runs check the model's sanity).
#guard (List.range 60).all fun seed => session (seed + 1) 60 false
-- Every space viewed from the start: the drains fill threads and tags, which the other moves then write over.
#guard (List.range 30).all fun seed => session (seed + 1) 80 true
-- From filled chats without an anchor: a confirming chat's gaps, owed ids, dialog tops and resets over stored messages.
#guard (List.range 30).all fun seed => sessionFrom filledStart (seed + 1) 60 false

/-- A channel the server made nothing in before the session (Task 2): what it makes while behind is owed, so its account
reset with no top (`dropAnchor`, every server id owed) applies until the channel's difference delivers it. -/
def emptyChannelStart : HistoryWorld :=
  { ({ chats := [{ peer := 1, server := [], reconciles := false }, { peer := 2, server := [2, 4, 6], reconciles := true }],
       nextId := 10, stores := [] } : HistoryWorld).launched with spaces := sessionSpaces }

#guard (List.range 60).all fun seed => sessionFrom emptyChannelStart (seed + 1) 60 false

end Model.Tests.HistoryWorldTests

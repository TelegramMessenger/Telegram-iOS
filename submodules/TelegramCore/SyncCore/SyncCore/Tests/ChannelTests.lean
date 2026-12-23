import SyncCore.Sync

/-! `SyncCore.Channels.State.step` against the map's "Channels" rows (`ChannelSyncCharacterizationTests`, named where a
case follows one) and the M3 plan's rulings (decision 3). Content is `Nat`: pushes' sources are 60, answers' content
from 90. A failing `#guard` fails the build of `SyncCoreLeanTests`. -/

open SyncCore SyncCore.Channels

namespace SyncCore.Tests.ChannelTests

def ch : ChannelId := ⟨300⟩
def other : ChannelId := ⟨301⟩
def st (pts : Nat) : ChannelState := { pts, invalidated := none }
def t (n : Nat) : Token := ⟨n⟩
def u (e : Nat) : UpdateRecord Nat := { span := some ⟨e, 1⟩, kind := .other, content := e }
def fresh : State Nat := initial {}
def feed (s : State Nat) (inputs : List (Input Nat)) : Stepped Nat :=
  inputs.foldl (fun acc i => acc.andThen (·.step i)) (Stepped.none s)
def push (stored : Option ChannelState) (records : Array (UpdateRecord Nat)) (reachable := true) (id := ch) : Input Nat :=
  .pushed (.updates id stored reachable records) 60
def plan (origin : PlanOrigin) (guard : Option ChannelState) (sources : Array Nat) (updates : Array (UpdateRecord Nat))
    (state : ChannelState) (id := ch) (hole : Option (Option Nat) := none) : WritePlan Nat :=
  { origin, channel := id, guard, sources, messages := #[], updates, hole, state }
def poll (pts : Nat) (id := ch) : Request := .difference id pts 100

-- testInOrderChannelPushIsStored: the next span commits with no request, guarded by the channel's state.
def inOrder := fresh.step (push (some (st 50)) #[u 51])
#guard inOrder.effects == #[.commit (t 0) (plan .push (some (st 50)) #[60] #[u 51] (st 51))]
def inOrderDone := inOrder.state.step (.committed (t 0) .applied)
#guard inOrderDone.effects == #[]
#guard (inOrderDone.state.get ch).stored == some (st 51)

-- An applied span is skipped.
#guard (fresh.step (push (some (st 50)) #[u 50])).effects == #[]

-- testChannelPtsGapPollsChannelDifference: a gap polls; the poll reads the stored state first and asks from it, and
-- the answer commits guarded by what was read.
def gap := fresh.step (push (some (st 50)) #[u 52])
#guard gap.effects == #[.readState (t 0) ch]
def gapRead := gap.state.step (.stateRead (t 0) (some (st 50)))
#guard gapRead.effects == #[.send (t 1) (poll 50)]
def gapAnswered := gapRead.state.step (.answered (t 1) (poll 50) (.difference 52 true none #[] #[] 90))
#guard gapAnswered.effects == #[.commit (t 2) (plan .difference (some (st 50)) #[90] #[] (st 52))]
#guard (gapAnswered.state.step (.committed (t 2) .applied)).effects == #[]
-- What the store holds wins over what the core last knew (another writer moved it).
#guard (gap.state.step (.stateRead (t 0) (some (st 48)))).effects == #[.send (t 1) (poll 48)]

-- The applying prefix commits, then the gap after it polls from the pts it reached.
def prefixed := fresh.step (push (some (st 50)) #[u 53, u 51])
#guard prefixed.effects == #[.commit (t 0) (plan .push (some (st 50)) #[60] #[u 51] (st 51))]
#guard (feed prefixed.state [.committed (t 0) .applied, .stateRead (t 1) (some (st 51))]).effects ==
  #[.readState (t 1) ch, .send (t 2) (poll 51)]

-- testChannelGapForAChannelWithoutAccessHashAppliesTheBatchWithoutARequest: the prefix commits, nothing is asked.
#guard (fresh.step (push (some (st 50)) #[u 52] (reachable := false))).effects == #[]
def unreachable := fresh.step (push (some (st 50)) #[u 51, u 53] (reachable := false))
#guard unreachable.effects == #[.commit (t 0) (plan .push (some (st 50)) #[60] #[u 51] (st 51))]
#guard (unreachable.state.step (.committed (t 0) .applied)).effects == #[]

-- testUpdateForChannelWithoutStatePollsChannelDifference (and the deletion's): no state polls from pts 1; the pushed
-- update is not applied, the poll brings it.
#guard (feed fresh [push none #[u 51], .stateRead (t 0) none]).effects == #[.readState (t 0) ch, .send (t 1) (poll 1)]

-- `updateChannelTooLong` polls unless the stored state is already past it.
def tooLongPush (stored : Option ChannelState) (pts : Option Nat) : Input Nat := .pushed (.tooLong ch stored true pts) 60
#guard (fresh.step (tooLongPush (some (st 50)) (some 50))).effects == #[]
#guard (fresh.step (tooLongPush (some (st 50)) (some 60))).effects == #[.readState (t 0) ch]
#guard (fresh.step (tooLongPush (some (st 50)) none)).effects == #[.readState (t 0) ch]

-- testUpdateForChannelWithoutStateInDifferenceResetsChannel: a difference's channels reset (`getPeerDialogs`) from
-- the state read; the dialog's pts commits guarded by it, `invalidatedPts` at it, with the hole below the dialog's
-- top; the account's context settles when the reset commits.
def withHole : ChannelState := { pts := 40, invalidated := some 35 }
def resetting := fresh.step (.resetAsked [ch] true)
#guard resetting.effects == #[.readState (t 0) ch]
def resetRead := resetting.state.step (.stateRead (t 0) (some withHole))
#guard resetRead.effects == #[.send (t 1) (.dialog ch)]
def resetAnswered := resetRead.state.step (.answered (t 1) (.dialog ch) (.dialog (some 70) none #[] 91))
#guard resetAnswered.effects ==
  #[.commit (t 2) (plan .reset (some withHole) #[91] #[] { pts := 70, invalidated := some 70 } (hole := some none))]
def resetDone := resetAnswered.state.step (.committed (t 2) .applied)
#guard resetDone.effects == #[.resetsSettled]
#guard resetDone.state.accountAsked == []

-- A difference that named no channel settles at once; with two, only when both have committed.
#guard (fresh.step (.resetAsked [] true)).effects == #[.resetsSettled]
def two := fresh.step (.resetAsked [ch, other] true)
#guard two.effects == #[.readState (t 0) ch, .readState (t 1) other]
def twoHalf := feed two.state [.stateRead (t 0) none, .answered (t 2) (.dialog ch) (.dialog (some 70) none #[] 91), .committed (t 3) .applied]
#guard twoHalf.effects == #[.send (t 2) (.dialog ch), .commit (t 3) (plan .reset none #[91] #[] { pts := 70, invalidated := some 70 } (hole := some none))]
#guard (feed twoHalf.state [.stateRead (t 1) none, .answered (t 4) (.dialog other) (.dialog (some 80) none #[] 92), .committed (t 5) .applied]).effects ==
  #[.send (t 4) (.dialog other), .commit (t 5) (plan .reset none #[92] #[] { pts := 80, invalidated := some 80 } (id := other) (hole := some none)), .resetsSettled]
-- Resets owed from an earlier launch (`invalidatedChannels`) run without a context: nothing settles.
#guard (feed fresh [.resetAsked [ch] false, .stateRead (t 0) none, .answered (t 1) (.dialog ch) (.dialog (some 70) none #[] 91),
    .committed (t 2) .applied]).effects ==
  #[.readState (t 0) ch, .send (t 1) (.dialog ch), .commit (t 2) (plan .reset none #[91] #[] { pts := 70, invalidated := some 70 } (hole := some none))]

-- Ruling: a failed reset is retried with the backoff and never settles until it commits.
def resetFailed := resetRead.state.step (.answered (t 1) (.dialog ch) (.failed .transient))
#guard resetFailed.effects == #[.startTimer (t 2) 200]
#guard (resetFailed.state.step (.timerFired (t 2))).effects == #[.send (t 3) (.dialog ch)]
-- A rejected reset asks again, from what the store holds.
#guard (resetAnswered.state.step (.committed (t 2) (.rejected (some (st 45))))).effects == #[.readState (t 3) ch]

-- `channelDifferenceTooLong`: the dialog's pts, `invalidatedPts` at it (invariant 29), the hole below its top.
#guard (gapRead.state.step (.answered (t 1) (poll 50) (.tooLong (some 80) (some 12) none #[] 93))).effects ==
  #[.commit (t 2) (plan .tooLong (some (st 50)) #[93] #[] { pts := 80, invalidated := some 80 } (hole := some (some 12)))]
-- Ruling C8: without a dialog pts it retries instead of asserting.
def tooLongNone := gapRead.state.step (.answered (t 1) (poll 50) (.tooLong none none none #[] 93))
#guard tooLongNone.effects == #[.startTimer (t 2) 200]
#guard (tooLongNone.state.step (.timerFired (t 2))).effects == #[.send (t 3) (poll 50)]

-- Ruling C4: a partial difference that moved the pts is continued from where it ended.
def partialDiff := gapRead.state.step (.answered (t 1) (poll 50) (.difference 60 false none #[] #[] 90))
#guard partialDiff.effects == #[.commit (t 2) (plan .difference (some (st 50)) #[90] #[] (st 60))]
#guard (feed partialDiff.state [.committed (t 2) .applied, .stateRead (t 3) (some (st 60))]).effects ==
  #[.readState (t 3) ch, .send (t 4) (poll 60)]
-- An answer at the sent pts, or below it, writes nothing (a difference never moves a channel back).
#guard (gapRead.state.step (.answered (t 1) (poll 50) (.difference 50 true none #[] #[] 90))).effects == #[]
#guard (gapRead.state.step (.answered (t 1) (poll 50) (.difference 45 true none #[] #[] 90))).effects == #[]

-- Ruling: a failure retries with getDifference's curve (`retryDelay`), and keeps doing so.
def failedOnce := gapRead.state.step (.answered (t 1) (poll 50) (.failed .transient))
#guard failedOnce.effects == #[.startTimer (t 2) 200]
def failedTwice := feed failedOnce.state [.timerFired (t 2), .answered (t 3) (poll 50) (.failed (.floodWait 3))]
#guard failedTwice.effects == #[.send (t 3) (poll 50), .startTimer (t 4) 400]
#guard retryDelay 40 == 5000
-- …and holds neither the account nor another channel: the other channel's push commits at once.
#guard (failedOnce.state.step (push (some (st 10)) #[u 11] (id := other))).effects ==
  #[.commit (t 3) (plan .push (some (st 10)) #[60] #[u 11] (st 11) (id := other))]

-- Ruling (exclusion, spec 7): CHANNEL_PRIVATE excludes the channel: no resets, wanted polls or view polls until it is
-- sighted (`sighted`, a pushed update, an opened chat).
def privateAnswer := gapRead.state.step (.answered (t 1) (poll 50) .unavailable)
#guard privateAnswer.effects == #[]
#guard (privateAnswer.state.get ch).excluded
-- A pushed update is a sighting: the channel is included again and polls (here past its gap).
#guard (privateAnswer.state.step (push (some (st 50)) #[u 52])).effects == #[.readState (t 2) ch]
-- A sighting polls at once (what happened while excluded is behind the stored state); a gap meanwhile waits for it.
#guard (feed privateAnswer.state [.sighted ch, push (some (st 50)) #[u 52]]).effects == #[.readState (t 2) ch]
#guard (privateAnswer.state.step (.sighted ch)).effects == #[.readState (t 2) ch]
-- An excluded channel the account's context waits for settles it.
#guard (resetRead.state.step (.answered (t 1) (.dialog ch) .unavailable)).effects == #[.resetsSettled]
-- A dialog answer with no dialog for the channel excludes it too (ruling C9).
#guard (resetRead.state.step (.answered (t 1) (.dialog ch) (.dialog none none #[] 91))).effects == #[.resetsSettled]
-- A reset asked for an excluded channel is not waited for.
#guard (privateAnswer.state.step (.resetAsked [ch] true)).effects == #[.resetsSettled]

-- testViewPollStoresFetchedReplyTarget's loop (`AccountViewTracker.polledChannel`): a watch polls after 1 s, then
-- every `timeout ?? 30` s; an unwatch stops it, and its pending timer is ignored.
def watchedS := (fresh.set ch { stored := some (st 50) }).step (.watched ch)
#guard watchedS.effects == #[.startTimer (t 0) 1000]
def viewPoll := feed watchedS.state [.timerFired (t 0), .stateRead (t 1) (some (st 50))]
#guard viewPoll.effects == #[.readState (t 1) ch, .send (t 2) (poll 50)]
#guard (viewPoll.state.step (.answered (t 2) (poll 50) (.difference 50 true (some 10) #[] #[] 90))).effects == #[.startTimer (t 3) 10000]
def viewCommitted := feed viewPoll.state [.answered (t 2) (poll 50) (.difference 51 true none #[] #[] 90), .committed (t 3) .applied]
#guard viewCommitted.effects == #[.commit (t 3) (plan .difference (some (st 50)) #[90] #[] (st 51)), .startTimer (t 4) 30000]
def unwatchedS := watchedS.state.step (.unwatched ch)
#guard (unwatchedS.state.step (.timerFired (t 0))).effects == #[]
-- An opened chat polls once, and is a sighting.
#guard ((fresh.set ch { stored := some (st 50) }).step (.opened ch)).effects == #[.readState (t 0) ch]
#guard (privateAnswer.state.step (.opened ch)).effects == #[.readState (t 2) ch]
-- A second view adds no timer.
#guard (watchedS.state.step (.watched ch)).effects == #[]
-- M3's follow-up 1: a view's poll is retried while a view watches; once the last view went away, its failure is not
-- retried and a pending retry sends nothing. A wanted poll is retried with no view (`failedOnce`).
#guard (viewPoll.state.step (.answered (t 2) (poll 50) (.failed .transient))).effects == #[.startTimer (t 3) 200]
def viewGone := feed viewPoll.state [.unwatched ch, .answered (t 2) (poll 50) (.failed .transient)]
#guard viewGone.effects == #[]
#guard (viewGone.state.get ch).idle
def viewRetrying := feed viewPoll.state [.answered (t 2) (poll 50) (.failed .transient), .unwatched ch, .timerFired (t 3)]
#guard viewRetrying.effects == #[.startTimer (t 3) 200]
#guard (viewRetrying.state.get ch).idle
-- A chat opened while a view's poll runs keeps its want: the dropped view poll's end starts the wanted one.
def openedToo := feed viewPoll.state [.opened ch, .unwatched ch, .answered (t 2) (poll 50) (.failed .transient)]
#guard openedToo.effects == #[.readState (t 3) ch]

-- Pushes that arrive while the channel is busy are held, then sequenced against the state its commit wrote.
def heldPush := feed gapRead.state [push (some (st 50)) #[u 53], .answered (t 1) (poll 50) (.difference 52 true none #[] #[] 90)]
#guard heldPush.effects == #[.commit (t 2) (plan .difference (some (st 50)) #[90] #[] (st 52))]
#guard (heldPush.state.step (.committed (t 2) .applied)).effects ==
  #[.commit (t 3) (plan .push (some (st 52)) #[60] #[u 53] (st 53))]

-- Ruling (C1 gone): a rejected write polls again, from what the store holds then.
#guard (feed gapAnswered.state [.committed (t 2) (.rejected (some (st 55))), .stateRead (t 3) (some (st 55))]).effects ==
  #[.readState (t 3) ch, .send (t 4) (poll 55)]

-- Decision 4: another writer moved the channel; the core takes the store's state and polls, now or after what runs.
-- An unchanged state asks nothing.
#guard ((fresh.set ch { stored := some (st 50) }).step (.storeChanged ch (some (st 40)))).effects == #[.readState (t 0) ch]
#guard ((fresh.set ch { stored := some (st 50) }).step (.storeChanged ch (some (st 50)))).effects == #[]
def movedWhileBusy := gapRead.state.step (.storeChanged ch (some (st 45)))
#guard movedWhileBusy.effects == #[]
#guard (movedWhileBusy.state.step (.answered (t 1) (poll 50) (.difference 50 true none #[] #[] 90))).effects == #[.readState (t 2) ch]

-- A token the channel does not wait for changes nothing; nor does an answer to a request it does not run.
#guard (gapRead.state.step (.answered (t 1) (poll 49) (.difference 52 true none #[] #[] 90))).state == gapRead.state
#guard (gapRead.state.step (.answered (t 7) (poll 50) (.difference 52 true none #[] #[] 90))).state == gapRead.state
#guard (gapRead.state.step (.committed (t 1) .applied)).state == gapRead.state
#guard (gap.state.step (.stateRead (t 5) none)).state == gap.state

-- The notification extension has no views.
#guard ((initial { kind := .notificationExtension } : State Nat).step (.watched ch)).effects == #[]

-- The composite routes by domain and tags the effects.
#guard ((Sync.initial {} {} : Sync.State Nat).step (.channels (push (some (st 50)) #[u 52]))).effects ==
  #[.channels (.readState (t 0) ch)]
#guard ((Sync.initial {} {} : Sync.State Nat).step (.account .launched)).effects == #[.account (.readPollInputs (t 0))]

end SyncCore.Tests.ChannelTests

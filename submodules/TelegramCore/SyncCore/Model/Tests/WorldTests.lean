import Model.Run

/-! The world: translation, runs to quiescence, a kill between a commit and its result, a message created and
deleted across slices, and seeded random runs that check `agreesB` after every step. A failing `#guard` fails the build
of `ModelLeanTests`. -/

open SyncCore SyncCore.Account Model

namespace Model.Tests.WorldTests

/-- Applies the choices in order, skipping any that is not enabled. -/
def go (w : World) : List Choice → World
  | [] => w
  | c :: cs => go ((w.next c).getD w) cs

/-- The requests sent while quiescing (in order), and whether message `id` was ever stored on the way. -/
structure Trace where
  world : World
  sent : List Request
  stored : Bool

def trace (id : Nat) : Nat → World → Trace → Trace
  | 0, _, acc => acc
  | n + 1, w, acc =>
    match w.quiescentChoice? with
    | none => { acc with world := w }
    | some c =>
      let sent := match c, w.effects with
        | .perform i, effects => match effects[i]? with
          | some (.send _ request) => acc.sent ++ [request]
          | _ => acc.sent
        | _, _ => acc.sent
      let next := (w.next c).getD w
      trace id n next { world := next, sent, stored := acc.stored || (next.store.message id).isSome }

def ptsOf : Request → Option Nat
  | .getDifference s _ => some s.pts
  | .firstPage .. => none

def w0 : World := World.initial Shape.oneChat 1000 Limits.standard {}

-- translation
#guard (Peer.user 201).toPeerId == .user ⟨201⟩ && (Peer.chat 801).toPeerId == .chat ⟨801⟩ &&
  (Peer.channel 301).toPeerId == .channel ⟨301⟩ && Peer.selfUser.toPeerId == .user ⟨1000⟩
def oneMessage : Server := ((Server.make Shape.oneChat 1000).receive (.user 201) none).1
#guard (oneMessage.record 1).isSome &&
  ((oneMessage.accountMessage? 1).map fun m => StoredMessage.ofRecord m.wire.record) == oneMessage.record 1

-- launchThenQuiesceSyncs
def threeDropped : World :=
  go w0 [.mutate (.receive (.user 201) none), .mutate (.receive (.user 201) none), .mutate (.receive (.user 201) none),
    .dropPush 0, .dropPush 0, .dropPush 0]
#guard threeDropped.server.pts == 4 && threeDropped.pushes.isEmpty && threeDropped.owedResets == 3
def quiesced := threeDropped.quiesce (2 * threeDropped.bound + 1)
#guard quiesced.world.syncedB && quiesced.world.terminalB && quiesced.steps ≤ threeDropped.bound

-- killAfterCommitRelaunchesFromStore
def idle : World := (w0.quiesce w0.bound).world
def committedThenKilled : World :=
  go idle [.mutate (.receive (.user 201) none), .deliverPush 0, .perform 0, .fire 0, .deliver 0, .perform 0, .kill]
#guard committedThenKilled.store.pts == 2 && committedThenKilled.core.isNone && committedThenKilled.inbox.isEmpty
def relaunched : World := go committedThenKilled [.launch, .perform 0, .deliver 0]
#guard match relaunched.effects with
  | [.send _ (.getDifference s none)] => s.pts == 2
  | _ => false
#guard (relaunched.quiesce relaunched.bound).world.syncedB

-- createdAndDeletedAcrossSlices
def sliced : World :=
  go (World.initial Shape.oneChat 1000 { Limits.standard with differenceSlice := 1 } {})
    [.mutate (.receive (.user 201) none), .mutate (.receive (.user 201) none), .mutate (.delete (.user 201) #[1]),
      .dropPush 0, .dropPush 0, .dropPush 0]
def slicedTrace := trace 1 1000 sliced { world := sliced, sent := [], stored := false }
#guard (slicedTrace.sent.take 3).map ptsOf == [some 1, some 2, some 3]
#guard !slicedTrace.stored && slicedTrace.world.syncedB && slicedTrace.world.terminalB

-- seededRuns and everyKindOccurs
def configs : List (Shape × Limits) :=
  [(Shape.oneChat, Limits.standard), (Shape.oneChat, Limits.small), (Shape.account, Limits.standard),
    (Shape.account, Limits.small), (Shape.small, Limits.standard), (Shape.small, Limits.small)]
def runs : List WorldRunSummary :=
  configs.flatMap fun config => (List.range 20).map fun i => worldRun (i + 1) 150 config.1 config.2
#guard runs.all fun r => r.agreedEveryStep && r.ptsNeverDecreased && r.synced && r.quiescentSteps ≤ r.bound
#guard (runs.foldl (fun acc r => (acc.zip r.kindCounts).map fun p => p.1 + p.2) (Array.replicate Choice.kinds 0)).all
  (· > 0)

/-! M8a, M8b: a fresh login. The server has history before the app's first launch; the launch sends one batch, whose
state the server answers, then its pages after it (with a message received in between); the commit writes the whole
state with the batch's pages of one chat, the channel machine starts only then, and the world quiesces synced. -/

def freshBefore : World :=
  go (World.fresh Shape.small 1000 Limits.standard {} none 1)
    [.mutate (.receive (.user 201) none), .mutate (.receive (.user 202) none), .mutate (.receive (.channel 301) none)]
#guard FreshStore.b freshBefore.store && agreesB freshBefore.store freshBefore.server
def freshLaunched : World := go freshBefore [.launch, .perform 0, .deliver 0, .perform 0]
#guard freshLaunched.chan.core.isNone && freshLaunched.requests.map (·.2) == [.firstPage 50 32]
#guard Request.firstLaunchBatch == .firstPage w0.resetPage World.archivePage
-- The state first, nothing for the core yet; a message the server takes after it; then the pages, and the answer.
def freshStated : World := go freshLaunched [.answer 0]
#guard freshStated.requests.isEmpty && freshStated.inbox.isEmpty && freshStated.firstLaunches.length == 1
def freshAnswered : World := go freshStated [.mutate (.receive (.user 202) none), .answerFirstPages 0, .deliver 0]
#guard freshAnswered.batchPages.length == 1 && freshAnswered.effects.length == 1 && (match freshAnswered.effects with
  | [.firstLaunchCommit _ batch st] => batch == ⟨1⟩ && st.pts == freshStated.server.pts && st.pts < freshAnswered.server.pts
  | _ => false)
def freshCommitted : World := go freshAnswered [.perform 0, .commitFirstLaunch 0]
#guard freshCommitted.batchPages.isEmpty
#guard freshCommitted.store.state.map (·.pts) == some freshStated.server.pts && freshCommitted.chan.core.isSome
#guard agreesB freshCommitted.store freshCommitted.server &&
  channelsAgreeB freshCommitted.store freshCommitted.server freshCommitted.chan.left
#guard (freshCommitted.quiesce (2 * freshCommitted.bound + 1)).world.syncedB
-- Another writer stores a state first: the first launch's commit writes nothing and the core reads what is stored.
def otherFirst : World :=
  let w := go freshAnswered [.perform 0]
  go { w with store := { w.store with state := some { pts := 1, qts := 0, date := 1000, seq := 0 } } } [.commitFirstLaunch 0]
#guard otherFirst.store.messages.isEmpty && otherFirst.store.holes.isEmpty && otherFirst.chan.core.isNone
#guard otherFirst.inbox.getLast? == some (.resetDone ⟨2⟩ (some { pts := 1, qts := 0, date := 1000, seq := 0 }))
-- A failed batch is sent again after the backoff.
def batchFailed : World := go freshLaunched [.fail 0, .deliver 0]
#guard batchFailed.effects.map (fun e => match e with | .startTimer _ ms => ms | _ => 0) == [200]

/-! The account reset (`differenceTooLong` past the world's `pts_total_limit`): holes below each chat's top, the tops
stored, the ghost tail deleted, the reply pts installed; then the follow-up poll. -/

def receive3 : List Choice := [.mutate (.receive (.user 201) none), .mutate (.receive (.user 201) none),
  .mutate (.receive (.user 201) none)]

/-- Launched and idle with a limit of 2, or none. -/
def idleWith (limit : Option Nat) : World :=
  let w := World.initial Shape.oneChat 1000 Limits.standard {} limit
  (w.quiesce w.bound).world

-- aLongGapResets: three messages while the app is down, past a limit of 2.
def gapped : World := go (idleWith (some 2)) ([.kill] ++ receive3 ++ [.dropPush 0, .dropPush 0, .dropPush 0])
def gappedQuiesced := gapped.quiesce (2 * gapped.bound + 1)
#guard gappedQuiesced.world.syncedB && gappedQuiesced.world.terminalB
#guard gappedQuiesced.world.store.pts == gapped.server.pts
-- theResetLeavesAHoleBelowEachTop: messages 1 and 2 are in the hole below the top (3), which is stored.
#guard gappedQuiesced.world.store.holes == [(.user ⟨201⟩, some 3)]
#guard gappedQuiesced.world.store.messages.map (·.1) == [3]

-- noLimitNeverResets: the same gap without a limit is a difference.
def ungapped : World := go (idleWith none) ([.kill] ++ receive3 ++ [.dropPush 0, .dropPush 0, .dropPush 0])
def ungappedQuiesced := ungapped.quiesce (2 * ungapped.bound + 1)
#guard ungappedQuiesced.world.syncedB && ungappedQuiesced.world.store.holes.isEmpty &&
  (ungappedQuiesced.world.store.messages.map (·.1)).length == 3

-- aMessageDeletedDuringTheGapIsDroppedByTheGhostTail: 1-3 stored; while the app is down 4-6 arrive and 3-6 are
-- deleted, so the top is 2 and the stored 3 is above it.
def threeStored : World := (go (idleWith (some 2)) receive3).quiesce 1000 |>.world
#guard threeStored.store.messages.length == 3
def ghosted : World := go threeStored ([.kill] ++ receive3 ++ [.mutate (.delete (.user 201) #[3, 4, 5, 6])] ++
  [.dropPush 0, .dropPush 0, .dropPush 0, .dropPush 0])
def ghostedQuiesced := ghosted.quiesce (2 * ghosted.bound + 1)
#guard ghostedQuiesced.world.syncedB && ghostedQuiesced.world.terminalB
#guard ghostedQuiesced.world.store.message 3 == none && (ghostedQuiesced.world.store.message 2).isSome
#guard ghostedQuiesced.world.store.holes == [(.user ⟨201⟩, some 2)]

/-! The notification extension: a second core on the same store and server, under its own policy. -/

/-- The extension's moves only, in a fixed order, until none is enabled or `fuel` runs out. -/
def extQuiesce : Nat → World → World
  | 0, w => w
  | n + 1, w =>
    match [Choice.extPerform 0, .extDeliver 0, .extAnswer 0, .extFire 0].find? (fun c => (w.next c).isSome) with
    | some c => extQuiesce n ((w.next c).getD w)
    | none => w

-- extensionAndAppBothEndAtTheServer: the app down, three messages; the extension and then the app catch up.
def bothDown : World := go (idleWith none) ([.kill] ++ receive3 ++ [.dropPush 0, .dropPush 0, .dropPush 0, .extLaunch])
def bothQuiesced := bothDown.quiesce (2 * bothDown.bound + 1)
#guard bothQuiesced.world.syncedB && bothQuiesced.world.terminalB
#guard bothQuiesced.world.ext.any (·.status == .idle)

-- aPushAfterTheExtensionWroteIsRejectedThenPolls (Review Focus 1): the extension stores the message first; the app's
-- push, sequenced against its projection, is rejected by the commit's guard, and the app polls from the stored state.
def appIdle : World := idleWith none
def extWrote : World := extQuiesce 100 (go appIdle [.mutate (.receive (.user 201) none), .extLaunch])
#guard extWrote.store.pts == extWrote.server.pts && extWrote.core.any (·.stored != extWrote.store.state)
def appPushed := go extWrote [.deliverPush 0]
def appTrace := trace 1 1000 appPushed { world := appPushed, sent := [], stored := false }
#guard appTrace.world.syncedB && appTrace.world.terminalB
#guard appTrace.sent.map ptsOf == [some extWrote.server.pts]

-- theExtensionNeverResets: alone past the limit, the extension's poll ends without a reset and writes nothing; the
-- app's launch then resets.
def extAlone : World := extQuiesce 100 (go (idleWith (some 2))
  ([.kill] ++ receive3 ++ [.dropPush 0, .dropPush 0, .dropPush 0, .extLaunch]))
#guard extAlone.accountResets.isEmpty && extAlone.accountResetAnswers.isEmpty && extAlone.store.holes.isEmpty
#guard extAlone.store.pts + 3 == extAlone.server.pts && extAlone.ext.any (·.status == .idle)
def extAloneQuiesced := extAlone.quiesce (2 * extAlone.bound + 1)
#guard extAloneQuiesced.world.syncedB && !extAloneQuiesced.world.store.holes.isEmpty

/-! A reset's write below the stored pts (the bound's floor): the app's request goes out from the stored pts; the
extension catches the store up as the server grows, and the app's request comes back differenceTooLong; the app's
reset is answered with its reply pts after the extension has carried the store to the server's. Quiescence writes the
reset below the store and polls the rest: more steps than the gap from the stored pts allows, within the gap from the
floor. -/

/-- The app's moves other than the reset's answer and write, until `p` holds or none is enabled. -/
def appUntil (p : World → Bool) : Nat → World → World
  | 0, w => w
  | n + 1, w =>
    if p w then w else
    match [Choice.perform 0, .deliver 0, .fire 0, .answer 0].find? (fun c => (w.next c).isSome) with
    | some c => appUntil p n ((w.next c).getD w)
    | none => w

def receives (n : Nat) : List Choice := (List.range n).map fun _ => .mutate (.receive (.user 201) none)
/-- `n` messages, their pushes dropped and the owed resets delivered to the app (one batch behind its head). -/
def grow (n : Nat) (w : World) : World :=
  let grown := go w (receives n)
  let dropped := go grown ((List.range grown.pushes.length).map fun _ => .dropPush 0)
  go dropped ((List.range dropped.owedResets).map fun _ => .deliverReset)
def extCatchUp (w : World) : World := extQuiesce 1000 (go w [.extKill, .extLaunch])

def idle60 : World := let w := World.initial Shape.oneChat 1000 Limits.small {} (some 60); (w.quiesce w.bound).world
def asked : World := appUntil (fun w => !w.requests.isEmpty) 100 (go idle60 [.kill, .launch])
def resetOut : World := appUntil (fun w => !w.accountResets.isEmpty) 200 (go (grow 25 (extCatchUp (grow 40 asked)))
  [.answer 0])
#guard resetOut.accountResets.map (·.2) == [resetOut.server.pts] && resetOut.store.pts + 25 == resetOut.server.pts
def below : World := go (extCatchUp (grow 58 (extCatchUp resetOut))) [.answerAccountReset 0]
#guard below.store.pts == below.server.pts && below.floor + 58 == below.server.pts
def belowQuiesced := below.quiesce (2 * below.bound + 1)
#guard belowQuiesced.world.syncedB && belowQuiesced.world.terminalB && belowQuiesced.steps ≤ below.bound
-- The reset's answer is 58 below the store the extension moved past it: the core path keeps the stored pts (phase C2;
-- until then the write installed the reply's pts and the account polled the 58 entries again).
#guard (go below [.commitAccountReset 0]).store.pts == below.store.pts

-- legacyInputsRunInTheirTurn: a custom operation, a barrier and a prebuilt replay on an idle app end, with the barrier
-- passed and nothing left.
def legacy : World := go appIdle [.addCustom, .addBarrier, .addPrebuilt]
def legacyQuiesced := legacy.quiesce (2 * legacy.bound + 1)
#guard legacyQuiesced.world.syncedB && legacyQuiesced.world.terminalB &&
  legacyQuiesced.world.core.any (·.queue.isEmpty)

/-! Launch sync time, Part 2: a session reset the running poll will answer (`deliverCoveredReset`). A push dropped while
the app is down owes a session reset; the launch's poll, sent after the drop, answers whatever the drop lost, so the
reset it reaches the app as adds no poll: one getDifference is answered after the launch, whether the reset arrives
while the poll is on its way or once its answer is. A plain reset in the same place polls again. A poll the server has
not answered yet covers a drop made after it was sent; one answered before the drop does not. -/

/-- The getDifferences answered while quiescing. -/
def answeredDiffs : Nat → World → Nat
  | 0, _ => 0
  | n + 1, w =>
    match w.quiescentChoice? with
    | none => 0
    | some c =>
      let counted := match c with
        | .answer i => match w.requests[i]? with
          | some (_, .getDifference ..) => 1
          | _ => 0
        | _ => 0
      counted + answeredDiffs n ((w.next c).getD w)

/-- The app down, a message whose push is dropped, then the launch until its getDifference is on its way. -/
def coveredSent : World :=
  appUntil (fun w => !w.requests.isEmpty) 100
    (go idle [.kill, .mutate (.receive (.user 201) none), .dropPush 0, .launch])
#guard coveredSent.owedResets == 1 && coveredSent.pollAfterDrop && coveredSent.coveredResetReady &&
  (match coveredSent.requests with
    | [(_, .getDifference s _)] => s.pts + 1 == coveredSent.server.pts
    | _ => false)
-- the poll on its way
def coveredInFlight : World := go coveredSent [.deliverCoveredReset]
#guard coveredInFlight.owedResets == 0 && coveredInFlight.requests.length == 1
#guard answeredDiffs 1000 coveredInFlight == 1
#guard (coveredInFlight.quiesce (2 * coveredInFlight.bound + 1)).world.syncedB &&
  (coveredInFlight.quiesce (2 * coveredInFlight.bound + 1)).world.terminalB
-- its answer on its way
def answeredFirst : World := go coveredSent [.answer 0]
#guard answeredFirst.requests.isEmpty && answeredFirst.inbox.length == 1 && answeredFirst.pollAfterDrop &&
  !answeredFirst.pollUnanswered && answeredFirst.coveredResetReady
def coveredAnswered : World := go answeredFirst [.deliverCoveredReset]
#guard coveredAnswered.owedResets == 0 && answeredDiffs 1000 coveredAnswered == 0
#guard (coveredAnswered.quiesce (2 * coveredAnswered.bound + 1)).world.syncedB &&
  (coveredAnswered.quiesce (2 * coveredAnswered.bound + 1)).world.terminalB
-- a plain reset in the same place polls again: two getDifferences after the launch
#guard answeredDiffs 1000 (go coveredSent [.deliverReset]) == 2
-- a drop after the poll was sent, its request still on its way: the server answers it after the drop, so it covers
-- the reset too, and one getDifference is answered after the launch
def launchedSent : World := appUntil (fun w => !w.requests.isEmpty) 100 (go idle [.kill, .launch])
def droppedAfterSend : World := go launchedSent [.mutate (.receive (.user 201) none), .dropPush 0]
#guard droppedAfterSend.owedResets == 1 && droppedAfterSend.requests.length == 1 &&
  !droppedAfterSend.pollAfterDrop && droppedAfterSend.pollUnanswered && droppedAfterSend.coveredResetReady
def coveredAfterSend : World := go droppedAfterSend [.deliverCoveredReset]
#guard coveredAfterSend.owedResets == 0 && answeredDiffs 1000 coveredAfterSend == 1
#guard (coveredAfterSend.quiesce (2 * coveredAfterSend.bound + 1)).world.syncedB &&
  (coveredAfterSend.quiesce (2 * coveredAfterSend.bound + 1)).world.terminalB
-- a drop after the poll's answer was computed (its answer on its way, its token below `dropToken`) is not covered by
-- it: only the plain reset is delivered
def droppedAfterAnswer : World := go launchedSent [.answer 0, .mutate (.receive (.user 201) none), .dropPush 0]
#guard droppedAfterAnswer.owedResets == 1 && droppedAfterAnswer.requests.isEmpty &&
  droppedAfterAnswer.inbox.length == 1 && !droppedAfterAnswer.coveredResetReady
#guard (droppedAfterAnswer.next .deliverCoveredReset).isNone && (droppedAfterAnswer.next .deliverReset).isSome
#guard (droppedAfterAnswer.quiesce (2 * droppedAfterAnswer.bound + 1)).world.syncedB
-- each drop records the app's next token and the server's pts, a channel's too; a kill forgets both
def channelDropped : World :=
  go (let w := World.initial Shape.small 1000 Limits.small {}; (w.quiesce w.bound).world)
    [.mutate (.receive (.user 201) none), .mutate (.receive (.channel 302) none), .chDropPush 0]
#guard channelDropped.owedResets == 1 && channelDropped.dropMark == channelDropped.server.pts &&
  channelDropped.dropToken == channelDropped.coreToken && 0 < channelDropped.dropToken
#guard (go channelDropped [.kill]).dropToken == 0 && (go channelDropped [.kill]).dropMark == 0

/-! Channels (M3): the channel machine syncs `Shape.small`'s broadcast channel (301) and megagroup (302). -/

def ch0 : World := let w := World.initial Shape.small 1000 Limits.small {}; (w.quiesce w.bound).world
def settle (w : World) : World := (w.quiesce (2 * w.bound + 1)).world
def channelsOk (w : World) : Bool :=
  w.syncedB && w.channelsSyncedB && w.terminalB && agreesB w.store w.server && channelsAgreeB w.store w.server w.chan.left
def channelPts (w : World) (c : Nat) : Option Nat := (w.store.channels.state c).map (·.pts)

#guard channelsOk ch0

-- aChannelPostIsStored: pushed in order and committed by the channel machine, without a request.
def posted : World := go ch0 [.mutate (.receive (.channel 301) none), .chDeliverPush 0]
#guard match posted.chan.effects with
  | [.commit _ plan] => plan.origin == .push && plan.guard == some { pts := 1, invalidated := none }
  | _ => false
#guard channelsOk (settle posted) && ((settle posted).store.channels.message 301 1).isSome

-- aLostChannelPushIsReset: the pushes are dropped; the session reset's difference (non-empty: an account message was
-- lost too) names the channel too long, and the coordinator's context resets it: the dialog's pts, its top stored, the
-- hole below it, the owed reset cleared. With only channel entries lost the difference is empty and names nothing,
-- as the truth server's: the channel is behind until its chat is opened (`killedAfter` below).
def lost : World := go ch0 [.mutate (.receive (.channel 302) none), .mutate (.receive (.channel 302) none),
  .mutate (.receive (.user 201) none), .chDropPush 0, .chDropPush 0, .dropPush 0]
#guard lost.owedResets == 3
def lostSettled := settle lost
#guard channelsOk lostSettled && channelPts lostSettled 302 == lostSettled.server.channelPts? 302 &&
  lostSettled.store.channels.holes == [(302, some 2)] && lostSettled.store.channels.owed.isEmpty &&
  (lostSettled.store.channels.messages.map (·.1)) == [(302, 2)]

-- leftThenRejoined: a channel the account left answers CHANNEL_PRIVATE and gets no pushes; it is no domain of the
-- store's meanwhile. Rejoining is a sighting: the channel polls and catches up.
def leftWorld : World := go ch0 [.leave 301, .mutate (.receive (.channel 301) none)]
#guard leftWorld.chan.pushes.isEmpty && channelsOk (settle leftWorld)
def rejoined := settle (go (settle leftWorld) [.rejoin 301])
#guard channelsOk rejoined && channelPts rejoined 301 == rejoined.server.channelPts? 301

-- killedAfterDelivery: the push reached a core that was killed before it wrote it; nothing names the channel again
-- (the server counts it delivered), so it is behind until its chat is opened (the oracle's `converge()`).
def killedAfter : World := go ch0 [.mutate (.receive (.channel 302) none), .chDeliverPush 0, .kill]
#guard killedAfter.server.channelPts? 302 == some 2 && channelPts killedAfter 302 == some 1
def killedSettled := settle killedAfter
#guard channelsOk killedSettled && channelPts killedSettled 302 == some 2

-- Phase C3 (O1): a page's position and its observation are M3 moves; neither is quiescent (M3's measure does not
-- price them; the one world's own quiescence still counts the observation).
def pageCh : Nat := freshCommitted.server.shape.channels.headD 0
def recorded : World := (freshCommitted.next (.recordPage pageCh)).getD freshCommitted
#guard (freshCommitted.next (.recordPage pageCh)).isSome
#guard recorded.pages == freshCommitted.pages ++ [freshCommitted.positionOf pageCh]
#guard match recorded.pages[0]? with
  | some p => ((recorded.next (.observe 0)).map fun w => (w.pages, w.chan.core)) ==
      some ([], ({ recorded with pages := [] }.chFeed (observeInput p)).chan.core)
  | none => false
#guard (Choice.recordPage 0).quiescent == false && (Choice.observe 0).quiescent == false

end Model.Tests.WorldTests

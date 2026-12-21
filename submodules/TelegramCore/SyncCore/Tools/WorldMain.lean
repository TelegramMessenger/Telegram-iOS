import Model.Run
import Model.PriorityWorld
import Model.SyncWorld
import Tools.HistorySpacesRun

/-! The world runs natively on the Mac (`Tools/run-world-native.sh`): `WorldRunTests.testWorldRunsLong`'s loop over
`Model.worldRun` (the function the model bindings export) with its shapes, limits and pass condition, without a
simulator. Usage: world-main FIRST LAST [account|oneChat|channels|priority|one|oneFresh|oneOvertake] [small|standard] [STEPS] [history|plain], or world-main FIRST LAST historySpaces [STEPS] [none|noThreadValidation|dropTagId] (phase C4i: exactness per viewed space on the standalone history world); `channels` is
`Shape.small` (three private chats, a basic group, a broadcast channel and a megagroup); `one` is the one step's first
world (`Model.syncRun`) over it, `oneFresh` from a fresh login and `oneOvertake` with the extension overtaking account
resets (`SyncRunMode`). -/

open Model

/-- The handle the core's modules default to (`SyncCore.Handle.null`, which the app's C host gives): the one step's
boundary imports history's host types, and the runner has no Swift objects, so any object stands in. -/
@[export lean_sync_core_handle_null]
unsafe def handleNullStub (_ : Unit) : SyncCore.Handle := unsafeCast ()

def accountShape : Shape :=
  { users := #[201, 202], basicGroups := #[801], broadcastChannels := #[], megagroups := #[], groupMembers := #[201, 202] }
def oneChatShape : Shape :=
  { users := #[201], basicGroups := #[], broadcastChannels := #[], megagroups := #[], groupMembers := #[] }
def smallLimits : Limits := { differenceSlice := 2, channelDifferenceTooLong := 5, channelTooLongMessages := 2 }
def standardLimits : Limits := { differenceSlice := 20, channelDifferenceTooLong := 60, channelTooLongMessages := 20 }

def main (args : List String) : IO UInt32 := do
  let first := (args.getD 0 "1").toNat!
  let last := (args.getD 1 "1").toNat!
  if args.getD 2 "account" == "historySpaces" then
    -- Phase C4i, Task 0: exactness per viewed space on the standalone history world (`Tools/HistorySpacesRun.lean`).
    return ← Tools.HistorySpacesRun.main first last ((args.getD 3 "60").toNat!) (args.getD 4 "none")
  let shape := match args.getD 2 "account" with
    | "account" => accountShape
    | "channels" => Shape.small
    | _ => oneChatShape
  let limits := if args.getD 3 "small" == "small" then smallLimits else standardLimits
  let steps := (args.getD 4 "300").toNat!
  let mode? : Option SyncRunMode := match args.getD 2 "account" with
    | "one" => some .initial
    | "oneFresh" => some .fresh
    | "oneOvertake" => some .overtake
    | _ => none
  if let some mode := mode? then
    -- The one step's first world (phase B, Task 10): `Shape.small`, the first page the server's 3 newest chats' channels.
    let mut okO := 0
    let mut failedO := 0
    let mut totals : List Nat := [0, 0, 0, 0, 0, 0, 0, 0]
    let mut writesO : List Nat := List.replicate 7 0
    let mut keptPostsO := 0
    let mut brokenO : List Nat := List.replicate 22 0
    let mut brokenH : List Nat := List.replicate 13 0
    let mut brokenG : List Nat := List.replicate 7 0
    let mut reachedH : List Nat := List.replicate 11 0
    let mut leftO := 0
    let mut exactO : List Nat := [0, 0, 0, 0]
    let mut inexactO := 0
    let mut exactInO : List Nat := [0, 0, 0, 0]
    let mut inexactInO := 0
    let mut disagreeInO := 0
    let history := args.getD 5 "history" == "history"
    let mutant := args.getD 6 "none"
    for seed in [first:last + 1] do
      let s := syncRun seed steps 3 Shape.small limits mode history (mutant := mutant)
      exactInO := (exactInO.zip s.exactInCounts).map fun x => x.1 + (if x.2 == 0 then 0 else 1)
      if s.exactInCounts.any (· != 0) then
        inexactInO := inexactInO + 1
        if (← IO.getEnv "WORLD_EXACT_SEEDS").isSome then IO.println s!"WORLD one inexactIn seed={seed} {s.exactInCounts}"
      if !s.agreesIn then
        disagreeInO := disagreeInO + 1
        if (← IO.getEnv "WORLD_EXACT_SEEDS").isSome then IO.println s!"WORLD one agreesIn fails seed={seed}"
      brokenO := (brokenO.zip s.brokenClauses).map fun x => x.1 + (if x.2 == 0 then 0 else 1)
      totals := (totals.zip [s.holds, s.keptPicks, s.keptReads, s.handedBack, s.currents, s.observes, s.observesPolled,
        s.capReleases]).map fun x => x.1 + x.2
      writesO := (writesO.zip s.writes).map fun x => x.1 + x.2
      keptPostsO := keptPostsO + s.keptPosts
      brokenH := (brokenH.zip s.brokenHistory).map fun x => x.1 + (if x.2 == 0 then 0 else 1)
      brokenG := (brokenG.zip s.brokenGood).map fun x => x.1 + x.2
      reachedH := (reachedH.zip s.historyReached).map fun x => x.1 + x.2
      leftO := leftO + (if s.leftAtEnd then 1 else 0)
      exactO := (exactO.zip s.exactCounts).map fun x => x.1 + (if x.2 == 0 then 0 else 1)
      if !s.historyExact then
        inexactO := inexactO + 1
        if (← IO.getEnv "WORLD_EXACT_SEEDS").isSome then IO.println s!"WORLD one inexact seed={seed} {s.exactCounts}"
      if s.agreedEveryStep && s.soundEveryStep && s.keptEveryStep && s.silentEveryStep && s.observedEveryStep &&
          s.inboxEveryStep && s.refinedEveryStep && s.historyAgreedEveryStep && s.brokenClauses.all (· == 0) && s.synced &&
          s.brokenHistory.all (· == 0) && s.brokenGood.all (· == 0) && s.domainsSynced && s.historySynced && s.historyExact &&
          s.exactInCounts.all (· == 0) && s.agreesIn then
        okO := okO + 1
      else
        IO.println s!"WORLD one seed={seed} result=fail {repr s}"
        failedO := failedO + 1
    IO.println s!"WORLD one summary seeds: {last + 1 - first}, ok: {okO}, holds: {totals.getD 0 0}, keptPicks: {totals.getD 1 0}, keptReads: {totals.getD 2 0}, handedBack: {totals.getD 3 0}, chatListCurrent: {totals.getD 4 0}, observes: {totals.getD 5 0}, observesPolled: {totals.getD 6 0}, capReleases: {totals.getD 7 0}"
    IO.println s!"WORLD one rstore writes (account, extension, channel, tooLong/reset, accountReset, pastReset, firstLaunch): {writesO}, keptPosts: {keptPostsO}"
    IO.println s!"WORLD one seeds breaking each clause of G's invariant (account 7, channels 7, empty, owing; per space, C4k: account p, marks, conf, channels p, marks, conf): {brokenO}"
    IO.println s!"WORLD one seeds breaking history's clauses (ids, window, cands, gone, batch, found, after, afterNone, next, marked, heard, anchorTop, newest): {brokenH}; liveness's on the quiesced world (r1, above, ghosts, bounds, deleted, holes, records): {brokenG}"
    IO.println s!"WORLD one inexact quiesced worlds: {inexactO}; seeds with (holes, unverified, missing, extra): {exactO}"
    IO.println s!"WORLD one per space (C4k, mutant {mutant}): quiesced worlds with an inexact validated view {inexactInO}, seeds with (holes, unverified, missing, extra) {exactInO}; G in every space broken {disagreeInO}"
    IO.println s!"WORLD one quiesced with a left channel (its views excused from history synced): {leftO}"
    IO.println s!"WORLD one history reached (pages written, ahead, behind, stale close, raced, live ids a reset deleted, gone before heard, confirms whose page's chat is another, confirms refused, refusals the page's chat decides, requests refused): {reachedH}"
    return if failedO == 0 then 0 else 1
  if args.getD 2 "account" == "priority" then
    -- The priority world (M7): `Shape.small`, the first page the server's 3 newest chats' channels.
    let mut okP := 0
    let mut failedP := 0
    let mut holds := 0
    let mut kept := 0
    let mut currents := 0
    for seed in [first:last + 1] do
      let s := priorityRun seed steps 3 Shape.small limits
      holds := holds + s.holds
      kept := kept + s.kept
      currents := currents + s.currents
      if s.agreedEveryStep && s.soundEveryStep && s.timerEveryStep && s.synced then
        okP := okP + 1
      else
        IO.println s!"WORLD priority seed={seed} result=fail {repr s}"
        failedP := failedP + 1
    IO.println s!"WORLD priority summary seeds: {last + 1 - first}, ok: {okP}, holds: {holds}, kept: {kept}, chatListCurrent: {currents}"
    return if failedP == 0 then 0 else 1
  let mut ok := 0
  let mut reset := 0
  let mut rejected := 0
  let mut covered := 0
  let mut failed := 0
  for seed in [first:last + 1] do
    let s := worldRun seed steps shape limits
    let resets := s.kindCounts.getD 13 0
    if resets > 0 then reset := reset + 1
    if s.rejections > 0 then rejected := rejected + 1
    -- a session reset the running poll answers (`deliverCoveredReset`, kind 41)
    if s.kindCounts.getD 41 0 > 0 then covered := covered + 1
    if s.agreedEveryStep && s.ptsNeverDecreased && s.synced && s.quiescentSteps ≤ s.bound then
      IO.println s!"WORLD seed={seed} result=ok quiescentSteps={s.quiescentSteps} bound={s.bound} resets={resets} rejections={s.rejections}"
      ok := ok + 1
    else
      IO.println s!"WORLD seed={seed} result=fail {repr s}"
      failed := failed + 1
  IO.println
    s!"WORLD summary seeds: {last + 1 - first}, ok: {ok}, reset: {reset}, rejected: {rejected}, coveredReset: {covered}"
  return if failed == 0 then 0 else 1

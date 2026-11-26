import Model.Run
import Model.PriorityWorld

/-! The world runs natively on the Mac (`Tools/run-world-native.sh`): `WorldRunTests.testWorldRunsLong`'s loop over
`Model.worldRun` (the function the model bindings export) with its shapes, limits and pass condition, without a
simulator. Usage: world-main FIRST LAST [account|oneChat|channels|priority] [small|standard] [STEPS]; `channels` is
`Shape.small` (three private chats, a basic group, a broadcast channel and a megagroup). -/

open Model

def accountShape : Shape :=
  { users := #[201, 202], basicGroups := #[801], broadcastChannels := #[], megagroups := #[], groupMembers := #[201, 202] }
def oneChatShape : Shape :=
  { users := #[201], basicGroups := #[], broadcastChannels := #[], megagroups := #[], groupMembers := #[] }
def smallLimits : Limits := { differenceSlice := 2, channelDifferenceTooLong := 5, channelTooLongMessages := 2 }
def standardLimits : Limits := { differenceSlice := 20, channelDifferenceTooLong := 60, channelTooLongMessages := 20 }

def main (args : List String) : IO UInt32 := do
  let first := (args.getD 0 "1").toNat!
  let last := (args.getD 1 "1").toNat!
  let shape := match args.getD 2 "account" with
    | "account" => accountShape
    | "channels" => Shape.small
    | _ => oneChatShape
  let limits := if args.getD 3 "small" == "small" then smallLimits else standardLimits
  let steps := (args.getD 4 "300").toNat!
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

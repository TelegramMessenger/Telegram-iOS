import SyncCore.Account.Step

open SyncCore SyncCore.Account

private def token : Token := ⟨17⟩
private def batch : Token := ⟨3⟩
private def stored : AccountState := ⟨51, 7, 1700000000, 12⟩
private def advance : AccountState := ⟨53, 8, 1700000002, 15⟩
private def events : Array Nat := #[41, 29, 41]
private def groups : Array (UpdateGroup Nat) := #[.updatePts ⟨53, 2⟩ 91, .coveredReset]
private def message : MessageRecord Nat := ⟨⟨.chat ⟨19⟩, 42⟩, 1700000001, none, 101⟩
private def update : UpdateRecord Nat := ⟨some ⟨53, 2⟩, .delete #[6, 4], 103⟩
private def plan : WritePlan Nat :=
  ⟨.difference, .state stored, #[90, 91], #[91, 90], #[message], #[update], some 1700000001, some advance⟩

private def inputOf : String → Option (Input Nat)
  | "launched" => some .launched
  | "storeChanged" => some (.storeChanged (some stored))
  | "pushed" => some (.pushed groups 89)
  | "pollInputs" => some (.pollInputs token ⟨some stored, some 400⟩)
  | "answeredFirst" => some (.answered token (.firstPage stored))
  | "answeredEmpty" => some (.answered token (.differenceEmpty 1700000001 13 99))
  | "answeredDifference" => some (.answered token (.difference #[message] #[update] advance 107))
  | "answeredSlice" => some (.answered token (.differenceSlice #[] #[update] advance 109))
  | "answeredTooLong" => some (.answered token (.differenceTooLong 90))
  | "answeredFlood" => some (.answered token (.failed (.floodWait 16)))
  | "answeredDefinite" => some (.answered token (.failed (.definite 409 "STATE_REJECTED")))
  | "committedApplied" => some (.committed token (.applied (some 44) true))
  | "committedRejected" => some (.committed token (.rejected (some stored)))
  | "committedDiscarded" => some (.committed token .discarded)
  | "timerFired" => some (.timerFired token)
  | "resetDone" => some (.resetDone token (some advance))
  | "dispatched" => some (.dispatched token none)
  | "chainEnded" => some (.chainEnded token false)
  | "channelResetsEnded" => some (.channelResetsEnded (some 43))
  | "customAdded" => some (.customAdded 19)
  | "customDone" => some (.customDone token)
  | "barrierAdded" => some (.barrierAdded 30)
  | "barrierRemoved" => some (.barrierRemoved 30)
  | "probed" => some (.probed token)
  | "prebuiltAdded" => some (.prebuiltAdded 93)
  | _ => none

private def effectOf : String → Option (Effect Nat)
  | "readPollInputs" => some (.readPollInputs token)
  | "sendFirst" => some (.send token (.firstPage 50 32))
  | "sendDifference" => some (.send token (.getDifference stored (some 400)))
  | "commit" => some (.commit token plan)
  | "replayPrebuilt" => some (.replayPrebuilt token 93)
  | "startTimer" => some (.startTimer token 250)
  | "waitBeforeReset" => some (.waitBeforeReset token 4)
  | "resetAccount" => some (.resetAccount token 901)
  | "firstLaunchCommit" => some (.firstLaunchCommit token batch stored)
  | "dispatch" => some (.dispatch token events)
  | "endChain" => some (.endChain token events)
  | "runCustom" => some (.runCustom token 19)
  | "probe" => some (.probe token)
  | "barrierPassed" => some (.barrierPassed #[30, 18] events)
  | "status" => some (.status .catchingUp)
  | _ => none

private def runningOf : String → Option (Running Nat)
  | "readInputs" => some (.readInputs token)
  | "timer" => some (.timer token)
  | "request" => some (.request token (.getDifference stored none) 2)
  | "retry" => some (.retry token (.firstPage 50 32) 3)
  | "commitBatch" => some (.commit token (.batch .awaitGap (some advance)))
  | "commitDifference" => some (.commit token (.difference true events advance))
  | "commitPrebuilt" => some (.commit token .prebuilt)
  | "resetWait" => some (.resetWait token 901)
  | "reset" => some (.reset token 901)
  | "firstLaunchCommit" => some (.firstLaunchCommit token batch stored 2)
  | "endChain" => some (.endChain token events)
  | "dispatch" => some (.dispatch token)
  | "custom" => some (.custom token)
  | "probe" => some (.probe token)
  | _ => none

private def opOf : String → Option (Op Nat)
  | "fetchDifference" => some (.fetchDifference events)
  | "batchUpdates" => some (.batchUpdates groups #[89, 87])
  | "gapWait" => some .gapWait
  | "processBatch" => some (.processBatch groups #[89, 87])
  | "dispatchEvents" => some (.dispatchEvents events)
  | "custom" => some (.custom 19)
  | "stateBarrier" => some (.stateBarrier [30, 18] events)
  | "replayPrebuilt" => some (.replayPrebuilt 93)
  | _ => none

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

private def observe (input : String) : Option String := do
  match input.splitOn ":" with
  | ["input", name] => return render (← inputOf name)
  | ["effect", name] => return render (← effectOf name)
  | ["running", name] => return render (← runningOf name)
  | ["op", name] => return render (← opOf name)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result

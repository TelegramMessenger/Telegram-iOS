import SyncCore.Account.Boundary

open SyncCore SyncCore.Account

private def plan (variant : String) : Option (WritePlan Nat) := do
  let state : AccountState := ⟨8, 9, 10, 11⟩
  let record : MessageRecord Nat := ⟨⟨.user ⟨42⟩, 13⟩, 14, none, 15⟩
  let update : UpdateRecord Nat := ⟨some ⟨8, 1⟩, .newMessage record, 17⟩
  let base : WritePlan Nat := ⟨.batch, .state state, #[1, 2], #[3, 4], #[record], #[update], some 10, some state⟩
  match variant with
  | "original" => return base
  | "difference" => return {base with origin := .difference}
  | "unguarded" => return {base with guard := .unguarded}
  | "emptyGuard" => return {base with guard := .noState}
  | "guardPts" => return {base with guard := .state {state with pts := 9}}
  | "sources" => return {base with sources := #[2, 1]}
  | "merges" => return {base with merges := #[4, 3]}
  | "chat" => return {base with messages := #[{record with key := ⟨.chat ⟨42⟩, 13⟩}]}
  | "channel" => return {base with messages := #[{record with key := ⟨.channel ⟨42⟩, 13⟩}]}
  | "id" => return {base with messages := #[{record with key := ⟨.user ⟨42⟩, 12⟩}]}
  | "edited" => return {base with messages := #[{record with editDate := some 0}]}
  | "payload" => return {base with messages := #[{record with content := 16}]}
  | "edit" => return {base with updates := #[{update with kind := .edit record}]}
  | "span" => return {base with updates := #[{update with span := none}]}
  | "updatePayload" => return {base with updates := #[{update with content := 18}]}
  | "date" => return {base with updatesDate := none}
  | "state" => return {base with state := none}
  | "qts" => return {base with state := some {state with qts := 10}}
  | "seq" => return {base with state := some {state with seq := 12}}
  | _ => none

private def effect (tag : String) (n : Nat) : Option (Effect Nat) := do
  let t : Token := ⟨n⟩
  let state : AccountState := ⟨8, 9, 10, 11⟩
  match tag with
  | "read" => return .readPollInputs t
  | "send" => return .send t .firstLaunchBatch
  | "commit" => return .commit t (← plan "original")
  | "replay" => return .replayPrebuilt t 22
  | "timer" => return .startTimer t 2000
  | "wait" => return .waitBeforeReset t 7
  | "reset" => return .resetAccount t 16
  | "first" => return .firstLaunchCommit t ⟨91⟩ state
  | "dispatch" => return .dispatch t #[2, 4]
  | "end" => return .endChain t #[4, 2]
  | "custom" => return .runCustom t 99
  | "probe" => return .probe t
  | "barrier" => return .barrierPassed #[1, 2] #[3]
  | "status" => return .status .catchingUp
  | _ => none

private def answer (tag : String) (content : Nat) : Option (Answer Nat) := do
  let state : AccountState := ⟨8, 9, 10, 11⟩
  match tag with
  | "page" => return .firstPage {state with date := content}
  | "empty" => return .differenceEmpty 10 11 content
  | "full" => return .difference #[] #[] state content
  | "slice" => return .differenceSlice #[] #[] state content
  | "long" => return .differenceTooLong content
  | "wait" => return .failed (.floodWait content)
  | "server" => return .failed (.definite content "SESSION_REVOKED")
  | "transient" => return .failed .transient
  | _ => none

private def observe (s : String) : Option String := do
  match s.splitOn ":" with
  | ["effect", tag, token] =>
    let value ← effect tag (← token.toNat?)
    return (value.token?.map fun t => toString t.n).getD "-"
  | ["plan", a, b] =>
    let left ← plan a
    let right ← plan b
    return toString (decide (left = right))
  | ["reply", a, x, b, y] =>
    let left ← answer a (← x.toNat?)
    let right ← answer b (← y.toNat?)
    return toString (decide (left = right))
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result

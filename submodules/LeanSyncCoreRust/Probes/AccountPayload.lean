import SyncCore.Account.Boundary

open SyncCore SyncCore.Account

private def state : AccountState := ⟨17, 19, 23, 29⟩
private def message : MessageRecord Nat := ⟨⟨.user ⟨37⟩, 41⟩, 43, none, 47⟩
private def update : UpdateRecord Nat := ⟨some ⟨18, 1⟩, .edit message, 53⟩

@[noinline, nospecialize]
private def matchesAt [DecidableEq α] (xs ys : List α) : String :=
  String.intercalate "/" (xs.map fun x =>
    String.intercalate "," (ys.zipIdx.filterMap fun (y, i) =>
      if x = y then some (toString i) else none))

private def pushes (n : Nat) : List (Input Nat) :=
  let pts := fun u => UpdateGroup.withPts #[u] 9
  let push := fun g => Input.pushed #[g] n
  [push (pts update), push (pts {update with span := none}),
   push (pts {update with kind := .edit {message with editDate := some 0}}),
   push (pts {update with content := 54}), push (.withPts #[update] 10),
   push (.withQts #[update] 9), push (.withSeq #[update] ⟨31, 2⟩ 23 9),
   push (.withSeq #[update] ⟨31, 1⟩ 23 9), push (.withSeq #[update] ⟨31, 2⟩ 24 9),
   push (.withDate #[update] 23 9), push .reset, push .coveredReset, push (.updatePts ⟨18, 1⟩ 9),
   .pushed #[pts update] (n+1), .pushed #[.reset, pts update] n, .pushed #[pts update, .reset] n]

private def replies (n : Nat) : List (Input Nat) :=
  let t : Token := ⟨n⟩
  let answer := fun a => Input.answered t a
  let bodies := [Answer.difference (H := Nat), Answer.differenceSlice (H := Nat)]
  let variants := bodies.flatMap fun body =>
    [answer (body #[message] #[update] state 9),
     answer (body #[{message with content := 48}] #[update] state 9),
     answer (body #[message] #[{update with kind := .newMessage message}] state 9),
     answer (body #[message] #[update] {state with seq := 30} 9),
     answer (body #[message] #[update] state 10)]
  variants ++ [answer (.firstPage state), answer (.firstPage {state with date := 24}),
    answer (.differenceEmpty 23 29 9), answer (.differenceEmpty 24 29 9),
    answer (.differenceEmpty 23 30 9), answer (.differenceEmpty 23 29 10),
    answer (.differenceTooLong 17), answer (.failed (.definite 400 "A")),
    answer (.failed (.definite 400 "B")), .answered ⟨n+1⟩ (.firstPage state)]

private def callbacks (n : Nat) : List (Input Nat) :=
  let t : Token := ⟨n⟩
  let u : Token := ⟨n+1⟩
  [.launched, .storeChanged none, .storeChanged (some state),
   .pollInputs t ⟨none, none⟩, .pollInputs t ⟨some state, none⟩, .pollInputs t ⟨some state, some 0⟩,
   .pollInputs u ⟨some state, some 0⟩, .committed t (.applied none false),
   .committed t (.applied (some 0) false), .committed t (.applied (some 0) true),
   .committed t (.rejected none), .committed t (.rejected (some state)), .committed t .discarded,
   .committed u .discarded, .timerFired t, .timerFired u,
   .resetDone t none, .resetDone t (some state), .resetDone u (some state),
   .dispatched t none, .dispatched t (some 0), .dispatched u (some 0),
   .chainEnded t true, .chainEnded t false, .chainEnded u false,
   .channelResetsEnded none, .channelResetsEnded (some 0),
   .customAdded n, .customAdded (n+1), .customDone t, .customDone u,
   .barrierAdded n, .barrierAdded (n+1), .barrierRemoved n, .barrierRemoved (n+1),
   .probed t, .probed u, .prebuiltAdded n, .prebuiltAdded (n+1)]

private def effects (n : Nat) : List (Effect Nat) :=
  let t : Token := ⟨n⟩
  let u : Token := ⟨n+1⟩
  let p : WritePlan Nat := ⟨.difference, .state state, #[1], #[2], #[message], #[update], some 23, some state⟩
  [.readPollInputs t, .readPollInputs u, .send t .firstLaunchBatch, .send t (.firstPage 51 32),
   .send t (.firstPage 50 33), .send u .firstLaunchBatch,
   .send t (.getDifference state none), .send t (.getDifference state (some 0)),
   .send t (.getDifference {state with pts := 18} none),
   .commit t p, .commit u p, .commit t {p with updatesDate := some 24},
   .replayPrebuilt t 1, .replayPrebuilt t 2, .replayPrebuilt u 1,
   .startTimer t 1, .startTimer t 2, .startTimer u 1,
   .waitBeforeReset t 1, .waitBeforeReset t 2, .waitBeforeReset u 1,
   .resetAccount t 1, .resetAccount t 2, .resetAccount u 1,
   .firstLaunchCommit t u state, .firstLaunchCommit t t state, .firstLaunchCommit u u state,
   .firstLaunchCommit t u {state with qts := 20},
   .dispatch t #[1,2], .dispatch t #[2,1], .dispatch u #[1,2],
   .endChain t #[1,2], .endChain t #[2,1], .endChain u #[1,2],
   .runCustom t 1, .runCustom t 2, .runCustom u 1, .probe t, .probe u,
   .barrierPassed #[1,2] #[3,4], .barrierPassed #[2,1] #[3,4], .barrierPassed #[1,2] #[4,3],
   .status .idle, .status .catchingUp]

private def observe (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  match name with
  | "push" => return matchesAt (pushes n) (pushes n)
  | "reply" => return matchesAt (replies n) (replies n)
  | "callback" => return matchesAt (callbacks n) (callbacks n)
  | "effect" => return matchesAt (effects n) (effects n)
  | "defaults" =>
    let policy : Policy := {}
    let .firstPage root archive := Request.firstLaunchBatch | none
    let policies : List Policy := [{gapWaitMillis := n}, {gapWaitMillis := n, kind := .notificationExtension}]
    return s!"{root}/{archive}/{policy.gapWaitMillis}/{matchesAt [policy] policies}"
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result

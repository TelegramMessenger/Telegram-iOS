import SyncCore.Account.Step

open SyncCore SyncCore.Account

private def stored : AccountState := ⟨40, 7, 1000, 12⟩
private def advanced : AccountState := ⟨42, 8, 1010, 13⟩
private def token : Token := ⟨19⟩
private def nextToken : Token := ⟨20⟩
private def batchToken : Token := ⟨7⟩
private def request : Request := .getDifference stored (some 0)
private def events : Array Nat := #[3, 0, 3]
private def changedEvents : Array Nat := #[0, 3, 3]
private def message : MessageRecord Nat := ⟨⟨.chat ⟨4⟩, 63⟩, 1001, some 1009, 701⟩
private def deletion : UpdateRecord Nat := ⟨some ⟨41, 1⟩, .delete #[63, 11], 702⟩
private def webPage : UpdateRecord Nat := ⟨some ⟨40, 1⟩, .webPage, 703⟩
private def qtsUpdate : UpdateRecord Nat := ⟨some ⟨8, 1⟩, .other, 704⟩
private def revision : UpdateRecord Nat := ⟨none, .edit message, 705⟩
private def group : UpdateGroup Nat := .withPts #[deletion, webPage] 70
private def date : UpdateGroup Nat := .withDate #[revision] 990 76

private def afterVariants : List (AfterCommit Nat) :=
  [.batch .apply none, .batch .awaitGap none, .batch .poll none,
   .batch .apply (some stored), .batch .apply (some {stored with qts := 0}),
   .difference false events advanced, .difference true events advanced,
   .difference false changedEvents advanced, .difference false #[3, 0] advanced,
   .difference false events {advanced with date := 1011}, .prebuilt]

private def runningVariants : List (Running Nat) :=
  [.readInputs token, .readInputs nextToken, .timer token, .timer nextToken,
   .request token request 2, .request nextToken request 2, .request token (.getDifference stored none) 2,
   .request token request 3,
   .retry token request 2, .retry nextToken request 2, .retry token (.firstPage 50 32) 2, .retry token request 3,
   .commit nextToken .prebuilt,
   .resetWait token 55, .resetWait nextToken 55, .resetWait token 56,
   .reset token 55, .reset nextToken 55, .reset token 56,
   .firstLaunchCommit token batchToken stored 2, .firstLaunchCommit nextToken batchToken stored 2,
   .firstLaunchCommit token token stored 2, .firstLaunchCommit token batchToken advanced 2,
   .firstLaunchCommit token batchToken stored 3,
   .endChain token events, .endChain nextToken events, .endChain token changedEvents,
   .dispatch token, .dispatch nextToken, .custom token, .custom nextToken, .probe token, .probe nextToken] ++
  afterVariants.map (.commit token)

private def opVariants : List (Op Nat) :=
  let groups := #[group, date]
  let changes := #[.withPts #[{deletion with kind := .delete #[11, 63]}, webPage] 70, date]
  [.fetchDifference events, .fetchDifference changedEvents, .fetchDifference #[3, 0],
   .batchUpdates groups #[91, 0, 92], .batchUpdates #[date, group] #[91, 0, 92],
   .batchUpdates groups #[0, 91, 92], .batchUpdates changes #[91, 0, 92],
   .gapWait,
   .processBatch groups #[91, 0, 92], .processBatch #[date, group] #[91, 0, 92],
   .processBatch groups #[0, 91, 92], .processBatch changes #[91, 0, 92],
   .dispatchEvents events, .dispatchEvents changedEvents,
   .custom 0, .custom 91,
   .stateBarrier [5, 0, 5] events, .stateBarrier [0, 5, 5] events,
   .stateBarrier [5, 0, 5] changedEvents, .stateBarrier [5, 0] events,
   .replayPrebuilt 0, .replayPrebuilt 91]

private def head : Entry Nat := ⟨.fetchDifference events, some (.commit token (.difference true events advanced))⟩
private def queued : Entry Nat := ⟨.stateBarrier [5, 0, 5] #[8, 0], none⟩

private def machine : State Nat :=
  ⟨{ gapWaitMillis := 345, kind := .notificationExtension }, some stored, [head, queued],
   .catchingUp, 20, 2, .endedEarly (some 0)⟩

private def result : Stepped Nat := ⟨machine, #[.endChain token events, .status .catchingUp]⟩

private def stateVariants : List (State Nat) :=
  [machine,
   {machine with policy := {machine.policy with gapWaitMillis := 346}},
   {machine with policy := {machine.policy with kind := .mainApp}},
   {machine with stored := none}, {machine with stored := some advanced},
   {machine with queue := [queued, head]}, {machine with queue := [head]},
   {machine with queue := [{head with running := none}, queued]},
   {machine with queue := [head, {queued with op := .stateBarrier [5, 0, 5] #[0, 8]}]},
   {machine with status := .idle}, {machine with nextToken := 21}, {machine with resets := 0},
   {machine with channelResets := .none}, {machine with channelResets := .awaiting},
   {machine with channelResets := .endedEarly none}, {machine with channelResets := .endedEarly (some 1)}]

private def dateUpdate (content : Nat) : UpdateRecord Nat := ⟨none, .other, content⟩

private def groups : Array (UpdateGroup Nat) :=
  #[.withDate #[dateUpdate 708] 1011 75,
    .withPts #[⟨some ⟨45, 1⟩, .other, 711⟩, deletion] 70,
    .withDate #[dateUpdate 706] 990 76, .withSeq #[revision] ⟨13, 1⟩ 1010 74,
    .withPts #[webPage] 71, .withDate #[dateUpdate 707] 990 77,
    .withQts #[qtsUpdate] 73, .updatePts ⟨42, 1⟩ 72]

private def sequenced : Sequenced Nat := sequence stored groups

private def sequenceVariants : List (Sequenced Nat) :=
  [sequenced,
   {sequenced with updates := sequenced.updates.reverse},
   {sequenced with updates := sequenced.updates.set! 3 {revision with kind := .edit {message with editDate := none}}},
   {sequenced with merges := sequenced.merges.reverse},
   {sequenced with updatesDate := none}, {sequenced with updatesDate := some 0},
   {sequenced with state := {advanced with pts := 43}}, {sequenced with state := {advanced with seq := 14}},
   {sequenced with advanced := false}, {sequenced with missingUpdates := false},
   sequence stored (groups.push .reset)]

@[noinline, nospecialize]
private def equalityRows [DecidableEq α] (variants : List α) : String :=
  String.intercalate "/" (variants.map fun lhs =>
    String.intercalate "," (variants.zipIdx.filterMap fun (rhs, index) =>
      if lhs = rhs then some (toString index) else none))

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def waitsFor (s : State H) (t : Token) : Bool := s.awaits t

private def sequenceView (s : Sequenced Nat) : String :=
  s!"{render s} | {render s.followUp}"

private def observe (arg : String) : Option String := do
  match arg.splitOn ":" with
  | ["eq", "op"] => return equalityRows opVariants
  | ["eq", "running"] => return equalityRows runningVariants
  | ["eq", "after"] => return equalityRows afterVariants
  | ["eq", "state"] => return equalityRows stateVariants
  | ["eq", "entry"] =>
    return equalityRows [head, queued, {head with running := none}, {head with op := .fetchDifference changedEvents},
      {head with running := some (.commit nextToken (.difference true events advanced))}]
  | ["eq", "stepped"] =>
    return equalityRows [result, {result with state := {machine with resets := 0}},
      {result with effects := #[.status .catchingUp, .endChain token events]},
      {result with effects := #[.endChain token changedEvents, .status .catchingUp]}]
  | ["eq", "sequence"] => return equalityRows sequenceVariants
  | ["eq", "follow-up"] => return equalityRows ([.apply, .awaitGap, .poll] : List FollowUp)
  | ["state"] => return render machine
  | ["empty"] => return render (initial {} : State Nat)
  | ["awaiting"] => return render ({machine with channelResets := .awaiting} : State Nat)
  | ["stepped"] => return render result
  | ["wait", raw] =>
    let t : Token := ⟨← raw.toNat?⟩
    return s!"{waitsFor machine t}/{waitsFor {machine with queue := [queued]} t}/{waitsFor (initial {} : State Nat) t}"
  | ["sequence", "gap"] => return sequenceView sequenced
  | ["sequence", "reset"] => return sequenceView (sequence stored (groups.push .reset))
  | ["sequence", "covered"] => return sequenceView (sequence stored (groups.push .coveredReset))
  | ["sequence", "signed"] => return sequenceView (sequence {stored with qts := 2147483648, seq := 2147483648} groups)
  | ["sequence", "empty"] => return sequenceView (sequence stored #[])
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some observation := observe arg | throw (IO.userError arg)
    IO.println observation

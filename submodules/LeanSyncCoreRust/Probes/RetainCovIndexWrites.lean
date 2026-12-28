import SyncCore.Index.Clear
import SyncCore.Writes.Host
import SyncCore.Smoke

open SyncCore SyncCore.Index SyncCore.Writes

private def observations (u r : String) (unchanged : Bool) : String :=
  let line (s : String) := ((s.replace "\\" "\\\\").replace "\n" "\\n").replace "\t" "\\t"
  s!"{line u}\t{line r}\t{unchanged}"

private structure Held where
  text : String
  again : Unit → String

@[noinline, nospecialize] private def later {α : Type} (f : α → String) (x : α) (_ : Unit) : String := f x

@[noinline, nospecialize] private def hold {α : Type} [Repr α] (x : α) : Held := ⟨reprStr x, later reprStr x⟩

private def holdList {α : Type} [Repr α] : List α → Array Held
  | [] => #[]
  | h :: t => #[hold (h :: t), hold h] ++ holdList t

private def intact (hs : Array Held) : Bool := hs.all fun h => h.again () == h.text

@[noinline] private def mkItem (k id thread : Nat) (stored : Bool) : Item :=
  { id := id + k, stored := stored, thread := thread + k, tags := [k + 1, k + 2, k + 3], custom := [k + 4, k + 5] }

@[noinline] private def mkItems (k : Nat) : List Item :=
  [mkItem k 10 3 false, mkItem k 20 5 true, mkItem k 30 0 false]

@[noinline] private def mkThreads (k : Nat) : List ThreadMark :=
  [{ thread := k + 3, mark := k + 2, custom := 0 },
   { thread := k + 5, mark := k + 4, custom := k + 1 },
   { thread := k + 7, mark := k + 6, custom := 0 }]

@[noinline] private def mkSpaces (k : Nat) : List Space :=
  [⟨k + 1, k + 2, 0⟩, ⟨k + 3, 0, k + 4⟩, ⟨0, k + 5, 0⟩]

@[noinline] private def mkStoreView (k : Nat) (withAnchor : Bool) : StoreView :=
  { anchor := if withAnchor then some (k + 2) else none,
    newest := some (k + 50),
    lowestAboveAnchor := some (k + 40),
    lowestAboveBatch := some (k + 45),
    threads := mkThreads k,
    items := mkItems k }

@[noinline] private def mkFillView (k : Nat) (mainSpace : Bool) : FillView :=
  { anchor := some (k + 2),
    newest := some (k + 15),
    lowestAboveAnchor := some (k + 40),
    space := if mainSpace then ⟨0, 0, 0⟩ else ⟨k + 3, 0, 0⟩,
    spaceNewest := some (k + 8),
    mark := k + 4,
    closed := (k + 5, k + 35),
    items := mkItems k }

@[noinline] private def mkClearView (k : Nat) : ClearView :=
  { anchor := some (k + 10),
    newest := some (k + 50),
    threads := mkThreads k,
    items := mkItems k }

private def holdItem (i : Item) : Array Held :=
  #[hold i] ++ holdList i.tags ++ holdList i.custom

private def holdStoreView (v : StoreView) : Array Held :=
  #[hold v] ++ holdList v.threads ++ holdList v.items ++ (v.items.map holdItem).toArray.flatten

private def holdFillView (v : FillView) : Array Held :=
  #[hold v, hold v.space] ++ holdList v.items ++ (v.items.map holdItem).toArray.flatten

private def holdClearView (v : ClearView) : Array Held :=
  #[hold v] ++ holdList v.threads ++ holdList v.items ++ (v.items.map holdItem).toArray.flatten

@[noinline] private def observePair {α : Type} [Repr α] (u r : α) (hs : Array Held) : String :=
  let su := reprStr u
  let sr := reprStr r
  observations su sr (intact hs)

@[noinline] private def runItemOtherSpaces (k : Nat) : String :=
  let u := (mkItem k 10 3 false).otherSpaces
  let i := mkItem k 10 3 false
  let hs := holdItem i
  let r := i.otherSpaces
  observePair u r hs

@[noinline] private def runItemR2 (k : Nat) : String :=
  let u := (mkItem k 10 3 false).r2 (k + 2)
  let i := mkItem k 10 3 false
  let hs := holdItem i
  let r := i.r2 (k + 2)
  observePair u r hs

@[noinline] private def runItemThreadOccurrences (k : Nat) : String :=
  let u := (mkItem k 10 3 false).threadOccurrences
  let i := mkItem k 10 3 false
  let hs := holdItem i
  let r := i.threadOccurrences
  observePair u r hs

@[noinline] private def runInOrderHoles (k : Nat) : String :=
  let u1 := inOrderHoles (mkStoreView k true) (some (k + 2)) (k + 10) (k + 30)
  let v1 := mkStoreView k true
  let hs1 := holdStoreView v1
  let r1 := inOrderHoles v1 (some (k + 2)) (k + 10) (k + 30)
  let u2 := inOrderHoles (mkStoreView k false) none (k + 10) (k + 30)
  let v2 := mkStoreView k false
  let hs2 := holdStoreView v2
  let r2 := inOrderHoles v2 none (k + 10) (k + 30)
  observePair (u1, u2) (r1, r2) (hs1 ++ hs2)

@[noinline] private def runDecideRandom (k : Nat) : String :=
  let u := decideRandom (mkStoreView k true)
  let v := mkStoreView k true
  let hs := holdStoreView v
  let r := decideRandom v
  observePair u r hs

@[noinline] private def runDecideInOrder (k : Nat) : String :=
  let u1 := decideInOrder (mkStoreView k true)
  let v1 := mkStoreView k true
  let hs1 := holdStoreView v1
  let r1 := decideInOrder v1
  let u2 := decideInOrder (mkStoreView k false)
  let v2 := mkStoreView k false
  let hs2 := holdStoreView v2
  let r2 := decideInOrder v2
  observePair (u1, u2) (r1, r2) (hs1 ++ hs2)

@[noinline] private def runDecideUpper (k : Nat) : String :=
  let u := decideUpper (mkStoreView k true)
  let v := mkStoreView k true
  let hs := holdStoreView v
  let r := decideUpper v
  observePair u r hs

@[noinline] private def runDecideFill (k : Nat) : String :=
  let u1 := decideFill (mkFillView k true)
  let v1 := mkFillView k true
  let hs1 := holdFillView v1
  let r1 := decideFill v1
  let u2 := decideFill (mkFillView k false)
  let v2 := mkFillView k false
  let hs2 := holdFillView v2
  let r2 := decideFill v2
  observePair (u1, u2) (r1, r2) (hs1 ++ hs2)

@[noinline] private def runDecideClear (k : Nat) : String :=
  let u1 := decideClear (mkClearView k) 0
  let v1 := mkClearView k
  let hs1 := holdClearView v1
  let r1 := decideClear v1 0
  let u2 := decideClear (mkClearView k) (k + 3)
  let v2 := mkClearView k
  let hs2 := holdClearView v2
  let r2 := decideClear v2 (k + 3)
  observePair (u1, u2) (r1, r2) (hs1 ++ hs2)

@[noinline] private def runDecideRetag (k : Nat) : String :=
  let mkSingle (m : Nat) : StoreView :=
    { anchor := some (m + 1), newest := some (m + 20), lowestAboveAnchor := none, lowestAboveBatch := none,
      threads := [], items := [mkItem m 10 3 true] }
  let u := decideRetag (mkSingle k) (mkSpaces k)
  let v := mkSingle k
  let sp := mkSpaces k
  let hs := holdStoreView v ++ holdList sp
  let r := decideRetag v sp
  observePair u r hs

@[noinline] private def runDecideSentInPlace (k : Nat) : String :=
  let mkSingle (m : Nat) : StoreView :=
    { anchor := some (m + 1), newest := some (m + 20), lowestAboveAnchor := none, lowestAboveBatch := none,
      threads := [], items := [mkItem m 10 3 false] }
  let u1 := decideSentInPlace (mkSingle k) false
  let v1 := mkSingle k
  let hs1 := holdStoreView v1
  let r1 := decideSentInPlace v1 false
  let u2 := decideSentInPlace (mkSingle k) true
  let v2 := mkSingle k
  let hs2 := holdStoreView v2
  let r2 := decideSentInPlace v2 true
  observePair (u1, u2) (r1, r2) (hs1 ++ hs2)

@[noinline] private def mkFillCommitView (k : Nat) (reconciles : Bool) : FillCommitView :=
  { gapMoved := false,
    invalidated := true,
    shapeOk := true,
    filled := (k + 1, if reconciles then k + 100 else History.topId),
    reconciles := reconciles,
    cands := some [k + 10, k + 20, k + 30],
    batch := [k + 10, k + 20, k + 30],
    confirmed := true,
    answer := [k + 10, k + 20, k + 30],
    next := k + 200,
    sp := ⟨0, 0, 0⟩,
    page := [k + 10, k + 20, k + 30],
    gone := [k + 15, k + 25],
    newestAtSend := k + 5,
    reopened := [k + 12, k + 22, k + 32] }

private def holdFillCommitView (v : FillCommitView) : Array Held :=
  #[hold v, hold v.sp, hold v.filled] ++ holdList v.batch ++ holdList v.answer ++ holdList v.page ++
    holdList v.gone ++ holdList v.reopened

@[noinline] private def runWritesFill (k : Nat) : String :=
  let uTop := topSteps (mkFillCommitView k false)
  let vTop := mkFillCommitView k false
  let hsTop := holdFillCommitView vTop
  let rTop := topSteps vTop
  let uReh := reholeSteps (mkFillCommitView k true) (k + 10, k + 50)
  let vReh := mkFillCommitView k true
  let hsReh := holdFillCommitView vReh
  let rReh := reholeSteps vReh (k + 10, k + 50)
  let mkClose (m : Nat) : CloseView :=
    { proven := m + 80, keptHoles := [(m + 35, m + 40), (m + 50, m + 55), (m + 60, m + 65)] }
  let uCls := expandClose (mkClose k) ⟨k + 3, 0, 0⟩ [k + 10, k + 20, k + 30] (k + 10, k + 70) (k + 5) true
  let vCls := mkClose k
  let ans := [k + 10, k + 20, k + 30]
  let hsCls := #[hold vCls] ++ holdList vCls.keptHoles ++ holdList ans
  let rCls := expandClose vCls ⟨k + 3, 0, 0⟩ ans (k + 10, k + 70) (k + 5) true
  let mkRaise (m : Nat) : RaiseView :=
    { anchor := some (m + 5), passed := [(m + 10, m + 20), (m + 30, m + 40), (m + 50, m + 60)] }
  let uRai := expandRaise (mkRaise k) (k + 70)
  let vRai := mkRaise k
  let hsRai := #[hold vRai] ++ holdList vRai.passed
  let rRai := expandRaise vRai (k + 70)
  observePair (uTop, uReh, uCls, uRai) (rTop, rReh, rCls, rRai) (hsTop ++ hsReh ++ hsCls ++ hsRai)

@[noinline] private def mkWriteSteps (k : Nat) : List WriteStep :=
  [.call (.storeUpper [k + 1, k + 2]),
   .call (.raiseMark (k + 3) [(k + 1, k + 5), (k + 6, k + 9)] (k + 10)),
   .closeFill ⟨k + 3, 0, 0⟩ [k + 1, k + 2] (k + 1, k + 20) (k + 1) true,
   .raiseOverMainHoles (k + 30)]

@[noinline] private def runWritesHost (k : Nat) : String :=
  let u1 := Outcome.ofOutcome (.applied (mkWriteSteps k))
  let s1 := mkWriteSteps k
  let o1 : FillOutcome := .applied s1
  let hs1 := #[hold o1] ++ holdList s1
  let r1 := Outcome.ofOutcome o1
  let u2 := Outcome.ofOutcome (.stale (mkWriteSteps k))
  let s2 := mkWriteSteps k
  let o2 : FillOutcome := .stale s2
  let hs2 := #[hold o2] ++ holdList s2
  let r2 := Outcome.ofOutcome o2
  let mkCalls (m : Nat) : Array Call :=
    #[.setAnchor (m + 1), .addHoleEverywhere (m + 2) (m + 5), .deleteIds [m + 3, m + 4], .dropAnchor]
  let rcU : ResetCalls :=
    { holes := mkCalls k, tops := mkCalls (k + 1), tail := mkCalls (k + 2), anchor := mkCalls (k + 3), close := mkCalls (k + 4) }
  let rcUstr := reprStr rcU
  let rcR : ResetCalls :=
    { holes := mkCalls k, tops := mkCalls (k + 1), tail := mkCalls (k + 2), anchor := mkCalls (k + 3), close := mkCalls (k + 4) }
  let hs3 := #[hold rcR, hold rcR.holes, hold rcR.tops, hold rcR.tail, hold rcR.anchor, hold rcR.close]
  let rcRstr := reprStr rcR
  observePair (u1, u2, rcUstr) (r1, r2, rcRstr) (hs1 ++ hs2 ++ hs3)

@[noinline] private def runWritesPrev (k : Nat) : String :=
  let mkTags (m : Nat) : List Nat := [m + 1, m + 2, m + 3, m + 4]
  let u := topicReset (mkTags k) (k + 5) (k + 2)
  let ts := mkTags k
  let hs := holdList ts
  let r := topicReset ts (k + 5) (k + 2)
  observePair u r hs

@[noinline] private def runSmoke (k : Nat) : String :=
  let mkArr (m : Nat) : Array Nat := #[m + 1, m + 2, m + 3, m + 4]
  let u := describeAll (mkArr k)
  let a := mkArr k
  let hs := #[hold a]
  let r := describeAll a
  observePair u r hs

private def dispatch (arg : String) : Option String := do
  match arg.splitOn ":" with
  | [name, ks] =>
    let k ← ks.toNat?
    match name with
    | "otherSpaces" => some (runItemOtherSpaces k)
    | "r2" => some (runItemR2 k)
    | "threadOccurrences" => some (runItemThreadOccurrences k)
    | "inOrderHoles" => some (runInOrderHoles k)
    | "decideRandom" => some (runDecideRandom k)
    | "decideInOrder" => some (runDecideInOrder k)
    | "decideUpper" => some (runDecideUpper k)
    | "decideFill" => some (runDecideFill k)
    | "decideClear" => some (runDecideClear k)
    | "decideRetag" => some (runDecideRetag k)
    | "decideSentInPlace" => some (runDecideSentInPlace k)
    | "writesFill" => some (runWritesFill k)
    | "writesHost" => some (runWritesHost k)
    | "writesPrev" => some (runWritesPrev k)
    | "smoke" => some (runSmoke k)
    | _ => none
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some out := dispatch arg | throw (IO.userError arg)
    IO.println out

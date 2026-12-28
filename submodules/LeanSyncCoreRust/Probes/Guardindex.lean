import Lean
import Model.HoleStoreRun
import SyncCore.Index.Host
import SyncCore.Writes.Fill
import SyncCore.Writes.Prev
import SyncCore.Writes.Reset
import SyncCore.Writes.Top

open Lean SyncCore.Index SyncCore.Writes Model

deriving instance FromJson, ToJson for SyncCore.Index.Space
deriving instance FromJson for Item, ThreadMark, StoreView, FillView, AnchorView, MarkView, StartView, ClearView
deriving instance FromJson for TopView, TopArgs, FillCommitView, CloseView, RaiseView, ResetView, ResetArgs, PrevView
deriving instance FromJson for HoleMsg, HoleRunConfig, HoleOp
deriving instance ToJson for Prim, L1Call, WriteStep, FillOutcome

def atArg [FromJson α] (args : Array Json) (index : Nat) : Except String α := do
  let some arg := args[index]? | throw s!"Missing argument {index}"
  fromJson? arg

def observe (input : String) : Except String Json := do
  let args ← (← Json.parse input).getArr?
  let arg {α : Type} [FromJson α] (i : Nat) : Except String α := atArg args i
  match (← arg 0 : String) with
  | "random" => return toJson (decideRandom (← arg 1))
  | "inOrder" => return toJson (decideInOrder (← arg 1))
  | "upper" => return toJson (decideUpper (← arg 1))
  | "fill" => return toJson (decideFill (← arg 1))
  | "raise" => return toJson (decideRaise (← arg 1))
  | "anchor" => return toJson (decideAnchor (← arg 1) (← arg 2))
  | "mark" => return toJson (decideMark (← arg 1) (← arg 2) (← arg 3))
  | "addHole" => return toJson (decideAddHole (← arg 1) (← arg 2) (← arg 3))
  | "closeRange" => return toJson (decideCloseRange (← arg 1) (← arg 2) (← arg 3))
  | "addHoleEverywhere" => return toJson (decideAddHoleEverywhere (← arg 1) (← arg 2) (← arg 3))
  | "historyStart" => return toJson (decideHistoryStart (← arg 1) (← arg 2) (← arg 3))
  | "retag" => return toJson (decideRetag (← arg 1) (← arg 2))
  | "sentInPlace" => return toJson (decideSentInPlace (← arg 1) (← arg 2))
  | "clearTo" => return toJson (decideClearTo (← arg 1) (← arg 2))
  | "clear" => return toJson (decideClear (← arg 1) (← arg 2))
  | "dialogTop" => return toJson (writeDialogTop (← arg 1) (← arg 2))
  | "writeFill" => return toJson (writeFill (← arg 1) (← arg 2))
  | "appliedSteps" => return toJson (appliedSteps (← arg 1) (← arg 2))
  | "keptWindow" => return toJson (keptWindow (← arg 1) (← arg 2) (← arg 3) (← arg 4))
  | "expandClose" => return toJson (expandClose (← arg 1) (← arg 2) (← arg 3) (← arg 4) (← arg 5) (← arg 6))
  | "expandRaise" => return toJson (expandRaise (← arg 1) (← arg 2))
  | "reset" => return toJson (writeResetChat (← arg 1) (← arg 2)).all
  | "prev" => return toJson (writePreviousState (← arg 1) (← arg 2))
  | "topicReset" => return toJson (topicReset (← arg 1) (← arg 2) (← arg 3))
  | "threadClose" => return toJson (writeThreadClose (← arg 1) (← arg 2) (← arg 3) (← arg 4))
  | "holeStore" => return toJson (holeStoreRun (← arg 1) (← arg 2) (← arg 3))
  | name => throw s!"Unknown index or write operation: {name}"

def main (args : List String) : IO Unit :=
  for arg in args do
    match observe arg with
    | .ok observation => IO.println observation.compress
    | .error message => throw (IO.userError message)

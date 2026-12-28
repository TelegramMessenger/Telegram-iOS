import Lean
import SyncCore.Counters.Step

open Lean SyncCore SyncCore.Counters

deriving instance FromJson, ToJson for Token, RequestError, Kind, Key
deriving instance FromJson, ToJson for Answer, CommitResult, Input
deriving instance ToJson for Want, Slot, Stage, Request, Plan, Effect, Op, Waiting, State, Stepped

private structure Script where
  retain : Bool
  inputs : List (Input Nat)
  deriving FromJson

@[noinline, nospecialize]
private def step (state : State) (input : Input Nat) : Stepped Nat :=
  state.step input

private def observe (script : Script) : Json := Id.run do
  let mut state := initial
  let mut retained : Array State := #[]
  let mut retainedInputs : Array (Input Nat) := #[]
  let mut frames : Array Json := #[]
  for input in script.inputs do
    if script.retain then
      retained := retained.push state
      retainedInputs := retainedInputs.push input
    let after := step state input
    frames := frames.push (toJson after)
    state := after.state
  return Json.mkObj [("frames", Json.arr frames), ("retained", toJson retained),
    ("retainedInputs", toJson retainedInputs)]

def main (args : List String) : IO Unit :=
  for raw in args do
    match Json.parse raw >>= fromJson? with
    | .ok script => IO.println (observe script).compress
    | .error reason => throw (IO.userError reason)

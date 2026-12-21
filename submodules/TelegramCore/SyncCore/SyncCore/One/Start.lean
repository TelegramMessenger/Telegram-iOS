import SyncCore.One.Boundary

/-!
Nothing but the account before the first state (phase B, Task 4; M8a): until the host knows a state is stored, only
the account and the priority machines run. A channel push is dropped (the getDifference after the first state names
the channels that moved); every other input is kept, in order, and the first kept one asks the host to read the store.
Once a state is stored the kept inputs are given, one at a time, each when the inbox is empty: today's host enqueued
them one by one outside a drain, so each ran with what it caused before the next (Task 4's ruling).
-/

namespace SyncCore.One

/-- What an input posted before the start does. -/
inductive BeforeStart where
  | runs
  | dropped
  | kept
  deriving DecidableEq, Repr

def beforeStartOf : Sync.Input H → BeforeStart
  | .account _ => .runs
  | .priority _ => .runs
  | .channels (.pushed _ _) => .dropped
  | _ => .kept

/-- `p` kept for the start; the first asks the host to read the store. -/
def State.keep (s : State H) (p : Posted H) : Stepped H :=
  let asks := !s.glue.startReadAsked
  { state := { s with glue := { s.glue with beforeStart := s.glue.beforeStart ++ [p], startReadAsked := true } },
    effects := if asks then #[.readStoredStateForStart] else #[] }

/-- A kept input given at the start: a chat-list want of a hole a reset's write removed is not. -/
def givenAtStart (holes : Option (Array ChatList.Hole)) (p : Posted H) : Bool :=
  match holes, p.input with
  | some holes, .chatList (.wanted hole) => holes.contains hole
  | _, _ => true

/-- The next input to run: the inbox's head, else, once started, the first kept one, else the first paced one
(`Glue.paced`). -/
def State.next (s : State H) : Option (Posted H) :=
  match s.glue.pending with
  | p :: _ => some p
  | [] =>
    if !s.glue.started then none
    else
      match s.glue.beforeStart with
      | p :: _ => some p
      | [] => s.glue.paced.head?

/-- `s` without `next`. -/
def State.dropNext (s : State H) : State H :=
  match s.glue.pending with
  | _ :: rest => { s with glue := { s.glue with pending := rest } }
  | [] =>
    match s.glue.beforeStart with
    | _ :: rest => { s with glue := { s.glue with beforeStart := rest } }
    | [] => { s with glue := { s.glue with paced := s.glue.paced.drop 1 } }

def State.hasNext (s : State H) : Bool := s.next.isSome

def State.moreIf (s : State H) : Array (Effect H) := if s.hasNext then #[.more] else #[]

/-- The store was read: with a state and not yet started, the others start. -/
def State.onStoredStateRead (s : State H) (hasState : Bool) (holes : Option (Array ChatList.Hole)) : Stepped H :=
  if hasState && !s.glue.started then
    let s := { s with glue := { s.glue with started := true,
                                            beforeStart := s.glue.beforeStart.filter (givenAtStart holes) } }
    { state := s, effects := s.moreIf }
  else { state := s, effects := #[] }

end SyncCore.One

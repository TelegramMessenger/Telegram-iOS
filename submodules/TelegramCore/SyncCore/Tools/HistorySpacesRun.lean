import Tools.HistorySessions

/-! Phase C4i, Task 0: exactness per viewed space on the standalone history world, natively (`world-main FIRST LAST
historySpaces [STEPS] [MUTANT]`). Each seed runs the history tests' random session (`randomStep`, over
`HistoryWorldTests.sessionViews`) on a world whose messages also lie in the tags 4 (music) and 1024 (pinned),
then launches the core, views every space of both chats and quiesces (`quiescentChoice?`: the machine's moves, every
view's fill and every validated view's revalidation). Each viewed space is then judged exact (`exactIn`): no hole in it,
no unverified id of it stored, every server id of it stored, every stored id of it the server's or a history-clear top.
Views are counted apart by `Space.validated` (since C4j every tag but live locations', so the session's tags 1 and 2
too: before it their views alone ended inexact, C4i's open issue). Mutants: `noThreadValidation` (a revalidation of a thread's own space
settles nothing: its want is never fed) and `dropTagId` (a fill that leaves out an id of a tag space: the quiesced
store loses its lowest server id of tag 4). -/

open SyncCore SyncCore.History Model Tools.HistorySessions

namespace Tools.HistorySpacesRun

/-- The session's spaces with the validated tags too: each message keeps `sessionSpaces`' thread and tags, an odd id
also tag 4, a multiple of 3 also tag 1024. -/
def runSpaces : List (Nat × MsgSpaces) :=
  (List.range 90).filterMap fun i =>
    let base := (sessionSpaces.lookup i).getD {}
    let tags := base.tags ++ (if i % 2 == 1 then [4] else []) ++ (if i % 3 == 0 then [1024] else [])
    let ms : MsgSpaces := { base with tags }
    if ms == ({} : MsgSpaces) then none else some (i, ms)

/-- Every space a run views at the end: the session's, and the two validated tags. -/
def runViews : List Space := sessionViews ++ [(none, 4), (none, 1024)]

/-- The four parts of exactness of a view of `sp` in `peer`'s chat that fail: a hole, an unverified id, a server id
missing, a stored id the server lacks but a history-clear top. -/
def inexactParts (w : HistoryWorld) (peer : Nat) (sp : Space) : List Nat :=
  match w.chat? peer with
  | none => [0, 0, 0, 0]
  | some c =>
    let s := w.store peer
    let inSp (i : Nat) : Bool := sp == Space.main || (w.spacesOf i).contains sp
    let storedIn := s.stored.filter inSp
    let serverIn := c.server.filter inSp
    [(s.holesIn sp).length, (storedIn.filter s.unverified.contains).length,
     (serverIn.filter fun i => !s.stored.contains i).length,
     (storedIn.filter fun i => !c.server.contains i && !w.cleared.contains (peer, i)).length]

/-- A quiescent move as `quiescentChoice?`, but with the `noThreadValidation` mutant a thread's own space is never
revalidated. -/
def choice? (mutant : String) (w : HistoryWorld) : Option HChoice :=
  let validates := w.viewing.filter fun v => !(mutant == "noThreadValidation" && v.2.1.isSome && v.2.2 == 0)
  -- A revalidation want whose batch no view asks any more is withdrawn first (the host's `unwanted .validation`): the
  -- machine would otherwise ask it again after every commit.
  let stale := match w.validations.head? with
    | some e => !w.viewing.any fun v => w.validationEntryIn v.1 v.2 == some e
    | none => false
  let candidates := (if stale then [HChoice.unvalidate] else []) ++ [HChoice.unwant, HChoice.unlink] ++ w.chats.map (HChoice.deliverOwed ·.peer 0) ++
    w.viewing.map (fun v => HChoice.want v.1 v.2) ++ validates.map (fun v => HChoice.validate v.1 v.2) ++
    (List.range w.inbox.length).map .deliver ++
    (List.range w.effects.length).map .perform ++ (List.range w.requests.length).map .answer ++
    (List.range w.confirms.length).map .confirmAnswer ++ (List.range w.timers.length).map .fire
  candidates.find? fun c => (w.next c).isSome

def quiesceWith (mutant : String) : Nat → HistoryWorld → HistoryWorld × Bool
  | 0, w => (w, false)
  | n + 1, w =>
    match choice? mutant w with
    | some c => quiesceWith mutant n ((w.next c).getD w)
    | none => (w, true)

/-- The `dropTagId` mutant: the store of each chat loses its lowest stored server id of tag 4. -/
def dropTagId (w : HistoryWorld) : HistoryWorld :=
  w.chats.foldl (fun w c =>
    let s := w.store c.peer
    match (s.stored.filter fun i => c.server.contains i && (w.spacesOf i).contains ((none, 4) : Space)).head? with
    | some i => w.setStore c.peer (s.deleteId i)
    | none => w) w

structure Result where
  /-- Per view kind (validated, other): views judged, views inexact. -/
  validated : Nat × Nat := (0, 0)
  other : Nat × Nat := (0, 0)
  /-- Inexact views' failing parts (hole, unverified, missing, extra), validated and other. -/
  partsValidated : List Nat := [0, 0, 0, 0]
  partsOther : List Nat := [0, 0, 0, 0]
  /-- The other views' inexact spaces, by space. -/
  otherSpaces : List Space := []
  quiesced : Bool := true
  deriving Repr

def addParts (a b : List Nat) : List Nat := (a.zip b).map fun x => x.1 + (if x.2 == 0 then 0 else 1)

/-- One seed from `w0`: `steps` random steps of the session, then every space of both chats viewed and quiescence. -/
def runSeed (w0 : HistoryWorld) (seed steps : Nat) (mutant : String) (viewed : List Space) : Result := Id.run do
  let mut w : HViewWorld := { h := { w0 with viewing := [] } }
  let mut r : Rng := { state := seed.toUInt64 }
  for _ in [0:steps] do
    let (w', r', _) := randomStep w r
    w := w'
    r := r'
  let h := if w.h.core.isNone then w.h.launched else w.h
  let views := [1, 2].flatMap fun p => viewed.map fun sp => (p, sp)
  let (q, quiesced) := quiesceWith mutant 6000 { h with viewing := views }
  let q := if mutant == "dropTagId" then dropTagId q else q
  let mut res : Result := { quiesced }
  for (p, sp) in views do
    let parts := inexactParts q p sp
    let bad := parts.any (· != 0)
    if sp.validated then
      res := { res with validated := (res.validated.1 + 1, res.validated.2 + (if bad then 1 else 0)),
                        partsValidated := addParts res.partsValidated parts }
    else
      res := { res with other := (res.other.1 + 1, res.other.2 + (if bad then 1 else 0)),
                        partsOther := addParts res.partsOther parts,
                        otherSpaces := if bad && !res.otherSpaces.contains sp then res.otherSpaces ++ [sp] else res.otherSpaces }
  return res

/-- The starts: the session's (`start`), both chats filled (`filledStart`), and an empty channel (`emptyChannelStart`),
each with `runSpaces`. -/
def filledRunStart : HistoryWorld :=
  let views := [1, 2].flatMap fun p => runViews.map fun sp => ((p, sp) : Nat × Space)
  let filled := quiesce 2000 { start with spaces := runSpaces, viewing := views }
  { filled with viewing := [] }

def starts : List (String × HistoryWorld) :=
  [("start", { start with spaces := runSpaces }), ("filled", filledRunStart),
   ("emptyChannel", { emptyChannelStart with spaces := runSpaces })]

/-- The view sets of a run's end: every space at once, then each space alone. -/
def viewSets : List (String × List Space) :=
  ("all", runViews) :: runViews.map fun sp => (s!"{repr sp}", [sp])

def main (first last steps : Nat) (mutant : String) : IO UInt32 := do
  let mut failed := 0
  for (name, w0) in starts do
    for (vname, viewed) in viewSets do
      let mut tot : Result := {}
      let mut firstOther : Option Nat := none
      let mut firstValidated : Option Nat := none
      let mut unquiesced := 0
      for seed in [first:last + 1] do
        let s := runSeed w0 seed steps mutant viewed
        if !s.quiesced then unquiesced := unquiesced + 1
        if s.other.2 > 0 && firstOther.isNone then firstOther := some seed
        if s.validated.2 > 0 && firstValidated.isNone then firstValidated := some seed
        if s.validated.2 > 0 || !s.quiesced then failed := failed + 1
        tot := { tot with
          validated := (tot.validated.1 + s.validated.1, tot.validated.2 + s.validated.2),
          other := (tot.other.1 + s.other.1, tot.other.2 + s.other.2),
          partsValidated := (tot.partsValidated.zip s.partsValidated).map (fun x => x.1 + x.2),
          partsOther := (tot.partsOther.zip s.partsOther).map (fun x => x.1 + x.2) }
      IO.println s!"WORLD historySpaces {name} viewed={vname} mutant={mutant} seeds {first}-{last}: validated views {tot.validated.1}, inexact {tot.validated.2} {tot.partsValidated} first seed {firstValidated}; other views {tot.other.1}, inexact {tot.other.2} {tot.partsOther} first seed {firstOther}; not quiesced {unquiesced}"
  return if failed == 0 then 0 else 1

end Tools.HistorySpacesRun


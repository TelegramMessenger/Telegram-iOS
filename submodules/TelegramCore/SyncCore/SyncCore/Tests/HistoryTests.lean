import SyncCore.History.Step

/-! The history machine's rows (M5 Task 1): `getHistory`'s bounds, what an answer closes, the confirmation's plan, and
one fill per key, the pause, the preloader's slots, the sources' priority and preemption, backoff, cancel and the
confirmation. -/

namespace SyncCore.History.Tests

open SyncCore SyncCore.History

def k (peer : Nat) (space : Nat := 0) : Key := { peer, thread := none, space }
def up (peer start finish : Nat) : Entry := { key := k peer, direction := .range start finish, count := 100 }
def around (peer anchor : Nat) (shape : Shape := {}) : Entry :=
  { key := k peer, direction := .around anchor, count := 100, shape }

def go (s : State Nat) (i : Input Nat) : Stepped Nat := s.step i

def sends (st : Stepped Nat) : List Nat :=
  st.effects.toList.filterMap fun e => match e with
    | .send _ e _ => some e.key.peer
    | _ => none

-- getHistory's bounds: max_id is exclusive, so an upward range asks up to end + 1 (H-e).
#guard bounds (.range 10 20) 100 = { offsetId := 9, addOffset := -100, limit := 100, maxId := 21, minId := 9, lo := 10, hi := 20 }
-- A downward range to 1 asks from min_id 0.
#guard bounds (.range 50 1) 100 = { offsetId := 51, addOffset := 0, limit := 100, maxId := 51, minId := 0, lo := 1, hi := 50 }
-- Around: half the limit newer, min_id 0, the whole history as the empty answer's range.
#guard bounds (.around 40) 100 = { offsetId := 40, addOffset := -50, limit := 100, maxId := int32Max, minId := 0, lo := 1, hi := topId }
-- The limit is at most 100.
#guard (bounds (.around 40) 150).limit = 100
-- A range to the open top closes up to Int32.max - 1.
#guard (bounds (.range 5 int32Max) 100).hi = topId

-- An empty answer closes the request's whole range.
#guard closedBy (up 1 10 20) (bounds (.range 10 20) 100) [] none none false = (10, 20)
-- A range closes from its start to the farthest id returned.
#guard closedBy (up 1 10 20) (bounds (.range 10 20) 100) [12, 15] none none false = (10, 15)
#guard closedBy { key := k 1, direction := .range 50 1, count := 100 } (bounds (.range 50 1) 100) [30, 40] none none false = (30, 50)
-- Around without the inference: the fetched span with the anchor.
#guard closedBy (around 1 40) (bounds (.around 40) 100) [35, 45] none none false = (35, 45)
-- aroundHoleFillRange: the whole history when the server's count is what came back.
#guard closedBy (around 1 40 { aroundInfers := true }) (bounds (.around 40) 100) [35, 45] (some 2) none false = (1, topId)
-- An occupied range (M5b, T-2: a thread the server reported comments for): an empty page closes nothing; a sparse
-- around page still closes the whole range.
#guard closedBy { key := k 1, direction := .range 50 1, count := 100, shape := { occupied := true } } (bounds (.range 50 1) 100) [] none none false = (51, 50)
#guard closedBy (around 1 40 { sparseAround := true }) (bounds (.around 40) 100) [41] none none false = (1, topId)
#guard closedBy (around 1 40 { sparseAround := true, occupied := true }) (bounds (.around 40) 100) [41] none none false = (1, topId)
-- ... up to the top when the newer ids returned are one fewer than the anchor's position.
#guard closedBy (around 1 40 { aroundInfers := true }) (bounds (.around 40) 100) [35, 40, 45] none (some 2) false = (35, topId)
-- ... and only the span when the answer is inexact.
#guard closedBy (around 1 40 { aroundInfers := true }) (bounds (.around 40) 100) [35, 45] (some 2) none true = (35, 45)
-- A sparse kind's around answer of at most count/2 - 1 closes everything.
#guard closedBy (around 1 40 { sparseAround := true }) (bounds (.around 40) 100) [35, 45, 47] none none false = (1, topId)
-- Live location closes everything.
#guard closedBy (around 1 40 { implicit := true }) (bounds (.around 40) 100) [35] none none false = (1, topId)

-- The confirmation asks the candidates nearest the edge and closes just before the nearest one left over.
#guard confirmPlan (.around 50) (1, 100) [48, 53, 10] 2 = ([48, 53], (11, 100))
#guard confirmPlan (.range 10 100) (10, 100) [12, 90] 1 = ([12], (10, 89))
-- A tie goes to the lower id.
#guard (confirmPlan (.around 50) (1, 100) [52, 48] 1).1 = [48]

-- A view's hole is filled: one request, its page commits, and the entry pauses 20 s.
#guard sends (go initial (.wanted .view (up 1 10 20))) = [1]
#guard
  let s := (go initial (.wanted .view (up 1 10 20))).state
  let a := go s (.answered ⟨0⟩ (.page 7 [12, 15] none none false))
  a.effects == #[.commit ⟨1⟩ { entry := up 1 10 20, content := some 7, closed := (10, 15), gone := [] }]
#guard
  let s := (go initial (.wanted .view (up 1 10 20))).state
  let s := (go s (.answered ⟨0⟩ (.page 7 [12] none none false))).state
  let c := go s (.committed ⟨1⟩ .applied)
  c.effects == #[.startTimer ⟨2⟩ pauseMillis]
-- A commit that raced a gap backs the fill off with the account's curve (200 ms), not the 20 s pause; a guarded one
-- pauses.
#guard
  let s := (go initial (.wanted .view (up 1 10 20))).state
  let s := (go s (.answered ⟨0⟩ (.page 7 [12] none none false))).state
  (go s (.committed ⟨1⟩ .raced)).effects == #[.startTimer ⟨2⟩ 200] &&
    (go s (.committed ⟨1⟩ .guarded)).effects == #[.startTimer ⟨2⟩ pauseMillis]
-- ... and its timer asks the hole again.
#guard
  let s := (go initial (.wanted .view (up 1 10 20))).state
  let s := (go s (.answered ⟨0⟩ (.page 7 [12] none none false))).state
  let s := (go s (.committed ⟨1⟩ .raced)).state
  sends (go s (.timerFired ⟨2⟩)) = [1]
-- A paused entry does not restart while its view still shows it; the pause's end restarts it.
#guard
  let s := (go initial (.wanted .view (up 1 10 20))).state
  let s := (go s (.answered ⟨0⟩ (.page 7 [12] none none false))).state
  let s := (go s (.committed ⟨1⟩ .applied)).state
  sends (go s (.wanted .preload (up 1 10 20))) = [] && sends (go s (.timerFired ⟨2⟩)) = [1]
-- A cleared history (`resetPeer`) ends its peer's pauses: the entry restarts at once; another peer's stays paused.
#guard
  let s := (go initial (.wanted .view (up 1 10 20))).state
  let s := (go s (.answered ⟨0⟩ (.page 7 [12] none none false))).state
  let s := (go s (.committed ⟨1⟩ .applied)).state
  sends (go s (.resetPeer 1)) = [1] && sends (go s (.resetPeer 2)) = []
-- A new opener want ends its own entry's pause (M-2): a reopen after a fill that closed nothing asks at once; a view's
-- want of the paused entry still waits, and the opener's want ends no other entry's pause.
#guard
  let s := (go initial (.wanted .opener (up 1 10 20))).state
  let s := (go s (.answered ⟨0⟩ (.page 7 [12] none none false))).state
  let s := (go s (.committed ⟨1⟩ .guarded)).state
  let s := (go s (.unwanted .opener (up 1 10 20))).state
  sends (go s (.wanted .opener (up 1 10 20))) = [1] && sends (go s (.wanted .view (up 1 10 20))) = []
#guard
  let s := (go initial (.wanted .view (up 1 10 20))).state
  let s := (go s (.answered ⟨0⟩ (.page 7 [12] none none false))).state
  let s := (go s (.committed ⟨1⟩ .applied)).state
  let s := (go s (.wanted .view (up 2 10 20))).state
  let s := (go s (.answered ⟨3⟩ (.page 7 [12] none none false))).state
  let s := (go s (.committed ⟨4⟩ .applied)).state
  sends (go s (.wanted .opener (up 1 10 20))) = [1]
-- ... and the ended pause's timer then fires into nothing.
#guard
  let s := (go initial (.wanted .view (up 1 10 20))).state
  let s := (go s (.answered ⟨0⟩ (.page 7 [12] none none false))).state
  let s := (go s (.committed ⟨1⟩ .applied)).state
  let s := (go s (.resetPeer 1)).state
  (go s (.timerFired ⟨2⟩)).effects == #[]
-- One fill per key: a second hole of a busy key waits.
#guard
  let s := (go initial (.wanted .view (up 1 10 20))).state
  sends (go s (.wanted .view (up 1 30 40))) = []
-- Other keys fill at once.
#guard
  let s := (go initial (.wanted .view (up 1 10 20))).state
  sends (go s (.wanted .view (up 2 30 40))) = [2]
-- The preloader runs at most three fills.
#guard
  let s := (go initial (.wanted .preload (up 1 1 2))).state
  let s := (go s (.wanted .preload (up 2 1 2))).state
  let s := (go s (.wanted .preload (up 3 1 2))).state
  sends (go s (.wanted .preload (up 4 1 2))) = [] && sends (go s (.wanted .view (up 4 1 2))) = [4]
-- A view's hole before the preloader's, on one key.
#guard
  let s : State Nat := { initial with wanted := [(.view, up 1 10 20), (.preload, up 1 30 40)] }
  (s.start.effects.toList.filterMap fun e => match e with | .send _ e _ => some e | _ => none) = [up 1 10 20]
-- A view's want stops a preload's or a thread context's fill on its key and starts at once (Review Focus 3); a thread
-- context's stops a preload's.
#guard
  let s := (go initial (.wanted .preload (up 1 30 40))).state
  (go s (.wanted .view (up 1 10 20))).effects == #[.cancel ⟨0⟩, .send ⟨1⟩ (up 1 10 20) (bounds (.range 10 20) 100)]
#guard
  let s := (go initial (.wanted .thread (up 1 30 40))).state
  (go s (.wanted .view (up 1 10 20))).effects == #[.cancel ⟨0⟩, .send ⟨1⟩ (up 1 10 20) (bounds (.range 10 20) 100)]
#guard
  let s := (go initial (.wanted .preload (up 1 30 40))).state
  (go s (.wanted .thread (up 1 10 20))).effects == #[.cancel ⟨0⟩, .send ⟨1⟩ (up 1 10 20) (bounds (.range 10 20) 100)]
-- ... not one of the very entry the view wants: it is the view's request already.
#guard
  let s := (go initial (.wanted .thread (up 1 10 20))).state
  (go s (.wanted .view (up 1 10 20))).effects == #[]
-- ... not a committing one: the view's waits for its commit.
#guard
  let s := (go initial (.wanted .preload (up 1 30 40))).state
  let s := (go s (.answered ⟨0⟩ (.page 7 [35] none none false))).state
  (go s (.wanted .view (up 1 10 20))).effects == #[]
-- ... and the stopped preload starts again once the view's fill ends.
#guard
  let s := (go initial (.wanted .preload (up 1 30 40))).state
  let s := (go s (.wanted .view (up 1 10 20))).state
  let s := (go s (.answered ⟨1⟩ (.page 7 [12] none none false))).state
  (go s (.committed ⟨2⟩ .applied)).effects ==
    #[.startTimer ⟨3⟩ pauseMillis, .send ⟨4⟩ (up 1 30 40) (bounds (.range 30 40) 100)]
-- M5b's sources: the thread opener's fill stops a view's on its key; a view's stops the shared-media list's and
-- revalidation's; revalidation stops nothing.
#guard
  let s := (go initial (.wanted .view (up 1 30 40))).state
  (go s (.wanted .opener (up 1 10 20))).effects == #[.cancel ⟨0⟩, .send ⟨1⟩ (up 1 10 20) (bounds (.range 10 20) 100)]
#guard
  let s := (go initial (.wanted .sparse (up 1 30 40))).state
  (go s (.wanted .view (up 1 10 20))).effects == #[.cancel ⟨0⟩, .send ⟨1⟩ (up 1 10 20) (bounds (.range 10 20) 100)]
#guard
  let s := (go initial (.wanted .validation (up 1 30 40))).state
  (go s (.wanted .view (up 1 10 20))).effects == #[.cancel ⟨0⟩, .send ⟨1⟩ (up 1 10 20) (bounds (.range 10 20) 100)]
#guard
  let s := (go initial (.wanted .view (up 1 30 40))).state
  (go s (.wanted .validation (up 1 10 20))).effects == #[]
-- A revalidation batch runs as a confirming fill: its candidates are read, then confirmed, then committed.
#guard
  let v : Entry := { key := k 1, direction := .range 20 10, count := 3, shape := { reconciles := true, validates := true } }
  let s := (go initial (.wanted .validation v)).state
  let a := go s (.answered ⟨0⟩ (.page 7 [12, 15] none none false))
  a.effects == #[.readCandidates ⟨1⟩ v (12, 20) [12, 15] (some 7)]
-- A transient failure backs off (the account's curve) and frees the key for its next hole.
#guard
  let s := (go initial (.wanted .view (up 1 10 20))).state
  let s := (go s (.wanted .view (up 1 30 40))).state
  let f := go s (.answered ⟨0⟩ (.failed .transient))
  f.effects == #[.startTimer ⟨1⟩ 200, .send ⟨2⟩ (up 1 30 40) (bounds (.range 30 40) 100)]
-- A definite error, and a request that cannot be built (H-a), end the fill: its entry pauses.
#guard (go (go initial (.wanted .view (up 1 10 20))).state (.answered ⟨0⟩ (.failed (.definite 400 "X")))).effects == #[.startTimer ⟨1⟩ pauseMillis]
#guard (go (go initial (.wanted .view (up 1 10 20))).state (.answered ⟨0⟩ .unavailable)).effects == #[.startTimer ⟨1⟩ pauseMillis]
-- A key nothing wants any more cancels its request (H-b).
#guard
  let s := (go initial (.wanted .view (up 1 10 20))).state
  (go s (.unwanted .view (up 1 10 20))).effects == #[.cancel ⟨0⟩]
-- ... unless another source still wants a hole of the key.
#guard
  let s := (go initial (.wanted .view (up 1 10 20))).state
  let s := (go s (.wanted .preload (up 1 30 40))).state
  (go s (.unwanted .view (up 1 10 20))).effects == #[]

-- A confirming kind reads its candidates; none left out commits at once.
#guard
  let s := (go initial (.wanted .view (around 1 40 { reconciles := true }))).state
  let a := go s (.answered ⟨0⟩ (.page 7 [35, 45] none none false))
  a.effects == #[.readCandidates ⟨1⟩ (around 1 40 { reconciles := true }) (35, 45) [35, 45] (some 7)]
#guard
  let s := (go initial (.wanted .view (around 1 40 { reconciles := true }))).state
  let s := (go s (.answered ⟨0⟩ (.page 7 [35, 45] none none false))).state
  (go s (.candidates ⟨1⟩ [])).effects == #[.commit ⟨2⟩ { entry := around 1 40 { reconciles := true }, content := some 7, closed := (35, 45), gone := [] }]
-- Candidates are confirmed; the confirmed-gone ones go with the commit.
#guard
  let s := (go initial (.wanted .view (around 1 40 { reconciles := true }))).state
  let s := (go s (.answered ⟨0⟩ (.page 7 [35, 45] none none false))).state
  let s := (go s (.candidates ⟨1⟩ [41])).state
  (go s (.confirmed ⟨2⟩ [41])).effects == #[.commit ⟨3⟩ { entry := around 1 40 { reconciles := true }, content := some 7, closed := (35, 45), gone := [41] }]
-- A failed confirmation closes nothing (H-c): a transient one backs off.
#guard
  let s := (go initial (.wanted .view (around 1 40 { reconciles := true }))).state
  let s := (go s (.answered ⟨0⟩ (.page 7 [35, 45] none none false))).state
  let s := (go s (.candidates ⟨1⟩ [41])).state
  (go s (.confirmFailed ⟨2⟩ .transient)).effects == #[.startTimer ⟨3⟩ 200]
-- An answer for a token the machine does not await does nothing.
#guard (go (go initial (.wanted .view (up 1 10 20))).state (.answered ⟨5⟩ .unavailable)).effects == #[]

end SyncCore.History.Tests

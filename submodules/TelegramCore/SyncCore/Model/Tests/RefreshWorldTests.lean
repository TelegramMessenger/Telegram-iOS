import Model.RefreshWorld

/-! The refresh world (launch sync time, Part 4a, Task 4): a signalled change whose push is lost is fetched after the
session reset the loss owes; a launch during a catch-up sends nothing until the release, which sends four; a failing
entry backs off and is fetched again until answered; a kill mid-fetch drops what is in flight and the launch fetches
again; a push during a fetch the server has answered fetches again after it (Review Focus 1); requests never answered
(Part 4e) free their slots as their leases fire, so the stall moves alone send every entry. Seeded random sessions
(the M3 world's moves, `dropOther` among them, with the refresh world's: server changes signalled or not, pushes, holds
and releases, refresh requests, failures) check after every step the invariants the proofs read (`RXWorld.invB`), and
quiesce to a world where the M3 world is synced and terminal and every trigger has been followed (`RxSynced`); seeded
sessions followed by stall moves only (`RxChoice.stalls`) check the invariants after every move and that every entry
due without a request when the stall began is requested. A failing `#guard` fails the build of `ModelLeanTests`. -/

open SyncCore Model

namespace Model.Tests.RefreshWorldTests

def base : RXWorld := { main := World.initial Shape.oneChat 1700000000 Limits.small {}, rx := RefreshWorld.start }

def go (w : RXWorld) : List RXChoice → RXWorld
  | [] => w
  | c :: cs => go ((w.next c).getD w) cs

def settle (w : RXWorld) : RXWorld := w.quiesce 2000

def sendsOf (w : RXWorld) : List Refresh.Entry := w.rx.effects.filterMap fun
  | .send _ e _ => some e
  | _ => none

def storedOf (w : RXWorld) (e : Refresh.Entry) : Nat := (w.rx.entry e).stored
def owedOf (w : RXWorld) (e : Refresh.Entry) : Option Nat := (w.rx.entry e).owed

def synced (w : RXWorld) : Bool :=
  w.main.syncedB && w.main.terminalB && RxSynced.b w.rx && w.rx.pushes.isEmpty && w.invB

/-- The index of the last send among the effects (each send is followed by its lease, Part 4e). -/
def lastSend (w : RXWorld) : Nat :=
  (((w.rx.effects.zipIdx).filter (·.1.isSend)).getLast?.map (·.2)).getD 0

/-- Fire the owed entry's timer, and deliver it. -/
def fireOwed (w : RXWorld) : RXWorld :=
  match w.owedTimer? with
  | some i => go w [.rx (.fire i), .rx (.deliver (w.rx.inbox.length))]
  | none => w

-- The launch: the machine starts with the app's core over a store with a state, every entry triggered; settled, every
-- entry is stored at the server's version.
def launched := settle (go base [.main .launch])
#guard synced launched
#guard Refresh.Entry.all.all fun e => owedOf launched e == none

-- pushLostThenReset: a signalled change of attach-menu bots, its push lost (`dropOther`, which owes the M3 world's
-- session reset): owed and not refreshed; the reset's delivery makes it due, with the other push-signalled entries (the
-- first four of them go out, cap 4), and it is fetched.
def lost := go launched [.rx (.serverChange .attachMenuBots true), .main (.dropOther 0)]
#guard owedOf lost .attachMenuBots == some 1 && storedOf lost .attachMenuBots == 0
#guard lost.rx.pushes == [] && lost.main.owedResets == 1 && !RxSynced.b lost.rx && lost.invB
def reset := go lost [.main .deliverReset]
#guard sendsOf reset == [.attachMenuBots, .recentReactions, .recentStatusEmoji, .notificationSounds] && reset.invB
#guard storedOf (settle reset) .attachMenuBots == 1 && synced (settle reset)
-- A change nothing signals is not owed: it reaches the store at the entry's next trigger.
def unsignalled := go launched [.rx (.serverChange .availableReactions false)]
#guard owedOf unsignalled .availableReactions == none && RxSynced.b unsignalled.rx

-- heldThenReleased: launched during a catch-up, nothing goes out; the release sends the first four of `Entry.all`.
def held := go base [.rx .hold, .main .launch]
#guard held.rx.effects == [] && held.rx.core.map (·.inFlight) == some 0 && held.invB
def released := go held [.rx .release]
#guard sendsOf released == [.appConfiguration, .termsOfService, .appUpdate, .promoData]
#guard synced (settle released)
-- A hold is fed only once the host performed the earlier sends; a trigger while held waits for the release.
#guard (released.next (.rx .hold)).isNone
def heldMid := go launched [.rx .hold, .rx (.refreshRequested .appConfiguration)]
#guard sendsOf heldMid == [] && owedOf heldMid .appConfiguration == some 0
#guard sendsOf (go heldMid [.rx .release]) == [.appConfiguration]

-- failTwiceThenAnswer: a failure backs off (200 ms, then 400 ms), the retry timer's firing triggers it again, and the
-- answer stores it.
def asked := go launched [.rx (.serverChange .appConfiguration false), .rx (.refreshRequested .appConfiguration)]
#guard sendsOf asked == [.appConfiguration] && owedOf asked .appConfiguration == some 1
def failedOnce := go asked [.rx (.perform (lastSend asked)), .rx (.fail (asked.rx.requests.length)),
  .rx (.deliver 0)]
#guard failedOnce.rx.effects.getLast? == some (.startTimer ⟨(failedOnce.rx.core.map (·.nextToken)).getD 0 - 1⟩ 200)
#guard failedOnce.rx.core.map (·.of .appConfiguration |>.failures) == some 1
def retried := fireOwed (go failedOnce [.rx (.perform (failedOnce.rx.effects.length - 1))])
#guard sendsOf retried == [.appConfiguration]
def failedTwice := go retried [.rx (.perform (lastSend retried)), .rx (.fail (retried.rx.requests.length - 1)),
  .rx (.deliver (retried.rx.inbox.length))]
#guard failedTwice.rx.effects.getLast?.map (fun | .startTimer _ ms => ms | _ => 0) == some 400
def answered := settle failedTwice
#guard storedOf answered .appConfiguration == 1 && synced answered
#guard answered.rx.core.map (·.of .appConfiguration |>.failures) == some 0

-- killMidFetch: a kill drops the request and its answer before the host stored it; the launch fetches again.
def killed := go base [.rx (.serverChange .availableReactions false), .main .launch, .rx (.perform 0), .rx (.answer 0),
  .main .kill]
#guard killed.rx.core == none && killed.rx.requests == [] && killed.rx.inbox == [] && killed.invB
#guard storedOf killed .availableReactions == 0 && owedOf killed .availableReactions == some 1
#guard storedOf (settle killed) .availableReactions == 1 && synced (settle killed)

-- A push during a fetch the server has already answered (Review Focus 1): the answer stores the older version, the
-- entry stays owed, and the machine fetches it again after the answer.
def racing := go launched [.rx (.serverChange .attachMenuBots true), .rx (.deliverPush 0), .rx (.perform 0),
  .rx (.answer 0), .rx (.serverChange .attachMenuBots true), .rx (.deliverPush 0)]
#guard racing.rx.inbox.length == 1 && owedOf racing .attachMenuBots == some 2 && racing.invB
def raced := go racing [.rx (.deliver 0)]
#guard storedOf raced .attachMenuBots == 1 && owedOf raced .attachMenuBots == some 2 && sendsOf raced == [.attachMenuBots]
#guard storedOf (settle raced) .attachMenuBots == 2 && synced (settle raced)

-- Every send is followed by its lease, a timer under the send's own token (Part 4e).
#guard asked.rx.effects.getLast? == (asked.rx.core.map fun s => .startTimer ⟨s.nextToken - 1⟩ Refresh.leaseMillis)

/-- The next stall move (`RxChoice.stalls`): the release while held, an effect performed, a timer fired, a fired timer
taken. -/
def stallChoice? (w : RXWorld) : Option RxChoice :=
  if w.rx.held then some .release
  else if !w.rx.effects.isEmpty then some (.perform 0)
  else if !w.rx.timers.isEmpty then some (.fire 0)
  else (w.rx.inbox.findIdx? fun | .timerFired _ => true | _ => false).map .deliver

/-- Stall moves until none is left (at most `fuel`): the world, and whether every move was a stall move after which
`invB` held. -/
def stallDrain : Nat → RXWorld → RXWorld × Bool
  | 0, w => (w, true)
  | fuel + 1, w =>
    match stallChoice? w with
    | some c =>
      match w.next (.rx c) with
      | some w' =>
        let rest := stallDrain fuel w'
        (rest.1, c.stalls w.rx && w'.invB && rest.2)
      | none => (w, false)
    | none => (w, true)

-- neverAnswered (Part 4e): launched unheld, no request is ever answered or fails; the stall moves alone (each send and
-- lease performed, each lease fired and taken) send every entry once, in `Entry.all`'s order: every lease that fires
-- frees its request's slot for the next due entry. Every request stays in flight, outside the cap.
def neverAnsweredRun := stallDrain 1000 (go base [.main .launch])
def neverAnswered := neverAnsweredRun.1
#guard neverAnsweredRun.2
#guard neverAnswered.rx.requests.map (·.2) == Refresh.Entry.all
#guard neverAnswered.rx.core.map (fun s => (s.inFlight, s.active)) == some (50, 0)
#guard neverAnswered.rx.inbox == [] && neverAnswered.rx.timers == [] && neverAnswered.invB
-- A lease that fires while held expires its request, and nothing goes until the release, which sends the fifth.
def fourOut := go released ((List.range 8).map fun _ => .rx (.perform 0))
#guard fourOut.rx.requests.length == 4 && fourOut.rx.timers.length == 4 && fourOut.rx.effects == []
def heldExpiry := go fourOut [.rx .hold, .rx (.fire 0), .rx (.deliver fourOut.rx.inbox.length)]
#guard sendsOf heldExpiry == [] && heldExpiry.rx.core.map (·.active) == some 3 && heldExpiry.invB
#guard sendsOf (go heldExpiry [.rx .release]) == [.contactBirthdays]

-- Seeded random sessions: the invariants after every step, and quiescence to a synced world.
def session (seed steps : Nat) : Bool :=
  let r := refreshRun seed steps Shape.oneChat Limits.small
  r.invEveryStep && r.synced
#guard (List.range 300).all fun seed => session (seed + 1) 60
-- On the account's shape, longer: the sessions send, lose refresh pushes and deliver the resets they owe.
def accountRuns := (List.range 100).map fun i => refreshRun (i + 1) 120 Shape.account Limits.small
#guard accountRuns.all fun r => r.invEveryStep && r.synced
#guard (accountRuns.map (·.sends)).sum > 0 && (accountRuns.map (·.drops)).sum > 0 && (accountRuns.map (·.resets)).sum > 0

/-- The stall moves enabled in a world: every effect performed, every timer fired, the release, every fired timer
taken. -/
def stallMoves (w : RXWorld) : List RxChoice :=
  ((List.range w.rx.effects.length).map RxChoice.perform ++ (List.range w.rx.timers.length).map RxChoice.fire ++
    [RxChoice.release] ++ (List.range w.rx.inbox.length).map RxChoice.deliver).filter fun c =>
      c.stalls w.rx && (w.next (.rx c)).isSome

/-- A seeded random stall move. -/
def stallStep (w : RXWorld) (rng : Rng) : RXWorld × Rng :=
  let moves := stallMoves w
  let drawn := rng.below moves.length
  ((moves[drawn.value]?.bind fun c => w.next (.rx c)).getD w, drawn.rng)

/-- A seeded session, then stall moves only (`rx_due_sent_unanswered`'s runs): `stalls` random ones, the invariants after
each, then a drain of them; every entry due without a request in flight when the stall began is then requested, and no
entry is due without one. -/
def stallSession (seed steps stalls : Nat) (shape : Shape) : Bool :=
  let start : RefreshRunState := { world := { main := runStart seed shape Limits.small, rx := RefreshWorld.start },
                                   rng := { state := seed.toUInt64 } }
  let ran := RefreshRunState.run steps start
  let waiting := match ran.world.rx.core with
    | some s => Refresh.Entry.all.filter fun e => (s.of e).due && (s.of e).inFlight.isNone
    | none => []
  let random := (List.range stalls).foldl (fun (acc : RXWorld × Rng × Bool) _ =>
    let r := stallStep acc.1 acc.2.1
    (r.1, r.2, acc.2.2 && r.1.invB)) (ran.world, ran.rng, true)
  let drained := stallDrain 2000 random.1
  let w := drained.1
  ran.inv && random.2.2 && drained.2 && match w.rx.core with
    | some s =>
      (waiting.all fun e => match (s.of e).inFlight with
        | some t => w.rx.requests.contains (t, e)
        | none => false) &&
      Refresh.Entry.all.all fun e => !(s.of e).due || (s.of e).inFlight.isSome
    | none => waiting.isEmpty
#guard (List.range 100).all fun seed => stallSession (seed + 1) 60 30 Shape.oneChat
#guard (List.range 30).all fun seed => stallSession (seed + 1) 120 40 Shape.account

end Model.Tests.RefreshWorldTests

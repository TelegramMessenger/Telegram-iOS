import Model.RefreshWorld

/-! The refresh world (launch sync time, Part 4a, Task 4): a signalled change whose push is lost is fetched after the
session reset the loss owes; a launch during a catch-up sends nothing until the release, which sends four; a failing
entry backs off and is fetched again until answered; a kill mid-fetch drops what is in flight and the launch fetches
again; a push during a fetch the server has answered fetches again after it (Review Focus 1). Seeded random sessions
(the M3 world's moves, `dropOther` among them, with the refresh world's: server changes signalled or not, pushes, holds
and releases, refresh requests, failures) check after every step the invariants the proofs read (`RXWorld.invB`), and
quiesce to a world where the M3 world is synced and terminal and every trigger has been followed (`RxSynced`). A
failing `#guard` fails the build of `ModelLeanTests`. -/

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
def failedOnce := go asked [.rx (.perform (asked.rx.effects.length - 1)), .rx (.fail (asked.rx.requests.length)),
  .rx (.deliver 0)]
#guard failedOnce.rx.effects.getLast? == some (.startTimer ⟨(failedOnce.rx.core.map (·.nextToken)).getD 0 - 1⟩ 200)
#guard failedOnce.rx.core.map (·.of .appConfiguration |>.failures) == some 1
def retried := fireOwed (go failedOnce [.rx (.perform (failedOnce.rx.effects.length - 1))])
#guard sendsOf retried == [.appConfiguration]
def failedTwice := go retried [.rx (.perform (retried.rx.effects.length - 1)), .rx (.fail (retried.rx.requests.length - 1)),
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

-- Seeded random sessions: the invariants after every step, and quiescence to a synced world.
def session (seed steps : Nat) : Bool :=
  let r := refreshRun seed steps Shape.oneChat Limits.small
  r.invEveryStep && r.synced
#guard (List.range 300).all fun seed => session (seed + 1) 60
-- On the account's shape, longer: the sessions send, lose refresh pushes and deliver the resets they owe.
def accountRuns := (List.range 100).map fun i => refreshRun (i + 1) 120 Shape.account Limits.small
#guard accountRuns.all fun r => r.invEveryStep && r.synced
#guard (accountRuns.map (·.sends)).sum > 0 && (accountRuns.map (·.drops)).sum > 0 && (accountRuns.map (·.resets)).sum > 0

end Model.Tests.RefreshWorldTests

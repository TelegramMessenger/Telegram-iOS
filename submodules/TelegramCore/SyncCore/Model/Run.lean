import Model.Bound

/-!
Runs of the world: a seeded random session (`World.randomStep`, every kind of transition, faults included), then
quiescence (`World.quiesce`, a fixed order of quiescent steps until none is left). `worldRun` checks `agreesB` and the
stored pts after every random step and whether the quiesced world is synced within `World.bound` steps; the tests run it
here (`Model/Tests/WorldTests.lean`) and, compiled, in `TelegramCoreTests` (`WorldRunTests`).
-/

namespace Model

open SyncCore

/-- SplitMix64. -/
structure Rng where
  state : UInt64
  deriving Repr, Inhabited

structure Drawn where
  value : Nat
  rng : Rng

def Rng.next (r : Rng) : Drawn :=
  let state := r.state + 0x9E3779B97F4A7C15
  let z1 := (state ^^^ (state >>> 30)) * 0xBF58476D1CE4E5B9
  let z2 := (z1 ^^^ (z1 >>> 27)) * 0x94D049BB133111EB
  { value := (z2 ^^^ (z2 >>> 31)).toNat, rng := { state } }

/-- A value below `n` (0 when `n` is 0). -/
def Rng.below (r : Rng) (n : Nat) : Drawn :=
  let drawn := r.next
  { drawn with value := if n == 0 then 0 else drawn.value % n }

/-- The first enabled quiescent step, in the order: the views' unwatching (a watched channel polls for ever), perform,
deliver, answer, fire, the account reset's answer and write, a first launch's, the extension's running poll, the channel
machine's work, push, session reset (a plain one, enabled wherever a covered one is), launch; last, opening a channel
that is behind. -/
def World.quiescentChoice? (w : World) : Option Choice :=
  [Choice.unwatch 0, .perform 0, .deliver 0, .answer 0, .fire 0, .answerAccountReset 0, .commitAccountReset 0,
    .answerFirstPages 0, .commitFirstLaunch 0, .extPerform 0,
    .extDeliver 0, .extAnswer 0, .extFire 0, .chPerform 0, .chDeliver 0, .chAnswer 0, .chFire 0, .deliverPush 0,
    .chDeliverPush 0, .deliverReset, .deliverCoveredReset, .launch].find? (fun c => (w.next c).isSome)
    |>.orElse fun _ =>
    (w.server.shape.channels.map Choice.openChannel).find? fun c => (w.next c).isSome

def World.terminalB (w : World) : Bool := w.quiescentChoice?.isNone

structure Quiesced where
  world : World
  steps : Nat

/-- Quiescent steps in `quiescentChoice?`'s order until none is left or `fuel` runs out. -/
def World.quiesce (w : World) (fuel : Nat) : Quiesced :=
  match fuel with
  | 0 => { world := w, steps := 0 }
  | fuel + 1 =>
    match w.quiescentChoice? with
    | none => { world := w, steps := 0 }
    | some c =>
      match w.next c with
      | some next =>
        let rest := next.quiesce fuel
        { rest with steps := rest.steps + 1 }
      | none => { world := w, steps := 0 }

/-- The mutations a random session picks from: a message, an other-device send and a clear in each chat, an edit and
a deletion of each existing message, holding and releasing the clock. -/
def World.mutations (w : World) : List Mutation :=
  let perChat := w.server.shape.chats.flatMap fun chat =>
    [Mutation.receive chat none, .sendFromOtherDevice chat, .clearHistory chat] ++
      (w.server.messagesOf chat).flatMap fun m => [Mutation.edit chat m.id, .delete chat #[m.id]]
  perChat ++ [.holdClock true, .holdClock false]

/-- How often each kind of transition is picked while enabled (`Choice.kind` order). -/
def kindWeights : List Nat :=
  [25, 3, 4, 15, 5, 20, 10, 3, 20, 10, 1, 30, 10, 10, 3, 2, 15, 8, 2, 15, 8, 3, 2, 2, 1, 2,
    2, 3, 15, 20, 10, 3, 20, 10, 3, 3, 1, 1, 2, 20, 10, 10, 2]

/-- How many choices of `kind` there are (0 when it is not enabled). -/
def World.choicesOf (w : World) (kind : Nat) : Nat :=
  match kind with
  | 0 => w.mutations.length
  | 1 | 2 => w.pushes.length
  | 3 => if w.core.isSome then w.pushes.length else 0
  | 4 => if w.core.isSome && 0 < w.owedResets then 1 else 0
  | 5 => w.effects.length
  | 6 | 7 => w.requests.length
  | 8 => if w.core.isSome then w.inbox.length else 0
  | 9 => w.timers.length
  | 10 => if w.core.isSome then 1 else 0
  | 11 => if w.core.isNone then 1 else 0
  | 12 => w.accountResets.length
  | 13 => w.accountResetAnswers.length
  | 14 => if w.ext.isNone then 1 else 0
  | 15 => if w.ext.isSome then 1 else 0
  | 16 => w.extEffects.length
  | 17 | 18 => w.extRequests.length
  | 19 => if w.ext.isSome then w.extInbox.length else 0
  | 20 => w.extTimers.length
  | 24 => if w.core.isSome then w.nextLegacyId else 0
  | 26 | 27 => w.chan.pushes.length
  | 28 => if w.chan.core.isSome then w.chan.pushes.length else 0
  | 29 => w.chan.effects.length
  | 30 | 31 => w.chan.requests.length
  | 32 => if w.chan.core.isSome then w.chan.inbox.length else 0
  | 33 => w.chan.timers.length
  | 34 => if w.chan.core.isSome then w.server.shape.channels.length else 0
  | 35 => w.chan.watches.length
  | 36 => (w.server.shape.channels.filter (!w.chan.left.contains ·)).length
  | 37 => w.chan.left.length
  | 38 => if w.chan.core.isSome then (w.server.shape.channels.filter w.channelBehind).length else 0
  | 39 => w.firstLaunches.length
  | 40 => w.firstLaunchAnswers.length
  | 41 => if w.coveredResetReady then 1 else 0
  | 42 => 1
  | _ => if w.core.isSome then 1 else 0

def choiceOf (w : World) (kind index : Nat) : Choice :=
  match kind with
  | 0 => .mutate ((w.mutations[index]?).getD (.holdClock false))
  | 1 => .duplicatePush index
  | 2 => .dropPush index
  | 3 => .deliverPush index
  | 4 => .deliverReset
  | 5 => .perform index
  | 6 => .answer index
  | 7 => .fail index
  | 8 => .deliver index
  | 9 => .fire index
  | 10 => .kill
  | 11 => .launch
  | 12 => .answerAccountReset index
  | 13 => .commitAccountReset index
  | 14 => .extLaunch
  | 15 => .extKill
  | 16 => .extPerform index
  | 17 => .extAnswer index
  | 18 => .extFail index
  | 19 => .extDeliver index
  | 20 => .extFire index
  | 21 => .foreground
  | 22 => .addCustom
  | 23 => .addBarrier
  | 24 => .removeBarrier index
  | 26 => .chDuplicatePush index
  | 27 => .chDropPush index
  | 28 => .chDeliverPush index
  | 29 => .chPerform index
  | 30 => .chAnswer index
  | 31 => .chFail index
  | 32 => .chDeliver index
  | 33 => .chFire index
  | 34 => .watch (w.server.shape.channels.getD index 0)
  | 35 => .unwatch index
  | 36 => .leave ((w.server.shape.channels.filter (!w.chan.left.contains ·)).getD index 0)
  | 37 => .rejoin (w.chan.left.getD index 0)
  | 38 => .openChannel ((w.server.shape.channels.filter w.channelBehind).getD index 0)
  | 39 => .answerFirstPages index
  | 40 => .commitFirstLaunch index
  | 41 => .deliverCoveredReset
  | 42 => .dropOther index
  | _ => .addPrebuilt

/-- The kind whose weight range holds `target`, among the enabled kinds. -/
def pickKind (enabled : List (Nat × Nat)) (target : Nat) : Nat :=
  match enabled with
  | [] => 0
  | (kind, weight) :: rest => if target < weight then kind else pickKind rest (target - weight)

structure RandomStep where
  world : World
  rng : Rng
  kind : Nat

/-- An enabled transition, picked by `kindWeights`, then uniformly among that kind's choices. -/
def World.randomStep (w : World) (rng : Rng) : RandomStep :=
  let enabled := ((List.range Choice.kinds).zip kindWeights).filter fun kw => w.choicesOf kw.1 > 0
  let total := enabled.foldl (fun acc kw => acc + kw.2) 0
  let drawnKind := rng.below total
  let kind := pickKind enabled drawnKind.value
  let drawnIndex := drawnKind.rng.below (w.choicesOf kind)
  let choice := choiceOf w kind drawnIndex.value
  { world := (w.next choice).getD w, rng := drawnIndex.rng, kind }

structure WorldRunSummary where
  seed : Nat
  steps : Nat
  quiescentSteps : Nat
  bound : Nat
  /-- Requests the random part sent. -/
  requests : Nat
  agreedEveryStep : Bool
  /-- The stored pts went down only at a reset's write (`pts_monotone`). -/
  ptsNeverDecreased : Bool
  /-- The quiesced world is synced and has no quiescent step left. -/
  synced : Bool
  /-- How often each kind of transition was taken (`Choice.kind` order). -/
  kindCounts : Array Nat
  /-- The app's commits rejected by the store's guard in the random part (another writer got there first). -/
  rejections : Nat
  deriving DecidableEq, Repr, Inhabited

structure RunState where
  world : World
  rng : Rng
  agreed : Bool
  monotone : Bool
  counts : Array Nat
  requests : Nat

def RunState.advance (r : RunState) : RunState :=
  let stepped := r.world.randomStep r.rng
  { world := stepped.world, rng := stepped.rng,
    agreed := r.agreed && agreesB stepped.world.store stepped.world.server &&
      channelsAgreeB stepped.world.store stepped.world.server stepped.world.chan.left &&
      (stepped.world.store.state.isSome || FreshStore.b stepped.world.store),
    monotone := r.monotone && (decide (r.world.store.pts ≤ stepped.world.store.pts) || stepped.kind == 13),
    counts := r.counts.modify stepped.kind (· + 1),
    requests := r.requests + (if stepped.world.requests.length > r.world.requests.length then 1 else 0) }

def RunState.run : Nat → RunState → RunState
  | 0, r => r
  | n + 1, r => RunState.run n r.advance

/-- The run's `pts_total_limit`: 2 to 6 for one seed in three, none for the others. -/
def drawnPtsTotalLimit (seed : Nat) : Option Nat := if seed % 3 == 1 then some (2 + seed / 3 % 5) else none

/-- The run's first world: a fresh login's (M8a) for an even seed, with a reset page of 1 to 3 chats, so that a first
launch's and an account reset's page leave chats out; the shape's initial world otherwise. -/
def runStart (seed : Nat) (shape : Shape) (limits : Limits) : World :=
  if seed % 2 == 0 then World.fresh shape 1700000000 limits {} (drawnPtsTotalLimit seed) (1 + seed / 2 % 3)
  else World.initial shape 1700000000 limits {} (drawnPtsTotalLimit seed)

/-- A seeded random session of `steps` transitions from the run's first world, then quiescence. -/
def worldRun (seed steps : Nat) (shape : Shape) (limits : Limits) : WorldRunSummary :=
  let start : RunState :=
    { world := runStart seed shape limits, rng := { state := seed.toUInt64 },
      agreed := true,
      monotone := true, counts := Array.replicate Choice.kinds 0, requests := 0 }
  let ran := RunState.run steps start
  let bound := ran.world.bound
  -- past the bound, so that `quiescentSteps ≤ bound` is a check and not the fuel's limit
  let quiesced := ran.world.quiesce (2 * bound + 1)
  { seed, steps, quiescentSteps := quiesced.steps, bound, requests := ran.requests,
    agreedEveryStep := ran.agreed && agreesB quiesced.world.store quiesced.world.server &&
      channelsAgreeB quiesced.world.store quiesced.world.server quiesced.world.chan.left,
    ptsNeverDecreased := ran.monotone && decide (ran.world.store.pts ≤ quiesced.world.store.pts),
    synced := quiesced.world.syncedB && quiesced.world.channelsSyncedB && quiesced.world.terminalB,
    kindCounts := ran.counts,
    rejections := ran.world.rejections }

end Model

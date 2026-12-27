import SyncCore.One.Step

open SyncCore SyncCore.One

private def clock : Clock := ⟨1000, 100, 20⟩

private def launchConfig (kind : Account.PolicyKind) : Config :=
  { kind, gapWaitMillis := 65, channelLimit := 17, capMillis := 100, refreshScalePerMille := 333 }

private def now (s : State Nat) (input : Input Nat) : Stepped Nat := s.step s.clock input

private def post (s : State Nat) (input : Sync.Input Nat) : Stepped Nat := now s (.post input 0)

private def run (s : State Nat) : Stepped Nat := now s .run

private def feed (s : State Nat) (input : Sync.Input Nat) : Stepped Nat := run (post s input).state

private def started (kind : Account.PolicyKind) : State Nat :=
  let s : State Nat := initial (launchConfig kind)
  let connected := s.step clock (.host (.connected true))
  (now connected.state (.host (.storedStateRead true none))).state

private def ids : List ChannelId → String := fun cs => String.intercalate "." (cs.map (fun c => toString c.id))

private def tokenOpt (n : Option Nat) : String := (n.map toString).getD "-"

@[noinline, nospecialize]
private def extract {α : Type} {P : Nat → Type} (idx : α → Nat)
    (project : (n : Nat) → (value : α) → n = idx value → P n → String)
    (n : Nat) (value : α) (reader : P n) : String :=
  if h : n = idx value then project n value h reader else "wrong-variant"

private def statePage (s : State Nat) : String :=
  let p := s.glue.page
  let tops := String.intercalate "," (p.tops.map fun t =>
    s!"{t.channel.id}:{String.intercalate "." (t.rank.map toString)}:{t.stored}")
  s!"g{p.generation}/{p.inChain}/{p.holeAbove} N[{ids p.named}] T[{tops}] P[{ids p.channels}]"

private def ordinaryEffectText : Effect Nat → String
  | .more => "more"
  | .chainStarted => "chain-start"
  | .readFirstPage generation => s!"first-page/{tokenOpt generation}"
  | .chainEnded t taken => s!"chain-end/{t.n}/{taken}"
  | .wake up conn => s!"wake/{tokenOpt up}/{tokenOpt conn}"
  | .machine (.account (.readPollInputs t)) => s!"poll/{t.n}"
  | .machine (.account (.endChain t events)) => s!"account-end/{t.n}/{events.size}"
  | .machine (.account (.status status)) => s!"account/{reprStr status}"
  | .machine (.account (.probe t)) => s!"probe/{t.n}"
  | .machine (.channels (.readState t c)) => s!"channel-read/{t.n}/{c.id}"
  | .machine (.priority (.hold .background)) => "hold"
  | .machine (.priority (.release .background capped)) => s!"release/{capped}"
  | .machine (.priority (.status status)) => s!"priority/{reprStr status}"
  | .refreshLaunched held => s!"refresh-launch/{held}"
  | .refreshHeld held => s!"refresh-held/{held}"
  | .released capped => s!"released/{capped}"
  | .machine (.refresh (.send t e hash)) =>
    s!"send/{t.n}/{(reprStr e).replace "SyncCore.Refresh.Entry." ""}/{hash}"
  | _ => "other"

private def machineEffectText (m : MachineEffect Nat) : String :=
  let project := extract MachineEffect.ctorIdx (@MachineEffect.ctorElim Nat (fun _ => String))
  match m.ctorIdx with
  | 0 => project 0 m (PULift.up fun e => ordinaryEffectText (.machine (.account e)))
  | 1 => project 1 m (PULift.up fun e => ordinaryEffectText (.machine (.channels e)))
  | 7 => project 7 m (PULift.up fun e => ordinaryEffectText (.machine (.priority e)))
  | 10 => project 10 m (PULift.up fun e => ordinaryEffectText (.machine (.refresh e)))
  | _ => ordinaryEffectText (.machine m)

private def effectText (e : Effect Nat) : String :=
  let project := extract Effect.ctorIdx (@Effect.ctorElim Nat (fun _ => String))
  match e.ctorIdx with
  | 0 => project 0 e (PULift.up machineEffectText)
  | 1 => project 1 e (PULift.up "more")
  | 6 => project 6 e (PULift.up fun generation => s!"first-page/{tokenOpt generation}")
  | 11 => project 11 e (PULift.up fun up conn => s!"wake/{tokenOpt up}/{tokenOpt conn}")
  | _ => ordinaryEffectText e

private def effects (r : Stepped Nat) : String :=
  let text := String.intercalate "," (r.effects.toList.map effectText)
  if text.isEmpty then "-" else text

private def rootPage : List PageEntry :=
  [⟨none, [10]⟩, ⟨some ⟨41⟩, [8]⟩, ⟨some ⟨42⟩, [5, 10]⟩, ⟨some ⟨43⟩, [6]⟩]

private def withPage : State Nat :=
  (run (now (started .mainApp) (.host (.firstPage rootPage false))).state).state

private def launch (s : State Nat) : Stepped Nat :=
  let launched := now s (.host .launched)
  run (run launched.state).state

private def top41 : ChannelTop := ⟨⟨41⟩, [4], false⟩
private def top42 : ChannelTop := ⟨⟨42⟩, [9], false⟩

private def firstNames (s : State Nat) : Stepped Nat :=
  now s (.host (.namedResets [⟨41⟩, ⟨42⟩, ⟨44⟩, ⟨42⟩] [top41, top42] true))

private def lastReset (s : State Nat) : String :=
  match s.glue.pending.getLast? with
  | some ⟨.channels (.resetAsked channels fromAccount), _⟩ => s!"{ids channels}/{fromAccount}"
  | _ => "-"

@[noinline, nospecialize]
private def equal [DecidableEq α] (a b : α) : Bool := decide (a = b)

@[noinline, nospecialize]
private def render [Repr α] (x : α) : String :=
  String.intercalate " " (((reprStr x).replace "\n" " ").splitOn " " |>.filter (· != ""))

private def namingFlow : List String :=
  let active := launch withPage
  let named := firstNames active.state
  let repeated := now named.state (.host (.namedResets [⟨44⟩, ⟨42⟩, ⟨41⟩] [top42, top41] true))
  let stored := now repeated.state (.host (.namedResets [⟨42⟩] [{top42 with stored := true}] true))
  let newTop := now stored.state (.host (.namedResets [⟨44⟩] [⟨⟨44⟩, [11], false⟩] true))
  let lower := now newTop.state (.host (.namedResets [⟨41⟩] [{top41 with rank := [6]}] true))
  let outside := now lower.state (.host (.namedResets [⟨99⟩] [⟨⟨99⟩, [99], false⟩] false))
  let extension := firstNames (started .notificationExtension)
  let snapshots := [active, named, repeated, stored, newTop, lower, outside, extension].map fun r =>
    s!"{effects r} {statePage r.state}"
  snapshots ++ [s!"same:{equal named.state.glue.page repeated.state.glue.page}/{equal lower.state.glue.page outside.state.glue.page}",
    s!"reset:{lastReset named.state}/{lastReset outside.state}/{lastReset extension.state}"]

private def pendingPageFlow : List String :=
  let active := launch withPage
  let queued := now active.state (.host (.firstPage rootPage false))
  let latest := now queued.state (.host (.firstPage [⟨some ⟨45⟩, [12]⟩, ⟨some ⟨42⟩, [3]⟩] true))
  let named := now latest.state (.host (.namedResets [⟨42⟩] [{top42 with stored := true}] true))
  let first := run named.state
  let second := run first.state
  let toText := fun r : Stepped Nat =>
    let p := r.state.sync.priority
    s!"{effects r} {statePage r.state} priority[{ids p.firstPage}/{p.holeAbove}/{ids p.pending}]"
  [named, first, second].map toText

private def restartFlow : List String :=
  let active := launch withPage
  let stored : AccountState := ⟨40, 7, 1000, 12⟩
  let read := feed active.state (.account (.pollInputs ⟨0⟩ ⟨some stored, none⟩))
  let answered := feed read.state (.account (.answered ⟨1⟩ (.differenceEmpty 1001 13 71)))
  let committed := feed answered.state (.account (.committed ⟨2⟩ (.applied none false)))
  let ended := feed committed.state (.account (.chainEnded ⟨3⟩ false))
  let next := feed ended.state (.account .launched)
  let stale := now next.state (.host (.firstPageChainEnd 1))
  let current := now stale.state (.host (.firstPageChainEnd 2))
  let ran := run current.state
  [committed, ended, next, stale, current, ran].map fun r => s!"{effects r} {statePage r.state}"

private def timerText (t : Timer) : String :=
  let domain := (reprStr t.domain).replace "SyncCore.One.Domain." ""
  let clock := match t.kind with | .up => "up" | .connected => "conn"
  s!"{domain}/{t.token.n}/{clock}/{t.due}/{tokenOpt t.wallAt}/{t.seq}"

private def timers (s : State Nat) : String :=
  String.intercalate "," (s.glue.timers.map timerText)

private def queueTimers (s : State Nat) : String :=
  String.intercalate "," (s.glue.pending.map fun p =>
    let domain := (reprStr (inputDomain p.input)).replace "SyncCore.One.Domain." ""
    s!"{domain}/{tokenOpt ((timerToken p.input).map (·.n))}/{tokenOpt p.tag}")

private def refreshStep (r : Stepped Nat) : String :=
  let ref := r.state.sync.refresh
  s!"{effects r} T[{timers r.state}] Q[{queueTimers r.state}] R{ref.active}/{ref.inFlight}"

private def refreshFlow : List String :=
  let enabled := now (started .mainApp) (.host .refreshEnabled)
  let active := launch enabled.state
  let waiting := feed active.state (.refresh (.launched true))
  let cap := waiting.state.step ⟨1000, 100, 120⟩ (.host .wake)
  let released := run cap.state
  let refresh := feed released.state (.refresh (.held false))
  let answered := feed refresh.state (.refresh (.answered ⟨0⟩ (some 9)))
  let failed := feed answered.state (.refresh (.failed ⟨1⟩))
  let period := failed.state.step ⟨1002, 102, 120⟩ (.host .wake)
  let marked := run period.state
  let leases := marked.state.step ⟨1002, 102, 10110⟩ (.host .wake)
  let stale := run (run leases.state).state
  let expired := run stale.state
  [released, refresh, answered, failed, marked, leases, stale, expired].map refreshStep

private def mixedTimers : List String :=
  let s := started .notificationExtension
  let s := s.addTimer .channels ⟨9⟩ .up 101 none
  let s := s.addTimer .priority ⟨8⟩ .connected 98 none
  let s := s.addTimer .account ⟨9⟩ .up 104 none
  let s := s.addTimer .outbox ⟨9⟩ .up 104 none
  let s := s.addTimer .refresh ⟨9⟩ .connected 104 none
  let s := s.addTimer .topicList ⟨9⟩ .up 104 none
  let s := s.addTimer .refs ⟨9⟩ .up 104 none
  let s := s.addTimer .history ⟨9⟩ .up 105 none
  let pending := s.step ⟨1004, 104, 104⟩ (.post (.account (.barrierAdded 5)) 0)
  let summary (r : Stepped Nat) := s!"{effects r} T[{timers r.state}] Q[{queueTimers r.state}] S{r.state.settleTimers}"
  [s!"before/S{s.settleTimers}", summary pending, summary (run pending.state)]

private def positionText (p : Position Nat) : String :=
  match One.observe p with
  | .channels (.pushed (.tooLong id stored reachable pts) source) =>
    let basis := (stored.map fun s => s!"{s.pts}/{tokenOpt s.invalidated}").getD "-"
    s!"{id.id}|{basis}|{reachable}|{tokenOpt pts}|{source}"
  | _ => "other"

private def positionFlow (n : Nat) : String :=
  let p : Position Nat := ⟨⟨9⟩, some ⟨17, some 0⟩, true, some 0, n⟩
  let variants := [p, {p with channel := ⟨10⟩}, {p with stored := none},
    {p with stored := some ⟨17, none⟩}, {p with reachable := false}, {p with pts := none}, {p with source := n+1}]
  let identity := render (variants.map fun x => variants.map (equal x))
  String.intercalate " ; " ((variants.map positionText) ++ [identity])

private def headText (h : Head Nat) : String :=
  let project := extract Head.ctorIdx (@Head.ctorElim Nat (fun _ => String))
  match h.ctorIdx with
  | 0 => project 0 h (PULift.up fun tag => s!"posted/{tag}")
  | 1 => project 1 h (PULift.up "launched")
  | 2 => project 2 h (PULift.up fun d => s!"made/{render d}")
  | _ => project 3 h (PULift.up fun d t => s!"fired/{render d}/{t.n}")

private def headFlow : List String :=
  let launched := now (started .mainApp) (.host .launched)
  let priority := run launched.state
  let account := run priority.state
  let cap := account.state.step ⟨1000, 100, 120⟩ (.host .wake)
  let posted := post cap.state (.account (.barrierAdded 5))
  let afterCap := run posted.state
  [launched, priority, account, cap, posted, afterCap].map fun r =>
    (r.state.head.map headText).getD "-"

private def namedEnvelope (input : Input Nat) : String :=
  let projectInput := extract Input.ctorIdx (@Input.ctorElim Nat (fun _ => String))
  let projectHost := extract HostInput.ctorIdx (@HostInput.ctorElim Nat (fun _ => String))
  projectInput 1 input <| PULift.up fun host =>
    projectHost 2 host <| PULift.up fun channels tops fromAccount =>
      s!"{ids channels}/{render tops}/{fromAccount}"

private def envelopeFlow : String :=
  let input : Input Nat := .host (.namedResets [⟨42⟩, ⟨42⟩] [{top42 with stored := true}] true)
  let after := now withPage input
  s!"{namedEnvelope input} ; {effects after} {statePage after.state}"

private def observeArg (arg : String) : Option String := do
  match arg.splitOn ":" with
  | ["naming"] => return String.intercalate " | " namingFlow
  | ["page-race"] => return String.intercalate " | " pendingPageFlow
  | ["restart"] => return String.intercalate " | " restartFlow
  | ["refresh"] => return String.intercalate " | " refreshFlow
  | ["timers"] => return String.intercalate " | " mixedTimers
  | ["heads"] => return String.intercalate " | " headFlow
  | ["envelope"] => return envelopeFlow
  | ["position", n] => return positionFlow (← n.toNat?)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observeArg arg | throw (IO.userError arg)
    IO.println result

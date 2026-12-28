import Lean
import SyncCore.One.Host

open Lean SyncCore SyncCore.One

private def hostCommand : List String → Option (Input H)
  | ["run"] => some .run
  | ["wake"] => some (.host .wake)
  | ["launch"] => some (.host .launched)
  | ["start", v] => some (.host (.storedStateRead (v == "1") none))
  | ["end", g] => do return .host (.firstPageChainEnd (← g.toNat?))
  | ["page", c, hole] => do return .host (.firstPage [⟨some ⟨← c.toNat?⟩, [1]⟩] (hole == "1"))
  | ["owed", c] => do return .host (.owedResets [⟨← c.toNat?⟩])
  | _ => none

private def command : List String → Option (Input Nat)
  | ["poll", t] => do return .post (.account (.pollInputs ⟨← t.toNat?⟩ ⟨some ⟨40,7,1000,12⟩,none⟩)) 91
  | ["answer", t] => do return .post (.account (.answered ⟨← t.toNat?⟩ (.differenceEmpty 1001 13 71))) 92
  | ["commit", t] => do return .post (.account (.committed ⟨← t.toNat?⟩ (.applied none false))) 93
  | ["ack", t] => do return .post (.account (.chainEnded ⟨← t.toNat?⟩ false)) 94
  | ["restart"] => some (.post (.account .launched) 95)
  | xs => hostCommand xs

private def phase : Priority.Status → String
  | .idle => "idle"
  | .catchingUp => "catching"
  | .chatListCurrent => "current"

private def effect : Effect H → String
  | .more => "more"
  | .readStoredStateForStart => "stored"
  | .chainStarted => "chain"
  | .chainEnded t taken => s!"ended/{t.n}/{taken}"
  | .readFirstPage g => "read/" ++ ((g.map toString).getD "-")
  | .released b => s!"released/{b}"
  | .wake u c => "wake/" ++ ((u.map toString).getD "-") ++ "/" ++ ((c.map toString).getD "-")
  | .machine (.priority (.status x)) => phase x
  | .machine (.priority (.hold .background)) => "hold"
  | .machine (.priority (.release .background b)) => s!"release/{b}"
  | .machine (.account (.readPollInputs t)) => s!"poll/{t.n}"
  | .machine (.account (.send t (.getDifference st _))) => s!"send/{t.n}/{st.pts}"
  | .machine (.account (.commit t _)) => s!"commit/{t.n}"
  | .machine (.account (.endChain t es)) => s!"end/{t.n}/{es.size}"
  | .machine (.account (.status .idle)) => "accountIdle"
  | .machine (.account (.status .catchingUp)) => "accountCatching"
  | .machine (.channels (.readState t c)) => s!"channel/{t.n}/{c.id}"
  | _ => "unexpected"

private def posted (x : Posted H) : String :=
  match x.input with
  | .account .launched => "launch"
  | .account (.pollInputs t _) => s!"poll/{t.n}"
  | .account (.answered t _) => s!"answer/{t.n}"
  | .account (.committed t _) => s!"commit/{t.n}"
  | .account (.chainEnded t _) => s!"ack/{t.n}"
  | .priority .chainStarted => "start"
  | .priority .chainEnded => "end"
  | .priority (.timerFired t) => s!"cap/{t.n}"
  | .priority (.firstPage [c] h []) => s!"page/{c.id}/{h}"
  | .channels (.resetAsked [c] false) => s!"owed/{c.id}"
  | _ => "unexpected"

private def headName : Option (Head H) → String
  | none => "-"
  | some .launched => "launch"
  | some (.made .priority) => "priority"
  | some (.made .channels) => "channels"
  | some (.posted _) => "posted"
  | some (.fired .priority t) => s!"cap/{t.n}"
  | _ => "unexpected"

private def timer (t : Timer) : Json :=
  toJson [toJson (reprStr t.domain), toJson t.token.n, toJson (reprStr t.kind), toJson t.due, toJson t.wallAt, toJson t.seq]

private def snapshot (s : State H) (effects : Array (Effect H)) (head : Option (Head H)) (probe : Json) : Json :=
  let g := s.glue
  let p := s.sync.priority
  toJson [toJson [s.clock.wall,s.clock.up,s.clock.connected], toJson (effects.map effect), toJson (g.pending.map posted),
    toJson (headName head), toJson (g.beforeStart.map posted), toJson g.started, toJson g.launchHold,
    toJson [toJson g.page.generation, toJson g.page.inChain, toJson (g.page.channels.map (·.id)), toJson g.page.holeAbove],
    toJson [toJson (phase p.phase), toJson p.committed, toJson p.held, toJson (p.timer.map (·.n)), toJson p.nextToken,
      toJson (p.firstPage.map (·.id)), toJson p.holeAbove, toJson (p.pending.map (·.id))],
    toJson (g.timers.map timer), toJson g.timerSeq, toJson g.holdStart, toJson [g.lastWake.1,g.lastWake.2],
    toJson s.sync.account.nextToken, probe]

private def config : Config := {kind := .mainApp, gapWaitMillis := 65, channelLimit := 17, capMillis := 100}

private def replay (start : State H) (parse : List String → Option (Input H))
    (step : State H → Clock → Input H → State H × Array (Effect H))
    (head : State H → Option (Head H)) (probe : State H → Json) (xs : List String) : Option Json := do
  let mut s := start
  let mut rows := #[]
  for x in xs do
    let w :: u :: c :: op := x.splitOn ":" | none
    let (next, es) := step s ⟨← w.toNat?, ← u.toNat?, ← c.toNat?⟩ (← parse op)
    s := next
    rows := rows.push (snapshot s es (head s) (probe s))
  return toJson rows

private def hostProbe (s : State Handle) : Json :=
  let p := Host.oneProbe s
  toJson [toJson p.held, toJson (phase p.phase), toJson p.pendingEmpty, toJson p.keptChannelEffects,
    toJson p.settleTimers, toJson p.started, toJson (p.pageChannels.map (·.id))]

def main (args : List String) : IO Unit := do
  for arg in args do
    let result := match arg.splitOn "," with
    | "host" :: xs => replay (Host.oneInitial config) hostCommand Host.oneStep Host.oneHead hostProbe xs
    | "core" :: xs => replay (initial config) command (fun s c x => let r := s.step c x; (r.state,r.effects)) State.head (fun _ => Json.null) xs
    | _ => none
    IO.println (result.getD Json.null).compress

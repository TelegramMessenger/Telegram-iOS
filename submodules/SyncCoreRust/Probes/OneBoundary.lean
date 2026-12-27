import SyncCore.One.Boundary

open SyncCore SyncCore.One

private def routes (t : Token) (ms : Nat) : List (Sync.Input Nat × Sync.Effect Nat) :=
  [(.account (.timerFired t), .account (.startTimer t ms)),
   (.channels (.timerFired t), .channels (.startTimer t ms)),
   (.chatList (.timerFired t), .chatList (.startTimer t ms)),
   (.history (.timerFired t), .history (.startTimer t ms)),
   (.topicList (.timerFired t), .topicList (.startTimer t ms)),
   (.readState (.timerFired t), .readState (.startTimer t ms)),
   (.outbox (.timerFired t), .outbox (.startTimer t ms)),
   (.priority (.timerFired t), .priority (.startTimer t ms)),
   (.refs (.timerFired t), .refs (.startTimer t ms)),
   (.counters (.timerFired t), .counters (.startTimer t ms)),
   (.refresh (.timerFired t), .refresh (.startTimer t ms))]

private def domains : List Domain :=
  [.account, .channels, .chatList, .history, .topicList, .readState, .outbox, .priority, .refs, .counters, .refresh]

private def timers (t : Token) (ms : Nat) : List (MachineEffect Nat) :=
  [.account (.startTimer t ms), .channels (.startTimer t ms), .chatList (.startTimer t ms),
   .history (.startTimer t ms), .topicList (.startTimer t ms), .readState (.startTimer t ms),
   .outbox (.startTimer t ms), .priority (.startTimer t ms), .refs (.startTimer t ms),
   .counters (.startTimer t ms), .refresh (.startTimer t ms)]

@[noinline, nospecialize]
private def matchesAt [DecidableEq α] (xs ys : List α) : String :=
  String.intercalate "/" (xs.map fun x =>
    String.intercalate "," (ys.zipIdx.filterMap fun (y, i) =>
      if x = y then some (toString i) else none))

private def history (n : Nat) : List (MachineEffect Nat) :=
  let e : History.Entry := {(default : History.Entry) with count := n}
  let t : Token := ⟨7⟩
  let p : History.HostPlan Nat := ⟨e, some 9, ⟨12, 18⟩, [13, 15]⟩
  let commit := fun plan => MachineEffect.history (.commit t plan)
  let read := fun range ids payload => MachineEffect.history (.readCandidates t e range ids payload)
  let confirm := fun ids payload => MachineEffect.history (.confirm t e ids payload)
  [commit p, commit {p with entry := default}, commit {p with content := none},
   commit {p with closed := ⟨13, 18⟩}, commit {p with closed := ⟨12, 17⟩},
   commit {p with gone := [15, 13]}, .history (.commit ⟨8⟩ p),
   read ⟨12, 18⟩ [13, 15] (some 9), read ⟨18, 12⟩ [13, 15] (some 9),
   read ⟨12, 18⟩ [15, 13] (some 9), read ⟨12, 18⟩ [13, 15] none,
   confirm [13, 15] (some 9), confirm [15, 13] (some 9), confirm [13, 15] none,
   .history (.send t e default), .history (.send t e {(default : History.Bounds) with addOffset := -1}),
   .history (.cancel t), .history (.cancel ⟨8⟩)]

private def inputs (n : Nat) : List (Input Nat) :=
  let x : Sync.Input Nat := .chatList (.timerFired ⟨7⟩)
  let p : Position Nat := ⟨⟨4⟩, some ⟨18, none⟩, true, some 22, n⟩
  let top : ChannelTop := ⟨⟨4⟩, [8, 2], false⟩
  let page := fun pos => Input.host (.pageCommitted x n [pos])
  let named := fun t => Input.host (.namedResets [⟨4⟩] [t] true)
  [.run, .post x n, .post x (n+1), .post (.chatList (.timerFired ⟨8⟩)) n,
   .host .launched, .host (.storedStateRead false none), .host (.storedStateRead true none),
   .host (.storedStateRead true (some #[])), .host (.storedStateRead true (some #[default])),
   named top, named {top with stored := true}, named {top with rank := [2, 8]},
   named {top with channel := ⟨5⟩}, .host (.namedResets [⟨4⟩] [top] false),
   .host (.namedResets [] [top] true), .host (.owedResets []), .host (.owedResets [⟨4⟩]),
   page p, page {p with channel := ⟨5⟩}, page {p with stored := some ⟨18, some 0⟩},
   page {p with reachable := false}, page {p with pts := none}, page {p with source := n+1},
   .host (.pageCommitted x (n+1) [p]), .host (.pageCommitted (.topicList (.timerFired ⟨7⟩)) n [p]),
   .host (.firstPage [⟨none, [1, 2]⟩] false), .host (.firstPage [⟨none, [1, 2]⟩] true),
   .host (.firstPage [⟨some ⟨4⟩, [1, 2]⟩] false), .host (.firstPage [⟨none, [2, 1]⟩] false),
   .host (.firstPageChainEnd 0), .host (.firstPageChainEnd 1), .host .refreshEnabled,
   .host .foreground, .host .wake, .host (.connected false), .host (.connected true),
   .host (.outboxFlush []), .host (.outboxFlush [default])]

private def effects (n : Nat) : List (Effect Nat) :=
  [.machine (.account (.probe ⟨n⟩)), .machine (.account (.probe ⟨n+1⟩)), .more,
   .readStoredStateForStart, .chainEnded ⟨n⟩ true, .chainEnded ⟨n⟩ false, .chainEnded ⟨n+1⟩ true,
   .channelResetsEnded, .chainStarted, .readFirstPage none, .readFirstPage (some 0),
   .reoffer (.history .view default), .reoffer (.history .thread default),
   .reoffer (.history .view {(default : History.Entry) with count := 2}),
   .reoffer (.readState ⟨n, none⟩), .reoffer (.readState ⟨n, some 0⟩),
   .reoffer (.refs ⟨n, default⟩), .reoffer (.refs ⟨n+1, default⟩),
   .reoffer (.outbox ⟨default, 1, 2⟩ true), .reoffer (.outbox ⟨default, 1, 2⟩ false),
   .reoffer (.outbox ⟨default, 1, 3⟩ true), .refreshLaunched true, .refreshLaunched false,
   .refreshHeld true, .refreshHeld false, .released true, .released false,
   .wake none none, .wake (some 0) none, .wake none (some 0), .wake (some 0) (some 0)]

private def states (n : Nat) : List (State Nat) :=
  let s : State Nat := initial {kind := .mainApp, gapWaitMillis := n, channelLimit := 100}
  let c := s.config
  let g := s.glue
  let p : Posted Nat := ⟨.account .launched, some n⟩
  let t : Timer := ⟨.priority, ⟨1⟩, .connected, 20, none, 3⟩
  let config := fun v => {s with config := v}
  let glue := fun v => {s with glue := v}
  let kept := fun v => glue {g with kept := v}
  let page := fun v => glue {g with page := v}
  let timer := fun v => glue {g with timers := [v]}
  [s, config {c with kind := .notificationExtension}, config {c with gapWaitMillis := n+1},
   config {c with channelLimit := 99}, config {c with capMillis := 0}, config {c with refreshScalePerMille := 1},
   {s with clock := ⟨1,0,0⟩}, {s with clock := ⟨0,1,0⟩}, {s with clock := ⟨0,0,1⟩},
   {s with sync := {s.sync with priority := {s.sync.priority with phase := .idle}}},
   glue {g with pending := [p]}, glue {g with pending := [{p with tag := none}]},
   glue {g with pending := [{p with input := .account (.timerFired ⟨n⟩)}]},
   glue {g with launched := true}, glue {g with launchHold := true}, glue {g with accountCatchingUp := false},
   glue {g with resumeHold := true}, glue {g with refreshEnabled := true}, glue {g with refreshLaunched := true},
   kept {history := [(.thread, default)]}, kept {readStates := [default]}, kept {refs := [default]},
   kept {outbox := [(default, true)]}, kept {waitingForIdle := [(default, true)]},
   kept {channelEffects := [.readState ⟨n⟩ ⟨4⟩]}, glue {g with started := true},
   glue {g with beforeStart := [p]}, glue {g with startReadAsked := true}, glue {g with askedOwed := [⟨4⟩]},
   glue {g with paced := [p]}, page {known := true}, page {store := [⟨none, [1]⟩]},
   page {named := [⟨4⟩]}, page {tops := [⟨⟨4⟩, [1], false⟩]}, page {channels := [⟨4⟩]},
   page {lastPending := [⟨4⟩]}, page {inChain := true}, page {generation := 1}, page {holeAbove := true},
   timer t, timer {t with domain := .refresh}, timer {t with token := ⟨2⟩}, timer {t with kind := .up},
   timer {t with due := 21}, timer {t with wallAt := some 0}, timer {t with seq := 4},
   glue {g with timerSeq := 1}, glue {g with connectedNow := true}, glue {g with resumeUntil := some 0},
   glue {g with holdStart := 1}, glue {g with delayOf := [(default, ⟨n⟩)]}, glue {g with lastWake := (none, some 0)}]

private def observe (arg : String) : Option String := do
  let [op, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  let rs := routes ⟨n⟩ 250
  let ms := rs.map fun r => MachineEffect.of r.2
  match op with
  | "domains" => return matchesAt (rs.map fun r => inputDomain r.1) domains
  | "machines" => return matchesAt ms (timers ⟨n⟩ 250 ++ timers ⟨n+1⟩ 250 ++ timers ⟨n⟩ 251)
  | "plans" => return matchesAt (history n) (history n)
  | "history" =>
    let e : History.Entry := {(default : History.Entry) with count := n}
    let t : Token := ⟨7⟩
    let xs : List (History.Effect Nat) :=
      [.cancel ⟨8⟩, .send t e {(default : History.Bounds) with addOffset := -1}, .confirm t e [13, 15] none,
       .readCandidates t e (18, 12) [13, 15] (some 9), .commit t ⟨e, some 9, (12, 18), [13, 15]⟩]
    return matchesAt (xs.map fun x => MachineEffect.of (.history x)) (history n)
  | "inputs" => return matchesAt (inputs n) (inputs n)
  | "effects" => return matchesAt (effects n) (effects n)
  | "states" => return matchesAt (states n) (states n)
  | "heads" =>
    let xs : List (Head Nat) := [.posted n, .posted (n+1), .launched, .made .account, .made .channels,
      .fired .account ⟨n⟩, .fired .channels ⟨n⟩, .fired .account ⟨n+1⟩]
    return matchesAt xs xs
  | "probe" =>
    let p : Probe := ⟨true, .catchingUp, true, n, n, true, #[⟨1⟩, ⟨2⟩]⟩
    let xs := [p, {p with held := false}, {p with phase := .idle}, {p with pendingEmpty := false},
      {p with keptChannelEffects := n+1}, {p with settleTimers := n+1}, {p with started := false},
      {p with pageChannels := #[⟨2⟩, ⟨1⟩]}]
    return matchesAt xs xs
  | "init" =>
    let s : State Nat := initial {
      kind := if n == 0 then .mainApp else .notificationExtension,
      gapWaitMillis := 17, channelLimit := 33, capMillis := 49}
    let a := s.sync.account.policy
    let c := s.sync.channels.policy
    let p := s.sync.priority.policy
    return s!"{s.glue.started}/{decide (a.kind = .mainApp)}/{decide (c.kind = .mainApp)}/{decide (p.kind = .mainApp)}/{a.gapWaitMillis}/{c.limit}/{p.capMillis}/{s.config.refreshScalePerMille}"
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result

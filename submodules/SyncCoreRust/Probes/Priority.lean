import SyncCore.Priority.Hold

open SyncCore SyncCore.Priority

private def number (s : String) : Nat := s.toNat?.getD 0

private def channels (s : String) : List ChannelId :=
  ((s.splitOn ",").filterMap String.toNat?).map ChannelId.mk

private def event (s : String) : Priority.Input :=
  match s.splitOn ":" with
  | ["begin"] => .chainStarted
  | ["end"] => .chainEnded
  | ["idle"] => .idle
  | ["fire", t] => .timerFired ⟨number t⟩
  | ["pending", ids] => .pending (channels ids)
  | [kind, ids, work] => .firstPage (channels ids) (kind == "hole") (channels work)
  | _ => panic! "unknown priority input"

private def phaseName : Priority.Status → String
  | .catchingUp => "catch"
  | .chatListCurrent => "current"
  | .idle => "idle"

private def effectName : Priority.Effect → String
  | .hold .background => "hold"
  | .startTimer t ms => s!"timer{t.n}={ms}"
  | .release .background capped => if capped then "cap" else "release"
  | .status p => phaseName p
  | _ => "other"

private def timeline (mode cap : String) (commands : List String) : String := Id.run do
  let mut state := Priority.initial { kind := if mode == "ext" then .notificationExtension else .mainApp,
                                      capMillis := number cap }
  let mut events : Array String := #[]
  for cmd in commands do
    let result := state.step (event cmd)
    state := result.state
    let names := result.effects.toList.map effectName
    events := events.push (if names.isEmpty then "-" else String.intercalate "+" names)
  let timer := (state.timer.map fun t => toString t.n).getD "-"
  return String.intercalate "|" events.toList ++ s!"/{phaseName state.phase}/{state.held}/{timer}/{state.committed}/{state.current}"

private def channelView (mode page id token : String) : String :=
  let state : Channels.State Nat :=
    { policy := {}, accountAsked := [], nextToken := 12,
      channels := [(⟨7⟩, { running := some (.read ⟨9⟩ true) }),
                   (⟨8⟩, { running := some (.read ⟨10⟩ false) }),
                   (⟨3⟩, { wantReset := true }), (⟨4⟩, { wantPoll := true }),
                   (⟨5⟩, { excluded := true, wantReset := true }), (⟨6⟩, { viewTimer := some ⟨11⟩ })] }
  let p : Priority.State := { policy := {}, held := mode == "held", firstPage := channels page }
  let e : Channels.Effect Nat := .readState ⟨number token⟩ ⟨number id⟩
  let pending := (pendingAmong state p.firstPage).map fun c => toString c.id
  let reset := (startsReset state e).map fun c => toString c.id
  let origin := reset.getD "-"
  let work := String.intercalate "," pending
  s!"{work}/{origin}/{holdsChannelEffect p state e}"

private def history (mode : String) : String :=
  let sources : List History.Source := [.preload, .opener, .view, .sparse, .thread, .validation]
  let entry : History.Entry := { key := ⟨42, none, 0⟩, direction := .around 20, count := 30 }
  String.intercalate "," (sources.map fun src =>
    let start : History.Stepped Nat := History.initial.stepHeld (mode == "held") (.wanted src entry)
    let stop := start.state.stepHeld true (.unwanted src entry)
    s!"{start.effects.size}:{start.state.wanted.length}:{stop.effects.size}")

private def outbox (mode kind : String) : String :=
  let tags : List Outbox.Tag := [.savedGifs, .chatListFilters, .installedStickers, .installedMasks,
                                 .installedEmoji, .localization, .appLog]
  String.intercalate "," (tags.map fun tag =>
    let e : Outbox.Entry := ⟨⟨tag, .global⟩, 7, 7⟩
    let result : Outbox.Stepped Nat := Outbox.initial.stepHeld (mode == "held") (.added e (kind == "pull"))
    s!"{result.effects.size}:{result.state.running.length}:{result.state.wanted.length}")

private def readFlow (commands : List String) : String := Id.run do
  let key : ReadState.Key := ⟨5, some 72⟩
  let mut state := ReadState.initial
  let mut events : Array String := #[]
  for command in commands do
    let input : ReadState.Input Nat := match command with
      | "validate" | "open" => .validate key 25
      | "push" => .changed key 31
      | "fail" => .answered ⟨0⟩ (.failed .transient)
      | "retry" => .timerFired ⟨1⟩
      | "pushed" => .answered ⟨0⟩ (.pushed 9)
      | "supersede" => .committed ⟨1⟩ .superseded
      | "newer" => .changed key 38
      | "behind" => .answered ⟨0⟩ (.state 24 1)
      | "equal" => .answered ⟨0⟩ (.state 25 1)
      | "commit" => .committed ⟨1⟩ .applied
      | "drop" => .dropped key
      | _ => panic! "unknown read input"
    let result := state.stepHeld (command != "open") input
    state := result.state
    let names := result.effects.toList.map fun e => match e with
      | .send t _ .validate => s!"check{t.n}"
      | .send t _ (.push mark) => s!"push{t.n}={mark}"
      | .commit t _ => s!"commit{t.n}"
      | .cancel t => s!"cancel{t.n}"
      | .startTimer t ms => s!"timer{t.n}={ms}"
    events := events.push (if names.isEmpty then "-" else String.intercalate "+" names)
  return String.intercalate "|" events.toList ++ s!"/{state.running.length}/{state.wanted.length}"

private def historyFlow (commands : List String) : String := Id.run do
  let preload : History.Entry := { key := ⟨42, none, 0⟩, direction := .around 20, count := 30 }
  let view := { preload with direction := .around 70 }
  let mut state : History.State Nat := History.initial
  let mut events : Array String := #[]
  for command in commands do
    let input : History.Input Nat := match command with
      | "preload" | "released" => .wanted .preload preload
      | "view" => .wanted .view view
      | "close" => .unwanted .view view
      | "withdraw" => .unwanted .preload preload
      | "answer" => .answered ⟨0⟩ (.page 9 [20] none none false)
      | "stored" => .committed ⟨1⟩ .applied
      | _ => panic! "unknown history input"
    let result := state.stepHeld (command != "released") input
    state := result.state
    let names := result.effects.toList.map fun e => match e with
      | .send t entry _ => match entry.direction with
        | .around n => s!"send{t.n}={n}"
        | _ => "range"
      | .cancel t => s!"cancel{t.n}"
      | .commit t _ => s!"commit{t.n}"
      | .startTimer t ms => s!"timer{t.n}={ms}"
      | _ => "other"
    events := events.push (if names.isEmpty then "-" else String.intercalate "+" names)
  return String.intercalate "|" events.toList ++ s!"/{state.running.length}/{state.wanted.length}/{state.paused.length}"

private def observe (arg : String) : String :=
  match arg.splitOn " " with
  | ["channels", mode, page, id, token] => channelView mode page id token
  | ["history", mode] => history mode
  | ["outbox", mode, kind] => outbox mode kind
  | "fills" :: commands => historyFlow commands
  | "reads" :: commands => readFlow commands
  | mode :: cap :: commands => timeline mode cap commands
  | _ => "invalid"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)

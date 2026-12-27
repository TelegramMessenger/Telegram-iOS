import SyncCore.One.Step

open SyncCore SyncCore.One

private def hole (s : String) : Option ChatList.Hole := do
  let [folder, date, message, peer] := s.splitOn "." | none
  return ⟨← folder.toNat?, ⟨← date.toNat?, ← message.toNat?, ← peer.toNat?⟩⟩

private def optNat (s : String) : Option (Option Nat) :=
  if s == "-" then some none else s.toNat?.map some

private def position (s : String) : Option (Position String) := do
  let [id, pts, invalid, reachable, server, source] := s.splitOn "." | none
  let invalidated ← optNat invalid
  let stored := (← optNat pts).map fun n => Channels.ChannelState.mk n invalidated
  return ⟨⟨← id.toNat?⟩, stored, reachable == "1", ← optNat server, source⟩

private def commit : String → Option ChatList.CommitResult
  | "done" => some .applied
  | "gone" => some .holeGone
  | _ => none

private def chat (fields : List String) : Option (ChatList.Input String) := do
  match fields with
  | ["want", h] => return .wanted (← hole h)
  | ["drop", h] => return .unwanted (← hole h)
  | ["page", t, content] => return .answered ⟨← t.toNat?⟩ (.page content)
  | ["same", t] => return .answered ⟨← t.toNat?⟩ .notModified
  | ["stale", t] => return .answered ⟨← t.toNat?⟩ .stale
  | ["fail", t] => return .answered ⟨← t.toNat?⟩ (.failed .transient)
  | ["wait", t, n] => return .answered ⟨← t.toNat?⟩ (.failed (.floodWait (← n.toNat?)))
  | ["deny", t, c, msg] => return .answered ⟨← t.toNat?⟩ (.failed (.definite (← c.toNat?) msg))
  | ["timer", t] => return .timerFired ⟨← t.toNat?⟩
  | [result, t] => return .committed ⟨← t.toNat?⟩ (← commit result)
  | _ => none

private def action (fields : List String) : Option (Input String) := do
  match fields with
  | ["run"] => return .run
  | ["wake"] => return .host .wake
  | ["foreground"] => return .host .foreground
  | ["stored", present] => return .host (.storedStateRead (present == "1") none)
  | "holes" :: present :: hs => return .host (.storedStateRead (present == "1") (some (← hs.mapM hole).toArray))
  | "write" :: tag :: result :: t :: ps =>
    let x := ChatList.Input.committed (H := String) ⟨← t.toNat?⟩ (← commit result)
    return .host (.pageCommitted (.chatList x) tag (← ps.mapM position))
  | tag :: args => return .post (.chatList (← chat args)) tag
  | _ => none

private def describe (h : ChatList.Hole) : String :=
  s!"{h.folder}.{h.index.timestamp}.{h.index.messageId}.{h.index.peer}"

private def snapshot (s : ChatList.State) : String :=
  let active := match s.running with
    | none => "-"
    | some (.request t h n) => s!"r{t.n}:{describe h}:{n}"
    | some (.commit t h) => s!"c{t.n}:{describe h}"
  let waits := s.waiting.map fun w =>
    s!"{describe w.hole}:{(w.timer.map fun t => toString t.n).getD "-"}:{w.failures}"
  s!"{s.token.n}[{String.intercalate "," (s.wanted.map describe)}][{active}][{String.intercalate "," waits}]"

private def showOpt (n : Option Nat) := (n.map toString).getD "-"

private def effect : Effect String → String
  | .more => "more"
  | .readStoredStateForStart => "store"
  | .wake u c => s!"wake:{showOpt u}:{showOpt c}"
  | .machine (.chatList (.send t h)) => s!"send:{t.n}:{describe h}"
  | .machine (.chatList (.commit t p)) => s!"commit:{t.n}:{describe p.hole}:{reprStr p.content}"
  | .machine (.chatList (.cancel t)) => s!"cancel:{t.n}"
  | .machine (.channels (.readState t c)) => s!"read:{t.n}:{c.id}"
  | e => s!"effect:{e.ctorIdx}"

private def compact (s : String) :=
  String.intercalate " " ((s.replace "\n" " ").splitOn " " |>.filter (· != ""))

private def observe (arg : String) : Option String := do
  let header :: commands := arg.splitOn ";" | none
  let [kind, gap, limit, cap, scale, wall, up, connected] := header.splitOn ":" | none
  let policy ← match kind with
    | "main" => some Account.PolicyKind.mainApp
    | "ext" => some Account.PolicyKind.notificationExtension
    | _ => none
  let config : Config := ⟨policy, ← gap.toNat?, ← limit.toNat?, ← cap.toNat?, ← scale.toNat?⟩
  let mut clock : Clock := ⟨← wall.toNat?, ← up.toNat?, ← connected.toNat?⟩
  let mut state : State String := One.initial config
  let mut saved : Option (State String) := none
  let mut output := #[]
  for command in commands do
    match command.splitOn ":" with
    | ["clock", w, u, c] => clock := ⟨← w.toNat?, ← u.toNat?, ← c.toNat?⟩
    | ["save"] => saved := some state
    | ["restore"] => state ← saved
    | ["list"] => output := output.push (snapshot state.sync.chatList)
    | ["queue"] =>
      let g := state.glue
      output := output.push s!"{g.pending.length}/{g.beforeStart.length}/{g.paced.length}/{state.settleTimers}"
    | ["head"] => output := output.push (compact (reprStr state.head))
    | ["envelope"] =>
      let some p := state.next | none
      output := output.push (compact (reprStr p.input))
    | ["preview"] =>
      let some p := state.next | none
      output := output.push (compact (reprStr (state.stepMachine p.input).effects))
    | ["next"] =>
      let some p := state.next | none
      let .chatList i := p.input | none
      output := output.push (compact (reprStr i))
    | fields =>
      let result := state.step clock (← action fields)
      state := result.state
      output := output.push ("[" ++ String.intercalate "," (result.effects.toList.map effect) ++ "]")
  return String.intercalate "|" output.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    let some value := observe arg | throw (IO.userError arg)
    IO.println value

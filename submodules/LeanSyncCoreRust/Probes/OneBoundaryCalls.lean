import SyncCore.One.Host

open SyncCore SyncCore.One SyncCore.One.Host

private def flag : String → Option Bool
  | "1" => some true
  | "0" => some false
  | _ => none

private def optionalNat (s : String) : Option (Option Nat) :=
  if s == "-" then some none else s.toNat?.map some

private def numbers (s : String) : Option (List Nat) :=
  if s == "-" then some [] else (s.splitOn ".").mapM String.toNat?

private def configClock (fields : List String) : Option (Config × Clock) := do
  let [kind, gap, limit, cap, scale, wall, up, connected] := fields | none
  let policy ← match kind with
    | "main" => some Account.PolicyKind.mainApp
    | "ext" => some Account.PolicyKind.notificationExtension
    | _ => none
  return (⟨policy, ← gap.toNat?, ← limit.toNat?, ← cap.toNat?, ← scale.toNat?⟩,
    ⟨← wall.toNat?, ← up.toNat?, ← connected.toNat?⟩)

private def position (s : String) : Option (Position Nat) := do
  let [id, stored, invalid, reachable, pts, source] := s.splitOn "." | none
  let invalidated ← optionalNat invalid
  let state := (← optionalNat stored).map fun p => Channels.ChannelState.mk p invalidated
  return ⟨⟨← id.toNat?⟩, state, ← flag reachable, ← optionalNat pts, ← source.toNat?⟩

private def chatHole (s : String) : Option ChatList.Hole := do
  let [folder, time, msg, peer] := s.splitOn "." | none
  return ⟨← folder.toNat?, ⟨← time.toNat?, ← msg.toNat?, ← peer.toNat?⟩⟩

private def topicHole (s : String) : Option TopicList.Hole := do
  match s.splitOn "." with
  | [peer] => return ⟨← peer.toNat?, none⟩
  | [peer, time, msg, thread] => return ⟨← peer.toNat?, some ⟨← time.toNat?, ← msg.toNat?, ← thread.toNat?⟩⟩
  | _ => none

private def simpleInput (fields : List String) : Option (Input H) := do
  match fields with
  | ["run"] => return .run
  | ["stored", has] => return .host (.storedStateRead (← flag has) none)
  | "holes" :: has :: holes => return .host (.storedStateRead (← flag has) (some (← holes.mapM chatHole).toArray))
  | ["owed", ids] => return .host (.owedResets ((← numbers ids).map ChannelId.mk))
  | ["named", fromAccount, ids] => return .host (.namedResets ((← numbers ids).map ChannelId.mk) [] (← flag fromAccount))
  | _ => none

private def parseCall (fields : List String) : Option (Input Nat) := do
  match fields with
  | ["chat", tag, h] => return .post (.chatList (.wanted (← chatHole h))) (← tag.toNat?)
  | ["topic", tag, h] => return .post (.topicList (.wanted (← topicHole h))) (← tag.toNat?)
  | ["answer", tag, token, content] =>
    let answer := match ← optionalNat content with
      | some n => ChatList.Answer.page n
      | none => .notModified
    return .post (.chatList (.answered ⟨← token.toNat?⟩ answer)) (← tag.toNat?)
  | ["topics", tag, token, content, missing] =>
    return .post (.topicList (.answered ⟨← token.toNat?⟩ (.page (← content.toNat?) (← numbers missing)))) (← tag.toNat?)
  | ["confirmed", tag, token, h, gone] =>
    return .post (.topicList (.confirmed ⟨← token.toNat?⟩ (← topicHole h) (← numbers gone))) (← tag.toNat?)
  | ["read", tag, token, pts, invalid] =>
    let invalidated ← optionalNat invalid
    let state := (← optionalNat pts).map fun p => Channels.ChannelState.mk p invalidated
    return .post (.channels (.stateRead ⟨← token.toNat?⟩ state)) (← tag.toNat?)
  | "page" :: kind :: tag :: token :: result :: positions =>
    let t : Token := ⟨← token.toNat?⟩
    let commit ← match kind, result with
      | "chat", "applied" => some (Sync.Input.chatList (H := Nat) (.committed t .applied))
      | "chat", "gone" => some (.chatList (.committed t .holeGone))
      | "topic", "applied" => some (.topicList (.committed t .applied))
      | "topic", "moved" => some (.topicList (.committed t .boundaryMoved))
      | _, _ => none
    return .host (.pageCommitted commit (← tag.toNat?) (← positions.mapM position))
  | _ => simpleInput fields

private def nums (xs : List Nat) := String.intercalate "." (xs.map toString)

private def effectText (showH : H → String) : Effect H → String
  | .more => "more"
  | .readStoredStateForStart => "store?"
  | .machine (.channels (.readState t c)) => s!"read:{t.n}:{c.id}"
  | .machine (.channels (.send t (.difference c pts limit))) => s!"diff:{t.n}:{c.id}:{pts}:{limit}"
  | .machine (.channels (.send t (.dialog c))) => s!"dialog:{t.n}:{c.id}"
  | .machine (.chatList (.send t h)) => s!"chat:{t.n}:{h.folder}:{h.index.peer}"
  | .machine (.chatList (.commit t p)) => s!"write:{t.n}:{p.hole.index.peer}:{(p.content.map showH).getD "-"}"
  | .machine (.topicList (.send t h)) => s!"topic:{t.n}:{h.peer}"
  | .machine (.topicList (.confirm t h ids)) => s!"check:{t.n}:{h.peer}:{nums ids}"
  | .machine (.topicList (.commit t p)) => s!"save:{t.n}:{p.hole.peer}:{showH p.content}:{nums p.removed}"
  | _ => "other"

private def effectsText (showH : H → String) (effects : Array (Effect H)) : String :=
  "[" ++ String.intercalate "," (effects.toList.map (effectText showH)) ++ "]"

private def headText (showH : H → String) : Option (Head H) → String
  | none => "-"
  | some (.posted tag) => "tag:" ++ showH tag
  | some (.made d) => reprStr d
  | some (.fired d t) => s!"{reprStr d}:{t.n}"
  | some .launched => "launched"

private def hostCall (clock : Clock) (s : State Handle) (cmd : String) : Option (State Handle × String) := do
  match cmd.splitOn ":" with
  | ["probe"] =>
    let p := oneProbe s
    return (s, s!"{p.started}:{p.pendingEmpty}:{oneChannelContextPending s}:{nums (p.pageChannels.toList.map (·.id))}")
  | ["head"] => return (s, headText (fun _ => "handle") (oneHead s))
  | ["reset", t, c] => return (s, toString (oneResetRead s ⟨← t.toNat?⟩ ⟨← c.toNat?⟩))
  | fields =>
    let (next, effects) := oneStep s clock (← simpleInput fields)
    return (next, effectsText (fun _ => "handle") effects)

@[noinline, nospecialize]
private def display [Repr α] (x : α) : String :=
  String.intercalate " " (((reprStr x).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def same [DecidableEq α] (x y : α) : Bool := decide (x = y)

private def historyCommit (arg : String) : Option (MachineEffect Nat) := do
  let [t, peer, thread, space, a, b, count, shape, payload, lo, hi, gone] := arg.splitOn "/" | none
  let [i, s, m, r, v, o] ← (shape.splitOn ".").mapM flag | none
  let entry : History.Entry := ⟨⟨← peer.toNat?, ← optionalNat thread, ← space.toNat?⟩,
    .range (← a.toNat?) (← b.toNat?), ← count.toNat?, ⟨i, s, m, r, v, o⟩⟩
  let plan : History.Plan Nat := ⟨entry, ← optionalNat payload, (← lo.toNat?, ← hi.toNat?), ← numbers gone⟩
  return MachineEffect.of (.history (.commit ⟨← t.toNat?⟩ plan))

private def call (clock : Clock) (s : State Nat) (cmd : String) : Option (State Nat × String) := do
  match cmd.splitOn ":" with
  | ["head"] => return (s, headText toString s.head)
  | ["queue"] => return (s, s!"{s.glue.pending.length}:{s.glue.beforeStart.length}:{s.glue.paced.length}")
  | ["next"] => return (s, display s.next)
  | ["position", raw] => return (s, display (← position raw))
  | "show" :: fields => return (s, display (← parseCall fields))
  | ["history", a, b] =>
    let x ← historyCommit a
    let y ← historyCommit b
    let .history e := x | none
    let .history f := y | none
    let .commit _ p := e | none
    let .commit _ q := f | none
    return (s, s!"{same x y}:{same e f}:{same p q}:{p.closed.lo}:{p.closed.hi}:{nums p.gone}")
  | ["callback", a, b] =>
    let .host x ← parseCall (a.splitOn "/") | none
    let .host y ← parseCall (b.splitOn "/") | none
    return (s, s!"{same x y}:{display x}")
  | ["equal", a, b] =>
    let x ← parseCall (a.splitOn "/")
    let y ← parseCall (b.splitOn "/")
    return (s, toString (same x y))
  | fields =>
    let result := s.step clock (← parseCall fields)
    return (result.state, effectsText toString result.effects)

private def execute (start : State H) (step : State H → String → Option (State H × String))
    (commands : List String) : Option String := do
  let mut state := start
  let mut output := #[]
  for command in commands do
    let (next, text) ← step state command
    state := next
    output := output.push text
  return String.intercalate "|" output.toList

private def observeCalls (arg : String) : Option String := do
  let header :: commands := arg.splitOn ";" | none
  let mode :: fields := header.splitOn ":" | none
  let (config, clock) ← configClock fields
  match mode with
  | "host" => execute (oneInitial config) (hostCall clock) commands
  | "step" => execute (One.initial config) (call clock) commands
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observeCalls arg | throw (IO.userError arg)
    IO.println result

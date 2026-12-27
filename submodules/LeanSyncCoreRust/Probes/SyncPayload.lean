import SyncCore.Sync

open SyncCore

private def token (s : String) : Option Token := do
  return ⟨← s.toNat?⟩

private def optionalNat (s : String) : Option (Option Nat) :=
  if s == "-" then some none else s.toNat?.map some

private def natList (s : String) : Option (List Nat) :=
  if s == "-" then some [] else (s.splitOn ",").mapM String.toNat?

private def boolOf : String → Option Bool
  | "0" => some false
  | "1" => some true
  | _ => none

private def timerInput (domain : String) (t : Token) : Option (Sync.Input (List Nat)) :=
  match domain with
  | "account" => some (.account (.timerFired t))
  | "channels" => some (.channels (.timerFired t))
  | "chatList" => some (.chatList (.timerFired t))
  | "history" => some (.history (.timerFired t))
  | "topicList" => some (.topicList (.timerFired t))
  | "readState" => some (.readState (.timerFired t))
  | "outbox" => some (.outbox (.timerFired t))
  | "priority" => some (.priority (.timerFired t))
  | "refs" => some (.refs (.timerFired t))
  | "counters" => some (.counters (.timerFired t))
  | "refresh" => some (.refresh (.timerFired t))
  | _ => none

private def timerEffect (domain : String) (t : Token) (ms : Nat) : Option (Sync.Effect (List Nat)) :=
  match domain with
  | "account" => some (.account (.startTimer t ms))
  | "channels" => some (.channels (.startTimer t ms))
  | "chatList" => some (.chatList (.startTimer t ms))
  | "history" => some (.history (.startTimer t ms))
  | "topicList" => some (.topicList (.startTimer t ms))
  | "readState" => some (.readState (.startTimer t ms))
  | "outbox" => some (.outbox (.startTimer t ms))
  | "priority" => some (.priority (.startTimer t ms))
  | "refs" => some (.refs (.startTimer t ms))
  | "counters" => some (.counters (.startTimer t ms))
  | "refresh" => some (.refresh (.startTimer t ms))
  | _ => none

private def chatHole (folder date id peer : String) : Option ChatList.Hole := do
  return ⟨← folder.toNat?, ⟨← date.toNat?, ← id.toNat?, ← peer.toNat?⟩⟩

private def inputOf (s : String) : Option (Sync.Input (List Nat)) := do
  match s.splitOn ":" with
  | [domain, "timer", t] => timerInput domain (← token t)
  | ["account", "launch"] => return .account .launched
  | ["account", "push", source] => return .account (.pushed #[.coveredReset] (← natList source))
  | ["account", "poll", t, limit] => return .account (.pollInputs (← token t) ⟨none, ← optionalNat limit⟩)
  | ["channels", "open", id] => return .channels (.opened ⟨← id.toNat?⟩)
  | ["channels", "reset", ids, fromAccount] =>
    return .channels (.resetAsked ((← natList ids).map fun id => ⟨id⟩) (← boolOf fromAccount))
  | ["chatList", "want", folder, date, id, peer] =>
    return .chatList (.wanted (← chatHole folder date id peer))
  | ["chatList", "drop", folder, date, id, peer] =>
    return .chatList (.unwanted (← chatHole folder date id peer))
  | ["history", "want", peer, first, last, count] =>
    return .history (.wanted .view ⟨⟨← peer.toNat?, none, 0⟩,
      .range (← first.toNat?) (← last.toNat?), ← count.toNat?, {}⟩)
  | ["history", "candidates", t, ids] => return .history (.candidates (← token t) (← natList ids))
  | ["topicList", "want", peer] => return .topicList (.wanted ⟨← peer.toNat?, none⟩)
  | ["topicList", "answer", t, content, ids] =>
    return .topicList (.answered (← token t) (.page (← natList content) (← natList ids)))
  | ["readState", "change", peer, thread, mark] =>
    return .readState (.changed ⟨← peer.toNat?, ← optionalNat thread⟩ (← mark.toNat?))
  | ["readState", "drop", peer, thread] =>
    return .readState (.dropped ⟨← peer.toNat?, ← optionalNat thread⟩)
  | ["outbox", "add", peer, first, last, pull] =>
    return .outbox (.added ⟨⟨.viewedStories, .peer (← peer.toNat?)⟩, ← first.toNat?, ← last.toNat?⟩ (← boolOf pull))
  | ["priority", "start"] => return .priority .chainStarted
  | ["priority", "page", channels, hole, pending] =>
    return .priority (.firstPage ((← natList channels).map fun id => ⟨id⟩)
      (← boolOf hole) ((← natList pending).map fun id => ⟨id⟩))
  | ["refs", "want", peer, generation, visible] =>
    return .refs (.wanted ⟨← peer.toNat?, .story⟩ (← generation.toNat?) (← boolOf visible))
  | ["refs", "answer", t, content] => return .refs (.answered (← token t) (.resolved (← natList content)))
  | ["counters", "read", peer, thread, version] =>
    return .counters (.readAll ⟨← peer.toNat?, ← optionalNat thread, .reaction⟩ (← version.toNat?))
  | ["refresh", "hold", on] => return .refresh (.held (← boolOf on))
  | ["refresh", "answer", t, next] => return .refresh (.answered (← token t) (← optionalNat next))
  | _ => none

private def effectOf (s : String) : Option (Sync.Effect (List Nat)) := do
  match s.splitOn ":" with
  | [domain, "timer", t, ms] => timerEffect domain (← token t) (← ms.toNat?)
  | ["account", "dispatch", t, events] =>
    let payload ← (events.splitOn ";").mapM natList
    return .account (.dispatch (← token t) payload.toArray)
  | ["channels", "read", t, id] => return .channels (.readState (← token t) ⟨← id.toNat?⟩)
  | ["chatList", "send", t, folder, date, id, peer] =>
    return .chatList (.send (← token t) (← chatHole folder date id peer))
  | ["history", "cancel", t] => return .history (.cancel (← token t))
  | ["topicList", "confirm", t, peer, ids] =>
    return .topicList (.confirm (← token t) ⟨← peer.toNat?, none⟩ (← natList ids))
  | ["readState", "send", t, peer, thread, mark] =>
    return .readState (.send (← token t) ⟨← peer.toNat?, ← optionalNat thread⟩ (.push (← mark.toNat?)))
  | ["outbox", "send", t, peer, first, last] =>
    return .outbox (.send (← token t) ⟨⟨.viewedStories, .peer (← peer.toNat?)⟩, ← first.toNat?, ← last.toNat?⟩)
  | ["priority", "release", capped] => return .priority (.release .background (← boolOf capped))
  | ["refs", "send", t, peer, gen] =>
    return .refs (.send (← token t) ⟨← peer.toNat?, .story⟩ ⟨← gen.toNat?⟩)
  | ["counters", "send", t, peer, thread, version] =>
    return .counters (.send (← token t) (.readAll ⟨← peer.toNat?, ← optionalNat thread, .reaction⟩ (← version.toNat?)))
  | ["refresh", "send", t, hash] =>
    return .refresh (.send (← token t) .appConfiguration (← boolOf hash))
  | _ => none

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def equivalent [DecidableEq α] (a b : α) : String :=
  toString (decide (a = b))

private def runFlow (actions : List String) : Option String := do
  let mut state : Sync.State (List Nat) := Sync.initial {} {}
  let mut outputs := []
  for action in actions do
    let next := state.step (← inputOf action)
    outputs := render next.effects :: outputs
    state := next.state
  return String.intercalate " | " outputs.reverse

private def observe (argument : String) : Option String := do
  match argument.splitOn "|" with
  | ["input", sample] => return render (← inputOf sample)
  | ["effect", sample] => return render (← effectOf sample)
  | ["sameInput", a, b] => return equivalent (← inputOf a) (← inputOf b)
  | ["sameEffect", a, b] => return equivalent (← effectOf a) (← effectOf b)
  | "flow" :: inputs => runFlow inputs
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result

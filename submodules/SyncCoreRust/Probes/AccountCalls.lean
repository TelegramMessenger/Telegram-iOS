import SyncCore.Account.Step

open SyncCore SyncCore.Account

@[noinline, nospecialize]
private def observeVia (f : α → β) (x : α) := f x

private def opt (s : String) (parse : String → Option α) : Option (Option α) :=
  if s == "-" then some none else (parse s).map some

private def cursor (s : String) : Option AccountState := do
  let [p, q, d, n] := s.splitOn "." | none
  return ⟨← p.toNat?, ← q.toNat?, ← d.toNat?, ← n.toNat?⟩

private def records (s : String) (parse : String → Option α) : Option (Array α) := do
  if s == "-" then return #[]
  return (← (s.splitOn "+").mapM parse).toArray

private def message (s : String) : Option (MessageRecord Nat) := do
  let [kind, peer, id, date, edit, body] := s.splitOn "." | none
  let n ← peer.toNat?
  let p : PeerId ← match kind with
    | "u" => some (.user ⟨n⟩)
    | "c" => some (.chat ⟨n⟩)
    | "h" => some (.channel ⟨n⟩)
    | _ => none
  return ⟨⟨p, ← id.toNat?⟩, ← date.toNat?, ← opt edit String.toNat?, ← body.toNat?⟩

private def update (s : String) : Option (UpdateRecord Nat) := do
  let [span, kind, payload, body] := s.splitOn "/" | none
  let range ← opt span fun raw => do
    let [last, count] := raw.splitOn "." | none
    return Span.mk (← last.toNat?) (← count.toNat?)
  let k : UpdateKind Nat ← match kind with
    | "edit" => (message payload).map UpdateKind.edit
    | "new" => (message payload).map UpdateKind.newMessage
    | "delete" => ((payload.splitOn ".").mapM String.toNat?).map fun ids => .delete ids.toArray
    | "web" => some .webPage
    | "other" => some .other
    | _ => none
  return ⟨range, k, ← body.toNat?⟩

private def token (s : String) := s.toNat?.map Token.mk

private def input (args : List String) : Option (Input Nat) := do
  match args with
  | ["launch"] => return .launched
  | ["store", v] => return .storeChanged (← opt v cursor)
  | ["pts", src, peers, updates] =>
    return .pushed #[.withPts (← records updates update) (← peers.toNat?)] (← src.toNat?)
  | ["dated", src, peers, date, updates] =>
    return .pushed #[.withDate (← records updates update) (← date.toNat?) (← peers.toNat?)] (← src.toNat?)
  | ["read", t, v, limit] => return .pollInputs (← token t) ⟨← opt v cursor, ← opt limit String.toNat?⟩
  | ["page", t, v] => return .answered (← token t) (.firstPage (← cursor v))
  | ["long", t, p] => return .answered (← token t) (.differenceTooLong (← p.toNat?))
  | ["empty", t, d, n, h] => return .answered (← token t) (.differenceEmpty (← d.toNat?) (← n.toNat?) (← h.toNat?))
  | [kind, t, v, h, ms, us] =>
    let make ← match kind with
      | "full" => some (Answer.difference (H := Nat))
      | "slice" => some (Answer.differenceSlice (H := Nat))
      | _ => none
    return .answered (← token t) (make (← records ms message) (← records us update) (← cursor v) (← h.toNat?))
  | ["fail", t] => return .answered (← token t) (.failed .transient)
  | ["flood", t, seconds] => return .answered (← token t) (.failed (.floodWait (← seconds.toNat?)))
  | ["rpc", t, code, desc] => return .answered (← token t) (.failed (.definite (← code.toNat?) desc))
  | ["timer", t] => return .timerFired (← token t)
  | ["reset", t, v] => return .resetDone (← token t) (← opt v cursor)
  | ["apply", t, e, force] => return .committed (← token t) (.applied (← opt e String.toNat?) (force == "1"))
  | ["reject", t, v] => return .committed (← token t) (.rejected (← opt v cursor))
  | ["drop", t] => return .committed (← token t) .discarded
  | ["chain", t, taken] => return .chainEnded (← token t) (taken == "1")
  | ["channels", e] => return .channelResetsEnded (← opt e String.toNat?)
  | ["receipt", t, e] => return .dispatched (← token t) (← opt e String.toNat?)
  | ["custom", id] => return .customAdded (← id.toNat?)
  | ["done", t] => return .customDone (← token t)
  | ["barrier", id] => return .barrierAdded (← id.toNat?)
  | ["remove", id] => return .barrierRemoved (← id.toNat?)
  | ["probe", t] => return .probed (← token t)
  | ["replay", h] => return .prebuiltAdded (← h.toNat?)
  | _ => none

private def callback (s : State Nat) : Input Nat → Option (Stepped Nat)
  | .pollInputs _ v => some (s.onPollInputs v)
  | .answered _ a => some (s.onAnswered a)
  | .committed _ result => some (s.onCommitted result)
  | .timerFired _ => some s.onTimer
  | .resetDone _ v => some (s.onResetDone v)
  | .chainEnded _ taken => some (s.onChainEnded taken)
  | .dispatched _ e => some (s.onDispatched e)
  | .customDone _ => some s.onCustomDone
  | .probed _ => some s.onProbed
  | _ => none

private def extensionCallback (s : State Nat) : Input Nat → Option (Stepped Nat)
  | .pollInputs _ v => some (s.extensionOnPollInputs v)
  | .answered _ a => some (s.extensionOnAnswered a)
  | .committed _ result => some (s.extensionOnCommitted result)
  | _ => none

private def showCursor (v : AccountState) := s!"{v.pts}.{v.qts}.{v.date}.{v.seq}"

private def showOpt (v : Option α) (f : α → String) := (v.map f).getD "-"

private def join (xs : Array α) (f : α → String) := String.intercalate "+" (xs.toList.map f)

private def showMessage (m : MessageRecord Nat) : String :=
  let peer := match m.key.peer with
    | .user u => s!"u.{u.id}"
    | .chat c => s!"c.{c.id}"
    | .channel h => s!"h.{h.id}"
  s!"{peer}.{m.key.id}.{m.date}.{showOpt m.editDate toString}.{m.content}"

private def showUpdate (u : UpdateRecord Nat) : String :=
  let range := showOpt u.span fun r => s!"{r.last}.{r.count}"
  let kind := match u.kind with
    | .edit m => "edit/" ++ showMessage m
    | .newMessage m => "new/" ++ showMessage m
    | .delete ids => "delete/" ++ String.intercalate "." (ids.toList.map toString)
    | .webPage => "web/-"
    | .other => "other/-"
  s!"{range}/{kind}/{u.content}"

private def effect : Effect Nat → String
  | .readPollInputs t => s!"read{t.n}"
  | .send t (.getDifference v limit) => s!"diff{t.n}:{showCursor v}:{showOpt limit toString}"
  | .send t (.firstPage a b) => s!"page{t.n}:{a}.{b}"
  | .startTimer t delay => s!"timer{t.n}:{delay}"
  | .firstLaunchCommit t batch v => s!"install{t.n}:{batch.n}:{showCursor v}"
  | .waitBeforeReset t n => s!"wait{t.n}:{n}"
  | .resetAccount t p => s!"reset{t.n}:{p}"
  | .endChain t es => s!"end{t.n}:{join es toString}"
  | .dispatch t es => s!"send{t.n}:{join es toString}"
  | .replayPrebuilt t h => s!"replay{t.n}:{h}"
  | .probe t => s!"probe{t.n}"
  | .runCustom t id => s!"custom{t.n}:{id}"
  | .barrierPassed ids incoming => s!"pass:{join ids toString}:{join incoming toString}"
  | .status .idle => "idle"
  | .status .catchingUp => "catching"
  | .commit t p =>
    let basis := match p.guard with
      | .state v => showCursor v
      | .noState => "none"
      | .unguarded => "*"
    let origin := match p.origin with
      | .difference => "diff"
      | .batch => "batch"
    s!"{origin}Write{t.n}:{basis}>{showOpt p.state showCursor}:{join p.sources toString}:{join p.merges toString}:{join p.messages showMessage}:{join p.updates showUpdate}:{showOpt p.updatesDate toString}"

private def snapshot (s : State Nat) : String :=
  let running := s.queue.head?.bind (·.running)
  let current := showOpt running fun r => toString (observeVia Running.token r).n
  let status := match s.status with
    | .idle => "idle"
    | .catchingUp => "catching"
  let resets := match s.channelResets with
    | .none => "-"
    | .awaiting => "waiting"
    | .endedEarly e => "early:" ++ showOpt e toString
  s!"{current}/{(observeVia State.token s).n}/{s.queue.length}/{s.resets}/{status}/{showOpt s.stored showCursor}/{resets}/{join s.headEvents toString}"

private def run (arg : String) : Option String := do
  let mode :: actions := arg.splitOn "," | none
  let kind : PolicyKind ← match mode with
    | "app" => some .mainApp
    | "ext" => some .notificationExtension
    | _ => none
  let mut s : State Nat := initial { kind }
  let mut log := #[]
  for action in actions do
    match action.splitOn ":" with
    | ["state"] => log := log.push (snapshot s)
    | ["queue", id] => s := s.append (.custom (← id.toNat?))
    | ["start"] =>
      let next := s.start
      log := log ++ next.effects.map effect
      s := next.state
    | args =>
      let next ← match args with
        | "direct" :: rest => callback s (← input rest)
        | "extension" :: rest => extensionCallback s (← input rest)
        | _ => some (s.stepByPolicy (← input args))
      log := log ++ next.effects.map effect
      s := next.state
  return String.intercalate "|" log.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := run arg | throw (IO.userError arg)
    IO.println result

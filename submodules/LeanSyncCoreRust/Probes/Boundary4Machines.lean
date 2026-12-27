import SyncCore.Sync

open SyncCore

@[noinline, nospecialize]
private def clean (value : Std.Format) : String :=
  String.intercalate " " (((value.pretty 1000000).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def now {α : Type} (print : α → Nat → Std.Format) (x : α) : String := clean (print x 0)

@[noinline, nospecialize]
private def later {α : Type} (print : α → Nat → Std.Format) (x : α) : String := clean (print x (0 + 0))

@[noinline, nospecialize]
private def line {ε : Type} (say : ε → String) (effects : Array ε) : String :=
  if effects.isEmpty then "-" else String.intercalate " " (effects.toList.map say)

@[noinline, nospecialize]
private def consume {σ ι ε : Type} (step : σ → ι → σ × Array ε) (say : ε → String) : σ → List ι → List String → σ × List String
  | s, [], out => (s, out.reverse)
  | s, i :: rest, out =>
    let (t, effects) := step s i
    consume step say t rest (line say effects :: out)

@[noinline, nospecialize]
private def retain {σ ι ε : Type} (step : σ → ι → σ × Array ε) (say : ε → String) (full : σ → Nat → Std.Format)
    (shown : ι → Nat → Std.Format) : σ → List ι → List (σ × ι × Array ε × String × String × String) →
    σ × List (σ × ι × Array ε × String × String × String)
  | s, [], log => (s, log.reverse)
  | s, i :: rest, log =>
    let stepped := step s i
    let seen := (s, i, stepped.2, now full s, now shown i, line say stepped.2)
    retain step say full shown stepped.1 rest (seen :: log)

@[noinline, nospecialize]
private def audit {σ ι ε : Type} (say : ε → String) (full : σ → Nat → Std.Format) (shown : ι → Nat → Std.Format)
    (log : List (σ × ι × Array ε × String × String × String)) : Bool :=
  log.all fun (s, i, effects, state, input, printed) =>
    later full s == state && later shown i == input && line say effects == printed

@[noinline, nospecialize]
private def kept {σ ι ε : Type} (step : σ → ι → σ × Array ε) (say : ε → String) (full : σ → Nat → Std.Format)
    (shown : ι → Nat → Std.Format) (view : σ → String) (start : σ) (inputs : List ι) : String :=
  let (final, log) := retain step say full shown start inputs []
  let printed := String.intercalate ";" (log.map fun row => row.2.2.2.2.2)
  let held := now full final
  let shownView := view final
  let same := audit say full shown log && later full final == held
  printed ++ " # " ++ shownView ++ " # " ++ (if same then "unchanged" else "changed")

@[noinline, nospecialize]
private def once {σ ι ε : Type} (step : σ → ι → σ × Array ε) (say : ε → String) (full : σ → Nat → Std.Format)
    (view : σ → String) (start : σ) (inputs : List ι) : String :=
  let (final, out) := consume step say start inputs []
  let shownView := view final
  let length := (now full final).length
  String.intercalate ";" out ++ " # " ++ shownView ++ " # " ++ (if length > 0 then "unchanged" else "changed")

@[noinline, nospecialize]
private def holding {σ ι ε β : Type} (step : σ → ι → σ × Array ε) (say : ε → String) (pick : σ → β) (see : β → String) :
    σ → List ι → List (β × String) → List String → σ × List (β × String) × List String
  | s, [], log, out => (s, log, out.reverse)
  | s, i :: rest, log, out =>
    let field := pick s
    let seen := see field
    let stepped := step s i
    holding step say pick see stepped.1 rest ((field, seen) :: log) (line say stepped.2 :: out)

@[noinline, nospecialize]
private def watched {σ ι ε β : Type} (step : σ → ι → σ × Array ε) (say : ε → String) (pick : σ → β) (see : β → String)
    (view : σ → String) (start : σ) (inputs : List ι) : String :=
  let (final, log, out) := holding step say pick see start inputs [] []
  let shownView := view final
  let same := log.all fun (field, seen) => see field == seen
  String.intercalate ";" out ++ " # " ++ shownView ++ " # " ++ (if same then "unchanged" else "changed")

@[noinline, nospecialize]
private def loose {α : Type} (xs : List α) : List α := xs.foldl (fun acc x => x :: acc) []

@[noinline, nospecialize]
private def seen {α : Type} (print : α → Nat → Std.Format) (xs : List α) : String :=
  String.intercalate " " (xs.map fun x => now print x)

@[noinline, nospecialize]
private def seenOption {α : Type} (print : α → Nat → Std.Format) (x : Option α) : String :=
  match x with
  | some x => now print x
  | none => "-"

private def number (s : String) : Nat := s.toNat?.getD 0

private def joined (xs : List String) : String := String.intercalate "," xs

private def token (t : Token) : String := toString t.n

private def error (parts : List String) : RequestError :=
  match parts with
  | "t" :: _ => .transient
  | "w" :: seconds :: _ => .floodWait (number seconds)
  | "d" :: code :: _ => .definite (number code) "X"
  | _ => .transient

private def errorName : RequestError → String
  | .transient => "t"
  | .floodWait seconds => s!"w{seconds}"
  | .definite code _ => s!"d{code}"

private def readKey (k : String) : ReadState.Key :=
  match k.splitOn "~" with
  | [peer, thread] => ⟨number peer, some (number thread)⟩
  | _ => ⟨number k, none⟩

private def readKeyName (k : ReadState.Key) : String :=
  match k.thread with
  | some thread => s!"{k.peer}~{thread}"
  | none => toString k.peer

private def readInput (op : String) : ReadState.Input Nat :=
  match op.splitOn "." with
  | ["c", k, mark] => .changed (readKey k) (number mark)
  | ["v", k, mark] => .validate (readKey k) (number mark)
  | ["d", k] => .dropped (readKey k)
  | ["ap", t, content] => .answered ⟨number t⟩ (.pushed (number content))
  | ["as", t, mark, content] => .answered ⟨number t⟩ (.state (number mark) (number content))
  | "af" :: t :: parts => .answered ⟨number t⟩ (.failed (error parts))
  | ["k", t, "s"] => .committed ⟨number t⟩ .superseded
  | ["k", t, _] => .committed ⟨number t⟩ .applied
  | ["t", t] => .timerFired ⟨number t⟩
  | _ => .timerFired ⟨999⟩

private def readPlan : ReadState.Plan Nat → String
  | .pushed key mark content => s!"push,{readKeyName key},{mark},{content}"
  | .validated key mark content => s!"valid,{readKeyName key},{mark},{content}"
  | .rejected key mark cause => s!"reject,{readKeyName key},{mark},{errorName cause}"

private def readRequest : ReadState.Request → String
  | .push mark => s!"p{mark}"
  | .validate => "v"

private def readEffect : ReadState.Effect Nat → String
  | .send t key request => s!"s({token t},{readKeyName key},{readRequest request})"
  | .commit t plan => s!"c({token t},{readPlan plan})"
  | .startTimer t millis => s!"tm({token t},{millis})"
  | .cancel t => s!"x({token t})"

private def readWant (w : ReadState.Want) : String :=
  s!"{readKeyName w.key}:{w.mark}{if w.push then "p" else "v"}"

private def readView (s : ReadState.State) : String :=
  let running := s.running.map fun o =>
    s!"{token o.token}:{readWant o.want}:f{o.failures}{if o.stage == .request then "r" else "k"}"
  let waiting := s.waiting.map fun w => s!"{readKeyName w.key}:{(w.timer.map token).getD "-"}:f{w.failures}"
  s!"W[{joined (s.wanted.map readWant)}] R[{joined running}] B[{joined waiting}] n{s.nextToken}"

private def readStep (s : ReadState.State) (i : ReadState.Input Nat) : ReadState.State × Array (ReadState.Effect Nat) :=
  let r := s.step i
  (r.state, r.effects)

private def readState (mode : String) (inputs : List (ReadState.Input Nat)) : String :=
  let full := ReadState.instReprState.repr
  let shown := (inferInstance : Repr (ReadState.Input Nat)).reprPrec
  match mode with
  | "kept" => kept readStep readEffect full shown readView ReadState.initial inputs
  | "once" => once readStep readEffect full readView ReadState.initial inputs
  | "wanted" => watched readStep readEffect (fun s => s.wanted) (seen ReadState.instReprWant.repr) readView ReadState.initial inputs
  | "running" => watched readStep readEffect (fun s => s.running) (seen ReadState.instReprOp.repr) readView ReadState.initial inputs
  | "waiting" => watched readStep readEffect (fun s => s.waiting) (seen ReadState.instReprWaiting.repr) readView ReadState.initial inputs
  | "wants" => watched readStep readEffect (fun s => loose s.wanted) (seen ReadState.instReprWant.repr) readView ReadState.initial inputs
  | "ops" => watched readStep readEffect (fun s => loose s.running) (seen ReadState.instReprOp.repr) readView ReadState.initial inputs
  | _ => watched readStep readEffect (fun s => loose s.waiting) (seen ReadState.instReprWaiting.repr) readView ReadState.initial inputs

private def refKey (k : String) : Refs.Key := ⟨number k, .reply⟩

private def refsInput (op : String) : Refs.Input Nat :=
  match op.splitOn "." with
  | ["w", k, gen, visible] => .wanted (refKey k) (number gen) (visible == "1")
  | ["d", k] => .dropped (refKey k)
  | ["r", t, content] => .answered ⟨number t⟩ (.resolved (number content))
  | "af" :: t :: parts => .answered ⟨number t⟩ (.failed (error parts))
  | ["k", t, "o"] => .committed ⟨number t⟩ .tooOld
  | ["k", t, _] => .committed ⟨number t⟩ .applied
  | ["t", t] => .timerFired ⟨number t⟩
  | _ => .timerFired ⟨999⟩

private def refsPlan : Refs.Plan Nat → String
  | .resolved key gen content => s!"res,{key.peer},{gen},{content}"
  | .rejected key gen cause => s!"reject,{key.peer},{gen},{errorName cause}"

private def refsEffect : Refs.Effect Nat → String
  | .send t key request => s!"s({token t},{key.peer},g{request.gen})"
  | .commit t plan => s!"c({token t},{refsPlan plan})"
  | .startTimer t millis => s!"tm({token t},{millis})"
  | .cancel t => s!"x({token t})"

private def refsWant (w : Refs.Want) : String := s!"{w.key.peer}:{w.gen}{if w.visible then "v" else ""}"

private def refsView (s : Refs.State) : String :=
  let running := s.running.map fun o =>
    s!"{token o.token}:{refsWant o.want}:f{o.failures}{if o.stage == .request then "r" else "k"}"
  let waiting := s.waiting.map fun w => s!"{w.key.peer}:{(w.timer.map token).getD "-"}:f{w.failures}"
  s!"W[{joined (s.wanted.map refsWant)}] R[{joined running}] B[{joined waiting}] n{s.nextToken}"

private def refsStep (s : Refs.State) (i : Bool × Refs.Input Nat) : Refs.State × Array (Refs.Effect Nat) :=
  let r := s.stepHeld i.1 i.2
  (r.state, r.effects)

private def refsOp (op : String) : Bool × Refs.Input Nat :=
  if op.startsWith "h" then (true, refsInput (op.drop 1).toString) else (false, refsInput op)

private def refsShown (i : Bool × Refs.Input Nat) (level : Nat) : Std.Format :=
  (if i.1 then "held " else "free ") ++ (inferInstance : Repr (Refs.Input Nat)).reprPrec i.2 level

private def refs (mode : String) (inputs : List (Bool × Refs.Input Nat)) : String :=
  let full := Refs.instReprState.repr
  match mode with
  | "kept" => kept refsStep refsEffect full refsShown refsView Refs.initial inputs
  | "once" => once refsStep refsEffect full refsView Refs.initial inputs
  | "wanted" => watched refsStep refsEffect (fun s => s.wanted) (seen Refs.instReprWant.repr) refsView Refs.initial inputs
  | "running" => watched refsStep refsEffect (fun s => s.running) (seen Refs.instReprOp.repr) refsView Refs.initial inputs
  | "waiting" => watched refsStep refsEffect (fun s => s.waiting) (seen Refs.instReprWaiting.repr) refsView Refs.initial inputs
  | "wants" => watched refsStep refsEffect (fun s => loose s.wanted) (seen Refs.instReprWant.repr) refsView Refs.initial inputs
  | "ops" => watched refsStep refsEffect (fun s => loose s.running) (seen Refs.instReprOp.repr) refsView Refs.initial inputs
  | _ => watched refsStep refsEffect (fun s => loose s.waiting) (seen Refs.instReprWaiting.repr) refsView Refs.initial inputs

private def chatHole (ts : String) : ChatList.Hole := ⟨0, ⟨number ts, 1, 1⟩⟩

private def chatInput (op : String) : ChatList.Input Nat :=
  match op.splitOn "." with
  | ["w", ts] => .wanted (chatHole ts)
  | ["u", ts] => .unwanted (chatHole ts)
  | ["pg", t, content] => .answered ⟨number t⟩ (.page (number content))
  | ["nm", t] => .answered ⟨number t⟩ .notModified
  | ["st", t] => .answered ⟨number t⟩ .stale
  | "af" :: t :: parts => .answered ⟨number t⟩ (.failed (error parts))
  | ["k", t, "g"] => .committed ⟨number t⟩ .holeGone
  | ["k", t, _] => .committed ⟨number t⟩ .applied
  | ["t", t] => .timerFired ⟨number t⟩
  | _ => .timerFired ⟨999⟩

private def chatName (h : ChatList.Hole) : String := toString h.index.timestamp

private def chatEffect : ChatList.Effect Nat → String
  | .send t hole => s!"s({token t},{chatName hole})"
  | .commit t plan => s!"c({token t},{chatName plan.hole},{(plan.content.map toString).getD "-"})"
  | .startTimer t millis => s!"tm({token t},{millis})"
  | .cancel t => s!"x({token t})"

private def chatView (s : ChatList.State) : String :=
  let running := match s.running with
    | some (.request t hole failures) => s!"{token t}:{chatName hole}:f{failures}r"
    | some (.commit t hole) => s!"{token t}:{chatName hole}:k"
    | none => ""
  let waiting := s.waiting.map fun w => s!"{chatName w.hole}:{(w.timer.map token).getD "-"}:f{w.failures}"
  s!"W[{joined (s.wanted.map chatName)}] R[{running}] B[{joined waiting}] n{s.nextToken}"

private def chatStep (s : ChatList.State) (i : ChatList.Input Nat) : ChatList.State × Array (ChatList.Effect Nat) :=
  let r := s.step i
  (r.state, r.effects)

private def chatList (mode : String) (inputs : List (ChatList.Input Nat)) : String :=
  let full := ChatList.instReprState.repr
  let shown := (inferInstance : Repr (ChatList.Input Nat)).reprPrec
  match mode with
  | "kept" => kept chatStep chatEffect full shown chatView ChatList.initial inputs
  | "once" => once chatStep chatEffect full chatView ChatList.initial inputs
  | "wanted" => watched chatStep chatEffect (fun s => s.wanted) (seen ChatList.instReprHole.repr) chatView ChatList.initial inputs
  | "running" => watched chatStep chatEffect (fun s => s.running) (seenOption ChatList.instReprRunning.repr) chatView ChatList.initial inputs
  | "waiting" => watched chatStep chatEffect (fun s => s.waiting) (seen ChatList.instReprWaiting.repr) chatView ChatList.initial inputs
  | "wants" => watched chatStep chatEffect (fun s => loose s.wanted) (seen ChatList.instReprHole.repr) chatView ChatList.initial inputs
  | _ => watched chatStep chatEffect (fun s => loose s.waiting) (seen ChatList.instReprWaiting.repr) chatView ChatList.initial inputs

private def numbers (text : String) : List Nat := (text.splitOn "+").filter (fun part => part != "" && part != "-") |>.map number

private def topicHole (name : String) : TopicList.Hole :=
  match name.splitOn ":" with
  | [peer, "-"] => ⟨number peer, none⟩
  | [peer, ts] => ⟨number peer, some ⟨number ts, 1, 1⟩⟩
  | _ => ⟨number name, none⟩

private def topicName (h : TopicList.Hole) : String :=
  s!"{h.peer}:{(h.index.map fun i => toString i.timestamp).getD "-"}"

private def topicInput (op : String) : TopicList.Input Nat :=
  match op.splitOn "." with
  | ["w", h] => .wanted (topicHole h)
  | ["u", h] => .unwanted (topicHole h)
  | ["pg", t, content, out] => .answered ⟨number t⟩ (.page (number content) (numbers out))
  | ["st", t] => .answered ⟨number t⟩ .stale
  | "af" :: t :: parts => .answered ⟨number t⟩ (.failed (error parts))
  | ["cf", t, h, gone] => .confirmed ⟨number t⟩ (topicHole h) (numbers gone)
  | "cx" :: t :: parts => .confirmFailed ⟨number t⟩ (error parts)
  | ["k", t, "m"] => .committed ⟨number t⟩ .boundaryMoved
  | ["k", t, _] => .committed ⟨number t⟩ .applied
  | ["t", t] => .timerFired ⟨number t⟩
  | _ => .timerFired ⟨999⟩

private def plus (xs : List Nat) : String := String.intercalate "+" (xs.map toString)

private def topicEffect : TopicList.Effect Nat → String
  | .send t hole => s!"s({token t},{topicName hole})"
  | .confirm t hole ids => s!"q({token t},{topicName hole},{plus ids})"
  | .commit t plan => s!"c({token t},{topicName plan.hole},{plan.content},{plus plan.removed})"
  | .startTimer t millis => s!"tm({token t},{millis})"
  | .cancel t => s!"x({token t})"

private def topicStage : TopicList.Stage Nat → String
  | .request => "r"
  | .confirming content => s!"q{content}"
  | .committing => "k"

private def topicView (s : TopicList.State Nat) : String :=
  let running := s.running.map fun f => s!"{token f.token}:{topicName f.hole}:f{f.failures}{topicStage f.stage}"
  let waiting := s.waiting.map fun w => s!"{topicName w.hole}:{(w.timer.map token).getD "-"}:f{w.failures}"
  s!"W[{joined (s.wanted.map topicName)}] R[{joined running}] B[{joined waiting}] n{s.nextToken}"

private def topicStep (s : TopicList.State Nat) (i : TopicList.Input Nat) :
    TopicList.State Nat × Array (TopicList.Effect Nat) :=
  let r := s.step i
  (r.state, r.effects)

private def topicList (mode : String) (inputs : List (TopicList.Input Nat)) : String :=
  let full := (inferInstance : Repr (TopicList.State Nat)).reprPrec
  let shown := (inferInstance : Repr (TopicList.Input Nat)).reprPrec
  let fill := (inferInstance : Repr (TopicList.Fill Nat)).reprPrec
  match mode with
  | "kept" => kept topicStep topicEffect full shown topicView TopicList.initial inputs
  | "once" => once topicStep topicEffect full topicView TopicList.initial inputs
  | "wanted" => watched topicStep topicEffect (fun s => s.wanted) (seen TopicList.instReprHole.repr) topicView TopicList.initial inputs
  | "running" => watched topicStep topicEffect (fun s => s.running) (seen fill) topicView TopicList.initial inputs
  | "waiting" => watched topicStep topicEffect (fun s => s.waiting) (seen TopicList.instReprWaiting.repr) topicView TopicList.initial inputs
  | "wants" => watched topicStep topicEffect (fun s => loose s.wanted) (seen TopicList.instReprHole.repr) topicView TopicList.initial inputs
  | "ops" => watched topicStep topicEffect (fun s => loose s.running) (seen fill) topicView TopicList.initial inputs
  | _ => watched topicStep topicEffect (fun s => loose s.waiting) (seen TopicList.instReprWaiting.repr) topicView TopicList.initial inputs

private def entry (i : Nat) : Refresh.Entry := Refresh.Entry.all.getD i .appConfiguration

private def refreshInput (op : String) : Refresh.Input :=
  match op.splitOn "." with
  | ["lh", held] => .launched (held == "1")
  | ["du", i] => .due (entry (number i))
  | ["sr"] => .sessionReset
  | ["hd", on] => .held (on == "1")
  | ["an", t, "-"] => .answered ⟨number t⟩ none
  | ["an", t, next] => .answered ⟨number t⟩ (some (number next))
  | ["fl", t] => .failed ⟨number t⟩
  | ["t", t] => .timerFired ⟨number t⟩
  | _ => .timerFired ⟨999⟩

private def refreshEffect : Refresh.Effect → String
  | .send t e sendsHash => s!"s({token t},{e.ctorIdx},{if sendsHash then "h" else "-"})"
  | .startTimer t millis => s!"tm({token t},{millis})"

private def refreshView (s : Refresh.State) : String :=
  let rows := s.entries.filterMap fun e =>
    if e.due || e.inFlight.isSome || e.failures != 0 || e.timer.isSome || e.expired then
      some s!"{e.entry.ctorIdx}:{if e.due then "d" else ""}{(e.inFlight.map fun t => "i" ++ token t).getD ""}{if e.failures != 0 then "f" ++ toString e.failures else ""}{(e.timer.map fun t => "t" ++ token t).getD ""}{if e.expired then "x" else ""}"
    else none
  s!"E[{joined rows}] held={s.held} launched={s.launched} n{s.nextToken}"

private def refreshStep (s : Refresh.State) (i : Refresh.Input) : Refresh.State × Array Refresh.Effect :=
  let r := s.step i
  (r.state, r.effects)

private def refresh (mode : String) (inputs : List Refresh.Input) : String :=
  let full := Refresh.instReprState.repr
  let shown := Refresh.instReprInput.repr
  match mode with
  | "kept" => kept refreshStep refreshEffect full shown refreshView Refresh.initial inputs
  | "once" => once refreshStep refreshEffect full refreshView Refresh.initial inputs
  | "entries" => watched refreshStep refreshEffect (fun s => s.entries) (seen Refresh.instReprEntryState.repr) refreshView Refresh.initial inputs
  | _ => watched refreshStep refreshEffect (fun s => loose s.entries) (seen Refresh.instReprEntryState.repr) refreshView Refresh.initial inputs

private def syncInput (op : String) : Sync.Input Nat :=
  match op.splitOn "/" with
  | ["cl", rest] => .chatList (chatInput rest)
  | ["hi", "w"] => .history (.wanted .view { key := ⟨1, none, 0⟩, direction := .range 10 1, count := 100 })
  | ["hi", "n.0"] => .history (.answered ⟨0⟩ .notModified)
  | ["tl", rest] => .topicList (topicInput rest)
  | ["rs", rest] => .readState (readInput rest)
  | ["rf", rest] => .refs (refsInput rest)
  | ["fr", rest] => .refresh (refreshInput rest)
  | ["ac", t] => .account (.timerFired ⟨number t⟩)
  | ["ch", t] => .channels (.timerFired ⟨number t⟩)
  | ["ob", t] => .outbox (.timerFired ⟨number t⟩)
  | ["pr", t] => .priority (.timerFired ⟨number t⟩)
  | ["co", t] => .counters (.timerFired ⟨number t⟩)
  | _ => .counters (.timerFired ⟨999⟩)

private def historyEffect : History.Effect Nat → String
  | .send t .. => s!"s({token t})"
  | .commit t .. => s!"c({token t})"
  | _ => "other"

private def syncEffect : Sync.Effect Nat → String
  | .account _ => "account"
  | .channels _ => "channels"
  | .chatList e => "chatList:" ++ chatEffect e
  | .history e => "history:" ++ historyEffect e
  | .topicList e => "topicList:" ++ topicEffect e
  | .readState e => "readState:" ++ readEffect e
  | .outbox _ => "outbox"
  | .priority _ => "priority"
  | .refs e => "refs:" ++ refsEffect e
  | .counters _ => "counters"
  | .refresh e => "refresh:" ++ refreshEffect e

private def syncView (s : Sync.State Nat) : String :=
  s!"chat {s.chatList.nextToken} history {s.history.nextToken} topic {s.topicList.nextToken} read {s.readState.nextToken} refs {s.refs.nextToken} refresh {s.refresh.nextToken}"

private def syncStep (s : Sync.State Nat) (i : Sync.Input Nat) : Sync.State Nat × Array (Sync.Effect Nat) :=
  let r := s.step i
  (r.state, r.effects)

private def syncStart (n : Nat) : Sync.State Nat :=
  Sync.initial { gapWaitMillis := n } {}

private def sync (mode : String) (n : Nat) (inputs : List (Sync.Input Nat)) : String :=
  let full := (inferInstance : Repr (Sync.State Nat)).reprPrec
  let shown := (inferInstance : Repr (Sync.Input Nat)).reprPrec
  match mode with
  | "kept" => kept syncStep syncEffect full shown syncView (syncStart n) inputs
  | "once" => once syncStep syncEffect full syncView (syncStart n) inputs
  | "account" => watched syncStep syncEffect (fun s => s.account) (now (inferInstance : Repr (Account.State Nat)).reprPrec) syncView (syncStart n) inputs
  | "channels" => watched syncStep syncEffect (fun s => s.channels) (now (inferInstance : Repr (Channels.State Nat)).reprPrec) syncView (syncStart n) inputs
  | "chatList" => watched syncStep syncEffect (fun s => s.chatList) (now ChatList.instReprState.repr) syncView (syncStart n) inputs
  | "history" => watched syncStep syncEffect (fun s => s.history) (now (inferInstance : Repr (History.State Nat)).reprPrec) syncView (syncStart n) inputs
  | "topicList" => watched syncStep syncEffect (fun s => s.topicList) (now (inferInstance : Repr (TopicList.State Nat)).reprPrec) syncView (syncStart n) inputs
  | "readState" => watched syncStep syncEffect (fun s => s.readState) (now ReadState.instReprState.repr) syncView (syncStart n) inputs
  | "outbox" => watched syncStep syncEffect (fun s => s.outbox) (now Outbox.instReprState.repr) syncView (syncStart n) inputs
  | "priority" => watched syncStep syncEffect (fun s => s.priority) (now Priority.instReprState.repr) syncView (syncStart n) inputs
  | "refs" => watched syncStep syncEffect (fun s => s.refs) (now Refs.instReprState.repr) syncView (syncStart n) inputs
  | "counters" => watched syncStep syncEffect (fun s => s.counters) (now Counters.instReprState.repr) syncView (syncStart n) inputs
  | _ => watched syncStep syncEffect (fun s => s.refresh) (now Refresh.instReprState.repr) syncView (syncStart n) inputs

def observe (arg : String) : String :=
  match arg.splitOn "|" with
  | [machine, mode, trace] =>
    let ops := (trace.splitOn " ").filter (· != "")
    match machine with
    | "readState" => readState mode (ops.map readInput)
    | "refs" => refs mode (ops.map refsOp)
    | "chatList" => chatList mode (ops.map chatInput)
    | "topicList" => topicList mode (ops.map topicInput)
    | "refresh" => refresh mode (ops.map refreshInput)
    | _ => sync mode (number ((ops.head?.getD "").drop 1).toString) ((ops.drop 1).map syncInput)
  | _ => "unknown"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)

import SyncCore.Channels.Step

open SyncCore SyncCore.Channels

private def target : ChannelId := ⟨7⟩
private def other : ChannelId := ⟨8⟩
private def fresh : State Nat := initial {}
private def number (s : String) : Nat := s.toNat?.getD 0

private def numbers (values : List Nat) : String :=
  if values.isEmpty then "-" else String.intercalate "." (values.map toString)

private def optionalNat (value : Option Nat) : String :=
  (value.map toString).getD "-"

private def stateText (value : Option ChannelState) : String :=
  match value with
  | none => "-"
  | some state => s!"{state.pts}/{optionalNat state.invalidated}"

private def holeText : Option (Option Nat) → String
  | none => "-"
  | some none => "*"
  | some (some top) => toString top

private def originText : PlanOrigin → String
  | .push => "push"
  | .difference => "difference"
  | .tooLong => "tooLong"
  | .reset => "reset"

private def effectText : Effect Nat → String
  | .readState token channel => s!"read:{token.n}:{channel.id}"
  | .send token (.difference channel pts limit) => s!"send:{token.n}:difference:{channel.id}:{pts}:{limit}"
  | .send token (.dialog channel) => s!"send:{token.n}:dialog:{channel.id}"
  | .commit token plan =>
    let sources := numbers plan.sources.toList
    let messages := numbers (plan.messages.toList.map fun message => message.key.id)
    let updates := numbers (plan.updates.toList.map fun update => update.content)
    s!"commit:{token.n}:{originText plan.origin}:{plan.channel.id}:{stateText plan.guard}>{stateText (some plan.state)}:hole={holeText plan.hole}:src={sources}:msg={messages}:upd={updates}"
  | .startTimer token millis => s!"timer:{token.n}:{millis}"
  | .resetsSettled => "settled"

private def trace (state : State Nat) (inputs : List (Input Nat)) : String :=
  let result := inputs.foldl (fun acc input => acc.andThen (fun current => current.step input)) (Stepped.none state)
  let effects := if result.effects.isEmpty then "-" else String.intercalate ";" (result.effects.toList.map effectText)
  let channel := result.state.get target
  let waiting := optionalNat (channel.running.map fun running => running.token.n)
  let resets := numbers (result.state.accountAsked.map fun id => id.id)
  s!"{effects}|{stateText channel.stored}|held:{channel.held.size}|watch:{channel.watchers}|excluded:{channel.excluded}|token:{waiting}|reset:{resets}"

private def stored (pts : Nat) (invalidated : Option Nat := none) : Option ChannelState :=
  some { pts, invalidated }

private def plain (content : Nat) : UpdateRecord Nat :=
  { span := none, kind := .other, content }

private def update (last count content : Nat) : UpdateRecord Nat :=
  { span := some ⟨last, count⟩, kind := .other, content }

private def message (channel : ChannelId) (id content : Nat) : MessageRecord Nat :=
  { key := { peer := .channel channel, id }, date := 10, editDate := none, content }

private def evaluate (arg : String) : String :=
  match arg.splitOn ":" with
  | ["push", pts, reachable] =>
    let pts := number pts
    let records := #[update (pts + 4) 1 505, update (pts + 2) 2 502, plain 501,
      update pts 1 500, update (pts + 2) 2 503]
    trace fresh [.pushed (.updates target (stored pts (some 4)) (reachable == "yes") records) 60,
      .committed ⟨0⟩ .applied]
  | ["guards", pts] =>
    let pts := number pts
    let request := Request.difference target pts 100
    let answer := Answer.difference (pts + 3) false none #[message target 20 720] #[plain 730] 88
    trace fresh [
      .opened target, .stateRead ⟨0⟩ (stored pts (some 5)),
      .answered ⟨1⟩ (.difference target (pts - 1) 100) answer, .answered ⟨9⟩ request answer,
      .committed ⟨1⟩ .applied, .answered ⟨1⟩ request answer, .committed ⟨2⟩ .applied,
      .stateRead ⟨3⟩ (stored (pts + 3) (some 5))]
  | ["held", final] =>
    let request := Request.difference target 50 100
    let busy : List (Input Nat) := [
      .opened target, .stateRead ⟨0⟩ (stored 50 (some 5)),
      .pushed (.updates target (stored 150) true #[update 54 1 701]) 70,
      .pushed (.updates other (stored 10) true #[update 11 1 708]) 78,
      .pushed (.updates target none true #[plain 700, update 53 1 702]) 71,
      .committed ⟨2⟩ .applied]
    let done : List (Input Nat) := [
      .answered ⟨1⟩ request (.difference 52 true none #[] #[] 87),
      .committed ⟨3⟩ .applied, .committed ⟨4⟩ .applied]
    trace fresh (if final == "done" then busy ++ done else busy)
  | ["reset", result] =>
    let completion : CommitResult := if result == "retry" then .rejected none else .applied
    trace fresh [
      .resetAsked [target, target, other] true, .stateRead ⟨0⟩ (stored 60), .stateRead ⟨1⟩ none,
      .answered ⟨2⟩ (.dialog target) .unavailable,
      .answered ⟨3⟩ (.dialog other) (.dialog (some 20) (some 11) #[message other 11 710] 99),
      .committed ⟨4⟩ completion, .sighted target]
  | ["views", policy] =>
    let kind : PolicyKind := if policy == "extension" then .notificationExtension else .mainApp
    trace (initial { kind }) [
      .watched target, .watched target, .timerFired ⟨0⟩, .stateRead ⟨1⟩ (stored 40),
      .unwatched target, .answered ⟨2⟩ (.difference target 40 100) (.failed .transient),
      .unwatched target, .timerFired ⟨3⟩, .storeChanged target (stored 42)]
  | ["hint", pts, next, reachable] =>
    trace fresh [.pushed (.tooLong target (stored (number pts)) (reachable == "yes") next.toNat?) 61]
  | ["tooLong", pts, dialog, top] =>
    let pts := number pts
    let messages := (top.toNat?.map fun id => #[message target id 709]).getD #[]
    trace fresh [
      .opened target, .stateRead ⟨0⟩ (stored pts (some 4)),
      .answered ⟨1⟩ (.difference target pts 100) (.tooLong dialog.toNat? top.toNat? none messages 89),
      .committed ⟨2⟩ .applied, .timerFired ⟨2⟩]
  | ["retry", failures] =>
    let request := Request.difference target 40 100
    let basis := stored 40
    let seeded := ({ fresh with nextToken := 1 }).set target
      { stored := basis, running := some (.request ⟨0⟩ request basis (number failures)) }
    trace seeded [
      .answered ⟨0⟩ request (.failed (.floodWait 90)), .timerFired ⟨1⟩,
      .answered ⟨2⟩ request (.failed .transient)]
  | ["unknown", reachable] =>
    trace fresh [
      .pushed (.updates target none (reachable == "yes") #[plain 401, update 5 1 405]) 70,
      .stateRead ⟨0⟩ none,
      .answered ⟨1⟩ (.difference target 1 100) (.difference 5 true none #[] #[plain 406] 90),
      .committed ⟨2⟩ .applied]
  | ["stale", reply, timeout] =>
    trace fresh [
      .watched target, .timerFired ⟨0⟩, .stateRead ⟨1⟩ (stored 50 (some 4)),
      .answered ⟨2⟩ (.difference target 50 100)
        (.difference (number reply) false timeout.toNat? #[message target 20 620] #[plain 621] 91)]
  | ["conflict", found] =>
    let foundState : Option ChannelState := found.toNat?.map fun pts => { pts, invalidated := some 10 }
    let readAgain : Option ChannelState := found.toNat?.map fun pts => { pts := pts + 1, invalidated := some 11 }
    trace fresh [
      .opened target, .stateRead ⟨0⟩ (stored 40 (some 3)),
      .storeChanged target (stored 55 (some 9)),
      .answered ⟨1⟩ (.difference target 40 100) (.difference 48 true none #[] #[] 92),
      .committed ⟨2⟩ (.rejected foundState), .stateRead ⟨3⟩ readAgain]
  | ["queuedReset", result] =>
    let dialogPts := if result == "absent" then none else some 52
    trace fresh [
      .opened target, .stateRead ⟨0⟩ (stored 50 (some 4)),
      .resetAsked [target] true,
      .pushed (.updates target (stored 50) true #[update 53 1 753, update 52 1 752]) 75,
      .answered ⟨1⟩ (.difference target 50 100) (.difference 51 true none #[] #[] 93),
      .committed ⟨2⟩ .applied, .stateRead ⟨3⟩ (stored 51 (some 4)),
      .answered ⟨4⟩ (.dialog target) (.dialog dialogPts none #[] 98),
      .committed ⟨5⟩ .applied, .committed ⟨6⟩ .applied]
  | ["deferredView", result] =>
    let polling : List (Input Nat) := [
      .watched target, .opened target, .timerFired ⟨0⟩, .stateRead ⟨1⟩ (stored 50)]
    let unwatch : List (Input Nat) := if result == "leave" then [.unwatched target] else []
    trace fresh (polling ++ unwatch ++ [
      .answered ⟨2⟩ (.difference target 50 100) (.difference 52 true (some 7) #[] #[] 94),
      .committed ⟨3⟩ .applied])
  | ["excluded", sighting] =>
    let events : List (Input Nat) := [
      .watched target, .opened target, .stateRead ⟨1⟩ (stored 53),
      .answered ⟨2⟩ (.difference target 53 100) .unavailable,
      .timerFired ⟨0⟩, .watched target, .resetAsked [target] true]
    let resume : List (Input Nat) := if sighting == "push" then
      [.pushed (.tooLong target (stored 53) true (some 53)) 79] else []
    trace fresh (events ++ resume)
  | _ => "invalid input"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (evaluate arg)

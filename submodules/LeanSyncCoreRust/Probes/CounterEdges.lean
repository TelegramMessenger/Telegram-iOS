import SyncCore.Counters.Step

open SyncCore SyncCore.Counters

private def keyOf : String → Option Key
  | "a" => some ⟨11, none, .mention⟩
  | "b" => some ⟨12, none, .reaction⟩
  | "c" => some ⟨13, none, .pollVote⟩
  | "u" => some ⟨42, some 0, .mention⟩
  | "v" => some ⟨42, some 7, .reaction⟩
  | "w" => some ⟨42, some 8, .pollVote⟩
  | _ => none

private def keysOf (value : String) : Option (List Key) :=
  if value == "-" then some [] else (value.splitOn ".").mapM keyOf

private def wantOf (value : String) : Option Want := do
  match value.splitOn "/" with
  | ["confirm", key] => return .confirm (← keyOf key)
  | ["fill", key, lo, hi] => return .fill (← keyOf key) (← lo.toNat?) (← hi.toNat?)
  | ["read", key, v] => return .readAll (← keyOf key) (← v.toNat?)
  | _ => none

private def requestOf (value : String) : Option Request := do
  match value.splitOn "/" with
  | ["confirm", keys] => return .confirm (← keysOf keys)
  | _ =>
    match ← wantOf value with
    | .confirm key => return .confirm [key]
    | .fill key lo hi => return .fill key lo hi
    | .readAll key version => return .readAll key version

private def stageOf : String → Option Stage
  | "request" => some .request
  | "committing" => some .committing
  | _ => none

private def inputOf (value : String) : Option (Input Nat) := do
  match value.splitOn "/" with
  | ["show", keys] => return .visible (← keysOf keys)
  | ["yes", key] => return .stats (← keyOf key) true
  | ["no", key] => return .stats (← keyOf key) false
  | ["fill", key, lo, hi] => return .jump (← keyOf key) (← lo.toNat?) (← hi.toNat?)
  | ["read", key, v] => return .readAll (← keyOf key) (← v.toNat?)
  | ["ack", token, value] => return .answered ⟨← token.toNat?⟩ (.answered (← value.toNat?))
  | ["fail", token] => return .answered ⟨← token.toNat?⟩ (.failed .transient)
  | ["deny", token] => return .answered ⟨← token.toNat?⟩ (.failed (.definite 403 "FIXTURE"))
  | ["done", token] => return .committed ⟨← token.toNat?⟩ (.done [] [])
  | ["done", token, again, ended] => return .committed ⟨← token.toNat?⟩ (.done (← keysOf again) (← keysOf ended))
  | ["fire", token] => return .timerFired ⟨← token.toNat?⟩
  | _ => none

private def runEvents (script : String) : Option (Stepped Nat) := do
  let events ← (script.splitOn ",").mapM inputOf
  return events.foldl (fun acc event => acc.andThen (·.step event)) (Stepped.none initial)

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def same [DecidableEq α] (left right : α) : String :=
  toString (decide (left = right))

@[noinline, nospecialize]
private def evaluateWant (predicate : Want → Bool) (want : Want) : Bool :=
  predicate want

private def keyText (key : Key) : String :=
  let thread := (key.thread.map toString).getD "-"
  let kind := match key.kind with
    | .mention => "m"
    | .reaction => "r"
    | .pollVote => "p"
  s!"{key.peer}/{thread}/{kind}"

private def keysText (keys : List Key) : String :=
  "[" ++ String.intercalate "," (keys.map keyText) ++ "]"

private def keyedStates (values : List (Key × Nat)) : String :=
  "[" ++ String.intercalate "," (values.map fun (key, value) => s!"{keyText key}={value}") ++ "]"

private def requestText : Request → String
  | .confirm keys => s!"confirm{keysText keys}"
  | .fill key lo hi => s!"fill/{keyText key}/{lo}/{hi}"
  | .readAll key version => s!"read/{keyText key}/{version}"

private def effectText : Effect Nat → String
  | .send token request => s!"send/{token.n}/{requestText request}"
  | .commit token (.confirmed keys value) => s!"commit/{token.n}/confirm{keysText keys}/{value}"
  | .commit token (.filled key lo hi value) => s!"commit/{token.n}/fill/{keyText key}/{lo}/{hi}/{value}"
  | .commit token (.read key version value) => s!"commit/{token.n}/read/{keyText key}/{version}/{value}"
  | .commit token (.rejected request _) => s!"reject/{token.n}/{requestText request}"
  | .startTimer token millis => s!"timer/{token.n}/{millis}"
  | .cancel token => s!"cancel/{token.n}"

private def observe (value : String) : Option String := do
  match value.splitOn ":" with
  | ["stage", stage] => return render (← stageOf stage)
  | ["stage", a, b] => return same (← stageOf a) (← stageOf b)
  | ["want", a, b] => return same (← wantOf a) (← wantOf b)
  | ["slot", a, b] => return same (← wantOf a).slot (← wantOf b).slot
  | ["project", spec] =>
    let want ← wantOf spec
    return s!"{render want.slot}|{evaluateWant Want.isFill want}/{evaluateWant Want.isReadAll want}/{evaluateWant Want.isTopicConfirm want}/{evaluateWant Want.isChatConfirm want}"
  | ["request", spec] =>
    let request ← requestOf spec
    return s!"{render request.wants}|{render request.slots}"
  | ["state", script] => return render (← runEvents script).state
  | ["step", script] => return render (← runEvents script)
  | ["flow", script] =>
    let result ← runEvents script
    return String.intercalate ";" (result.effects.toList.map effectText)
  | ["keys", script] =>
    let state := (← runEvents script).state
    let reAsk := keyedStates state.reAsk
    let retry := keyedStates (state.reAskTimers.map fun (key, token) => (key, token.n))
    let settle := keyedStates (state.settleTimers.map fun (key, token) => (key, token.n))
    return s!"{keysText state.visible}|{keysText state.unsettled}|{reAsk}|{retry}|{settle}|{state.nextToken}"
  | ["ops", script] =>
    let state := (← runEvents script).state
    return String.intercalate ";" (state.running.map fun op =>
      s!"{op.token.n}/{op.failures}/{requestText op.request}/{render op.stage}")
  | ["same", a, b] => return same (← runEvents a).state (← runEvents b).state
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result

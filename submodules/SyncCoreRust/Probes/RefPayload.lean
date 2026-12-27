import SyncCore.Refs.Boundary

open SyncCore SyncCore.Refs

private abbrev Payload := List Nat

private def key (n : Nat) : Key := ⟨n, .reply⟩

private def request (n : Nat) : Request := ⟨n⟩

private def resolved (n : Nat) : Answer Payload := .resolved [0, n]

private def reason : RequestError := .definite 403 "DENIED"

private def rejected (n : Nat) : Plan Payload := .rejected (key n) n reason

private def planned (n : Nat) : Plan Payload := .resolved (key n) n [0, n]

private def kinds : List Kind := [.reply, .message, .story, .topic, .emoji]

private def keys (n : Nat) : List Key :=
  kinds.map (fun kind => ⟨n, kind⟩) ++ [⟨n+1, .reply⟩, ⟨n+1, .emoji⟩]

private def answers (n : Nat) : List (Answer Payload) :=
  [.resolved [], resolved n, .resolved [n, 0], .resolved [0, n+1], .resolved [0, n, 0],
   .failed .transient, .failed (.floodWait 0), .failed (.floodWait n),
   .failed reason, .failed (.definite 404 "DENIED"), .failed (.definite 403 "MISSING")]

private def plans (n : Nat) : List (Plan Payload) :=
  [planned n, .resolved (key (n+1)) n [0, n], .resolved ⟨n, .message⟩ n [0, n],
   .resolved (key n) (n+1) [0, n], .resolved (key n) n [n, 0], .resolved (key n) n [],
   rejected n, .rejected (key (n+1)) n reason, .rejected ⟨n, .message⟩ n reason,
   .rejected (key n) (n+1) reason, .rejected (key n) n (.definite 404 "DENIED"),
   .rejected (key n) n (.definite 403 "MISSING"), .rejected (key n) n .transient,
   .rejected (key n) n (.floodWait n)]

private def inputs (n : Nat) : List (Input Payload) :=
  let t : Token := ⟨n⟩
  let u : Token := ⟨n+1⟩
  let k := key n
  [.wanted k n false, .wanted k n true, .wanted k (n+1) false,
   .wanted (key (n+1)) n false, .wanted ⟨n, .story⟩ n false,
   .dropped k, .dropped (key (n+1)), .dropped ⟨n, .topic⟩,
   .answered t (resolved n), .answered u (resolved n), .answered t (.resolved [n, 0]),
   .answered t (.failed reason), .answered t (.failed (.definite 403 "MISSING")),
   .committed t .applied, .committed t .tooOld, .committed u .applied,
   .timerFired t, .timerFired u]

private def effects (n : Nat) : List (Effect Payload) :=
  let t : Token := ⟨n⟩
  let u : Token := ⟨n+1⟩
  let k := key n
  [.send t k (request n), .send u k (request n), .send t (key (n+1)) (request n),
   .send t ⟨n, .emoji⟩ (request n), .send t k (request (n+1)),
   .commit t (planned n), .commit u (planned n), .commit t (.resolved k n []),
   .commit t (.resolved k (n+1) [0, n]), .commit t (rejected n),
   .commit t (.rejected k n (.definite 403 "MISSING")),
   .startTimer t 0, .startTimer t 200, .startTimer u 200, .cancel t, .cancel u]

@[noinline, nospecialize]
private def equalityRows [DecidableEq α] (variants : List α) : String :=
  String.intercalate "/" (variants.map fun lhs =>
    String.intercalate "," (variants.zipIdx.filterMap fun (rhs, index) =>
      if lhs = rhs then some (toString index) else none))

@[noinline, nospecialize]
private def reprLine [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def reprRows [Repr α] (values : List α) : String :=
  String.intercalate " | " (values.map reprLine)

private def defaultValues : String :=
  String.intercalate " | "
    [reprLine (default : Kind), reprLine (default : Key), reprLine (default : Request),
     reprLine (default : Answer Payload), reprLine (default : Plan Payload), reprLine (default : CommitResult),
     reprLine (default : Input Payload), reprLine (default : Effect Payload)]

private def observe (arg : String) : Option String := do
  let [domain, number] := arg.splitOn ":" | none
  let n ← number.toNat?
  match domain with
  | "kind" => return equalityRows kinds
  | "key" => return equalityRows (keys n)
  | "request" => return equalityRows [request 0, request n, request (n+1)]
  | "answer" => return equalityRows (answers n)
  | "plan" => return equalityRows (plans n)
  | "result" => return equalityRows ([.applied, .tooOld] : List CommitResult)
  | "input" => return equalityRows (inputs n)
  | "effect" => return equalityRows (effects n)
  | "defaults" => return defaultValues
  | "key-repr" => return reprRows (keys n)
  | "answer-repr" => return reprRows [resolved n, .failed reason]
  | "plan-repr" => return reprRows [planned n, rejected n]
  | "input-repr" =>
    return reprRows ([.wanted ⟨n, .story⟩ 7 true, .dropped ⟨n, .topic⟩, .answered ⟨n⟩ (resolved n),
      .committed ⟨n⟩ .tooOld, .timerFired ⟨n⟩] : List (Input Payload))
  | "effect-repr" =>
    return reprRows ([.send ⟨n⟩ ⟨0, .emoji⟩ ⟨7⟩, .commit ⟨n⟩ (rejected n),
      .startTimer ⟨n⟩ 200, .cancel ⟨n⟩] : List (Effect Payload))
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some observation := observe arg | throw (IO.userError arg)
    IO.println observation

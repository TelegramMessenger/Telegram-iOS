import SyncCore.Outbox.Step

open SyncCore SyncCore.Outbox

def parseSlot (tag : String) (key : Nat) : Option Slot :=
  match tag with
  | "c" => some ⟨.consumeContents, .peer key⟩
  | "r" => some ⟨.cloudRemove, .peer key⟩
  | "v" => some ⟨.viewedStories, .peer key⟩
  | "p" => some ⟨.pinnedChats, .folder key⟩
  | "b" => some ⟨.peerStories, .peer key⟩
  | "l" => some ⟨.appLog, .global⟩
  | "s" => some ⟨.savedStickers, .global⟩
  | _ => none

def parseEvent (event : String) : Option (Input Nat) :=
  match event.splitOn ":" with
  | ["a", tag, key, first, last] => do
    let key ← key.toNat?
    let slot ← parseSlot tag key
    let first ← first.toNat?
    let last ← last.toNat?
    return .added { slot, first, last } false
  | ["x", tag, key] => do
    let key ← key.toNat?
    let slot ← parseSlot tag key
    return .removed slot
  | ["ok", token, value] => do
    let token ← token.toNat?
    let value ← value.toNat?
    return .answered ⟨token⟩ (.ok value)
  | ["f", token] => do
    let token ← token.toNat?
    return .answered ⟨token⟩ (.failed .transient)
  | ["fw", token, seconds] => do
    let token ← token.toNat?
    let seconds ← seconds.toNat?
    return .answered ⟨token⟩ (.failed (.floodWait seconds))
  | ["d", token, code] => do
    let token ← token.toNat?
    let code ← code.toNat?
    return .answered ⟨token⟩ (.failed (.definite code "denied"))
  | ["t", token] => do
    let token ← token.toNat?
    return .timerFired ⟨token⟩
  | ["c", token] => do
    let token ← token.toNat?
    return .committed ⟨token⟩
  | _ => none

def renderSlot (slot : Slot) : String :=
  match slot.tag, slot.key with
  | .consumeContents, .peer peer => s!"c{peer}"
  | .cloudRemove, .peer peer => s!"r{peer}"
  | .viewedStories, .peer peer => s!"v{peer}"
  | .pinnedChats, .folder folder => s!"p{folder}"
  | .peerStories, .peer peer => s!"b{peer}"
  | .appLog, .global => "l"
  | .savedStickers, .global => "s"
  | tag, key => s!"{repr tag}/{repr key}"

def renderEntry (entry : Entry) : String :=
  s!"{renderSlot entry.slot}:{entry.first}-{entry.last}"

def renderEffect : Effect Nat → String
  | .send token entry => s!"send{token.n}:{renderEntry entry}"
  | .commit token request (.applied entry value) => s!"ok{token.n}/{request.n}:{renderEntry entry}:{value}"
  | .commit token request (.rejected entry (.definite code description)) =>
    s!"reject{token.n}/{request.n}:{renderEntry entry}:{code}:{description}"
  | .commit token request (.rejected entry error) => s!"reject{token.n}/{request.n}:{renderEntry entry}:{repr error}"
  | .cancel token => s!"cancel{token.n}"
  | .startTimer token millis => s!"timer{token.n}:{millis}"

def renderOp (op : Op) : String :=
  let stage := match op.stage with
    | .request => "request"
    | .committing => "commit"
  s!"{op.token.n}/{op.request.n}:{stage}:{renderEntry op.entry}:{op.failures}"

def renderWaiting (waiting : Waiting) : String :=
  let timer := waiting.timer.map (fun token => toString token.n) |>.getD "-"
  s!"{renderSlot waiting.slot}:{timer}:{waiting.failures}"

def renderStep (actual : Stepped Nat) : String :=
  let effects := String.intercalate "," (actual.effects.toList.map renderEffect)
  let wanted := String.intercalate "," (actual.state.wanted.map renderEntry)
  let running := String.intercalate "," (actual.state.running.map renderOp)
  let waiting := String.intercalate "," (actual.state.waiting.map renderWaiting)
  s!"E={effects}|Q={wanted}|R={running}|W={waiting}|N={actual.state.nextToken}"

def main (args : List String) : IO Unit := do
  for arg in args do
    match (arg.splitOn ",").mapM parseEvent with
    | some events =>
      let actual := events.foldl (fun stepped event => stepped.andThen (fun state => state.step event)) (Stepped.none initial)
      IO.println (renderStep actual)
    | none => throw (IO.userError s!"Invalid outbox sequence: {arg}")

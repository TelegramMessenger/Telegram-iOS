import SyncCore.Account.Step

open SyncCore SyncCore.Account

private def parseOptional (s : String) (f : String → α) : Option α :=
  if s == "-" then none else some (f s)

private def cursor (s : String) : AccountState :=
  match s.splitOn "." with
  | [p, q, d, n] => ⟨p.toNat!, q.toNat!, d.toNat!, n.toNat!⟩
  | _ => panic! "cursor"

private def group (s : String) : Option (UpdateGroup Nat) := do
  match s.splitOn "/" with
  | ["reset"] => return .reset
  | ["covered"] => return .coveredReset
  | ["p", endId, count, peers] => return .updatePts ⟨endId.toNat!, count.toNat!⟩ peers.toNat!
  | ["s", endId, count, date, peers] => return .withSeq #[] ⟨endId.toNat!, count.toNat!⟩ date.toNat! peers.toNat!
  | ["d", date, peers] => return .withDate #[] date.toNat! peers.toNat!
  | _ => none

private def stepInput (parts : List String) : Option (Input Nat) := do
  match parts with
  | ["launch"] => return .launched
  | ["store", c] => return .storeChanged (parseOptional c cursor)
  | "push" :: src :: groups => return .pushed (← groups.mapM group).toArray src.toNat!
  | ["read", t, c, limit] => return .pollInputs ⟨t.toNat!⟩ ⟨parseOptional c cursor, parseOptional limit String.toNat!⟩
  | ["timer", t] => return .timerFired ⟨t.toNat!⟩
  | ["rpc", t, code, description] => return .answered ⟨t.toNat!⟩ (.failed (.definite code.toNat! description))
  | ["flood", t, delay] => return .answered ⟨t.toNat!⟩ (.failed (.floodWait delay.toNat!))
  | ["page", t, c] => return .answered ⟨t.toNat!⟩ (.firstPage (cursor c))
  | ["slice", t, c, h] => return .answered ⟨t.toNat!⟩ (.differenceSlice #[] #[] (cursor c) h.toNat!)
  | ["full", t, c, h] => return .answered ⟨t.toNat!⟩ (.difference #[] #[] (cursor c) h.toNat!)
  | ["long", t, pts] => return .answered ⟨t.toNat!⟩ (.differenceTooLong pts.toNat!)
  | ["reset", t, c] => return .resetDone ⟨t.toNat!⟩ (parseOptional c cursor)
  | ["apply", t, e, force] => return .committed ⟨t.toNat!⟩ (.applied (parseOptional e String.toNat!) (force == "1"))
  | ["reject", t, c] => return .committed ⟨t.toNat!⟩ (.rejected (parseOptional c cursor))
  | ["drop", t] => return .committed ⟨t.toNat!⟩ .discarded
  | ["chain", t, taken] => return .chainEnded ⟨t.toNat!⟩ (taken == "1")
  | ["channels", h] => return .channelResetsEnded (parseOptional h String.toNat!)
  | ["receipt", t, h] => return .dispatched ⟨t.toNat!⟩ (parseOptional h String.toNat!)
  | ["replay", h] => return .prebuiltAdded h.toNat!
  | ["custom", n] => return .customAdded n.toNat!
  | ["done", t] => return .customDone ⟨t.toNat!⟩
  | ["join", n] => return .barrierAdded n.toNat!
  | ["leave", n] => return .barrierRemoved n.toNat!
  | ["probe", t] => return .probed ⟨t.toNat!⟩
  | _ => none

private def showOpt (v : Option α) (f : α → String) := (v.map f).getD "-"
private def showCursor (v : AccountState) := s!"{v.pts}.{v.qts}.{v.date}.{v.seq}"
private def ids (ns : Array Nat) := String.intercalate "+" (ns.toList.map toString)

private def describe : Effect Nat → String
  | .readPollInputs _ => "read"
  | .send _ (.firstPage a b) => s!"page/{a}/{b}"
  | .send _ (.getDifference c limit) => s!"diff/{showCursor c}/{showOpt limit toString}"
  | .startTimer _ delay => s!"timer/{delay}"
  | .firstLaunchCommit _ batch c => s!"install/{batch.n}/{showCursor c}"
  | .waitBeforeReset _ n => s!"wait/{n}"
  | .resetAccount _ p => s!"reset/{p}"
  | .endChain _ es => s!"end/{ids es}"
  | .dispatch _ es => s!"dispatch/{ids es}"
  | .runCustom _ id => s!"custom/{id}"
  | .replayPrebuilt _ h => s!"replay/{h}"
  | .probe _ => "probe"
  | .barrierPassed subs incoming => s!"pass/{ids subs}/{ids incoming}"
  | .status .idle => "idle"
  | .status .catchingUp => "catch"
  | .commit _ p =>
    let guardText := match p.guard with
      | .state c => showCursor c
      | .noState => "none"
      | .unguarded => "*"
    let origin := match p.origin with
      | .difference => "write"
      | .batch => "batch"
    s!"{origin}/{guardText}>{showOpt p.state showCursor}/{ids p.sources}/{ids p.merges}/{showOpt p.updatesDate toString}"

private def describeEntry (e : Entry Nat) : String :=
  match e.op with
  | .fetchDifference events => s!"poll({ids events})"
  | .batchUpdates _ sources => s!"push({ids sources})"
  | .processBatch _ sources => s!"process({ids sources})"
  | .gapWait => "gap"
  | .custom id => s!"custom({id})"
  | .dispatchEvents events => s!"send({ids events})"
  | .stateBarrier subs incoming => s!"bar({ids subs.toArray}/{ids incoming})"
  | .replayPrebuilt h => s!"replay({h})"

private def snapshot (s : State Nat) : String :=
  let head := s.queue.head?.bind (·.running)
  let token := showOpt head fun r => toString r.token.n
  let status := match s.status with
    | .idle => "idle"
    | .catchingUp => "catch"
  let resets := match s.channelResets with
    | .none => "-"
    | .awaiting => "await"
    | .endedEarly e => "early" ++ showOpt e toString
  let q := String.intercalate "," (s.queue.map describeEntry)
  s!"[{token}/{s.nextToken}/{status}/{s.resets}/{resets}/{showOpt s.stored showCursor}:{q}]"

private def observe (s : String) : Option String := do
  let policy :: delay :: actions := s.splitOn " " | none
  let kind : PolicyKind ← match policy with
    | "app" => some .mainApp
    | "ext" => some .notificationExtension
    | _ => none
  let mut state : State Nat := initial ⟨delay.toNat!, kind⟩
  let mut log := #[]
  for action in actions do
    match action.splitOn ":" with
    | ["state"] => log := log.push (snapshot state)
    | ["await", t] => log := log.push (toString (state.awaits ⟨t.toNat!⟩))
    | parts =>
      let next := state.stepByPolicy (← stepInput parts)
      for e in next.effects do
        log := log.push (showOpt e.token? (fun t => toString t.n) ++ ":" ++ describe e)
      state := next.state
  return String.intercalate " " log.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    let some value := observe arg | throw (IO.userError arg)
    IO.println value

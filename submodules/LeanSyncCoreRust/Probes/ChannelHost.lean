import SyncCore.Channels.Host

open SyncCore SyncCore.Channels SyncCore.Channels.Host

namespace ChannelHostProbe

def parseState (pts invalidated : String) : Option ChannelState :=
  pts.toNat?.map fun value => { pts := value, invalidated := invalidated.toNat? }

def parseInput (action : String) : Option (Input Handle) :=
  match action.splitOn ":" with
  | ["open", id] => some (.opened ⟨id.toNat!⟩)
  | ["watch", id] => some (.watched ⟨id.toNat!⟩)
  | ["unwatch", id] => some (.unwatched ⟨id.toNat!⟩)
  | ["sight", id] => some (.sighted ⟨id.toNat!⟩)
  | ["store", id, pts, invalidated] => some (.storeChanged ⟨id.toNat!⟩ (parseState pts invalidated))
  | ["read", t, pts, invalidated] => some (.stateRead ⟨t.toNat!⟩ (parseState pts invalidated))
  | ["timer", t] => some (.timerFired ⟨t.toNat!⟩)
  | ["fail", t, id, pts, limit] =>
    some (.answered ⟨t.toNat!⟩ (.difference ⟨id.toNat!⟩ pts.toNat! limit.toNat!) (.failed .transient))
  | ["denyDialog", t, id] => some (.answered ⟨t.toNat!⟩ (.dialog ⟨id.toNat!⟩) .unavailable)
  | ["reset", ids, source] =>
    some (.resetAsked ((ids.splitOn "+").map fun id => ⟨id.toNat!⟩) (source == "account"))
  | _ => none

def effectText : Effect Handle → String
  | .readState t id => s!"read:{t.n}:{id.id}"
  | .send t (.difference id pts limit) => s!"diff:{t.n}:{id.id}:{pts}:{limit}"
  | .send t (.dialog id) => s!"dialog:{t.n}:{id.id}"
  | .commit t plan => s!"commit:{t.n}:{plan.channel.id}:{plan.state.pts}"
  | .startTimer t millis => s!"timer:{t.n}:{millis}"
  | .resetsSettled => "settled"

def optionalNat (value : Option Nat) : String :=
  (value.map toString).getD "-"

def stateText (value : Option ChannelState) : String :=
  (value.map fun state => s!"{state.pts}/{optionalNat state.invalidated}").getD "-"

def pendingText (state : State Handle) : String :=
  if channelContextPending state then "1" else "0"

def observe (arg : String) : String := Id.run do
  let [flavor, limit, focus, actions] := arg.splitOn "|" | return "invalid input"
  let kind : PolicyKind := if flavor == "extension" then .notificationExtension else .mainApp
  let mut state := channelInitial { limit := limit.toNat!, kind }
  let mut pending := pendingText state
  let mut effects : Array String := #[]
  let commands := if actions == "-" then [] else actions.splitOn ","
  for action in commands do
    let some input := parseInput action | return "invalid action"
    let (next, emitted) := channelStep state input
    effects := effects ++ emitted.map effectText
    state := next
    pending := pending ++ pendingText state
  let observed := state.get ⟨focus.toNat!⟩
  let waiting := optionalNat (observed.running.map fun running => running.token.n)
  let timer := optionalNat (observed.viewTimer.map (·.n))
  let policy := if state.policy.kind == .notificationExtension then "extension" else "main"
  let events := if effects.isEmpty then "-" else String.intercalate ";" effects.toList
  return s!"{events}|{pending}|{policy}:{state.policy.limit}|stored={stateText observed.stored}:wait={waiting}:timer={timer}:watch={observed.watchers}:excluded={observed.excluded}:next={state.nextToken}"

end ChannelHostProbe

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (ChannelHostProbe.observe arg)

import SyncCore.One.Start

/-!
The account and channel machines meet inside the one step (phase B, Task 5): a chain's end asks the channel machine
whether a reset the chain started still runs (`Effect.chainEnded`, which the host feeds the account), the channel
machine's resets settling ends the account's wait (`Effect.channelResetsEnded`), the owed and named resets reach the
channel machine each once, and a page's channel positions are observed (`observe`) before its commit, one at a time.
-/

namespace SyncCore.One

/-- A machine's effect as the step gives it, `s` the state after the machine's step: after `endChain`, the chain's
`taken`; in place of `resetsSettled`, the account's `channelResetsEnded`; every other effect as it is. -/
def glueEffects (s : State H) : Sync.Effect H → Array (Effect H)
  | .account (.endChain token events) =>
    #[.machine (.account (.endChain token events)), .chainEnded token s.sync.channels.contextPending] ++
      (if s.config.kind == .mainApp then #[.readFirstPage (some s.glue.page.generation)] else #[])
  | .channels .resetsSettled => #[.channelResetsEnded]
  | e => #[.machine (MachineEffect.of e)]

/-- A page's channel position as the channel machine hears it: a too-long push carrying the page's pts. -/
def observe (p : Position H) : Sync.Input H :=
  .channels (.pushed (.tooLong p.channel p.stored p.reachable p.pts) p.source)

/-- `channels` with each kept once, the first time (the order the account named them in). -/
def dedup (channels : List ChannelId) : List ChannelId :=
  channels.foldl (fun acc c => if acc.contains c then acc else acc ++ [c]) []

/-- The owed channels not asked before, each once, and the asked ones after them. -/
structure Owed where
  fresh : List ChannelId
  asked : List ChannelId

def freshOwed (asked : List ChannelId) (channels : List ChannelId) : Owed :=
  channels.foldl (fun acc c => if acc.asked.contains c then acc else { fresh := acc.fresh ++ [c], asked := acc.asked ++ [c] })
    { fresh := [], asked }

/-- `p` given one at a time (`Glue.paced`), through the start's gate. -/
def State.pace (s : State H) (p : Posted H) : Stepped H :=
  if s.glue.started then
    { state := { s with glue := { s.glue with paced := s.glue.paced ++ [p] } }, effects := #[] }
  else
    match beforeStartOf p.input with
    | .runs => { state := { s with glue := { s.glue with paced := s.glue.paced ++ [p] } }, effects := #[] }
    | .dropped => { state := s, effects := #[] }
    | .kept => s.keep p

end SyncCore.One

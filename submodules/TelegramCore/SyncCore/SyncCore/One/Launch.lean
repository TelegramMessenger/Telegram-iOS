import SyncCore.One.Hold

/-!
A catch-up's chain, its first page and the status (phase B, Task 6): the account step's effects are read before any is
performed, in order, as today's host did (an `idle` steps the priority machine; a poll's read outside a chain starts
one: the named channels cleared, the page ranked again, `Effect.chainStarted`, the priority machine's `chainStarted`,
and the first page read if it is not known; a chain's end ends it); after a channel step the priority machine hears
of a change of the page's channels' work while it catches up, and before a chain's commit is judged, at once. The
first page is the store's page ranked with the channels the chain named, by their tops (`rankedFirstPage`).
-/

namespace SyncCore.One

/-- `a` ranks below `b`, lexicographically (as `ChatListIndex`'s `<` orders what the ranks were built from). -/
def rankLt : List Nat → List Nat → Bool
  | [], [] => false
  | [], _ :: _ => true
  | _ :: _, [] => false
  | a :: as, b :: bs => if a < b then true else if b < a then false else rankLt as bs

def rankMax (a b : List Nat) : List Nat := if rankLt a b then b else a

/-- A ranked entry: its channel, if it is one, and its rank. -/
structure Ranked where
  channel : Option ChannelId
  rank : List Nat

/-- The named channels so far: the ranked entries, and the ones whose update carried no top. -/
structure Naming where
  ranked : List Ranked
  unranked : List ChannelId

/-- `id` named: ranked by its top (the later of its stored entry's and its top), or unranked without one. -/
def Naming.name (tops : List ChannelTop) (n : Naming) (id : ChannelId) : Naming :=
  match tops.find? (·.channel == id) with
  | none => { n with unranked := n.unranked ++ [id] }
  | some t =>
    if n.ranked.any (·.channel == some id) then
      { n with ranked := n.ranked.map fun e => if e.channel == some id then { e with rank := rankMax e.rank t.rank } else e }
    else { n with ranked := n.ranked ++ [{ channel := some id, rank := t.rank }] }

/-- The first page's channels (`syncCoreRankedFirstPage`, line for line): the store's entries and the named channels'
tops ranked together, the channels among the first `size`, then the named channels without a top not among them, less
the channels whose top the commit stored (`ChannelTop.stored`, layer 238): they rank, but the store shows them as the
server has them, so the page waits for none of their work. -/
def rankedFirstPage (store : List PageEntry) (named : List ChannelId) (tops : List ChannelTop) (size : Nat := 20) :
    List ChannelId :=
  let start : Naming := { ranked := store.map fun e => { channel := e.channel, rank := e.rank }, unranked := [] }
  let naming := named.foldl (Naming.name tops) start
  let sorted := naming.ranked.mergeSort fun x y => !rankLt x.rank y.rank
  let channels := (sorted.take size).filterMap (·.channel)
  let page := naming.unranked.foldl (fun acc id => if acc.contains id then acc else acc ++ [id]) channels
  page.filter fun c => !(tops.any fun t => t.channel == c && t.stored)

def State.isMainApp (s : State H) : Bool := s.config.kind == .mainApp

def State.withPage (s : State H) (page : Page) : State H := { s with glue := { s.glue with page } }

/-- The page's channels ranked again. -/
def State.rerank (s : State H) : State H :=
  let page := s.glue.page
  s.withPage { page with channels := rankedFirstPage page.store page.named page.tops }

def State.unchanged (s : State H) : Stepped H := { state := s, effects := #[] }

/-- The priority machine steps `x`; its effects as the step gives them (`priorityGlue`). -/
def State.stepPriority (s : State H) (x : Priority.Input) : Stepped H :=
  let stepped := s.sync.priority.step x
  let s := { s with sync := { s.sync with priority := stepped.state } }
  stepped.effects.foldl (fun acc e =>
    let n := acc.state.priorityGlue e
    { state := n.state, effects := acc.effects ++ n.effects }) { state := s, effects := #[] }

/-- The priority machine hears of the page's channels' work: when it changed while catching up, or at once (`force`,
before a chain's commit is judged). Main app, page known. -/
def State.refreshPending (s : State H) (force : Bool) : Stepped H :=
  if !s.isMainApp || !s.glue.page.known || (s.sync.priority.phase != .catchingUp && !force) then s.unchanged
  else
    let pending := Priority.pendingAmong s.sync.channels s.glue.page.channels
    if pending != s.glue.page.lastPending || force then
      (s.withPage { s.glue.page with lastPending := pending }).stepPriority
        (.firstPage s.glue.page.channels s.glue.page.holeAbove pending)
    else s.unchanged

/-- A poll's read outside a chain starts one. -/
def State.startChain (s : State H) : Stepped H :=
  let page := s.glue.page
  let s := (s.withPage { page with inChain := true, generation := page.generation + 1, named := [], tops := [] }).rerank
  let started := s.stepPriority .chainStarted
  { state := started.state,
    effects := #[.chainStarted] ++ started.effects ++ (if page.known then #[] else #[.readFirstPage none]) }

/-- One of the account step's effects read before any is performed (today's pre-scan). -/
def State.preScan (s : State H) : Account.Effect H → Stepped H
  | .status .idle => s.stepPriority .idle
  | .readPollInputs _ => if s.glue.page.inChain then s.unchanged else s.startChain
  | .endChain _ _ => (s.withPage { s.glue.page with inChain := false }).unchanged
  | _ => s.unchanged

/-- The account step's effects read in order (main app only). -/
def State.preScanAll (s : State H) (effects : Array (Account.Effect H)) : Stepped H :=
  effects.foldl (fun acc e =>
    let n := acc.state.preScan e
    { state := n.state, effects := acc.effects ++ n.effects }) s.unchanged

/-- Channels a catch-up named for a reset, with their tops: on the page by name (main app), each once, its top kept. -/
def State.name (s : State H) (channels : List ChannelId) (tops : List ChannelTop) : State H :=
  let page := s.glue.page
  let named := channels.foldl (fun acc c => if acc.contains c then acc else acc ++ [c]) page.named
  let newTops := tops.foldl (fun acc t => (acc.filter (·.channel != t.channel)) ++ [t]) page.tops
  let changed := named != page.named || tops.any fun t => page.tops.find? (·.channel == t.channel) != some t
  if changed then (s.withPage { page with named, tops := newTops }).rerank else s

end SyncCore.One

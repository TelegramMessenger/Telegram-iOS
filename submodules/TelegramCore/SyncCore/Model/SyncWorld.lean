import Model.PriorityWorld
import Model.ChatListWorld
import Model.TopicListWorld
import Model.RefsWorld
import Model.RefreshWorld
import Model.CounterWorld
import Model.RStore
import Model.OneHistory
import SyncCore.One.Step

/-!
The first world of the one step (phase B, Task 10): the M3 world (`main`: the model server, the network, the store, the
account and channel machines, and the model's host performing their effects) with the one step's own glue beside it,
stepped by `One`'s linked functions only.

- A machine's effects are read as the one step reads them, at emission and in order (`One.State.afterMachine`, the part
  of `State.stepNow` after the machine's step): the account's pre-scanned, then each as the step gives it; a channel
  step's each (a reset's read of a channel off the first page kept while held), then the first page's work. One M3 move
  may step the channel machine several times (a reset's fold, a difference commit's asks); its effects are read
  together, after the move, and the first page's work once.
- The first launch's hold and its `chainStarted` are `One`'s (`launchGlue`, as `onHost .launched` and the run of the
  input it posts); the other machines start where the M3 world starts the channel machine (`onStoredStateRead`).
- The host's own inputs and the clocks are `One.State.step` itself: the first page's read (`firstPage`), a chain end's
  read (`chainEnd`, after `Effect.readFirstPage (some g)`), the host's one timer (`tick`), the inbox's head (`run`).
  The host runs the inbox at once; here a run is a move of its own, so other moves may come between (`asRun` reads the
  page as it is when the input runs).
- A channel effect the one step keeps (`Glue.kept`) is not performable until it is handed back (the release, or a
  first page it is on): the M3 world's list keeps it, and its `chPerform` is not taken.
- A page answered (`answerPage`) records the channel's position: the server's pts then, the store's state then (the
  page's write transaction); it is observed later (`observe`, `One.observe`), the store having moved meanwhile or not.

The seven queue domains' worlds sit beside it (phase C3, O2: `cl`, `tl`, `rs`, `ob`, `rf`, `rx`, `ct`), whole and
unheld: each moves by its own world's moves (`SChoice.cl` … `.ct`) and, on every M3 move, as its own world's `.main`
step sets it (`domainsAfterMain`; a page's record and its observation leave them as they are, as each world's `.main`
step does), so each is a projection of this world (`cWorld` … `uWorld`, `Proofs/One/Domains.lean`). History and the
priority world's held domains are not among them. The extension's moves leave the glue alone; a kill takes it with the
app's machines (the host builds a new one step at the next launch), and each domain's machine with it.
-/

namespace SyncCore.One

/-- What `State.stepNow` does after the machine's step (Task 10): the pre-scan of the effects, each effect as the step
gives it, what runs after (`Proofs/One/World.lean`, `stepNow_afterMachine`). -/
def State.afterMachine (s : State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) : Stepped H :=
  let pre := s.preRun x effects
  let glued := effects.foldl (fun acc e =>
    let n := acc.state.glueOne e
    { state := n.state, effects := acc.effects ++ n.effects }) ({ state := pre.state, effects := #[] } : Stepped H)
  let after := glued.state.afterRun x
  { state := after.state, effects := pre.effects ++ glued.effects ++ after.effects }

/-- After an account step with `effects` (`afterMachine` reads only that the input is the account's). -/
def State.afterAccount (s : State H) (effects : Array (Account.Effect H)) : Stepped H :=
  s.afterMachine (.account .launched) (effects.map .account)

/-- After a channel step with `effects` (`afterMachine` reads only that the input is the channel machine's). -/
def State.afterChannels (s : State H) (effects : Array (Channels.Effect H)) : Stepped H :=
  s.afterMachine (.channels (.sighted ⟨0⟩)) (effects.map .channels)

/-- A first `launched` (main app): the first launch's hold, then the `chainStarted` it posts ahead of the account's
launch, run (`onHost .launched`; the account's launch is the M3 world's). -/
def State.launchGlue (s : State H) : Stepped H :=
  ({ s with glue := { s.glue with launched := true, launchHold := s.isMainApp } } : State H).stepNow (.priority .chainStarted)

/-- The priority machine's effects: the only timers the glue keeps in the world (the M3 world keeps the account's and
the channels'). -/
def Effect.isPriority : Effect H → Bool
  | .machine (.priority _) => true
  | _ => false

end SyncCore.One

namespace Model

open SyncCore

/-- The one step's configuration in the world: the main app's, its policies the M3 world's. -/
def oneConfig (w : World) : One.Config :=
  { kind := .mainApp, gapWaitMillis := w.policy.gapWaitMillis, channelLimit := w.limits.differenceSlice }

structure SyncWorld where
  /-- Today's M3 world: the server, the network, the store, the account and channel machines. -/
  main : World
  /-- One's glue, stepped only by One's linked functions. -/
  glue : One.Glue Unit := {}
  prio : Priority.State := Priority.initial { kind := .mainApp, capMillis := 10000 }
  clock : One.Clock := { wall := 0, up := 0, connected := 0 }
  /-- The chains whose end asked the host for the first page (`Effect.readFirstPage (some g)`), oldest first. -/
  chainEnds : List Nat := []
  /-- The queue domains' worlds (phase C3, O2), each stepped by its own moves and set by its own world's `.main` step on
  every M3 move (`domainsAfterMain`). -/
  cl : ChatListWorld := { dialogs := [], nextDate := 0 }
  tl : TopicListWorld := { topics := [], nextDate := 0 }
  rs : ReadStateWorld := { chats := [] }
  ob : OutboxWorld := {}
  rf : RefsWorld := { chats := [] }
  rx : RefreshWorld := RefreshWorld.start
  ct : CounterWorld := { chats := [] }
  /-- The finer store (phase C3, O3): the host's message store, written as each M3 move wrote `main`'s
  (`RStore.afterMain`). Its default stands for no store: the reachable worlds start it at `RStore.ofStore` of theirs. -/
  rstore : RStore := { state := none }
  /-- History's machine (phase C4b.3b-2), its fills, links and revalidations writing the finer store. -/
  hist : OneHistory := {}
  deriving Repr, Inhabited

/-! The queue domains' worlds as projections of the one world. -/

def SyncWorld.cWorld (w : SyncWorld) : CWorld := { main := w.main, cl := w.cl }
def SyncWorld.tWorld (w : SyncWorld) : TWorld := { main := w.main, tl := w.tl }
def SyncWorld.rWorld (w : SyncWorld) : RWorld := { main := w.main, rs := w.rs }
def SyncWorld.oWorld (w : SyncWorld) : OWorld := { main := w.main, ob := w.ob }
def SyncWorld.fWorld (w : SyncWorld) : FWorld := { main := w.main, rf := w.rf }
def SyncWorld.rxWorld (w : SyncWorld) : RXWorld := { main := w.main, rx := w.rx }
def SyncWorld.uWorld (w : SyncWorld) : UWorld := { main := w.main, ct := w.ct }

/-- `v` with each queue domain as its own world's `.main c` step sets it from `w`, `c` an M3 move from `w.main` to
`v.main` (the counters' with the host's stats view, as `UWorld.next`), and the finer store written as the move wrote
M3's (`RStore.afterMain`). -/
def SyncWorld.domainsAfterMain (w : SyncWorld) (c : Choice) (v : SyncWorld) : SyncWorld :=
  { v with cl := w.cl.afterMain w.main c, tl := w.tl.afterMain w.main c, rs := w.rs.afterMain w.main c,
           ob := w.ob.afterMain w.main c, rf := w.rf.afterMain w.main c, rx := w.rx.afterMain w.main c,
           ct := w.ct.noteStats (w.ct.afterMain w.main c), rstore := w.rstore.afterMain w.main c v.main,
           hist := w.hist.afterMain w.main c v.main w.rstore (w.rstore.afterMain w.main c v.main) }

/-- The one step's state as the glue reads it: the M3 world's channel machine, the priority machine, the glue and the
clocks; the other machines as `One.initial` has them (the glue reads none of them). -/
def SyncWorld.view (w : SyncWorld) : One.State Unit :=
  let base : One.State Unit := One.initial (oneConfig w.main)
  { base with clock := w.clock, glue := w.glue,
              sync := { base.sync with channels := w.main.chan.core.getD base.sync.channels, priority := w.prio } }

/-- The chains a step's effects asked the first page for. -/
def chainEndsOf (effects : Array (One.Effect Unit)) : List Nat :=
  effects.toList.filterMap fun
    | .readFirstPage (some g) => some g
    | _ => none

/-- The glue, the priority machine and the clocks as `st` left them. -/
def SyncWorld.adopt (w : SyncWorld) (st : One.Stepped Unit) : SyncWorld :=
  { w with glue := st.state.glue, prio := st.state.sync.priority, clock := st.state.clock,
           chainEnds := w.chainEnds ++ chainEndsOf st.effects }

/-- A glue step's end, as `One.State.step` ends one: the priority machine's timers kept, the wake. -/
def SyncWorld.settle (w : SyncWorld) (st : One.Stepped Unit) : SyncWorld :=
  let kept := (st.state.absorb none (st.effects.filter One.Effect.isPriority)).state
  w.adopt { state := (({ state := kept, effects := #[] } : One.Stepped Unit).withWake).state, effects := st.effects }

/-- The account effects the M3 move `c` emitted: what joined the list (a perform takes one out and emits none). -/
def newAccountEffects (c : Choice) (before after : World) : Array (Account.Effect Unit) :=
  match c with
  | .perform _ | .kill => #[]
  | _ => (after.effects.drop before.effects.length).toArray

/-- The channel effects the M3 move `c` emitted (a channel perform takes one out and emits none). -/
def newChannelEffects (c : Choice) (before after : World) : Array (Channels.Effect Unit) :=
  match c with
  | .chPerform _ | .kill => #[]
  | _ => (after.chan.effects.drop before.chan.effects.length).toArray

/-- The move stepped the channel machine: it moved, or emitted. -/
def channelStepped (c : Choice) (before after : World) : Bool :=
  after.chan.core != before.chan.core || !(newChannelEffects c before after).isEmpty

/-- A non-kill, non-extension M3 move's glue, as the one step reads what the move's machines emitted: a launch's hold,
the account's effects (`One.State.afterAccount`), then the channels' if the channel machine stepped
(`afterChannels`). -/
def SyncWorld.mainGlue (w : SyncWorld) (c : Choice) (main : World) : One.Stepped Unit :=
  let s := ({ w with main } : SyncWorld).view
  let launch := if c == .launch then s.launchGlue else s.unchanged
  let acct := launch.then (·.afterAccount (newAccountEffects c w.main main))
  if channelStepped c w.main main then acct.then (·.afterChannels (newChannelEffects c w.main main)) else acct

/-- The other machines start where the M3 world starts the channel machine (the host's `startOthers`). -/
def startOthers (main : World) (st : One.Stepped Unit) : One.Stepped Unit :=
  if main.chan.core.isSome && !st.state.glue.started then st.then (·.onStoredStateRead true none) else st

/-- After the M3 move `c` to `main`: a kill takes the glue with the app's machines; the extension's moves leave it
alone; any other move's effects are read as the one step reads them (`mainGlue`), and the other machines start where
the M3 world starts the channel machine. Each queue domain moves as its own world's `.main c` step moves it
(`domainsAfterMain`). -/
def SyncWorld.afterMain (w : SyncWorld) (c : Choice) (main : World) : SyncWorld :=
  match c with
  | .kill => w.domainsAfterMain .kill { main }
  | _ =>
    if c.isExt then w.domainsAfterMain c { w with main }
    else (w.domainsAfterMain c { w with main }).settle (startOthers main (w.mainGlue c main))

/-- The one step keeps this move from happening: the perform of a channel effect it keeps. A page's moves are the one
world's own choices (`answerPage`, `observe`), never taken as plain M3 moves (phase C3, O1). -/
def SyncWorld.holds (w : SyncWorld) : Choice → Bool
  | .chPerform i =>
    match w.main.chan.effects[i]? with
    | some e => w.glue.kept.channelEffects.contains e
    | none => false
  | .recordPage _ | .observe _ => true
  | _ => false

/-- The first page's entries as the host builds them from the store: the channels in page order, ranked so. -/
def pageEntries (channels : List Nat) : List One.PageEntry :=
  ((List.range channels.length).zip channels).map fun x => { channel := some ⟨x.2⟩, rank := [channels.length - x.1] }

/-- The inbox's head, if any, is the priority machine's (the only inputs the glue posts in this world). -/
def SyncWorld.runsPriority (w : SyncWorld) : Bool :=
  match w.view.next with
  | some p => match p.input with
    | .priority _ => true
    | _ => false
  | none => false

inductive SChoice where
  /-- An M3 move, unless the one step keeps it. -/
  | main (c : Choice)
  /-- The host reads the first page from the store: its channels in order, and whether a chat-list hole lies above
  it. -/
  | firstPage (channels : List Nat) (holeAbove : Bool)
  /-- The host's read of the first page for the `i`-th chain end is done (`firstPageChainEnd`). -/
  | chainEnd (i : Nat)
  /-- The host's one timer fires at `c`. -/
  | tick (c : One.Clock)
  /-- The inbox's head runs. -/
  | run
  /-- A chat-list page answers a channel: its position is recorded. -/
  | answerPage (channel : Nat)
  /-- The `i`-th recorded position is observed, as a page's commit observes it. -/
  | observe (i : Nat)
  /-- A queue domain's own move (phase C3, O2): its world's move, nothing else changed. -/
  | cl (c : ClChoice)
  | tl (c : TlChoice)
  | rs (c : RsChoice)
  | ob (c : ObChoice)
  | rf (c : RfChoice)
  | rx (c : RxChoice)
  | ct (c : CtChoice)
  /-- A move of history's machine, of its host or of the views (phase C4b.3b-2; `OneHistory.next`). -/
  | hs (c : HChoice)
  deriving DecidableEq, Repr, Inhabited

/-- A quiescent move of the one world: M3's, the glue's own, and each domain's and history's own quiescent moves
(phase C4c). -/
def SChoice.quiescent : SChoice → Bool
  | .main c => c.quiescent
  | .firstPage .. | .answerPage _ => false
  | .chainEnd _ | .tick _ | .run | .observe _ => true
  | .cl c => c.quiescent
  | .tl c => c.quiescent
  | .rs c => c.quiescent
  | .ob c => c.quiescent
  | .rf c => c.quiescent
  | .rx c => c.quiescent
  | .ct c => c.quiescent
  | .hs c => c.quiescent

/-- A queue domain's own move. -/
def SChoice.domain : SChoice → Bool
  | .cl _ | .tl _ | .rs _ | .ob _ | .rf _ | .rx _ | .ct _ => true
  | _ => false

/-- The recorded position observed: the M3 move `observe` (to `main`), its channel effects read as a channel step's. -/
def SyncWorld.observed (w : SyncWorld) (main : World) : SyncWorld :=
  let moved : SyncWorld := { w with main }
  moved.settle (moved.view.afterChannels (main.chan.effects.drop w.main.chan.effects.length).toArray)

def SyncWorld.next (w : SyncWorld) : SChoice → Option SyncWorld
  | .main c => if w.holds c then none else (w.main.next c).map (w.afterMain c)
  | .firstPage channels holeAbove =>
    if w.main.core.isSome then some (w.adopt (w.view.step w.clock (.host (.firstPage (pageEntries channels) holeAbove))))
    else none
  | .chainEnd i =>
    if w.main.core.isSome then
      w.chainEnds[i]?.map fun g =>
        ({ w with chainEnds := w.chainEnds.eraseIdx i } : SyncWorld).adopt (w.view.step w.clock (.host (.firstPageChainEnd g)))
    else none
  | .tick c => if w.main.core.isSome then some (w.adopt (w.view.step c (.host .wake))) else none
  | .run => if w.main.core.isSome && w.runsPriority then some (w.adopt (w.view.step w.clock .run)) else none
  | .answerPage ch => (w.main.next (.recordPage ch)).map fun main => { w with main }
  | .observe i => (w.main.next (.observe i)).map w.observed
  | .cl d => (w.cl.next d).map fun cl => { w with cl }
  | .tl d => (w.tl.next d).map fun tl => { w with tl }
  | .rs d => (w.rs.next d).map fun rs => { w with rs }
  | .ob d => (w.ob.next d).map fun ob => { w with ob }
  | .rf d => (w.rf.next d).map fun rf => { w with rf }
  | .rx d => (w.rx.next d).map fun rx => { w with rx }
  | .ct d => (w.ct.move d).map fun ct => { w with ct }
  | .hs d => (w.hist.next w.rstore w.main.server w.main.chan.left d).map fun x => { w with hist := x.1, rstore := x.2 }

inductive SStep : SyncWorld → SyncWorld → Prop
  | next (c : SChoice) : w.next c = some w' → SStep w w'

/-- The queue domains' data a world starts with: each domain world's `initial` data (phase C3, O2). -/
structure SDomains where
  dialogs : List ClDialog
  nextDate : Nat
  pinned : List Nat
  topics : List TlTopic
  topicsNextDate : Nat
  rsChats : List RsChat
  refKeys : List Refs.Key
  ctChats : List CtChat

/-- Its hypotheses, as each domain's `initial` states them. -/
structure SDomains.Ok (d : SDomains) : Prop where
  dialogs : ClDialog.wellFormed d.dialogs
  dates : ∀ x ∈ d.dialogs, 0 < x.key.timestamp ∧ x.key.timestamp < d.nextDate
  pinnedNodup : d.pinned.Nodup
  pinnedListed : ∀ p ∈ d.pinned, p ∈ d.dialogs.map (·.peer)
  topics : TlTopic.wellFormed d.topics
  topicDates : ∀ t ∈ d.topics, t.key.timestamp < d.topicsNextDate
  rsKeys : (d.rsChats.map (·.key)).Nodup
  rsOwed : ∀ c ∈ d.rsChats, c.owed
  refKeys : d.refKeys.Nodup
  ctKeys : (d.ctChats.map (·.key)).Nodup
  ctInitial : ∀ c ∈ d.ctChats, c.Initial

inductive SReachable : SyncWorld → Prop
  | initial (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (d : SDomains) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages → d.Ok →
      SReachable { main := World.initial shape baseDate limits policy ptsTotalLimit,
                   cl := { dialogs := d.dialogs, nextDate := d.nextDate, pinned := d.pinned },
                   tl := { topics := d.topics, nextDate := d.topicsNextDate }, rs := { chats := d.rsChats }, ob := {},
                   rf := { chats := d.refKeys.map fun k => { key := k, settled := 0, gen := 0 } },
                   rx := RefreshWorld.start, ct := { chats := d.ctChats },
                   rstore := RStore.ofStore (World.initial shape baseDate limits policy ptsTotalLimit).store }
  /-- A fresh login (M8a): the M3 world's fresh base. -/
  | fresh (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (resetPage : Nat) (d : SDomains) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages → d.Ok →
      SReachable { main := World.fresh shape baseDate limits policy ptsTotalLimit resetPage,
                   cl := { dialogs := d.dialogs, nextDate := d.nextDate, pinned := d.pinned },
                   tl := { topics := d.topics, nextDate := d.topicsNextDate }, rs := { chats := d.rsChats }, ob := {},
                   rf := { chats := d.refKeys.map fun k => { key := k, settled := 0, gen := 0 } },
                   rx := RefreshWorld.start, ct := { chats := d.ctChats },
                   rstore := RStore.ofStore (World.fresh shape baseDate limits policy ptsTotalLimit resetPage).store }
  | step : SReachable w → SStep w w' → SReachable w'

/-! ### What the theorems say, checked -/

/-- A channel has work in the app's channel machine (`Priority.channelHasWork`; none without a machine). -/
def SyncWorld.work (w : SyncWorld) (c : ChannelId) : Bool :=
  match w.main.chan.core with
  | some core => Priority.channelHasWork (core.get c)
  | none => false

/-- `chatListCurrent`'s definition with the real channels: the chain committed, the first page read with no hole above
it, none of its channels with work in the app's channel machine. -/
def SyncWorld.pageCurrentReal (w : SyncWorld) : Prop :=
  w.prio.committed = true ∧ w.glue.page.known = true ∧ w.glue.page.holeAbove = false ∧
    ∀ c ∈ w.glue.page.channels, w.work c = false

def SyncWorld.pageCurrentRealB (w : SyncWorld) : Bool :=
  w.prio.committed && w.glue.page.known && !w.glue.page.holeAbove && w.glue.page.channels.all (!w.work ·)

/-- Every kept channel effect is a reset's read its channel still runs, on the M3 world's list. -/
def SyncWorld.keptOkB (w : SyncWorld) : Bool :=
  w.glue.kept.channelEffects.all fun e =>
    w.main.chan.effects.contains e && match e, w.main.chan.core with
      | .readState t c, some core => (core.get c).running == some (.read t true)
      | _, _ => false

/-- Something is kept only while held. -/
def SyncWorld.keptHeldB (w : SyncWorld) : Bool := w.glue.kept.channelEffects.isEmpty || w.view.held

/-- The other machines have not started while the store has no state. -/
def SyncWorld.silentB (w : SyncWorld) : Bool := w.main.store.state.isSome || !w.glue.started

/-! ### Runs -/

/-- The quiescent M3 moves, every channel effect's perform among them (one the one step keeps is not taken). -/
def World.quiescentMains (w : World) : List Choice :=
  [Choice.unwatch 0, .perform 0, .deliver 0, .answer 0, .fire 0, .answerAccountReset 0, .commitAccountReset 0,
    .answerFirstPages 0, .commitFirstLaunch 0, .extPerform 0, .extDeliver 0, .extAnswer 0, .extFire 0] ++
  (List.range w.chan.effects.length).map Choice.chPerform ++
  [.chDeliver 0, .chAnswer 0, .chFire 0, .deliverPush 0, .chDeliverPush 0, .deliverReset, .deliverCoveredReset,
    .launch] ++ w.server.shape.channels.map Choice.openChannel

/-- The host's timer at the earliest deadline: every clock moved by as much (connected the whole time). -/
def SyncWorld.tickChoice? (w : SyncWorld) : Option SChoice :=
  let s := w.view
  let waits := w.glue.timers.map fun t => t.due - s.now t.kind
  match waits.min? with
  | some d => some (.tick { wall := w.clock.wall + d, up := w.clock.up + d, connected := w.clock.connected + d })
  | none => none

/-- The domains' quiescent moves (phase C4d): each machine's perform, answer, delivery and timer, the chat list's and
the topic lists' host feeds. The runs draw none of the domains' environment moves. A domain with a synced Boolean
stops once it holds, and the refresh machine fires only an owed entry's timer (`RXWorld.quiescentChoice?`'s rule):
its periods start work again for ever, and the theorems say a synced world is reached, not that it stays
(`sw_domains_synced`). -/
def SyncWorld.quiescentDomains (w : SyncWorld) : List SChoice :=
  ([ClChoice.perform 0, .answer 0, .deliver 0, .fire 0, .want, .unwant].map SChoice.cl ++
    ([TlChoice.perform 0, .answer 0, .answerConfirm 0, .deliver 0, .fire 0, .unwant] ++
      w.tl.viewing.map TlChoice.want).map SChoice.tl ++
    (if ReadStateSynced.b w.rs then [] else [RsChoice.perform 0, .answer 0, .deliver 0, .fire 0].map SChoice.rs) ++
    (if OutboxSynced.b w.ob then [] else [ObChoice.perform 0, .answer 0, .deliver 0, .fire 0].map SChoice.ob) ++
    (if RefsSynced.b w.rf then [] else [RfChoice.perform 0, .answer 0, .deliver 0, .fire 0].map SChoice.rf) ++
    ((if w.rx.held then [RxChoice.release] else []) ++ [RxChoice.perform 0, .answer 0, .deliver 0, .deliverPush 0] ++
      (w.rxWorld.owedTimer?.map RxChoice.fire).toList).map SChoice.rx ++
    [CtChoice.perform 0, .answer 0, .deliver 0, .fire 0].map SChoice.ct).filter SChoice.quiescent

/-- History's quiescent moves the one world takes (phase C4d): the machine's, its host's feeds of every chat's main
history's first hole, then its withdrawals, a timer last (no revalidation: `HistorySynced` asks only for holes, and a
validation fed and dropped in turn would never end); none once no viewed space has a hole but a left channel's
(`HistorySynced.bL`: the machine's preloads and pauses go on, a left channel's view is asked again every 20 s for ever
and refused, and `sw_synced_reachable_left` says that world is reached). -/
def SyncWorld.quiescentHistory (w : SyncWorld) : List SChoice :=
  if HistorySynced.bL ((w.hist.at w.rstore).project (oneChats w.rstore w.main.server)) (w.main.chan.left.map fun c => histKey (.channel ⟨c⟩)) then [] else
  (([HChoice.perform 0, .answer 0, .confirmAnswer 0, .deliver 0] ++
    ((oneChats w.rstore w.main.server).map fun (c : OneChat) => HChoice.want c.chat.peer Space.main) ++
    (w.hist.world.viewing.map fun v => HChoice.want v.1 v.2) ++
    [HChoice.unwant, .unvalidate, .unlink, .fire 0]).map SChoice.hs).filter SChoice.quiescent

/-- Phase C4g: revalidation's quiescent moves once history is synced: the machine's, a validation fed for every viewed
space the app revalidates (outside a left channel; the main history's alone before C4k, and with `mainOnly`, the runs'
mutant) with ids left to revalidate, then a timer. None once none has any. -/
def SyncWorld.revalidationChoices (w : SyncWorld) (mainOnly : Bool := false) : List SChoice :=
  let h := (w.hist.at w.rstore).project (oneChats w.rstore w.main.server)
  let left := w.main.chan.left.map fun c => histKey (.channel ⟨c⟩)
  let owing := h.viewing.filter fun v => v.2.validated && (!mainOnly || v.2 == Space.main) && !left.contains v.1 &&
    !((h.store v.1).toValidateIn h.spacesOf v.2).isEmpty
  if owing.isEmpty then [] else
  (([HChoice.perform 0, .answer 0, .confirmAnswer 0, .deliver 0] ++ owing.map (fun v => HChoice.validate v.1 v.2) ++
    [HChoice.fire 0]).map SChoice.hs).filter SChoice.quiescent

def SyncWorld.revalidateQ (w : SyncWorld) (mainOnly : Bool := false) : Nat → SyncWorld
  | 0 => w
  | fuel + 1 =>
    match ((w.revalidationChoices mainOnly).find? fun c => (w.next c).isSome) with
    | some c => match w.next c with
      | some next => next.revalidateQ mainOnly fuel
      | none => w
    | none => w

/-- The first quiescent move: the inbox's head, a chain end's read, a page's observation, an M3 quiescent move the one
step does not keep, history's and a domain's (phase C4d), else the host's timer. -/
def SyncWorld.quiescentChoice? (w : SyncWorld) : Option SChoice :=
  (([SChoice.run, .chainEnd 0, .observe 0] ++ w.main.quiescentMains.map SChoice.main ++ w.quiescentHistory ++
      w.quiescentDomains).find? fun c => (w.next c).isSome)
    |>.orElse fun _ => w.tickChoice?

def SyncWorld.quiesce (w : SyncWorld) : Nat → SyncWorld
  | 0 => w
  | fuel + 1 =>
    match w.quiescentChoice? with
    | some c => match w.next c with
      | some next => next.quiesce fuel
      | none => w
    | none => w

/-- The first page the runs read: the server's ranking's first `size` chats' channels (`PWorld.drawnPage`'s). -/
def SyncWorld.drawnPage (w : SyncWorld) (size : Nat) : List Nat :=
  (w.main.server.ranked.take size).filterMap fun r => match r.chat with
    | .channel id => some id
    | _ => none

/-- The M3 pick of an `overtake` run, which steers for an account reset another writer moves past. The window is narrow:
the extension's polls have the app's `pts_total_limit`, so it must hold a slice answered before the gap passed the limit.
With no reset in flight, half the picks take the extension to such an answer, which then waits (never delivered), then
kill the app until the server is past the limit, and take the app to its poll. With
one in flight, five in six make a server write until its pts is past the reset's reply, then move the extension alone. -/
def World.overtaking (w : World) (rng : Rng) : Choice × Rng :=
  let coin := rng.below 6
  let replies := w.accountResets.map (·.2) ++ w.accountResetAnswers.map (·.2.1)
  let answered := w.extInbox.any fun
    | .answered .. => true
    | _ => false
  let kinds := match replies.max? with
    | some reply => if coin.value == 0 then [] else if w.server.pts ≤ reply then [0] else [14, 16, 17, 19, 20]
    | none =>
      if coin.value < 3 then []
      else if !answered then [14, 16, 17, 19, 20]
      else if w.store.pts + w.ptsTotalLimit.getD 0 < w.server.pts then [5, 6, 8, 11]
      else if w.core.isSome then [10] else [0]
  match kinds.filter fun k => 0 < w.choicesOf k with
  | [] =>
    let picked := w.randomChoice coin.rng
    if answered && replies.isEmpty && picked.1.kind == 19 then (.foreground, picked.2) else picked
  | enabled =>
    let kindDrawn := coin.rng.below enabled.length
    let kind := enabled.getD kindDrawn.value 0
    let index := kindDrawn.rng.below (w.choicesOf kind)
    (choiceOf w kind index.value, index.rng)

/-- A seeded random step: one in twenty each the host's read of the first page, a chain end's read, a second passing
(the host's timer fires what is due), a page answering one of the shape's channels, the oldest position observed, two
in twenty the inbox's head; the rest the M3 world's random pick (skipped while the one step keeps it). With `overtake`
the M3 picks steer for a reset the extension moves the store past (`World.overtaking`). The last component is the M3 pick, for `writeRow`. -/
def SyncWorld.randomStep (w : SyncWorld) (rng : Rng) (size : Nat) (overtake : Bool := false) :
    SyncWorld × Rng × Bool × Option Choice :=
  let drawn := rng.below 20
  let channels := w.main.server.shape.channels
  match drawn.value with
  | 0 => ((w.next (.firstPage (w.drawnPage size) false)).getD w, drawn.rng, false, none)
  | 1 => ((w.next (.chainEnd 0)).getD w, drawn.rng, false, none)
  | 2 => ((w.next (.tick { wall := w.clock.wall + 1000, up := w.clock.up + 1000, connected := w.clock.connected + 1000 })).getD w,
      drawn.rng, false, none)
  | 3 | 4 => ((w.next .run).getD w, drawn.rng, false, none)
  | 5 =>
    let pick := drawn.rng.below channels.length
    ((channels[pick.value]?.bind fun c => w.next (.answerPage c)).getD w, pick.rng, false, none)
  | 6 => ((w.next (.observe 0)).getD w, drawn.rng, false, none)
  | _ =>
    let picked := if overtake then w.main.overtaking drawn.rng else w.main.randomChoice drawn.rng
    ((w.next (.main picked.1)).getD w, picked.2, w.holds picked.1, some picked.1)

/-- Every chat history's projection knows. -/
def SyncWorld.histChats (w : SyncWorld) : List OneChat := oneChats w.rstore w.main.server

/-- The spaces the runs view (phase C4k): the main history, the tags of `oneRunSpaces`, its two threads' own spaces and
a thread's tag space. -/
def oneRunViews : List Space := [Space.main, (none, 1), (none, 2), (none, 4), (none, 1024), (some 5, 0), (some 7, 0),
  (some 5, 1)]

/-- The runs' map of threads and tags (phase C4k), as the standalone history runs': an even id in thread 5, else one of
three in thread 7; an odd id tag 1 and tag 4, one of three tag 2 and tag 1024. -/
def oneRunSpaces : List (Nat × MsgSpaces) :=
  (List.range 400).filterMap fun i =>
    let ms : MsgSpaces := { thread := if i % 2 == 0 then some 5 else if i % 3 == 0 then some 7 else none,
                            tags := (if i % 2 == 1 then [1, 4] else []) ++ (if i % 3 == 0 then [2, 1024] else []) }
    if ms == ({} : MsgSpaces) then none else some (i, ms)

/-- A seeded random move of history's machine, its host or the views: a view of any of `oneRunViews` opened (one in
eighteen) or closed (one in thirty-six), a viewed space's first hole or revalidation wanted, an input, an effect, a
request or a confirmation taken from anywhere in its list, a failure, a timer, a link to a server's message of a space, a
want withdrawn, a retag (a stored message's tag toggled, its thread kept), a thread's tag space seeded. -/
def SyncWorld.randomHistory (w : SyncWorld) (rng : Rng) : Option HChoice × Rng :=
  let h := w.hist.world
  let chats := w.histChats
  let drawn := rng.below 36
  let pick := drawn.rng.below 60
  let at_ (n : Nat) : Nat := if n == 0 then 0 else pick.value % n
  let viewed := h.viewing[at_ h.viewing.length]?
  let c : Option HChoice := match drawn.value with
    | 0 | 1 => chats[at_ chats.length]?.map fun c => .viewOn c.chat.peer (oneRunViews.getD (pick.value / 7 % oneRunViews.length) Space.main)
    | 2 => viewed.map fun v => .viewOff v.1 v.2
    | 3 | 4 | 5 | 6 => viewed.map fun v => .want v.1 v.2
    | 7 | 8 => viewed.map fun v => .validate v.1 v.2
    | 9 | 10 | 11 | 12 | 13 | 14 => some (.deliver (at_ h.inbox.length))
    | 15 | 16 | 17 | 18 | 19 | 20 => some (.perform (at_ h.effects.length))
    | 21 | 22 | 23 => some (.answer (at_ h.requests.length))
    | 24 | 25 => some (.confirmAnswer (at_ h.confirms.length))
    | 26 => some (if pick.value % 2 == 0 then .fail (at_ h.requests.length) else .confirmFail (at_ h.confirms.length))
    | 27 | 28 => some (.fire (at_ h.timers.length))
    | 31 => chats[at_ chats.length]?.map fun c => .dialogTop c.chat.peer false
    | 29 | 30 =>
      let sp := oneRunViews.getD (pick.value / 7 % oneRunViews.length) Space.main
      chats[at_ chats.length]?.bind fun c =>
        let ids := c.chat.server.filter fun i => (w.rstore.spacesOf i).contains sp
        ids[pick.value % (ids.length + 1)]?.map fun i => .link c.chat.peer sp i
    | 33 | 34 => chats[at_ chats.length]?.bind fun c =>
        let stored := c.history.stored
        stored[pick.value % (stored.length + 1)]?.map fun i =>
          let e := (w.rstore.spaces.lookup i).getD {}
          let t := [1, 2, 4, 1024].getD (pick.value / 3 % 4) 1
          .retag c.chat.peer i { e with tags := if e.tags.contains t then e.tags.erase t else e.tags ++ [t] }
    | 35 => chats[at_ chats.length]?.map fun c => .seed c.chat.peer (some 5, 1 + pick.value % 2)
    | 32 => some (if pick.value % 3 == 0 then .unwant else if pick.value % 3 == 1 then .unvalidate else .unlink)
    | _ => none
  (c, pick.rng)

/-- What history's runs reached: pages that wrote a history; of them, holding an id made above the stored pts (ahead of
the store), leaving out an id heard deleted (behind it), sent before a gap (a channel's stale close); commits a gap
refused; live ids an account reset deleted; ids found gone before the store heard; phase C4f's refusals: confirmations
answered or refused whose page's chat is not the chat they name, confirmations refused as a left channel's, those whose
refusal the page's chat decides otherwise than the named chat would, requests refused as a left channel's. -/
def historyCases (before after : SyncWorld) (c : SChoice) : List Nat :=
  let b (x : Bool) : Nat := if x then 1 else 0
  match c with
  | .hs (.perform i) => match before.hist.world.effects[i]? with
    | some (.commit _ plan) => match plan.content.bind before.hist.world.record? with
      | some a =>
        let wrote := after.rstore.chats != before.rstore.chats || after.rstore.channels != before.rstore.channels
        let f := (oneFacts before.rstore before.main.server).find? (·.chat.chat.peer == a.entry.key.peer)
        let ahead := f.any fun f => a.ids.any fun i => !createdAtOrBeforeB f.log f.pts i
        let behind := a.ids.any fun i => before.hist.heard.contains (a.entry.key.peer, i)
        [b wrote, b (wrote && ahead), b (wrote && behind), b (wrote && a.gaps == 0), b (!wrote && a.gaps == 0), 0,
          after.rstore.gone.length - before.rstore.gone.length, 0, 0, 0, 0]
      | none => []
    | _ => []
  | .main (.commitAccountReset _) =>
    let removed := after.hist.heard.drop before.hist.heard.length
    [0, 0, 0, 0, 0, (removed.filter fun d => before.histChats.any fun c => c.chat.peer == d.1 && c.chat.server.contains d.2).length, 0,
      0, 0, 0, 0]
  | .hs (.confirmAnswer i) => match before.hist.world.confirms[i]? with
    | some q =>
      let isLeft (k : Nat) : Bool := before.main.chan.left.any fun ch => histKey (.channel ⟨ch⟩) == k
      let page := before.hist.world.confirmChat q
      let refused := (before.hist.refused before.main.chan.left (.confirmAnswer i)).isSome
      [0, 0, 0, 0, 0, 0, 0, b (page != q.2.2.1), b refused, b (isLeft page != isLeft q.2.2.1), 0]
    | none => []
  | .hs (.answer i) =>
    if (before.hist.refused before.main.chan.left (.answer i)).isSome then [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1] else []
  | _ => []

structure SyncRunSummary where
  seed : Nat
  agreedEveryStep : Bool
  /-- Every step that reported `chatListCurrent` left a world where its definition holds of the real channels. -/
  soundEveryStep : Bool
  /-- Every kept channel effect was a reset's read its channel still ran, and was kept only while held. -/
  keptEveryStep : Bool
  /-- The other machines never ran before the store had a state. -/
  silentEveryStep : Bool
  /-- Every observation left the store as it was, and gave its channel work exactly when its position was above the
  state the channel compared it with, or the channel had work, was excluded, or an idle one's view asked for a poll. -/
  observedEveryStep : Bool
  /-- The inbox's head was always the priority machine's. -/
  inboxEveryStep : Bool
  /-- The finer store refined M3's after every step, every dated id in its chat's history (`RStore.refinesB`,
  `RStore.storedB`, phase C3). -/
  refinedEveryStep : Bool
  /-- The finer store agreed with the server after every step: G of each chat's history (`RStore.agreesB`, phase
  C4b.3a; its proof is C4b.3b's). -/
  historyAgreedEveryStep : Bool
  /-- How many steps broke each clause of G's invariant (`RStore.invClauses`, phase C4b.3b): the account's chats' seven,
  the channels' seven, the empty stores', the resets in flight. All 0. -/
  brokenClauses : List Nat
  /-- The quiesced world is synced (the account and every channel), released, with nothing kept, on its way or
  queued, and terminal, its finer store refining M3's. -/
  synced : Bool
  holds : Nat
  /-- M3 picks the one step kept from happening. -/
  keptPicks : Nat
  /-- Reset reads the one step kept, and gave back. -/
  keptReads : Nat
  handedBack : Nat
  currents : Nat
  observes : Nat
  /-- Observations that gave an idle channel without work a poll. -/
  observesPolled : Nat
  capReleases : Nat
  /-- The writes of each of `RStore.afterMain`'s rows (`writeRow`) that changed the store. -/
  writes : List Nat
  /-- Posts M3 deleted and the host kept (`RStore.kept` grew). -/
  keptPosts : Nat
  /-- How many steps broke each clause of history's invariant (`OneHistory.clauses`, phase C4b.3b-2). All 0. -/
  brokenHistory : List Nat := []
  /-- The clauses history's liveness asks that the quiesced world breaks (`OneHistory.goodClauses`). All 0. -/
  brokenGood : List Nat := []
  /-- Phase C4d: the quiesced world's read states, outbox, refs and refreshes synced (`ReadStateSynced.b`, …). -/
  domainsSynced : Bool := true
  /-- Phase C4d: no viewed space of history's projection has a hole but a left channel's (`HistorySynced.bL`, phase C4f:
  `sw_synced_reachable_left`; a left channel's requests are refused and its view's want stays). -/
  historySynced : Bool := true
  /-- Phase C4g: every viewed main history but a left channel's stores exactly the server's ids (`HistoryExact.bK` of the live projection, `sw_exact_reachable_left`). -/
  historyExact : Bool := true
  /-- `HistoryExact.counts` of the quiesced world's live projection: views with a hole, unverified, missing, extra ids. -/
  exactCounts : List Nat := [0, 0, 0, 0]
  /-- Phase C4k: `HistoryExact.countsIn` of the live projection: validated views of any space with a hole of it, an
  unverified id of it, a server id of it missing, a stored id of it the server lacks. -/
  exactInCounts : List Nat := [0, 0, 0, 0]
  /-- Phase C4k: G in every space of the live projection (`HistoryAgrees.bC`). -/
  agreesIn : Bool := true
  /-- The quiesced world has a left channel, whose views `historySynced` excuses. -/
  leftAtEnd : Bool := false
  /-- What the run reached (`historyCases`). -/
  historyReached : List Nat := []
  deriving DecidableEq, Repr, Inhabited

/-- The reply pts of the account resets in flight: asked, and answered but not written. -/
def World.resetReplies (w : World) : List Nat := w.accountResets.map (·.2) ++ w.accountResetAnswers.map (·.2.1)

/-- Which row of `RStore.afterMain` the M3 move `c` from `before` writes: an account plan's commit (0), the
extension's (1), a channel's push or difference (2), its too-long answer or reset plan (3), the account reset (4), past
its answer (5), a first launch (6). -/
def writeRow (before : World) (c : Choice) : Option Nat :=
  match c with
  | .perform i => match before.effects[i]? with
    | some (.commit ..) => some 0
    | _ => none
  | .extPerform i => match before.extEffects[i]? with
    | some (.commit ..) => some 1
    | _ => none
  | .chPerform i => match before.chan.effects[i]? with
    | some (.commit _ plan) => some (if plan.hole.isSome then 3 else 2)
    | _ => none
  | .commitAccountReset i => match before.accountResetAnswers[i]? with
    | some a => some (if a.2.1 < before.store.pts then 5 else 4)
    | none => none
  | .commitFirstLaunch _ => some 6
  | _ => none

structure SyncRunState where
  world : SyncWorld
  rng : Rng
  agreed : Bool := true
  sound : Bool := true
  kept : Bool := true
  silent : Bool := true
  observed : Bool := true
  inbox : Bool := true
  holds : Nat := 0
  keptPicks : Nat := 0
  keptReads : Nat := 0
  handedBack : Nat := 0
  currents : Nat := 0
  observes : Nat := 0
  observesPolled : Nat := 0
  capReleases : Nat := 0
  refined : Bool := true
  historyAgreed : Bool := true
  broken : List Nat := List.replicate 22 0
  writes : List Nat := List.replicate 7 0
  keptPosts : Nat := 0
  /-- Half the steps are history's (phase C4b.3b-2). -/
  history : Bool := false
  brokenHistory : List Nat := List.replicate 13 0
  historyReached : List Nat := List.replicate 11 0

/-- The basis the channel machine compares a position with: the position's own state when the channel is idle (it
takes it), else the state it runs with. -/
def SyncWorld.observedBasis (w : SyncWorld) (p : One.Position Unit) : Option Channels.ChannelState :=
  match w.main.chan.core with
  | some core => if (core.get p.channel).idle then p.stored else (core.get p.channel).stored
  | none => p.stored

/-- The channel was excluded (an excluded channel has no work, and a position includes it again). -/
def SyncWorld.excluded (w : SyncWorld) (c : ChannelId) : Bool :=
  match w.main.chan.core with
  | some core => (core.get c).excluded
  | none => false

/-- An idle channel's view asked for a poll (the position's push lets it run, as any push does). -/
def SyncWorld.viewAsks (w : SyncWorld) (c : ChannelId) : Bool :=
  match w.main.chan.core with
  | some core => (core.get c).idle && (core.get c).viewWant && decide (0 < (core.get c).watchers)
  | none => false

/-- The observation of `before`'s oldest position, as `sw_observe_behind` states it. -/
def observedOkB (before after : SyncWorld) : Bool :=
  match before.main.pages[0]? with
  | some p =>
    after.main.store == before.main.store &&
      (after.work p.channel == (before.work p.channel || before.excluded p.channel ||
        (p.reachable && !Channels.pastHint (before.observedBasis p) p.pts) || before.viewAsks p.channel))
  | none => true

def SyncRunState.advance (r : SyncRunState) (size : Nat) (overtake : Bool := false) : SyncRunState :=
  let before := r.world
  let stepped := before.randomStep r.rng size overtake
  let w := stepped.1
  let reported := w.prio.phase == .chatListCurrent && before.prio.phase != .chatListCurrent
  let observing := (r.rng.below 20).value == 6 && before.main.chan.core.isSome && !before.main.pages.isEmpty
  let polled := observing && match before.main.pages[0]? with
    | some p => !before.work p.channel && w.work p.channel
    | none => false
  let keptNow := w.glue.kept.channelEffects.length
  let keptBefore := before.glue.kept.channelEffects.length
  let row := if w.main.store == before.main.store then none else stepped.2.2.2.bind (writeRow before.main)
  { world := w, rng := stepped.2.1,
    agreed := r.agreed && agreesB w.main.store w.main.server && channelsAgreeB w.main.store w.main.server w.main.chan.left,
    sound := r.sound && (!reported || w.pageCurrentRealB),
    kept := r.kept && w.keptOkB && w.keptHeldB,
    silent := r.silent && w.silentB,
    observed := r.observed && (!observing || observedOkB before w),
    inbox := r.inbox && (w.view.next.isNone || w.runsPriority),
    holds := r.holds + (if w.prio.held && !before.prio.held then 1 else 0),
    keptPicks := r.keptPicks + (if stepped.2.2.1 then 1 else 0),
    keptReads := r.keptReads + (if keptNow > keptBefore then keptNow - keptBefore else 0),
    handedBack := r.handedBack + (if keptBefore > keptNow then keptBefore - keptNow else 0),
    currents := r.currents + (if reported then 1 else 0),
    observes := r.observes + (if observing then 1 else 0),
    observesPolled := r.observesPolled + (if polled then 1 else 0),
    capReleases := r.capReleases +
      (if before.prio.held && !w.prio.held && w.prio.phase == before.prio.phase && w.prio.phase == .catchingUp then 1
       else 0),
    refined := r.refined && w.rstore.refinesB w.main.store && w.rstore.storedB,
    historyAgreed := r.historyAgreed && w.rstore.agreesB w.main.server,
    broken := (r.broken.zip (w.rstore.invClauses w.main.server w.main.resetReplies)).map fun x => if x.2 then x.1 else x.1 + 1,
    writes := match row with
      | some k => r.writes.modify k (· + 1)
      | none => r.writes,
    keptPosts := r.keptPosts + (w.rstore.kept.length - before.rstore.kept.length) }

/-- `advance`, or, where the run takes history's moves, one of those half the time, with the checks a move of the finer
store alone can break. -/
def SyncRunState.advanceAll (r : SyncRunState) (size : Nat) (overtake : Bool := false) : SyncRunState :=
  if !r.history then r.advance size overtake
  else
    let coin := r.rng.below 2
    let before := r.world
    let c : SChoice × SyncRunState := if coin.value == 0 then
        let drawn := before.randomHistory coin.rng
        match drawn.1.bind fun c => (before.next (.hs c)).map fun w => (c, w) with
        | some (c, w) => (.hs c, { r with
            world := w, rng := drawn.2,
            refined := r.refined && w.rstore.refinesB w.main.store && w.rstore.storedB,
            historyAgreed := r.historyAgreed && w.rstore.agreesB w.main.server,
            broken := (r.broken.zip (w.rstore.invClauses w.main.server w.main.resetReplies)).map fun x =>
              if x.2 then x.1 else x.1 + 1 })
        | none => (.run, { r with rng := drawn.2 })
      else
        let stepped := ({ r with rng := coin.rng } : SyncRunState).advance size overtake
        -- The same draw the step took: which M3 move it was.
        let picked := (before.randomStep coin.rng size overtake).2.2.2
        ((picked.map SChoice.main).getD .run, stepped)
    let w := c.2.world
    let cases := historyCases before w c.1
    { c.2 with
      history := true,
      brokenHistory := (r.brokenHistory.zip (w.hist.clauses w.rstore w.main.server)).map fun x =>
        if x.2 then x.1 else x.1 + 1,
      historyReached := if cases.isEmpty then r.historyReached else (r.historyReached.zip cases).map fun x => x.1 + x.2 }

def SyncRunState.run (size : Nat) (overtake : Bool := false) : Nat → SyncRunState → SyncRunState
  | 0, r => r
  | n + 1, r => SyncRunState.run size overtake n (r.advanceAll size overtake)

/-- What a run starts from and favours: the shape's initial world; a fresh login's, its reset page 1 to 3 chats (the
first launch's write); or a `pts_total_limit` in every seed with the extension overtaking each account reset in flight
(the past reset's write). -/
inductive SyncRunMode where
  | initial | fresh | overtake
  deriving DecidableEq, Repr, Inhabited

/-- A seeded random session of the world (first page: the server's `size` newest chats' channels), then quiescence. -/
def syncRun (seed steps size : Nat) (shape : Shape) (limits : Limits) (mode : SyncRunMode := .initial)
    (history : Bool := false) (historyFuel : Nat := 4000) (mutant : String := "none") : SyncRunSummary :=
  let main := match mode with
    | .initial => World.initial shape 1700000000 limits {} (drawnPtsTotalLimit seed)
    | .fresh => World.fresh shape 1700000000 limits {} (drawnPtsTotalLimit seed) (1 + seed % 3)
    | .overtake => { World.initial shape 1700000000 limits {} (some (2 + seed % 5)) with resetPage := 1 + seed % 3 }
  let rstore : RStore := { RStore.ofStore main.store with spaces := oneRunSpaces }
  let start : SyncRunState := { world := { main, rstore }, rng := { state := seed.toUInt64 }, history }
  let ran := SyncRunState.run size (mode == .overtake) steps start
  let q := ran.world
  let quiesced0 := q.quiesce (4 * q.main.bound + 4 * q.glue.timers.length + 2 * q.main.pages.length + 2 * q.chainEnds.length + 16 +
    historyFuel)
  let revalidated := quiesced0.revalidateQ (mutant == "mainOnlyValidation") historyFuel
  let quiesced := revalidated.quiesce (4 * revalidated.main.bound + 4 * revalidated.glue.timers.length + 16 + historyFuel)
  let left := !quiesced.main.chan.left.isEmpty
  -- history's projection without the left channels' chats (the proofs' `projLive`)
  let chats := oneChats quiesced.rstore quiesced.main.server
  let leftKeys := quiesced.main.chan.left.map fun ch => histKey (.channel ⟨ch⟩)
  let live0 : HistoryWorld := { (quiesced.hist.at quiesced.rstore).project chats with
    chats := (chats.filter fun c => !leftKeys.contains c.chat.peer).map (·.chat) }
  -- The `dropTagId` mutant: each chat's store loses its lowest stored server id of tag 4, as a fill that left it out.
  let live : HistoryWorld := if mutant != "dropTagId" then live0 else
    { live0 with stores := live0.stores.map fun x =>
        match ((x.2.stored.filter fun i => (live0.spacesOf i).contains (none, 4)).mergeSort (· ≤ ·)).head? with
        | some i => (x.1, { x.2 with stored := x.2.stored.erase i })
        | none => x }
  { seed, agreedEveryStep := ran.agreed, soundEveryStep := ran.sound, keptEveryStep := ran.kept,
    silentEveryStep := ran.silent, observedEveryStep := ran.observed, inboxEveryStep := ran.inbox,
    refinedEveryStep := ran.refined, historyAgreedEveryStep := ran.historyAgreed,
    brokenClauses := ran.broken,
    synced := quiesced.main.syncedB && quiesced.main.channelsSyncedB && quiesced.main.terminalB &&
      !quiesced.view.held && quiesced.glue.kept.channelEffects.isEmpty && quiesced.view.next.isNone &&
      quiesced.main.pages.isEmpty && quiesced.chainEnds.isEmpty && quiesced.rstore.refinesB quiesced.main.store &&
      quiesced.rstore.storedB && quiesced.rstore.agreesB quiesced.main.server,
    holds := ran.holds, keptPicks := ran.keptPicks, keptReads := ran.keptReads, handedBack := ran.handedBack,
    currents := ran.currents, observes := ran.observes, observesPolled := ran.observesPolled,
    capReleases := ran.capReleases, writes := ran.writes, keptPosts := ran.keptPosts,
    brokenHistory := ran.brokenHistory, historyReached := ran.historyReached,
    domainsSynced := ReadStateSynced.b quiesced.rs && OutboxSynced.b quiesced.ob && RefsSynced.b quiesced.rf &&
      RxSynced.b quiesced.rx,
    historySynced := HistorySynced.bL ((quiesced.hist.at quiesced.rstore).project (oneChats quiesced.rstore quiesced.main.server))
      (quiesced.main.chan.left.map fun c => histKey (.channel ⟨c⟩)),
    historyExact := HistoryExact.bK live,
    exactCounts := HistoryExact.counts live,
    exactInCounts := HistoryExact.countsIn live,
    agreesIn := HistoryAgrees.bC live,
    leftAtEnd := left,
    brokenGood := (quiesced.hist.goodClauses quiesced.rstore quiesced.main.server quiesced.main.chan.left).map fun b => if b then 0 else 1 }

end Model

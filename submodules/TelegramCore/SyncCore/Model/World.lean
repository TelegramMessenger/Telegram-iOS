import Model.Store
import SyncCore.Account.Step
import SyncCore.Channels.Step
import SyncCore.One.Boundary

/-!
The world (design section 7): the model server, the network (pushes and requests in flight, answers on their way),
the store, the core and the effects it has emitted but the host has not performed. `World.next` is every transition
the environment, the network, the host and the core can make, one `Choice` at a time; `Step` and `QuiescentStep` are
the relations the theorems are about.

The network's assumptions (the M1b plan's scope items 6 and 8): pushes may be dropped, duplicated, reordered and
delayed, and a dropped push owes a session reset, delivered later as a push of `[.reset]` (MTProto resends an update
within its session, and a lost session reaches the client as `networkSessionDidReset`, which pushes `[.reset]`);
requests may fail transiently; an answer is computed when the server answers and delivered later. A kill drops the
core and everything in flight; a launch starts a new core from the store.

An owed reset may instead reach the app as `[.coveredReset]` (launch sync time, Part 2) while the app's core runs a
getDifference whose answer the server computes after the latest drop (`coveredResetReady`): one the server has not
answered yet (`pollUnanswered`, its request still in `requests`) or one sent after the drop (`pollAfterDrop`). The
engine answers every request still pending in it from the new session, so that poll's answer covers whatever the drop
lost. The ghosts `dropToken` (the app's core's next token at the latest drop) and `dropMark` (the server's account pts
then) say which requests came after it and which entries it can have lost. A poll whose answer was computed before the
drop and is still on its way is not admitted: the engines never let an answer to a message the notice invalidated
cover a reset (legacy transport drops it and sends the request again; the Rust engine, taking one in the notice's own packet,
takes the request off that reset's list).

Channels (M3): the app runs the channel machine beside the account's, launched and killed with it. A channel's log
entries are pushed as channel groups; its requests are answered by the server's channel answers; the channels a
difference names too long (`updateChannelTooLong`) are reset as soon as the slice that names them commits, beside the
chain's next slice, through the coordinator's context (`resetAsked … true`; the owner, 2026-11-02: "Start after first
slice", superseding M3's chain-end rule), the chain's end is taken while one of them still resets (`endChain` →
`chainEnded … true`, `resetsSettled` → `channelResetsEnded`), and they stay owed in the store until their reset
commits. Leaving a channel stands in for CHANNEL_PRIVATE (its requests answer `unavailable`, its pushes stop);
rejoining is a sighting. Views watch and unwatch channels. The extension does not touch channels here.
-/

namespace Model

open SyncCore

/-- What the environment does to the server (`TruthWorld`'s mutations). -/
inductive Mutation where
  | receive (chat : Peer) (fromUser : Option Nat)
  | sendFromOtherDevice (chat : Peer)
  | edit (chat : Peer) (id : Nat)
  | delete (chat : Peer) (ids : Array Nat)
  | clearHistory (chat : Peer)
  | holdClock (holds : Bool)
  deriving DecidableEq, Repr, Inhabited

/-- The chat a mutation acts on, if it acts on one. -/
def Mutation.chat? : Mutation → Option Peer
  | .receive c _ | .sendFromOtherDevice c | .edit c _ | .delete c _ | .clearHistory c => some c
  | .holdClock _ => none

/-- The channel a mutation acts on, if it acts on one: its entry goes to that channel's log. -/
def Mutation.channel? (m : Mutation) : Option Nat :=
  match m.chat? with
  | some (.channel id) => some id
  | _ => none

/-- A mutation of a channel's chat. -/
def Mutation.isChannel (m : Mutation) : Bool := (m.chat?.map Peer.isChannel).getD false

def Server.mutate (server : Server) : Mutation → Server × Option LogEntry
  | .receive chat fromUser => server.receive chat fromUser
  | .sendFromOtherDevice chat => server.sendFromOtherDevice chat
  | .edit chat id => server.edit chat id
  | .delete chat ids => server.delete chat ids
  | .clearHistory chat => server.clearHistory chat
  | .holdClock holds => (server.setHoldsClock holds, none)

/-- One private chat: the smallest account domain. -/
def Shape.oneChat : Shape :=
  { users := #[201], basicGroups := #[], broadcastChannels := #[], megagroups := #[], groupMembers := #[] }

/-- Two private chats and a basic group, sharing the account's pts and ids. -/
def Shape.account : Shape :=
  { users := #[201, 202], basicGroups := #[801], broadcastChannels := #[], megagroups := #[],
    groupMembers := #[201, 202] }

/-- Small limits, so a short session slices its differences. -/
def Limits.small : Limits := { differenceSlice := 2, channelDifferenceTooLong := 5, channelTooLongMessages := 2 }

/-- The app's channel machine and what it has in flight, as the account's fields of `World`. -/
structure ChannelWorld where
  core : Option (Channels.State Unit) := none
  effects : List (Channels.Effect Unit) := []
  requests : List (Token × Channels.Request) := []
  inbox : List (Channels.Input Unit) := []
  timers : List Token := []
  /-- A channel's log entries on their way, with their channel. -/
  pushes : List (Nat × LogEntry) := []
  /-- The channels the app's differences named too long since they were last asked (a difference commit asks them). -/
  asked : List Nat := []
  /-- The channels views watch, once per view. -/
  watches : List Nat := []
  /-- The channels the account has left (CHANNEL_PRIVATE): survives a kill. -/
  left : List Nat := []
  /-- An answered account reset's channel dialogs, by the reset's token: each member channel's pts and top. -/
  resetDialogs : List (Token × List (Nat × Nat × ResetTop)) := []
  deriving Repr, Inhabited

structure World where
  limits : Limits
  policy : Account.Policy
  server : Server
  store : Store
  core : Option (Account.State Unit)
  /-- Emitted, not yet performed. -/
  effects : List (Account.Effect Unit)
  /-- Sent, not yet answered. -/
  requests : List (Token × Account.Request)
  /-- Answers, commit results and timer fires on their way to the core. -/
  inbox : List (Account.Input Unit)
  timers : List Token
  pushes : List (Array (UpdateGroup Unit))
  owedResets : Nat
  /-- The `pts_total_limit` every poll reads (the app configuration's); none sends no limit. -/
  ptsTotalLimit : Option Nat
  /-- Account resets started (`resetAccount`), not yet answered: the token and the reply pts. -/
  accountResets : List (Token × Nat)
  /-- Their dialogs answers, computed when the server answered, not yet written. -/
  accountResetAnswers : List (Token × Nat × List ResetTop)
  /-- First launches' batches whose state the server answered (M8b), their pages not computed yet: the batch's token
  and the state. -/
  firstLaunches : List (Token × AccountState) := []
  /-- Batches answered in full (`answerFirstPages`), their answer on its way to the core: the batch's token, the state,
  and the pages the server computed after it (the tops and the channels' dialogs), held for the commit. -/
  batchPages : List (Token × AccountState × List ResetTop × List (Nat × Nat × ResetTop)) := []
  /-- First launches' commits (`firstLaunchCommit`): the commit's token, the state and the page's tops, not yet
  written. -/
  firstLaunchAnswers : List (Token × AccountState × List ResetTop) := []
  /-- How many chats a reset's dialogs answer lists, most recent top first (the app's first page, 50; `World.pagePeers`). -/
  resetPage : Nat := 50
  /-- The notification extension's core (`Policy.notificationExtension`) on the same store, and what it has in flight,
  as the app's fields above. -/
  ext : Option (Account.State Unit)
  extEffects : List (Account.Effect Unit)
  extRequests : List (Token × Account.Request)
  extInbox : List (Account.Input Unit)
  extTimers : List Token
  /-- The next id a custom operation or a barrier subscriber gets. -/
  nextLegacyId : Nat
  /-- The app's commits the store's guard rejected so far (a run's measure of how often another writer got there
  first). -/
  rejections : Nat
  chan : ChannelWorld := {}
  /-- The app's core's next token at the latest drop of a push (0 without a core, and after a kill; a ghost): a token at
  or above it was emitted after that drop. -/
  dropToken : Nat := 0
  /-- The server's account pts at the latest drop of a push (0 after a kill; a ghost): every entry a drop can have lost
  is at or below it. -/
  dropMark : Nat := 0
  /-- Positions of channels a page answered and that are not observed yet (phase C3, O1: the one step's `One.observe`
  as an M3 move): the server's pts and the store's state when the page was written. A kill drops them with the
  process. -/
  pages : List (SyncCore.One.Position Unit) := []
  deriving Repr, Inhabited

/-- The server made from the shape, a store holding its state and no message (its snapshot), the core not launched. -/
def World.initial (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy)
    (ptsTotalLimit : Option Nat := none) : World :=
  let server := Server.make shape baseDate
  { limits, policy, server,
    store := { state := some { pts := server.pts, qts := server.qts, date := server.date, seq := server.seq },
               messages := [],
               channels := { states := server.channels.map fun c => (c.id, { pts := c.pts, invalidated := none }) } },
    core := none, effects := [], requests := [], inbox := [], timers := [], pushes := [], owedResets := 0,
    ptsTotalLimit, accountResets := [], accountResetAnswers := [], ext := none, extEffects := [], extRequests := [],
    extInbox := [], extTimers := [], nextLegacyId := 0, rejections := 0 }

/-- A fresh login's world (M8a): the server made from the shape (its history comes from mutations before the launch), a
store with no state, no message, no hole and no channel state, the core not launched, and a reset page of `resetPage`
chats. -/
def World.fresh (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy)
    (ptsTotalLimit : Option Nat := none) (resetPage : Nat := 50) : World :=
  { World.initial shape baseDate limits policy ptsTotalLimit with store := { state := none, messages := [] }, resetPage }

/-- The core takes `input`; its effects join the ones not yet performed. -/
def World.feed (w : World) (input : Account.Input Unit) : World :=
  match w.core with
  | some core =>
    let stepped := core.step input
    { w with core := some stepped.state, effects := w.effects ++ stepped.effects.toList }
  | none => w

/-- The server mutates; its log entry, if any, is pushed: an account entry as an account group, a channel's as that
channel's (none for a channel the account left). -/
def World.mutated (w : World) (m : Mutation) : World :=
  let result := w.server.mutate m
  match result.2, m.channel? with
  | some e, some c =>
    if w.chan.left.contains c then { w with server := result.1 }
    else { w with server := result.1, chan := { w.chan with pushes := w.chan.pushes ++ [(c, e)] } }
  | some e, none => { w with server := result.1, pushes := w.pushes ++ [#[e.group]] }
  | none, _ => { w with server := result.1 }

/-- The channel core takes `input`; its effects join the ones not yet performed. -/
def World.chFeed (w : World) (input : Channels.Input Unit) : World :=
  match w.chan.core with
  | some core =>
    let stepped := core.step input
    { w with chan := { w.chan with core := some stepped.state, effects := w.chan.effects ++ stepped.effects.toList } }
  | none => w

/-- The channels the answers named too long since the last ask: owed (persisted) and handed to the channel machine's
context (`resetAsked … true`). -/
def World.askNamedResets (w : World) : World :=
  if w.chan.asked.isEmpty then w
  else
    let asked := w.chan.asked.eraseDups
    { w with store := { w.store with channels := { w.store.channels with
               owed := (w.store.channels.owed ++ asked).eraseDups } },
             chan := { w.chan with asked := [] } }.chFeed (.resetAsked (asked.map (⟨·⟩)) true)

/-- A difference slice that commits starts the resets of the channels its answer named too long at once, beside the
chain's next slice (the owner, 2026-11-02: "Start after first slice", superseding M3's chain-end rule). -/
def World.askAfterCommit (w : World) (plan : Account.WritePlan Unit) : Account.CommitResult Unit → World
  | .applied .. => if plan.origin = .difference then w.askNamedResets else w
  | _ => w

/-- `w` with the store's channel part and the channel world of `v` (an ask moves only those). -/
def World.withChannelsOf (w v : World) : World :=
  { w with store := { w.store with channels := v.store.channels }, chan := v.chan }

/-- The coordinator's context still waits for a reset. -/
def World.contextPending (w : World) : Bool :=
  match w.chan.core with
  | some core => core.contextPending
  | none => false

/-- A chat's top in the reset's dialogs answer: its id, and the message to store (none for a cleared chat's top). -/
def Server.resetTop (server : Server) (chat : Peer) : ResetTop :=
  let top := server.top? chat
  { peer := chat.toPeerId, top := top.map (·.id),
    message := top.bind fun t => match t.message with
      | .message m => some (StoredMessage.ofRecord m.record)
      | .historyClear .. => none }

/-- The root list's pinned chats the reset's page lists: those with a top, in pin order (`Server.chatListPage`'s first
page; M8b). -/
def World.pinnedPeers (w : World) : List Peer := w.server.pinned.filter fun chat => (w.server.top? chat).isSome

/-- The root list's page (`getDialogs` of the root's top, M8b): every pinned chat with a top first, then the
`resetPage` most recent tops of the other chats outside the archive, channels among them (`Server.ranked`). -/
def World.pagePeers (w : World) : List Peer :=
  w.pinnedPeers ++ ((w.server.ranked.filter fun r =>
    !w.server.pinned.contains r.chat && !w.server.archived.contains r.chat).take w.resetPage).map (·.chat)

/-- The archive's first page: 32 chats, as the app asks (`FetchChatList.swift`). -/
def World.archivePage : Nat := 32

/-- The archive's page: its `archivePage` most recent tops, pinned chats left out (they are the root's). -/
def World.archivePeers (w : World) : List Peer :=
  ((w.server.ranked.filter fun r =>
    w.server.archived.contains r.chat && !w.server.pinned.contains r.chat).take World.archivePage).map (·.chat)

/-- Whether the reset's answer lists the chat: the root list's page or the archive's. -/
def World.pageLists (w : World) (chat : Peer) : Bool := w.pagePeers.contains chat || w.archivePeers.contains chat

/-- The reset's dialogs answer: every private chat's and basic group's top as the server has it now (`Server.chats`;
the channels' are `resetChannelDialogs`), `listed` when the page lists it; one it leaves out is the hole's bound
(`ResetTop.hole`), which the app never learns. -/
def World.resetTops (w : World) : List ResetTop :=
  w.server.chats.map fun st => { w.server.resetTop st.peer with listed := w.pageLists st.peer }

/-- The same answer's member channels: each one's pts and top, `listed` as the chats'. -/
def World.resetChannelDialogs (w : World) : List (Nat × Nat × ResetTop) :=
  w.server.shape.channels.filterMap fun c =>
    if w.chan.left.contains c then none
    else (w.server.channelPts? c).map fun pts =>
      (c, pts, { w.server.resetTop (.channel c) with listed := w.pageLists (.channel c) })

/-- The host performs an effect: a poll's inputs are read from the store with the world's `pts_total_limit`, a
request goes out, a commit runs on the store, a timer starts (the reset's wait too), an account reset asks for the
dialogs, events are delivered; a difference's commit asks the channels its answer named (`askAfterCommit`), and the
chain's end is taken while the context still waits for one. The legacy inputs' effects are never emitted here. -/
def World.performEffect (w : World) : Account.Effect Unit → World
  | .readPollInputs token =>
    { w with inbox := w.inbox ++ [.pollInputs token { stored := w.store.state, ptsTotalLimit := w.ptsTotalLimit }] }
  | .send token request => { w with requests := w.requests ++ [(token, request)] }
  | .commit token plan =>
    let committed := w.store.commit plan
    let rejected := match committed.result with
      | .rejected _ => 1
      | _ => 0
    let moved : World :=
      { w with store := committed.store, inbox := w.inbox ++ [Account.Input.committed token committed.result],
               rejections := w.rejections + rejected }
    moved.withChannelsOf (moved.askAfterCommit plan committed.result)
  | .startTimer token _ | .waitBeforeReset token _ => { w with timers := w.timers ++ [token] }
  | .resetAccount token pts => { w with accountResets := w.accountResets ++ [(token, pts)] }
  | .firstLaunchCommit token batch st =>
    -- The pages held with the batch (M8b), whose state the core commits.
    match w.batchPages.find? (fun p => p.1 == batch && p.2.1 == st) with
    | some page =>
      { w with batchPages := w.batchPages.filter (fun p => !(p.1 == batch && p.2.1 == st)),
               firstLaunchAnswers := w.firstLaunchAnswers ++ [(token, st, page.2.2.1)],
               chan := { w.chan with resetDialogs := w.chan.resetDialogs ++ [(token, page.2.2.2)] } }
    | none =>
      -- No pages held for it: never without a stored state (`first_commit_takes_its_batch`), and with one the commit
      -- writes nothing. The server computes them now, as a fetch of the page would.
      let dialogs := w.resetChannelDialogs
      { w with firstLaunchAnswers := w.firstLaunchAnswers ++ [(token, st, w.resetTops)],
               server := dialogs.foldl (fun server d => if d.2.2.listed then server.setDelivered d.1 d.2.1 else server)
                 w.server,
               chan := { w.chan with resetDialogs := w.chan.resetDialogs ++ [(token, dialogs)] } }
  | .dispatch token _ => { w with inbox := w.inbox ++ [.dispatched token none] }
  | .endChain token _ =>
    -- The chain is taken while the coordinator's context still waits for a reset its slices started (any named
    -- channel not asked yet is asked now).
    let asked := w.askNamedResets
    { w.withChannelsOf asked with inbox := w.inbox ++ [.chainEnded token asked.contextPending] }
  | .runCustom token _ => { w with inbox := w.inbox ++ [.customDone token] }
  | .probe token => { w with inbox := w.inbox ++ [.probed token] }
  -- A prebuilt replay writes nothing to the account domain in this world.
  | .replayPrebuilt token _ => { w with inbox := w.inbox ++ [.committed token (.applied none false)] }
  | .barrierPassed .. | .status _ => w

/-- The extension's core takes `input` (`stepExtension`: the core runs `Policy.notificationExtension`). -/
def World.extFeed (w : World) (input : Account.Input Unit) : World :=
  match w.ext with
  | some core =>
    let stepped := core.stepExtension input
    { w with ext := some stepped.state, extEffects := w.extEffects ++ stepped.effects.toList }
  | none => w

/-- The extension's host (`standalonePollDifference`): the poll's read, its requests and commits, its timers. It
delivers no events and asks no coordinator, and the extension's policy emits neither, nor a reset. -/
def World.extPerformEffect (w : World) : Account.Effect Unit → World
  | .readPollInputs token =>
    { w with extInbox := w.extInbox ++ [.pollInputs token { stored := w.store.state, ptsTotalLimit := w.ptsTotalLimit }] }
  | .send token request => { w with extRequests := w.extRequests ++ [(token, request)] }
  | .commit token plan =>
    let committed := w.store.commit plan
    { w with store := committed.store, extInbox := w.extInbox ++ [.committed token committed.result] }
  | .startTimer token _ => { w with extTimers := w.extTimers ++ [token] }
  | _ => w

def World.extKilled (w : World) : World :=
  { w with ext := none, extEffects := [], extRequests := [], extInbox := [], extTimers := [] }

/-- The channel host: requests go out, commits run on the store's channel part, timers start, and the coordinator's
context ends when the channel machine has settled it. -/
def World.chPerformEffect (w : World) : Channels.Effect Unit → World
  | .readState token channel =>
    { w with chan := { w.chan with inbox := w.chan.inbox ++ [.stateRead token (w.store.channels.state channel.id)] } }
  | .send token request => { w with chan := { w.chan with requests := w.chan.requests ++ [(token, request)] } }
  | .commit token plan =>
    let committed := w.store.channels.commit plan
    { w with store := { w.store with channels := committed.1 },
             chan := { w.chan with inbox := w.chan.inbox ++ [.committed token committed.2] } }
  | .startTimer token _ => { w with chan := { w.chan with timers := w.chan.timers ++ [token] } }
  -- The coordinator's context ends at once (`cycleEnded` is a direct call, not a result on its way).
  | .resetsSettled => w.feed (.channelResetsEnded none)

/-- The server's answer to a channel request and the server after it. A channel the account left answers
`unavailable`; a member channel with no top (every message deleted) has no dialog in the model's answer, where the
real server lists a joined channel's dialog, so it answers the channel's pts. -/
def World.chAnswerOf (w : World) (request : Channels.Request) : Option (Server × Channels.Answer Unit) :=
  let channel := request.channel.id
  if w.chan.left.contains channel then some (w.server, .unavailable)
  else
    let answered := w.server.answer w.limits request.wire
    match answered.2.bind (WireAnswer.toChannelAnswer channel) with
    | some answer => some (answered.1, answer)
    | none =>
      match request, w.server.channelPts? channel with
      | .dialog _, some pts => some (answered.1.setDelivered channel pts, .dialog (some pts) none #[] ())
      | _, _ => none

def World.killed (w : World) : World :=
  { w with core := none, effects := [], requests := [], inbox := [], timers := [], pushes := [], owedResets := 0,
           accountResets := [], accountResetAnswers := [], firstLaunches := [], batchPages := [],
           firstLaunchAnswers := [],
           chan := { left := w.chan.left }, dropToken := 0, dropMark := 0, pages := [] }

/-- The app's core's next token, 0 without a core: what a drop records as `dropToken`. -/
def World.coreToken (w : World) : Nat := (w.core.map (·.nextToken)).getD 0

/-- The app's core's head runs a getDifference sent after the latest drop (its token at or above `dropToken`), on its
way or answered: the engine answers it from the new session, so its answer is computed after the drop. -/
def World.pollAfterDrop (w : World) : Bool :=
  match w.core with
  | some core =>
    match (core.queue.head?).bind (·.running) with
    | some (.request t (.getDifference ..) _) => decide (w.dropToken ≤ t.n)
    | _ => false
  | none => false

/-- The app's core's head runs a getDifference the server has not answered yet (its request still in `requests`),
whenever it was sent: still pending in the engine at the reset, it is answered from the new session, after the drop. -/
def World.pollUnanswered (w : World) : Bool :=
  match w.core with
  | some core =>
    match (core.queue.head?).bind (·.running) with
    | some (.request t (.getDifference ..) _) => w.requests.any (·.1 == t)
    | _ => false
  | none => false

/-- An owed reset may reach the app as a covered one: its running poll is answered after the latest drop, unanswered
yet or sent after it, as the host covers any poll still pending in the engine at the reset. -/
def World.coveredResetReady (w : World) : Bool :=
  (w.pollUnanswered || w.pollAfterDrop) && 0 < w.owedResets

/-- The ids an entry creates, edits or deletes. -/
def LogEntry.ids (e : LogEntry) : List Nat :=
  match e.event with
  | .newMessage m | .edit m => [m.id]
  | .delete _ ids => ids.toList

def LogEntry.touches (e : LogEntry) (id : Nat) : Bool := e.ids.contains id

def Server.channelLog (server : Server) (c : Nat) : List LogEntry := ((server.channel? c).map (·.log)).getD []

/-- Whether a log entry of channel `c` with pts in `(lo, hi]` touches `id`: a write the store took after an answer at
`lo`, up to its own pts `hi` (the host's records of recent deletions and edits, as this model knows them). -/
def Server.touchedBetween (server : Server) (c lo hi id : Nat) : Bool :=
  (server.channelLog c).any fun e => decide (lo < e.pts) && decide (e.pts ≤ hi) && e.touches id

/-- The reset's write of the channels its answer names: a listed one's state, top and hole (`resetChannel`, a top the
store took a newer write of since the answer read from the server's log), one the page leaves out under its hole, its
state kept (`resetUnlisted`). -/
def ChannelStore.resetDialogs (cs : ChannelStore) (server : Server) (dialogs : List (Nat × Nat × ResetTop)) :
    ChannelStore :=
  dialogs.foldl (fun cs d => if d.2.2.listed then cs.resetChannel d.1 d.2.1 d.2.2.top d.2.2.message (server.touchedBetween d.1)
    else cs.resetUnlisted d.1 d.2.2.top) cs

/-- The app starts both machines; the channel machine resets the channels the store still owes. Its polls ask for
`differenceSlice` entries (a DEBUG build's 2 under the small limits), so channel differences are partial too. -/
def World.channelsStarted (w : World) : World :=
  let started := { w with chan := { w.chan with core := some (Channels.initial { limit := w.limits.differenceSlice }) } }
  if started.store.channels.owed.isEmpty then started
  else started.chFeed (.resetAsked (started.store.channels.owed.map (⟨·⟩)) false)

/-- The channel machine starts with the app's only once the store has a state: before a first launch's reset it would
poll its channels from pts 1 and write ahead of the reset (M8a); the first launch's commit starts it. -/
def World.launched (w : World) : World :=
  let started := { w with core := some (Account.initial w.policy) }.feed .launched
  if w.store.state.isSome then started.channelsStarted else started

/-- The server's answer to `request` and the server after it, when it is one the account domain takes. -/
def World.answerOf (w : World) (request : Account.Request) : Option (Server × Account.Answer Unit) :=
  let answered := w.server.answer w.limits request.wire
  (answered.2.bind WireAnswer.toAnswer).map fun answer => (answered.1, answer)

/-- The channels the server's answer to the app's request names too long. -/
def World.tooLongChannels (w : World) (request : Account.Request) : List Nat :=
  ((w.server.answer w.limits request.wire).2.map WireAnswer.tooLongChannels).getD []

/-- A member channel whose stored pts is behind the server's, with the app's channel machine idle for it. -/
def World.channelBehind (w : World) (c : Nat) : Bool :=
  match w.chan.core with
  | none => false
  | some core =>
    let entry := core.get ⟨c⟩
    (w.server.channelPts? c).isSome && !w.chan.left.contains c && entry.idle && !entry.wantPoll &&
      !entry.wantReset && entry.held.isEmpty &&
      decide (((w.store.channels.state c).map (·.pts)).getD 0 < (w.server.channelPts? c).getD 0)

/-- One transition, by its kind and the index of what it acts on. -/
inductive Choice where
  | mutate (m : Mutation)
  | duplicatePush (i : Nat)
  | dropPush (i : Nat)
  | deliverPush (i : Nat)
  | deliverReset
  | perform (i : Nat)
  | answer (i : Nat)
  | fail (i : Nat)
  | deliver (i : Nat)
  | fire (i : Nat)
  | kill
  | launch
  /-- The server answers an account reset's dialogs. -/
  | answerAccountReset (i : Nat)
  /-- The host writes an answered reset (one transaction) and the core hears that it ended. -/
  | commitAccountReset (i : Nat)
  /-- The server computes the pages of a first launch's batch whose state it answered, after it (M8b, S-1), and the
  batch's answer goes to the core. -/
  | answerFirstPages (i : Nat)
  /-- The host writes a first launch's commit, only into a store with no state (one transaction), and the core hears
  that it ended; the channel machine starts with the first state. -/
  | commitFirstLaunch (i : Nat)
  /-- The notification extension starts (a notification arrived) and polls once. -/
  | extLaunch
  | extKill
  | extPerform (i : Nat)
  | extAnswer (i : Nat)
  | extFail (i : Nat)
  | extDeliver (i : Nat)
  | extFire (i : Nat)
  /-- The app comes to the foreground: the host reads the stored state and feeds `storeChanged`. -/
  | foreground
  /-- The legacy inputs: `addCustomOperation`, `pollStateUpdateCompletion` and its cancellation,
  `addReplayAsynchronouslyBuiltFinalState`. -/
  | addCustom
  | addBarrier
  | removeBarrier (subscriber : Nat)
  | addPrebuilt
  /-- The channel machine's transitions, as the account's. -/
  | chDuplicatePush (i : Nat)
  | chDropPush (i : Nat)
  | chDeliverPush (i : Nat)
  | chPerform (i : Nat)
  | chAnswer (i : Nat)
  | chFail (i : Nat)
  | chDeliver (i : Nat)
  | chFire (i : Nat)
  /-- A view watches the channel, or the `i`-th watch ends. -/
  | watch (channel : Nat)
  | unwatch (i : Nat)
  /-- The account leaves the channel (its requests answer CHANNEL_PRIVATE), or joins it again (a sighting). -/
  | leave (channel : Nat)
  | rejoin (channel : Nat)
  /-- A user opens a member channel whose stored pts is behind the server's while the channel machine has nothing for
  it (as the truth oracle's `converge()`: pushes delivered to a core that was killed before it wrote them are lost to
  every sync path until the chat is opened). -/
  | openChannel (channel : Nat)
  /-- An owed reset reaches the app as one the running poll will answer (`[.coveredReset]`, launch sync time, Part 2):
  its head runs a getDifference the server has not answered yet, or one sent after the latest drop
  (`coveredResetReady`). -/
  | deliverCoveredReset
  /-- A push of a kind this world does not model is lost (a refresh push, launch sync time Part 4: the refresh world's
  `i`-th): as `chDropPush`, it owes a session reset; no push of this world's goes. -/
  | dropOther (i : Nat)
  /-- A chat-list page answers channel `channel`: its position is recorded (phase C3, O1). -/
  | recordPage (channel : Nat)
  /-- The `i`-th recorded position is observed, as a page's commit observes it: the channel machine takes it as a pushed
  too-long group (`One.observe`). -/
  | observe (i : Nat)
  deriving DecidableEq, Repr, Inhabited

/-- The kinds the world's random runs draw: every kind but the page's two (43, 44), which only the one world's runs
take (phase C3, O1: M3's runs stay as they were). -/
def Choice.kinds : Nat := 43

def Choice.kind : Choice → Nat
  | .mutate _ => 0
  | .duplicatePush _ => 1
  | .dropPush _ => 2
  | .deliverPush _ => 3
  | .deliverReset => 4
  | .perform _ => 5
  | .answer _ => 6
  | .fail _ => 7
  | .deliver _ => 8
  | .fire _ => 9
  | .kill => 10
  | .launch => 11
  | .answerAccountReset _ => 12
  | .commitAccountReset _ => 13
  | .extLaunch => 14
  | .extKill => 15
  | .extPerform _ => 16
  | .extAnswer _ => 17
  | .extFail _ => 18
  | .extDeliver _ => 19
  | .extFire _ => 20
  | .foreground => 21
  | .addCustom => 22
  | .addBarrier => 23
  | .removeBarrier _ => 24
  | .addPrebuilt => 25
  | .chDuplicatePush _ => 26
  | .chDropPush _ => 27
  | .chDeliverPush _ => 28
  | .chPerform _ => 29
  | .chAnswer _ => 30
  | .chFail _ => 31
  | .chDeliver _ => 32
  | .chFire _ => 33
  | .watch _ => 34
  | .unwatch _ => 35
  | .leave _ => 36
  | .rejoin _ => 37
  | .openChannel _ => 38
  | .answerFirstPages _ => 39
  | .commitFirstLaunch _ => 40
  | .deliverCoveredReset => 41
  | .dropOther _ => 42
  | .recordPage _ => 43
  | .observe _ => 44

/-- What a quiescent world still does: no mutation, no fault, the app launched. -/
def Choice.quiescent : Choice → Bool
  | .deliverPush _ | .deliverReset | .deliverCoveredReset | .perform _ | .answer _ | .deliver _ | .fire _ | .launch
  | .answerAccountReset _ | .commitAccountReset _ | .answerFirstPages _ | .commitFirstLaunch _ => true
  -- The extension's running poll ends; no new extension launch, fault or local change.
  | .extPerform _ | .extAnswer _ | .extDeliver _ | .extFire _ => true
  | .extLaunch | .extKill | .extFail _ | .foreground | .addCustom | .addBarrier | .removeBarrier _ | .addPrebuilt => false
  | .mutate _ | .duplicatePush _ | .dropPush _ | .dropOther _ | .fail _ | .kill => false
  -- The channel machine's work ends and views stop watching (a quiescent world watches nothing); no new watch, fault
  -- or membership change.
  | .chDeliverPush _ | .chPerform _ | .chAnswer _ | .chDeliver _ | .chFire _ | .unwatch _ | .openChannel _ => true
  | .chDuplicatePush _ | .chDropPush _ | .chFail _ | .watch _ | .leave _ | .rejoin _ => false
  -- A page is the environment's; its observation is priced by no measure of this world (the one world counts it).
  | .recordPage _ | .observe _ => false

/-- A page's position of channel `ch`: the server's pts now, the store's state now, reachable (the store has the peer). -/
def World.positionOf (w : World) (ch : Nat) : SyncCore.One.Position Unit :=
  { channel := ⟨ch⟩, stored := w.store.channels.state ch, reachable := true, pts := w.server.channelPts? ch,
    source := () }

/-- The channel machine's input for a page's position (`One.observe`'s). -/
def observeInput (p : SyncCore.One.Position Unit) : Channels.Input Unit :=
  .pushed (.tooLong p.channel p.stored p.reachable p.pts) p.source

def World.next (w : World) : Choice → Option World
  | .mutate m => some (w.mutated m)
  | .duplicatePush i => w.pushes[i]?.map fun push => { w with pushes := w.pushes ++ [push] }
  | .dropPush i => w.pushes[i]?.map fun _ =>
    { w with pushes := w.pushes.eraseIdx i, owedResets := w.owedResets + 1, dropToken := w.coreToken,
             dropMark := w.server.pts }
  | .dropOther _ =>
    some { w with owedResets := w.owedResets + 1, dropToken := w.coreToken, dropMark := w.server.pts }
  | .deliverPush i =>
    if w.core.isSome then w.pushes[i]?.map fun push => { w with pushes := w.pushes.eraseIdx i }.feed (.pushed push ())
    else none
  | .deliverReset =>
    if w.core.isSome && 0 < w.owedResets then some ({ w with owedResets := w.owedResets - 1 }.feed (.pushed #[.reset] ()))
    else none
  | .deliverCoveredReset =>
    if w.coveredResetReady then some ({ w with owedResets := w.owedResets - 1 }.feed (.pushed #[.coveredReset] ()))
    else none
  | .perform i => w.effects[i]?.map fun effect => { w with effects := w.effects.eraseIdx i }.performEffect effect
  | .answer i =>
    match w.requests[i]? with
    | some request => (w.answerOf request.2).map fun answered =>
      match request.2, answered.2 with
      | .firstPage .., .firstPage st =>
        -- The batch's state (M8b): the server computes its pages after it (`answerFirstPages`), then it goes in.
        { w with server := answered.1, requests := w.requests.eraseIdx i,
                 firstLaunches := w.firstLaunches ++ [(request.1, st)] }
      | _, _ =>
        { w with server := answered.1, requests := w.requests.eraseIdx i,
                 inbox := w.inbox ++ [.answered request.1 answered.2],
                 chan := { w.chan with asked := w.chan.asked ++ w.tooLongChannels request.2 } }
    | none => none
  | .fail i => w.requests[i]?.map fun request =>
    { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered request.1 (.failed .transient)] }
  | .deliver i =>
    if w.core.isSome then w.inbox[i]?.map fun input => { w with inbox := w.inbox.eraseIdx i }.feed input else none
  | .fire i => w.timers[i]?.map fun token =>
    { w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired token] }
  | .kill => if w.core.isSome then some w.killed else none
  | .launch => if w.core.isNone then some w.launched else none
  | .answerAccountReset i => w.accountResets[i]?.map fun reset =>
    let dialogs := w.resetChannelDialogs
    { w with accountResets := w.accountResets.eraseIdx i,
             accountResetAnswers := w.accountResetAnswers ++ [(reset.1, reset.2, w.resetTops)],
             server := dialogs.foldl (fun server d => if d.2.2.listed then server.setDelivered d.1 d.2.1 else server)
               w.server,
             chan := { w.chan with resetDialogs := w.chan.resetDialogs ++ [(reset.1, dialogs)] } }
  | .commitAccountReset i => w.accountResetAnswers[i]?.map fun answer =>
    let dialogs := ((w.chan.resetDialogs.find? (·.1 == answer.1)).map (·.2)).getD []
    if w.store.state.isSome then
      let channels := w.store.channels.resetDialogs w.server dialogs
      let store := { w.store.accountResetWrite answer.2.2 answer.2.1 with channels }
      -- The host tells the channel machine about every channel it wrote (decision 4's second writer).
      let reset := { w with store, accountResetAnswers := w.accountResetAnswers.eraseIdx i,
                            inbox := w.inbox ++ [.resetDone answer.1 store.state],
                            chan := { w.chan with resetDialogs := w.chan.resetDialogs.filter (·.1 != answer.1) } }
      dialogs.foldl (fun w d => if d.2.2.listed then w.chFeed (.storeChanged ⟨d.1⟩ (channels.state d.1)) else w) reset
    else
      -- A record without an inner state: the reset writes nothing (`requiresInnerState`, M8a), as a first launch's
      -- writes nothing over one with.
      { w with accountResetAnswers := w.accountResetAnswers.eraseIdx i,
               inbox := w.inbox ++ [.resetDone answer.1 w.store.state],
               chan := { w.chan with resetDialogs := w.chan.resetDialogs.filter (·.1 != answer.1) } }
  | .answerFirstPages i => w.firstLaunches[i]?.map fun launch =>
    let dialogs := w.resetChannelDialogs
    { w with firstLaunches := w.firstLaunches.eraseIdx i,
             batchPages := w.batchPages ++ [(launch.1, launch.2, w.resetTops, dialogs)],
             inbox := w.inbox ++ [.answered launch.1 (.firstPage launch.2)],
             server := dialogs.foldl (fun server d => if d.2.2.listed then server.setDelivered d.1 d.2.1 else server)
               w.server }
  | .commitFirstLaunch i => w.firstLaunchAnswers[i]?.map fun answer =>
    let dialogs := ((w.chan.resetDialogs.find? (·.1 == answer.1)).map (·.2)).getD []
    let rest := { w with firstLaunchAnswers := w.firstLaunchAnswers.eraseIdx i,
                         chan := { w.chan with resetDialogs := w.chan.resetDialogs.filter (·.1 != answer.1) } }
    if w.store.state.isNone then
      let channels := w.store.channels.resetDialogs w.server dialogs
      let store := { w.store.firstLaunchTo answer.2.2 answer.2.1 with channels }
      let written := { rest with store, inbox := w.inbox ++ [.resetDone answer.1 store.state] }
      -- The first state: the channel machine starts, then hears about every channel the write set.
      dialogs.foldl (fun w d => if d.2.2.listed then w.chFeed (.storeChanged ⟨d.1⟩ (channels.state d.1)) else w)
        (if written.chan.core.isSome then written else written.channelsStarted)
    else
      -- Another writer stored a state first: the reset writes nothing and the core reads what is stored.
      { rest with inbox := w.inbox ++ [.resetDone answer.1 w.store.state] }
  | .extLaunch => if w.ext.isNone then some ({ w with ext := some (Account.initial { kind := .notificationExtension }) }.extFeed .launched)
    else none
  | .extKill => if w.ext.isSome then some w.extKilled else none
  | .extPerform i => w.extEffects[i]?.map fun effect => { w with extEffects := w.extEffects.eraseIdx i }.extPerformEffect effect
  | .extAnswer i =>
    match w.extRequests[i]? with
    | some request => (w.answerOf request.2).map fun answered =>
      { w with server := answered.1, extRequests := w.extRequests.eraseIdx i,
               extInbox := w.extInbox ++ [.answered request.1 answered.2] }
    | none => none
  | .extFail i => w.extRequests[i]?.map fun request =>
    { w with extRequests := w.extRequests.eraseIdx i, extInbox := w.extInbox ++ [.answered request.1 (.failed .transient)] }
  | .extDeliver i =>
    if w.ext.isSome then w.extInbox[i]?.map fun input => { w with extInbox := w.extInbox.eraseIdx i }.extFeed input
    else none
  | .extFire i => w.extTimers[i]?.map fun token =>
    { w with extTimers := w.extTimers.eraseIdx i, extInbox := w.extInbox ++ [.timerFired token] }
  | .foreground => if w.core.isSome then some (w.feed (.storeChanged w.store.state)) else none
  | .addCustom => if w.core.isSome then some ({ w with nextLegacyId := w.nextLegacyId + 1 }.feed (.customAdded w.nextLegacyId))
    else none
  | .addBarrier => if w.core.isSome then some ({ w with nextLegacyId := w.nextLegacyId + 1 }.feed (.barrierAdded w.nextLegacyId))
    else none
  | .removeBarrier s => if w.core.isSome && s < w.nextLegacyId then some (w.feed (.barrierRemoved s)) else none
  | .addPrebuilt => if w.core.isSome then some (w.feed (.prebuiltAdded ())) else none
  | .chDuplicatePush i => w.chan.pushes[i]?.map fun push => { w with chan := { w.chan with pushes := w.chan.pushes ++ [push] } }
  | .chDropPush i => w.chan.pushes[i]?.map fun _ =>
    { w with chan := { w.chan with pushes := w.chan.pushes.eraseIdx i }, owedResets := w.owedResets + 1,
             dropToken := w.coreToken, dropMark := w.server.pts }
  | .chDeliverPush i =>
    if w.chan.core.isSome then w.chan.pushes[i]?.map fun push =>
      let c := push.1
      { w with server := w.server.noteDelivered c push.2.pts, chan := { w.chan with pushes := w.chan.pushes.eraseIdx i } }.chFeed
        (.pushed (.updates ⟨c⟩ (w.store.channels.state c) true #[push.2.update]) ())
    else none
  | .chPerform i => w.chan.effects[i]?.map fun effect =>
    { w with chan := { w.chan with effects := w.chan.effects.eraseIdx i } }.chPerformEffect effect
  | .chAnswer i =>
    match w.chan.requests[i]? with
    | some request => (w.chAnswerOf request.2).map fun answered =>
      { w with server := answered.1, chan := { w.chan with requests := w.chan.requests.eraseIdx i,
                                                           inbox := w.chan.inbox ++ [.answered request.1 request.2 answered.2] } }
    | none => none
  | .chFail i => w.chan.requests[i]?.map fun request =>
    { w with chan := { w.chan with requests := w.chan.requests.eraseIdx i,
                                   inbox := w.chan.inbox ++ [.answered request.1 request.2 (.failed .transient)] } }
  | .chDeliver i =>
    if w.chan.core.isSome then w.chan.inbox[i]?.map fun input =>
      { w with chan := { w.chan with inbox := w.chan.inbox.eraseIdx i } }.chFeed input
    else none
  | .chFire i => w.chan.timers[i]?.map fun token =>
    { w with chan := { w.chan with timers := w.chan.timers.eraseIdx i, inbox := w.chan.inbox ++ [.timerFired token] } }
  | .watch c =>
    if w.chan.core.isSome && w.server.shape.channels.contains c then
      some ({ w with chan := { w.chan with watches := w.chan.watches ++ [c] } }.chFeed (.watched ⟨c⟩))
    else none
  | .unwatch i => w.chan.watches[i]?.map fun c =>
    { w with chan := { w.chan with watches := w.chan.watches.eraseIdx i } }.chFeed (.unwatched ⟨c⟩)
  | .leave c =>
    if w.server.shape.channels.contains c && !w.chan.left.contains c then
      some { w with chan := { w.chan with left := w.chan.left ++ [c] } }
    else none
  | .openChannel c => if w.chan.core.isSome && w.channelBehind c then some (w.chFeed (.opened ⟨c⟩)) else none
  | .rejoin c =>
    if w.chan.left.contains c then
      some ({ w with chan := { w.chan with left := w.chan.left.filter (· != c) } }.chFeed (.sighted ⟨c⟩))
    else none
  | .recordPage c =>
    if w.chan.core.isSome && w.server.shape.channels.contains c && !w.chan.left.contains c then
      some { w with pages := w.pages ++ [w.positionOf c] }
    else none
  | .observe i =>
    -- Every recorded position is reachable (`positionOf`); the move takes only such a one, so the channel machine's
    -- invariants need no fact about the list.
    if w.chan.core.isSome then
      match w.pages[i]? with
      | some p => if p.reachable then some ({ w with pages := w.pages.eraseIdx i }.chFeed (observeInput p)) else none
      | none => none
    else none

inductive Step : World → World → Prop
  | next (c : Choice) : w.next c = some w' → Step w w'

def Choice.isUnwatch : Choice → Bool
  | .unwatch _ => true
  | _ => false

/-- A quiescent move: a quiescent choice while no view watches, else an unwatch (M3 decision 9: view polls are not
quiescent steps, a watched channel polls for ever; a quiescent world watches nothing). -/
inductive QuiescentStep : World → World → Prop
  | next (c : Choice) : c.quiescent = true → (w.chan.watches = [] ∨ c.isUnwatch = true) → w.next c = some w' →
      QuiescentStep w w'

inductive ServerReachable (shape : Shape) : Server → Prop
  | make (d : Nat) : ServerReachable shape (Server.make shape d)
  | mutate (m : Mutation) : ServerReachable shape s → ServerReachable shape (s.mutate m).1
  /-- What the app has been sent of a channel moves (a push, a channel answer, a dialog): nothing else does. -/
  | setDelivered (c p : Nat) : ServerReachable shape s → ServerReachable shape (s.setDelivered c p)
  | noteDelivered (c p : Nat) : ServerReachable shape s → ServerReachable shape (s.noteDelivered c p)

inductive Reachable : World → Prop
  /-- A shape that lists each chat once, differences that take at least one entry, and too-long channel answers that
  carry at least the newest message. -/
  | initial (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      Reachable (World.initial shape baseDate limits policy ptsTotalLimit)
  /-- A fresh login (M8a): no state stored, a reset page of any size. -/
  | fresh (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (resetPage : Nat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      Reachable (World.fresh shape baseDate limits policy ptsTotalLimit resetPage)
  | step : Reachable w → Step w w' → Reachable w'

/-! ### Agreement and sync -/

def LogEntry.creates (e : LogEntry) (id : Nat) : Bool :=
  match e.event with
  | .newMessage m => m.id == id
  | _ => false

def LogEntry.deletes (e : LogEntry) (id : Nat) : Bool :=
  match e.event with
  | .delete _ ids => ids.contains id
  | _ => false

/-- An id in one of the store's holes, by the chat the store or the server has it in. -/
def Store.excused (store : Store) (server : Server) (id : Nat) : Bool :=
  (store.message id).any (fun m => store.inHole m.peer id) || (server.record id).any (fun m => store.inHole m.peer id)

/-- Agrees (design section 7) for the account domain, outside the store's holes: (A1) a message id no log entry above
the stored pts touches is stored exactly as the server has it, both absent included; (A2) a message the server has that
was created at or below the stored pts is stored, at some version. Without a state (a first launch's store, pts 0) both
hold of a store that holds nothing. -/
def Agrees (store : Store) (server : Server) : Prop :=
  (∀ id, (∀ e ∈ server.accountLog, store.pts < e.pts → e.touches id = false) →
    store.message id = server.record id ∨ store.excused server id = true) ∧
  (∀ id, (server.record id).isSome → (∃ e ∈ server.accountLog, e.pts ≤ store.pts ∧ e.creates id = true) →
    (store.message id).isSome ∨ store.excused server id = true)

def Synced (w : World) : Prop :=
  w.store.state.map (·.pts) = some w.server.pts ∧
    ∀ id, w.store.message id = w.server.record id ∨ w.store.excused w.server id = true

/-! ### Channels: agreement and sync, per channel -/

/-- The server's message `id` of channel `c` as the store would hold it. -/
def Server.channelRecord (server : Server) (c id : Nat) : Option StoredMessage :=
  (server.message? (.channel c) id).map StoredMessage.ofMessage

/-- Agrees for channel `c` outside its holes, as `Agrees` for the account: (C1) an id no entry above the stored pts
touches is stored as the server has it; (C2) a message created at or below the stored pts is stored. A channel the
account left is no domain of the store's (spec 7). One without a state (a first launch's page left it out, M8a) holds
nothing and claims nothing. -/
def ChannelAgrees (store : Store) (server : Server) (left : List Nat) (c : Nat) : Prop :=
  c ∉ left → (store.channels.state c = none ∧ ∀ id, store.channels.message c id = none) ∨
    ∃ st, store.channels.state c = some st ∧
    (∀ id, (∀ e ∈ server.channelLog c, st.pts < e.pts → e.touches id = false) →
      store.channels.message c id = server.channelRecord c id ∨ store.channels.inHole c id = true) ∧
    (∀ id, (server.channelRecord c id).isSome → (∃ e ∈ server.channelLog c, e.pts ≤ st.pts ∧ e.creates id = true) →
      (store.channels.message c id).isSome ∨ store.channels.inHole c id = true)

def ChannelSynced (w : World) (c : Nat) : Prop :=
  c ∉ w.chan.left → (w.store.channels.state c).map (·.pts) = w.server.channelPts? c ∧
    ∀ id, w.store.channels.message c id = w.server.channelRecord c id ∨ w.store.channels.inHole c id = true

def Terminal (w : World) : Prop := ∀ w', ¬ QuiescentStep w w'

inductive QuiescentRun : World → Nat → World → Prop
  | refl (w : World) : QuiescentRun w 0 w
  | step : QuiescentStep w w₁ → QuiescentRun w₁ n w₂ → QuiescentRun w (n + 1) w₂

/-- What is still pending: pushes, owed resets, effects, requests, inputs, timers and the core's queue. -/
def World.work (w : World) : Nat :=
  w.pushes.length + w.owedResets + w.effects.length + w.requests.length + w.inbox.length + w.timers.length +
    w.accountResets.length + w.accountResetAnswers.length + w.firstLaunches.length + w.firstLaunchAnswers.length +
    ((w.core.map (·.queue.length)).getD 0) +
    w.extEffects.length + w.extRequests.length + w.extInbox.length + w.extTimers.length +
    ((w.ext.map (·.queue.length)).getD 0)

/-- The reply pts an account reset in flight will install: a reset's wait or run, its effect, a differenceTooLong on
its way to the app's core; and a first launch's state, from the batch's answer to its commit's run (M8a, M8b; the pages
held with it, `batchPages`, carry none: the answer on its way carries the state). -/
def runningReplyPts : Account.Running Unit → Option Nat
  | .resetWait _ pts | .reset _ pts => some pts
  | .firstLaunchCommit _ _ st _ => some st.pts
  | _ => none

def effectReplyPts : Account.Effect Unit → Option Nat
  | .resetAccount _ pts => some pts
  | .firstLaunchCommit _ _ st => some st.pts
  | _ => none

def inputReplyPts : Account.Input Unit → Option Nat
  | .answered _ (.differenceTooLong pts) => some pts
  | .answered _ (.firstPage st) => some st.pts
  | _ => none

/-- The lowest pts the store can be set to: its own, or a reply pts in flight, which a reset's write installs even
below the stored pts when the other writer moved the store past it meanwhile (a first launch's state too). -/
def World.floor (w : World) : Nat :=
  let replies := ((w.core.map fun c => c.queue.filterMap fun e => e.running.bind runningReplyPts).getD []) ++
    w.effects.filterMap effectReplyPts ++ w.inbox.filterMap inputReplyPts ++ w.accountResets.map (·.2) ++
    w.accountResetAnswers.map (·.2.1) ++ w.firstLaunches.map (·.2.pts) ++ w.firstLaunchAnswers.map (·.2.1.pts)
  replies.foldl min w.store.pts

/-- What the account's measure is at most (`World.bound` counts it with the channels'): its work, priced in the gap from
the floor to the server's pts. -/
def World.acctBound (w : World) : Nat := 128 * (w.work + 1) * (w.server.pts - w.floor + 2)

/-- Every id the store holds or the log touches: any other is absent on both sides. -/
def checkedIds (store : Store) (server : Server) : List Nat :=
  store.messages.map (·.1) ++ server.accountLog.flatMap LogEntry.ids

def untouchedAfterB (log : List LogEntry) (pts id : Nat) : Bool :=
  log.all fun e => !(decide (pts < e.pts) && e.touches id)

def createdAtOrBeforeB (log : List LogEntry) (pts id : Nat) : Bool :=
  log.any fun e => decide (e.pts ≤ pts) && e.creates id

/-- `Agrees`, checked over `checkedIds`. -/
def agreesB (store : Store) (server : Server) : Bool :=
  (checkedIds store server).all fun id =>
    (!untouchedAfterB server.accountLog store.pts id || store.message id == server.record id ||
      store.excused server id) &&
    (!((server.record id).isSome && createdAtOrBeforeB server.accountLog store.pts id) || (store.message id).isSome ||
      store.excused server id)

/-- Every id of channel `c` the store holds or its log touches. -/
def channelCheckedIds (store : Store) (server : Server) (c : Nat) : List Nat :=
  (store.channels.messages.filter (·.1.1 == c)).map (·.1.2) ++ (server.channelLog c).flatMap LogEntry.ids

/-- `ChannelAgrees` for every channel of the shape, checked over `channelCheckedIds`. -/
def channelsAgreeB (store : Store) (server : Server) (left : List Nat) : Bool :=
  server.shape.channels.all fun c => left.contains c ||
    match store.channels.state c with
    | none => store.channels.messages.all (·.1.1 != c)
    | some st => (channelCheckedIds store server c).all fun id =>
      let excused := store.channels.inHole c id
      (!untouchedAfterB (server.channelLog c) st.pts id || store.channels.message c id == server.channelRecord c id ||
        excused) &&
      (!((server.channelRecord c id).isSome && createdAtOrBeforeB (server.channelLog c) st.pts id) ||
        (store.channels.message c id).isSome || excused)

def World.channelsSyncedB (w : World) : Bool :=
  w.server.shape.channels.all fun c => w.chan.left.contains c ||
    ((w.store.channels.state c).map (·.pts) == w.server.channelPts? c &&
      (channelCheckedIds w.store w.server c).all fun id =>
        w.store.channels.message c id == w.server.channelRecord c id || w.store.channels.inHole c id)

def World.syncedB (w : World) : Bool :=
  w.store.state.map (·.pts) == some w.server.pts &&
    (checkedIds w.store w.server).all fun id =>
      w.store.message id == w.server.record id || w.store.excused w.server id

end Model

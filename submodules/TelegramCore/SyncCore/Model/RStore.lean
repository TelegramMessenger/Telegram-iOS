import Model.HistoryWorld

/-!
The finer store (phase C3, O3): the host's message store, written beside M3's `Store` from the same moves. It holds the
account's state, the channels' states and owed resets, and per chat (private chats and basic groups by `PeerId`, channels
by id) Postbox's history (`HStore`: stored ids, holes, the anchor) with each stored message's dates. Its writes are the
host's (the core path's `ResetState.swift`, Postbox's `.InOrder` delivery, the too-long replay), where M3's are coarser:

- in-order delivery holes below a chat's first message and clears the holes it proves complete; M3 holes nothing;
- the too-long answer and a channel's reset delete nothing (the host keeps the posts above the top, `invalidatedPts`
  marking them for revalidation); M3 deletes them. The ghost `kept` names the posts the host keeps and M3 deleted
  (phase C2); a post M3 stores again, or the server deletes, leaves it;
- a past channel top the store took a newer write of is not stored, as M3 has it (O4: `Server.touchedBetween`, not the
  host's per-process record).

An account message is keyed by its account-wide id, as M3 keys it: dated in its own chat and in no other
(`putAccount`). Postbox keys it by chat and id, the same in every session, an account id naming one chat.

`RStore.Refines` relates the two stores (the refinement, `Proofs/One/RStore.lean`): the same state (R1), the same
channel states and owed resets (R2), and the same messages but the kept posts (R3). How their holes relate is not part of
it: the host's whole hole below a chat's first delivered message is one M3 never makes, so no hole clause of this shape
holds (`RStore.holesAboveB`, pinned false by the tests).
-/

namespace Model

open SyncCore SyncCore.History

/-- A chat's history as the host keeps it: Postbox's hole index and anchor, and each stored message's dates. An id in
`history.stored` without dates is a message the model counts as absent (a cleared chat's history-clear top, which the
host stores as a service message). -/
structure RChat where
  history : HStore := {}
  dates : List (Nat × StoredMessage) := []
  deriving DecidableEq, Repr, Inhabited

structure RStore where
  state : Option AccountState
  channelStates : List (Nat × Channels.ChannelState) := []
  owed : List Nat := []
  chats : List (PeerId × RChat) := []
  channels : List (Nat × RChat) := []
  /-- Ghost: the channel posts `(channel, id)` the host keeps and M3's coarser write deleted. -/
  kept : List (Nat × Nat) := []
  /-- Ghost: the ids a history fill's confirmation found gone, and deleted, while the store still dated them: the account
  or the channel had not heard of the deletion (phase C4b.3b-2, H4). -/
  gone : List (PeerId × Nat) := []
  /-- Ghost: each message id's thread and tags beside the main history (phase C4k), as `HistoryWorld.spaces` has them,
  keyed by id alone (equal ids of two chats share them); set with the world and changed only by a retag. An id it does
  not list lies in the main history only. -/
  spaces : List (Nat × MsgSpaces) := []
  deriving DecidableEq, Repr, Inhabited

/-- The spaces of a message that lies in the main history only. -/
def mainOnly : Nat → List Space := fun _ => [Space.main]

/-- The spaces message `id` lies in (`HistoryWorld.spacesOf`'s). -/
def RStore.spacesOf (r : RStore) (id : Nat) : List Space := ((r.spaces.lookup id).getD {}).spaces

/-- A record's id and the message the store holds for it. -/
def recordEntry (m : MessageRecord H) : Nat × StoredMessage := (m.key.id, StoredMessage.ofRecord m)

/-- A batch's ids, each once (its last occurrence kept): Postbox keys a message by its id, so a batch that names an id
twice stores it once. -/
def idsOnce : List Nat → List Nat
  | [] => []
  | x :: xs => if xs.contains x then idsOnce xs else x :: idsOnce xs

theorem mem_idsOnce {i : Nat} : ∀ {l : List Nat}, i ∈ idsOnce l ↔ i ∈ l
  | [] => by simp [idsOnce]
  | x :: xs => by
    unfold idsOnce
    split
    · rename_i h
      rw [mem_idsOnce]
      constructor
      · exact List.mem_cons_of_mem _
      · intro hi
        rcases List.mem_cons.mp hi with rfl | hi
        · simpa using h
        · exact hi
    · rw [List.mem_cons, List.mem_cons, mem_idsOnce]

theorem idsOnce_nodup : ∀ (l : List Nat), (idsOnce l).Nodup
  | [] => by simp [idsOnce]
  | x :: xs => by
    unfold idsOnce
    split
    · exact idsOnce_nodup xs
    · rename_i h
      refine List.nodup_cons.mpr ⟨fun hm => h ?_, idsOnce_nodup xs⟩
      simpa using mem_idsOnce.mp hm

theorem idsOnce_length_le : ∀ (l : List Nat), (idsOnce l).length ≤ l.length
  | [] => by simp [idsOnce]
  | x :: xs => by
    unfold idsOnce
    split
    · exact Nat.le_succ_of_le (idsOnce_length_le xs)
    · simp only [List.length_cons]; exact Nat.succ_le_succ (idsOnce_length_le xs)

namespace RChat

/-- The history written, Postbox's derived anchor raised after it (Postbox raises it at every write, phase C2). -/
def withHistory (c : RChat) (h : HStore) : RChat := { c with history := h.raised }

def putDate (c : RChat) (id : Nat) (m : StoredMessage) : RChat := { c with dates := (id, m) :: c.dates.filter (·.1 != id) }

def eraseDate (c : RChat) (id : Nat) : RChat := { c with dates := c.dates.filter (·.1 != id) }

/-- In-order delivery of a batch (Postbox's `.InOrder`: a push, a difference's messages), each message's dates
written. An empty batch changes nothing. An id the batch holds twice is stored once (Postbox keys a message by its id). -/
def deliver (m : Nat → List Space) (c : RChat) (ms : List (Nat × StoredMessage)) : RChat :=
  (ms.foldl (fun c x => c.putDate x.1 x.2) c).withHistory (c.history.deliverAll m (idsOnce (ms.map (·.1))))

/-- In-order delivery of a batch of ids to the history alone (an account plan's: its messages' dates are the store's,
`RStore.putAccount`). -/
def deliverHistory (m : Nat → List Space) (c : RChat) (ids : List Nat) : RChat :=
  c.withHistory (c.history.deliverAll m (idsOnce ids))

/-- An edit: its dates, when the chat stores the message (`applyEditMessage` stores nothing it does not have). -/
def edit (c : RChat) (id : Nat) (m : StoredMessage) : RChat :=
  if (c.dates.lookup id).isSome then c.putDate id m else c

/-- A deletion: the id out of the history and its dates. -/
def delete (c : RChat) (id : Nat) : RChat :=
  { history := { c.history with stored := c.history.stored.filter (· != id),
                                unverified := c.history.unverified.filter (· != id) },
    dates := c.dates.filter (·.1 != id) }

/-- A channel's too-long answer, or a reset plan, over its messages `ms` (the host's replay, phase C2's H1 and H2): the
proved write `tooLongStoreAll` over the answer's ids, every one of them stored (the host stores every message an answer
carries): the hole from just above the anchor to just below the top (what of it no hole covers yet; to `topId` without
one), everything stored before unverified (`invalidatedPts`), the anchor raised to the top, never lowered, nothing owed;
the top stored `.UpperHistoryBlock`, so the holes from it up go when it lies above the anchor and nothing is stored above
it. Nothing is deleted. The top is the answer's newest message: M3's plan carries it among its messages
(`HoleFrom`). -/
def tooLong (m : Nat → List Space) (c : RChat) (ms : List (Nat × StoredMessage)) : RChat :=
  (ms.foldl (fun c x => c.putDate x.1 x.2) c).withHistory (tooLongStoreAll m c.history (idsOnce (ms.map (·.1))) ms.length)

/-- A private chat's or basic group's account reset, `t` its answer's top (`ResetState.swift`, the core path): a listed
chat's top stored and its ghost tail deleted (`accountResetStoreAll`; the ids above its top, every id without one, out of
its dates, as M3's `dropGhostTail`), past the answer its top stored and nothing deleted (`accountResetPastStoreAll`); a
chat the page leaves out holed whole with no anchor, past the answer or not (`writeResetChat`'s `.unlisted`: its server
messages are unknown, so an anchor at its newest stored id would let the next delivery clear the hole over them). The
top's dates are the store's (`RStore.resetChat`). -/
def accountReset (m : Nat → List Space) (c : RChat) (t : ResetTop) (past : Bool) : RChat :=
  let dated := if t.listed && !past then { c with dates := c.dates.filter fun x => !t.top.all (· < x.1) } else c
  match t.listed, t.top with
  | true, some top =>
    dated.withHistory (if past then accountResetPastStoreAll m c.history top
      else accountResetStoreAll m c.history [top])
  | true, none =>
    dated.withHistory (if past then accountResetPastNoTopAll c.history else accountResetStoreAll m c.history [])
  | false, _ => dated.withHistory (accountResetStoreAll m c.history [])

end RChat

namespace RStore

/-- The store M3's initial and fresh stores stand for: their state and channel states, no messages, every chat's
history one hole (`HStore`'s default). -/
def ofStore (s : Store) : RStore := { state := s.state, channelStates := s.channels.states, owed := s.channels.owed }

def chat (r : RStore) (p : PeerId) : RChat := (r.chats.lookup p).getD {}

def setChat (r : RStore) (p : PeerId) (c : RChat) : RStore := { r with chats := (p, c) :: r.chats.filter (·.1 != p) }

def channel (r : RStore) (ch : Nat) : RChat := (r.channels.lookup ch).getD {}

def setChannel (r : RStore) (ch : Nat) (c : RChat) : RStore :=
  { r with channels := (ch, c) :: r.channels.filter (·.1 != ch) }

def setChannelState (r : RStore) (ch : Nat) (st : Channels.ChannelState) : RStore :=
  { r with channelStates := (ch, st) :: r.channelStates.filter (·.1 != ch) }

def keep (r : RStore) (ch id : Nat) : RStore := if r.kept.contains (ch, id) then r else { r with kept := r.kept ++ [(ch, id)] }

def unkeep (r : RStore) (ch id : Nat) : RStore := { r with kept := r.kept.filter (· != (ch, id)) }

/-- The account's message `id` out of every chat's dates. -/
def eraseAccount (r : RStore) (id : Nat) : RStore := { r with chats := r.chats.map fun x => (x.1, x.2.eraseDate id) }

/-- The account's message `id` dated in its own chat (`m.peer`) and in no other. M3 keys a message by its account-wide
id, Postbox by its chat and id: the same in every session, an account id naming one chat. -/
def putAccount (r : RStore) (id : Nat) (m : StoredMessage) : RStore :=
  let erased := r.eraseAccount id
  erased.setChat m.peer ((erased.chat m.peer).putDate id m)

/-- Some chat dates the account's message `id` (read through `chat`, as the refinement reads a chat). -/
def datesAccount (r : RStore) (id : Nat) : Bool := r.chats.any fun x => ((r.chat x.1).dates.lookup id).isSome

/-- An account update (`Store.applyUpdate`): a new message delivered in order in its chat; an edit dated, when some chat
dates the message (`applyEditMessage` stores nothing it does not have); a deletion out of whichever chat holds the id
(account-wide ids name no chat). -/
def applyAccountUpdate (r : RStore) (u : UpdateRecord H) : RStore :=
  match u.kind with
  | .newMessage m => (r.setChat m.key.peer ((r.chat m.key.peer).deliverHistory r.spacesOf [m.key.id])).putAccount m.key.id
      (StoredMessage.ofRecord m)
  | .edit m => if r.datesAccount m.key.id then r.putAccount m.key.id (StoredMessage.ofRecord m) else r
  | .delete ids => ids.foldl (fun r id => { r with chats := r.chats.map fun x => (x.1, x.2.delete id) }) r
  | .webPage | .other => r

/-- An account plan's writes (`Store.apply`): its messages delivered in order, a batch per chat, each dated in plan
order; its updates in order; its state. -/
def commitAccount (r : RStore) (plan : Account.WritePlan H) : RStore :=
  let ms := plan.messages.toList
  let m := r.spacesOf
  let delivered := (ms.map (·.key.peer)).eraseDups.foldl
    (fun r p => r.setChat p ((r.chat p).deliverHistory m ((ms.filter (·.key.peer == p)).map (·.key.id)))) r
  let dated := ms.foldl (fun r m => r.putAccount m.key.id (StoredMessage.ofRecord m)) delivered
  let content := plan.updates.foldl applyAccountUpdate dated
  match plan.state with
  | some st => { content with state := some st }
  | none => content

/-- Every post M3's `writeHole` deletes kept: channel `ch`'s ids above `top` in M3's channel store `cs`, every one
without a top. -/
def keepAbove (r : RStore) (cs : ChannelStore) (ch : Nat) (top : Option Nat) : RStore :=
  ((cs.messages.filter fun (m : (Nat × Nat) × StoredMessage) => m.1.1 == ch && top.all (· < m.1.2)).map (·.1.2)).foldl
    (fun (r : RStore) id => r.keep ch id) r

/-- A channel update: as the account's, in the channel's chat; a post delivered or deleted leaves `kept`. -/
def applyChannelUpdate (r : RStore) (ch : Nat) (u : UpdateRecord H) : RStore :=
  match u.kind with
  | .newMessage m => (r.setChannel ch ((r.channel ch).deliver r.spacesOf [recordEntry m])).unkeep ch m.key.id
  | .edit m => r.setChannel ch ((r.channel ch).edit m.key.id (StoredMessage.ofRecord m))
  | .delete ids => ids.foldl (fun r id => (r.setChannel ch ((r.channel ch).delete id)).unkeep ch id) r
  | .webPage | .other => r

/-- A channel plan's posts (`ChannelStore.apply` before its updates), `cs` M3's channel store before it: a push's or
a difference's messages delivered in order, a too-long answer's or a reset's `RChat.tooLong` with every post M3's hole
deletes kept (`keepAbove`); each delivered post no longer kept. -/
def channelContent (r : RStore) (cs : ChannelStore) (plan : Channels.WritePlan H) : RStore :=
  let ch := plan.channel.id
  let ms := plan.messages.toList.map recordEntry
  match plan.hole with
  | some top =>
    ms.foldl (fun (r : RStore) x => r.unkeep ch x.1)
      ((r.keepAbove cs ch top).setChannel ch (((r.keepAbove cs ch top).channel ch).tooLong r.spacesOf ms))
  | none => ms.foldl (fun (r : RStore) x => r.unkeep ch x.1) (r.setChannel ch ((r.channel ch).deliver r.spacesOf ms))

/-- A channel plan's writes (`ChannelStore.apply`): its posts (`channelContent`), its updates in order, its state; a
reset's owed reset cleared. -/
def commitChannel (r : RStore) (cs : ChannelStore) (plan : Channels.WritePlan H) : RStore :=
  let written := (plan.updates.foldl (fun (r : RStore) u => r.applyChannelUpdate plan.channel.id u)
    (r.channelContent cs plan)).setChannelState plan.channel.id plan.state
  match plan.origin with
  | .reset => { written with owed := written.owed.filter (· != plan.channel.id) }
  | _ => written

/-- A reset's top dated, as M3's `putTopIn` stores it (nothing without its message), no longer kept. -/
def putTopDate (r : RStore) (ch : Nat) (top : Option Nat) (message : Option StoredMessage) : RStore :=
  match top, message with
  | some id, some m => (r.setChannel ch ((r.channel ch).putDate id m)).unkeep ch id
  | _, _ => r

/-- A channel's history after its account reset, `how` it meets it. -/
def resetHistory (r : RStore) (ch : Nat) (how : ChannelResetHow) : RStore :=
  r.setChannel ch ((r.channel ch).withHistory (channelResetWrite r.spacesOf (r.channel ch).history how false))

/-- A channel's account reset (one row of `ChannelStore.resetDialogs`, `cs` M3's channel store as the rows before it
left it), row for row as M3's `resetChannel`: past the answer its history holed and its top dated unless the store took
a newer write of it (O4: then `.unlisted`, as without a top); at the answer, or behind it, or without a state, every post
M3's hole deletes kept and the top dated, the state as M3 sets it (`invalidatedPts` when M3 stored posts before); a
channel the page leaves out holed whole, its state kept. -/
def resetChannelOf (r : RStore) (cs : ChannelStore) (server : Server) (d : Nat × Nat × ResetTop) : RStore :=
  let ch := d.1
  let pts := d.2.1
  let t := d.2.2
  if t.listed then
    match cs.state ch with
    | some current =>
      if pts < current.pts then
        if t.top.any (server.touchedBetween ch pts current.pts ·) then r.resetHistory ch .unlisted
        else
          (r.resetHistory ch (match t.top with
            | some top => .past top
            | none => .unlisted)).putTopDate ch t.top t.message
      else
        let topped := ((r.resetHistory ch (match t.top with
            | some top => if current.pts == pts then .atAnswer top else .ahead top
            | none => if current.pts == pts then .unlisted else .dropAnchor)).keepAbove cs ch t.top).putTopDate ch
          t.top t.message
        if current.pts == pts then topped
        else topped.setChannelState ch { pts, invalidated := some (max (current.invalidated.getD pts) pts) }
    | none =>
      (((r.resetHistory ch (match t.top with
          | some top => .fresh top
          | none => .dropAnchor)).keepAbove cs ch t.top).putTopDate ch t.top t.message).setChannelState ch
        { pts, invalidated := if cs.messages.any (·.1.1 == ch) then some pts else none }
  else r.resetHistory ch .unlisted

/-- The account reset's channels (`ChannelStore.resetDialogs`), each written over M3's channel store as the rows
before it left it. -/
def resetChannels (r : RStore) (cs : ChannelStore) (server : Server) : List (Nat × Nat × ResetTop) → RStore
  | [] => r
  | d :: ds => (r.resetChannelOf cs server d).resetChannels (cs.resetDialogs server [d]) server ds

/-- A chat's account reset (`RChat.accountReset`), and its listed top's message as M3's `putTop` writes it: dated in its
chat, or, a cleared chat's history-clear top (no message, which the host stores as a service message), out of every
chat's dates. -/
def resetChat (r : RStore) (t : ResetTop) (past : Bool) : RStore :=
  let reset := r.setChat t.peer ((r.chat t.peer).accountReset r.spacesOf t past)
  match t.listed, t.top, t.message with
  | true, some id, some m => reset.putAccount id m
  | true, some id, none => reset.eraseAccount id
  | _, _, _ => reset

/-- The account reset's write (`World.next`'s `commitAccountReset`, the store with a state): each chat of its answer
reset (past the answer when the store's pts is past it, the state then kept, else the answer's pts), then each channel
its answer names. -/
def accountReset (r : RStore) (before : World) (answer : Token × Nat × List ResetTop)
    (dialogs : List (Nat × Nat × ResetTop)) : RStore :=
  let past := decide (answer.2.1 < before.store.pts)
  let chats := answer.2.2.foldl (fun r t => r.resetChat t past) r
  let stated := if past then chats else { chats with state := chats.state.map fun s => { s with pts := answer.2.1 } }
  stated.resetChannels before.store.channels before.server dialogs

/-- A first launch's write (`commitFirstLaunch`, a store without a state): the account reset's over the fresh store,
installing the state. -/
def firstLaunch (r : RStore) (before : World) (answer : Token × AccountState × List ResetTop)
    (dialogs : List (Nat × Nat × ResetTop)) : RStore :=
  let chats := answer.2.2.foldl (fun r t => r.resetChat t false) r
  ({ chats with state := some answer.2.1 } : RStore).resetChannels before.store.channels before.server dialogs

/-- What the M3 move `c` from `before` to `after` writes, as the host writes it: nothing unless it changed M3's store
(a commit whose guard fails writes nothing). An account plan's commit, the app's or the extension's; a channel plan's;
the account reset's and a first launch's writes. The owed resets are M3's (`askNamedResets`). -/
def afterMain (r : RStore) (before : World) (c : Choice) (after : World) : RStore :=
  if after.store == before.store then r
  else
    match c with
    | .perform i =>
      let written := match before.effects[i]? with
        | some (.commit _ plan) => r.commitAccount plan
        | _ => r
      { written with owed := after.store.channels.owed }
    | .extPerform i =>
      match before.extEffects[i]? with
      | some (.commit _ plan) => r.commitAccount plan
      | _ => r
    | .chPerform i =>
      let written := match before.chan.effects[i]? with
        | some (.commit _ plan) => r.commitChannel before.store.channels plan
        | _ => r
      { written with owed := after.store.channels.owed }
    | .commitAccountReset i =>
      match before.accountResetAnswers[i]? with
      | some answer =>
        r.accountReset before answer (((before.chan.resetDialogs.find? (·.1 == answer.1)).map (·.2)).getD [])
      | none => r
    | .commitFirstLaunch i =>
      match before.firstLaunchAnswers[i]? with
      | some answer =>
        r.firstLaunch before answer (((before.chan.resetDialogs.find? (·.1 == answer.1)).map (·.2)).getD [])
      | none => r
    | _ => r

/-! ### The refinement, as Booleans -/

/-- R1: the same state. -/
def stateB (r : RStore) (s : Store) : Bool := r.state == s.state

/-- R2: the same channel states and owed resets, as functions of the channel. -/
def channelsB (r : RStore) (s : Store) : Bool :=
  ((r.channelStates.map (·.1)) ++ (s.channels.states.map (·.1))).all
      (fun ch => r.channelStates.lookup ch == s.channels.state ch) &&
    (r.owed ++ s.channels.owed).all fun ch => r.owed.contains ch == s.channels.owed.contains ch

/-- R3: the same messages but the kept posts: a chat's dates of an account id are the message `s` stores under it, when
it is that chat's; a channel's post `s` stores is the one `r` dates, unless kept, which `r` dates and `s` does not
store. Checked at every id either store names. -/
def messagesB (r : RStore) (s : Store) : Bool :=
  let acct (p : PeerId) (id : Nat) : Bool := (r.chat p).dates.lookup id == (s.message id).filter (·.peer == p)
  let chan (ch id : Nat) : Bool :=
    s.channels.message ch id == if r.kept.contains (ch, id) then none else (r.channel ch).dates.lookup id
  s.messages.all (fun x => acct x.2.peer x.1) && r.chats.all (fun c => c.2.dates.all fun x => acct c.1 x.1) &&
    s.channels.messages.all (fun x => chan x.1.1 x.1.2) &&
    r.channels.all (fun c => c.2.dates.all fun x => chan c.1 x.1) &&
    r.kept.all fun k => chan k.1 k.2 && ((r.channel k.1).dates.lookup k.2).isSome

/-- Every dated id lies in its chat's history (what the refinement leaves out: the history's own ids). Proved of every
reachable one world, `RStore.StoredOk` (`sw_stored_always`, `Proofs/One/Stored.lean`); the tests check it. -/
def storedB (r : RStore) : Bool :=
  r.chats.all (fun c => c.2.dates.all fun x => c.2.history.stored.contains x.1 || r.gone.contains (c.1, x.1)) &&
    r.channels.all fun c => c.2.dates.all fun x => c.2.history.stored.contains x.1 || r.gone.contains (.channel ⟨c.1⟩, x.1)

/-- The hole clause the plan proposed (R4: an id `r` holes in a chat's main history and `s` does not is above every id
`s` stores in that chat). It does not hold: in-order delivery holes below a chat's first message, which M3 never holes.
The tests pin it false. -/
def holesAboveB (r : RStore) (s : Store) : Bool :=
  let unholedFrom (bounds : List (Option Nat)) : Option Nat :=
    if bounds.any (·.isNone) then none else some ((bounds.filterMap id).foldl max 0)
  let ok (holes : List (Nat × Nat)) (from_ : Option Nat) (newest : Nat) : Bool :=
    holes.all fun h => match from_ with
      | none => true
      | some b => let l := max h.1 b; !(decide (l ≤ h.2)) || decide (newest < l)
  r.chats.all (fun c => ok c.2.history.holes (unholedFrom ((s.holes.filter (·.1 == c.1)).map (·.2))) (s.maxStoredId c.1)) &&
  r.channels.all fun c =>
    ok c.2.history.holes (unholedFrom ((s.channels.holes.filter (·.1 == c.1)).map (·.2))) (s.channels.maxStoredId c.1)

/-- G (`HAgrees`, phase C4b.3a) of one chat's history against its server: (G1) a server id is stored, under a hole, or
above every stored id; (G2) a stored id no entry of the chat's log `log` above the stored pts `pts` touches is under a
hole, unverified, the server's, or one of `cleared` (a cleared chat's history-clear tops, which the host stores as a
service message). G2 is as of the stored pts, as M3's `Agrees` is: the server deletes before the store hears of it. -/
def gChatB (h : HStore) (server cleared : List Nat) (log : List LogEntry) (pts : Nat) : Bool :=
  server.all (fun i => h.stored.contains i || h.inHole i || h.stored.all (· < i)) &&
    h.stored.all fun i => !untouchedAfterB log pts i || h.inHole i || h.unverified.contains i || server.contains i ||
      cleared.contains i

/-- G of the one world's store: every private chat's and basic group's history against the server's, as of the
account's stored pts; every channel with a state against its own, as of its pts. Checked on the runs after every step
(`syncRun`), and proved of every reachable one world, `sw_history_agrees_always` (`Proofs/One/Agrees.lean`). -/
def agreesB (r : RStore) (server : Server) : Bool :=
  let pts := (r.state.map (·.pts)).getD 0
  server.shape.accountChats.all (fun peer =>
      gChatB (r.chat peer.toPeerId).history ((server.messagesOf peer).map (·.id))
        (((server.chat? peer).map (·.historyClearIds)).getD []) server.accountLog pts) &&
    server.shape.channels.all fun c =>
      match r.channelStates.lookup c with
      | some st => gChatB (r.channel c).history ((server.messagesOf (.channel c)).map (·.id)) [] (server.channelLog c) st.pts
      | none => true

/-! ### G's invariant, as Booleans (phase C4b.3b)

What G of a chat's history needs of it to survive every write, beside G: in-order delivery clears the holes between the
anchor and the batch, so what lies above the anchor must be accounted for without them. -/

/-- One chat's clauses, against the server's ids `server` of it, its history-clear tops `cleared`, its log and the stored
pts `pts`. `made`: a server id made at or below the stored pts is stored or under a hole. `later`: one made after them is
too, or lies above every stored id and the anchor. `ghost`: G2. `anchored`: a server id above the anchor made at or below the stored pts
is stored, whatever the holes. `above`: a stored id above the anchor has G2's excuse other than its hole. `known`: a
stored id was made in the log. `capped`: the anchor is at most an id made in the log, so a new id lies above it. -/
def gClauses (h : HStore) (server cleared : List Nat) (log : List LogEntry) (pts : Nat) : List Bool :=
  let made (i : Nat) : Bool := createdAtOrBeforeB log pts i
  let kept (i : Nat) : Bool := !untouchedAfterB log pts i || h.unverified.contains i || server.contains i || cleared.contains i
  [ server.all fun i => !made i || h.stored.contains i || h.inHole i,
    server.all fun i => made i || h.stored.contains i || h.inHole i || (h.stored.all (· < i) && h.synced.all (· < i)),
    h.stored.all fun i => kept i || h.inHole i,
    h.synced.all fun a => server.all fun i => !(decide (a < i) && made i) || h.stored.contains i,
    h.synced.all fun a => h.stored.all fun i => !decide (a < i) || kept i,
    h.stored.all fun i => log.any (·.creates i),
    h.synced.all fun a => log.any fun e => match e.event with
      | .newMessage m => decide (a ≤ m.id)
      | _ => false ]

/-- The per-space clauses of one chat's history (phase C4k), against the spaces `m` of each id, the server's ids, the
chat's log and stored pts: `p`, an unstored server id of a space but the main history under no hole of it lies above what
the space proves (`provenIn`); `marks`, a fill mark is 0, stored or not the server's; `conf`, without an anchor, an
unstored server id made by the stored pts lies under a hole of each of its spaces but the main history. -/
def spClauses (m : Nat → List Space) (h : HStore) (server : List Nat) (log : List LogEntry) (pts : Nat) : List Bool :=
  [ server.all fun i => (m i).all fun sp => sp == Space.main || h.stored.contains i || h.inHoleIn sp i ||
      decide (h.provenIn m sp < i),
    h.marks.all fun t => t.2 == 0 || h.stored.contains t.2 || !server.contains t.2,
    h.synced.isSome || server.all fun i => !createdAtOrBeforeB log pts i || h.stored.contains i ||
      (m i).all fun sp => sp == Space.main || h.inHoleIn sp i ]

/-- The invariant's clauses of the whole store: every account chat's (`gClauses`), every channel's with a state; `empty`:
without a state, the account's or a channel's, its chats store nothing; `owing`: for an account reset in flight with reply
pts `R` (`replies`), every server id of a chat made in `(R, stored pts]` is stored (the past reset's anchor rests on it). -/
def invClauses (r : RStore) (server : Server) (replies : List Nat) : List Bool :=
  let pts := (r.state.map (·.pts)).getD 0
  let ids (peer : Peer) := (server.messagesOf peer).map (·.id)
  let all (rows : List (List Bool)) : List Bool := (List.range 7).map fun k => rows.all (·.getD k true)
  let chats := if r.state.isNone then [] else server.shape.accountChats.map fun peer =>
    gClauses (r.chat peer.toPeerId).history (ids peer) (((server.chat? peer).map (·.historyClearIds)).getD [])
      server.accountLog pts
  let channels := server.shape.channels.filterMap fun c => (r.channelStates.lookup c).map fun st =>
    gClauses (r.channel c).history (ids (.channel c)) [] (server.channelLog c) st.pts
  let empty := (r.state.isSome || r.chats.all (·.2.history.stored.isEmpty)) &&
    r.channels.all fun c => (r.channelStates.lookup c.1).isSome || c.2.history.stored.isEmpty
  let owing := replies.all fun reply => server.shape.accountChats.all fun peer => (ids peer).all fun i =>
    createdAtOrBeforeB server.accountLog reply i || !createdAtOrBeforeB server.accountLog pts i ||
      (r.chat peer.toPeerId).history.stored.contains i
  let spAll (rows : List (List Bool)) : List Bool := (List.range 3).map fun k => rows.all (·.getD k true)
  let spChats := if r.state.isNone then [] else server.shape.accountChats.map fun peer =>
    spClauses r.spacesOf (r.chat peer.toPeerId).history (ids peer) server.accountLog pts
  let spChannels := server.shape.channels.filterMap fun c => (r.channelStates.lookup c).map fun st =>
    spClauses r.spacesOf (r.channel c).history (ids (.channel c)) (server.channelLog c) st.pts
  all chats ++ all channels ++ [empty, owing] ++ spAll spChats ++ spAll spChannels

/-- R1–R3: `Refines`' clauses, checked over the ids either store names. -/
def refinesB (r : RStore) (s : Store) : Bool := r.stateB s && r.channelsB s && r.messagesB s

/-- The refinement (R1–R3), the clauses `refinesB` checks: the same state (R1); the same channel states and owed
resets, as functions of the channel (R2); a chat's dates of an account id are the message `s` stores under it, when it is
that chat's, and a channel's post `s` stores is the one `r` dates, unless kept, which `r` dates and `s` does not store
(R3). The history's own ids are not part of it (`StoredOk`, `sw_stored_always`). -/
structure Refines (r : RStore) (s : Store) : Prop where
  state : r.state = s.state
  channelStates : ∀ ch, r.channelStates.lookup ch = s.channels.state ch
  owed : ∀ ch, ch ∈ r.owed ↔ ch ∈ s.channels.owed
  account : ∀ p id, (r.chat p).dates.lookup id = (s.message id).filter (·.peer == p)
  channel : ∀ ch id, s.channels.message ch id = if (ch, id) ∈ r.kept then none else (r.channel ch).dates.lookup id
  kept : ∀ k ∈ r.kept, ((r.channel k.1).dates.lookup k.2).isSome = true

end RStore

end Model

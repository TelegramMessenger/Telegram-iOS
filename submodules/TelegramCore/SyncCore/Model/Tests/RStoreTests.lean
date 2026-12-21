import Model.SyncWorld

/-! `#guard`s of the finer store (phase C3, Task 3): each write of M3's store, made by the M3 world's own move, and the
finer store's write beside it (`RStore.afterMain`), related as `RStore.refinesB` says. A failing `#guard` fails the
build of `ModelLeanTests`. -/

namespace Model.Tests.RStoreTests

open SyncCore Model

def limits : Limits := { differenceSlice := 2, channelDifferenceTooLong := 5, channelTooLongMessages := 2 }

def u201 : PeerId := .user ⟨201⟩
def u202 : PeerId := .user ⟨202⟩
def ch301 : PeerId := .channel ⟨301⟩

def rec (peer : PeerId) (id date : Nat) : MessageRecord Unit := { key := { peer, id }, date, editDate := none, content := () }

def base : World := World.initial Shape.small 1700000000 limits {} none

/-- M3's move `c` from `w` and the finer store's write beside it. -/
def step (w : World) (r : RStore) (c : Choice) : World × RStore :=
  let w' := (w.next c).get!
  (w', r.afterMain w c w')

def r0 : RStore := RStore.ofStore base.store

#guard r0.refinesB base.store

/-! ### An account difference's commit, over two chats sharing the account's ids -/

def accountPlan (guard : StateGuard) (messages : Array (MessageRecord Unit)) (updates : Array (UpdateRecord Unit))
    (pts : Nat) : Account.WritePlan Unit :=
  { origin := .difference, guard, sources := #[], merges := #[], messages, updates, updatesDate := none,
    state := base.store.state.map fun s => { s with pts } }

def diff := accountPlan .unguarded #[rec u201 3 10, rec u202 4 11, rec u201 5 12] #[] 5
def committed := step { base with effects := [.commit ⟨0⟩ diff] } r0 (.perform 0)

-- `r` stores what `s` stores, each message in its chat.
#guard committed.1.store.messages.length == 3
#guard ((committed.2.chat u201).dates.map (·.1)).mergeSort (· ≤ ·) == [3, 5]
#guard (committed.2.chat u202).dates.map (·.1) == [4]
#guard committed.2.refinesB committed.1.store
-- The plan's R4 does not hold: in-order delivery holes below a chat's first message (`[1, 3]` in 202's), which M3
-- never holes.
#guard !committed.2.holesAboveB committed.1.store
#guard (committed.2.chat u202).history.holes == [(1, 3)]

/-! ### A commit whose guard fails writes nothing in either store -/

def rejected := step { committed.1 with effects := [.commit ⟨1⟩ (accountPlan .noState #[rec u201 6 13] #[] 6)] }
  committed.2 (.perform 0)
#guard rejected.1.store == committed.1.store
#guard rejected.2 == committed.2

/-! ### An edit, a new message and a deletion as updates -/

def upd (kind : UpdateKind Unit) : UpdateRecord Unit := { span := none, kind, content := () }

def updated := step { committed.1 with effects := [.commit ⟨2⟩ (accountPlan .unguarded #[]
    #[upd (.edit { rec u201 3 10 with editDate := some 20 }), upd (.newMessage (rec u202 6 14)), upd (.delete #[5])] 6)] }
  committed.2 (.perform 0)
#guard updated.2.refinesB updated.1.store
#guard (updated.2.chat u201).dates.lookup 3 == some { peer := u201, date := 10, editDate := some 20 }
#guard (updated.2.chat u201).dates.lookup 5 == none

/-! ### A channel's too-long answer over a post above its top -/

def chState : Option Channels.ChannelState := base.store.channels.state 301

def channelPlan (origin : Channels.PlanOrigin) (guard : Option Channels.ChannelState)
    (messages : Array (MessageRecord Unit)) (updates : Array (UpdateRecord Unit)) (hole : Option (Option Nat))
    (st : Channels.ChannelState) : Channels.WritePlan Unit :=
  { origin, channel := ⟨301⟩, guard, sources := #[], messages, updates, hole, state := st }

def withChEffect (w : World) (e : Channels.Effect Unit) : World := { w with chan := { w.chan with effects := [e] } }

-- Posts 3 and 7 stored by a difference.
def posted := step (withChEffect base (.commit ⟨0⟩ (channelPlan .difference chState #[rec ch301 3 10, rec ch301 7 11] #[]
  none { pts := 2, invalidated := none }))) r0 (.chPerform 0)
#guard posted.2.refinesB posted.1.store
#guard (posted.1.store.channels.message 301 7).isSome

-- The too-long answer's top is 5: M3 deletes post 7, the host keeps it.
def tooLong := step (withChEffect posted.1 (.commit ⟨1⟩ (channelPlan .tooLong (some { pts := 2, invalidated := none })
  #[rec ch301 5 12] #[] (some (some 5)) { pts := 9, invalidated := some 9 }))) posted.2 (.chPerform 0)
#guard tooLong.2.refinesB tooLong.1.store
#guard tooLong.2.kept == [(301, 7)]
#guard tooLong.1.store.channels.message 301 7 == none
#guard ((tooLong.2.channel 301).dates.lookup 7).isSome
-- Its history is the proved write's (`tooLongStoreAll`, C4b.3a): the answer's post stored, what was stored unverified.
#guard (tooLong.2.channel 301).history == (tooLongStoreAll mainOnly (posted.2.channel 301).history [5] 1).raised
#guard (tooLong.2.channel 301).history.stored.contains 5 && (tooLong.2.channel 301).history.unverified == [3, 7]

-- The same post delivered in order afterwards: M3 stores it again, and it leaves `kept`.
def redelivered := step (withChEffect tooLong.1 (.commit ⟨2⟩ (channelPlan .difference (some { pts := 9, invalidated := some 9 })
  #[rec ch301 7 11] #[] none { pts := 10, invalidated := some 9 }))) tooLong.2 (.chPerform 0)
#guard redelivered.2.refinesB redelivered.1.store
#guard redelivered.2.kept == []
#guard (redelivered.1.store.channels.message 301 7).isSome

-- The server deletes the kept post: it leaves both stores.
def deleted := step (withChEffect tooLong.1 (.commit ⟨2⟩ (channelPlan .difference (some { pts := 9, invalidated := some 9 })
  #[] #[upd (.delete #[7])] none { pts := 10, invalidated := some 9 }))) tooLong.2 (.chPerform 0)
#guard deleted.2.refinesB deleted.1.store
#guard deleted.2.kept == []
#guard (deleted.2.channel 301).dates.lookup 7 == none

/-! ### An account reset past its answer keeps every message and post -/

-- The store's pts (5, the account difference's) past the answer's 3; the answer's tops: 201's is 3, and 301's dialog is
-- at pts 1, behind the channel's stored 2.
def topOf (peer : PeerId) (id date : Nat) : ResetTop := { peer, top := some id, message := some { peer, date, editDate := none } }

def both : World × RStore :=
  ({ committed.1 with store := { committed.1.store with channels := posted.1.store.channels } },
   { committed.2 with channels := posted.2.channels, channelStates := posted.2.channelStates })
#guard both.2.refinesB both.1.store

def pastReset := step { both.1 with
    accountResetAnswers := [(⟨5⟩, 3, [topOf u201 3 10])],
    chan := { both.1.chan with resetDialogs := [(⟨5⟩, [(301, 1, topOf ch301 3 10)])] } }
  both.2 (.commitAccountReset 0)
#guard pastReset.2.refinesB pastReset.1.store
#guard pastReset.1.store.messages.length == 3
#guard (pastReset.1.store.channels.message 301 7).isSome
#guard pastReset.2.kept == []

-- A chat the past answer's page leaves out: holed whole with no anchor, as the host's write (`writeResetChat`'s
-- `.unlisted`). Anchored at its newest stored id, as this store had it until C4b.3b, the next delivery cleared the hole
-- over server messages it never stored (G failed on seed 1749 of `oneOvertake small`, 1000 steps).
def pastUnlisted := step { both.1 with
    accountResetAnswers := [(⟨5⟩, 3, [{ topOf u201 9 10 with listed := false }])] } both.2 (.commitAccountReset 0)
#guard pastUnlisted.2.refinesB pastUnlisted.1.store
#guard (pastUnlisted.2.chat u201).history.stored == (both.2.chat u201).history.stored
#guard (pastUnlisted.2.chat u201).history.synced == none
#guard (pastUnlisted.2.chat u201).history.inHole 9
#guard let next := (pastUnlisted.2.chat u201).deliverHistory pastUnlisted.2.spacesOf [12]
  next.history.inHole 9 && next.history.synced == some 12

/-! ### A first launch over a fresh login -/

def freshWorld : World := World.fresh Shape.small 1700000000 limits {} none
def launchedFresh := step { freshWorld with
    firstLaunchAnswers := [(⟨0⟩, { pts := 4, qts := 0, date := 0, seq := 0 }, [topOf u201 3 10])],
    chan := { freshWorld.chan with resetDialogs := [(⟨0⟩, [(301, 2, topOf ch301 5 12)])] } }
  (RStore.ofStore freshWorld.store) (.commitFirstLaunch 0)
#guard launchedFresh.2.refinesB launchedFresh.1.store
#guard (launchedFresh.2.chat u201).history.synced == some 3
#guard (launchedFresh.2.chat u201).history.holes == [(1, 2)]

/-! ### Seeded sessions from a fresh login: the first launch's write, and the finer store refining M3's after every
step -/

def freshRuns : List SyncRunState := (List.range 10).map fun i =>
  let main := World.fresh Shape.small 1700000000 limits {} none 50
  SyncRunState.run 3 false 300 { world := { main, rstore := RStore.ofStore main.store }, rng := { state := (i + 1).toUInt64 } }

#guard freshRuns.all (·.refined)
#guard (freshRuns.foldl (fun n r => n + r.writes.getD 6 0) 0) > 0

/-! ### Branches no session draws: an account id under two chats, an edit naming another chat, a channel named twice by
one reset's dialogs. M3 keys a message by its account-wide id, so the finer store follows it there. -/

-- Id 3, stored in 201's chat, arrives again naming 202: M3 replaces it, and the finer store moves its dates.
def moved := step { committed.1 with effects := [.commit ⟨3⟩ (accountPlan .unguarded #[rec u202 3 30] #[] 6)] }
  committed.2 (.perform 0)
#guard moved.2.refinesB moved.1.store
#guard (moved.2.chat u201).dates.lookup 3 == none && ((moved.2.chat u202).dates.lookup 3).isSome

-- An edit of id 5 naming 202's chat.
def editedElsewhere := step { committed.1 with effects := [.commit ⟨3⟩ (accountPlan .unguarded #[]
    #[upd (.edit { rec u202 5 12 with editDate := some 31 })] 6)] }
  committed.2 (.perform 0)
#guard editedElsewhere.2.refinesB editedElsewhere.1.store
#guard (editedElsewhere.2.chat u201).dates.lookup 5 == none

-- One reset's dialogs naming channel 301 twice, at its answer and then behind it.
def twice := step { both.1 with
    accountResetAnswers := [(⟨6⟩, 5, [topOf u201 5 12])],
    chan := { both.1.chan with resetDialogs := [(⟨6⟩, [(301, 2, topOf ch301 3 10), (301, 4, topOf ch301 3 10)])] } }
  both.2 (.commitAccountReset 0)
#guard twice.2.refinesB twice.1.store
#guard twice.2.kept == [(301, 7)]

-- Every dated id lies in its chat's history (`storedB`), in each case above.
#guard [committed, updated, posted, tooLong, redelivered, deleted, both, pastReset, launchedFresh, moved, twice].all
  (·.2.storedB)

/-! ### G of one chat's history (`RStore.gChatB`, C4b.3a) -/

def deleted3 : LogEntry := { pts := 5, ptsCount := 1, event := .delete (.user 201) #[3] }

-- A stored id the server has, under no hole: G holds.
#guard RStore.gChatB { stored := [3], holes := [], synced := some 3 } [3] [] [] 4
-- The server deleted it above the stored pts: the store has not heard yet, G holds.
#guard RStore.gChatB { stored := [3], holes := [], synced := some 3 } [] [] [deleted3] 4
-- At that pts the store should have: G fails, unless the id is under a hole, unverified or a history-clear top.
#guard !RStore.gChatB { stored := [3], holes := [], synced := some 3 } [] [] [deleted3] 5
#guard RStore.gChatB { stored := [3], holes := [(1, 3)], synced := some 3 } [] [] [deleted3] 5
#guard RStore.gChatB { stored := [3], holes := [], unverified := [3], synced := some 3 } [] [] [deleted3] 5
#guard RStore.gChatB { stored := [3], holes := [], synced := some 3 } [] [3] [deleted3] 5
-- A server id below a stored one is stored or under a hole; one above every stored id is not owed yet.
#guard !RStore.gChatB { stored := [3], holes := [], synced := some 3 } [2, 3] [] [] 4
#guard RStore.gChatB { stored := [3], holes := [(1, 2)], synced := some 3 } [2, 3] [] [] 4
#guard RStore.gChatB { stored := [3], holes := [], synced := some 3 } [3, 4] [] [] 4

end Model.Tests.RStoreTests

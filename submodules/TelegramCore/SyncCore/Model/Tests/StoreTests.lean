import Model.Store

/-! The store model's commit: content in order, the guard, events. A failing `#guard` fails the build of
`ModelLeanTests`. -/

open SyncCore SyncCore.Account Model

namespace Model.Tests.StoreTests

def s10 : AccountState := { pts := 10, qts := 0, date := 100, seq := 1 }
def s9 : AccountState := { s10 with pts := 9 }
def s12 : AccountState := { s10 with pts := 12 }
def r (id : Nat) (editDate : Option Nat := none) : MessageRecord Unit :=
  { key := { peer := .user ⟨201⟩, id }, date := 100 + id, editDate, content := () }
def upd (kind : UpdateKind Unit) : UpdateRecord Unit := { span := none, kind, content := () }
def store10 : Store := { state := some s10, messages := [(1, StoredMessage.ofRecord (r 1))] }
def mk (guard : StateGuard) (messages : Array (MessageRecord Unit)) (updates : Array (UpdateRecord Unit))
    (state : Option AccountState) : WritePlan Unit :=
  { origin := .difference, guard, sources := #[], merges := #[], messages, updates, updatesDate := none, state }

-- commitAppliesInOrder
def plan : WritePlan Unit := mk (.state s10) #[r 2] #[upd (.edit (r 1 (some 150))), upd (.delete #[2])] (some s12)
def committed := store10.commit plan
#guard committed.store.message 1 == some (StoredMessage.ofRecord (r 1 (some 150)))
#guard committed.store.message 2 == none && committed.store.state == some s12
#guard committed.result == .applied (some ()) false

-- editOfAnAbsentMessageStoresNothing
#guard (store10.apply (mk .unguarded #[] #[upd (.edit (r 5))] none)).message 5 == none

-- guardRejects
#guard store10.commit { plan with guard := .state s9 } == { store := store10, result := .rejected (some s10) }
#guard store10.commit { plan with guard := .noState } == { store := store10, result := .rejected (some s10) }
#guard (store10.commit { plan with guard := .unguarded }).result == .applied (some ()) false

-- emptyPlanHasNoEvents
#guard (store10.commit (mk (.state s10) #[] #[] (some s12))).result == .applied none false

/-! M8a: a first launch's store and the reset's page. -/

def fresh : Store := { state := none, messages := [] }
#guard FreshStore.b fresh && !FreshStore.b store10
def m (peer : PeerId) (date : Nat) : StoredMessage := { peer, date, editDate := none }
def chatA : PeerId := .user ⟨201⟩
def chatB : PeerId := .user ⟨202⟩
def chatC : PeerId := .user ⟨203⟩
-- The page lists A and B; C, left out, is under a hole up to its top (7), whatever is stored.
def page : List ResetTop :=
  [{ peer := chatA, top := some 9, message := some (m chatA 109) },
   { peer := chatB, top := some 8, message := some (m chatB 108) },
   { peer := chatC, top := some 7, message := some (m chatC 107), listed := false }]
def firstLaunched := fresh.firstLaunchTo page s12
#guard firstLaunched.state == some s12
#guard firstLaunched.message 9 == some (m chatA 109) && firstLaunched.message 8 == some (m chatB 108)
#guard firstLaunched.message 7 == none
#guard firstLaunched.inHole chatA 8 && !firstLaunched.inHole chatA 9 && !firstLaunched.inHole chatA 10
#guard firstLaunched.inHole chatC 7 && !firstLaunched.inHole chatC 8
-- A chat left out keeps what it stores, and its hole covers its newest stored id even above its top.
def storedC : Store := { state := some s10, messages := [(12, m chatC 112)] }
def resetC := storedC.resetTo [{ peer := chatC, top := some 7, message := some (m chatC 107), listed := false }] 20
#guard resetC.message 12 == some (m chatC 112) && resetC.inHole chatC 12 && !resetC.inHole chatC 13
#guard resetC.state == some { s10 with pts := 20 }
-- The account reset keeps qts, date and seq; a first launch installs all four.
#guard (fresh.resetTo page 12).state == none
-- A channel the store has no state for gets its top, a hole below it and the dialog's pts.
def channelFirst := ({} : ChannelStore).resetChannel 301 40 (some 5) (some (m (.channel ⟨301⟩) 105))
#guard channelFirst.state 301 == some { pts := 40, invalidated := none }
#guard channelFirst.message 301 5 == some (m (.channel ⟨301⟩) 105) && channelFirst.inHole 301 4 && !channelFirst.inHole 301 5
#guard (({} : ChannelStore).resetUnlisted 302 (some 6)).inHole 302 6 && (({} : ChannelStore).resetUnlisted 302 (some 6)).state 302 == none

end Model.Tests.StoreTests

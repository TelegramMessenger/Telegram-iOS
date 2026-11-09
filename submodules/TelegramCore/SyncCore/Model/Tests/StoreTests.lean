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

end Model.Tests.StoreTests

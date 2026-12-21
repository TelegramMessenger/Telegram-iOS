import Model.Store
import SyncCore.Channels.Step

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
def noTouch : Nat → Nat → Nat → Bool := fun _ _ _ => false
def channelFirst := ({} : ChannelStore).resetChannel 301 40 (some 5) (some (m (.channel ⟨301⟩) 105)) noTouch
#guard channelFirst.state 301 == some { pts := 40, invalidated := none }
#guard channelFirst.message 301 5 == some (m (.channel ⟨301⟩) 105) && channelFirst.inHole 301 4 && !channelFirst.inHole 301 5
#guard (({} : ChannelStore).resetUnlisted 302 (some 6)).inHole 302 6 && (({} : ChannelStore).resetUnlisted 302 (some 6)).state 302 == none
-- Phase C2 (the core path's host): a channel past its answer's pts keeps its state and everything it stores, its top
-- stored and holed below (above it too when it stores a post above it); one at the answer's pts gets its top and a hole
-- below it, its state unchanged (a post above the top deleted: this store is coarser than the host's); a past channel's
-- top touched since the answer is left as stored.
def channelAt (pts : Nat) : ChannelStore :=
  { states := [(303, { pts, invalidated := none })], messages := [((303, 3), m (.channel ⟨303⟩) 103), ((303, 9), m (.channel ⟨303⟩) 109)] }
def past := (channelAt 50).resetChannel 303 40 (some 5) (some (m (.channel ⟨303⟩) 105)) noTouch
#guard past.state 303 == some { pts := 50, invalidated := none }
#guard past.message 303 9 == some (m (.channel ⟨303⟩) 109) && past.message 303 5 == some (m (.channel ⟨303⟩) 105)
#guard past.inHole 303 9 && !past.inHole 303 10
def pastTouched := (channelAt 50).resetChannel 303 40 (some 5) (some (m (.channel ⟨303⟩) 105)) (fun lo hi id => lo < 45 && 45 ≤ hi && id == 5)
#guard pastTouched.message 303 5 == none
def atAnswer := (channelAt 40).resetChannel 303 40 (some 5) (some (m (.channel ⟨303⟩) 105)) noTouch
#guard atAnswer.state 303 == some { pts := 40, invalidated := none }
#guard atAnswer.message 303 9 == none && atAnswer.message 303 5 == some (m (.channel ⟨303⟩) 105) && atAnswer.inHole 303 4 && !atAnswer.inHole 303 5
def stateless := ({ messages := [((304, 2), m (.channel ⟨304⟩) 102)] } : ChannelStore).resetChannel 304 40 (some 5) (some (m (.channel ⟨304⟩) 105)) noTouch
#guard stateless.state 304 == some { pts := 40, invalidated := some 40 }
-- An account reset past its answer: the stored pts kept, a listed chat's top stored and nothing above it deleted, under a
-- hole up to its newest stored id.
def pastStore : Store := { state := some s10, messages := [(12, m chatA 112)] }
def pastReset := pastStore.accountResetWrite [{ peer := chatA, top := some 7, message := some (m chatA 107) }] 5
#guard pastReset.state == some s10
#guard pastReset.message 12 == some (m chatA 112) && pastReset.message 7 == some (m chatA 107)
#guard pastReset.inHole chatA 12 && !pastReset.inHole chatA 13
-- The channel machine's own writes (phase C2's M3, M4): a too-long answer and a getPeerDialogs reset hole every id below
-- the dialog's top and delete the posts above it (the host keeps them under `invalidatedPts`, its hole from the anchor:
-- this store stays coarser, the owner's decision of 2026-12-01, C3's finer store keeps them); a reset at the stored pts
-- writes too (the machine commits every dialog answer).
def cr (id : Nat) : MessageRecord Unit := { key := { peer := .channel ⟨303⟩, id }, date := 100 + id, editDate := none, content := () }
def tooLongWrite := (channelAt 40).apply (Channels.tooLongPlan ⟨303⟩ (some { pts := 40, invalidated := none }) 45 (some 5) #[cr 5] ())
#guard tooLongWrite.state 303 == some { pts := 45, invalidated := some 45 }
#guard tooLongWrite.message 303 9 == none && (tooLongWrite.message 303 5).isSome && tooLongWrite.message 303 3 == some (m (.channel ⟨303⟩) 103)
#guard tooLongWrite.inHole 303 1 && tooLongWrite.inHole 303 4 && !tooLongWrite.inHole 303 5
def resetAtStored := (channelAt 40).commit (Channels.resetPlan ⟨303⟩ (some { pts := 40, invalidated := none }) 40 (some 5) #[cr 5] ())
#guard resetAtStored.2 == .applied
#guard resetAtStored.1.state 303 == some { pts := 40, invalidated := some 40 }
#guard (resetAtStored.1.message 303 5).isSome && resetAtStored.1.message 303 9 == none && resetAtStored.1.inHole 303 4

end Model.Tests.StoreTests

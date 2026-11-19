import Model.World
import SyncCore.ChatList.Step

/-!
The chat list's world (M4 plan decisions 7 and 8), composed beside the M3 world rather than inside it. The server's
chat list is a list of dialogs, each a peer and its key (`HoleIndex`: its top's date and id, then the peer); a dialog
moves to the top when a message arrives in it, and from then on the message domain lists it (the store has its message):
the chat list's part is the dialogs no message has brought. The store's part is the root list's holes and the dialogs it
includes; one root list (the archive is the same machinery under another folder). A page is the highest dialog below its
hole (the model's page size 1: the page size decides nothing), and its hole is replaced by that dialog's key, or removed
when nothing is below it.

The chat-list machine (`SyncCore.ChatList`) runs with the app's core: launched and killed with it. Its steps change only
this world; the M3 world's steps change it only at a kill, a launch and the account reset's commit, which rebuilds the
holes (`resetHoles`). So every M3 theorem holds of the combined world's M3 part as it is, and the chat list's are about
this part (`Proofs/ChatList/`).
-/

namespace Model

open SyncCore

/-- The top of the list: a hole there covers every dialog (`ChatListIndex.absoluteUpperBound`). No dialog has this key:
every dialog's date is positive (`CReachable.initial`; a moved dialog's is `nextDate`, above them). -/
def ChatList.topIndex : ChatList.HoleIndex := { timestamp := 0, messageId := 0, peer := 0 }

/-- A dialog key below the hole: everything is below the top; else the hole is above it. -/
def _root_.SyncCore.ChatList.HoleIndex.covers (h k : ChatList.HoleIndex) : Bool := h == ChatList.topIndex || h.above k

structure ClDialog where
  peer : Nat
  key : ChatList.HoleIndex
  deriving DecidableEq, Repr, Inhabited

/-- The store's chat list: the root's holes, the dialogs pages included, and the dialogs the message domain lists (a
message arrived in them: the store has it), by peer. -/
structure ChatListStore where
  holes : List ChatList.HoleIndex := [ChatList.topIndex]
  included : List Nat := []
  listed : List Nat := []
  deriving DecidableEq, Repr, Inhabited

/-- A page: the highest dialog below its hole, if any. -/
abbrev Page := Option ClDialog

structure ChatListWorld where
  /-- The server's dialogs, distinct peers and keys. -/
  dialogs : List ClDialog
  /-- The next date a moved dialog's top gets: above every key so far. -/
  nextDate : Nat
  store : ChatListStore := {}
  core : Option ChatList.State := none
  /-- The machine runs at content `Token`: a page's content is its request's token, which its commit carries back, as
  the host's plan carries the answer's content (`Plan.content`). -/
  effects : List (ChatList.Effect Token) := []
  requests : List (Token × ChatList.Hole) := []
  /-- Answered pages, by the request's token, with the hole they answer, until their commit writes or drops them. -/
  answered : List (Token × ChatList.Hole × Page) := []
  inbox : List (ChatList.Input Token) := []
  timers : List Token := []
  /-- A view shows the root list at its top (`ManagedChatListHoles`' entries follow it). -/
  viewing : Bool := false
  /-- The root list's pinned chats, in pin order (M8b): dialogs the server lists first on the top's page, whatever
  their keys, and never on a later page (`Server.chatListPage`). -/
  pinned : List Nat := []
  deriving DecidableEq, Repr, Inhabited

def ChatListWorld.root (h : ChatList.HoleIndex) : ChatList.Hole := { folder := 0, index := h }

/-- The highest of the dialogs `p` keeps. -/
def highestDialog (p : ClDialog → Bool) : List ClDialog → Option ClDialog
  | [] => none
  | d :: rest =>
    match highestDialog p rest with
    | some r => if p d && d.key.above r.key then some d else some r
    | none => if p d then some d else none

/-- The server's page for hole `h`: the highest dialog below it that is not pinned (the pinned ones come with the
top's page, `ChatListStore.writePinned`). -/
def ChatListWorld.pageOf (w : ChatListWorld) (h : ChatList.HoleIndex) : Page :=
  highestDialog (fun d => h.covers d.key && !w.pinned.contains d.peer) w.dialogs

/-- A page's write over hole `h`: its dialog included and the hole moved down to its key; an empty page closes it. -/
def ChatListStore.write (s : ChatListStore) (h : ChatList.HoleIndex) (page : Page) : ChatListStore :=
  match page with
  | some d => { s with holes := s.holes.erase h ++ [d.key], included := s.included ++ [d.peer] }
  | none => { s with holes := s.holes.erase h }

/-- The write of a page with the pinned chats it carries: the top's page lists every pinned chat first (M8b). -/
def ChatListStore.writePinned (s : ChatListStore) (h : ChatList.HoleIndex) (page : Page) (pinned : List Nat) :
    ChatListStore :=
  let written := s.write h page
  if h == ChatList.topIndex then
    { written with included := pinned.filter (fun p => !written.included.contains p) ++ written.included }
  else written

/-- The core takes `input`; its effects join the ones not yet performed. -/
def ChatListWorld.feed (w : ChatListWorld) (input : ChatList.Input Token) : ChatListWorld :=
  match w.core with
  | some core =>
    let stepped := core.step input
    { w with core := some stepped.state, effects := w.effects ++ stepped.effects.toList }
  | none => w

/-- The host performs an effect: a request goes out, a commit runs guarded by its hole (a page's content names its
answer, which must be the plan's hole's; the model's server never answers `dialogsNotModified`, the only plan without
content, so such a plan writes nothing here), a timer starts, a cancelled request is forgotten. -/
def ChatListWorld.performEffect (w : ChatListWorld) : ChatList.Effect Token → ChatListWorld
  | .send token hole => { w with requests := w.requests ++ [(token, hole)] }
  | .commit token plan =>
    match plan.content with
    | some t =>
      let answered := w.answered.filter (·.1 != t)
      match w.answered.find? (·.1 == t) with
      | some (_, hole, page) =>
        if hole == plan.hole && w.store.holes.contains plan.hole.index then
          { w with store := w.store.writePinned plan.hole.index page w.pinned, answered,
                   inbox := w.inbox ++ [.committed token .applied] }
        else { w with answered, inbox := w.inbox ++ [.committed token .holeGone] }
      | none => { w with answered, inbox := w.inbox ++ [.committed token .holeGone] }
    | none => { w with inbox := w.inbox ++ [.committed token .holeGone] }
  | .startTimer token _ => { w with timers := w.timers ++ [token] }
  | .cancel token =>
    { w with requests := w.requests.filter (·.1 != token), answered := w.answered.filter (·.1 != token),
             inbox := w.inbox.filter fun i => match i with
               | .answered t _ => t != token
               | _ => true }

/-- The highest hole the store has (the view's first entry). -/
def ChatListWorld.firstHole (w : ChatListWorld) : Option ChatList.HoleIndex := w.store.holes.head?

/-- A wanted hole the store no longer has (the view moved on). -/
def ChatListWorld.staleWant (w : ChatListWorld) : Option ChatList.Hole :=
  w.core.bind fun core => core.wanted.find? fun h => !w.store.holes.contains h.index

def ChatListWorld.killed (w : ChatListWorld) : ChatListWorld :=
  { w with core := none, effects := [], requests := [], answered := [], inbox := [], timers := [] }

def ChatListWorld.launched (w : ChatListWorld) : ChatListWorld := { w with core := some ChatList.initial }

/-- The account reset's write rebuilt the chat list: every hole goes, one at the top replaces them, nothing is included
by a page any more (`_internal_resetAccountState`; the model's reset page is this hole's first fill). What the message
domain lists stays: its messages stay. -/
def ChatListWorld.resetHoles (w : ChatListWorld) : ChatListWorld :=
  { w with store := { w.store with holes := [ChatList.topIndex], included := [] } }

/-- ClDialog `peer` gets a message: its key moves above every other, and the message domain lists it. -/
def ClDialog.movedTo (d : ClDialog) (date : Nat) : ClDialog := { d with key := { timestamp := date, messageId := 0, peer := d.peer } }

def ChatListWorld.moved (w : ChatListWorld) (peer : Nat) : ChatListWorld :=
  { w with dialogs := w.dialogs.map (fun d => if d.peer == peer then d.movedTo w.nextDate else d),
           nextDate := w.nextDate + 1,
           store := { w.store with listed := w.store.listed ++ [peer] } }

inductive ClChoice where
  | perform (i : Nat)
  | answer (i : Nat)
  | fail (i : Nat)
  | deliver (i : Nat)
  | fire (i : Nat)
  /-- The host feeds the view's first hole, or drops a want the view no longer shows. -/
  | want
  | unwant
  /-- The environment: a view opens or closes the list; a message moves a dialog to the top. -/
  | viewOn
  | viewOff
  | move (peer : Nat)
  deriving DecidableEq, Repr, Inhabited

def ClChoice.quiescent : ClChoice → Bool
  | .perform _ | .answer _ | .deliver _ | .fire _ | .want | .unwant => true
  | .fail _ | .viewOn | .viewOff | .move _ => false

def ChatListWorld.next (w : ChatListWorld) : ClChoice → Option ChatListWorld
  | .perform i => w.effects[i]?.map fun effect => { w with effects := w.effects.eraseIdx i }.performEffect effect
  | .answer i => w.requests[i]?.map fun request =>
    { w with requests := w.requests.eraseIdx i,
             answered := w.answered ++ [(request.1, request.2, w.pageOf request.2.index)],
             inbox := w.inbox ++ [.answered request.1 (.page request.1)] }
  | .fail i => w.requests[i]?.map fun request =>
    { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered request.1 (.failed .transient)] }
  | .deliver i =>
    if w.core.isSome then w.inbox[i]?.map fun input => { w with inbox := w.inbox.eraseIdx i }.feed input
    else none
  | .fire i => w.timers[i]?.map fun token =>
    { w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired token] }
  | .want =>
    match w.core, w.firstHole with
    | some core, some h =>
      if w.viewing && !core.wanted.contains (ChatListWorld.root h) then some (w.feed (.wanted (ChatListWorld.root h)))
      else none
    | _, _ => none
  | .unwant => w.staleWant.map fun h => w.feed (.unwanted h)
  | .viewOn => if w.viewing then none else some { w with viewing := true }
  | .viewOff => if w.viewing then some { w with viewing := false } else none
  | .move peer => if w.dialogs.any (·.peer == peer) then some (w.moved peer) else none

/-- The combined world: the M3 world and the chat list's. -/
structure CWorld where
  main : World
  cl : ChatListWorld
  deriving Repr, Inhabited

inductive CChoice where
  | main (c : Choice)
  | cl (c : ClChoice)
  deriving DecidableEq, Repr, Inhabited

def CChoice.quiescent : CChoice → Bool
  | .main c => c.quiescent
  | .cl c => c.quiescent

/-- The top hole's fill, as the chat-list machine's page would write it. -/
def ChatListWorld.fillTop (w : ChatListWorld) : ChatListWorld :=
  match w.firstHole with
  | some h => { w with store := w.store.writePinned h (w.pageOf h) w.pinned }
  | none => w

def ChatListWorld.fillTopTimes (w : ChatListWorld) : Nat → ChatListWorld
  | 0 => w
  | n + 1 => (w.fillTopTimes n).fillTop

/-- The top hole closed when no dialog is below it, as its fill would close it: a page that holds every chat is the
whole list (`getDialogs` answers `dialogs`, not `dialogsSlice`), and the host leaves no hole below it. -/
def ChatListWorld.closeIfComplete (w : ChatListWorld) : ChatListWorld :=
  match w.firstHole with
  | some h => if (w.pageOf h).isNone then w.fillTop else w
  | none => w

/-- The account reset's write of the chat list with its first page (M8a): the holes rebuilt (`resetHoles`), then the
pinned chats (the top's fill writes them, M8b) and the page's `page` other dialogs, most recent first, included and
the hole below them, as that many fills of the top hole leave it; no hole when the page holds every chat (`closeIfComplete`; with exactly `page` chats the fills leave one that
covers nothing, which the host's complete answer does not: `ResetWriteDifferentialTests`). -/
def ChatListWorld.resetToPage (w : ChatListWorld) (page : Nat) : ChatListWorld :=
  (w.resetHoles.fillTopTimes page).closeIfComplete

/-- What an M3 step does to the chat list: a kill takes its machine with the app's, a launch starts it once the store
has a state, a first launch's commit starts it (M8a); an account reset's commit and a first launch's rebuild the holes
with the page. `main` is the M3 world before the step. -/
def ChatListWorld.afterMain (w : ChatListWorld) (main : World) : Choice → ChatListWorld
  | .kill => w.killed
  | .launch => if main.store.state.isSome then w.launched else w
  | .commitAccountReset i =>
    if (main.accountResetAnswers[i]?).isSome && main.store.state.isSome then w.resetToPage main.resetPage else w
  | .commitFirstLaunch i =>
    if (main.firstLaunchAnswers[i]?).isSome && main.store.state.isNone then (w.resetToPage main.resetPage).launched
    else w
  | _ => w

def CWorld.next (w : CWorld) : CChoice → Option CWorld
  | .main c => (w.main.next c).map fun main => { main, cl := w.cl.afterMain w.main c }
  | .cl c => (w.cl.next c).map fun cl => { w with cl }

inductive CStep : CWorld → CWorld → Prop
  | next (c : CChoice) : w.next c = some w' → CStep w w'

/-- A quiescent move of the combined world: an M3 quiescent step, or a chat-list one. -/
inductive CQuiescentStep : CWorld → CWorld → Prop
  | main (c : Choice) : c.quiescent = true → (w.main.chan.watches = [] ∨ c.isUnwatch = true) →
      w.next (.main c) = some w' → CQuiescentStep w w'
  | cl (c : ClChoice) : c.quiescent = true → w.next (.cl c) = some w' → CQuiescentStep w w'

/-- Distinct peers, and each key names its dialog's peer (so keys are distinct too). -/
def ClDialog.wellFormed (dialogs : List ClDialog) : Prop :=
  (dialogs.map (·.peer)).Nodup ∧ ∀ d ∈ dialogs, d.key.peer = d.peer

inductive CReachable : CWorld → Prop
  | initial (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (dialogs : List ClDialog) (nextDate : Nat) (pinned : List Nat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      ClDialog.wellFormed dialogs → (∀ d ∈ dialogs, 0 < d.key.timestamp ∧ d.key.timestamp < nextDate) →
      pinned.Nodup → (∀ p ∈ pinned, p ∈ dialogs.map (·.peer)) →
      CReachable { main := World.initial shape baseDate limits policy ptsTotalLimit, cl := { dialogs, nextDate, pinned } }
  /-- A fresh login (M8a): the M3 world's fresh base. -/
  | fresh (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (resetPage : Nat)
      (dialogs : List ClDialog) (nextDate : Nat) (pinned : List Nat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      ClDialog.wellFormed dialogs → (∀ d ∈ dialogs, 0 < d.key.timestamp ∧ d.key.timestamp < nextDate) →
      pinned.Nodup → (∀ p ∈ pinned, p ∈ dialogs.map (·.peer)) →
      CReachable { main := World.fresh shape baseDate limits policy ptsTotalLimit resetPage,
                   cl := { dialogs, nextDate, pinned } }
  | step : CReachable w → CStep w w' → CReachable w'

/-- A dialog the store lists: a page included it, or the message domain lists it. -/
def ChatListStore.lists (s : ChatListStore) (peer : Nat) : Bool := s.included.contains peer || s.listed.contains peer

/-- The chat list's agreement (spec 7, for the pages loaded): every dialog is listed, or below one of the store's
holes. -/
def ChatListCovered (w : ChatListWorld) : Prop :=
  ∀ d ∈ w.dialogs, w.store.lists d.peer = true ∨ ∃ h ∈ w.store.holes, h.covers d.key = true

/-- Synced for the chat list: no hole is left, so every dialog is listed. -/
def ChatListSynced (w : ChatListWorld) : Prop :=
  w.store.holes = [] ∧ ∀ d ∈ w.dialogs, w.store.lists d.peer = true

def ChatListCovered.b (w : ChatListWorld) : Bool :=
  w.dialogs.all fun d => w.store.lists d.peer || w.store.holes.any fun h => h.covers d.key

end Model

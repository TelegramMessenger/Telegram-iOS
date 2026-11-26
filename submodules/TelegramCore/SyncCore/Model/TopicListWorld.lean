import Model.World
import SyncCore.TopicList.Step

/-!
The topic lists' world (M5c plan decision 2), composed beside the M3 world as the chat list's is (M4). The server keeps,
for several peers, their topics: a thread, its key (`TopicIndex`: its top's date and id, then the thread) and its read
id. A topic can be created, get a message (its key moves above every other), be read elsewhere, or be deleted. The
message domain stores a topic a message brings (a creation, a move) and raises a stored topic's read id as the update
arrives; nothing but a topic list's page removes a deleted topic. The store keeps a boundary per peer (from the top, at a
key, or complete) and the topics. A page is the highest topic of its peer below its boundary (the model's page size 1:
the page size decides nothing), with the stored topics inside its span it leaves out; a confirmation answers which of
them the server has deleted (`forumTopicDeleted`: a thread it deleted, not one it never had); a commit, guarded by the boundary, merges the page's topic (read id never lowered), removes
the confirmed ones and moves the boundary to the page's key, or completes the list when nothing is below.

The topic lists' machine (`SyncCore.TopicList`) runs with the app's core: launched and killed with it. Its steps change
only this world; the M3 world's steps change it only at a kill, a launch and the account reset's commit, which sets every
boundary back to the top and wipes the topics (`_internal_resetAccountState`; the host keeps the topics of a forum at or
past its answer's pts and refetches them in the background, holding more than the model). So every M3 theorem holds of the combined
world's M3 part as it is, and the topic lists' are about this part (`Proofs/TopicList/`).
-/

namespace Model

open SyncCore

structure TlTopic where
  peer : Nat
  thread : Nat
  key : TopicList.TopicIndex
  readId : Nat
  deriving DecidableEq, Repr, Inhabited

/-- A peer's stored boundary: none yet (its list is asked from the top), at a key (asked below it), or complete. -/
inductive TlBoundary where
  | top
  | at (key : TopicList.TopicIndex)
  | complete
  deriving DecidableEq, Repr, Inhabited

/-- A key the boundary has still to ask for. -/
def TlBoundary.covers : TlBoundary → TopicList.TopicIndex → Bool
  | .top, _ => true
  | .at b, k => b.above k
  | .complete, _ => false

/-- The boundary's hole, for `peer` (none: the list is complete). -/
def TlBoundary.hole (peer : Nat) : TlBoundary → Option TopicList.Hole
  | .top => some { peer, index := none }
  | .at k => some { peer, index := some k }
  | .complete => none

/-- The boundary a hole was asked from. -/
def _root_.SyncCore.TopicList.Hole.boundary (h : TopicList.Hole) : TlBoundary :=
  match h.index with
  | some k => .at k
  | none => .top

structure TopicListStore where
  /-- Each peer's boundary, by peer; a peer absent here is asked from the top. -/
  boundaries : List (Nat × TlBoundary) := []
  topics : List TlTopic := []
  deriving DecidableEq, Repr, Inhabited

def TopicListStore.boundaryOf (s : TopicListStore) (peer : Nat) : TlBoundary :=
  ((s.boundaries.find? (·.1 == peer)).map (·.2)).getD .top

def TopicListStore.setBoundary (s : TopicListStore) (peer : Nat) (b : TlBoundary) : TopicListStore :=
  { s with boundaries := (peer, b) :: s.boundaries.filter (·.1 != peer) }

def TopicListStore.find (s : TopicListStore) (peer thread : Nat) : Option TlTopic :=
  s.topics.find? fun t => t.peer == peer && t.thread == thread

/-- `t` stored: a stored record of its thread takes its key and keeps the higher read id; else it is added. -/
def TopicListStore.merge (s : TopicListStore) (t : TlTopic) : TopicListStore :=
  match s.find t.peer t.thread with
  | some old =>
    { s with topics := s.topics.map fun u =>
        if u.peer == t.peer && u.thread == t.thread then { t with readId := max old.readId t.readId } else u }
  | none => { s with topics := s.topics ++ [t] }

/-- The topics of `peer` in `threads` removed. -/
def TopicListStore.remove (s : TopicListStore) (peer : Nat) (threads : List Nat) : TopicListStore :=
  { s with topics := s.topics.filter fun t => !(t.peer == peer && threads.contains t.thread) }

/-- A page: the highest topic of its peer below its boundary, if any. -/
abbrev TlPage := Option TlTopic

/-- The highest of the topics `p` keeps. -/
def highestTopic (p : TlTopic → Bool) : List TlTopic → Option TlTopic
  | [] => none
  | t :: rest =>
    match highestTopic p rest with
    | some r => if p t && t.key.above r.key then some t else some r
    | none => if p t then some t else none

/-- A stored topic inside a page's span: below the hole's boundary and not below the page's topic, not the page's own
(an empty page's span runs to the bottom). -/
def tlInSpan (h : TopicList.Hole) (page : TlPage) (t : TlTopic) : Bool :=
  t.peer == h.peer && h.boundary.covers t.key && page.all (fun p => !p.key.above t.key && p.thread != t.thread)

/-- A page's write over hole `h`: the confirmed deletions removed, the page's topic merged, the boundary moved to its
key (an empty page completes the list). -/
def TopicListStore.write (s : TopicListStore) (h : TopicList.Hole) (page : TlPage) (removed : List Nat) :
    TopicListStore :=
  let s := s.remove h.peer removed
  match page with
  | some t => (s.merge t).setBoundary h.peer (.at t.key)
  | none => s.setBoundary h.peer .complete

structure TopicListWorld where
  /-- The server's topics, distinct (peer, thread) and keys. -/
  topics : List TlTopic
  /-- The threads the server has deleted, by peer: a deleted thread never comes back. -/
  deleted : List (Nat × Nat) := []
  /-- The next date a moved or created topic's top gets: above every key so far. -/
  nextDate : Nat
  store : TopicListStore := {}
  core : Option (TopicList.State Token) := none
  /-- The machine runs at content `Token`: a page's content is its request's token, which its commit carries back, as
  the host's plan carries the answer's content (`Plan.content`). -/
  effects : List (TopicList.Effect Token) := []
  requests : List (Token × TopicList.Hole) := []
  confirms : List (Token × TopicList.Hole × List Nat) := []
  /-- Answered pages, by the request's token, with the hole they answer, until their commit writes or drops them. -/
  answered : List (Token × TopicList.Hole × TlPage) := []
  inbox : List (TopicList.Input Token) := []
  timers : List Token := []
  /-- The peers whose topic list a view shows. -/
  viewing : List Nat := []
  deriving DecidableEq, Repr, Inhabited

/-- The server's page for hole `h`. -/
def TopicListWorld.pageOf (w : TopicListWorld) (h : TopicList.Hole) : TlPage :=
  highestTopic (fun t => t.peer == h.peer && h.boundary.covers t.key) w.topics

/-- The stored topics a page for `h` leaves out, read with the answer. -/
def TopicListWorld.leftOut (w : TopicListWorld) (h : TopicList.Hole) (page : TlPage) : List Nat :=
  (w.store.topics.filter (tlInSpan h page)).map (·.thread)

def TopicListWorld.onServer (w : TopicListWorld) (peer thread : Nat) : Bool :=
  w.topics.any fun t => t.peer == peer && t.thread == thread

/-- The core takes `input`; its effects join the ones not yet performed. -/
def TopicListWorld.feed (w : TopicListWorld) (input : TopicList.Input Token) : TopicListWorld :=
  match w.core with
  | some core =>
    let stepped := core.step input
    { w with core := some stepped.state, effects := w.effects ++ stepped.effects.toList }
  | none => w

/-- The host performs an effect: a request or confirmation goes out, a commit runs guarded by its hole's boundary (a
page's content names its answer, which must be the plan's hole's), a timer starts, a cancelled request or confirmation
is forgotten. -/
def TopicListWorld.performEffect (w : TopicListWorld) : TopicList.Effect Token → TopicListWorld
  | .send token hole => { w with requests := w.requests ++ [(token, hole)] }
  | .confirm token hole ids => { w with confirms := w.confirms ++ [(token, hole, ids)] }
  | .commit token plan =>
    let answered := w.answered.filter (·.1 != plan.content)
    match w.answered.find? (·.1 == plan.content) with
    | some (_, hole, page) =>
      if hole == plan.hole && w.store.boundaryOf hole.peer == hole.boundary then
        { w with store := w.store.write hole page plan.removed, answered,
                 inbox := w.inbox ++ [.committed token .applied] }
      else { w with answered, inbox := w.inbox ++ [.committed token .boundaryMoved] }
    | none => { w with answered, inbox := w.inbox ++ [.committed token .boundaryMoved] }
  | .startTimer token _ => { w with timers := w.timers ++ [token] }
  | .cancel token =>
    { w with requests := w.requests.filter (·.1 != token), confirms := w.confirms.filter (·.1 != token),
             inbox := w.inbox.filter fun i => match i with
               | .answered t _ | .confirmed t _ _ | .confirmFailed t _ => t != token
               | _ => true }

/-- A peer's current hole while a view shows its list. -/
def TopicListWorld.holeOf (w : TopicListWorld) (peer : Nat) : Option TopicList.Hole :=
  (w.store.boundaryOf peer).hole peer

/-- A wanted hole the store no longer has (its peer's boundary moved on). -/
def TopicListWorld.staleWant (w : TopicListWorld) : Option TopicList.Hole :=
  w.core.bind fun core => core.wanted.find? fun h => w.holeOf h.peer != some h

def TopicListWorld.killed (w : TopicListWorld) : TopicListWorld :=
  { w with core := none, effects := [], requests := [], confirms := [], answered := [], inbox := [], timers := [] }

def TopicListWorld.launched (w : TopicListWorld) : TopicListWorld := { w with core := some TopicList.initial }

/-- The account reset's write: every boundary back to the top, the topics wiped (`_internal_resetAccountState` wipes
the thread infos of a forum it moves, keeps and refetches those of one at or past its answer's pts, and sets the
boundaries to nil). The answered pages go with it: the host's reset epoch, so a page answered
before the account reset finds no answer at its commit and writes nothing (`boundaryMoved`); a request answered after
the reset is asked from the reset's own hole. -/
def TopicListWorld.resetLists (w : TopicListWorld) : TopicListWorld :=
  { w with store := {}, answered := [] }

/-- The message domain stores `t` (a creation, a move): merged, its read id never lowered. -/
def TopicListWorld.brought (w : TopicListWorld) (t : TlTopic) : TopicListWorld :=
  { w with store := w.store.merge t }

inductive TlChoice where
  | perform (i : Nat)
  | answer (i : Nat)
  | fail (i : Nat)
  | answerConfirm (i : Nat)
  | failConfirm (i : Nat)
  | deliver (i : Nat)
  | fire (i : Nat)
  /-- The host feeds a viewed peer's hole, or drops a want the store no longer has. -/
  | want (peer : Nat)
  | unwant
  /-- The environment: a view opens or closes a peer's list; a topic is created, gets a message, is read elsewhere, or
  is deleted. -/
  | viewOn (peer : Nat)
  | viewOff (peer : Nat)
  | create (peer thread : Nat)
  | move (peer thread : Nat)
  | read (peer thread readId : Nat)
  | delete (peer thread : Nat)
  deriving DecidableEq, Repr, Inhabited

def TlChoice.quiescent : TlChoice → Bool
  | .perform _ | .answer _ | .answerConfirm _ | .deliver _ | .fire _ | .want _ | .unwant => true
  | .fail _ | .failConfirm _ | .viewOn _ | .viewOff _ | .create .. | .move .. | .read .. | .delete .. => false

def TopicListWorld.next (w : TopicListWorld) : TlChoice → Option TopicListWorld
  | .perform i => w.effects[i]?.map fun effect => { w with effects := w.effects.eraseIdx i }.performEffect effect
  | .answer i => w.requests[i]?.map fun request =>
    let page := w.pageOf request.2
    { w with requests := w.requests.eraseIdx i,
             answered := w.answered ++ [(request.1, request.2, page)],
             inbox := w.inbox ++ [.answered request.1 (.page request.1 (w.leftOut request.2 page))] }
  | .fail i => w.requests[i]?.map fun request =>
    { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered request.1 (.failed .transient)] }
  | .answerConfirm i => w.confirms[i]?.map fun c =>
    { w with confirms := w.confirms.eraseIdx i,
             inbox := w.inbox ++ [.confirmed c.1 c.2.1 (c.2.2.filter fun thread => w.deleted.contains (c.2.1.peer, thread))] }
  | .failConfirm i => w.confirms[i]?.map fun c =>
    { w with confirms := w.confirms.eraseIdx i, inbox := w.inbox ++ [.confirmFailed c.1 .transient] }
  | .deliver i =>
    if w.core.isSome then w.inbox[i]?.map fun input => { w with inbox := w.inbox.eraseIdx i }.feed input
    else none
  | .fire i => w.timers[i]?.map fun token =>
    { w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired token] }
  | .want peer =>
    match w.core, w.holeOf peer with
    | some core, some h =>
      if w.viewing.contains peer && !core.wanted.contains h then some (w.feed (.wanted h)) else none
    | _, _ => none
  | .unwant => w.staleWant.map fun h => w.feed (.unwanted h)
  | .viewOn peer => if w.viewing.contains peer then none else some { w with viewing := peer :: w.viewing }
  | .viewOff peer => if w.viewing.contains peer then some { w with viewing := w.viewing.erase peer } else none
  | .create peer thread =>
    if w.onServer peer thread || w.deleted.contains (peer, thread) then none
    else
      let t : TlTopic := { peer, thread, key := { timestamp := w.nextDate, messageId := 0, thread }, readId := 0 }
      some ({ w with topics := w.topics ++ [t], nextDate := w.nextDate + 1 }.brought t)
  | .move peer thread =>
    (w.topics.find? fun (t : TlTopic) => t.peer == peer && t.thread == thread).map fun (t : TlTopic) =>
      let moved : TlTopic := { t with key := { timestamp := w.nextDate, messageId := 0, thread } }
      let w' : TopicListWorld := { w with topics := w.topics.map (fun (u : TlTopic) =>
        if u.peer == peer && u.thread == thread then moved else u), nextDate := w.nextDate + 1 }
      w'.brought moved
  | .read peer thread readId =>
    (w.topics.find? fun (t : TlTopic) => t.peer == peer && t.thread == thread && t.readId < readId).map fun _ =>
      let w' : TopicListWorld := { w with topics := w.topics.map fun (u : TlTopic) =>
        if u.peer == peer && u.thread == thread then { u with readId } else u }
      match w'.store.find peer thread with
      | some s => w'.brought { s with readId }
      | none => w'
  | .delete peer thread =>
    if w.onServer peer thread then
      some { w with topics := w.topics.filter (fun t => !(t.peer == peer && t.thread == thread)),
                    deleted := w.deleted ++ [(peer, thread)] }
    else none

/-- The combined world: the M3 world and the topic lists'. -/
structure TWorld where
  main : World
  tl : TopicListWorld
  deriving Repr, Inhabited

inductive TChoice where
  | main (c : Choice)
  | tl (c : TlChoice)
  deriving DecidableEq, Repr, Inhabited

def TChoice.quiescent : TChoice → Bool
  | .main c => c.quiescent
  | .tl c => c.quiescent

/-- What an M3 step does to the topic lists: a kill and a launch take their machine with the app's; the account reset's
commit sets every boundary back and wipes the topics (the host keeps some, above). -/
def TopicListWorld.afterMain (w : TopicListWorld) (main : World) : Choice → TopicListWorld
  | .kill => w.killed
  | .launch => if main.store.state.isSome then w.launched else w
  | .commitAccountReset i =>
    if (main.accountResetAnswers[i]?).isSome && main.store.state.isSome then w.resetLists else w
  | .commitFirstLaunch i =>
    if (main.firstLaunchAnswers[i]?).isSome && main.store.state.isNone then w.resetLists.launched else w
  | _ => w

def TWorld.next (w : TWorld) : TChoice → Option TWorld
  | .main c => (w.main.next c).map fun main => { main, tl := w.tl.afterMain w.main c }
  | .tl c => (w.tl.next c).map fun tl => { w with tl }

inductive TStep : TWorld → TWorld → Prop
  | next (c : TChoice) : w.next c = some w' → TStep w w'

/-- A quiescent move of the combined world: an M3 quiescent step, or a topic-list one. -/
inductive TQuiescentStep : TWorld → TWorld → Prop
  | main (c : Choice) : c.quiescent = true → (w.main.chan.watches = [] ∨ c.isUnwatch = true) →
      w.next (.main c) = some w' → TQuiescentStep w w'
  | tl (c : TlChoice) : c.quiescent = true → w.next (.tl c) = some w' → TQuiescentStep w w'

/-- Distinct (peer, thread), each key naming its thread (so a peer's keys are distinct too). -/
def TlTopic.wellFormed (topics : List TlTopic) : Prop :=
  (topics.map fun t => (t.peer, t.thread)).Nodup ∧ ∀ t ∈ topics, t.key.thread = t.thread

inductive TReachable : TWorld → Prop
  | initial (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (topics : List TlTopic) (nextDate : Nat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      TlTopic.wellFormed topics → (∀ t ∈ topics, t.key.timestamp < nextDate) →
      TReachable { main := World.initial shape baseDate limits policy ptsTotalLimit, tl := { topics, nextDate } }
  /-- A fresh login (M8a): the M3 world's fresh base. -/
  | fresh (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (resetPage : Nat)
      (topics : List TlTopic) (nextDate : Nat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      TlTopic.wellFormed topics → (∀ t ∈ topics, t.key.timestamp < nextDate) →
      TReachable { main := World.fresh shape baseDate limits policy ptsTotalLimit resetPage, tl := { topics, nextDate } }
  | step : TReachable w → TStep w w' → TReachable w'

/-- A topic the store lists. -/
def TopicListStore.lists (s : TopicListStore) (peer thread : Nat) : Bool := (s.find peer thread).isSome

/-- The topic lists' agreement: every server topic is stored, or below its peer's boundary. -/
def TopicListCovered (w : TopicListWorld) : Prop :=
  ∀ t ∈ w.topics, w.store.lists t.peer t.thread = true ∨ (w.store.boundaryOf t.peer).covers t.key = true

/-- Synced for a peer: its list is complete, and every server topic of it is stored. -/
def TopicListSynced (w : TopicListWorld) (peer : Nat) : Prop :=
  w.store.boundaryOf peer = .complete ∧ ∀ t ∈ w.topics, t.peer = peer → w.store.lists t.peer t.thread = true

/-- No stored topic of a peer is one the server deleted. -/
def TopicListClean (w : TopicListWorld) (peer : Nat) : Prop :=
  ∀ t ∈ w.store.topics, t.peer = peer → w.onServer t.peer t.thread = true

def TopicListCovered.b (w : TopicListWorld) : Bool :=
  w.topics.all fun t => w.store.lists t.peer t.thread || (w.store.boundaryOf t.peer).covers t.key

end Model

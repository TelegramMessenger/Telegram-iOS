import Model.TopicListWorld
import Model.Run

/-! The topic lists' world (M5c Task 2): a view fills a peer's list page by page; a stored topic the server deleted is
removed by the page whose span holds it, after its confirmation; a page over a boundary that moved writes nothing; a
failing page or confirmation backs off; at most three pages at once; a read id is never lowered. Seeded random sessions
(creations, moves, reads, deletions, faults, kills, launches, the account reset, views on and off) check
`TopicListCovered` and the read ids after every step; a session then set back to the top as a channel's topic reset does
(the topics kept), with every peer viewed and only quiescent steps, leaves each list synced and clean. A failing `#guard`
fails the build of `ModelLeanTests`. -/

open SyncCore Model

namespace Model.Tests.TopicListWorldTests

def tp (peer thread date : Nat) (readId := 0) : TlTopic :=
  { peer, thread, key := { timestamp := date, messageId := date, thread }, readId }
def topics : List TlTopic := [tp 1 1 10, tp 1 2 30, tp 1 3 20, tp 2 4 40, tp 2 5 15, tp 3 6 5, tp 4 7 6]
def start : TopicListWorld := ({ topics, nextDate := 100 } : TopicListWorld).launched

/-- A quiescent choice, the first enabled one in a fixed order (the host's views first, then the machine's work). -/
def quiescentChoice? (w : TopicListWorld) : Option TlChoice :=
  let candidates := [TlChoice.unwant] ++ w.viewing.map .want ++ (List.range w.inbox.length).map .deliver ++
    (List.range w.effects.length).map .perform ++ (List.range w.requests.length).map .answer ++
    (List.range w.confirms.length).map .answerConfirm ++ (List.range w.timers.length).map .fire
  candidates.find? fun c => (w.next c).isSome

def quiesce : Nat → TopicListWorld → TopicListWorld
  | 0, w => w
  | n + 1, w =>
    match quiescentChoice? w with
    | some c => quiesce n ((w.next c).getD w)
    | none => w

def synced (w : TopicListWorld) (peer : Nat) : Bool :=
  w.store.boundaryOf peer == .complete && w.topics.all fun t => t.peer != peer || w.store.lists t.peer t.thread

def clean (w : TopicListWorld) (peer : Nat) : Bool :=
  w.store.topics.all fun t => t.peer != peer || w.onServer t.peer t.thread

def go (w : TopicListWorld) : List TlChoice → TopicListWorld
  | [] => w
  | c :: cs => go ((w.next c).getD w) cs

-- A view of peer 1 fills its list from the top, one topic per page, highest first; other peers are not asked.
def viewed := quiesce 300 { start with viewing := [1] }
#guard synced viewed 1
#guard viewed.store.topics.map (·.thread) == [2, 3, 1]
#guard viewed.store.boundaryOf 2 == .top
-- Nothing is asked without a view.
#guard (quiesce 300 start).requests == [] && (quiesce 300 start).store == {}

-- A stored topic the server deleted, inside a page's span, is confirmed and removed (L-6); a topic that moved up is
-- the message domain's and stays.
def withGhost : TopicListWorld := { start with store := { topics := [tp 1 9 35] }, deleted := [(1, 9)], viewing := [1] }
def swept := quiesce 300 withGhost
#guard synced swept 1 && clean swept 1
#guard (quiesce 300 (go withGhost [.move 1 1])).store.topics.any (·.thread == 1)

-- A read id is never lowered: the stored topic was read further (an update) than the page says.
def readAhead : TopicListWorld := { start with store := { topics := [tp 1 2 30 (readId := 7)] }, viewing := [1] }
#guard ((quiesce 300 readAhead).store.find 1 2).map (·.readId) == some 7

-- A page over a boundary that moved writes nothing. (The account reset sets the boundary back to the top, which is the
-- page's hole: the host's reset epoch drops the page answered before it, so it writes nothing there either; the list
-- still fills afterwards.)
def asked := go { start with viewing := [1] } [.want 1, .perform 0, .answer 0, .deliver 0]
def resetBetween := go asked.resetLists [.perform 0, .deliver 0]
#guard resetBetween.store.topics == []
#guard synced (quiesce 300 resetBetween) 1
def elsewhere : TopicList.TopicIndex := { timestamp := 25, messageId := 25, thread := 9 }
def movedBetween := go { asked with store := asked.store.setBoundary 1 (.at elsewhere) } [.perform 0, .deliver 0]
#guard movedBetween.store.topics == []

-- A failing page, and a failing confirmation, back off and are asked again; the list still fills.
def failed := go { start with viewing := [1] } [.want 1, .perform 0, .fail 0, .deliver 0, .perform 0]
#guard failed.timers.length == 1
#guard synced (quiesce 300 failed) 1
def confirmFails := go withGhost [.want 1, .perform 0, .answer 0, .deliver 0, .perform 0, .failConfirm 0, .deliver 0,
  .perform 0]
#guard confirmFails.timers.length == 1 && confirmFails.store.topics.any (·.thread == 9)
#guard synced (quiesce 300 confirmFails) 1 && clean (quiesce 300 confirmFails) 1

-- At most three pages at once across peers (L-4).
def four := go { start with viewing := [1, 2, 3, 4] } [.want 1, .want 2, .want 3, .want 4, .perform 0, .perform 0,
  .perform 0]
#guard four.requests.length == 3 && four.effects == []
#guard [1, 2, 3, 4].all (synced (quiesce 600 { start with viewing := [1, 2, 3, 4] }))

/-- One random step: a kill, a launch, the account reset, or a topic-list choice drawn at random. -/
def randomStep (w : TopicListWorld) (r : Rng) : TopicListWorld × Rng :=
  let kind := r.below 18
  let pick := kind.rng.below 4
  let n := pick.value
  let w' := match kind.value with
    | 0 => w.killed
    | 1 => if w.core.isNone then w.launched else w
    | 2 => w.resetLists
    | 3 => (w.next (.move (n % 2 + 1) (n + 1))).getD w
    | 4 => (w.next (.create (n % 2 + 1) (n + 20))).getD w
    | 5 => (w.next (.delete (n % 2 + 1) (n + 1))).getD w
    | 6 => (w.next (.read 1 (n + 1) (w.nextDate))).getD w
    | 7 => (w.next (.fail n)).getD w
    | 8 => (w.next (.failConfirm n)).getD w
    | 9 => (w.next (if w.viewing.contains (n + 1) then .viewOff (n + 1) else .viewOn (n + 1))).getD w
    | 10 => (w.next (.answer n)).getD w
    | 11 => (w.next (.answerConfirm n)).getD w
    | 12 => (w.next (.perform n)).getD w
    | 13 => (w.next (.deliver n)).getD w
    | 14 => (w.next (.fire n)).getD w
    | 15 => (w.next (.want (n + 1))).getD w
    | 16 => (w.next .unwant).getD w
    | _ => (w.next (.perform 0)).getD w
  (w', pick.rng)

/-- Every topic stored before and after keeps or raises its read id. -/
def readMonotone (before after : TopicListWorld) : Bool :=
  before.store.topics.all fun t => (after.store.find t.peer t.thread).all fun u => t.readId ≤ u.readId

/-- `steps` random steps from the start, checking coverage and the read ids after each; then every boundary set back
to the top (a channel's topic reset: the topics stay), every peer viewed, the core launched, and quiescence, which must
leave every list synced and clean. -/
def session (seed steps : Nat) : Bool :=
  let rec loop : Nat → TopicListWorld → Rng → Bool × TopicListWorld
    | 0, w, _ => (TopicListCovered.b w, w)
    | n + 1, w, r =>
      if TopicListCovered.b w then
        let (w', r') := randomStep w r
        if w'.store.topics.length == 0 || readMonotone w w' then loop n w' r' else (false, w)
      else (false, w)
  let (ok, w) := loop steps start { state := seed.toUInt64 }
  let w := if w.core.isNone then w.launched else w
  let ended := quiesce 900 { w with store := { w.store with boundaries := [] }, viewing := [1, 2, 3, 4] }
  ok && TopicListCovered.b ended && [1, 2, 3, 4].all fun p => synced ended p && clean ended p

#guard (List.range 300).all fun seed => session (seed + 1) 60

end Model.Tests.TopicListWorldTests

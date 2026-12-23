import Model.ChatListWorld
import Model.Run

/-! The chat list's world (M4 Task 2): a view fills the list page by page; a page over a hole a reset replaced writes
nothing; a failing page backs off; seeded random sessions (moves, faults, kills, launches, the account reset's
rebuild, views on and off) check `ChatListCovered` after every step, and a session ended with a view on and only
quiescent steps leaves no hole and every dialog included. A failing `#guard` fails the build of `ModelLeanTests`. -/

open SyncCore Model

namespace Model.Tests.ChatListWorldTests

def dlg (peer date : Nat) : ClDialog := { peer, key := { timestamp := date, messageId := date, peer } }
def dialogs : List ClDialog := [dlg 1 10, dlg 2 30, dlg 3 20, dlg 4 40]
def start : ChatListWorld := ({ dialogs, nextDate := 100 } : ChatListWorld).launched

/-- A quiescent choice, the first enabled one in a fixed order (the host's view first, then the machine's work). -/
def quiescentChoice? (w : ChatListWorld) : Option ClChoice :=
  let candidates := [ClChoice.unwant, .want] ++ (List.range w.inbox.length).map .deliver ++
    (List.range w.effects.length).map .perform ++ (List.range w.requests.length).map .answer ++
    (List.range w.timers.length).map .fire
  candidates.find? fun c => (w.next c).isSome

def quiesce : Nat → ChatListWorld → ChatListWorld
  | 0, w => w
  | n + 1, w =>
    match quiescentChoice? w with
    | some c => quiesce n ((w.next c).getD w)
    | none => w

def synced (w : ChatListWorld) : Bool :=
  w.store.holes.isEmpty && w.dialogs.all fun d => w.store.lists d.peer

-- A view on an empty store fills the list from the top, one dialog per page, highest first.
def viewed := quiesce 200 { start with viewing := true }
#guard synced viewed
#guard viewed.store.included == [4, 2, 3, 1]
-- Nothing is asked without a view.
#guard (quiesce 200 start).store.holes == [ChatList.topIndex]
#guard (quiesce 200 start).requests == []

/-- The world after the core's first page request went out, answered and given to the core. -/
def go (w : ChatListWorld) : List ClChoice → ChatListWorld
  | [] => w
  | c :: cs => go ((w.next c).getD w) cs
def asked := go { start with viewing := true } [.want, .perform 0, .answer 0]
#guard asked.answered.length == 1

-- Ruling (decision 3): a page over a hole the account reset replaced writes nothing: the reset left one hole at the top
-- again, the page's hole was the top, so a reset that rebuilds the holes in between is caught when the hole differs.
def afterFirst := go asked [.deliver 0, .perform 0, .deliver 0]
#guard afterFirst.store.included == [4]
#guard afterFirst.store.holes == [(dlg 4 40).key]
def askedSecond := go afterFirst [.want, .perform 0, .answer 0, .deliver 0]
def resetBetween := (askedSecond.resetHoles)
def gone := go resetBetween [.perform 0, .deliver 0]
#guard gone.store == { holes := [ChatList.topIndex], included := [], listed := [] }
#guard (quiesce 200 gone).store.included == [4, 2, 3, 1]

-- Ruling (D-b): a failing page backs off and is asked again; the list still fills.
def failed := go { start with viewing := true } [.want, .perform 0, .fail 0, .deliver 0, .perform 0]
#guard failed.timers.length == 1
#guard synced (quiesce 200 failed)

-- A move during the fill: the moved dialog is the message domain's, the rest still fills.
#guard synced (quiesce 200 (go { start with viewing := true } [.want, .perform 0, .answer 0, .move 1]))

/-- One random step: a kill, a launch, the account reset's rebuild, or a chat-list choice drawn at random. -/
def randomStep (w : ChatListWorld) (r : Rng) : ChatListWorld × Rng :=
  let kind := r.below 12
  let pick := kind.rng.below 4
  let n := pick.value
  let w' := match kind.value with
    | 0 => w.killed
    | 1 => if w.core.isNone then w.launched else w
    | 2 => w.resetHoles
    | 3 => (w.next (.move (n + 1))).getD w
    | 4 => (w.next (.fail n)).getD w
    | 5 => (w.next (if w.viewing then .viewOff else .viewOn)).getD w
    | 6 => (w.next (.answer n)).getD w
    | 7 => (w.next (.perform n)).getD w
    | 8 => (w.next (.deliver n)).getD w
    | 9 => (w.next (.fire n)).getD w
    | 10 => (w.next .want).getD w
    | _ => (w.next .unwant).getD w
  (w', pick.rng)

/-- `steps` random steps from the start, checking coverage after each; then a view on, the core launched, and
quiescence, which must leave the list synced. -/
def session (seed steps : Nat) : Bool :=
  let rec loop : Nat → ChatListWorld → Rng → Bool × ChatListWorld
    | 0, w, _ => (ChatListCovered.b w, w)
    | n + 1, w, r =>
      if ChatListCovered.b w then
        let (w', r') := randomStep w r
        loop n w' r'
      else (false, w)
  let (ok, w) := loop steps start { state := seed.toUInt64 }
  let w := if w.core.isNone then w.launched else w
  let ended := quiesce 400 { w with viewing := true }
  ok && ChatListCovered.b ended && synced ended

#guard (List.range 300).all fun seed => session (seed + 1) 60

end Model.Tests.ChatListWorldTests

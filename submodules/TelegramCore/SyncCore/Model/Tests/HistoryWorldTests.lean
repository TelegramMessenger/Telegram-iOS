import Model.HistoryWorld
import Model.Run

/-! History's world (M5 Task 2): a view fills its chat page by page to the bottom; a confirming chat confirms what a
page leaves out; a page sent before a gap closes nothing (the epoch, H-d); seeded random sessions (new messages,
deletions, gaps, faults, kills, launches, views on and off, revalidations wanted and withdrawn, and, F-1, messages a
channel missed, other fills' writes and too-long answers) check `HistoryAgrees`
after every step, and a session ended with every chat viewed and only quiescent steps leaves no hole and, M5b, no
stored id unverified. A failing `#guard` fails the build of `ModelLeanTests`. -/

open SyncCore SyncCore.History Model

namespace Model.Tests.HistoryWorldTests

def chats : List HChat := [{ peer := 1, server := [1, 2, 3, 5, 8], reconciles := false },
  { peer := 2, server := [2, 4, 6], reconciles := true }]

def start : HistoryWorld := ({ chats, nextId := 10, stores := [] } : HistoryWorld).launched

def quiescentChoice? (w : HistoryWorld) : Option HChoice :=
  let candidates := [HChoice.unwant] ++ w.viewing.map HChoice.want ++ w.viewing.map HChoice.validate ++
    (List.range w.inbox.length).map .deliver ++
    (List.range w.effects.length).map .perform ++ (List.range w.requests.length).map .answer ++
    (List.range w.confirms.length).map .confirmAnswer ++ (List.range w.timers.length).map .fire
  candidates.find? fun c => (w.next c).isSome

def quiesce : Nat → HistoryWorld → HistoryWorld
  | 0, w => w
  | n + 1, w =>
    match quiescentChoice? w with
    | some c => quiesce n ((w.next c).getD w)
    | none => w

def go (w : HistoryWorld) : List HChoice → HistoryWorld
  | [] => w
  | c :: cs => go ((w.next c).getD w) cs

-- A view fills its chat to the bottom, two ids a page.
def viewed := quiesce 300 (go start [.viewOn 1])
#guard (viewed.store 1).holes == []
#guard (viewed.store 1).stored.mergeSort (· ≤ ·) == [1, 2, 3, 5, 8]
#guard HistoryAgrees.b viewed
-- Nothing is asked without a view.
#guard (quiesce 300 start).requests == []
-- A confirming chat: a stored message the server no longer has (a gap's missed deletion) is confirmed gone.
def ghost := go start [.newMessage 2, .gap 2 1 10 [4]]
#guard (ghost.store 2).stored == [10]
def ghostViewed := quiesce 300 (go ghost [.viewOn 2])
#guard (ghostViewed.store 2).holes == []
#guard HistoryAgrees.b ghostViewed
-- The epoch (H-d): a page sent before a gap closes nothing; the hole stays and is filled again.
def sentBefore := go start [.viewOn 1, .want 1, .deliver 0, .perform 0]
#guard sentBefore.requests.length == 1
def gapped := go sentBefore [.gap 1 1 3 [2], .answer 0, .deliver 0, .perform 0]
#guard (gapped.store 1).holes.length == 2
#guard HistoryAgrees.b gapped
#guard HistoryAgrees.b (quiesce 300 gapped)
#guard ((quiesce 300 gapped).store 1).holes == []

-- The epoch's case exactly (H-d): the page [5, 8] is answered, then a gap drops 8 (the store does not hear of it), then
-- the page commits. Without the guard it stored 8 and closed the gap's hole over it: a message the server no longer has,
-- outside every hole. With it, the hole stays (8 is under it and unverified) and the next fill settles it.
def answeredThenGap := go start [.viewOn 1, .want 1, .deliver 0, .perform 0, .answer 0, .gap 1 5 8 [8], .deliver 0,
  .perform 0]
#guard (answeredThenGap.store 1).holes.any fun h => h.1 ≤ 8 && 8 ≤ h.2
#guard HistoryAgrees.b answeredThenGap
#guard HistoryAgrees.b (quiesce 300 answeredThenGap)

-- The host's guard against a wrong plan: on a confirming chat, a plan that closes over a stored id it never confirmed
-- (5, which the server no longer has) closes nothing; the page is still stored.
def e2 : Entry := { key := { peer := 2, thread := none, space := 0 }, direction := .range topId 1, count := 2, shape := { reconciles := true } }
def rec99 : PageRec := { token := ⟨99⟩, gaps := 0, entry := e2, b := bounds e2.direction e2.count, ids := [4, 6], cands := some [5] }
def store2 : HStore := { stored := [5], holes := [(1, topId)] }
def wrongPlanWorld : HistoryWorld := { chats := [{ peer := 2, server := [2, 4, 6], reconciles := true }], nextId := 10, stores := [(2, store2)], answered := [rec99] }
def wrongPlan : Plan Token := { entry := e2, content := some ⟨99⟩, closed := (4, topId), gone := [] }
def afterWrongPlan := wrongPlanWorld.commit ⟨100⟩ wrongPlan
#guard HistoryAgrees.b wrongPlanWorld
#guard HistoryAgrees.b afterWrongPlan
#guard (afterWrongPlan.store 2).holes == [(1, topId)]
#guard (afterWrongPlan.store 2).stored == [5, 4, 6]

-- A page sent before a gap on a chat that does not confirm (a channel): the page [2, 3] of the hole [1, 4] below the
-- stored 5 was answered, then a gap dropped 2 unheard. Its range ends below the store's next id when it was answered,
-- so it writes: 2 and 3 stored and unverified (the channel's `invalidatedPts`: 2 is a ghost, revalidated), [2, 4]
-- closed, and the chat still agrees. A page whose range reaches the top could hide an id made since: it writes nothing.
def e1 : Entry := { key := { peer := 1, thread := none, space := 0 }, direction := .range 4 1, count := 2 }
def rec98 : PageRec := { token := ⟨98⟩, gaps := 0, entry := e1, b := bounds e1.direction e1.count, ids := [2, 3], next := 10 }
def store1 : HStore := { stored := [5, 8], holes := [(1, 4)] }
def staleWorld : HistoryWorld := { chats := [{ peer := 1, server := [1, 3, 5, 8], reconciles := false }], nextId := 10, stores := [(1, store1)], answered := [rec98], gaps := 1 }
def stalePlan : Plan Token := { entry := e1, content := some ⟨98⟩, closed := (2, 4), gone := [] }
def afterStale := staleWorld.commit ⟨101⟩ stalePlan
#guard HistoryAgrees.b staleWorld
#guard HistoryAgrees.b afterStale
#guard (afterStale.store 1).holes == [(1, 1)]
#guard (afterStale.store 1).stored == [5, 8, 2, 3]
#guard (afterStale.store 1).unverified == [2, 3]
#guard afterStale.inbox == [.committed ⟨101⟩ .applied]
-- ... not on a chat that confirms, and not when the range reaches the top.
def e1top : Entry := { e1 with direction := .range topId 1 }
def rec97 : PageRec := { rec98 with token := ⟨97⟩, entry := e1top, b := bounds e1top.direction e1top.count, ids := [5, 8] }
def staleTopWorld : HistoryWorld := { staleWorld with stores := [(1, { stored := [], holes := [(1, topId)] })], answered := [rec97] }
def afterStaleTop := staleTopWorld.commit ⟨102⟩ { entry := e1top, content := some ⟨97⟩, closed := (5, topId), gone := [] }
#guard (afterStaleTop.store 1).holes == [(1, topId)]
#guard afterStaleTop.inbox == [.committed ⟨102⟩ .raced]
def staleConfirming : HistoryWorld := { staleWorld with chats := [{ peer := 1, server := [1, 3, 5, 8], reconciles := true }] }
#guard (staleConfirming.commit ⟨103⟩ stalePlan).inbox == [.committed ⟨103⟩ .raced]

-- Revalidation (M5b): a channel's gap leaves its stored ids unverified, and a ghost (2, dropped in the gap) among them.
-- Viewed, the hole fills and then its unverified ids are revalidated: the ghost is deleted, the rest settled.
def channelGapped := go start [.viewOn 1]
def channelSynced := quiesce 300 channelGapped
def channelGap := go channelSynced [.gap 1 1 4 [2]]
#guard (channelGap.store 1).unverified.mergeSort (· ≤ ·) == [1, 2, 3]
def revalidated := quiesce 600 channelGap
#guard (revalidated.store 1).unverified == []
#guard (revalidated.store 1).stored.mergeSort (· ≤ ·) == [1, 3, 5, 8]
#guard (revalidated.store 1).holes == []
#guard HistoryAgrees.b revalidated
-- Its batch and range: the unverified ids outside holes, from the highest down to below the lowest.
def unverifiedWorld : HistoryWorld := { start with stores := [(1, { stored := [1, 3, 5, 8], holes := [(1, 1)], unverified := [1, 3, 5] })], viewing := [1] }
#guard (unverifiedWorld.validationEntry 1).map (·.direction) == some (.range 5 2)
#guard ((unverifiedWorld.validationEntry 1).map (·.shape.validates)) == some true
-- A revalidation sent before a gap writes nothing and is asked again.
def eV : Entry := { key := { peer := 1, thread := none, space := 0 }, direction := .range 5 2, count := hCount, shape := { reconciles := true, validates := true } }
def recV : PageRec := { token := ⟨96⟩, gaps := 0, entry := eV, b := bounds eV.direction eV.count, ids := [3, 5], gone := some [], found := some [3, 5], next := 10 }
def validWorld : HistoryWorld := { unverifiedWorld with chats := [{ peer := 1, server := [1, 3, 5, 8], reconciles := false }], answered := [recV] }
def afterValid := validWorld.commit ⟨104⟩ { entry := eV, content := some ⟨96⟩, closed := (3, 5), gone := [] }
#guard (afterValid.store 1).unverified == [1]
#guard (afterValid.store 1).holes == [(1, 1)]
#guard afterValid.inbox == [.committed ⟨104⟩ .applied]
#guard (({ validWorld with gaps := 1 } : HistoryWorld).commit ⟨105⟩ { entry := eV, content := some ⟨96⟩, closed := (3, 5), gone := [] }).inbox == [.committed ⟨105⟩ .raced]

-- A channel's too-long answer (F-1). The store is synced to 10 by in-order delivery; the channel then misses 11, 12 and
-- 13 (its difference owes them); a thread's fill stores 13; the too-long answer stores the newest (13, 12) and adds the
-- hole from just above the anchor: 11 is under it.
def behindWorld := go (quiesce 300 (go start [.viewOn 1])) [.viewOff 1, .newMessage 1, .missed 1, .missed 1, .missed 1, .foreignWrite 1 13]
#guard (behindWorld.store 1).synced == some 10
#guard (behindWorld.store 1).behind == [11, 12, 13]
#guard HistoryAgrees.b behindWorld
def tooLongWorld := go behindWorld [.tooLong 1 []]
#guard (tooLongWorld.store 1).holes == [(11, 12)]
#guard (tooLongWorld.store 1).synced == some 13
#guard (tooLongWorld.store 1).behind == []
#guard HistoryAgrees.b tooLongWorld
#guard HistoryAgrees.b (quiesce 600 { tooLongWorld with viewing := [1] })
#guard ((quiesce 600 { tooLongWorld with viewing := [1] }).store 1).holes == []
-- The anchor the app used before (the newest stored id when `synchronizedUntilMessageId` is nil, here as if it were
-- always so): the thread's 13 sets it, the hole would start at 14, above the server's top, so none is added and 11 is
-- lost: not stored, under no hole, not unverified.
def oldAnchorStore (s : HStore) (server : List Nat) : HStore :=
  { tooLongStore s server with holes := s.holes ++ (tooLongHole (listMax s.stored) server).toList }
def oldAnchorWorld : HistoryWorld :=
  let s := behindWorld.store 1
  let w' := behindWorld.setStore 1 (oldAnchorStore s (behindWorld.serverIds 1))
  { w' with gaps := behindWorld.gaps + 1 }
#guard (oldAnchorWorld.store 1).holes == []
#guard !HistoryAgrees.b oldAnchorWorld
-- An unknown anchor: the hole starts at 1.
def noAnchorWorld := go (quiesce 300 (go start [.viewOn 1])) [.viewOff 1, .missed 1, .foreignWrite 1 10, .missed 1, .tooLong 1 []]
#guard (noAnchorWorld.store 1).holes == [(1, 10)]
#guard HistoryAgrees.b noAnchorWorld
-- A confirming chat's gaps are the account's: it takes no channel too-long answer and misses nothing this way.
#guard (start.next (.tooLong 2 [])).isNone
#guard (start.next (.missed 2)).isNone

/-- One random step. -/
def randomStep (w : HistoryWorld) (r : Rng) : HistoryWorld × Rng :=
  let kind := r.below 23
  let pick := kind.rng.below 4
  let n := pick.value
  let peer := n % 2 + 1
  let span := pick.rng.below 9
  let lo := span.value + 1
  let w' := match kind.value with
    | 0 => w.killed
    | 1 => if w.core.isNone then w.launched else w
    | 2 => (w.next (.newMessage peer)).getD w
    | 3 => (w.next (.delete peer ((w.serverIds peer).getD n 0))).getD w
    | 4 => (w.next (.gap peer lo (lo + n + 1) ((w.serverIds peer).filter fun i => lo ≤ i && i ≤ lo + n + 1 && i % 2 == 0))).getD w
    | 5 => (w.next (if w.viewing.contains peer then .viewOff peer else .viewOn peer)).getD w
    | 6 => (w.next (.answer n)).getD w
    | 7 => (w.next (.fail n)).getD w
    | 8 => (w.next (.confirmAnswer n)).getD w
    | 9 => (w.next (.confirmFail n)).getD w
    | 10 | 11 => (w.next (.perform n)).getD w
    | 12 | 13 => (w.next (.deliver n)).getD w
    | 14 => (w.next (.fire n)).getD w
    | 15 => (w.next (.want peer)).getD w
    | 16 =>
      -- A gap at the chat's newest ids, where pages are in flight: it drops the newest.
      let ids := w.serverIds peer
      match ids.getLast? with
      | some top => (w.next (.gap peer (top - min top n) top [top])).getD w
      | none => w
    | 17 => (w.next .unwant).getD w
    | 18 => (w.next (.validate peer)).getD w
    | 19 => (w.next .unvalidate).getD w
    | 20 => (w.next (.missed peer)).getD w
    | 21 => (w.next (.foreignWrite peer ((w.serverIds peer).getD (w.serverIds peer).length.pred 0))).getD w
    | _ => (w.next (.tooLong peer ((w.serverIds peer).filter fun i => i % 3 == n))).getD w
  (w', span.rng)

/-- `steps` random steps, agreement after each; then the core launched, every chat viewed, and quiescence, which must
leave no hole and no stored id unverified (revalidation settles). -/
def session (seed steps : Nat) : Bool :=
  let rec loop : Nat → HistoryWorld → Rng → Bool × HistoryWorld
    | 0, w, _ => (HistoryAgrees.b w, w)
    | n + 1, w, r =>
      if HistoryAgrees.b w then
        let (w', r') := randomStep w r
        loop n w' r'
      else (false, w)
  let (ok, w) := loop steps start { state := seed.toUInt64 }
  let w := if w.core.isNone then w.launched else w
  let ended := quiesce 2000 { w with viewing := [1, 2] }
  ok && HistoryAgrees.b ended && HistorySynced.b ended &&
    [1, 2].all fun p => (ended.store p).toValidate.isEmpty

#guard (List.range 300).all fun seed => session (seed + 1) 60

end Model.Tests.HistoryWorldTests

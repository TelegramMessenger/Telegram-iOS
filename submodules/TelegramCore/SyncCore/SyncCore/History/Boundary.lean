import SyncCore.Types

/-!
History's boundary (design section 6.5; M5 plan decisions 2 and 3): the holes views, thread contexts and the preloader
want filled, the request a fill sends (`getHistory`'s bounds for every kind, H-e), what an answer closes (today's rules:
the empty answer, `aroundHoleFillRange`, the sparse around rule, a range up to its farthest id), the confirmation of
stored messages the answer leaves out (`historyFillConfirmationPlan`), and the guarded commit. Message ids are the
server's (positive, below `Int32.max`).
-/

namespace SyncCore.History

/-- `Int32.max`: a range's open top, and the around request's `max_id`. -/
def int32Max : Nat := 2147483647

/-- The highest id a fill closes (`Int32.max - 1`). -/
def topId : Nat := int32Max - 1

/-- `ManagedMessageHistoryHoles`' `LocationKey`: at most one fill runs per key. The host encodes the space (everywhere,
a tag, a custom tag). -/
structure Key where
  peer : Nat
  thread : Option Nat
  space : Nat
  deriving DecidableEq, Repr, Inhabited

/-- Postbox's `MessageHistoryViewRelativeHoleDirection`: a range from `start` towards `end` (upward when
`start ≤ end`), or around an anchor. -/
inductive Direction where
  | range (start finish : Nat)
  | around (anchor : Nat)
  deriving DecidableEq, Repr, Inhabited

/-- The request kind's facts the rows read: `aroundHoleFillRange` applies (a direct, no-thread, everywhere, Cloud
fill); the sparse around rule applies (a thread, a sublist, a custom tag); the kind always closes everything (live
location); stored messages the answer leaves out are confirmed first (`historyFillReconciles`); the entry is a
revalidation batch (M5b: a run of a channel's posts below its `invalidatedPts`, asked over the run's range and confirmed;
its commit stamps and settles them, and closes no hole); the server reported messages in the range (M5b, T-2: an opened
thread with comments), so an empty page closes nothing. The machine runs every shape
alike; the host reads them. -/
structure Shape where
  aroundInfers : Bool := false
  sparseAround : Bool := false
  implicit : Bool := false
  reconciles : Bool := false
  validates : Bool := false
  occupied : Bool := false
  deriving DecidableEq, Repr, Inhabited

/-- A hole a fill can close: the view's first hole (`firstHole()`), with its count (100 from views, 60 from the
preloader). -/
structure Entry where
  key : Key
  direction : Direction
  count : Nat
  shape : Shape := {}
  deriving DecidableEq, Repr, Inhabited

/-- Who wants a hole filled; the order is the priority (M5b): the thread opener's anchored fill, which the opened thread
waits for, before a view's, before the shared-media list's, before a thread context's, before the preloader's, before
revalidation's (background, spec 6.7). -/
inductive Source where
  | opener
  | view
  | sparse
  | thread
  | preload
  | validation
  deriving DecidableEq, Repr, Inhabited

def Source.rank : Source → Nat
  | .opener => 0
  | .view => 1
  | .sparse => 2
  | .thread => 3
  | .preload => 4
  | .validation => 5

/-- A fill's request: `offset_id`, `add_offset`, `limit`, `max_id`, `min_id`, and the range an empty answer closes
(`minMaxRange`). -/
structure Bounds where
  offsetId : Nat
  addOffset : Int
  limit : Nat
  maxId : Nat
  minId : Nat
  lo : Nat
  hi : Nat
  deriving DecidableEq, Repr, Inhabited

/-- The request for `direction`, `getHistory`'s rule for every kind (H-e: the other kinds sent `max_id = end` upward
and `min_id = 1` around, each losing an id): `max_id` and `min_id` are exclusive, so an upward range asks up to
`end + 1`, a range down to 1 and an around fill ask from 0. -/
def bounds (direction : Direction) (count : Nat) : Bounds :=
  let limit := min 100 count
  match direction with
  | .range start finish =>
    if start ≤ finish then
      let hi := min finish topId
      { offsetId := if start ≤ 1 then 1 else start - 1, addOffset := -(limit : Int), limit,
        maxId := if finish = int32Max then finish else finish + 1, minId := start - 1,
        lo := start, hi := if start ≤ hi then hi else start }
    else
      let hi := min start topId
      { offsetId := if start = int32Max then start else start + 1, addOffset := 0, limit,
        maxId := if start = int32Max then start else start + 1, minId := if finish = 1 then 0 else finish,
        lo := finish, hi := if finish ≤ hi then hi else finish }
  | .around anchor =>
    { offsetId := anchor, addOffset := -((limit / 2 : Nat) : Int), limit, maxId := int32Max, minId := 0,
      lo := 1, hi := topId }

/-- What a fill's request came back with: a page (the content is the host's; the ids it holds in the fill's space, the
server's `count`, `offset_id_offset` and `inexact`); `notModified`; a failure; or `unavailable`, a request that cannot
be built (a sub-peer or tag the host cannot map, H-a's `.never()`), which ends the fill like a definite error. -/
inductive Answer (H : Type) where
  | page (content : H) (ids : List Nat) (total : Option Nat) (offsetIdOffset : Option Nat) (inexact : Bool)
  | notModified
  | failed (error : RequestError)
  | unavailable
  deriving DecidableEq, Repr, Inhabited

def listMin : List Nat → Option Nat
  | [] => none
  | x :: rest => some ((listMin rest).elim x (min x))

def listMax : List Nat → Option Nat
  | [] => none
  | x :: rest => some ((listMax rest).elim x (max x))

/-- `aroundHoleFillRange`: an around fill's closed range from the ids it stored and the server's position facts. -/
def aroundRange (anchor : Nat) (ids : List Nat) (total offsetIdOffset : Option Nat) (inexact : Bool) :
    Option (Nat × Nat) :=
  match listMin ids, listMax ids with
  | some mn, some mx =>
    let span := (min anchor mn, max anchor mx)
    if inexact then some span
    else if total = some ids.length then some (1, topId)
    else match offsetIdOffset with
      | some o =>
        if 1 ≤ o && ids.contains anchor && (ids.filter (· > anchor)).length + 1 == o then some (span.1, topId)
        else some span
      | none => some span
  | _, _ => none

/-- What a page closes (`fetchMessageHistoryHole`'s `filledRange`): everything an empty answer or an implicit kind
asks; around, `aroundRange` where it applies, else the fetched span with the anchor, and the whole range when a sparse
kind got at most `count/2 - 1`; a range, from its start to the farthest id returned. On an occupied range (T-2) an empty
answer closes nothing (an empty range); a sparse around answer still closes the whole range, which it proves exhausted on
both sides. -/
def closedBy (entry : Entry) (b : Bounds) (ids : List Nat) (total offsetIdOffset : Option Nat) (inexact : Bool) :
    Nat × Nat :=
  match listMin ids, listMax ids with
  | some mn, some mx =>
    if entry.shape.implicit then (b.lo, b.hi) else
    match entry.direction with
    | .around anchor =>
      let span := (min anchor mn, max anchor mx)
      let inferred := if entry.shape.aroundInfers then aroundRange anchor ids total offsetIdOffset inexact else none
      if entry.shape.sparseAround && ids.length + 1 ≤ entry.count / 2 then (b.lo, b.hi)
      else inferred.getD span
    | .range start finish =>
      if start ≤ finish then (min start mx, max start mx) else (min mn start, max mn start)
  | _, _ => if entry.shape.occupied then (b.hi + 1, b.hi) else (b.lo, b.hi)

/-- The edge a fill started from: an upward range's low end, a downward one's high end, the anchor. -/
def edge (direction : Direction) (closed : Nat × Nat) : Nat :=
  match direction with
  | .range start finish => if start ≤ finish then closed.1 else closed.2
  | .around anchor => anchor

def dist (a b : Nat) : Nat := if a ≤ b then b - a else a - b

/-- Insert `x` into a list ordered nearest `e` first, the lower id on a tie. -/
def insertByDistance (e x : Nat) : List Nat → List Nat
  | [] => [x]
  | y :: rest =>
    if dist x e < dist y e || (dist x e == dist y e && x < y) then x :: y :: rest
    else y :: insertByDistance e x rest

def orderByDistance (e : Nat) (ids : List Nat) : List Nat := ids.foldr (insertByDistance e) []

/-- `historyFillConfirmationPlan`: at most `limit` candidates nearest the edge (at least one), and the closed range cut
just before the nearest left over on each side, so no unconfirmed message is revealed. The cut is returned as is: if it
crossed (`historyFillConfirmationPlan` asserts it cannot) it is empty and closes nothing, where Swift kept one id. -/
def confirmPlan (direction : Direction) (closed : Nat × Nat) (candidates : List Nat) (limit : Nat) :
    List Nat × (Nat × Nat) :=
  let e := edge direction closed
  let ordered := orderByDistance e candidates
  let n := max 1 limit
  let cut := (ordered.drop n).foldl (fun (r : Nat × Nat) id =>
    if id < e then (max r.1 (id + 1), r.2) else (r.1, min r.2 (id - 1))) closed
  (ordered.take n, cut)

/-- The confirmation's round size (`historyFillConfirmationLimit`). -/
def confirmationLimit : Nat := 200

/-- A fill's write: its page, the range it closes, and the stored messages its confirmation found gone (none when it
confirmed nothing). The host guards it with what it observed itself: a page sent before a gap (an account reset, a
too-long answer: H-d) writes nothing; it closes `closed` only inside the range its page justifies (today's
`filledRange`) and, where its kind confirms, only when every candidate it read inside it was asked about; it deletes
what its own confirmation answer found gone. -/
structure Plan (H : Type) where
  entry : Entry
  content : Option H
  closed : Nat × Nat
  gone : List Nat
  deriving DecidableEq, Repr, Inhabited

inductive CommitResult where
  | applied
  /-- The answer was too old to store (`FetchedAnswerAge`): nothing was written. -/
  | stale
  /-- The guard closed nothing: the plan's range is not what the page justifies, or a candidate inside it was not
  confirmed. -/
  | guarded
  /-- A gap was written over the peer since the request went out (an account or channel reset, a hole added over the
  range): nothing was written, and the fill is asked again after the account's backoff, not the 20 s pause. -/
  | raced
  deriving DecidableEq, Repr, Inhabited

inductive Input (H : Type) where
  | wanted (source : Source) (entry : Entry)
  | unwanted (source : Source) (entry : Entry)
  | answered (token : Token) (answer : Answer H)
  /-- The stored ids of the closed range the answer leaves out, nearest the edge. -/
  | candidates (token : Token) (ids : List Nat)
  /-- The confirmation's answer: the candidates the server no longer has, or its failure. -/
  | confirmed (token : Token) (gone : List Nat)
  | confirmFailed (token : Token) (error : RequestError)
  | committed (token : Token) (result : CommitResult)
  | timerFired (token : Token)
  /-- The peer's history was cleared (`resetPeerHoles`): its entries' pauses end at once. -/
  | resetPeer (peer : Nat)
  deriving DecidableEq, Repr, Inhabited

inductive Effect (H : Type) where
  | send (token : Token) (entry : Entry) (bounds : Bounds)
  /-- Read the stored ids of `closed` that `ids` leaves out, nearest the edge; the page's content names the answer the
  host keeps them with (its commit's guard checks them). -/
  | readCandidates (token : Token) (entry : Entry) (closed : Nat × Nat) (ids : List Nat) (content : Option H)
  | confirm (token : Token) (entry : Entry) (batch : List Nat) (content : Option H)
  | commit (token : Token) (plan : Plan H)
  | startTimer (token : Token) (millis : Nat)
  | cancel (token : Token)
  deriving DecidableEq, Repr, Inhabited

end SyncCore.History

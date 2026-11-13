/-!
The unread counters' index of one key (unread counters plan 3, Task 1): Postbox's `MessageCountersIndex` written once
more, rule by rule, for the counters world and its theorems. Per key (a chat or a thread, one kind): the member ids the
server counts, the recorded non-members inside holes, the holes (id ranges of unknown membership) and the stats (the
count, whether it is confirmed, a version that moves with every change of membership or count).

The rules decide by what the key knew of an id (`prior`), never by storage: a known member that stops being one is −1,
a known non-member that becomes one +1, an unknown id that turns out a member leaves the count and unconfirms it unless
the answer that set the count listed it, an unknown non-member is recorded and unconfirms only while the holes still
hold counted members. `write` keeps the count at least the members, exactly them with no hole, and drops the holes of a
confirmed key whose count is its members (nothing uncounted is left in them), unless a reset's answer may still be
stored in the same transaction. Each operation here is one Postbox transaction: a reset with its answer's members
stored after it (`resetFrom`), an unstored id's membership or deletion, a fill, a confirmation. Differential test 3
(`CounterIndexDifferentialTests`) runs them against Postbox through `counterIndexRun`.
-/

namespace Model

structure CounterIndex where
  /-- The member ids, ascending. -/
  members : List Nat := []
  /-- The recorded non-members, inside holes, ascending. -/
  nonMembers : List Nat := []
  /-- The holes: closed ranges, disjoint, ascending. -/
  holes : List (Nat × Nat) := []
  count : Nat := 0
  confirmed : Bool := false
  version : Nat := 0
  deriving DecidableEq, Repr, Inhabited

namespace CounterIndex

/-- `id` inserted into an ascending list, once. -/
def insertSorted (id : Nat) : List Nat → List Nat
  | [] => [id]
  | x :: xs => if id < x then id :: x :: xs else if id == x then x :: xs else x :: insertSorted id xs

/-- The holes with `[lo, hi]` taken out. -/
def subtractRange (lo hi : Nat) (holes : List (Nat × Nat)) : List (Nat × Nat) :=
  holes.flatMap fun h =>
    if h.2 < lo || hi < h.1 then [h]
    else (if h.1 < lo then [(h.1, lo - 1)] else []) ++ (if hi < h.2 then [(hi + 1, h.2)] else [])

/-- Whether a hole meets `[lo, hi]`. -/
def intersects (lo hi : Nat) (holes : List (Nat × Nat)) : Bool :=
  holes.any fun h => !(h.2 < lo || hi < h.1)

def inRange (lo hi id : Nat) : Bool := lo ≤ id && id ≤ hi

def inHole (i : CounterIndex) (id : Nat) : Bool := i.holes.any fun h => inRange h.1 h.2 id

/-- Known: outside every hole, or recorded (a member or a non-member). -/
def known (i : CounterIndex) (id : Nat) : Bool := !i.inHole id || i.members.contains id || i.nonMembers.contains id

def knownMembers (i : CounterIndex) : Nat := i.members.length

def lowest (i : CounterIndex) : Option Nat := i.members.head?

/-- What the key knew of an id. -/
inductive Prior where
  | member
  | knownNonMember
  | unknown
  deriving DecidableEq, Repr, Inhabited

def prior (i : CounterIndex) (id : Nat) : Prior :=
  if i.members.contains id then .member
  else if i.nonMembers.contains id then .knownNonMember
  else if i.inHole id then .unknown
  else .knownNonMember

def addMember (i : CounterIndex) (id : Nat) : CounterIndex :=
  { i with members := insertSorted id i.members, nonMembers := i.nonMembers.erase id }

def removeMember (i : CounterIndex) (id : Nat) : CounterIndex := { i with members := i.members.erase id }

def addNonMember (i : CounterIndex) (id : Nat) : CounterIndex :=
  { i with nonMembers := insertSorted id i.nonMembers, members := i.members.erase id }

def bump (i : CounterIndex) (changesMembership : Bool) : Nat := if changesMembership then i.version + 1 else i.version

/-- Postbox's `write`: the stats with `count` and `confirmed`, the count at least the known members; with no hole, the
count is the known members; a confirmed key that counts nothing keeps no holes and no non-member records, unless a reset
in this transaction may still store its answer (`resetPending`). A count equal to known members learned at other times
drops nothing (unread counters plan 5: a stale member among them would hide a counted one in a hole); only a reset's own
answer does (`finish`). Dropping them makes their ids known non-members, so the version moves as for a change of
membership (an answer taken before, which may have counted one of them, is raced: a delete of it now changes nothing).
-/
def write (i : CounterIndex) (count : Nat) (confirmed : Bool) (changesMembership : Bool := true)
    (resetPending : Bool := false) : CounterIndex :=
  let count := max count i.members.length
  let version := i.bump changesMembership
  if i.holes.isEmpty then { i with count := i.members.length, confirmed, version }
  else if confirmed && count == 0 && !resetPending then
    { i with holes := [], nonMembers := [], count, confirmed, version := i.bump true }
  else { i with count, confirmed, version }

/-- Postbox's `setMembership` without `wasMember` (an update of a stored message, pinned by Postbox's own tests):
`answerIds` are the ids an answer of this transaction listed (a reset's or a fill's), `resetIds` a reset's of this
transaction (its answer's copy stored again: the membership moves, not the count). -/
def setMemberWith (answerIds resetIds : List Nat) (resetPending : Bool) (i : CounterIndex) (id : Nat)
    (isMember : Bool) : CounterIndex :=
  match i.prior id, isMember with
  | .member, true => i
  | .knownNonMember, false => i
  | .member, false =>
    if resetIds.contains id then (i.addNonMember id).write i.count i.confirmed (resetPending := resetPending)
    else (i.removeMember id).write (i.count - 1) i.confirmed (resetPending := resetPending)
  | .knownNonMember, true =>
    if resetIds.contains id then
      (i.addMember id).write (max i.count (i.members.length + 1)) i.confirmed (resetPending := resetPending)
    else (i.addMember id).write (i.count + 1) i.confirmed (resetPending := resetPending)
  | .unknown, true =>
    (i.addMember id).write (max i.count (i.members.length + 1)) (i.confirmed && answerIds.contains id)
      (resetPending := resetPending)
  | .unknown, false =>
    (i.addNonMember id).write i.count
      (i.confirmed && !(decide (i.members.length < i.count) && !answerIds.contains id)) (resetPending := resetPending)

/-- An unstored id's membership (`Transaction.setUnstoredMessageCounterMembership`), in a transaction of its own. -/
def setMember (i : CounterIndex) (id : Nat) (isMember : Bool) : CounterIndex := setMemberWith [] [] false i id isMember

/-- Postbox's `delete`: a member −1; a recorded non-member forgotten (no write); an unknown id unconfirms while the holes
hold counted members, and otherwise is written with the stats as they are: the version moves, so an answer taken before
the delete, which counted the id, is raced. -/
def delete (i : CounterIndex) (id : Nat) : CounterIndex :=
  if i.members.contains id then (i.removeMember id).write (i.count - 1) i.confirmed
  else if i.nonMembers.contains id then { i with nonMembers := i.nonMembers.erase id }
  else if !i.inHole id then i
  else if i.members.length < i.count then i.write i.count false
  else i.write i.count i.confirmed

/-- Postbox's `removeRange` (a clear of history): members and records in `[lo, hi]` go (−1 each member), the holes are cut;
the count is unconfirmed when a hole was cut while the holes hold counted members. -/
def removeRange (i : CounterIndex) (lo hi : Nat) : CounterIndex :=
  if hi < lo then i
  else
    let removed := (i.members.filter (inRange lo hi)).length
    let cut : CounterIndex :=
      { i with members := i.members.filter (!inRange lo hi ·), nonMembers := i.nonMembers.filter (!inRange lo hi ·),
               holes := subtractRange lo hi i.holes }
    let unconfirm := intersects lo hi i.holes && decide (cut.members.length < i.count - removed)
    cut.write (i.count - removed) (i.confirmed && !unconfirm)

/-- The count and confirmation a fill's server count gives, the page applied: no hole left, the count is the known
members and confirmed when the server agrees; a hole left, the server's count when it is at least the known members. -/
def fillStats (i : CounterIndex) (serverCount : Option Nat) : CounterIndex :=
  match serverCount with
  | none => i.write i.count i.confirmed
  | some c =>
    if i.holes.isEmpty then i.write i.count (c == i.members.length)
    else if i.members.length ≤ c then i.write c true
    else i.write i.count false

/-- Postbox's `fillHole`: a page listing every member in `[lo, hi]`. Its ids are members, counted by the page; a member
in the range it leaves out is not one any more; then the range stops being a hole. An empty range (`hi < lo`, which
Postbox's callers never pass) changes nothing, as `removeRange`'s. -/
def fill (i : CounterIndex) (lo hi : Nat) (memberIds : List Nat) (serverCount : Option Nat) : CounterIndex :=
  if hi < lo then i
  else
    let page := (memberIds.filter (inRange lo hi)).foldl (fun l id => insertSorted id l) []
    let leftOut := i.members.filter fun id => inRange lo hi id && !page.contains id
    let i1 := leftOut.foldl (fun j id => setMemberWith page [] false j id false) i
    let i2 := page.foldl (fun j id => setMemberWith page [] false j id true) i1
    let i3 : CounterIndex :=
      { i2 with holes := subtractRange lo hi i2.holes, nonMembers := i2.nonMembers.filter (!inRange lo hi ·) }
    i3.fillStats serverCount

/-- Postbox's `setConfirmed`: no change of membership. -/
def setConfirmed (i : CounterIndex) (confirmed : Bool) : CounterIndex :=
  i.write i.count confirmed (changesMembership := false)

/-- A server-side change the client learns without a count (a read acknowledged): the version moves, so an answer taken
before it is raced. -/
def touch (i : CounterIndex) : CounterIndex := { i with version := i.version + 1 }

/-- Postbox's `finishTransaction` after a reset: the holes go now if nothing uncounted is left in them (the answer's own
members make up its count, both from one answer), the version moving as `write`'s drop. -/
def finish (i : CounterIndex) : CounterIndex :=
  if i.confirmed && i.count == i.members.length && !i.holes.isEmpty then
    { i with holes := [], nonMembers := [], version := i.bump true }
  else i

/-- A reset in one transaction (`Transaction.resetMessageCounter`, then the answer's members stored): the ids cleared,
one hole `[1, top]`, the answer's count; its members learned as the answer's; then the transaction's end. `version`
is the key's version before it. -/
def resetFrom (version top count : Nat) (confirmed : Bool) (answerMembers : List Nat) : CounterIndex :=
  let answers := answerMembers.eraseDups
  let base : CounterIndex :=
    { members := [], nonMembers := [], holes := if 1 ≤ top then [(1, top)] else [], count := 0, confirmed, version }
  let i0 := base.write count confirmed (resetPending := true)
  let i1 := answers.foldl (fun j id => setMemberWith answers answers true j id true) i0
  i1.finish

/-- A read-all's zero (`zeroMessageCounter`): no members, no holes, count 0, unconfirmed; a key already so is left as it
is. -/
def zeroed (i : CounterIndex) : CounterIndex :=
  if i.count == 0 && i.members.isEmpty && i.holes.isEmpty && !i.confirmed then i
  else resetFrom i.version 0 0 false []

/-- The index's invariants (`MessageCountersIndexTests`' after every operation). -/
def Inv (i : CounterIndex) : Prop :=
  i.members.length ≤ i.count ∧ (i.holes = [] → i.count = i.members.length) ∧ i.members.Pairwise (· < ·) ∧
    i.nonMembers.Pairwise (· < ·) ∧ (∀ id ∈ i.nonMembers, i.inHole id = true ∧ id ∉ i.members) ∧
    (∀ h ∈ i.holes, h.1 ≤ h.2) ∧ i.holes.Pairwise (fun a b => a.2 < b.1)

instance (i : CounterIndex) : Decidable i.Inv := by unfold Inv; infer_instance

def Inv.b (i : CounterIndex) : Bool := decide i.Inv

def holeText (h : Nat × Nat) : String := s!"{h.1}-{h.2}"

/-- The canonical text the differential compares; the version too, since a race guard reads it (plan 4's two races were
a version one side moved and the other kept). -/
def canonical (i : CounterIndex) : String :=
  s!"count={i.count} known={i.members.length} lowest={(i.lowest.map toString).getD "-"} confirmed={i.confirmed} " ++
    s!"members={i.members} holes={i.holes.map holeText} version={i.version}"

end CounterIndex

/-- One Postbox transaction of differential test 3, addressing ids (unstored messages). -/
inductive IndexOp where
  /-- `resetMessageCounter`, then each member stored as the answer's. -/
  | reset (top count : Nat) (confirmed : Bool) (members : List Nat)
  /-- `setUnstoredMessageCounterMembership`. -/
  | member (id : Nat) (isMember : Bool)
  /-- `deleteMessages` of an unstored id. -/
  | delete (id : Nat)
  /-- `fillMessageCounterHole` (`lo ≤ hi`). -/
  | fill (lo hi : Nat) (members : List Nat) (count : Option Nat)
  /-- `setMessageCounterConfirmed`. -/
  | confirm (confirmed : Bool)
  deriving DecidableEq, Repr, Inhabited

/-- An operation on a key; a key without stats ignores every one but a reset. -/
def IndexOp.apply : Option CounterIndex → IndexOp → Option CounterIndex
  | i, .reset top count confirmed members =>
    some (CounterIndex.resetFrom ((i.map (·.version)).getD 0) top count confirmed members)
  | some i, .member id isMember => some (i.setMember id isMember)
  | some i, .delete id => some (i.delete id)
  | some i, .fill lo hi members count => some (i.fill lo hi members count)
  | some i, .confirm confirmed => some (i.setConfirmed confirmed)
  | none, _ => none

def IndexOp.canonical : Option CounterIndex → String
  | some i => i.canonical
  | none => "none"

/-- The canonical text after each operation, from a key without stats (differential test 3). -/
def counterIndexRun (ops : Array IndexOp) : Array String :=
  (ops.foldl (fun (acc : Option CounterIndex × Array String) op =>
    let i := IndexOp.apply acc.1 op
    (i, acc.2.push (IndexOp.canonical i))) (none, #[])).2

end Model

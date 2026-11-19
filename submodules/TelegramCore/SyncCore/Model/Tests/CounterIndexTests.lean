import Model.CounterIndex
import Model.Run

/-! The counter index (unread counters plan 3, Task 1), rule by rule as `MessageCountersIndexTests` pins Postbox's: a
reset's answer member is counted and keeps the count confirmed; a known non-member that becomes one is +1; an unknown
member leaves the count and unconfirms it; an unknown non-member unconfirms only while the holes hold counted members;
a member deleted is −1; a fill names its range's members, takes the page's count and drops its range; with no hole the
count is the members; a confirmed key whose count is its members drops its holes; a range removal cuts members and
holes. Seeded random operations keep the invariants after every one; a few seeds' canonical texts are pinned, so a
change of a rule shows here and not only in the Swift differential. A failing `#guard` fails the build of
`ModelLeanTests`. -/

open Model

namespace Model.Tests.CounterIndexTests

def run (ops : List IndexOp) : Option CounterIndex := ops.foldl IndexOp.apply none

def get (ops : List IndexOp) : CounterIndex := (run ops).getD default

-- A reset's answer member is a counted member; the count stays confirmed and the hole stays (it holds counted ones).
def resetOne := get [.reset 10 3 true [10]]
#guard resetOne.members == [10] && resetOne.count == 3 && resetOne.confirmed && resetOne.holes == [(1, 10)]

-- A known non-member (above the hole) that becomes one is +1.
def plusOne := get [.reset 10 3 true [10], .member 12 true]
#guard plusOne.members == [10, 12] && plusOne.count == 4 && plusOne.confirmed

-- An unknown id (inside the hole) that is a member: the count stays, unconfirmed.
def unknownMember := get [.reset 10 3 true [10], .member 5 true]
#guard unknownMember.members == [5, 10] && unknownMember.count == 3 && !unknownMember.confirmed

-- An unknown non-member unconfirms while the holes hold counted members; with the count at the members it is only
-- recorded.
def unknownNonMember := get [.reset 10 3 true [10], .member 5 false]
#guard unknownNonMember.nonMembers == [5] && unknownNonMember.count == 3 && !unknownNonMember.confirmed
def unknownNonMemberEqual := get [.reset 10 1 false [10], .member 5 false]
#guard unknownNonMemberEqual.nonMembers == [5] && unknownNonMemberEqual.count == 1 &&
  unknownNonMemberEqual.holes == [(1, 10)]

-- A member deleted is −1.
def deleted := get [.reset 10 3 true [10], .member 12 true, .delete 12]
#guard deleted.members == [10] && deleted.count == 3 && deleted.confirmed

-- A fill: a member it leaves out is −1, its ids are counted members, its count confirms, its range stops being a hole;
-- the hole it did not cover stays though the count is at the members (plan 5: a stale member among them would hide a
-- counted one there).
def filled := get [.reset 20 4 true [20], .member 5 true, .fill 1 19 [3, 7] (some 3)]
#guard filled.members == [3, 7, 20] && filled.count == 3 && filled.confirmed && filled.holes == [(20, 20)]

-- An empty range (`hi < lo`, which Postbox's callers never pass) changes nothing.
#guard resetOne.fill 6 4 [5] (some 1) == resetOne

-- With no hole the count is the members.
def noHole := get [.reset 0 5 true []]
#guard noHole.count == 0 && noHole.holes == []
#guard (get [.reset 0 5 true [], .member 3 true]).count == 1

-- A confirmed key whose count is its members learned at other times keeps its holes (plan 5); one that counts nothing
-- drops them; a reset whose own answer's members make up its count drops them at the transaction's end.
def confirmedEqual := get [.reset 10 2 false [10], .member 4 true, .confirm true]
#guard confirmedEqual.holes == [(1, 10)] && confirmedEqual.confirmed && confirmedEqual.count == 2
#guard (get [.reset 10 1 true [], .member 4 true, .member 4 false, .confirm true]).holes == []
#guard (get [.reset 10 2 true [10, 4]]).holes == []

-- A range removal cuts members and holes; a hole cut while the holes hold counted members unconfirms.
def cut := (get [.reset 20 3 true [20], .member 25 true]).removeRange 15 22
#guard cut.members == [25] && cut.count == 3 && cut.holes == [(1, 14)] && !cut.confirmed

-- A key without stats ignores everything but a reset.
#guard run [.member 3 true, .delete 4, .confirm true, .fill 1 5 [2] (some 1)] == none

-- A read-all's zero: no members, no holes, count 0, unconfirmed.
def zero := (get [.reset 10 3 true [10]]).zeroed
#guard zero.members == [] && zero.holes == [] && zero.count == 0 && !zero.confirmed

/-- A random operation over ids 1…35. -/
def randomOp (r : Rng) : IndexOp × Rng :=
  let kind := r.below 10
  let a := kind.rng.below 36
  let b := a.rng.below 12
  let c := b.rng.below 7
  let d := c.rng.below 4
  let op : IndexOp := match kind.value with
    | 0 => .reset (a.value % 31) c.value (d.value % 2 == 0)
             ((((List.range d.value).map fun k => a.value % 31 - k * 3).filter (· ≥ 1)).eraseDups)
    | 1 | 2 | 3 => .member (a.value % 35 + 1) (b.value % 2 == 0)
    | 4 | 5 => .delete (a.value % 35 + 1)
    | 6 | 7 =>
      let lo := a.value % 30 + 1
      .fill lo (lo + b.value) ((List.range d.value).map (fun k => lo + (k * 5 + c.value) % (b.value + 1)) |>.eraseDups)
        (if c.value == 6 then none else some c.value)
    | _ => .confirm (b.value % 2 == 0)
  (op, d.rng)

def randomOps (seed steps : Nat) : List IndexOp :=
  let rec loop : Nat → Rng → List IndexOp → List IndexOp
    | 0, _, acc => acc.reverse
    | n + 1, r, acc =>
      let (op, r') := randomOp r
      loop n r' (op :: acc)
  loop steps { state := seed.toUInt64 } []

/-- Every operation from a reset on keeps the invariants. -/
def holds (seed steps : Nat) : Bool :=
  ((randomOps seed steps).foldl (fun (acc : Option CounterIndex × Bool) op =>
    let i := IndexOp.apply acc.1 op
    (i, acc.2 && (i.map CounterIndex.Inv.b).getD true)) (none, true)).2

#guard (List.range 300).all fun s => holds (s + 1) 40

-- Two seeds' canonical texts, checked by hand against the rules: an unknown id deleted while the holes hold counted
-- members unconfirms (seed 7, the sixth text); a reset whose answer members are its whole count drops its hole at the
-- transaction's end, and members above it then count one each (seed 11). The version moves with every write but a
-- confirmation alone and an operation that changes nothing; a reset continues from the key's (seed 7's last), and its
-- answer's members and the drop of its holes are writes too (seed 11's reset: 1, 2, 3, then 4).
#guard (counterIndexRun (randomOps 7 10).toArray).toList ==
  ["none", "none", "none", "count=6 known=0 lowest=- confirmed=true members=[] holes=[1-19] version=1",
   "count=6 known=0 lowest=- confirmed=true members=[] holes=[1-19] version=1",
   "count=6 known=0 lowest=- confirmed=false members=[] holes=[1-19] version=2",
   "count=7 known=1 lowest=33 confirmed=false members=[33] holes=[1-19] version=3",
   "count=7 known=1 lowest=33 confirmed=false members=[33] holes=[1-19] version=3",
   "count=7 known=2 lowest=14 confirmed=false members=[14, 33] holes=[1-19] version=4",
   "count=1 known=0 lowest=- confirmed=true members=[] holes=[1-15] version=5"]
#guard (counterIndexRun (randomOps 11 10).toArray).toList ==
  ["none", "none", "none", "none", "count=2 known=2 lowest=22 confirmed=true members=[22, 25] holes=[] version=4",
   "count=3 known=3 lowest=22 confirmed=true members=[22, 25, 31] holes=[] version=5",
   "count=3 known=3 lowest=22 confirmed=true members=[22, 25, 31] holes=[] version=5",
   "count=4 known=4 lowest=22 confirmed=true members=[22, 25, 31, 32] holes=[] version=6",
   "count=4 known=4 lowest=22 confirmed=false members=[22, 25, 31, 32] holes=[] version=6",
   "count=4 known=4 lowest=22 confirmed=true members=[22, 25, 31, 32] holes=[] version=6"]

end Model.Tests.CounterIndexTests

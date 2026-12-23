/-!
Two functions that read standard-library constants (`System.Platform.numBits`, and `Nat.reprArray` through
`toString`): they fail with SIGSEGV unless the shaker initialized what they reach (`Tools/Shaker.lean`). The
runtime's own calls reach both constants too, and the compiler specializes `List.map toString` into a direct call,
so neither function tests the shaker's `pap` edges: `Tools/tests/PapFixture.lean` does.
-/

namespace SyncCore

def describe (n : Nat) : String := toString n ++ "/" ++ toString System.Platform.numBits

def describeAll (ns : Array Nat) : String := ",".intercalate (ns.toList.map toString)

end SyncCore

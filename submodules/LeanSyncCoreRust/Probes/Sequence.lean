import SyncCore.Sequence

def main (args : List String) : IO Unit := do
  for arg in args do
    let [cursor, hole, last, count] := arg.splitOn "," | throw (IO.userError arg)
    let result := SyncCore.classify cursor.toNat! (hole == "true") ⟨last.toNat!, count.toNat!⟩
    IO.println (match result with
      | .alreadyApplied => "alreadyApplied"
      | .apply => "apply"
      | .gap => "gap")

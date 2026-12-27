import SyncCore.Smoke

def main (args : List String) : IO Unit := do
  for arg in args do
    if arg.startsWith "width:" then
      IO.println (SyncCore.describe (arg.drop 6).toString.toNat!)
    else
      let ns := if arg.isEmpty then #[] else (arg.splitOn ",").toArray.map String.toNat!
      IO.println (SyncCore.describeAll ns)

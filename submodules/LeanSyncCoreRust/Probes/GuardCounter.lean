import Model.CounterIndex

open Model

def op (word : String) : IndexOp :=
  let args := word.splitOn ":"
  let nums := args.tail.map String.toNat!
  match args.head! with
  | "r" => .reset nums[0]! nums[1]! (nums[2]! == 1) (nums.drop 3)
  | "m" => .member nums[0]! (nums[1]! == 1)
  | "d" => .delete nums[0]!
  | "c" => .confirm (nums[0]! == 1)
  | _ => .fill nums[0]! nums[1]! (nums.drop 3) (if nums[2]! == 99 then none else some nums[2]!)

def render (i : CounterIndex) : String :=
  let ids (xs : List Nat) := String.intercalate "," (xs.map toString)
  String.intercalate "/" [ids i.members, ids i.nonMembers, String.intercalate "," (i.holes.map CounterIndex.holeText),
    toString i.count, toString i.confirmed, toString i.version]

def main (args : List String) : IO Unit := do
  for arg in args do
    let words := arg.splitOn " "
    if words.head! == "canonical" then
      IO.println (String.intercalate ";" (counterIndexRun (words.tail.map op).toArray).toList)
    else
      let mut i : Option CounterIndex := none
      let mut rows := #[]
      for word in words do
        i := match word with
        | "z" => i.map CounterIndex.zeroed
        | "cut" => i.map (fun x => x.removeRange 15 22)
        | _ => IndexOp.apply i (op word)
        rows := rows.push ((i.map render).getD "none")
      IO.println (String.intercalate ";" rows.toList)

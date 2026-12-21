import SyncCore.Types

/-!
The differential harness of the one machine's phase A (plan `2026-11-27-one-machine-phase-a-scheduler.md`, Task 2):
one of today's machines and its adapter over `SyncCore.Sched` are stepped on the same seeded inputs, and their effects
are compared step by step, up to a consistent renaming of tokens (old ↔ new, built position by position). The
generator draws from what the old machine has in flight, delivers stale and never-issued tokens on purpose, and the
summed coverage must reach a minimum for every input and effect kind, so a generator that never reaches a branch fails.
-/

namespace SyncCore.Tests.SchedEquiv

open SyncCore

/-- A 64-bit LCG. -/
structure Rng where
  seed : Nat

def Rng.next (r : Rng) : Nat × Rng :=
  let s := (r.seed * 6364136223846793005 + 1442695040888963407) % 18446744073709551616
  (s / 8589934592, ⟨s⟩)

/-- A value below `n` (0 when `n` is 0). -/
def Rng.below (r : Rng) (n : Nat) : Nat × Rng :=
  let p := r.next
  (if n == 0 then 0 else p.1 % n, p.2)

def Rng.pick {α : Type} [Inhabited α] (r : Rng) (xs : List α) : α × Rng :=
  let p := r.below xs.length
  (xs[p.1]!, p.2)

/-- What an effect puts in flight, by its token: a request, a later stage of a job, a commit, a timer, a lease. -/
inductive Kind where
  | send
  | stage
  | commit
  | timer
  | lease
  deriving DecidableEq, Repr, Inhabited

structure Item where
  token : Token
  kind : Kind
  deriving DecidableEq, Repr, Inhabited

/-- Old token ↔ new token, one pair at a time; a pair that contradicts a known one either way fails. -/
structure TokenMap where
  pairs : List (Token × Token)
  deriving Repr, Inhabited

def TokenMap.extend (m : TokenMap) (old new : Token) : Option TokenMap :=
  match m.pairs.find? (·.1 == old), m.pairs.find? (·.2 == new) with
  | some p, _ => if p.2 == new then some m else none
  | none, some _ => none
  | none, none => some { pairs := (old, new) :: m.pairs }

def TokenMap.toNew (m : TokenMap) (t : Token) : Token := ((m.pairs.find? (·.1 == t)).map (·.2)).getD t

def TokenMap.toOld (m : TokenMap) (t : Token) : Token := ((m.pairs.find? (·.2 == t)).map (·.1)).getD t

def TokenMap.extendAll (m : TokenMap) : List (Token × Token) → Option TokenMap
  | [] => some m
  | (o, n) :: rest => (m.extend o n).bind (·.extendAll rest)

/-- One of today's machines (`S`, `I`, `E`) and its adapter over the scheduler (`A`). -/
structure Domain (S I E A : Type) where
  oldInit : S
  oldStep : S → I → S × Array E
  adInit : A
  adStep : A → I → A × Array E
  tokens : E → List Token
  mapTokens : (Token → Token) → E → E
  /-- What the effect puts in flight (by its token). -/
  items : E → List Item
  /-- The tokens the effect takes out of flight (a cancel). -/
  retires : E → List Token
  renameInput : (Token → Token) → I → I
  /-- An input from what is in flight and what was delivered. -/
  gen : Rng → List Item → List Token → I × Rng
  /-- The token the input names, if any. -/
  inputToken : I → Option Token
  inputTag : I → Nat
  inputTags : Nat
  effectTag : E → Nat
  /-- The effect kinds the domain must reach. -/
  effectTags : List Nat
  /-- Inputs left out on purpose (a behaviour the owner ruled to change), judged on the old state after them; each is
  replaced by `safe`. -/
  excluded : S → I → Bool := fun _ _ => false
  safe : Option I := none

structure Coverage where
  inputs : Array Nat
  effects : Array Nat
  live : Nat
  stale : Nat
  excluded : Nat := 0
  deriving Repr, Inhabited

def Coverage.empty (inputTags effectTags : Nat) : Coverage :=
  { inputs := Array.replicate inputTags 0, effects := Array.replicate effectTags 0, live := 0, stale := 0 }

def bump (a : Array Nat) (i : Nat) : Array Nat := if i < a.size then a.set! i (a[i]! + 1) else a

def Coverage.add (a b : Coverage) : Coverage :=
  { inputs := (a.inputs.zip b.inputs).map fun p => p.1 + p.2, effects := (a.effects.zip b.effects).map fun p => p.1 + p.2,
    live := a.live + b.live, stale := a.stale + b.stale, excluded := a.excluded + b.excluded }

/-- The two effect arrays are equal up to the token map, extended position by position. -/
def sameEffects {S I E A : Type} [BEq E] (d : Domain S I E A) (m : TokenMap) (old new : Array E) : Option TokenMap :=
  if old.size != new.size then none
  else (old.toList.zip new.toList).foldl (fun acc p => acc.bind fun m =>
      let ts := d.tokens p.1
      let us := d.tokens p.2
      if ts.length != us.length then none
      else (m.extendAll (ts.zip us)).bind fun m' => if d.mapTokens m'.toOld p.2 == p.1 then some m' else none) (some m)

structure Run (S A : Type) where
  rng : Rng
  old : S
  ad : A
  inFlight : List Item
  delivered : List Token
  map : TokenMap
  cov : Coverage

def maxTag (tags : List Nat) : Nat := tags.foldl max 0 + 1

/-- One generated input on both sides. -/
def Run.step {S I E A : Type} [BEq E] [Repr I] [Repr E] (d : Domain S I E A) (seed n : Nat) (r : Run S A) :
    Except String (Run S A) :=
  let g := d.gen r.rng r.inFlight r.delivered
  let leftOut := d.excluded (d.oldStep r.old g.1).1 g.1 && d.safe.isSome
  let input := if leftOut then d.safe.getD g.1 else g.1
  let o := d.oldStep r.old input
  let a := d.adStep r.ad (d.renameInput r.map.toNew input)
  match sameEffects d r.map o.2 a.2 with
  | none => .error s!"seed {seed}, step {n}: {repr input}\n  old: {repr o.2}\n  new: {repr a.2}"
  | some m =>
    let named := d.inputToken input
    let isLive := match named with
      | some t => r.inFlight.any fun (i : Item) => i.token == t
      | none => false
    let isStale := match named with
      | some t => r.delivered.contains t
      | none => false
    let inFlight := match named with
      | some t => r.inFlight.filter fun (i : Item) => i.token != t
      | none => r.inFlight
    let delivered := match named with
      | some t => if isLive then t :: r.delivered else r.delivered
      | none => r.delivered
    let retired := o.2.toList.flatMap d.retires
    let inFlight := (inFlight.filter fun (i : Item) => !retired.contains i.token) ++ o.2.toList.flatMap d.items
    let cov := { r.cov with inputs := bump r.cov.inputs (d.inputTag input),
                            effects := o.2.foldl (fun acc e => bump acc (d.effectTag e)) r.cov.effects,
                            live := r.cov.live + (if isLive then 1 else 0),
                            stale := r.cov.stale + (if isStale then 1 else 0),
                            excluded := r.cov.excluded + (if leftOut then 1 else 0) }
    .ok { rng := g.2, old := o.1, ad := a.1, inFlight, delivered, map := m, cov }

def Run.steps {S I E A : Type} [BEq E] [Repr I] [Repr E] (d : Domain S I E A) (seed : Nat) :
    Nat → Nat → Run S A → Except String (Run S A)
  | 0, _, r => .ok r
  | fuel + 1, n, r => (r.step d seed n).bind (Run.steps d seed fuel (n + 1))

/-- One seed of `length` inputs: its coverage, or the first difference. -/
def runSeed {S I E A : Type} [BEq E] [Repr I] [Repr E] (d : Domain S I E A) (seed length : Nat) :
    Except String Coverage :=
  let start : Run S A :=
    { rng := ⟨seed⟩, old := d.oldInit, ad := d.adInit, inFlight := [], delivered := [], map := ⟨[]⟩,
      cov := Coverage.empty d.inputTags (maxTag d.effectTags) }
  (Run.steps d seed length 0 start).map (·.cov)

/-- Every seed in `1 … seeds`: the summed coverage, or the first difference. -/
def runAll {S I E A : Type} [BEq E] [Repr I] [Repr E] (d : Domain S I E A) (seeds length : Nat) :
    Except String Coverage :=
  (List.range seeds).foldl (fun acc i => acc.bind fun c => (runSeed d (i + 1) length).map c.add)
    (.ok (Coverage.empty d.inputTags (maxTag d.effectTags)))

def Coverage.ok {S I E A : Type} (d : Domain S I E A) (c : Coverage) (min : Nat) : Bool :=
  c.inputs.all (min ≤ ·) && d.effectTags.all (fun t => min ≤ c.effects[t]!) && min ≤ c.live && min ≤ c.stale

/-- The domain is equal on every seed and its coverage reaches `min` everywhere. -/
def checkDomain {S I E A : Type} [BEq E] [Repr I] [Repr E] (d : Domain S I E A) (seeds length min : Nat) : Bool :=
  match runAll d seeds length with
  | .ok c => c.ok d min
  | .error _ => false

/-- What `checkDomain` found, for the build log: the first difference, or the coverage. -/
def report {S I E A : Type} [BEq E] [Repr I] [Repr E] (d : Domain S I E A) (seeds length : Nat) : String :=
  match runAll d seeds length with
  | .ok c => s!"equal; coverage {repr c}"
  | .error e => e

end SyncCore.Tests.SchedEquiv

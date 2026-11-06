/-!
The bindings generator's fixture (never linked into the app; `BindingsFixtureTests`): the types the core's spec does
not use yet. `Int` crosses with its sign, `Option` both ways, and `Label`/`Box` are built and read from Swift alike,
`Label.blank` without fields. `Wrapped` is a structure of one field, and `Carrier` a type with a parameter, which the
spec instantiates at its `typeArgument` (`Nat` here; the core's is `Handle`).
-/

namespace BindingsFixture

inductive Label where
  | plain (n : Nat)
  | named (text : String) (count : Option Nat)
  /-- A constructor without fields in a type with fields: Swift builds it through a nullary export. -/
  | blank
  deriving Inhabited, BEq, Repr

structure Box where
  value : Int
  label : Option Label
  labels : Array Label
  deriving Inhabited, BEq, Repr

def negate (x : Int) : Int := -x

def orZero (x : Option Nat) : Nat := x.getD 0

def positive (x : Int) : Option Nat := if x > 0 then some x.toNat else none

def echo (box : Box) : Box := box

structure Wrapped where
  n : Nat
  deriving Inhabited, BEq, Repr

inductive Carrier (A : Type) where
  | empty
  | one (a : A) (w : Wrapped)
  | many (items : Array A) (o : Option A)
  deriving Inhabited, BEq, Repr

def echoCarrier (c : Carrier Nat) : Carrier Nat := c

def unwrap (w : Wrapped) : Nat := w.n

def wrapNext (w : Wrapped) : Wrapped := ⟨w.n + 1⟩

end BindingsFixture

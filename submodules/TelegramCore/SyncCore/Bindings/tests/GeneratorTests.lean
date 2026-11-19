import Bindings.Generator
import Fixture

/-!
The generator's own checks (`BindingsGeneratorTests`): building this module runs them, and a failing one fails the
build. Two spec'd types with one short name would get one Swift name (`swiftPrefix ++ shortName`), so the generator
refuses the spec, naming both.
-/

namespace GeneratorTests

inductive Label where
  | other

open Lean Meta

def collidingSpec : Bindings.BindingSpec := {
  imports := #[]
  toLean := #[``BindingsFixture.Label, ``GeneratorTests.Label]
  toSwift := #[]
  opaqueRefs := #[]
  handle := .anonymous
  functions := #[]
}

#eval show MetaM Unit from do
  let message ← try
      discard <| Bindings.model collidingSpec
      pure none
    catch e => pure (some (← e.toMessageData.toString))
  match message with
  | none => throwError "Bindings.model accepted two types with one Swift name"
  | some text =>
    unless (text.splitOn "BindingsFixture.Label").length > 1 && (text.splitOn "GeneratorTests.Label").length > 1 do
      throwError "the collision error does not name both types: {text}"

/-- A field named with a Swift keyword: its declaration and its uses as an identifier are backticked. -/
structure Guarded where
  guard : Nat

def guardedSpec : Bindings.BindingSpec := {
  imports := #[]
  toLean := #[``GeneratorTests.Guarded]
  toSwift := #[``GeneratorTests.Guarded]
  opaqueRefs := #[]
  handle := .anonymous
  functions := #[]
}

#eval show MetaM Unit from do
  let swift := Bindings.renderSwift (← Bindings.model guardedSpec)
  for expected in ["var `guard`: UInt64", "self.`guard`", "guard: "] do
    unless (swift.splitOn expected).length > 1 do
      throwError "the rendered Swift lacks {expected}:\n{swift}"
  if (swift.splitOn "var guard:").length > 1 then
    throwError "the rendered Swift declares a keyword unescaped:\n{swift}"

/-- A `List` field crosses as an array: Swift sees `[T]`, the constructor converts with `toList`, the reader with
`toArray`. -/
inductive Listed where
  | ids (items : List Nat) (flag : Bool)

def listedSpec : Bindings.BindingSpec := {
  imports := #[]
  toLean := #[``GeneratorTests.Listed]
  toSwift := #[``GeneratorTests.Listed]
  opaqueRefs := #[]
  handle := .anonymous
  functions := #[]
}

#eval show MetaM Unit from do
  let m ← Bindings.model listedSpec
  let swift := Bindings.renderSwift m
  unless (swift.splitOn "var items: [UInt64]").length > 1 do
    throwError "the rendered Swift does not cross the list as an array:\n{swift}"
  let (lean, _) := Bindings.renderLean m
  for expected in ["GeneratorTests.Listed.ids items.toList", "=> f0.toArray"] do
    unless (lean.splitOn expected).length > 1 do
      throwError "the rendered Lean lacks {expected}:\n{lean}"

-- The channel domain's types take the `Channel` prefix, unless they have it; its machine is `ChannelMachine`;
-- constructors and the account's types keep their names.
#eval show MetaM Unit from do
  let cases : List (Lean.Name × String) := [
    (`SyncCore.Channels.Input, "ChannelInput"), (`SyncCore.Channels.ChannelGroup, "ChannelGroup"),
    (`SyncCore.Channels.State, "ChannelMachine"), (`SyncCore.Channels.Input.pushed, "pushed"),
    (`SyncCore.Account.Input, "Input"), (`SyncCore.ChannelId, "ChannelId"),
    (`SyncCore.ChatList.Input, "ChatListInput"), (`SyncCore.ChatList.State, "ChatListMachine"),
    (`SyncCore.History.Input, "HistoryInput"), (`SyncCore.History.State, "HistoryMachine")]
  for (n, expected) in cases do
    unless Bindings.shortName n == expected do
      throwError "shortName {n} is {Bindings.shortName n}, not {expected}"

end GeneratorTests

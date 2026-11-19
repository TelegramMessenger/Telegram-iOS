import Bindings.Generator
import Fixture

/-! The fixture's binding spec: no handles, a prefix of its own; `Carrier` instantiated at `Nat`. -/

namespace BindingsFixture

def spec : Bindings.BindingSpec := {
  imports := #[`Fixture]
  toLean := #[``Label, ``Box, ``Wrapped, ``Carrier]
  toSwift := #[``Label, ``Box, ``Wrapped, ``Carrier]
  opaqueRefs := #[]
  handle := .anonymous
  functions := #[
    { name := ``negate, labeled := false },
    { name := ``orZero, labeled := false },
    { name := ``positive, labeled := false },
    { name := ``echo, labeled := false },
    { name := ``echoCarrier, labeled := false },
    { name := ``unwrap, labeled := false },
    { name := ``wrapNext, labeled := false }
  ]
  typeArgument := ``Nat
  exportModule := `BindingsFixtureExport
  swiftPrefix := "BindingsFixture"
  cPrefix := "bindings_fixture"
}

end BindingsFixture

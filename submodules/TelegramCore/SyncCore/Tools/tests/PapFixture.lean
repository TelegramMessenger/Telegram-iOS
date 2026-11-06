/-!
The shaker's fixture for partial applications (never linked; `ShakerPapFixtureTest`). `viaPap` passes
`List.toByteArray` as a value to a function that is not specialized, so the IR reaches it only as
`pap List.toByteArray._boxed` (in `viaPap._closed_0`), and `List.toByteArray` reads the standard library's eager
constant `ByteArray.empty`. The shaker selects that constant only if it follows `pap` edges, and finds the imported
`_boxed` wrapper they name.
-/

@[noinline] def applyToBytes (f : List UInt8 → ByteArray) (xs : List UInt8) : ByteArray := f xs

def viaPap (xs : List UInt8) : ByteArray := applyToBytes List.toByteArray xs

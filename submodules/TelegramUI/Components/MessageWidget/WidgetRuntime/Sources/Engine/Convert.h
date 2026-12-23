// WebIDL's conversion of one value, for hand-written members that take `any` and convert it themselves (roundRect's
// radii, setTransform's dictionary, Image's dimensions). The conversions are the generated glue's: those of the glue the
// context runs (Sources/Engine/QuickJS/Bindings/QuickJSConversions.cpp defines the types they are used with, either
// glue); a type it does not define is a link error.
#pragma once

#include "Sources/Engine/Interfaces.h"
#include "Sources/Engine/Value.h"

namespace wr {

/// `value` converted to T as the generated glue converts the argument `info` describes. Throws as the glue does
/// (TypeError, RangeError, Thrown).
template <class T>
T convert(Cx* ctx, const Local& value, const ArgInfo& info);

} // namespace wr

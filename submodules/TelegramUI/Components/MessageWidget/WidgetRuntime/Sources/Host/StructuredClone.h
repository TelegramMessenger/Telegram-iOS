// structuredClone (V5a plan, Task 4; HTML §2.7 "Safe passing of structured data").
#pragma once

#include <cstddef>

#include "Sources/Engine/Cx.h"

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"

namespace wr {

/// Nesting deeper than this is a DataCloneError rather than native recursion without bound.
inline constexpr size_t kMaxCloneDepth = 1000;

/// HTML's StructuredSerializeInternal and StructuredDeserialize in one pass, within this realm.
Value structuredCloneValue(Cx* ctx, const Local& value);

} // namespace wr

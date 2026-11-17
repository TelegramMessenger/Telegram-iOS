#pragma once

#include "Sources/Engine/Cx.h"
#include "Sources/DOM/Element.h"

namespace wr {

/// Creates an element of the interface its namespace and local name call for (HTML "create an element", without
/// custom elements). Atoms are borrowed.
Ref<Element> createElementNode(Cx* ctx, Document& document, Namespace ns, AtomId localName, AtomId prefix, AtomId otherNamespace);

} // namespace wr

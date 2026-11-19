#include "Sources/Events/ListenedTypes.h"

#include <new>

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Callbacks.h"
#include "Sources/Support/Errors.h"

namespace wr {

namespace {

/// The UTF-8 text of `type`. An atom's string is made without running script, so a failure can only be a stop (out of
/// memory, the engine's or the C++ string's): Aborted, after the runtime latched it.
std::string textOf(Cx* ctx, AtomId type) {
    try {
        return ctx->atomToString(type).utf8();
    } catch (const Thrown&) {
        Local failure = ctx->takeException();
        Runtime::from(ctx).throwIfFatal(ctx, failure);
        Runtime::from(ctx).stop(StopReason::Internal);
        throw Aborted{};
    } catch (const std::bad_alloc&) {
        Runtime::from(ctx).stop(StopReason::Memory);
        throw Aborted{};
    }
}

} // namespace

ListenedTypes::ListenedTypes(MemoryAccount& memory)
    : m_order(Allocator<Atom>(memory)), m_set(0, std::hash<AtomId>(), std::equal_to<AtomId>(), Allocator<AtomId>(memory)) {}

void ListenedTypes::note(Cx* ctx, AtomId type) {
    if (m_set.count(type)) {
        return;
    }
    m_order.push_back(ctx->atom(type));
    try {
        m_set.insert(type);
    } catch (...) {
        m_order.pop_back();
        throw;
    }
}

std::vector<std::string> ListenedTypes::takeIfChanged(Cx* ctx) {
    std::vector<std::string> out;
    if (!this->changed()) {
        return out;
    }
    try {
        out.reserve(m_order.size() - m_taken);
        for (size_t i = m_taken; i < m_order.size(); i++) {
            out.push_back(textOf(ctx, m_order[i].id()));
        }
    } catch (const std::bad_alloc&) {
        // The list's own allocation: the stop the header promises, latched first.
        Runtime::from(ctx).stop(StopReason::Memory);
        throw Aborted{};
    }
    // Only once every text was made: a failure takes nothing.
    m_taken = m_order.size();
    return out;
}

} // namespace wr

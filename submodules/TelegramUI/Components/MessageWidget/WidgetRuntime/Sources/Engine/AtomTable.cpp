#include "Sources/Engine/AtomTable.h"

#include <new>

#include "Sources/Engine/Cx.h"
#include "Sources/Runtime/Runtime.h"

namespace wr {

namespace {

/// FNV-1a over the UTF-16 code units, whatever the storage.
size_t hashOf(const StringView& v) {
    uint64_t h = 1469598103934665603ull;
    for (uint32_t i = 0; i < v.length; i++) {
        const uint16_t c = v.latin1 ? v.latin1[i] : v.utf16[i];
        h = (h ^ (c & 0xFF)) * 1099511628211ull;
        h = (h ^ (c >> 8)) * 1099511628211ull;
    }
    return size_t(h);
}

bool sameUnits(const StringView& a, const StringView& b) {
    if (a.length != b.length) {
        return false;
    }
    for (uint32_t i = 0; i < a.length; i++) {
        const uint16_t x = a.latin1 ? a.latin1[i] : a.utf16[i];
        const uint16_t y = b.latin1 ? b.latin1[i] : b.utf16[i];
        if (x != y) {
            return false;
        }
    }
    return true;
}

} // namespace

AtomTable::AtomTable(MemoryAccount& memory)
    : m_entries(Allocator<Entry>(memory)), m_free(Allocator<AtomId>(memory)),
      m_index(16, std::hash<size_t>(), std::equal_to<size_t>(), Allocator<std::pair<const size_t, AtomId>>(memory)) {
    // Id 0 is kNullAtom: never an entry.
    m_entries.emplace_back();
}

AtomTable::~AtomTable() {
    this->dropEngineKeys();
}

AtomId AtomTable::intern(const String& text) {
    const StringView view = text.view();
    const size_t hash = hashOf(view);
    auto [first, last] = m_index.equal_range(hash);
    for (auto it = first; it != last; ++it) {
        Entry& entry = m_entries[it->second];
        if (sameUnits(entry.text.view(), view)) {
            entry.refs++;
            return it->second;
        }
    }
    // Room first (each can fail at the memory limit), then the entry.
    AtomId id;
    if (m_free.empty()) {
        m_entries.emplace_back();
        try {
            // Room in the free list for every id, so release() never allocates.
            m_free.reserve(m_entries.size());
        } catch (...) {
            m_entries.pop_back();
            throw;
        }
        id = AtomId(m_entries.size() - 1);
    } else {
        id = m_free.back();
        m_free.pop_back();
    }
    try {
        m_index.emplace(hash, id);
    } catch (...) {
        m_free.push_back(id);
        throw;
    }
    Entry& entry = m_entries[id];
    entry.text = text;
    entry.hash = hash;
    entry.refs = 1;
    entry.engineKey = 0;
    m_live++;
    return id;
}

void AtomTable::release(AtomId id) {
    if (m_shutDown) {
        return;
    }
    Entry& entry = m_entries[id];
    if (--entry.refs > 0) {
        return;
    }
    auto [first, last] = m_index.equal_range(entry.hash);
    for (auto it = first; it != last; ++it) {
        if (it->second == id) {
            m_index.erase(it);
            break;
        }
    }
    if (entry.engineKey && m_releaseKey) {
        m_releaseKey(entry.engineKey);
    }
    entry = Entry{};
    m_live--;
    m_free.push_back(id);   // within the room intern() reserved

}

void AtomTable::dropEngineKeys() {
    for (Entry& entry : m_entries) {
        if (entry.engineKey && m_releaseKey) {
            m_releaseKey(entry.engineKey);
        }
        entry.engineKey = 0;
    }
    m_releaseKey = nullptr;
}

void AtomTable::shutDown() {
    this->dropEngineKeys();
    // Swapped with empty ones, so their memory is given back now (clear() would keep it).
    Vector<Entry>(m_entries.get_allocator()).swap(m_entries);
    Vector<AtomId>(m_free.get_allocator()).swap(m_free);
    Index(0, std::hash<size_t>(), std::equal_to<size_t>(), m_index.get_allocator()).swap(m_index);
    m_live = 0;
    m_shutDown = true;
}

// Atom (Sources/Engine/Atom.h): names through the runtime's table.

Atom Atom::fromString(Cx* ctx, const String& s) {
    AtomTable& table = ctx->runtime().atoms();
    return Atom::adoptId(table, table.intern(s));
}

Atom Atom::fromUTF8(Cx* ctx, std::string_view utf8) {
    return Atom::fromString(ctx, String::fromUTF8(ctx, utf8));
}

void Atom::retainIn(AtomTable& table, AtomId id) { table.retain(id); }

// Cx's names (Sources/Engine/Cx.h): the table's, whatever the engine.

Atom Cx::atomFromValue(const Local& value) { return Atom::fromString(this, this->toString(value)); }

String Cx::atomToString(AtomId atom) { return this->runtime().atoms().text(atom); }

Local Cx::atomToValue(AtomId atom) { return this->string(this->atomToString(atom)); }

Atom Cx::atom(AtomId atom) {
    AtomTable& table = this->runtime().atoms();
    table.retain(atom);
    return Atom::adoptId(table, atom);
}

AtomId Cx::tableAtom(uint16_t id) { return this->runtime().tableAtom(id); }
void Atom::releaseIn(AtomTable& table, AtomId id) { table.release(id); }

} // namespace wr

// The runtime's name table (spec §6): every name a DOM or host structure keeps (element and attribute names, event
// types, the reflected and event-handler names) is interned here, one counted entry per name, its text charged to the
// memory account. An Atom's id is the table's. Each backend keeps its own property key per entry (QuickJS: a JSAtom),
// made at first use and released with the entry.
#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <unordered_map>

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/Memory.h"
#include "Sources/Engine/String.h"
#include "Sources/Support/Allocator.h"

namespace wr {

class AtomTable {
public:
    explicit AtomTable(MemoryAccount& memory);
    ~AtomTable();
    AtomTable(const AtomTable&) = delete;
    AtomTable& operator=(const AtomTable&) = delete;

    /// The id of the name `text`, counted (one more reference). A latin1 and a UTF-16 spelling of one text are one
    /// name. Throws std::bad_alloc when the account refuses an entry (the widget has then stopped, Memory).
    AtomId intern(const String& text);
    void retain(AtomId id) {
        if (!m_shutDown) {
            m_entries[id].refs++;
        }
    }
    void release(AtomId id);
    /// The name's text (shared with the entry).
    const String& text(AtomId id) const { return m_entries[id].text; }
    /// The live entries.
    size_t count() const { return m_live; }

    /// Backends: the engine's property key of an entry, 0 before it has one.
    uint32_t engineKey(AtomId id) const { return m_entries[id].engineKey; }
    void setEngineKey(AtomId id, uint32_t key) { m_entries[id].engineKey = key; }
    /// Backends: what releases a key when its entry goes.
    void setEngineKeyRelease(std::function<void(uint32_t)> release) { m_releaseKey = std::move(release); }
    /// Releases every engine key now (the engine is about to go); later entries get none.
    void dropEngineKeys();
    /// Backends: the engine's memory is about to go while its last finalizers may still release names: the keys and
    /// the entries are freed now, and every later retain or release does nothing.
    void shutDown();

private:
    struct Entry {
        String text;
        size_t hash = 0;
        uint32_t refs = 0;
        uint32_t engineKey = 0;
    };
    using Index = std::unordered_multimap<size_t, AtomId, std::hash<size_t>, std::equal_to<size_t>, Allocator<std::pair<const size_t, AtomId>>>;

    Vector<Entry> m_entries;
    Vector<AtomId> m_free;
    Index m_index;
    size_t m_live = 0;
    bool m_shutDown = false;
    std::function<void(uint32_t)> m_releaseKey;
};

} // namespace wr

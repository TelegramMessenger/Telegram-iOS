// A name of the runtime's name table (Sources/Engine/AtomTable.h), held as its id with the table that counts it:
// copying and destroying need no context, so a payload or host state stores one as is.
#pragma once

#include <cstdint>
#include <string_view>
#include <utility>


namespace wr {

class AtomTable;
class Cx;
class String;

/// A name's id, borrowed (no count): what a signature passes when the caller holds the name. kNullAtom is no name.
using AtomId = uint32_t;
inline constexpr AtomId kNullAtom = 0;

class Atom {
public:
    Atom() = default;
    /// The name in the context's runtime's table. Throws std::bad_alloc at the memory limit.
    static Atom fromString(Cx* ctx, const String& s);
    static Atom fromUTF8(Cx* ctx, std::string_view utf8);
    Atom(const Atom& other) : m_table(other.m_table), m_id(other.m_id) {
        if (m_table) {
            retainIn(*m_table, m_id);
        }
    }
    Atom(Atom&& other) noexcept : m_table(other.m_table), m_id(other.m_id) {
        other.m_table = nullptr;
        other.m_id = 0;
    }
    Atom& operator=(Atom other) noexcept {
        std::swap(m_table, other.m_table);
        std::swap(m_id, other.m_id);
        return *this;
    }
    ~Atom() {
        if (m_table) {
            releaseIn(*m_table, m_id);
        }
    }
    uint32_t id() const { return m_id; }
    /// No name (the default).
    bool isNull() const { return m_id == 0; }
    bool operator==(const Atom& other) const { return m_id == other.m_id; }
    /// Takes over a reference `table` counted for `id`.
    static Atom adoptId(AtomTable& table, uint32_t id) {
        Atom a;
        a.m_table = &table;
        a.m_id = id;
        return a;
    }

private:
    static void retainIn(AtomTable& table, AtomId id);
    static void releaseIn(AtomTable& table, AtomId id);

    AtomTable* m_table = nullptr;
    uint32_t m_id = 0;
};

} // namespace wr

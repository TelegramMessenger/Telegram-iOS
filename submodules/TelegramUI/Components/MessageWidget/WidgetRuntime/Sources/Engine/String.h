// The runtime's strings (WebIDL DOMString and USVString) and their views, in the runtime's own storage
// (Sources/Engine/String.cpp).
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>
#include <utility>

#include "Sources/Engine/Memory.h"
#include "Sources/Engine/Value.h"

namespace wr {

/// A string's characters in place: exactly one of latin1 (one byte per code unit) and utf16 is set, except for the
/// empty view; length is in UTF-16 code units.
struct StringView {
    const uint8_t* latin1 = nullptr;
    const uint16_t* utf16 = nullptr;
    uint32_t length = 0;
};

/// The runtime's string (spec §6): latin1 or UTF-16 code units, as the engines' are, in a reference-counted buffer of
/// the runtime's memory account. Copies share the buffer; a default String is "" with none. Each backend converts at
/// its boundary (QuickJS: Sources/Engine/QuickJS/QuickJSValues.cpp): a backend whose engine heap is the account
/// (QuickJS) may make a String that views an engine string's characters and holds a counted reference to it (borrow),
/// so a string script and the DOM share is one string, counted once; any other copies. Not thread-safe: a String stays
/// on its runtime's thread, and goes before its runtime.
class String {
public:
    String() = default;
    String(const String& other) noexcept : m_buffer(other.m_buffer) {
        if (m_buffer) {
            m_buffer->refs++;
        }
    }
    String(String&& other) noexcept : m_buffer(other.m_buffer) { other.m_buffer = nullptr; }
    String& operator=(String other) noexcept {
        std::swap(m_buffer, other.m_buffer);
        return *this;
    }
    ~String() { this->release(); }

    /// UTF-8 decoded as QuickJS decodes it: a surrogate's 3-byte (WTF-8) sequence is that unit, and each invalid byte is
    /// one U+FFFD. Throws std::bad_alloc when the account refuses the buffer (the widget has then stopped, Memory).
    static String fromUTF8(Cx* ctx, std::string_view utf8);
    static String fromUTF16(Cx* ctx, const char16_t* units, size_t length);
    /// Backends: a copy of `view`'s units, latin1 or UTF-16 as they are, in `account`.
    static String fromView(MemoryAccount& account, const StringView& view);
    /// Backends: a String over `view`, the characters of the engine string `twin` of `heap`, without copying them: the
    /// buffer holds a counted reference to `twin` (taken here), which is also its engine twin. Only where the engine's
    /// heap is `account` (the characters are counted there already) and an engine string's characters never move or
    /// change while a reference is held (QuickJS appends in place only to a string nothing else references).
    static String borrow(MemoryAccount& account, Heap& heap, const ValueBits& twin, const StringView& view);
    /// Backends: the engine string of `heap` these characters were copied from or into (a counted reference the
    /// buffer holds), so a String that goes back to the engine gives the same string rather than a copy: one engine
    /// string however many DOM values share it. Nothing for the empty String or another heap's.
    const ValueBits* engineTwin(const Heap& heap) const;
    /// Backends: remembers `bits` (its reference taken) as the twin, unless the buffer has one already.
    void setEngineTwin(Heap& heap, const ValueBits& bits) const;

    uint32_t length() const { return m_buffer ? m_buffer->length : 0; }
    /// Whether the two are one stored value: copies share their buffer, two equal strings made apart do not (the empty
    /// String shares with every empty one).
    bool sharesBuffer(const String& other) const { return m_buffer == other.m_buffer; }
    bool empty() const { return this->length() == 0; }
    char16_t at(uint32_t index) const;
    /// The characters, without copying (the empty view for the default).
    StringView view() const;
    /// Compares the characters (strings of different lengths compare nothing).
    bool equals(Cx* ctx, const String& other) const;
    bool equalsASCII(std::string_view ascii) const;
    bool equalsIgnoringASCIICase(std::string_view ascii) const;
    String substring(Cx* ctx, uint32_t start, uint32_t end) const;
    String concat(Cx* ctx, const String& other) const;
    /// UTF-8; a lone surrogate becomes its 3-byte WTF-8 sequence.
    std::string utf8() const { return this->utf8Prefix(SIZE_MAX, nullptr); }
    /// UTF-8 for the HTML parser: a lone surrogate becomes one U+FFFD (EF BF BD) rather than WTF-8, which gumbo would
    /// reject byte by byte into three U+FFFD. Same byte count as utf8() for every character (a lone surrogate is three
    /// bytes either way).
    std::string utf8ForParse() const { return this->utf8Prefix(SIZE_MAX, nullptr, true); }
    /// The longest prefix of utf8() that is at most `maxBytes` and ends at a character boundary, converting only that
    /// much; *cut (when given) says whether anything was left out. `replaceLoneSurrogates` makes a lone surrogate one
    /// U+FFFD (for the parser) rather than WTF-8.
    std::string utf8Prefix(size_t maxBytes, bool* cut, bool replaceLoneSurrogates = false) const;

private:
    struct Buffer {
        MemoryAccount* account;
        size_t bytes;
        uint32_t refs;
        uint32_t length;
        bool latin1;
        /// The engine twin (engineTwin), none while twinHeap is null.
        Heap* twinHeap;
        ValueBits twin;
        /// The units: after the header (an owned buffer), or the twin's own characters (borrow).
        void* units;
        uint8_t* latin1Units() { return static_cast<uint8_t*>(units); }
        uint16_t* utf16Units() { return static_cast<uint16_t*>(units); }
    };
    static_assert(sizeof(Buffer) % alignof(uint16_t) == 0, "the units follow the header");
    /// A buffer of `length` units (none for 0); throws std::bad_alloc when the account refuses it.
    static String make(MemoryAccount& account, uint32_t length, bool latin1);
    void release() noexcept;

    Buffer* m_buffer = nullptr;
};

/// Where an error was thrown (Cx::errorLocation): its first frame that has a location.
struct ErrorLocation {
    /// The empty string when there is no location.
    String filename;
    uint32_t lineno = 0;
    uint32_t colno = 0;
};

/// WebIDL USVString: lone surrogates became U+FFFD on conversion.
class USVString : public String {
public:
    USVString() = default;
    explicit USVString(String s) : String(std::move(s)) {}
};

/// [LegacyNullToEmptyString] DOMString: null converted to "".
class LegacyNullToEmptyString : public String {
public:
    LegacyNullToEmptyString() = default;
    explicit LegacyNullToEmptyString(String s) : String(std::move(s)) {}
};

} // namespace wr

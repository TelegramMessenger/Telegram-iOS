// The runtime's own string storage (Sources/Engine/String.h, spec §6): no engine is involved.
#include "Sources/Engine/String.h"

#include <algorithm>
#include <cstring>
#include <new>

#include "Sources/Engine/Heap.h"
#include "Sources/Support/Errors.h"

namespace wr {

namespace {

/// The longest string an engine holds (QuickJS's JS_STRING_LEN_MAX).
constexpr size_t kMaxLength = (size_t(1) << 30) - 1;

/// One code point of UTF-8 at `p` (before `end`), as QuickJS's utf8_decode_len reads it: WHATWG's decoder, but a
/// surrogate's 3-byte sequence is accepted as that code point; an invalid or truncated sequence is U+FFFD and consumes
/// one byte.
uint32_t decodeUTF8(const uint8_t* p, const uint8_t* end, const uint8_t** next) {
    const uint32_t c = *p;
    const size_t available = size_t(end - p);
    *next = p + 1;
    if (c < 0x80) {
        return c;
    }
    auto continuation = [&](size_t i, uint8_t lower, uint8_t upper) { return i < available && p[i] >= lower && p[i] <= upper; };
    if (c >= 0xC2 && c <= 0xDF) {
        if (continuation(1, 0x80, 0xBF)) {
            *next = p + 2;
            return ((c - 0xC0) << 6) + (p[1] - 0x80);
        }
    } else if (c >= 0xE0 && c <= 0xEF) {
        if (continuation(1, c == 0xE0 ? 0xA0 : 0x80, 0xBF) && continuation(2, 0x80, 0xBF)) {
            *next = p + 3;
            return ((c - 0xE0) << 12) + ((p[1] - 0x80) << 6) + (p[2] - 0x80);
        }
    } else if (c >= 0xF0 && c <= 0xF4) {
        const uint8_t lower = c == 0xF0 ? 0x90 : 0x80;
        const uint8_t upper = c == 0xF4 ? 0x8F : 0xBF;
        if (continuation(1, lower, upper) && continuation(2, 0x80, 0xBF) && continuation(3, 0x80, 0xBF)) {
            *next = p + 4;
            return ((c - 0xF0) << 18) + ((p[1] - 0x80) << 12) + ((p[2] - 0x80) << 6) + (p[3] - 0x80);
        }
    }
    return 0xFFFD;
}

} // namespace

String String::make(MemoryAccount& account, uint32_t length, bool latin1) {
    String s;
    if (length == 0) {
        return s;
    }
    const size_t bytes = sizeof(Buffer) + size_t(length) * (latin1 ? 1 : 2);
    void* memory = allocateReported(account, bytes);
    if (!memory) {
        throw std::bad_alloc();
    }
    s.m_buffer = new (memory) Buffer{&account, bytes, 1, length, latin1, nullptr, ValueBits{}, nullptr};
    s.m_buffer->units = s.m_buffer + 1;
    return s;
}

String String::borrow(MemoryAccount& account, Heap& heap, const ValueBits& twin, const StringView& view) {
    String s;
    if (view.length == 0) {
        return s;
    }
    void* memory = allocateReported(account, sizeof(Buffer));
    if (!memory) {
        throw std::bad_alloc();
    }
    void* units = view.latin1 ? static_cast<void*>(const_cast<uint8_t*>(view.latin1)) : static_cast<void*>(const_cast<uint16_t*>(view.utf16));
    s.m_buffer = new (memory) Buffer{&account, sizeof(Buffer), 1, view.length, view.latin1 != nullptr, &heap, twin, units};
    heap.retain(twin);
    return s;
}

void String::release() noexcept {
    if (m_buffer && --m_buffer->refs == 0) {
        Buffer* buffer = m_buffer;
        if (buffer->twinHeap) {
            buffer->twinHeap->release(buffer->twin);
        }
        deallocateReported(*buffer->account, buffer, buffer->bytes);
    }
    m_buffer = nullptr;
}

String String::fromUTF8(Cx* ctx, std::string_view utf8) {
    const uint8_t* const begin = reinterpret_cast<const uint8_t*>(utf8.data());
    const uint8_t* const end = begin + utf8.size();
    // The units and whether every one fits a byte, as QuickJS's utf8_scan finds them.
    size_t length = 0;
    bool narrow = true;
    for (const uint8_t* p = begin; p < end;) {
        const uint8_t* next = nullptr;
        const uint32_t c = decodeUTF8(p, end, &next);
        length += c > 0xFFFF ? 2 : 1;
        narrow = narrow && c <= 0xFF;
        p = next;
    }
    if (length > kMaxLength) {
        throw RangeError{"invalid string length"};
    }
    String s = make(memoryOf(ctx), uint32_t(length), narrow);
    if (!s.m_buffer) {
        return s;
    }
    size_t i = 0;
    for (const uint8_t* p = begin; p < end;) {
        const uint8_t* next = nullptr;
        const uint32_t c = decodeUTF8(p, end, &next);
        if (narrow) {
            s.m_buffer->latin1Units()[i++] = uint8_t(c);
        } else if (c > 0xFFFF) {
            s.m_buffer->utf16Units()[i++] = uint16_t(0xD800 + ((c - 0x10000) >> 10));
            s.m_buffer->utf16Units()[i++] = uint16_t(0xDC00 + ((c - 0x10000) & 0x3FF));
        } else {
            s.m_buffer->utf16Units()[i++] = uint16_t(c);
        }
        p = next;
    }
    return s;
}

String String::fromUTF16(Cx* ctx, const char16_t* units, size_t length) {
    if (length > kMaxLength) {
        throw RangeError{"invalid string length"};
    }
    String s = make(memoryOf(ctx), uint32_t(length), false);
    if (s.m_buffer) {
        std::memcpy(s.m_buffer->utf16Units(), units, length * 2);
    }
    return s;
}

String String::fromView(MemoryAccount& account, const StringView& view) {
    String s = make(account, view.length, view.latin1 != nullptr || view.length == 0);
    if (s.m_buffer) {
        if (view.latin1) {
            std::memcpy(s.m_buffer->latin1Units(), view.latin1, view.length);
        } else {
            std::memcpy(s.m_buffer->utf16Units(), view.utf16, size_t(view.length) * 2);
        }
    }
    return s;
}

const ValueBits* String::engineTwin(const Heap& heap) const {
    return m_buffer && m_buffer->twinHeap == &heap ? &m_buffer->twin : nullptr;
}

void String::setEngineTwin(Heap& heap, const ValueBits& bits) const {
    if (!m_buffer || m_buffer->twinHeap) {
        return;
    }
    heap.retain(bits);
    m_buffer->twinHeap = &heap;
    m_buffer->twin = bits;
}

StringView String::view() const {
    if (!m_buffer) {
        return StringView{};
    }
    return m_buffer->latin1 ? StringView{m_buffer->latin1Units(), nullptr, m_buffer->length}
                            : StringView{nullptr, m_buffer->utf16Units(), m_buffer->length};
}

String String::substring(Cx* ctx, uint32_t start, uint32_t end) const {
    end = std::min(end, this->length());
    if (start >= end) {
        return String();
    }
    if (start == 0 && end == this->length()) {
        return *this;
    }
    const StringView v = this->view();
    StringView part = v.latin1 ? StringView{v.latin1 + start, nullptr, end - start} : StringView{nullptr, v.utf16 + start, end - start};
    return fromView(memoryOf(ctx), part);
}

String String::concat(Cx* ctx, const String& other) const {
    if (other.empty()) {
        return *this;
    }
    if (this->empty()) {
        return other;
    }
    const size_t length = size_t(this->length()) + other.length();
    if (length > kMaxLength) {
        throw RangeError{"invalid string length"};
    }
    const StringView a = this->view(), b = other.view();
    const bool latin1 = a.latin1 && b.latin1;
    String s = make(memoryOf(ctx), uint32_t(length), latin1);
    if (latin1) {
        std::memcpy(s.m_buffer->latin1Units(), a.latin1, a.length);
        std::memcpy(s.m_buffer->latin1Units() + a.length, b.latin1, b.length);
    } else {
        uint16_t* out = s.m_buffer->utf16Units();
        for (uint32_t i = 0; i < a.length; i++) {
            *out++ = a.latin1 ? a.latin1[i] : a.utf16[i];
        }
        for (uint32_t i = 0; i < b.length; i++) {
            *out++ = b.latin1 ? b.latin1[i] : b.utf16[i];
        }
    }
    return s;
}

char16_t String::at(uint32_t index) const {
    StringView v = this->view();
    if (index >= v.length) {
        return 0;
    }
    return v.latin1 ? char16_t(v.latin1[index]) : char16_t(v.utf16[index]);
}

bool String::equals(Cx* ctx, const String& other) const {
    StringView a = this->view(), b = other.view();
    if (a.length != b.length) {
        return false;
    }
    for (uint32_t i = 0; i < a.length; i++) {
        char16_t x = a.latin1 ? a.latin1[i] : a.utf16[i];
        char16_t y = b.latin1 ? b.latin1[i] : b.utf16[i];
        if (x != y) {
            return false;
        }
    }
    return true;
}

bool String::equalsASCII(std::string_view ascii) const {
    StringView v = this->view();
    if (v.length != ascii.size()) {
        return false;
    }
    for (uint32_t i = 0; i < v.length; i++) {
        char16_t c = v.latin1 ? v.latin1[i] : v.utf16[i];
        if (c != char16_t(static_cast<unsigned char>(ascii[i]))) {
            return false;
        }
    }
    return true;
}

bool String::equalsIgnoringASCIICase(std::string_view ascii) const {
    auto lower = [](char16_t c) -> char16_t { return c >= 'A' && c <= 'Z' ? char16_t(c + 32) : c; };
    StringView v = this->view();
    if (v.length != ascii.size()) {
        return false;
    }
    for (uint32_t i = 0; i < v.length; i++) {
        char16_t c = v.latin1 ? v.latin1[i] : v.utf16[i];
        if (lower(c) != lower(char16_t(static_cast<unsigned char>(ascii[i])))) {
            return false;
        }
    }
    return true;
}

std::string String::utf8Prefix(size_t maxBytes, bool* cut, bool replaceLoneSurrogates) const {
    StringView v = this->view();
    std::string out;
    out.reserve(std::min<size_t>(v.length, maxBytes));
    uint32_t i = 0;
    for (; i < v.length; i++) {
        uint32_t c = v.latin1 ? v.latin1[i] : v.utf16[i];
        bool pair = !v.latin1 && c >= 0xD800 && c <= 0xDBFF && i + 1 < v.length && v.utf16[i + 1] >= 0xDC00 && v.utf16[i + 1] <= 0xDFFF;
        if (pair) {
            c = 0x10000 + ((c - 0xD800) << 10) + (v.utf16[i + 1] - 0xDC00);
        } else if (replaceLoneSurrogates && c >= 0xD800 && c <= 0xDFFF) {
            // A lone surrogate becomes one U+FFFD (still three bytes, so the byte count is unchanged).
            c = 0xFFFD;
        }
        size_t bytes = c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4;
        if (out.size() + bytes > maxBytes) {
            break;
        }
        if (pair) {
            i++;
        }
        if (c < 0x80) {
            out += char(c);
        } else if (c < 0x800) {
            out += char(0xC0 | (c >> 6));
            out += char(0x80 | (c & 0x3F));
        } else if (c < 0x10000) {
            out += char(0xE0 | (c >> 12));
            out += char(0x80 | ((c >> 6) & 0x3F));
            out += char(0x80 | (c & 0x3F));
        } else {
            out += char(0xF0 | (c >> 18));
            out += char(0x80 | ((c >> 12) & 0x3F));
            out += char(0x80 | ((c >> 6) & 0x3F));
            out += char(0x80 | (c & 0x3F));
        }
    }
    if (cut) {
        *cut = i < v.length;
    }
    return out;
}

} // namespace wr

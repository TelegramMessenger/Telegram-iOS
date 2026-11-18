#include "Sources/Engine/Convert.h"
#include "Sources/Host/Blob.h"

#include <algorithm>

#include "Generated/Bindings.h"
#include "Sources/Host/Encoding.h"
#include "Sources/Host/Sequences.h"
#include "Sources/Support/Errors.h"

namespace wr {

namespace {

/// File API: a type of code units U+0020–U+007E only, ASCII-lowercased; anything else is "". A new string value, in the
/// JS heap: the input itself when it is lowercase already.
Local checkedType(Cx* ctx, const String& type) {
    const uint32_t n = type.length();
    bool lowercase = true;
    for (uint32_t i = 0; i < n; i++) {
        const char16_t c = type.at(i);
        if (c < 0x20 || c > 0x7E) {
            return ctx->string(String::fromUTF8(ctx, ""));
        }
        lowercase = lowercase && !(c >= 'A' && c <= 'Z');
    }
    if (lowercase) {
        return ctx->string(type);
    }
    Text16 out{Allocator<char16_t>(ctx)};
    out.reserve(n);
    for (uint32_t i = 0; i < n; i++) {
        const char16_t c = type.at(i);
        out.push_back(c >= 'A' && c <= 'Z' ? char16_t(c + 32) : c);
    }
    return ctx->string(String::fromUTF16(ctx, out.data(), out.size()));
}

Value resolvedWith(Cx* ctx, const Local& value) {
    PromiseCapability capability = ctx->newPromise();
    const Local argv[1] = {value};
    ctx->call(capability.resolve, ctx->undefined(), argv);
    return capability.promise;
}

/// A relative slice index (File API's slice steps).
uint64_t relative(std::optional<int64_t> index, uint64_t size, uint64_t fallback) {
    if (!index) {
        return fallback;
    }
    if (*index < 0) {
        return uint64_t(std::max<int64_t>(int64_t(size) + *index, 0));
    }
    return std::min<uint64_t>(uint64_t(*index), size);
}

} // namespace

Blob::Blob(Cx* ctx, const Local& type) : m_bytes(Allocator<uint8_t>(ctx)) {
    m_type.set(*this, type);
}

Ref<Blob> Blob::construct(Cx* ctx, std::optional<Value> blobParts, std::optional<Value> options) {
    Local type = ctx->string(String::fromUTF8(ctx, ""));
    if (options && ctx->isObject(*options)) {
        const Local value = ctx->get(*options, "type");
        if (!ctx->isUndefined(value)) {
            type = checkedType(ctx, convert<String>(ctx, value, ArgInfo{"Blob", "constructor", 1}));
        }
    }
    Ref<Blob> blob = create<Blob>(ctx, idl::kBlob, ctx, type);
    if (!blobParts || ctx->isUndefined(*blobParts)) {
        return blob;
    }
    std::optional<std::vector<Value>> parts =
        ctx->isObject(*blobParts) ? sequenceValues(ctx, *blobParts, "Blob") : std::nullopt;
    if (!parts) {
        throw TypeError{"Blob: the parts are not a sequence."};
    }
    for (const Value& part : *parts) {
        if (Blob* other = unwrap<Blob>(ctx, part, idl::kBlob)) {
            blob->m_bytes.insert(blob->m_bytes.end(), other->m_bytes.begin(), other->m_bytes.end());
        } else if (ctx->isArrayBuffer(part) || ctx->typedArray(part) || ctx->isDataView(part)) {
            const ByteSpan span = bufferSourceBytes(ctx, part, "Blob");
            if (span.data) {
                blob->m_bytes.insert(blob->m_bytes.end(), span.data, span.data + span.size);
            }
        } else {
            const USVString text = convert<USVString>(ctx, part, ArgInfo{"Blob", "constructor", 0});
            encodeUTF8(text, blob->m_bytes);
        }
    }
    return blob;
}

Ref<Blob> Blob::slice(Cx* ctx, std::optional<int64_t> start, std::optional<int64_t> end, std::optional<String> contentType) {
    const uint64_t size = m_bytes.size();
    const uint64_t from = relative(start, size, 0);
    const uint64_t to = relative(end, size, size);
    const Local type = contentType ? checkedType(ctx, *contentType) : ctx->string(String::fromUTF8(ctx, ""));
    Ref<Blob> sliced = create<Blob>(ctx, idl::kBlob, ctx, type);
    if (to > from) {
        sliced->m_bytes.assign(m_bytes.begin() + ptrdiff_t(from), m_bytes.begin() + ptrdiff_t(to));
    }
    return sliced;
}

Value Blob::text(Cx* ctx) {
    Text16 out{Allocator<char16_t>(ctx)};
    decodeUTF8WithoutBOM(m_bytes.data(), m_bytes.size(), out);
    // File API reads with "UTF-8 decode", which drops a leading BOM.
    if (!out.empty() && out.front() == 0xFEFF) {
        out.erase(out.begin());
    }
    return resolvedWith(ctx, ctx->string(String::fromUTF16(ctx, out.data(), out.size())));
}

Value Blob::arrayBuffer(Cx* ctx) {
    return resolvedWith(ctx, ctx->newArrayBufferCopy(std::span<const uint8_t>(m_bytes.data(), m_bytes.size())));
}

} // namespace wr

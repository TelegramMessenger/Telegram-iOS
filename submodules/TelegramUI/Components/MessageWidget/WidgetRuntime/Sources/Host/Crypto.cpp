#include "Sources/Host/Crypto.h"

#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Errors.h"

namespace wr {

Value Crypto::getRandomValues(Cx* ctx, Value array) {
    const std::optional<TypedArrayView> view = ctx->typedArray(array);
    if (!view) {
        if (ctx->isDataView(array)) {
            throw DOMError{"TypeMismatchError", "getRandomValues takes an integer typed array."};
        }
        throw TypeError{"getRandomValues: the argument is not a typed array."};
    }
    if (view->kind == TypedArrayKind::Float16 || view->kind == TypedArrayKind::Float32 || view->kind == TypedArrayKind::Float64) {
        throw DOMError{"TypeMismatchError", "getRandomValues takes an integer typed array."};
    }
    const size_t length = view->length * view->elementSize;
    if (length > kMaxRandomBytes) {
        throw DOMError{"QuotaExceededError", "getRandomValues fills at most 65536 bytes."};
    }
    const std::span<uint8_t> bytes = ctx->bufferSourceBytes(view->buffer).bytes;
    if (!bytes.empty() && view->byteOffset + length <= bytes.size()) {
        Runtime::from(ctx).host().randomBytes(bytes.data() + view->byteOffset, length);
    }
    return array;
}

String Crypto::randomUUID(Cx* ctx) {
    uint8_t bytes[16];
    Runtime::from(ctx).host().randomBytes(bytes, sizeof(bytes));
    bytes[6] = uint8_t((bytes[6] & 0x0f) | 0x40);
    bytes[8] = uint8_t((bytes[8] & 0x3f) | 0x80);
    static constexpr char kHex[] = "0123456789abcdef";
    char text[37];
    size_t at = 0;
    for (size_t i = 0; i < sizeof(bytes); i++) {
        if (i == 4 || i == 6 || i == 8 || i == 10) {
            text[at++] = '-';
        }
        text[at++] = kHex[bytes[i] >> 4];
        text[at++] = kHex[bytes[i] & 15];
    }
    return String::fromUTF8(ctx, std::string_view(text, at));
}

} // namespace wr

#include "Sources/Host/Sequences.h"

#include <string>

#include "Sources/Support/Errors.h"

namespace wr {

std::optional<std::vector<Value>> sequenceValues(Cx* ctx, const Local& object, const char* what, size_t limit) {
    const Local method = ctx->iteratorMethod(object);
    if (ctx->isNullish(method)) {
        return std::nullopt;
    }
    const Local iterator = ctx->call(method, object, {});
    if (!ctx->isObject(iterator)) {
        throw TypeError{std::string(what) + ": the iterator is not an object."};
    }
    const Local next = ctx->get(iterator, "next");
    std::vector<Value> values;
    for (;;) {
        if (values.size() == limit) {
            // IteratorClose: the iterator's return(), if it has one; what it throws propagates.
            const Local close = ctx->get(iterator, "return");
            if (!ctx->isNullish(close)) {
                ctx->call(close, iterator, {});
            }
            return values;
        }
        const Local result = ctx->call(next, iterator, {});
        if (!ctx->isObject(result)) {
            throw TypeError{std::string(what) + ": the iterator result is not an object."};
        }
        if (ctx->toBoolean(ctx->get(result, "done"))) {
            return values;
        }
        values.push_back(ctx->get(result, "value"));
    }
}

} // namespace wr

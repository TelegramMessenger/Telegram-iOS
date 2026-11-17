#include "Sources/Host/WalletArguments.h"

#include <cstdint>
#include <string>

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Host/Sequences.h"
#include "Sources/Support/Errors.h"
#include "twidget/sdk_policy.h"

namespace wr {

namespace {

/// The deepest value a check reads: a transaction (0), its messages (1), a message (2), a message's field (3).
constexpr int kDeepestRead = 3;
/// The most keys a checked object may have: a `cell` payload's type, schema, cell, network and from.
constexpr uint32_t kMaxKeys = 5;
/// The most elements a checked array may have: a transaction's messages.
constexpr int64_t kMaxElements = int64_t(twidget::sdk::MAX_WALLET_MESSAGES);
/// Longer than any string a check takes (a payload's 8,192 characters).
constexpr uint32_t kMaxStringLength = 65536;

/// A value no check can pass, whatever else it holds.
struct Refused {};

/// `Array.isArray`: an array, or a proxy whose target is one (the spec's IsArray looks through proxies; Cx::isArray
/// does not). A revoked proxy has no target and is no array here.
bool isArray(Cx* ctx, const Local& value) {
    Local current = value;
    while (!ctx->isArray(current)) {
        if (!ctx->isProxy(current)) {
            return false;
        }
        current = ctx->proxyTarget(current);
    }
    return true;
}

twidget::Json convert(Cx* ctx, const Local& value, int depth);

/// The shim's reading of a transaction's messages (checkWalletTransaction): `length` from 1 to 255, then `for…of`, so
/// the values are the array's own iterator's (through the runtime's @@iterator, which a script cannot replace), whatever
/// its indices hold. No other check takes an array, so any other array is refused whichever way it is read. One value
/// more than a transaction takes refuses it with the rest unread and the iterator closed, where the shim reads on and
/// the glue's check refuses what it posts.
twidget::Json convertArray(Cx* ctx, const Local& array, int depth) {
    // ToLength(array.length): a negative, NaN or overlong one is refused below as an out-of-range count.
    const int64_t length = ctx->toLength(ctx->get(array, "length"));
    if (length < 1 || length > kMaxElements) {
        throw Refused{};
    }
    std::optional<std::vector<Value>> values = sequenceValues(ctx, array, "TelegramWidget.wallet.sendTransaction", size_t(kMaxElements) + 1);
    if (!values || values->size() > size_t(kMaxElements)) {
        throw Refused{};
    }
    twidget::Json out = twidget::Json::array();
    for (const Value& element : *values) {
        out.push(convert(ctx, element, depth + 1));
    }
    return out;
}

twidget::Json convertObject(Cx* ctx, const Local& object, int depth) {
    // The cap before anything is converted: at most one key past it is taken.
    std::vector<Value> keys;
    ctx->forEachOwnKey(object, true, [&](const Local& key) {
        keys.push_back(Value(key));
        return keys.size() <= kMaxKeys;
    });
    if (keys.size() > kMaxKeys) {
        throw Refused{};
    }
    twidget::Json out = twidget::Json::object();
    for (const Value& key : keys) {
        const String name = ctx->toString(key);
        out.set(name.utf8(), convert(ctx, ctx->get(object, key), depth + 1));
    }
    return out;
}

twidget::Json convert(Cx* ctx, const Local& value, int depth) {
    if (ctx->isNullish(value)) {
        return twidget::Json();
    }
    if (ctx->isBoolean(value)) {
        return twidget::Json(ctx->toBoolean(value));
    }
    if (ctx->isNumber(value)) {
        return twidget::Json(ctx->toNumber(value));
    }
    if (ctx->isString(value)) {
        String text = ctx->toString(value);
        if (text.length() > kMaxStringLength) {
            throw Refused{};
        }
        // A lone surrogate becomes WTF-8, which every check that takes text refuses (not well-formed), as the shim does.
        return twidget::Json(text.utf8());
    }
    // A symbol, a bigint or a function: no check takes one, and `{}` is refused wherever one could stand.
    if (!ctx->isObject(value) || ctx->isFunction(value) || depth >= kDeepestRead) {
        return twidget::Json::object();
    }
    return isArray(ctx, value) ? convertArray(ctx, value, depth) : convertObject(ctx, value, depth);
}

} // namespace

std::optional<twidget::Json> walletArgumentJson(Cx* ctx, const Local& value) {
    if (!ctx->isObject(value) || ctx->isFunction(value)) {
        return std::nullopt;
    }
    if (isArray(ctx, value)) {
        return std::nullopt;
    }
    try {
        return convert(ctx, value, 0);
    } catch (const Refused&) {
        return std::nullopt;
    }
}

} // namespace wr

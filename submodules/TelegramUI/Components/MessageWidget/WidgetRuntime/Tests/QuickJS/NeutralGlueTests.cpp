// The value-API glue's conversions (Sources/Engine/NeutralGlue.h) against the QuickJS glue's (Glue.h), over an edge
// table: for every type and value both give the same result, or both throw the same exception.
#include <cmath>
#include <cstdio>
#include <cstring>
#include <functional>
#include <string>
#include <vector>

#include "Sources/DOM/DOM.h"
#include "Sources/Engine/NeutralGlue.h"
#include "Sources/Engine/QuickJS/Glue.h"
#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/Engine/QuickJS/QuickJSValues.h"
#include "Tests/HostHarness.h"

namespace {

const char* const kEdges[] = {
    "undefined", "null", "true", "false", "0", "-0", "1.5", "-1.5", "0.49999999999999994", "2 ** 31", "-(2 ** 31) - 1",
    "2 ** 32 + 5", "-1", "-(2 ** 32) - 1", "2 ** 53", "2 ** 53 + 2", "2 ** 63", "-(2 ** 63)", "2 ** 63 + 4096",
    "2 ** 64 + 2048", "-(2 ** 64) - 4096", "2 ** 70 + 2 ** 20", "1e300", "-1e300", "5e-324", "NaN", "Infinity", "-Infinity",
    "'12'", "' 0x1F '", "''", "'abc'", "'-0'", "'1e3'", "'\\uD800x'", "'\\uD83D\\uDE00'", "'\\uDC00'", "1n", "Symbol('s')",
    "({ valueOf() { return 7.9 } })", "({ toString() { return 'str' } })", "({ valueOf() { throw new RangeError('v') } })",
    "[]", "[1, 2]", "[255]", "(function () {})", "new Date(0)", "({})",
};

/// What a conversion gave: its text, or the exception's.
template <class T>
std::string outcome(wr::Cx* ctx, const std::function<T()>& convert, const std::function<std::string(const T&)>& show) {
    try {
        return "ok:" + show(convert());
    } catch (const wr::Thrown&) {
        return "thrown:" + ctx->toString(ctx->takeException()).utf8();
    } catch (const wr::TypeError& e) {
        return "TypeError:" + e.message;
    } catch (const wr::RangeError& e) {
        return "RangeError:" + e.message;
    }
}

std::string number(double d) {
    char buffer[64];
    std::snprintf(buffer, sizeof(buffer), "%.17g%s", d, std::signbit(d) ? "(neg)" : "");
    return buffer;
}

int g_compared = 0;

template <class T>
void compare(wr_test::HostEnv& env, const char* type, const std::function<std::string(const T&)>& show) {
    wr::Cx* ctx = env.ctx();
    const wr::ArgInfo info{"Test", "convert", 0};
    for (const char* edge : kEdges) {
        const wr::Local v = ctx->evaluate(std::string("(") + edge + ")", "<edge>", wr::ScriptKind::Classic);
        const std::string quickjs = outcome<T>(ctx, [&] { return wr::convert<T>(ctx, wr::qjs::raw(v), info); }, show);
        const std::string neutral = outcome<T>(ctx, [&] { return wr::va::convert<T>(ctx, v, info); }, show);
        g_compared++;
        if (quickjs != neutral) {
            wr_test::failures()++;
            std::printf("  %s of %s: QuickJS %s, neutral %s\n", type, edge, quickjs.c_str(), neutral.c_str());
        }
    }
}

std::string text(const wr::String& s) {
    std::string out;
    const wr::StringView view = s.view();
    char buffer[8];
    for (uint32_t i = 0; i < view.length; i++) {
        std::snprintf(buffer, sizeof(buffer), "%04x.", view.latin1 ? unsigned(view.latin1[i]) : unsigned(view.utf16[i]));
        out += buffer;
    }
    return out;
}

} // namespace

WR_TEST(testTheNeutralConversionsAreTheQuickJSOnes) {
    wr_test::HostEnv env;
    wr::Cx* ctx = env.ctx();
    g_compared = 0;
    compare<bool>(env, "boolean", [](const bool& b) { return std::string(b ? "true" : "false"); });
    compare<int8_t>(env, "byte", [](const int8_t& n) { return std::to_string(n); });
    compare<uint8_t>(env, "octet", [](const uint8_t& n) { return std::to_string(n); });
    compare<int16_t>(env, "short", [](const int16_t& n) { return std::to_string(n); });
    compare<uint16_t>(env, "unsigned short", [](const uint16_t& n) { return std::to_string(n); });
    compare<int32_t>(env, "long", [](const int32_t& n) { return std::to_string(n); });
    compare<uint32_t>(env, "unsigned long", [](const uint32_t& n) { return std::to_string(n); });
    compare<int64_t>(env, "long long", [](const int64_t& n) { return std::to_string(n); });
    compare<uint64_t>(env, "unsigned long long", [](const uint64_t& n) { return std::to_string(n); });
    compare<double>(env, "double", [](const double& d) { return number(d); });
    compare<wr::Unrestricted>(env, "unrestricted double", [](const wr::Unrestricted& d) { return number(d.value); });
    compare<wr::String>(env, "DOMString", [](const wr::String& s) { return text(s); });
    compare<wr::USVString>(env, "USVString", [](const wr::USVString& s) { return text(s); });
    compare<wr::LegacyNullToEmptyString>(env, "[LegacyNullToEmptyString] DOMString", [](const wr::LegacyNullToEmptyString& s) { return text(s); });
    compare<std::optional<wr::String>>(env, "DOMString?", [](const std::optional<wr::String>& s) { return s ? text(*s) : std::string("null"); });
    compare<std::optional<double>>(env, "double?", [](const std::optional<double>& d) { return d ? number(*d) : std::string("null"); });
    const wr::ArgInfo info{"Test", "convert", 0};
    for (const char* edge : kEdges) {
        const wr::Local v = ctx->evaluate(std::string("(") + edge + ")", "<edge>", wr::ScriptKind::Classic);
        auto kinds = [&](auto convertQuickJS, auto convertNeutral, const char* type) {
            const std::string quickjs = outcome<std::string>(ctx, [&] { return std::string(convertQuickJS() ? "value" : "none"); }, [](const std::string& s) { return s; });
            const std::string neutral = outcome<std::string>(ctx, [&] { return std::string(convertNeutral() ? "value" : "none"); }, [](const std::string& s) { return s; });
            g_compared++;
            if (quickjs != neutral) {
                wr_test::failures()++;
                std::printf("  %s of %s: QuickJS %s, neutral %s\n", type, edge, quickjs.c_str(), neutral.c_str());
            }
        };
        kinds([&] { return wr::convert<wr::Object>(ctx, wr::qjs::raw(v), info).context() != nullptr; },
              [&] { return wr::va::convert<wr::Object>(ctx, v, info).context() != nullptr; }, "object");
        kinds([&] { return wr::convert<wr::Callback>(ctx, wr::qjs::raw(v), info).context() != nullptr; },
              [&] { return wr::va::convert<wr::Callback>(ctx, v, info).context() != nullptr; }, "callback");
        kinds([&] { return wr::convert<wr::CallbackInterface>(ctx, wr::qjs::raw(v), info).context() != nullptr; },
              [&] { return wr::va::convert<wr::CallbackInterface>(ctx, v, info).context() != nullptr; }, "callback interface");
        kinds([&] { return wr::convert<std::optional<wr::LegacyCallback>>(ctx, wr::qjs::raw(v), info).has_value(); },
              [&] { return wr::va::convert<std::optional<wr::LegacyCallback>>(ctx, v, info).has_value(); }, "[LegacyTreatNonObjectAsNull] callback?");
        kinds([&] { return wr::convert<wr::Node*>(ctx, wr::qjs::raw(v), info) != nullptr; },
              [&] { return wr::va::convert<wr::Node*>(ctx, v, info) != nullptr; }, "Node");
        kinds([&] { return wr::convert<wr::OrNull<wr::Node>>(ctx, wr::qjs::raw(v), info).ptr != nullptr; },
              [&] { return wr::va::convert<wr::OrNull<wr::Node>>(ctx, v, info).ptr != nullptr; }, "Node?");
        // `any`: the argument itself.
        const wr::Local kept = wr::va::convert<wr::Value>(ctx, v, info);
        CHECK(ctx->strictEquals(v, kept) || (ctx->isNumber(v) && std::isnan(ctx->toNumber(v)) && std::isnan(ctx->toNumber(kept))));
    }
    // A platform object passes as itself.
    const wr::Local body = ctx->get(ctx->get(ctx->globalObject(), "document"), "body");
    CHECK(wr::va::convert<wr::Node*>(ctx, body, info) == wr::convert<wr::Node*>(ctx, wr::qjs::raw(body), info));
    CHECK(g_compared > 900);
}

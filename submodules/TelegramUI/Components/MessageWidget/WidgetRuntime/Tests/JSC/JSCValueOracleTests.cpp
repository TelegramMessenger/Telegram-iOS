// The value API on both engines (spec D10): edge values made by script, each through every test and conversion `Cx`
// has, described alike on QuickJS and JSC in one process. Where the engines may differ by design (Cx::isProxy, an
// error's wording) the description leaves it out; Tests/JSC/Expectations.md lists those.
#include <cmath>
#include <cstdio>
#include <string>
#include <vector>

#include "Tests/HostHarness.h"
#include "Tests/JSHarness.h"
#include "Tests/wr_test.h"

namespace {

const char* const kValues[] = {
    "undefined", "null", "true", "false",
    "0", "-0", "NaN", "Infinity", "-Infinity", "2 ** 53", "2 ** 53 + 2", "-(2 ** 63)", "2 ** 64", "1e21", "1e-7",
    "0.1 + 0.2", "Number.MIN_VALUE", "Number.MAX_VALUE", "4294967295", "-1",
    "''", "' 42 '", "'0x1F'", "'0b11'", "'1e3'", "'-0'", "'Infinity'", "'abc'", "'\\u0000x'", "'\\ud800'", "'a\\udc00b'",
    "'\\ud83d\\ude00'", "'é'", "'x'.repeat(70000)",
    "Symbol('s')", "Symbol.iterator", "10n", "-(2n ** 70n)", "({ valueOf: () => 1n })", "Object(5n)",
    "({})", "[]", "[1, [2, 3]]", "[undefined, null]", "({ valueOf: () => 7 })", "({ toString: () => 'ts' })",
    "({ [Symbol.toPrimitive]: (hint) => hint === 'number' ? 3 : 'p' + hint })", "({ valueOf() { throw new RangeError('v'); } })",
    "Object.create(null)", "new Date(0)", "/a+/g", "new Error('m')", "new TypeError('t')", "new Map([[1, 2]])",
    "new Set([1])", "new ArrayBuffer(8)", "new Uint8Array([1, 2])", "Promise.resolve(1)", "function f(a, b) {}",
    "() => 1", "class C {}", "new Proxy({}, {})", "new Proxy(function () {}, {})", "new Number(5)", "new String('w')",
    "new Boolean(false)", "document.createElement('div')", "document.body.childNodes", "globalThis",
};

/// Values the engines describe differently by design (Tests/JSC/Expectations.md), with why.
struct Expected {
    const char* expression;
    const char* why;
};
const Expected kExpectedDifferences[] = {
    {"new Date(0)", "Date.prototype.toString names the time zone on JSC (its built-in, D5)"},
    {"new Proxy({}, {})", "JSC's API cannot tell a proxy (D10): it is an ordinary object there"},
    {"new Proxy(function () {}, {})", "a proxy's Function.prototype.toString is each engine's own"},
};

bool expectedToDiffer(const char* expression) {
    for (const Expected& e : kExpectedDifferences) {
        if (std::string(e.expression) == expression) {
            return true;
        }
    }
    return false;
}

std::string hexIfNeeded(const std::string& s) {
    std::string out;
    char buffer[8];
    for (const unsigned char c : s.size() > 64 ? s.substr(0, 64) : s) {
        if (c >= 0x20 && c < 0x7f) {
            out += char(c);
        } else {
            std::snprintf(buffer, sizeof buffer, "\\x%02x", c);
            out += buffer;
        }
    }
    return s.size() > 64 ? out + "...(" + std::to_string(s.size()) + " bytes)" : out;
}

std::string number(double n) {
    if (n == 0) {
        return std::signbit(n) ? "-0" : "0";
    }
    char buffer[40];
    std::snprintf(buffer, sizeof buffer, "%.17g", n);
    return buffer;
}

/// What `Cx` makes of the value `expression` evaluates to.
std::string describe(wr_test::HostEnv& env, const char* expression) {
    wr::Cx* cx = env.ctx();
    if (env.eval(std::string("globalThis.__v = (") + expression + "); 'set'") != "set") {
        return "the expression failed";
    }
    const wr::Local v = cx->get(cx->globalObject(), "__v");
    std::string out = "type " + std::to_string(int(cx->typeOf(v)));
    out += cx->isFunction(v) ? " function" : "";
    out += cx->isArray(v) ? " array" : "";
    out += cx->isError(v) ? " error" : "";
    out += cx->isMap(v) ? " map" : "";
    out += cx->isSet(v) ? " set" : "";
    out += cx->isSymbol(v) ? " symbol" : "";
    out += cx->isOrdinaryObject(v) ? " ordinary" : "";
    out += cx->isArrayBuffer(v) ? " buffer" : "";
    out += cx->strictEquals(v, v) ? " self-equal" : " not-self-equal";
    const auto attempt = [&](const char* what, auto&& f) {
        out += std::string(" | ") + what + " ";
        try {
            out += f();
        } catch (const wr::Thrown&) {
            const wr::Local e = cx->takeException();
            out += "throws " + (cx->isObject(e) ? cx->toString(cx->get(e, "name")).utf8() : std::string("?"));
        }
    };
    attempt("bool", [&] { return std::string(cx->toBoolean(v) ? "true" : "false"); });
    attempt("number", [&] { return number(cx->toNumber(v)); });
    attempt("int64", [&] { return std::to_string(cx->toInt64(v)); });
    attempt("length", [&] { return std::to_string(cx->toLength(v)); });
    attempt("string", [&] { return hexIfNeeded(cx->toString(v).utf8()); });
    attempt("prefix", [&] { return hexIfNeeded(cx->toStringPrefix(v, 3).utf8()); });
    return out;
}

} // namespace

WR_TEST(testTheValueAPIAnswersAlikeOnBothEngines) {
    std::vector<std::string> answers[2];
    for (const wr::EngineKind kind : {wr::EngineKind::QuickJS, wr::EngineKind::JSC}) {
        wr_test::ScopedEngine engine(kind);
        wr_test::HostEnv env;
        CHECK(env.ctx()->kind() == kind);
        for (const char* expression : kValues) {
            answers[kind == wr::EngineKind::JSC].push_back(describe(env, expression));
        }
    }
    int differing = 0;
    for (size_t i = 0; i < std::size(kValues); i++) {
        if (answers[0][i] != answers[1][i] && !expectedToDiffer(kValues[i])) {
            differing++;
            std::printf("  %s\n    QuickJS: %s\n    JSC:     %s\n", kValues[i], answers[0][i].c_str(), answers[1][i].c_str());
        }
    }
    CHECK_EQ(differing, 0);
}

// The engine-neutral value API (Sources/Engine/Cx.h, M1 plan Task 5): every case reaches the engine only through Cx.
#include <cmath>
#include <string>
#include <vector>

#include "Generated/Bindings.h"
#include "Sources/Engine/Atom.h"
#include "Sources/Engine/AtomTable.h"
#include "Sources/Engine/Memory.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Errors.h"
#include "Tests/DOMHarness.h"
#include "Tests/HostHarness.h"
#include "Tests/JSHarness.h"
#include "Tests/wr_test.h"

namespace {

wr::Local global(wr::Cx* cx, const char* name) {
    return cx->get(cx->globalObject(), name);
}

std::string utf8(wr::Cx* cx, const wr::Local& v) {
    return cx->toString(v).utf8();
}

} // namespace

WR_TEST(testPropertiesRoundTrip) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    wr::Local o = cx->newObject();
    cx->set(o, "a", cx->number(1));
    cx->set(o, 3, cx->string(wr::String::fromUTF8(cx, "three")));
    cx->defineData(o, "fixed", cx->boolean(true), wr::PropertyFlags::Enumerable);
    CHECK(cx->toNumber(cx->get(o, "a")) == 1);
    CHECK(utf8(cx, cx->get(o, 3)) == "three");
    CHECK(cx->toBoolean(cx->get(o, wr::Atom::fromUTF8(cx, "fixed"))));
    CHECK(cx->has(o, "a") && !cx->has(o, "b"));
    CHECK(cx->has(o, wr::Atom::fromUTF8(cx, "a")) && cx->has(o, wr::Atom::fromUTF8(cx, "toString")) && !cx->has(o, wr::Atom::fromUTF8(cx, "b")));
    cx->set(cx->globalObject(), "o", o);
    CHECK(env.eval("o.fixed = false; Object.getOwnPropertyDescriptor(o, 'fixed').writable + ',' + o.fixed") == "false,true");
    CHECK(cx->deleteProperty(o, "a") && !cx->has(o, "a"));
    std::vector<wr::String> keys = cx->ownStringKeys(o, true);
    CHECK(keys.size() == 2 && keys[0].utf8() == "3" && keys[1].utf8() == "fixed");
    cx->freeze(o);
    CHECK(env.eval("Object.isFrozen(o)") == "true");
}

WR_TEST(testTypesAndConversions) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    CHECK(cx->typeOf(cx->undefined()) == wr::ValueType::Undefined);
    CHECK(cx->typeOf(cx->null()) == wr::ValueType::Null);
    CHECK(cx->typeOf(cx->boolean(false)) == wr::ValueType::Boolean);
    CHECK(cx->typeOf(cx->number(2.5)) == wr::ValueType::Number);
    CHECK(cx->typeOf(cx->string(wr::String::fromUTF8(cx, "s"))) == wr::ValueType::String);
    CHECK(cx->typeOf(cx->evaluate("Symbol('x')", "t.js", wr::ScriptKind::Classic)) == wr::ValueType::Symbol);
    CHECK(cx->typeOf(cx->evaluate("10n", "t.js", wr::ScriptKind::Classic)) == wr::ValueType::BigInt);
    CHECK(cx->typeOf(cx->newArray()) == wr::ValueType::Object);
    CHECK(cx->isArray(cx->newArray()) && !cx->isArray(cx->newObject()));
    CHECK(cx->isFunction(global(cx, "parseInt")));
    CHECK(cx->isError(cx->newError(wr::ErrorKind::TypeError, "x")));
    CHECK(cx->isMap(cx->evaluate("new Map()", "t.js", wr::ScriptKind::Classic)));
    CHECK(cx->isSet(cx->evaluate("new Set()", "t.js", wr::ScriptKind::Classic)));
    // JSC's API cannot tell a proxy (Tests/JSC/Expectations.md).
    CHECK(cx->kind() != wr::EngineKind::QuickJS || cx->isProxy(cx->evaluate("new Proxy({}, {})", "t.js", wr::ScriptKind::Classic)));
    CHECK(cx->toNumber(cx->string(wr::String::fromUTF8(cx, "12"))) == 12);
    CHECK(cx->toInt64(cx->number(7.9)) == 7);
    CHECK(!cx->toBoolean(cx->string(wr::String::fromUTF8(cx, ""))));
    wr::Local n = cx->number(1);
    CHECK(cx->strictEquals(n, cx->number(1)) && !cx->strictEquals(n, cx->string(wr::String::fromUTF8(cx, "1"))));
    bool threw = false;
    try {
        cx->toString(cx->evaluate("Symbol('x')", "t.js", wr::ScriptKind::Classic));
    } catch (const wr::Thrown&) {
        threw = true;
        wr::Local e = cx->takeException();
        CHECK(utf8(cx, cx->get(e, "name")) == "TypeError");
    }
    CHECK(threw);
}

WR_TEST(testCallAndConstruct) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    wr::Local add = cx->evaluate("(function (a, b) { return this.base + a + b; })", "t.js", wr::ScriptKind::Classic);
    wr::Local self = cx->newObject();
    cx->set(self, "base", cx->number(10));
    wr::Local args[] = {cx->number(1), cx->number(2)};
    CHECK(cx->toNumber(cx->call(add, self, args)) == 13);
    wr::Local date = cx->construct(global(cx, "Date"), std::span<const wr::Local>(args, 1));
    CHECK(cx->toNumber(cx->call(cx->get(date, "getTime"), date, {})) == 1);
    CHECK(cx->isFunction(cx->get(cx->prototypeOf(date), "getTime")));
    wr::Local proxy = cx->evaluate("globalThis.target = {}; new Proxy(target, {})", "t.js", wr::ScriptKind::Classic);
    CHECK(cx->kind() != wr::EngineKind::QuickJS || cx->strictEquals(cx->proxyTarget(proxy), global(cx, "target")));
    CHECK(utf8(cx, cx->jsonStringify(cx->evaluate("({a: [1, 'b']})", "t.js", wr::ScriptKind::Classic))) == "{\"a\":[1,\"b\"]}");
}

WR_TEST(testNativeFunctions) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    auto sum = [](wr::Cx* c, const wr::Local& self, std::span<const wr::Local> args, int magic) -> wr::Local {
        double total = magic;
        for (const wr::Local& a : args) {
            total += c->toNumber(a);
        }
        return c->number(total);
    };
    wr::Local fn = cx->newFunction(sum, "sum", 2, 100);
    cx->set(cx->globalObject(), "sum", fn);
    CHECK(env.eval("sum(1, 2, 3) + ',' + sum.name + ',' + sum.length") == "106,sum,2");
    auto fail = [](wr::Cx* c, const wr::Local&, std::span<const wr::Local>, int) -> wr::Local {
        throw wr::TypeError{"no"};
    };
    cx->set(cx->globalObject(), "fail", cx->newFunction(fail, "fail", 0));
    CHECK(env.eval("try { fail(); } catch (e) { e instanceof TypeError && e.message }") == "no");
}

WR_TEST(testExceptionsArePendingAsThrown) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    for (auto kind : {wr::ErrorKind::Error, wr::ErrorKind::TypeError, wr::ErrorKind::RangeError, wr::ErrorKind::SyntaxError,
                      wr::ErrorKind::ReferenceError}) {
        bool threw = false;
        try {
            cx->throwError(kind, "x");
        } catch (const wr::Thrown&) {
            threw = true;
        }
        CHECK(threw && cx->hasException());
        wr::Local e = cx->takeException();
        CHECK(!cx->hasException());
        CHECK(utf8(cx, cx->get(e, "message")) == "x");
        // Nothing pending: undefined, never an engine marker.
        CHECK(cx->typeOf(cx->takeException()) == wr::ValueType::Undefined);
    }
    try {
        cx->throwDOMException("NotFoundError", "gone");
    } catch (const wr::Thrown&) {
    }
    wr::Local dom = cx->takeException();
    CHECK(utf8(cx, cx->get(dom, "name")) == "NotFoundError" && utf8(cx, cx->get(dom, "message")) == "gone");
    try {
        cx->throwValue(cx->number(5));
    } catch (const wr::Thrown&) {
    }
    CHECK(cx->toNumber(cx->takeException()) == 5);
}

WR_TEST(testPromisesAndJobs) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    wr::PromiseCapability capability = cx->newPromise();
    cx->set(cx->globalObject(), "p", capability.promise);
    CHECK(env.eval("globalThis.seen = 0; p.then(v => { seen = v; }); 'ok'") == "ok");
    wr::Local value[] = {cx->number(42)};
    cx->call(capability.resolve, cx->undefined(), value);
    while (cx->hasPendingJobs()) {
        CHECK(cx->runOneJob());
    }
    CHECK(env.eval("seen") == "42");
    static int ran = 0;
    ran = 0;
    auto job = [](wr::Cx* c, std::span<const wr::Local> args) { ran = int(c->toNumber(args[0])); };
    wr::Local seven[] = {cx->number(7)};
    cx->enqueueJob(job, seven);
    CHECK(cx->hasPendingJobs());
    while (cx->hasPendingJobs()) {
        CHECK(cx->runOneJob());
    }
    CHECK(ran == 7);
}

WR_TEST(testEvaluateClassicAndModule) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    CHECK(cx->toNumber(cx->evaluate("1 + 2", "t.js", wr::ScriptKind::Classic)) == 3);
    std::string_view notTerminated = std::string_view("40 + 2junk").substr(0, 6);
    CHECK(cx->toNumber(cx->evaluate(notTerminated, "t.js", wr::ScriptKind::Classic)) == 42);
    // A module evaluates to a promise; its import fails, as the runtime refuses every module (Runtime.cpp, refuseModule).
    bool threw = false;
    try {
        cx->evaluate("import x from 'y'; x", "m.js", wr::ScriptKind::Module);
    } catch (const wr::Thrown&) {
        threw = true;
        cx->takeException();
    }
    CHECK(threw);
}

WR_TEST(testErrorLocationFromStack) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    wr::Local error = cx->evaluate("function f() {\n  return new Error('x');\n}\nf()", "file.js", wr::ScriptKind::Classic);
    std::optional<wr::ErrorLocation> at = cx->errorLocation(error);
    CHECK(at && at->filename.utf8() == "file.js" && at->lineno == 2 && at->colno > 0);
    CHECK(!cx->errorLocation(cx->number(1)));
}

WR_TEST(testBufferSourceBytes) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    const uint8_t raw[] = {1, 2, 3, 4, 5};
    wr::Local buffer = cx->newArrayBufferCopy(raw);
    wr::BufferSourceBytes b = cx->bufferSourceBytes(buffer);
    CHECK(b.isBufferSource && b.rangeValid && b.bytes.size() == 5 && b.bytes[4] == 5);
    cx->set(cx->globalObject(), "buf", buffer);
    wr::BufferSourceBytes view = cx->bufferSourceBytes(cx->evaluate("new Uint8Array(buf, 1, 3)", "t.js", wr::ScriptKind::Classic));
    CHECK(view.isBufferSource && view.bytes.size() == 3 && view.bytes[0] == 2);
    wr::BufferSourceBytes data = cx->bufferSourceBytes(cx->evaluate("new DataView(buf, 2)", "t.js", wr::ScriptKind::Classic));
    CHECK(data.isBufferSource && data.bytes.size() == 3 && data.bytes[0] == 3);
    CHECK(!cx->bufferSourceBytes(cx->newObject()).isBufferSource);
    wr::Local u8 = cx->newUint8ArrayCopy(raw);
    cx->set(cx->globalObject(), "u8", u8);
    CHECK(env.eval("u8 instanceof Uint8Array && u8.length === 5 && u8[1] === 2") == "true");
    CHECK(env.eval("globalThis.d = new ArrayBuffer(4); d.transfer(); d.byteLength") == "0");
    wr::BufferSourceBytes detached = cx->bufferSourceBytes(global(cx, "d"));
    CHECK(detached.isBufferSource && detached.bytes.empty() && detached.detached && !cx->hasException());
    CHECK(!cx->bufferSourceBytes(cx->newArrayBufferCopy(std::span<const uint8_t>())).detached);
}

WR_TEST(testStopInsideGetterIsUncatchable) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    static bool caught = false;
    caught = false;
    auto latch = [](wr::Cx* c, const wr::Local&, std::span<const wr::Local>, int) -> wr::Local {
        wr::Runtime::from(c).stop(wr::StopReason::Cpu);
        throw wr::Aborted{};
    };
    auto markCaught = [](wr::Cx* c, const wr::Local&, std::span<const wr::Local>, int) -> wr::Local {
        caught = true;
        return c->undefined();
    };
    cx->set(cx->globalObject(), "latchGetter", cx->newFunction(latch, "latchGetter", 0));
    cx->set(cx->globalObject(), "markCaught", cx->newFunction(markCaught, "markCaught", 0));
    CHECK(env.eval("Object.defineProperty(globalThis, 'probe', {get: latchGetter}); 'ok'") == "ok");
    wr::Local probe;
    bool aborted = false;
    try {
        probe = cx->evaluate("try { globalThis.probe; } catch (e) { markCaught(); }", "t.js", wr::ScriptKind::Classic);
    } catch (const wr::Thrown&) {
        aborted = true;
    }
    CHECK(aborted);
    CHECK(!caught);
    CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
}

// ── Methods added while the areas moved off QuickJS (M1 Tasks 10-12) ──

WR_TEST(testTableAtomNamesTheReflectedEntry) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    CHECK(cx->atomToString(cx->tableAtom(0)).utf8() == wr::idl::kTable.reflectedNames[0]);
}

WR_TEST(testIteratorMethodIsTheRealmsOwn) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    wr::Local array = cx->evaluate("[1, 2]", "t.js", wr::ScriptKind::Classic);
    CHECK(cx->strictEquals(cx->iteratorMethod(array), cx->evaluate("Array.prototype.values", "t.js", wr::ScriptKind::Classic)));
    CHECK(cx->isUndefined(cx->iteratorMethod(cx->newObject())));
}

WR_TEST(testNativeConstructorSeesItsNewTarget) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    auto make = [](wr::Cx* c, const wr::Local& newTarget, std::span<const wr::Local> args) -> wr::Local {
        wr::Local out = c->newObject();
        c->set(out, "constructed", c->boolean(!c->isUndefined(newTarget)));
        c->set(out, "argc", c->number(double(args.size())));
        return out;
    };
    cx->set(cx->globalObject(), "Made", cx->newConstructor(make, "Made", 1));
    CHECK(env.eval("const a = new Made(1, 2); [a.constructed, a.argc, Made.name, Made.length, Object.hasOwn(Made, 'prototype')].join()") ==
          "true,2,Made,1,false");
    CHECK(env.eval("try { Made(); 'called' } catch (e) { e instanceof TypeError }") == "true");
}

WR_TEST(testUint8ClampedArrays) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    wr::Local clamped = cx->newUint8ClampedArray(8);
    cx->set(cx->globalObject(), "c", clamped);
    CHECK(env.eval("c instanceof Uint8ClampedArray && c.length === 8 && c.every(v => v === 0)") == "true");
    CHECK(cx->isUint8ClampedArray(clamped));
    CHECK(!cx->isUint8ClampedArray(cx->newUint8ArrayCopy(std::span<const uint8_t>())));
    CHECK(!cx->isUint8ClampedArray(cx->number(1)) && !cx->isUint8ClampedArray(cx->newObject()));
}

WR_TEST(testThreadSeedAndHeapStatistics) {
    auto draws = [](uint64_t seed) {
        wr_test::JSEnv env(wr::idl::kTable);
        env.runtime().context()->enterThread();
        env.runtime().context()->setRandomSeed(seed);
        return env.eval("[Math.random(), Math.random()].join()");
    };
    CHECK(draws(7) == draws(7));
    CHECK(draws(7) != draws(8));
    // A seed draws QuickJS's xorshift64* sequence on every engine (a draw is the state's top 52 bits over 2^52), so a
    // seeded test or a pinned self-test sees the same numbers whichever engine runs it.
    {
        uint64_t state = 7;
        std::string want;
        for (int i = 0; i < 3; i++) {
            state ^= state >> 12;
            state ^= state << 25;
            state ^= state >> 27;
            want += (i ? "," : "") + std::to_string((state * 0x2545F4914F6CDD1DULL) >> 12);
        }
        wr_test::JSEnv env(wr::idl::kTable);
        env.runtime().context()->enterThread();
        env.runtime().context()->setRandomSeed(7);
        CHECK_EQ(env.eval("[0, 1, 2].map(() => Math.random() * 2 ** 52).join()"), want);
    }
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    if (cx->kind() != wr::EngineKind::QuickJS) {
        // JSC's own heap is not counted: its account is the DOM's (Tests/JSC/Expectations.md).
        return;
    }
    const uint64_t before = cx->heapBytes();
    env.eval("globalThis.keep = new Array(100000).fill(1); 1");
    CHECK(before > 0 && cx->heapBytes() > before);
}

// ── Methods structuredClone, Encoding and Crypto need (M1 Task 13) ──

WR_TEST(testTypedArraysAndBuffers) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    wr::Local view = cx->evaluate("globalThis.buf = new ArrayBuffer(16); new Int16Array(buf, 2, 3)", "t.js", wr::ScriptKind::Classic);
    std::optional<wr::TypedArrayView> info = cx->typedArray(view);
    CHECK(info && info->kind == wr::TypedArrayKind::Int16 && info->byteOffset == 2 && info->length == 3 && info->elementSize == 2);
    CHECK(info && cx->strictEquals(info->buffer, global(cx, "buf")));
    CHECK(!cx->typedArray(global(cx, "buf")) && !cx->typedArray(cx->newObject()) && !cx->typedArray(cx->number(1)));
    CHECK(cx->isArrayBuffer(global(cx, "buf")) && !cx->isArrayBuffer(view));
    wr::Local dataView = cx->evaluate("new DataView(buf)", "t.js", wr::ScriptKind::Classic);
    CHECK(cx->isDataView(dataView) && !cx->isDataView(view) && !cx->typedArray(dataView));
    wr::Local made = cx->newTypedArray(wr::TypedArrayKind::Float32, global(cx, "buf"), 4, 2);
    cx->set(cx->globalObject(), "made", made);
    CHECK(env.eval("made instanceof Float32Array && made.byteOffset === 4 && made.length === 2 && made.buffer === buf") == "true");
    CHECK(cx->isSymbol(cx->evaluate("Symbol('s')", "t.js", wr::ScriptKind::Classic)) && !cx->isSymbol(cx->newObject()));
}

WR_TEST(testIntrinsicsAreTakenAtStart) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    wr::Local mapConstructor = cx->evaluate("Map", "t.js", wr::ScriptKind::Classic);
    env.eval("globalThis.Map = function () {}; Map.prototype.set = () => { throw 1 }; 1");
    CHECK(cx->strictEquals(cx->intrinsic(wr::Intrinsic::MapConstructor), mapConstructor));
    wr::Local map = cx->construct(cx->intrinsic(wr::Intrinsic::MapConstructor), {});
    wr::Local args[] = {cx->number(1), cx->number(2)};
    cx->call(cx->intrinsic(wr::Intrinsic::MapSet), map, args);
    cx->set(cx->globalObject(), "m", map);
    CHECK(env.eval("Object.getPrototypeOf(m).get.call(m, 1)") == "2");
}

WR_TEST(testOrdinaryObjectsAndOwnDataProperties) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    auto eval = [&](const char* code) { return cx->evaluate(code, "t.js", wr::ScriptKind::Classic); };
    CHECK(cx->isOrdinaryObject(eval("({})")) && cx->isOrdinaryObject(eval("new (class A {})")));
    CHECK(!cx->isOrdinaryObject(eval("[]")) && !cx->isOrdinaryObject(eval("new Date(0)")) && !cx->isOrdinaryObject(eval("(() => 1)")));
    CHECK(!cx->isOrdinaryObject(cx->number(1)));
    wr::Local o = eval("({ data: 1, get accessor() { throw 1 } })");
    std::optional<wr::Local> data = cx->ownDataProperty(o, "data");
    CHECK(data && cx->toNumber(*data) == 1);
    CHECK(!cx->ownDataProperty(o, "accessor") && !cx->ownDataProperty(o, "absent") && !cx->hasException());
    std::vector<wr::Value> keys;
    const size_t names = env.runtime().atoms().count();
    cx->forEachOwnKey(eval("const k = { b: 1, a: 2, 7: 0 }; Object.defineProperty(k, 'h', { value: 3 }); k"), true, [&](const wr::Local& key) {
        keys.push_back(wr::Value(key));
        return true;
    });
    // An index first, as its digits; no key is a name of the runtime's table.
    CHECK(keys.size() == 3 && cx->isString(keys[0]) && cx->toString(keys[0]).utf8() == "7" && cx->toString(keys[1]).utf8() == "b" &&
          cx->toString(keys[2]).utf8() == "a");
    CHECK_EQ(env.runtime().atoms().count(), names);
    int visited = 0;
    cx->forEachOwnKey(eval("k"), true, [&](const wr::Local&) { return ++visited < 2; });
    CHECK_EQ(visited, 2);
    CHECK_EQ(cx->toNumber(cx->get(eval("k"), keys[2])), 2.0);
    wr::Local copy = cx->newObject();
    cx->defineData(copy, keys[1], cx->number(5), wr::PropertyFlags::Writable | wr::PropertyFlags::Enumerable | wr::PropertyFlags::Configurable);
    cx->set(cx->globalObject(), "copy", copy);
    CHECK(env.eval("JSON.stringify(Object.getOwnPropertyDescriptor(copy, 'b'))") == "{\"value\":5,\"writable\":true,\"enumerable\":true,\"configurable\":true}");
}

WR_TEST(testCloneBuiltinObject) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    auto eval = [&](const char* code) { return cx->evaluate(code, "t.js", wr::ScriptKind::Classic); };
    std::optional<wr::Local> date = cx->cloneBuiltinObject(eval("globalThis.d = new Date(5); Date.prototype.getTime = () => 9; d"));
    CHECK(date);
    cx->set(cx->globalObject(), "dc", *date);
    CHECK(env.eval("dc !== d && dc instanceof Date && Date.prototype.valueOf.call(dc) === 5") == "true");
    std::optional<wr::Local> re = cx->cloneBuiltinObject(eval("/x/g"));
    cx->set(cx->globalObject(), "rc", re ? *re : cx->undefined());
    CHECK(env.eval("rc instanceof RegExp && rc.source + rc.flags") == "xg");
    CHECK(!cx->cloneBuiltinObject(eval("(() => 1)")) && !cx->cloneBuiltinObject(eval("Promise.resolve()")) && !cx->hasException());
}

WR_TEST(testToStringTag) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    wr::Local o = cx->newObject();
    cx->defineToStringTag(o, "Tagged");
    cx->set(cx->globalObject(), "tagged", o);
    CHECK(env.eval("const d = Object.getOwnPropertyDescriptor(tagged, Symbol.toStringTag);"
                   "[Object.prototype.toString.call(tagged), d.writable, d.enumerable, d.configurable].join()") == "[object Tagged],false,false,true");
}

WR_TEST(testHeapStatisticsCountObjects) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.ctx();
    if (cx->kind() != wr::EngineKind::QuickJS) {
        // JSC's own heap is not counted (Tests/JSC/Expectations.md).
        return;
    }
    cx->collectGarbage();
    const wr::HeapStatistics before = cx->heapStatistics();
    env.eval("globalThis.kept = Array.from({ length: 1000 }, () => ({})); 1");
    cx->collectGarbage();
    const wr::HeapStatistics after = cx->heapStatistics();
    CHECK(after.objects >= before.objects + 1000 && after.bytes > before.bytes && after.allocations > before.allocations);
    env.eval("globalThis.kept = undefined; 1");
    cx->collectGarbage();
    CHECK(cx->heapStatistics().objects < after.objects);
}

WR_TEST(testToStringPrefixCopiesOnlyThePrefix) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.ctx();
    const wr::Local text = cx->evaluate("'ab'.repeat(500000)", "<value>", wr::ScriptKind::Classic);
    const size_t before = wr::memoryOf(cx).usedBytes();
    const wr::String prefix = cx->toStringPrefix(text, 3);
    // The prefix's own buffer, not a copy of the megabyte.
    CHECK(wr::memoryOf(cx).usedBytes() - before < 1024);
    CHECK_EQ(prefix.utf8(), std::string("aba"));
    // ToString runs, and a string no longer than the prefix comes back whole.
    CHECK_EQ(cx->toStringPrefix(cx->number(12345), 2).utf8(), std::string("12"));
    CHECK_EQ(cx->toStringPrefix(cx->evaluate("'short'", "<value>", wr::ScriptKind::Classic), 100).utf8(), std::string("short"));
    // ToString's own failures are the caller's.
    bool threw = false;
    try {
        cx->toStringPrefix(cx->evaluate("Symbol('s')", "<value>", wr::ScriptKind::Classic), 10);
    } catch (const wr::Thrown&) {
        threw = true;
        cx->takeException();
    }
    CHECK(threw);
}

// The materializer's primitives (M2 Task 1): an object with a given prototype, the interface object ↔ prototype links,
// shared accessor functions, the well-known symbols, Object.prototype and Array.prototype's iteration methods as
// they were before any script ran, a lazy global with its data.
WR_TEST(testTheMaterializersPrimitives) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.ctx();
    auto eval = [&](const char* code) { return cx->evaluate(code, "t.js", wr::ScriptKind::Classic); };
    const wr::Local proto = cx->newObject();
    const wr::Local made = cx->newObjectWithPrototype(proto);
    CHECK(cx->strictEquals(cx->prototypeOf(made), proto));
    CHECK(cx->isNull(cx->prototypeOf(cx->newObjectWithPrototype(cx->null()))));
    const wr::Local constructor = eval("(function F() {})");
    const wr::Local prototype = cx->newObject();
    cx->defineConstructorLinks(constructor, prototype);
    cx->set(cx->globalObject(), "F", constructor);
    CHECK_EQ(env.eval("const d = Object.getOwnPropertyDescriptor(F, 'prototype'), c = Object.getOwnPropertyDescriptor(F.prototype, 'constructor');"
                      " [d.writable, d.enumerable, d.configurable, c.value === F, c.writable, c.enumerable, c.configurable].join()"),
             std::string("false,false,false,true,true,false,true"));
    wr::NativeFunction get = [](wr::Cx* cx, const wr::Local&, std::span<const wr::Local>, int) { return cx->number(4); };
    const wr::Local getter = cx->newFunction(get, "get x", 0);
    const wr::Local a = cx->newObject();
    const wr::Local b = cx->newObject();
    cx->defineAccessor(a, "x", getter, cx->undefined(), wr::PropertyFlags::Enumerable | wr::PropertyFlags::Configurable);
    cx->defineAccessor(b, "x", getter, cx->undefined(), wr::PropertyFlags::Enumerable);
    cx->set(cx->globalObject(), "a", a);
    cx->set(cx->globalObject(), "b", b);
    CHECK_EQ(env.eval("const da = Object.getOwnPropertyDescriptor(a, 'x'), db = Object.getOwnPropertyDescriptor(b, 'x');"
                      " [a.x, da.get === db.get, da.get.name, da.set, da.enumerable, da.configurable, db.configurable].join()"),
             std::string("4,true,get x,,true,true,false"));
    cx->set(cx->globalObject(), "iteratorSymbol", cx->wellKnownSymbol(wr::WellKnownSymbol::Iterator));
    cx->set(cx->globalObject(), "tagSymbol", cx->wellKnownSymbol(wr::WellKnownSymbol::ToStringTag));
    cx->set(cx->globalObject(), "unscopablesSymbol", cx->wellKnownSymbol(wr::WellKnownSymbol::Unscopables));
    CHECK_JS(env, "iteratorSymbol === Symbol.iterator && tagSymbol === Symbol.toStringTag && unscopablesSymbol === Symbol.unscopables");
    env.eval("Array.prototype.values = () => 0; Object.prototype.marker = 1; 1");
    cx->set(cx->globalObject(), "values", cx->intrinsic(wr::Intrinsic::ArrayValues));
    cx->set(cx->globalObject(), "objectPrototype", cx->intrinsic(wr::Intrinsic::ObjectPrototype));
    cx->set(cx->globalObject(), "iteratorPrototype", cx->intrinsic(wr::Intrinsic::IteratorPrototype));
    CHECK_JS(env, "values !== Array.prototype.values && [...values.call([1, 2])].join() === '1,2' && objectPrototype === Object.getPrototypeOf({})"
                  " && iteratorPrototype === Object.getPrototypeOf(Object.getPrototypeOf([][Symbol.iterator]()))");
    cx->defineLazyGlobal("lazyAnswer", [](wr::Cx* cx, uintptr_t data) { return cx->number(double(data)); }, 42);
    CHECK_JS_EQ(env, "lazyAnswer", "42");
}

// Every harness environment runs the glue the run asks for (WR_TEST_GLUE): the suite's third build
// (WidgetRuntimeValueAPITests) is the default cases on the value-API glue only if this holds there.
WR_TEST(testTheEnvironmentsRunTheTestGlue) {
    wr_test::JSEnv js(wr::idl::kTable);
    CHECK(js.ctx()->glue() == wr_test::testGlue());
    wr_test::DOMEnv dom;
    CHECK(dom.ctx()->glue() == wr_test::testGlue());
    wr_test::HostEnv host;
    CHECK(host.ctx()->glue() == wr_test::testGlue());
}

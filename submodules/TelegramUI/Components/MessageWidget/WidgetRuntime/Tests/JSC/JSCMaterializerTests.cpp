// The cross-engine oracle (M2 Task 2): the materializer's describe script (Tests/MaterializerDescribe.h) on QuickJS with
// the value-API glue and on JSC. The interfaces are made from one glue by one materializer, so every line that differs
// is a backend bug or a difference Tests/JSC/Expectations.md lists. The global's own ECMAScript built-ins are each
// engine's (spec D5) and left out of the comparison.
#include <cstdio>
#include <set>
#include <sstream>
#include <string>
#include <vector>

#include "Tests/HostHarness.h"
#include "Tests/JSHarness.h"
#include "Tests/MaterializerDescribe.h"
#include "Tests/wr_test.h"

namespace {

const wr::InterfaceTable kNoInterfaces{nullptr, 0, nullptr, 0, nullptr};

std::vector<std::string> lines(const std::string& text) {
    std::vector<std::string> out;
    std::istringstream in(text);
    std::string line;
    while (std::getline(in, line)) {
        out.push_back(line);
    }
    return out;
}

/// The global's own properties that are ECMAScript's (or an engine's own): each engine's, not compared.
std::set<std::string> engineGlobals(const char* engineName) {
    wr_test::ScopedEngine engine(std::string(engineName) == "jsc" ? wr::EngineKind::JSC : wr::EngineKind::QuickJS);
    wr_test::JSEnv env(kNoInterfaces);
    std::set<std::string> out;
    for (const std::string& name : lines(env.eval("Object.getOwnPropertyNames(globalThis).concat(Object.getOwnPropertySymbols(globalThis).map(s => '[' + s.description + ']')).join('\\n')"))) {
        out.insert(name);
    }
    return out;
}

/// A line about an engine's built-in: "globalThis.<key> …", or "<key> …", "<key>.…" for a built-in class the script
/// takes for an interface (its prototype has @@toStringTag).
bool isEngineGlobal(const std::string& line, const std::set<std::string>& skip) {
    static const std::string prefix = "globalThis.";
    size_t begin = line.compare(0, prefix.size(), prefix) == 0 ? prefix.size() : 0;
    const size_t end = line.find_first_of(" .[", begin);
    return skip.count(line.substr(begin, end == std::string::npos ? std::string::npos : end - begin)) > 0;
}

} // namespace

WR_TEST(testJSCMakesWhatQuickJSMakesFromTheValueAPIGlue) {
    std::set<std::string> skip = engineGlobals("quickjs");
    for (const std::string& name : engineGlobals("jsc")) {
        skip.insert(name);
    }
    // QuickJS's built-in and the JSC backend's own (JSCRealm.cpp): compared.
    skip.erase("DOMException");
    std::string quickjs;
    std::string jsc;
    {
        wr_test::ScopedEngine engine(wr::EngineKind::QuickJS);
        wr_test::ScopedGlue glue(wr::Glue::ValueAPI);
        wr_test::HostEnv env;
        CHECK(env.ctx()->kind() == wr::EngineKind::QuickJS && env.ctx()->glue() == wr::Glue::ValueAPI);
        quickjs = env.eval(wr_test::kDescribeInterfaces);
    }
    {
        wr_test::ScopedEngine engine(wr::EngineKind::JSC);
        wr_test::HostEnv env;
        CHECK(env.ctx()->kind() == wr::EngineKind::JSC);
        jsc = env.eval(wr_test::kDescribeInterfaces);
    }
    std::vector<std::string> a;
    std::vector<std::string> b;
    for (const std::string& line : lines(quickjs)) {
        if (!isEngineGlobal(line, skip)) {
            a.push_back(line);
        }
    }
    for (std::string line : lines(jsc)) {
        if (isEngineGlobal(line, skip)) {
            continue;
        }
        // Tests/JSC/Expectations.md: an indexed property is described as not enumerable on JSC.
        const size_t space = line.find(' ');
        const size_t dot = line.rfind('.', space);
        const std::string last = dot == std::string::npos ? std::string() : line.substr(dot + 1, space - dot - 1);
        const size_t flags = line.find(" w0 e0 c1");
        if (!last.empty() && last.find_first_not_of("0123456789") == std::string::npos && flags != std::string::npos) {
            line.replace(flags, 9, " w0 e1 c1");
        }
        b.push_back(line);
    }
    CHECK(a.size() > 2000);
    // A line-by-line diff would cascade from one missing line; compare as sets and show what each side lacks.
    const std::set<std::string> sa(a.begin(), a.end());
    const std::set<std::string> sb(b.begin(), b.end());
    int shown = 0;
    for (const std::string& line : a) {
        if (!sb.count(line) && shown++ < 40) {
            std::printf("  QuickJS only: %s\n", line.c_str());
        }
    }
    for (const std::string& line : b) {
        if (!sa.count(line) && shown++ < 80) {
            std::printf("  JSC only:     %s\n", line.c_str());
        }
    }
    if (shown > 0) {
        wr_test::failures()++;
        std::printf("  %d lines differ (%zu against %zu)\n", shown, a.size(), b.size());
    }
}

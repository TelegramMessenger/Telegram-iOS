// A small test framework for WidgetRuntime's host tests: cases register themselves; `main` (TestMain.cpp) runs the
// ones whose names contain argv[1] (all when absent) and fails the process when any CHECK failed.
//
// A case may belong to a category (WR_TEST_IN): WR_TEST_CATEGORY, when set, runs only that category's cases, and
// "default" only those of none. The BUILD runs one binary as several targets that way: the timed cases alone (they
// compare run times, which tests beside them skew), the random-edit oracle sharded, and the rest sharded. Bazel's
// sharding (TEST_TOTAL_SHARDS, TEST_SHARD_INDEX) gives each shard every n-th case the filters select.
#pragma once

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <string_view>
#include <vector>

namespace wr_test {

struct Case {
    const char* name;
    void (*run)();
    /// "" for none.
    const char* category;
    /// Runs on QuickJS only (WR_QUICKJS_ONLY): a run on another engine (WR_TEST_ENGINE) skips it.
    bool quickjsOnly = false;
};

inline std::vector<Case>& cases() {
    static std::vector<Case> all;
    return all;
}

inline int& failures() {
    static int count = 0;
    return count;
}

struct Register {
    Register(const char* name, void (*run)(), const char* category = "", bool quickjsOnly = false) {
        cases().push_back({name, run, category, quickjsOnly});
    }
};

/// Whether `name` contains one of the comma-separated parts of `filter` (`--test_arg=Surface,APage` runs both groups).
inline bool matchesFilter(const char* name, const char* filter) {
    const std::string_view parts(filter);
    size_t start = 0;
    while (start <= parts.size()) {
        const size_t end = std::min(parts.find(',', start), parts.size());
        if (end > start && std::string_view(name).find(parts.substr(start, end - start)) != std::string_view::npos) {
            return true;
        }
        start = end + 1;
    }
    return false;
}

inline int runAll(int argc, char** argv) {
    const char* filter = argc > 1 ? argv[1] : nullptr;
    const char* category = std::getenv("WR_TEST_CATEGORY");
    const char* totalShards = std::getenv("TEST_TOTAL_SHARDS");
    const char* shardIndex = std::getenv("TEST_SHARD_INDEX");
    const int shards = totalShards ? std::max(1, std::atoi(totalShards)) : 1;
    const int shard = shardIndex ? std::atoi(shardIndex) : 0;
    if (const char* status = std::getenv("TEST_SHARD_STATUS_FILE")) {
        // Tells bazel this binary shards.
        if (std::FILE* f = std::fopen(status, "w")) {
            std::fclose(f);
        }
    }
    const char* engine = std::getenv("WR_TEST_ENGINE");
    const bool quickjs = !engine || std::strcmp(engine, "jsc") != 0;
    int ran = 0;
    int skipped = 0;
    int selected = 0;
    for (const Case& c : cases()) {
        if (filter && !matchesFilter(c.name, filter)) {
            continue;
        }
        if (category && std::strcmp(category, *c.category ? c.category : "default") != 0) {
            continue;
        }
        if (selected++ % shards != shard) {
            continue;
        }
        if (c.quickjsOnly && !quickjs) {
            // Selected as on QuickJS, so the shards hold the same cases on every engine.
            skipped++;
            std::printf("SKIP %s (QuickJS only)\n", c.name);
            continue;
        }
        int before = failures();
        // A test that lets an exception out (an Aborted from a stop it did not expect) fails, and the rest still run.
        try {
            c.run();
        } catch (...) {
            failures()++;
            std::printf("  an exception escaped the test\n");
        }
        ran++;
        std::printf("%s %s\n", failures() == before ? "PASS" : "FAIL", c.name);
        std::fflush(stdout);
    }
    std::printf("%d cases, %d failed checks%s\n", ran, failures(), skipped ? (", " + std::to_string(skipped) + " QuickJS-only skipped").c_str() : "");
    // A shard may get no case; an unsharded run must get some.
    return failures() == 0 && (ran > 0 || shards > 1 || skipped > 0) ? 0 : 1;
}

} // namespace wr_test

#define WR_TEST(name) \
    static void name(); \
    static wr_test::Register name##_registration(#name, name); \
    static void name()

/// A case that runs on QuickJS only: what it tests is QuickJS's (its JS heap's memory limit, its fake-clock polls), and
/// Tests/JSC/Expectations.md says why JSC differs. A run on another engine (WR_TEST_ENGINE=jsc) skips it.
#define WR_QUICKJS_ONLY(name) \
    static void name(); \
    static wr_test::Register name##_registration(#name, name, "", true); \
    static void name()

/// A case of `category` (an identifier: timing, randomEdits), which WR_TEST_CATEGORY selects.
#define WR_TEST_IN(category, name) \
    static void name(); \
    static wr_test::Register name##_registration(#name, name, #category); \
    static void name()

#define CHECK(cond) \
    do { \
        if (!(cond)) { \
            wr_test::failures()++; \
            std::printf("  %s:%d: CHECK(%s)\n", __FILE__, __LINE__, #cond); \
        } \
    } while (0)

#define CHECK_EQ(a, b) \
    do { \
        auto _a = (a); \
        auto _b = (b); \
        if (!(_a == _b)) { \
            wr_test::failures()++; \
            std::printf("  %s:%d: CHECK_EQ(%s, %s)\n", __FILE__, __LINE__, #a, #b); \
        } \
    } while (0)

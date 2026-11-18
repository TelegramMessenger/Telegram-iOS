// The one JavaScriptCore function the backend calls that no SDK header declares, in debug builds only (spec D9): a
// synchronous collection for tests. A release build, which is what CI uploads, uses JavaScriptCore's public API alone
// (JSCImportCheck.py checks it). Everything else has a public equivalent or goes without: the DOM's bytes reach JSC's
// collector as ArrayBuffers (JSCMemoryAccount); the runtime's check runs at binding calls and entry returns instead of
// on JSC's private execution time limit (JSCCx::checkIfDue); unhandled rejections are not tracked
// (Tests/JSC/Expectations.md).
#pragma once

#include <JavaScriptCore/JavaScriptCore.h>

#if !defined(NDEBUG)
extern "C" {

/// JSBasePrivate.h: a full collection now, finalizers included (Cx::collectGarbage, which only tests call). Weak, so a
/// system without it still launches; a debug build where it is missing has no JSC (jsc::privateFunctionsAvailable).
#define WR_JSC_SYNCHRONOUS_COLLECTION 1
__attribute__((weak_import)) void JSSynchronousGarbageCollectForDebugging(JSContextRef ctx);

}
#endif

namespace wr::jsc {

/// Whether every private function above resolved: always in a release build, which declares none.
inline bool privateFunctionsAvailable() {
#if defined(WR_JSC_SYNCHRONOUS_COLLECTION)
    return JSSynchronousGarbageCollectForDebugging != nullptr;
#else
    return true;
#endif
}

} // namespace wr::jsc

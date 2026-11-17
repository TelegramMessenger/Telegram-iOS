// JavaScriptCore's functions the backend needs that no SDK header declares (spec D7, D9: exported by
// JavaScriptCore.tbd since iOS 13). Declared here, weak-imported and called directly. Everything with a public
// equivalent uses it instead: the DOM's bytes reach JSC's collector as ArrayBuffers (JSCMemoryAccount), and the time
// limit is lifted by an infinite one. If any of these is missing at run time JSC is unavailable, and a widget that
// asks for it fails to start (all or none, jsc::privateFunctionsAvailable): the engine is the server's or Debug
// Settings' to change, never the runtime's.
#pragma once

#include <JavaScriptCore/JavaScriptCore.h>

extern "C" {

/// JSContextRefPrivate.h: JSC asks the callback once `limit` seconds of CPU have run since the entry (or since the last
/// time it answered false); true terminates the script.
typedef bool (*JSShouldTerminateCallback)(JSContextRef ctx, void* context);
__attribute__((weak_import)) void JSContextGroupSetExecutionTimeLimit(JSContextGroupRef group, double limit, JSShouldTerminateCallback callback,
                                                                      void* context);
/// JSContextRefPrivate.h: `function` is called with the promise and the reason of each rejection still unhandled when
/// the microtasks drain.
__attribute__((weak_import)) void JSGlobalContextSetUnhandledRejectionCallback(JSGlobalContextRef ctx, JSObjectRef function, JSValueRef* exception);
#if !defined(NDEBUG)
/// JSBasePrivate.h: a full collection now, finalizers included (Cx::collectGarbage, which only tests call). Debug builds
/// only: a release build, which is what CI uploads, imports one private function fewer (JSCImportCheck.py checks it).
#define WR_JSC_SYNCHRONOUS_COLLECTION 1
__attribute__((weak_import)) void JSSynchronousGarbageCollectForDebugging(JSContextRef ctx);
#endif

}

namespace wr::jsc {

/// Whether every private function above resolved.
inline bool privateFunctionsAvailable() {
    return JSContextGroupSetExecutionTimeLimit && JSGlobalContextSetUnhandledRejectionCallback
#if defined(WR_JSC_SYNCHRONOUS_COLLECTION)
           && JSSynchronousGarbageCollectForDebugging
#endif
        ;
}

} // namespace wr::jsc

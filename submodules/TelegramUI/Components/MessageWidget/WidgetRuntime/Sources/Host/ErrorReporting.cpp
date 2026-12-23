#include "Sources/Host/ErrorReporting.h"

#include <optional>

#include "Generated/Bindings.h"
#include "Sources/Events/Dispatch.h"
#include "Sources/Events/Event.h"
#include "Sources/Host/EventLoop.h"
#include "Sources/Host/HostState.h"
#include "Sources/Host/Window.h"
#include "Sources/Runtime/Host.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Callbacks.h"

namespace wr {

namespace {

/// ToString(value) (its first `maxUnits` code units when given: a diagnostic copies only what it keeps), or nullopt
/// when ToString threw (a Symbol, a throwing toString): that exception is dropped, not reported, so a report cannot
/// recurse through it (R5). The conversion counts as script (Runtime::ConversionScope): no checkpoint runs inside it. A
/// stop (the CPU slice, out of memory) throws Aborted.
std::optional<String> stringOf(Cx* ctx, const Local& value, std::optional<size_t> maxUnits = std::nullopt) {
    try {
        Runtime::ConversionScope conversion(Runtime::from(ctx));
        return maxUnits ? ctx->toStringPrefix(value, *maxUnits) : ctx->toString(value);
    } catch (const Thrown&) {
        const Local failure = ctx->takeException();
        Runtime::from(ctx).throwIfFatal(ctx, failure);
        return std::nullopt;
    }
}

} // namespace

ErrorLocation errorLocation(Cx* ctx, const Local& exception) {
    try {
        // A JS-visible read (a script can redefine `stack`), counted as script like the conversions; a throwing getter
        // gives no location.
        Runtime::ConversionScope conversion(Runtime::from(ctx));
        return ctx->errorLocation(exception).value_or(ErrorLocation{});
    } catch (const Thrown&) {
        const Local failure = ctx->takeException();
        Runtime::from(ctx).throwIfFatal(ctx, failure);
        return ErrorLocation{};
    } catch (...) {
        abortForCaughtException(ctx);
    }
}

std::string describeForHost(Cx* ctx, const Local& value, const char* prefix) {
    try {
        std::optional<String> text = stringOf(ctx, value, kMaxDiagnosticBytes + 1);
        return prefix + (text ? text->utf8Prefix(kMaxDiagnosticBytes, nullptr) : std::string("exception"));
    } catch (...) {
        abortForCaughtException(ctx);
    }
}

void reportTheException(Cx* ctx, Value owned) {
    const Local exception = std::move(owned);
    try {
        Runtime::from(ctx).throwIfFatal(ctx, exception);
        EventLoop& loop = EventLoop::of(ctx);
        // HTML "extract error information" (Ruling 14).
        std::optional<String> text = stringOf(ctx, exception);
        ErrorLocation location = errorLocation(ctx, exception);
        bool notHandled = true;
        HostState* host = HostState::find(ctx);
        if (host && !loop.reportingError()) {
            // HTML's error reporting mode: an exception thrown while the ErrorEvent is dispatched goes to the host only.
            loop.setReportingError(true);
            struct Reset {
                EventLoop& loop;
                ~Reset() { loop.setReportingError(false); }
            } reset{loop};
            idl::ErrorEventInit init;
            init.cancelable = true;
            init.message = String::fromUTF8(ctx, "Uncaught ").concat(ctx, text ? *text : String::fromUTF8(ctx, "exception"));
            init.filename = location.filename;
            init.lineno = location.lineno;
            init.colno = location.colno;
            init.error = Value(exception);
            Ref<ErrorEvent> event = ErrorEvent::construct(ctx, String::fromUTF8(ctx, "error"), std::move(init));
            event->setIsTrusted(true);
            // A listener's exception is reported inside dispatch (here, to the host only); a stop in one throws Aborted,
            // and dispatch's own failure (the memory limit) Thrown or std::bad_alloc (C3): the catch below makes each
            // Aborted.
            notHandled = dispatch(ctx, *event, host->window());
        }
        if (notHandled) {
            std::string detail = "Uncaught " + (text ? text->utf8Prefix(kMaxDiagnosticBytes, nullptr) : std::string("exception"));
            if (!location.filename.empty()) {
                detail += " (" + location.filename.utf8Prefix(kMaxDiagnosticBytes, nullptr) + ":" + std::to_string(location.lineno) + ":" +
                          std::to_string(location.colno) + ")";
            }
            Runtime::from(ctx).host().diagnostic("uncaught-exception", detail);
        }
    } catch (...) {
        abortForCaughtException(ctx);
    }
}

namespace {

Value reportedResult(Cx* ctx, CallResult result) {
    if (result.status == CallStatus::Threw) {
        Runtime::from(ctx).reportException(ctx, std::move(result.value));
        return ctx->undefined();
    }
    return std::move(result.value);
}

} // namespace

Value invokeWithReport(Cx* ctx, const Local& fn, const Local& thisArg, std::span<const Local> args) {
    return reportedResult(ctx, callFunction(ctx, fn, thisArg, args));
}

Value invokeWithReportWithValues(Cx* ctx, const Local& fn, const Local& thisArg, std::span<const Value> args) {
    return reportedResult(ctx, callFunctionWithValues(ctx, fn, thisArg, args));
}

} // namespace wr

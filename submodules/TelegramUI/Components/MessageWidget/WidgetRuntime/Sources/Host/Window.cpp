#include "Sources/Host/Window.h"
#include "Sources/Host/TelegramWidget.h"

#include "Generated/Bindings.h"
#include "Sources/DOM/DOM.h"
#include "Sources/Host/Base64.h"
#include "Sources/Host/StructuredClone.h"
#include "Sources/Host/Crypto.h"
#include "Sources/Host/ErrorReporting.h"
#include "Sources/Host/EventLoop.h"
#include "Sources/Host/Links.h"
#include "Sources/Host/Location.h"
#include "Sources/Host/Performance.h"

namespace wr {

namespace {

/// The job queueMicrotask queues. HTML invokes the callback with this undefined (QuickJS's own queueMicrotask, which
/// installGlobalMembers deleted, passes the global object). What it throws is the job's exception: the checkpoint
/// reports it.
/// args: the callback. What it throws is reported by the checkpoint.
void microtaskJob(Cx* ctx, std::span<const Local> args) {
    ctx->call(args[0], ctx->undefined(), {});
}

} // namespace

Document* Window::document(Cx* ctx) {
    return &DOMState::of(ctx).document();
}

Location* Window::location(Cx* ctx) {
    if (m_location.isUndefined()) {
        m_location.set(*this, create<Location>(ctx, idl::kLocation)->object(ctx));
    }
    return m_location.as<Location>(this->heap());
}

wr::TelegramWidget* Window::TelegramWidget(Cx* ctx) {
    if (m_telegramWidget.isUndefined()) {
        m_telegramWidget.set(*this, create<wr::TelegramWidget>(ctx, idl::kTelegramWidget, ctx)->object(ctx));
    }
    return m_telegramWidget.as<wr::TelegramWidget>(this->heap());
}

Navigator* Window::navigator(Cx* ctx) {
    if (m_navigator.isUndefined()) {
        m_navigator.set(*this, create<Navigator>(ctx, idl::kNavigator)->object(ctx));
    }
    return m_navigator.as<Navigator>(this->heap());
}

Value Window::open(Cx* ctx, String url, String, String) {
    // SDK v1 §2.5: an <a href>'s route, and always null (no browsing contexts).
    if (!url.empty()) {
        followLink(ctx, url);
    }
    return ctx->null();
}

Value Window::structuredClone(Cx* ctx, Value value, std::optional<Value> options) {
    if (options && ctx->isObject(*options)) {
        const Local transfer = ctx->get(*options, "transfer");
        // ToLength(transfer.length).
        const int64_t length = ctx->isUndefined(transfer) ? 0 : ctx->toLength(ctx->get(transfer, "length"));
        if (length > 0) {
            throw DOMError{"DataCloneError", "structuredClone: transferring is not supported."};
        }
    }
    return structuredCloneValue(ctx, value);
}

String Window::btoa(Cx* ctx, String data) {
    return base64Encode(ctx, data);
}

String Window::atob(Cx* ctx, String data) {
    return forgivingBase64Decode(ctx, data);
}

Crypto* Window::crypto(Cx* ctx) {
    if (m_crypto.isUndefined()) {
        m_crypto.set(*this, create<Crypto>(ctx, idl::kCrypto)->object(ctx));
    }
    return m_crypto.as<Crypto>(this->heap());
}

Performance* Window::performance(Cx* ctx) {
    if (m_performance.isUndefined()) {
        m_performance.set(*this, create<Performance>(ctx, idl::kPerformance)->object(ctx));
    }
    return m_performance.as<Performance>(this->heap());
}

void Window::queueMicrotask(Cx* ctx, Callback callback) {
    // The job holds its own reference to the callback until it has run.
    const Local args[1] = {callback};
    ctx->enqueueJob(microtaskJob, args);
}

void Window::reportError(Cx* ctx, Value e) {
    reportTheException(ctx, std::move(e));
}

int32_t Window::setTimeout(Cx* ctx, std::variant<String, Callback> handler, int32_t timeout, std::vector<Value> arguments) {
    return EventLoop::of(ctx).timers().start(ctx, std::move(handler), timeout, std::move(arguments), false);
}

int32_t Window::setInterval(Cx* ctx, std::variant<String, Callback> handler, int32_t timeout, std::vector<Value> arguments) {
    return EventLoop::of(ctx).timers().start(ctx, std::move(handler), timeout, std::move(arguments), true);
}

void Window::clearTimeout(Cx* ctx, int32_t id) {
    EventLoop::of(ctx).timers().clear(ctx, id);
}

void Window::clearInterval(Cx* ctx, int32_t id) {
    EventLoop::of(ctx).timers().clear(ctx, id);
}

uint32_t Window::requestAnimationFrame(Cx* ctx, Callback callback) {
    return EventLoop::of(ctx).animationFrames().request(ctx, std::move(callback));
}

void Window::cancelAnimationFrame(Cx* ctx, uint32_t handle) {
    EventLoop::of(ctx).animationFrames().cancel(ctx, handle);
}

bool Window::defaultPassive(Cx* ctx, AtomId type) {
    DOMState& state = DOMState::of(ctx);
    return type == state.name(Name::touchstart) || type == state.name(Name::touchmove) || type == state.name(Name::wheel) ||
           type == state.name(Name::mousewheel);
}

void Window::trace(Tracer& t) const {
    m_location.mark(t);
    m_telegramWidget.mark(t);
    m_navigator.mark(t);
    m_performance.mark(t);
    m_localStorage.mark(t);
    m_sessionStorage.mark(t);
    m_crypto.mark(t);
    if (m_heldMediaQueryLists) {
        for (const Held& held : *m_heldMediaQueryLists) {
            held.mark(t);
        }
    }
    if (m_observers) {
        for (const Held& held : *m_observers) {
            held.mark(t);
        }
    }
    EventTarget::trace(t);
}

void Window::dispose() {
    m_location.clear(*this);
    m_telegramWidget.clear(*this);
    m_navigator.clear(*this);
    m_performance.clear(*this);
    m_localStorage.clear(*this);
    m_sessionStorage.clear(*this);
    m_crypto.clear(*this);
    if (m_heldMediaQueryLists) {
        for (Held& held : *m_heldMediaQueryLists) {
            held.clear(*this);
        }
        destroyInAccount(this->heap().memory(), m_heldMediaQueryLists);
        m_heldMediaQueryLists = nullptr;
    }
    if (m_observers) {
        for (Held& held : *m_observers) {
            held.clear(*this);
        }
        destroyInAccount(this->heap().memory(), m_observers);
        m_observers = nullptr;
    }
    EventTarget::dispose();
}

void Window::holdObserver(Cx* ctx, PlatformObject& observer) {
    if (!m_observers) {
        m_observers = makeInAccount<Vector<Held>>(memoryOf(ctx), Allocator<Held>(ctx));
    }
    // The slot first (it can fail at the memory limit), then the reference.
    m_observers->emplace_back();
    m_observers->back().set(*this, observer.object(ctx));
}

void Window::releaseObserver(Cx* ctx, PlatformObject& observer) {
    if (!m_observers) {
        return;
    }
    for (size_t i = 0; i < m_observers->size(); i++) {
        if ((*m_observers)[i].as<PlatformObject>(this->heap()) == &observer) {
            Held held = (*m_observers)[i];
            m_observers->erase(m_observers->begin() + ptrdiff_t(i));
            // Possibly the observer's last reference: nothing touches it after this.
            held.clear(*this);
            return;
        }
    }
}

} // namespace wr

#include "Sources/DOM/IntersectionObserver.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <optional>
#include <string>

#include "Sources/DOM/DOM.h"
#include "Sources/Host/ErrorReporting.h"
#include "Sources/Host/EventLoop.h"
#include "Sources/Host/HostState.h"
#include "Sources/Host/Performance.h"
#include "Sources/Host/Task.h"
#include "Sources/Host/Window.h"
#include "Sources/Render/RenderTree.h"
#include "Sources/Support/Errors.h"

namespace wr {

namespace {

bool isSpace(char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f';
}

/// One margin token: a number with px or %, or a bare 0.
bool parseMargin(const std::string& token, double& value, bool& percent) {
    size_t unit = token.size();
    percent = false;
    if (token.size() > 1 && token.back() == '%') {
        unit = token.size() - 1;
        percent = true;
    } else if (token.size() > 2 && token.compare(token.size() - 2, 2, "px") == 0) {
        unit = token.size() - 2;
    }
    const std::string number = token.substr(0, unit);
    if (number.empty()) {
        return false;
    }
    char* end = nullptr;
    value = std::strtod(number.c_str(), &end);
    if (end != number.c_str() + number.size() || !std::isfinite(value)) {
        return false;
    }
    // A unitless length is only 0.
    return unit != token.size() || value == 0;
}

std::string formatNumber(double value) {
    if (value == std::floor(value) && std::fabs(value) < 1e15) {
        return std::to_string(static_cast<long long>(value));
    }
    char buffer[32];
    std::snprintf(buffer, sizeof(buffer), "%.17g", value);
    return buffer;
}

RenderBox intersect(const RenderBox& a, const RenderBox& b, bool& adjacent) {
    const double left = std::max(a.x, b.x);
    const double top = std::max(a.y, b.y);
    const double right = std::min(a.x + a.width, b.x + b.width);
    const double bottom = std::min(a.y + a.height, b.y + b.height);
    adjacent = left <= right && top <= bottom;
    return adjacent ? RenderBox{left, top, right - left, bottom - top} : RenderBox{};
}

bool isInclusiveAncestor(const Node* ancestor, const Node* node) {
    for (const Node* n = node; n; n = n->parent()) {
        if (n == ancestor) {
            return true;
        }
    }
    return false;
}

} // namespace

// MARK: IntersectionObserverEntry

DOMRectReadOnly* IntersectionObserverEntry::rootBounds(Cx*) {
    return m_rootBounds.isUndefined() ? nullptr : m_rootBounds.as<DOMRectReadOnly>(this->heap());
}

DOMRectReadOnly* IntersectionObserverEntry::boundingClientRect(Cx*) {
    return m_boundingClientRect.as<DOMRectReadOnly>(this->heap());
}

DOMRectReadOnly* IntersectionObserverEntry::intersectionRect(Cx*) {
    return m_intersectionRect.as<DOMRectReadOnly>(this->heap());
}

Element* IntersectionObserverEntry::target(Cx*) {
    return m_target.as<Element>(this->heap());
}

void IntersectionObserverEntry::trace(Tracer& t) const {
    m_rootBounds.mark(t);
    m_boundingClientRect.mark(t);
    m_intersectionRect.mark(t);
    m_target.mark(t);
}

void IntersectionObserverEntry::dispose() {
    m_rootBounds.clear(*this);
    m_boundingClientRect.clear(*this);
    m_intersectionRect.clear(*this);
    m_target.clear(*this);
}

// MARK: IntersectionObserver

IntersectionObserver::IntersectionObserver(Cx* ctx)
    : m_thresholds(Allocator<double>(ctx)), m_observations(Allocator<Observation>(ctx)),
      m_queue(Allocator<Held>(ctx)) {}

Ref<IntersectionObserver> IntersectionObserver::construct(Cx* ctx, Callback callback, idl::IntersectionObserverInit options) {
    // rootMargin: one to four tokens, CSS margin order. Nothing longer than kMaxRootMarginBytes is one (the V3b
    // review's I1: refused before it is copied), and the fifth token ends the scan.
    constexpr size_t kMaxRootMarginBytes = 1024;
    bool cut = false;
    const std::string margin = options.rootMargin.utf8Prefix(kMaxRootMarginBytes, &cut);
    if (cut) {
        throw DOMError{"SyntaxError", "rootMargin must be one to four lengths in px or %."};
    }
    std::vector<std::string> tokens;
    for (size_t i = 0; i < margin.size() && tokens.size() <= 4;) {
        while (i < margin.size() && isSpace(margin[i])) {
            i++;
        }
        size_t start = i;
        while (i < margin.size() && !isSpace(margin[i])) {
            i++;
        }
        if (i > start) {
            tokens.push_back(margin.substr(start, i - start));
        }
    }
    if (tokens.empty() || tokens.size() > 4) {
        throw DOMError{"SyntaxError", "rootMargin must be one to four lengths in px or %."};
    }
    std::array<Margin, 4> parsed;
    std::vector<Margin> given;
    for (const std::string& token : tokens) {
        Margin m;
        if (!parseMargin(token, m.value, m.percent)) {
            throw DOMError{"SyntaxError", "rootMargin must be one to four lengths in px or %."};
        }
        given.push_back(m);
    }
    // Top, right, bottom, left, as the margin shorthand fills them.
    parsed[0] = given[0];
    parsed[1] = given.size() > 1 ? given[1] : given[0];
    parsed[2] = given.size() > 2 ? given[2] : given[0];
    parsed[3] = given.size() > 3 ? given[3] : parsed[1];

    // threshold: a number or an array of numbers (WebIDL's (double or sequence<double>), converted here), each checked
    // as it is converted: not a finite number is a TypeError (a restricted double), outside [0, 1] a RangeError.
    Vector<double> thresholds{Allocator<double>(ctx)};
    const Local thresholdValue = options.threshold ? Local(*options.threshold) : ctx->undefined();
    auto toNumber = [&](const Local& v) {
        const double d = ctx->toNumber(v);
        if (!std::isfinite(d)) {
            throw TypeError{"Threshold values must be finite numbers."};
        }
        if (d < 0 || d > 1) {
            throw RangeError{"Threshold values must be numbers between 0 and 1."};
        }
        return d;
    };
    if (ctx->isUndefined(thresholdValue)) {
        thresholds.push_back(0);
    } else if (ctx->isArray(thresholdValue)) {
        const double length = ctx->toNumber(ctx->get(thresholdValue, "length"));
        for (uint32_t i = 0; double(i) < length; i++) {
            thresholds.push_back(toNumber(ctx->get(thresholdValue, i)));
        }
    } else {
        thresholds.push_back(toNumber(thresholdValue));
    }
    if (thresholds.empty()) {
        thresholds.push_back(0);
    }
    std::sort(thresholds.begin(), thresholds.end());

    Ref<IntersectionObserver> observer = create<IntersectionObserver>(ctx, idl::kIntersectionObserver, ctx);
    observer->m_callback.set(*observer, callback);
    if (Element* root = options.root) {
        observer->m_root.set(*observer, root->object(ctx));
    }
    observer->m_margin = parsed;
    observer->m_thresholds.assign(thresholds.begin(), thresholds.end());
    return observer;
}

Element* IntersectionObserver::root(Cx*) {
    return m_root.isUndefined() ? nullptr : m_root.as<Element>(this->heap());
}

String IntersectionObserver::rootMargin(Cx* ctx) {
    std::string out;
    for (const Margin& m : m_margin) {
        if (!out.empty()) {
            out += ' ';
        }
        out += formatNumber(m.value) + (m.percent ? "%" : "px");
    }
    return String::fromUTF8(ctx, out);
}

Value IntersectionObserver::thresholds(Cx* ctx) {
    if (m_thresholdsArray.isUndefined()) {
        Local array = ctx->newArray();
        for (size_t i = 0; i < m_thresholds.size(); i++) {
            ctx->set(array, uint32_t(i), ctx->number(m_thresholds[i]));
        }
        ctx->freeze(array);
        m_thresholdsArray.set(*this, std::move(array));
    }
    return m_thresholdsArray.get(ctx);
}

void IntersectionObserver::observe(Cx* ctx, Element* target) {
    for (const Observation& observation : m_observations) {
        if (observation.target.as<Element>(this->heap()) == target) {
            return;
        }
    }
    const bool wasEmpty = m_observations.empty();
    Observation observation;
    observation.target.set(*this, target->object(ctx));
    m_observations.push_back(observation);
    if (wasEmpty) {
        HostState::of(ctx).window().holdObserver(ctx, *this);
    }
}

void IntersectionObserver::unobserve(Cx* ctx, Element* target) {
    for (size_t i = 0; i < m_observations.size(); i++) {
        if (m_observations[i].target.as<Element>(this->heap()) == target) {
            m_observations[i].target.clear(*this);
            m_observations.erase(m_observations.begin() + ptrdiff_t(i));
            if (m_observations.empty()) {
                HostState::of(ctx).window().releaseObserver(ctx, *this);
            }
            return;
        }
    }
}

void IntersectionObserver::disconnect(Cx* ctx) {
    if (m_observations.empty()) {
        return;
    }
    for (Observation& observation : m_observations) {
        observation.target.clear(*this);
    }
    m_observations.clear();
    HostState::of(ctx).window().releaseObserver(ctx, *this);
}

Value IntersectionObserver::queuedArray(Cx* ctx) {
    Local held = ctx->newArray();
    uint32_t index = 0;
    try {
        for (Held& entry : m_queue) {
            ctx->set(held, index++, entry.get(ctx));
            entry.clear(*this);
        }
    } catch (...) {
        for (Held& rest : m_queue) {
            rest.clear(*this);
        }
        m_queue.clear();
        throw;
    }
    m_queue.clear();
    return held;
}

Value IntersectionObserver::takeRecords(Cx* ctx) {
    return this->queuedArray(ctx);
}

bool IntersectionObserver::update(Cx* ctx, const RenderTree& render, double time) {
    Element* explicitRoot = this->root(ctx);
    // The root rectangle: the widget's whole area, or the root's padding box when it clips, else its border box.
    std::optional<RenderBox> rootRect;
    if (!explicitRoot) {
        rootRect = RenderBox{0, 0, render.layoutWidth(), render.documentHeight()};
    } else if (std::optional<RenderBox> clip = render.overflowClip(*explicitRoot)) {
        rootRect = render.visualBox(*explicitRoot, clip);
    } else {
        rootRect = render.visualBorderBox(*explicitRoot);
    }
    RenderBox rootBounds;
    if (rootRect) {
        const double w = rootRect->width;
        const double h = rootRect->height;
        auto px = [](const Margin& m, double basis) { return m.percent ? m.value * basis / 100.0 : m.value; };
        const double top = px(m_margin[0], h), right = px(m_margin[1], w), bottom = px(m_margin[2], h), left = px(m_margin[3], w);
        rootBounds = RenderBox{rootRect->x - left, rootRect->y - top, w + left + right, h + top + bottom};
    }
    bool queued = false;
    for (Observation& observation : m_observations) {
        Element& target = *observation.target.as<Element>(this->heap());
        std::optional<RenderBox> targetRect = render.visualBorderBox(target);
        bool isIntersecting = false;
        RenderBox intersection;
        if (targetRect && rootRect && (!explicitRoot || (explicitRoot != &target && isInclusiveAncestor(explicitRoot, &target)))) {
            RenderBox rect = *targetRect;
            bool adjacent = true;
            for (Element* ancestor = target.parentElementNode(); ancestor && ancestor != explicitRoot && adjacent;
                 ancestor = ancestor->parentElementNode()) {
                if (std::optional<RenderBox> clip = render.visualBox(*ancestor, render.overflowClip(*ancestor))) {
                    rect = intersect(rect, *clip, adjacent);
                }
            }
            if (adjacent) {
                rect = intersect(rect, rootBounds, adjacent);
            }
            isIntersecting = adjacent;
            if (isIntersecting) {
                intersection = rect;
            }
        }
        const double targetArea = targetRect ? targetRect->width * targetRect->height : 0;
        const double ratio = targetArea > 0 ? std::min(1.0, intersection.width * intersection.height / targetArea) : (isIntersecting ? 1.0 : 0.0);
        int thresholdIndex = int(m_thresholds.size());
        for (size_t i = 0; i < m_thresholds.size(); i++) {
            if (m_thresholds[i] > ratio) {
                thresholdIndex = int(i);
                break;
            }
        }
        if (thresholdIndex == observation.previousThresholdIndex && isIntersecting == observation.previousIsIntersecting) {
            continue;
        }
        observation.previousThresholdIndex = thresholdIndex;
        observation.previousIsIntersecting = isIntersecting;
        Ref<IntersectionObserverEntry> entry = create<IntersectionObserverEntry>(ctx, idl::kIntersectionObserverEntry);
        entry->m_time = time;
        if (rootRect) {
            entry->m_rootBounds.set(*entry, DOMRectReadOnly::make(ctx, rootBounds)->object(ctx));
        }
        entry->m_boundingClientRect.set(*entry, DOMRectReadOnly::make(ctx, targetRect.value_or(RenderBox{}))->object(ctx));
        entry->m_intersectionRect.set(*entry, DOMRectReadOnly::make(ctx, intersection)->object(ctx));
        entry->m_target.set(*entry, target.object(ctx));
        entry->m_isIntersecting = isIntersecting;
        entry->m_ratio = ratio;
        // The slot first (it can fail at the memory limit), then the reference.
        m_queue.emplace_back();
        m_queue.back().set(*this, entry->object(ctx));
        queued = true;
    }
    return queued;
}

void IntersectionObserver::notify(Cx* ctx) {
    if (m_queue.empty()) {
        return;
    }
    Value entries = this->queuedArray(ctx);
    Local callback = m_callback.get(ctx);
    Local self = this->object(ctx);
    Local argv[2] = {Local(std::move(entries)), self};
    invokeWithReport(ctx, callback, self, argv);
}

void IntersectionObserver::trace(Tracer& t) const {
    m_callback.mark(t);
    m_root.mark(t);
    m_thresholdsArray.mark(t);
    for (const Observation& observation : m_observations) {
        observation.target.mark(t);
    }
    for (const Held& entry : m_queue) {
        entry.mark(t);
    }
}

void IntersectionObserver::dispose() {
    m_callback.clear(*this);
    m_root.clear(*this);
    m_thresholdsArray.clear(*this);
    for (Observation& observation : m_observations) {
        observation.target.clear(*this);
    }
    m_observations.clear();
    for (Held& entry : m_queue) {
        entry.clear(*this);
    }
    m_queue.clear();
}

// MARK: Window

void Window::updateIntersectionObservations(Cx* ctx) {
    RenderTree* render = HostState::of(ctx).render();
    if (!render || !m_observers) {
        return;
    }
    const double time = this->performance(ctx)->now(ctx);
    bool queued = false;
    for (const Ref<IntersectionObserver>& observer : this->heldObservers<IntersectionObserver>(ctx)) {
        queued = observer->update(ctx, *render, time) || queued;
    }
    if (queued && !m_intersectionTaskQueued) {
        m_intersectionTaskQueued = true;
        HostState::of(ctx).loop().queueTask(TaskSource::DOMManipulation, makeTask(ctx, [](Cx* ctx) {
            HostState::of(ctx).window().notifyIntersectionObservers(ctx);
        }));
    }
}

void Window::notifyIntersectionObservers(Cx* ctx) {
    m_intersectionTaskQueued = false;
    for (const Ref<IntersectionObserver>& observer : this->heldObservers<IntersectionObserver>(ctx)) {
        observer->notify(ctx);
    }
}

} // namespace wr

// CSSOM View's geometry (V3 plan, Task 3): DOMRectReadOnly, DOMRect and DOMRectList, and the query every geometry
// member makes first. The members themselves (Element's client and scroll sizes and rects, HTMLElement's offsets,
// Document.elementFromPoint, Window's inner size) are defined in Geometry.cpp. Coordinates are CSS px from the
// document's top-left: a widget has no scrolling viewport.
#pragma once

#include "Sources/Engine/Cx.h"
#include "Sources/Support/PlatformObject.h"
#include <vector>

#include "Sources/DOM/Element.h"
#include "Sources/Engine/Atom.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Render/HitTest.h"
#include "Sources/Runtime/Runtime.h"

namespace wr {

class DOMRect;
class RenderTree;

/// A rectangle; its sides are min/max of the origin and the far corner, so a negative size reads as the spec says.
class DOMRectReadOnly : public PlatformObject {
public:
    explicit DOMRectReadOnly(const RenderBox& box) : m_box(box) {}

    double x(Cx*) const { return m_box.x; }
    double y(Cx*) const { return m_box.y; }
    double width(Cx*) const { return m_box.width; }
    double height(Cx*) const { return m_box.height; }
    double top(Cx*) const;
    double right(Cx*) const;
    double bottom(Cx*) const;
    double left(Cx*) const;
    /// `{x, y, width, height, top, right, bottom, left}`, as the default toJSON writes it.
    Object toJSON(Cx* ctx);

    /// A new DOMRect (what getBoundingClientRect returns).
    static Ref<DOMRect> make(Cx* ctx, const RenderBox& box);

private:
    RenderBox m_box;
};

class DOMPoint;

/// Geometry Interfaces' point, what SVGGeometryElement.getPointAtLength returns (V3b plan, Task 4).
class DOMPointReadOnly : public PlatformObject {
public:
    DOMPointReadOnly(double x, double y) : m_x(x), m_y(y) {}
    double x(Cx*) const { return m_x; }
    double y(Cx*) const { return m_y; }
    double z(Cx*) const { return 0; }
    double w(Cx*) const { return 1; }
    Object toJSON(Cx* ctx);
    static Ref<DOMPoint> make(Cx* ctx, double x, double y);

private:
    double m_x;
    double m_y;
};

class DOMPoint final : public DOMPointReadOnly {
public:
    using DOMPointReadOnly::DOMPointReadOnly;
};

/// The rectangle the geometry members return. Read-only here: its setters are not bound (IDL/README.md).
class DOMRect final : public DOMRectReadOnly {
public:
    using DOMRectReadOnly::DOMRectReadOnly;
};

/// getClientRects' answer: a static list that holds its rects.
class DOMRectList final : public PlatformObject {
public:
    explicit DOMRectList(Cx* ctx) : m_items(Allocator<Held>(ctx)) {}
    static Ref<DOMRectList> make(Cx* ctx, const std::vector<RenderBox>& boxes);

    uint32_t length(Cx*) { return uint32_t(m_items.size()); }
    DOMRect* item(Cx*, uint32_t index);
    /// The indexed exotic's read: a new reference, undefined past the end.
    Value indexedValue(Cx* ctx, uint32_t index);
    void trace(Tracer& t) const override;
    void dispose() override;

private:
    Vector<Held> m_items;
};

/// The layout a geometry member reads, after flushing what is pending (RenderTree::flushForQuery, whose time is the
/// task's query time). `query` is the question as upstream's shim would ask it (Runtime::countQuery), none for what
/// upstream answers without the renderer (the viewport, an element outside the document): past 128 counted queries in
/// one task, or 1000 ms of their time, the widget stops with StopReason::LayoutQuery and this throws Aborted. nullptr when
/// there is no render tree (a document that is not laid out).
RenderTree* layoutForQuery(Cx* ctx, std::optional<QueryKey> query);

/// The question a member of `element` asks (`kind`, with `args`), or none when the element is outside the document:
/// upstream's elQuery answers such an element without a round trip.
std::optional<QueryKey> elementQuery(Cx* ctx, const Element& element, QueryKind kind, uint64_t args = 0);

/// A point's question's arguments (elementFromPoint).
uint64_t pointArgs(double x, double y);

/// The size `element` is laid out at, its content box (CSS px, before transforms), after a layout query, and which of
/// its dimensions the CSS leaves auto; nullopt when it is not being rendered. HTML img's width and height when the
/// image is being rendered (widget-sandbox v0.2.3).
struct RenderedContentSize {
    double width = 0, height = 0;
    bool autoWidth = false, autoHeight = false;
};
std::optional<RenderedContentSize> renderedContentSize(Cx* ctx, const Element& element);

} // namespace wr

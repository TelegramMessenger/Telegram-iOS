// SVG geometry (V3b plan, Task 4): SVGGraphicsElement, SVGGeometryElement and SVGTextContentElement's queries, each a
// layout query reading the published layout through RenderTree (svgBBox, svgPathLength, svgPointAtLength,
// svgTextLength), in the element's user units.
#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include <cmath>
#include <cstring>

#include "Sources/DOM/DOM.h"
#include "Sources/Render/RenderTree.h"

namespace wr {

namespace {

/// upstream's svgQuery question: the method, with its argument (getPointAtLength's distance).
std::optional<QueryKey> svgQuery(Cx* ctx, const Element& element, uint64_t method, double argument = 0) {
    uint64_t bits = 0;
    std::memcpy(&bits, &argument, sizeof argument);
    return elementQuery(ctx, element, QueryKind::SVG, method * 0x100000001b3ULL ^ bits);
}

} // namespace

Ref<DOMRect> SVGGraphicsElement::getBBox(Cx* ctx, idl::SVGBoundingBoxOptions) {
    RenderTree* render = layoutForQuery(ctx, svgQuery(ctx, *this, 1));
    std::optional<RenderBox> box = render ? render->svgBBox(*this) : std::nullopt;
    return DOMRectReadOnly::make(ctx, box.value_or(RenderBox{}));
}

double SVGGeometryElement::getTotalLength(Cx* ctx) {
    RenderTree* render = layoutForQuery(ctx, svgQuery(ctx, *this, 2));
    std::optional<double> length = render ? render->svgPathLength(*this) : std::nullopt;
    return length.value_or(0);
}

Ref<DOMPoint> SVGGeometryElement::getPointAtLength(Cx* ctx, Unrestricted given) {
    const double distance = given.value;
    RenderTree* render = layoutForQuery(ctx, svgQuery(ctx, *this, 3, distance));
    std::optional<std::pair<double, double>> point =
        render ? render->svgPointAtLength(*this, std::isfinite(distance) ? distance : 0) : std::nullopt;
    return DOMPointReadOnly::make(ctx, point ? point->first : 0, point ? point->second : 0);
}

int32_t SVGTextContentElement::getNumberOfChars(Cx* ctx) {
    RenderTree* render = layoutForQuery(ctx, svgQuery(ctx, *this, 4));
    return render ? int32_t(render->svgTextUnits(*this)) : 0;
}

double SVGTextContentElement::getComputedTextLength(Cx* ctx) {
    RenderTree* render = layoutForQuery(ctx, svgQuery(ctx, *this, 5));
    std::optional<double> length = render ? render->svgTextLength(*this) : std::nullopt;
    return length.value_or(0);
}

} // namespace wr

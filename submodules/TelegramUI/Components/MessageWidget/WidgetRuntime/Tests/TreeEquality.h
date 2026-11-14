// The layer-tree codec's oracle: whether two trees are the same, every field compared exactly (floats by their bits,
// strings, enums, calc() trees by structure, glyph runs, font descriptions by value, images by their size and pixels).
// Fonts and images are compared by what they are, never by identity: a decoded tree has its own. A list marker's font,
// which nothing paints with and which carries no description, is compared by presence.
#pragma once

#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

#include "Sources/Render/LayerTree.h"
#include "Sources/Render/RenderHost.h"

namespace wr_test {

namespace tree_equality {

inline bool sameBits(float a, float b) {
    uint32_t x, y;
    std::memcpy(&x, &a, 4);
    std::memcpy(&y, &b, 4);
    return x == y;
}

inline bool sameBits(double a, double b) {
    uint64_t x, y;
    std::memcpy(&x, &a, 8);
    std::memcpy(&y, &b, 8);
    return x == y;
}

class Comparer {
public:
    Comparer(const wr::RenderHost& hostA, const wr::RenderHost& hostB) : m_hostA(hostA), m_hostB(hostB) {}

    std::string where;

    bool fail(const std::string& what) {
        if (where.empty()) {
            where = what;
        }
        return false;
    }

    bool f(float a, float b, const char* what) { return sameBits(a, b) || fail(std::string(what) + ": " + std::to_string(a) + " != " + std::to_string(b)); }
    bool d(double a, double b, const char* what) { return sameBits(a, b) || fail(std::string(what) + ": " + std::to_string(a) + " != " + std::to_string(b)); }
    bool i(long long a, long long b, const char* what) { return a == b || fail(std::string(what) + ": " + std::to_string(a) + " != " + std::to_string(b)); }
    bool s(const std::string& a, const std::string& b, const char* what) { return a == b || fail(std::string(what) + ": \"" + a + "\" != \"" + b + "\""); }

    bool color(const litehtml::web_color& a, const litehtml::web_color& b, const char* what) {
        return (a.red == b.red && a.green == b.green && a.blue == b.blue && a.alpha == b.alpha && a.is_current_color == b.is_current_color) || fail(what);
    }
    bool rect(const litehtml::position& a, const litehtml::position& b, const char* what) {
        return f(a.x, b.x, what) && f(a.y, b.y, what) && f(a.width, b.width, what) && f(a.height, b.height, what);
    }
    bool point(const litehtml::pointF& a, const litehtml::pointF& b, const char* what) { return f(a.x, b.x, what) && f(a.y, b.y, what); }
    bool radii(const litehtml::border_radiuses& a, const litehtml::border_radiuses& b) {
        return f(a.top_left_x, b.top_left_x, "radius") && f(a.top_left_y, b.top_left_y, "radius") && f(a.top_right_x, b.top_right_x, "radius") &&
               f(a.top_right_y, b.top_right_y, "radius") && f(a.bottom_right_x, b.bottom_right_x, "radius") &&
               f(a.bottom_right_y, b.bottom_right_y, "radius") && f(a.bottom_left_x, b.bottom_left_x, "radius") &&
               f(a.bottom_left_y, b.bottom_left_y, "radius");
    }

    bool calc(const litehtml::calc_node* a, const litehtml::calc_node* b) {
        if (!a || !b) {
            return (a == b) || fail("calc presence");
        }
        if (!i(a->kind, b->kind, "calc kind") || !i(a->nodes, b->nodes, "calc nodes") || !d(a->terms.px, b->terms.px, "calc px") ||
            !d(a->terms.percent, b->terms.percent, "calc %") || !d(a->terms.em, b->terms.em, "calc em") || !d(a->terms.rem, b->terms.rem, "calc rem") ||
            !d(a->terms.ex, b->terms.ex, "calc ex") || !d(a->terms.ch, b->terms.ch, "calc ch") || !i(a->children.size(), b->children.size(), "calc children")) {
            return false;
        }
        for (size_t k = 0; k < a->children.size(); k++) {
            if (!d(a->children[k].first, b->children[k].first, "calc factor") || !calc(a->children[k].second.get(), b->children[k].second.get())) {
                return false;
            }
        }
        return true;
    }

    bool length(const litehtml::css_length& a, const litehtml::css_length& b, const char* what) {
        if (!i(a.is_calc(), b.is_calc(), what) || !i(a.is_predefined(), b.is_predefined(), what) || !i(a.units(), b.units(), what)) {
            return false;
        }
        if (a.is_calc()) {
            return calc(a.calc().get(), b.calc().get());
        }
        if (a.is_predefined()) {
            return i(a.predef(), b.predef(), what);
        }
        return f(a.val(), b.val(), what);
    }

    bool shadow(const litehtml::shadow_paint& a, const litehtml::shadow_paint& b) {
        return f(a.x, b.x, "shadow x") && f(a.y, b.y, "shadow y") && f(a.blur, b.blur, "shadow blur") && f(a.spread, b.spread, "shadow spread") &&
               color(a.color, b.color, "shadow color") && i(a.inset, b.inset, "shadow inset") && i(a.generated, b.generated, "shadow generated");
    }

    bool filters(const litehtml::filter_vector& a, const litehtml::filter_vector& b) {
        if (!i(a.size(), b.size(), "filter count")) {
            return false;
        }
        for (size_t k = 0; k < a.size(); k++) {
            const auto& x = a[k];
            const auto& y = b[k];
            if (!i(x.kind, y.kind, "filter kind") || !f(x.amount, y.amount, "filter amount") || !length(x.x, y.x, "filter x") ||
                !length(x.y, y.y, "filter y") || !length(x.radius, y.radius, "filter radius") || !color(x.color, y.color, "filter color")) {
                return false;
            }
        }
        return true;
    }

    bool group(const litehtml::paint_group& a, const litehtml::paint_group& b) {
        const auto& m = a.matrix;
        const auto& n = b.matrix;
        return f(a.opacity, b.opacity, "opacity") && f(m.a, n.a, "matrix") && f(m.b, n.b, "matrix") && f(m.c, n.c, "matrix") && f(m.d, n.d, "matrix") &&
               f(m.tx, n.tx, "matrix") && f(m.ty, n.ty, "matrix") && i(a.backface_hidden, b.backface_hidden, "backface") &&
               rect(a.bounds, b.bounds, "group bounds") && i(a.exact_bounds, b.exact_bounds, "exact bounds");
    }

    bool background(const litehtml::background_layer& a, const litehtml::background_layer& b) {
        return rect(a.border_box, b.border_box, "border box") && radii(a.border_radius, b.border_radius) && rect(a.clip_box, b.clip_box, "clip box") &&
               rect(a.origin_box, b.origin_box, "origin box") && i(a.attachment, b.attachment, "attachment") && i(a.repeat, b.repeat, "repeat") &&
               i(a.is_root, b.is_root, "is root");
    }

    bool gradientBase(const litehtml::background_layer::gradient_base& a, const litehtml::background_layer::gradient_base& b) {
        if (!i(a.color_points.size(), b.color_points.size(), "color points") || !i(a.color_space, b.color_space, "color space") ||
            !i(a.hue_interpolation, b.hue_interpolation, "hue interpolation")) {
            return false;
        }
        for (size_t k = 0; k < a.color_points.size(); k++) {
            const auto& x = a.color_points[k];
            const auto& y = b.color_points[k];
            if (!f(x.offset, y.offset, "stop offset") || !color(x.color, y.color, "stop color") || !i(x.hint.has_value(), y.hint.has_value(), "hint") ||
                (x.hint && !f(*x.hint, *y.hint, "hint"))) {
                return false;
            }
        }
        return true;
    }

    bool path(const litehtml::vector_path& a, const litehtml::vector_path& b) {
        if (!i(a.ops.size(), b.ops.size(), "path ops") || !i(a.points.size(), b.points.size(), "path points") || !i(a.dashes.size(), b.dashes.size(), "dashes") ||
            !i(a.fill_gradient.stops.size(), b.fill_gradient.stops.size(), "svg stops")) {
            return false;
        }
        for (size_t k = 0; k < a.ops.size(); k++) {
            if (!i(a.ops[k], b.ops[k], "path op")) {
                return false;
            }
        }
        for (size_t k = 0; k < a.points.size(); k++) {
            if (!f(a.points[k], b.points[k], "path point")) {
                return false;
            }
        }
        for (size_t k = 0; k < a.dashes.size(); k++) {
            if (!f(a.dashes[k], b.dashes[k], "dash")) {
                return false;
            }
        }
        const auto& g = a.fill_gradient;
        const auto& h = b.fill_gradient;
        for (size_t k = 0; k < g.stops.size(); k++) {
            if (!f(g.stops[k].first, h.stops[k].first, "svg stop") || !color(g.stops[k].second, h.stops[k].second, "svg stop color")) {
                return false;
            }
        }
        return i(a.fill, b.fill, "fill") && color(a.fill_color, b.fill_color, "fill color") && i(a.evenodd, b.evenodd, "evenodd") &&
               i(a.stroke, b.stroke, "stroke") && color(a.stroke_color, b.stroke_color, "stroke color") && f(a.stroke_width, b.stroke_width, "stroke width") &&
               i(a.line_cap, b.line_cap, "line cap") && i(a.line_join, b.line_join, "line join") && f(a.miter_limit, b.miter_limit, "miter") &&
               f(a.dash_offset, b.dash_offset, "dash offset") && i(g.type, h.type, "svg gradient type") && f(g.x1, h.x1, "svg") && f(g.y1, h.y1, "svg") &&
               f(g.x2, h.x2, "svg") && f(g.y2, h.y2, "svg") && f(g.r, h.r, "svg") && f(g.fx, h.fx, "svg") && f(g.fy, h.fy, "svg");
    }

    bool description(const litehtml::font_description& a, const litehtml::font_description& b) {
        if (!s(a.family, b.family, "family") || !f(a.size, b.size, "font size") || !i(a.style, b.style, "font style") || !i(a.weight, b.weight, "weight") ||
            !i(a.decoration_line, b.decoration_line, "decoration line") || !length(a.decoration_thickness, b.decoration_thickness, "decoration thickness") ||
            !i(a.decoration_style, b.decoration_style, "decoration style") || !color(a.decoration_color, b.decoration_color, "decoration color") ||
            !s(a.emphasis_style, b.emphasis_style, "emphasis style") || !color(a.emphasis_color, b.emphasis_color, "emphasis color") ||
            !i(a.emphasis_position, b.emphasis_position, "emphasis position") || !f(a.letter_spacing, b.letter_spacing, "letter spacing") ||
            !i(a.smoothing, b.smoothing, "smoothing") || !f(a.shadow_x, b.shadow_x, "shadow x") || !f(a.shadow_y, b.shadow_y, "shadow y") ||
            !f(a.shadow_blur, b.shadow_blur, "shadow blur") || !color(a.shadow_color, b.shadow_color, "shadow color") ||
            !i(a.extra_shadows.size(), b.extra_shadows.size(), "extra shadows") || !i(a.tabular_nums, b.tabular_nums, "tabular nums")) {
            return false;
        }
        for (size_t k = 0; k < a.extra_shadows.size(); k++) {
            const auto& x = a.extra_shadows[k];
            const auto& y = b.extra_shadows[k];
            if (!f(x.x, y.x, "extra shadow") || !f(x.y, y.y, "extra shadow") || !f(x.blur, y.blur, "extra shadow") || !color(x.color, y.color, "extra shadow")) {
                return false;
            }
        }
        return true;
    }

    bool image(const wr::DecodedImage& a, const wr::DecodedImage& b) {
        if (!d(a.width, b.width, "image width") || !d(a.height, b.height, "image height")) {
            return false;
        }
        if (!a.image || !b.image) {
            return (!a.image && !b.image) || fail("image presence");
        }
        std::vector<uint8_t> pa, pb;
        int wa = 0, ha = 0, wb = 0, hb = 0;
        const bool ca = m_hostA.copyPixels(*a.image, pa, wa, ha);
        const bool cb = m_hostB.copyPixels(*b.image, pb, wb, hb);
        return (ca && cb) ? (i(wa, wb, "pixel width") && i(ha, hb, "pixel height") && (pa == pb || fail("pixels"))) : fail("pixels unreadable");
    }

    bool item(const wr::PaintItem& a, const wr::PaintItem& b) {
        if (!i(int(a.kind), int(b.kind), "item kind") || !rect(a.bounds, b.bounds, "item bounds") || !i(a.payload.index(), b.payload.index(), "payload")) {
            return false;
        }
        using namespace wr;
        switch (a.payload.index()) {
        case 0: {
            const auto& x = std::get<TextItem>(a.payload);
            const auto& y = std::get<TextItem>(b.payload);
            if (!s(x.text, y.text, "text") || !color(x.color, y.color, "text color") || !rect(x.pos, y.pos, "text pos") ||
                !i(bool(x.font), bool(y.font), "text font") || !i(bool(x.description), bool(y.description), "text description") ||
                (x.description && !description(*x.description, *y.description)) || !i(x.shaped.glyphs.size(), y.shaped.glyphs.size(), "glyphs") ||
                !i(x.shaped.advances.size(), y.shaped.advances.size(), "advances")) {
                return false;
            }
            for (size_t k = 0; k < x.shaped.glyphs.size(); k++) {
                if (!i(x.shaped.glyphs[k], y.shaped.glyphs[k], "glyph")) {
                    return false;
                }
            }
            for (size_t k = 0; k < x.shaped.advances.size(); k++) {
                if (!f(x.shaped.advances[k], y.shaped.advances[k], "advance")) {
                    return false;
                }
            }
            return true;
        }
        case 1: {
            const auto& x = std::get<ListMarkerItem>(a.payload);
            const auto& y = std::get<ListMarkerItem>(b.payload);
            return s(x.marker.image, y.marker.image, "marker image url") && i(x.marker.marker_type, y.marker.marker_type, "marker type") &&
                   color(x.marker.color, y.marker.color, "marker color") && rect(x.marker.pos, y.marker.pos, "marker pos") &&
                   i(x.marker.index, y.marker.index, "marker index") && i(x.marker.font, y.marker.font, "marker handle") &&
                   i(bool(x.font), bool(y.font), "marker font") && i(x.image.has_value(), y.image.has_value(), "marker image") &&
                   (!x.image || image(*x.image, *y.image));
        }
        case 2: {
            const auto& x = std::get<ImageItem>(a.payload);
            const auto& y = std::get<ImageItem>(b.payload);
            return background(x.layer, y.layer) && image(x.image, y.image);
        }
        case 3: {
            const auto& x = std::get<FillItem>(a.payload);
            const auto& y = std::get<FillItem>(b.payload);
            return background(x.layer, y.layer) && color(x.color, y.color, "fill color");
        }
        case 4: {
            const auto& x = std::get<LinearGradientItem>(a.payload);
            const auto& y = std::get<LinearGradientItem>(b.payload);
            return background(x.layer, y.layer) && gradientBase(x.gradient, y.gradient) && point(x.gradient.start, y.gradient.start, "start") &&
                   point(x.gradient.end, y.gradient.end, "end");
        }
        case 5: {
            const auto& x = std::get<RadialGradientItem>(a.payload);
            const auto& y = std::get<RadialGradientItem>(b.payload);
            return background(x.layer, y.layer) && gradientBase(x.gradient, y.gradient) && point(x.gradient.position, y.gradient.position, "position") &&
                   point(x.gradient.radius, y.gradient.radius, "radius");
        }
        case 6: {
            const auto& x = std::get<ConicGradientItem>(a.payload);
            const auto& y = std::get<ConicGradientItem>(b.payload);
            return background(x.layer, y.layer) && gradientBase(x.gradient, y.gradient) && point(x.gradient.position, y.gradient.position, "position") &&
                   f(x.gradient.angle, y.gradient.angle, "angle") && f(x.gradient.radius, y.gradient.radius, "conic radius");
        }
        case 7: {
            const auto& x = std::get<BordersItem>(a.payload);
            const auto& y = std::get<BordersItem>(b.payload);
            const auto side = [&](const litehtml::border& p, const litehtml::border& q) {
                return f(p.width, q.width, "border width") && i(p.style, q.style, "border style") && color(p.color, q.color, "border color");
            };
            return side(x.borders.left, y.borders.left) && side(x.borders.top, y.borders.top) && side(x.borders.right, y.borders.right) &&
                   side(x.borders.bottom, y.borders.bottom) && radii(x.borders.radius, y.borders.radius) && rect(x.drawPos, y.drawPos, "draw pos") &&
                   i(x.root, y.root, "borders root");
        }
        case 8: {
            const auto& x = std::get<BoxShadowItem>(a.payload);
            const auto& y = std::get<BoxShadowItem>(b.payload);
            return rect(x.box, y.box, "shadow box") && radii(x.radius, y.radius) && shadow(x.shadow, y.shadow);
        }
        case 9:
            return path(std::get<PathItem>(a.payload).path, std::get<PathItem>(b.payload).path);
        case 10: {
            const auto& x = std::get<BackdropItem>(a.payload);
            const auto& y = std::get<BackdropItem>(b.payload);
            return filters(x.steps, y.steps) && rect(x.bounds, y.bounds, "backdrop bounds") && rect(x.box, y.box, "backdrop box") && radii(x.radius, y.radius);
        }
        case 11: {
            const auto& x = std::get<ClipItem>(a.payload);
            const auto& y = std::get<ClipItem>(b.payload);
            return rect(x.pos, y.pos, "clip pos") && radii(x.radius, y.radius);
        }
        case 12:
            return path(std::get<ClipPathItem>(a.payload).path, std::get<ClipPathItem>(b.payload).path);
        default:
            return true;
        }
    }

    bool layer(const wr::Layer& a, const wr::Layer& b) {
        if (!i(int(a.kind), int(b.kind), "layer kind") || !group(a.group, b.group) || !filters(a.filter, b.filter) || !rect(a.box, b.box, "layer box") ||
            !i(a.entries.size(), b.entries.size(), "entries")) {
            return false;
        }
        for (size_t k = 0; k < a.entries.size(); k++) {
            const auto& x = a.entries[k];
            const auto& y = b.entries[k];
            if (!i(x.index(), y.index(), "entry type")) {
                return false;
            }
            if (x.index() == 0 ? !item(std::get<wr::PaintItem>(x), std::get<wr::PaintItem>(y))
                               : !layer(*std::get<std::unique_ptr<wr::Layer>>(x), *std::get<std::unique_ptr<wr::Layer>>(y))) {
                return false;
            }
        }
        return true;
    }

private:
    const wr::RenderHost& m_hostA;
    const wr::RenderHost& m_hostB;
};

} // namespace tree_equality

/// Whether `a` (its fonts and images made by `hostA`) and `b` (by `hostB`) are the same tree; `where` names the first
/// difference.
inline bool sameTree(const wr::LayerTree& a, const wr::RenderHost& hostA, const wr::LayerTree& b, const wr::RenderHost& hostB, std::string* where) {
    tree_equality::Comparer comparer(hostA, hostB);
    const bool same = comparer.d(a.width(), b.width(), "tree width") && comparer.d(a.height(), b.height(), "tree height") &&
                      comparer.color(a.canvasColor(), b.canvasColor(), "canvas color") && comparer.layer(a.root(), b.root());
    if (where) {
        *where = comparer.where;
    }
    return same;
}

} // namespace wr_test

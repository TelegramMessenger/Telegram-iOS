#include "Sources/Render/LayerTreeCodec.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <unordered_set>
#include <utility>

#include <litehtml/css_parser.h>

#include "Sources/Host/CSSPolicy.h"

namespace wr {

const CodecLimits CodecLimits::standard{};

namespace {

constexpr uint8_t kMagic[4] = {'W', 'R', 'L', 'T'};
constexpr uint16_t kVersion = 1;
constexpr uint8_t kHasTree = 1, kHasRects = 2, kDrawsEffects = 4;
constexpr uint8_t kFlagsMask = kHasTree | kHasRects | kDrawsEffects;
enum : uint8_t { kLengthValue = 0, kLengthPredefined = 1, kLengthCalc = 2 };
enum : uint8_t { kEntryItem = 0, kEntryLayer = 1 };

/// The payload alternative each item kind carries (PaintItem::payload's order).
size_t payloadIndexOf(PaintItem::Kind kind) {
    switch (kind) {
    case PaintItem::Kind::Text: return 0;
    case PaintItem::Kind::ListMarker: return 1;
    case PaintItem::Kind::Image: return 2;
    case PaintItem::Kind::SolidFill: return 3;
    case PaintItem::Kind::LinearGradient: return 4;
    case PaintItem::Kind::RadialGradient: return 5;
    case PaintItem::Kind::ConicGradient: return 6;
    case PaintItem::Kind::Borders: return 7;
    case PaintItem::Kind::BoxShadow: return 8;
    case PaintItem::Kind::Path: return 9;
    case PaintItem::Kind::Backdrop: return 10;
    case PaintItem::Kind::SetClip: return 11;
    case PaintItem::Kind::SetClipPath: return 12;
    case PaintItem::Kind::DelClip:
    case PaintItem::Kind::SuspendClips:
    case PaintItem::Kind::ResumeClips: return 13;
    }
    return 13;
}

/// The floats a path op takes from `points`.
size_t pointsOf(litehtml::vector_path::op_t op) {
    switch (op) {
    case litehtml::vector_path::move:
    case litehtml::vector_path::line: return 2;
    case litehtml::vector_path::quad: return 4;
    case litehtml::vector_path::cubic: return 6;
    case litehtml::vector_path::close: return 0;
    }
    return 0;
}

/// One item's effect on its layer's clips: nullptr when it keeps them balanced and within the limit, else the refusal.
const char* clipStep(PaintItem::Kind kind, uint32_t& open, uint32_t& suspended, const CodecLimits& limits) {
    switch (kind) {
    case PaintItem::Kind::SetClip:
    case PaintItem::Kind::SetClipPath:
        return ++open > limits.openClips ? "open clips" : nullptr;
    case PaintItem::Kind::DelClip:
        if (open == 0) {
            return "a del-clip closes no clip";
        }
        open--;
        return nullptr;
    case PaintItem::Kind::SuspendClips:
        return ++suspended > limits.openClips ? "open clips" : nullptr;
    case PaintItem::Kind::ResumeClips:
        if (suspended == 0) {
            return "a resume-clips resumes nothing";
        }
        suspended--;
        return nullptr;
    default:
        return nullptr;
    }
}

bool validUtf8(const uint8_t* s, size_t n) {
    size_t i = 0;
    while (i < n) {
        const uint8_t c = s[i];
        if (c < 0x80) {
            i++;
            continue;
        }
        size_t length;
        uint32_t cp;
        if ((c & 0xE0) == 0xC0) {
            if (c < 0xC2) {
                return false;
            }
            length = 2;
            cp = c & 0x1F;
        } else if ((c & 0xF0) == 0xE0) {
            length = 3;
            cp = c & 0x0F;
        } else if ((c & 0xF8) == 0xF0) {
            if (c > 0xF4) {
                return false;
            }
            length = 4;
            cp = c & 0x07;
        } else {
            return false;
        }
        if (n - i < length) {
            return false;
        }
        for (size_t k = 1; k < length; k++) {
            const uint8_t next = s[i + k];
            if ((next & 0xC0) != 0x80) {
                return false;
            }
            cp = (cp << 6) | (next & 0x3F);
        }
        if ((length == 3 && (cp < 0x800 || (cp >= 0xD800 && cp <= 0xDFFF))) || (length == 4 && (cp < 0x10000 || cp > 0x10FFFF))) {
            return false;
        }
        i += length;
    }
    return true;
}

// ---- Writing. ----

class Writer {
public:
    std::vector<uint8_t> bytes;
    std::string failure;

    bool fail(const char* limit) {
        if (failure.empty()) {
            failure = limit;
        }
        return false;
    }
    bool ok() const { return failure.empty(); }

    void u8(uint8_t v) { bytes.push_back(v); }
    void u16(uint16_t v) {
        u8(uint8_t(v));
        u8(uint8_t(v >> 8));
    }
    void varint(uint32_t v) {
        while (v >= 0x80) {
            u8(uint8_t(v) | 0x80);
            v >>= 7;
        }
        u8(uint8_t(v));
    }
    void zigzag(int32_t v) { varint((uint32_t(v) << 1) ^ uint32_t(v >> 31)); }
    /// `infinite`: ±infinity is allowed (a rect's); NaN never is.
    void f32(float v, bool infinite = false) {
        if (std::isnan(v) || (!infinite && std::isinf(v))) {
            fail("a number is not finite");
        }
        uint32_t bits;
        std::memcpy(&bits, &v, 4);
        for (int k = 0; k < 4; k++) {
            u8(uint8_t(bits >> (8 * k)));
        }
    }
    void f64(double v) {
        if (!std::isfinite(v)) {
            fail("a number is not finite");
        }
        uint64_t bits;
        std::memcpy(&bits, &v, 8);
        for (int k = 0; k < 8; k++) {
            u8(uint8_t(bits >> (8 * k)));
        }
    }
    void string(const std::string& s, uint32_t limit, const char* what) {
        if (s.size() > limit) {
            fail(what);
        } else if (!validUtf8(reinterpret_cast<const uint8_t*>(s.data()), s.size())) {
            fail("a string is not UTF-8");
        }
        varint(uint32_t(std::min<size_t>(s.size(), limit)));
        bytes.insert(bytes.end(), s.begin(), s.begin() + std::min<size_t>(s.size(), limit));
    }
    void append(const std::vector<uint8_t>& other) { bytes.insert(bytes.end(), other.begin(), other.end()); }
};

using litehtml::calc_ref;

void writeLength(Writer& w, const litehtml::css_length& l, const CodecLimits& limits);
void writeColor(Writer& w, const litehtml::web_color& c);

/// The tree's encoding: the layers into `body`, the fonts and the images it refers to collected on the way.
class TreeWriter {
public:
    TreeWriter(const CodecLimits& limits, const std::unordered_map<const HostImage*, HeldImage>& held, uint32_t& nextImageId) :
        m_limits(limits), m_held(held), m_nextImageId(nextImageId) {}

    Writer body;
    std::vector<std::shared_ptr<const litehtml::font_description>> fonts;
    /// Every image the tree refers to, by identity: its id and, for one the decoder does not hold, its pixels.
    struct Referenced {
        uint32_t id;
        std::shared_ptr<const HostImage> image;
        bool isNew;
        /// A held image's bytes; a new one's once its pixels are read.
        size_t bytes;
    };
    std::unordered_map<const HostImage*, Referenced> images;
    std::vector<const HostImage*> newImages;

    bool tree(const Layer& root);

private:
    void color(const litehtml::web_color& c) { writeColor(body, c); }
    void rect(const litehtml::position& r) {
        body.f32(r.x, true);
        body.f32(r.y, true);
        body.f32(r.width, true);
        body.f32(r.height, true);
    }
    void point(const litehtml::pointF& p) {
        body.f32(p.x);
        body.f32(p.y);
    }
    void radii(const litehtml::border_radiuses& r) {
        body.f32(r.top_left_x);
        body.f32(r.top_left_y);
        body.f32(r.top_right_x);
        body.f32(r.top_right_y);
        body.f32(r.bottom_right_x);
        body.f32(r.bottom_right_y);
        body.f32(r.bottom_left_x);
        body.f32(r.bottom_left_y);
    }
    void count(size_t n, uint32_t limit, const char* what) {
        if (n > limit) {
            body.fail(what);
        }
        body.varint(uint32_t(std::min<size_t>(n, limit)));
    }

    void length(const litehtml::css_length& l) { writeLength(body, l, m_limits); }
    void filters(const litehtml::filter_vector& steps) {
        count(steps.size(), m_limits.functions, "filter functions");
        for (const auto& step : steps) {
            body.u8(uint8_t(step.kind));
            body.f32(step.amount);
            length(step.x);
            length(step.y);
            length(step.radius);
            color(step.color);
        }
    }
    void group(const litehtml::paint_group& g) {
        body.f32(g.opacity);
        body.f32(g.matrix.a);
        body.f32(g.matrix.b);
        body.f32(g.matrix.c);
        body.f32(g.matrix.d);
        body.f32(g.matrix.tx);
        body.f32(g.matrix.ty);
        body.u8(g.backface_hidden ? 1 : 0);
        rect(g.bounds);
        body.u8(g.exact_bounds ? 1 : 0);
    }
    void background(const litehtml::background_layer& b) {
        rect(b.border_box);
        radii(b.border_radius);
        rect(b.clip_box);
        rect(b.origin_box);
        body.u8(uint8_t(b.attachment));
        body.u8(uint8_t(b.repeat));
        body.u8(b.is_root ? 1 : 0);
    }
    void gradientBase(const litehtml::background_layer::gradient_base& g) {
        count(g.color_points.size(), m_limits.stops, "gradient stops");
        for (const auto& p : g.color_points) {
            body.f32(p.offset);
            color(p.color);
            body.u8(p.hint ? 1 : 0);
            if (p.hint) {
                body.f32(*p.hint);
            }
        }
        body.u8(uint8_t(g.color_space));
        body.u8(uint8_t(g.hue_interpolation));
    }
    void shadow(const litehtml::shadow_paint& s) {
        body.f32(s.x);
        body.f32(s.y);
        body.f32(s.blur);
        body.f32(s.spread);
        color(s.color);
        body.u8(s.inset ? 1 : 0);
        body.u8(s.generated ? 1 : 0);
    }
    void border(const litehtml::border& b) {
        body.f32(b.width);
        body.u8(uint8_t(b.style));
        color(b.color);
    }
    void path(const litehtml::vector_path& p) {
        count(p.ops.size(), m_limits.pathOps, "path ops");
        size_t points = 0;
        for (const auto op : p.ops) {
            body.u8(uint8_t(op));
            points += pointsOf(op);
        }
        if (points != p.points.size()) {
            body.fail("a path's points do not match its ops");
            return;
        }
        for (const float v : p.points) {
            body.f32(v);
        }
        body.u8(p.fill ? 1 : 0);
        color(p.fill_color);
        body.u8(p.evenodd ? 1 : 0);
        body.u8(p.stroke ? 1 : 0);
        color(p.stroke_color);
        body.f32(p.stroke_width);
        body.zigzag(p.line_cap);
        body.zigzag(p.line_join);
        body.f32(p.miter_limit);
        count(p.dashes.size(), m_limits.dashes, "dashes");
        for (const float v : p.dashes) {
            body.f32(v);
        }
        body.f32(p.dash_offset);
        const auto& g = p.fill_gradient;
        body.zigzag(g.type);
        body.f32(g.x1);
        body.f32(g.y1);
        body.f32(g.x2);
        body.f32(g.y2);
        body.f32(g.r);
        body.f32(g.fx);
        body.f32(g.fy);
        count(g.stops.size(), m_limits.stops, "gradient stops");
        for (const auto& stop : g.stops) {
            body.f32(stop.first);
            color(stop.second);
        }
    }
    void imageRef(const DecodedImage& image) {
        if (!image.image) {
            body.fail("an image has no pixels");
            return;
        }
        auto found = images.find(image.image.get());
        if (found == images.end()) {
            auto held = m_held.find(image.image.get());
            Referenced referenced = held != m_held.end() ? Referenced{held->second.id, image.image, false, held->second.bytes}
                                                         : Referenced{m_nextImageId++, image.image, true, 0};
            found = images.emplace(image.image.get(), referenced).first;
            if (referenced.isNew) {
                newImages.push_back(image.image.get());
            }
            if (images.size() > m_limits.heldImages) {
                body.fail("images held");
            }
        }
        body.varint(found->second.id);
        body.f64(image.width);
        body.f64(image.height);
    }
    void text(const TextItem& t) {
        if (t.text.size() > m_limits.textBytes) {
            body.fail("text bytes");
            return;
        }
        body.string(t.text, m_limits.textBytes, "text bytes");
        uint32_t fontRef = 0;
        if (t.description) {
            auto found = m_fontIndex.find(t.description.get());
            if (found == m_fontIndex.end()) {
                if (fonts.size() >= m_limits.fonts) {
                    body.fail("fonts");
                    return;
                }
                found = m_fontIndex.emplace(t.description.get(), uint32_t(fonts.size())).first;
                fonts.push_back(t.description);
            }
            fontRef = found->second + 1;
        }
        body.varint(fontRef);
        body.u8(t.font ? 1 : 0);
        if (t.shaped.glyphs.size() != t.shaped.advances.size()) {
            body.fail("a glyph run's advances do not match its glyphs");
            return;
        }
        m_glyphs += t.shaped.glyphs.size();
        if (m_glyphs > m_limits.glyphs) {
            body.fail("glyphs");
            return;
        }
        body.varint(uint32_t(t.shaped.glyphs.size()));
        for (const uint32_t glyph : t.shaped.glyphs) {
            body.varint(glyph);
        }
        for (const float advance : t.shaped.advances) {
            body.f32(advance);
        }
        color(t.color);
        rect(t.pos);
    }
    void item(const PaintItem& item) {
        if (item.payload.index() != payloadIndexOf(item.kind)) {
            body.fail("an item's payload does not match its kind");
            return;
        }
        body.u8(uint8_t(item.kind));
        rect(item.bounds);
        switch (item.payload.index()) {
        case 0:
            text(std::get<TextItem>(item.payload));
            break;
        case 1: {
            const auto& m = std::get<ListMarkerItem>(item.payload);
            if (!m.marker.image.empty() || m.marker.baseurl || m.marker.font) {
                body.fail("a list marker carries a URL or a handle");
                return;
            }
            body.u8(uint8_t(m.marker.marker_type));
            color(m.marker.color);
            rect(m.marker.pos);
            body.zigzag(m.marker.index);
            body.u8(m.font ? 1 : 0);
            body.u8(m.image ? 1 : 0);
            if (m.image) {
                imageRef(*m.image);
            }
            break;
        }
        case 2: {
            const auto& i = std::get<ImageItem>(item.payload);
            background(i.layer);
            imageRef(i.image);
            break;
        }
        case 3: {
            const auto& f = std::get<FillItem>(item.payload);
            background(f.layer);
            color(f.color);
            break;
        }
        case 4: {
            const auto& g = std::get<LinearGradientItem>(item.payload);
            background(g.layer);
            gradientBase(g.gradient);
            point(g.gradient.start);
            point(g.gradient.end);
            break;
        }
        case 5: {
            const auto& g = std::get<RadialGradientItem>(item.payload);
            background(g.layer);
            gradientBase(g.gradient);
            point(g.gradient.position);
            point(g.gradient.radius);
            break;
        }
        case 6: {
            const auto& g = std::get<ConicGradientItem>(item.payload);
            background(g.layer);
            gradientBase(g.gradient);
            point(g.gradient.position);
            body.f32(g.gradient.angle);
            body.f32(g.gradient.radius);
            break;
        }
        case 7: {
            const auto& b = std::get<BordersItem>(item.payload);
            border(b.borders.left);
            border(b.borders.top);
            border(b.borders.right);
            border(b.borders.bottom);
            radii(b.borders.radius);
            rect(b.drawPos);
            body.u8(b.root ? 1 : 0);
            break;
        }
        case 8: {
            const auto& s = std::get<BoxShadowItem>(item.payload);
            rect(s.box);
            radii(s.radius);
            shadow(s.shadow);
            break;
        }
        case 9:
            path(std::get<PathItem>(item.payload).path);
            break;
        case 10: {
            const auto& b = std::get<BackdropItem>(item.payload);
            filters(b.steps);
            rect(b.bounds);
            rect(b.box);
            radii(b.radius);
            break;
        }
        case 11: {
            const auto& c = std::get<ClipItem>(item.payload);
            rect(c.pos);
            radii(c.radius);
            break;
        }
        case 12:
            path(std::get<ClipPathItem>(item.payload).path);
            break;
        default:
            break;
        }
    }
    void layerHeader(const Layer& layer) {
        body.u8(uint8_t(layer.kind));
        group(layer.group);
        filters(layer.filter);
        rect(layer.box);
        body.varint(uint32_t(std::min<size_t>(layer.entries.size(), m_limits.entries)));
    }

    const CodecLimits& m_limits;
    const std::unordered_map<const HostImage*, HeldImage>& m_held;
    uint32_t& m_nextImageId;
    std::unordered_map<const litehtml::font_description*, uint32_t> m_fontIndex;
    size_t m_glyphs = 0;
};

bool TreeWriter::tree(const Layer& root) {
    struct Frame {
        const Layer* layer;
        size_t next;
        uint32_t openClips = 0;
        uint32_t suspended = 0;
        uint32_t isolated = 0;   // Isolated layers on the path, this one included
    };
    size_t entries = 0;
    std::vector<Frame> stack;
    layerHeader(root);
    stack.push_back({&root, 0, 0, 0, 0});
    while (!stack.empty() && body.ok()) {
        Frame& top = stack.back();
        if (top.next == top.layer->entries.size()) {
            if (m_limits.checksClips && (top.openClips || top.suspended)) {
                return body.fail("a layer leaves a clip open");
            }
            stack.pop_back();
            continue;
        }
        const LayerEntry& entry = top.layer->entries[top.next++];
        if (++entries > m_limits.entries) {
            return body.fail("entries");
        }
        if (const auto* paint = std::get_if<PaintItem>(&entry)) {
            if (m_limits.checksClips) {
                if (const char* refused = clipStep(paint->kind, top.openClips, top.suspended, m_limits)) {
                    return body.fail(refused);
                }
            }
            body.u8(kEntryItem);
            item(*paint);
        } else {
            const Layer& child = *std::get<std::unique_ptr<Layer>>(entry);
            if (stack.size() >= m_limits.depth) {
                return body.fail("depth");
            }
            const uint32_t isolated = top.isolated + (child.kind == Layer::Kind::Isolated ? 1 : 0);
            if (isolated > m_limits.isolatedDepth) {
                return body.fail("isolated depth");
            }
            body.u8(kEntryLayer);
            layerHeader(child);
            stack.push_back({&child, 0, 0, 0, isolated});
        }
    }
    return body.ok();
}

} // namespace

// The description's fields after the family and size, and the lengths in it: shared with the tree's writer through this
// small free writer, so a description is written once per font table entry.
namespace {

void writeLength(Writer& w, const litehtml::css_length& l, const CodecLimits& limits);

/// A calc() tree's largest possible value in px (CodecLimits::calcMagnitude): a px term 1, a percentage a hundredth of the
/// largest base (documentSide), an em, rem, ex or ch the largest font (fontSize); a sum adds, its children scaled by their
/// factors' sizes; min, max and clamp read only their children, so they take the largest. Never a NaN: a zero factor
/// drops its child, and nothing is subtracted. The tree's depth is already bounded (calcDepth).
double calcMagnitude(const litehtml::calc_node& node, const CodecLimits& limits) {
    double bound = 0;
    if (node.kind == litehtml::calc_node::sum) {
        const auto& t = node.terms;
        bound = std::fabs(t.px) + std::fabs(t.percent) * (limits.documentSide / 100) +
                (std::fabs(t.em) + std::fabs(t.rem) + std::fabs(t.ex) + std::fabs(t.ch)) * double(limits.fontSize);
        for (const auto& [factor, child] : node.children) {
            if (factor != 0 && child) {
                bound += std::fabs(factor) * calcMagnitude(*child.get(), limits);
            }
        }
    } else {
        for (const auto& [factor, child] : node.children) {
            if (child) {
                bound = std::max(bound, calcMagnitude(*child.get(), limits));
            }
        }
    }
    return bound;
}

void writeCalc(Writer& w, const litehtml::calc_node* node, uint32_t depth, uint32_t& nodes, const CodecLimits& limits) {
    if (depth > limits.calcDepth) {
        w.fail("calc depth");
        return;
    }
    if (++nodes > limits.calcNodes) {
        w.fail("calc nodes");
        return;
    }
    w.u8(node->kind);
    w.f64(node->terms.px);
    w.f64(node->terms.percent);
    w.f64(node->terms.em);
    w.f64(node->terms.rem);
    w.f64(node->terms.ex);
    w.f64(node->terms.ch);
    w.varint(uint32_t(std::min<size_t>(node->children.size(), limits.calcNodes)));
    for (const auto& child : node->children) {
        if (!w.ok()) {
            return;
        }
        w.f64(child.first);
        if (!child.second) {
            w.fail("a calc child is missing");
            return;
        }
        writeCalc(w, child.second.get(), depth + 1, nodes, limits);
    }
}

void writeLength(Writer& w, const litehtml::css_length& l, const CodecLimits& limits) {
    if (l.is_calc()) {
        w.u8(kLengthCalc);
        w.u8(uint8_t(l.units()));
        uint32_t nodes = 0;
        const litehtml::calc_ref node = l.calc();
        if (!node) {
            w.fail("a calc length has no tree");
            return;
        }
        writeCalc(w, node.get(), 1, nodes, limits);
        if (w.ok() && !(calcMagnitude(*node.get(), limits) <= limits.calcMagnitude)) {
            w.fail("calc magnitude");
        }
    } else if (l.is_predefined()) {
        w.u8(kLengthPredefined);
        w.u8(uint8_t(l.units()));
        w.zigzag(l.predef());
    } else {
        w.u8(kLengthValue);
        w.u8(uint8_t(l.units()));
        w.f32(l.val());
    }
}

void writeColor(Writer& w, const litehtml::web_color& c) {
    w.u8(c.red);
    w.u8(c.green);
    w.u8(c.blue);
    w.u8(c.alpha);
    w.u8(c.is_current_color ? 1 : 0);
}

void writeFont(Writer& w, const litehtml::font_description& d, const CodecLimits& limits) {
    w.string(d.family, limits.familyBytes, "family bytes");
    if (!(float(d.size) > 0 && float(d.size) <= limits.fontSize)) {
        w.fail("font size");
    }
    w.f32(d.size);
    w.u8(uint8_t(d.style));
    if (d.weight < 1 || d.weight > 1000) {
        w.fail("font weight");
    }
    w.zigzag(d.weight);
    w.zigzag(d.decoration_line);
    writeLength(w, d.decoration_thickness, limits);
    w.u8(uint8_t(d.decoration_style));
    writeColor(w, d.decoration_color);
    w.string(d.emphasis_style, limits.stringBytes, "string bytes");
    writeColor(w, d.emphasis_color);
    w.zigzag(d.emphasis_position);
    w.f32(d.letter_spacing);
    w.zigzag(d.smoothing);
    w.f32(d.shadow_x);
    w.f32(d.shadow_y);
    w.f32(d.shadow_blur);
    writeColor(w, d.shadow_color);
    if (d.extra_shadows.size() > limits.shadows) {
        w.fail("shadows");
    }
    w.varint(uint32_t(std::min<size_t>(d.extra_shadows.size(), limits.shadows)));
    for (size_t k = 0; k < std::min<size_t>(d.extra_shadows.size(), limits.shadows); k++) {
        const auto& s = d.extra_shadows[k];
        w.f32(s.x);
        w.f32(s.y);
        w.f32(s.blur);
        writeColor(w, s.color);
    }
    w.u8(d.tabular_nums ? 1 : 0);
}

// ---- Reading. ----

class Reader {
public:
    Reader(const uint8_t* bytes, size_t length) : m_bytes(bytes), m_length(length) {}

    std::string error;
    size_t errorAt = 0;
    size_t at = 0;

    bool fail(const char* what) {
        if (error.empty()) {
            error = what;
            errorAt = at;
        }
        return false;
    }
    bool ok() const { return error.empty(); }
    bool atEnd() const { return at == m_length; }
    size_t remaining() const { return m_length - at; }

    bool u8(uint8_t& v) {
        if (at >= m_length) {
            return fail("the message ends early");
        }
        v = m_bytes[at++];
        return true;
    }
    bool flag(bool& v) {
        uint8_t b = 0;
        if (!u8(b)) {
            return false;
        }
        if (b > 1) {
            return fail("a flag is neither 0 nor 1");
        }
        v = b == 1;
        return true;
    }
    bool u16(uint16_t& v) {
        uint8_t a = 0, b = 0;
        if (!u8(a) || !u8(b)) {
            return false;
        }
        v = uint16_t(a | (b << 8));
        return true;
    }
    bool varint(uint32_t& v) {
        v = 0;
        for (int k = 0; k < 5; k++) {
            uint8_t b = 0;
            if (!u8(b)) {
                return false;
            }
            if (k == 4 && b > 0x0F) {
                return fail("a varint passes 32 bits");
            }
            v |= uint32_t(b & 0x7F) << (7 * k);
            if (!(b & 0x80)) {
                return true;
            }
        }
        return fail("a varint passes five bytes");
    }
    bool zigzag(int32_t& v) {
        uint32_t u = 0;
        if (!varint(u)) {
            return false;
        }
        v = int32_t((u >> 1) ^ (~(u & 1) + 1));
        return true;
    }
    /// `infinite`: ±infinity is allowed (a rect's); NaN never is.
    bool f32(float& v, bool infinite = false) {
        if (remaining() < 4) {
            return fail("the message ends early");
        }
        uint32_t bits = 0;
        for (int k = 0; k < 4; k++) {
            bits |= uint32_t(m_bytes[at + k]) << (8 * k);
        }
        std::memcpy(&v, &bits, 4);
        if (std::isnan(v) || (!infinite && std::isinf(v))) {
            return fail("a number is not finite");
        }
        at += 4;
        return true;
    }
    bool f32(litehtml::pixel_t& v, bool infinite = false) {
        float f = 0;
        if (!f32(f, infinite)) {
            return false;
        }
        v = f;
        return true;
    }
    bool f64(double& v) {
        if (remaining() < 8) {
            return fail("the message ends early");
        }
        uint64_t bits = 0;
        for (int k = 0; k < 8; k++) {
            bits |= uint64_t(m_bytes[at + k]) << (8 * k);
        }
        std::memcpy(&v, &bits, 8);
        if (!std::isfinite(v)) {
            return fail("a number is not finite");
        }
        at += 8;
        return true;
    }
    bool count(uint32_t& n, uint32_t limit, const char* what) {
        if (!varint(n)) {
            return false;
        }
        return n <= limit || fail(what);
    }
    bool string(std::string& s, uint32_t limit, const char* what) {
        uint32_t n = 0;
        if (!count(n, limit, what)) {
            return false;
        }
        if (remaining() < n) {
            return fail("the message ends early");
        }
        if (!validUtf8(m_bytes + at, n)) {
            return fail("a string is not UTF-8");
        }
        s.assign(reinterpret_cast<const char*>(m_bytes + at), n);
        at += n;
        return true;
    }
    bool span(const uint8_t*& p, size_t n) {
        if (remaining() < n) {
            return fail("the message ends early");
        }
        p = m_bytes + at;
        at += n;
        return true;
    }
    template <typename Enum>
    bool enumeration(Enum& e, int last, const char* what) {
        uint8_t b = 0;
        if (!u8(b)) {
            return false;
        }
        if (b > last) {
            return fail(what);
        }
        e = Enum(b);
        return true;
    }

private:
    const uint8_t* m_bytes;
    size_t m_length;
};

class TreeReader {
public:
    TreeReader(Reader& r, RenderHost& host, const CodecLimits& limits, const std::unordered_map<uint32_t, HeldImage>& held) :
        r(r), m_host(host), m_limits(limits), m_held(held) {}

    /// The images the tree referred to, by id.
    std::unordered_map<uint32_t, HeldImage> referenced;
    /// The blobs this message brought.
    std::unordered_map<uint32_t, HeldImage> blobs;

    bool blobsAndFonts();
    bool layers(Layer& root);
    /// The pixel bytes the blobs brought (the rest of the message is structure).
    size_t pixelBytes() const { return m_pixelBytes; }
    /// The paint limit's counts (CodecLimits::filters, blurredShadows, backdrops): Filter layers, box shadows with a blur,
    /// backdrops. Groups are not counted: a disabled button's dimming and an SVG shape's opacity are Groups the runtime does
    /// not count either, and the painter bounds how deep transparency layers nest.
    uint32_t filterLayers() const { return m_filterLayers; }
    uint32_t blurredShadows() const { return m_blurredShadows; }
    uint32_t backdrops() const { return m_backdrops; }

private:
    bool color(litehtml::web_color& c) {
        uint8_t current = 0;
        if (!r.u8(c.red) || !r.u8(c.green) || !r.u8(c.blue) || !r.u8(c.alpha) || !r.u8(current)) {
            return false;
        }
        if (current > 1) {
            return r.fail("a flag is neither 0 nor 1");
        }
        c.is_current_color = current == 1;
        return true;
    }
    bool rect(litehtml::position& p) { return r.f32(p.x, true) && r.f32(p.y, true) && r.f32(p.width, true) && r.f32(p.height, true); }
    bool point(litehtml::pointF& p) { return r.f32(p.x) && r.f32(p.y); }
    bool radii(litehtml::border_radiuses& b) {
        return r.f32(b.top_left_x) && r.f32(b.top_left_y) && r.f32(b.top_right_x) && r.f32(b.top_right_y) && r.f32(b.bottom_right_x) &&
               r.f32(b.bottom_right_y) && r.f32(b.bottom_left_x) && r.f32(b.bottom_left_y);
    }
    bool zigzagInt(int& v) {
        int32_t z = 0;
        if (!r.zigzag(z)) {
            return false;
        }
        v = z;
        return true;
    }

    bool calc(calc_ref& out, uint32_t depth, uint32_t& nodes) {
        if (depth > m_limits.calcDepth) {
            return r.fail("calc depth");
        }
        if (++nodes > m_limits.calcNodes) {
            return r.fail("calc nodes");
        }
        auto* node = new litehtml::calc_node();
        calc_ref owner(node);
        uint8_t kind = 0;
        if (!r.u8(kind)) {
            return false;
        }
        if (kind > litehtml::calc_node::clamp) {
            return r.fail("a calc kind is unknown");
        }
        node->kind = litehtml::calc_node::kind_t(kind);
        if (!r.f64(node->terms.px) || !r.f64(node->terms.percent) || !r.f64(node->terms.em) || !r.f64(node->terms.rem) || !r.f64(node->terms.ex) ||
            !r.f64(node->terms.ch)) {
            return false;
        }
        uint32_t children = 0;
        if (!r.count(children, m_limits.calcNodes, "calc nodes")) {
            return false;
        }
        const uint32_t before = nodes;
        for (uint32_t k = 0; k < children; k++) {
            double factor = 0;
            calc_ref child;
            if (!r.f64(factor) || !calc(child, depth + 1, nodes)) {
                return false;
            }
            node->children.emplace_back(factor, std::move(child));
        }
        node->nodes = 1 + (nodes - before);
        out = std::move(owner);
        return true;
    }
    bool length(litehtml::css_length& l) {
        uint8_t form = 0;
        uint8_t units = 0;
        if (!r.u8(form) || !r.u8(units)) {
            return false;
        }
        if (units > litehtml::css_units_ch) {
            return r.fail("a unit is unknown");
        }
        switch (form) {
        case kLengthValue: {
            float v = 0;
            if (!r.f32(v)) {
                return false;
            }
            l = litehtml::css_length(v, litehtml::css_units(units));
            return true;
        }
        case kLengthPredefined: {
            int v = 0;
            if (!zigzagInt(v)) {
                return false;
            }
            l.set_value(0, litehtml::css_units(units));
            l.predef(v);
            return true;
        }
        case kLengthCalc: {
            calc_ref node;
            uint32_t nodes = 0;
            if (!calc(node, 1, nodes)) {
                return false;
            }
            if (!(calcMagnitude(*node.get(), m_limits) <= m_limits.calcMagnitude)) {
                return r.fail("calc magnitude");
            }
            l.set_calc(std::move(node));
            if (l.units() != units) {
                return r.fail("a calc length's unit does not match its tree");
            }
            return true;
        }
        default:
            return r.fail("a length's form is unknown");
        }
    }
    bool filters(litehtml::filter_vector& steps) {
        uint32_t n = 0;
        if (!r.count(n, m_limits.functions, "filter functions")) {
            return false;
        }
        steps.resize(n);
        for (auto& step : steps) {
            if (!r.enumeration(step.kind, litehtml::filter_function::drop_shadow, "a filter kind is unknown") || !r.f32(step.amount) ||
                !length(step.x) || !length(step.y) || !length(step.radius) || !color(step.color)) {
                return false;
            }
        }
        return true;
    }
    bool group(litehtml::paint_group& g) {
        return r.f32(g.opacity) && r.f32(g.matrix.a) && r.f32(g.matrix.b) && r.f32(g.matrix.c) && r.f32(g.matrix.d) && r.f32(g.matrix.tx) &&
               r.f32(g.matrix.ty) && r.flag(g.backface_hidden) && rect(g.bounds) && r.flag(g.exact_bounds);
    }
    bool background(litehtml::background_layer& b) {
        return rect(b.border_box) && radii(b.border_radius) && rect(b.clip_box) && rect(b.origin_box) &&
               r.enumeration(b.attachment, litehtml::background_attachment_fixed, "an attachment is unknown") &&
               r.enumeration(b.repeat, litehtml::background_repeat_no_repeat, "a repeat is unknown") && r.flag(b.is_root);
    }
    bool gradientBase(litehtml::background_layer::gradient_base& g) {
        uint32_t n = 0;
        if (!r.count(n, m_limits.stops, "gradient stops")) {
            return false;
        }
        g.color_points.resize(n);
        for (auto& p : g.color_points) {
            bool hint = false;
            if (!r.f32(p.offset) || !color(p.color) || !r.flag(hint)) {
                return false;
            }
            if (hint) {
                float v = 0;
                if (!r.f32(v)) {
                    return false;
                }
                p.hint = v;
            }
        }
        return r.enumeration(g.color_space, litehtml::color_space_oklch, "a colour space is unknown") &&
               r.enumeration(g.hue_interpolation, litehtml::hue_interpolation_decreasing, "a hue interpolation is unknown");
    }
    bool shadow(litehtml::shadow_paint& s) {
        return r.f32(s.x) && r.f32(s.y) && r.f32(s.blur) && r.f32(s.spread) && color(s.color) && r.flag(s.inset) && r.flag(s.generated);
    }
    bool border(litehtml::border& b) {
        return r.f32(b.width) && r.enumeration(b.style, litehtml::border_style_outset, "a border style is unknown") && color(b.color);
    }
    bool path(litehtml::vector_path& p) {
        uint32_t n = 0;
        if (!r.count(n, m_limits.pathOps, "path ops")) {
            return false;
        }
        p.ops.resize(n);
        size_t points = 0;
        for (auto& op : p.ops) {
            if (!r.enumeration(op, litehtml::vector_path::close, "a path op is unknown")) {
                return false;
            }
            points += pointsOf(op);
        }
        if (r.remaining() / 4 < points) {
            return r.fail("the message ends early");
        }
        p.points.resize(points);
        for (auto& v : p.points) {
            if (!r.f32(v)) {
                return false;
            }
        }
        if (!r.flag(p.fill) || !color(p.fill_color) || !r.flag(p.evenodd) || !r.flag(p.stroke) || !color(p.stroke_color) || !r.f32(p.stroke_width) ||
            !zigzagInt(p.line_cap) || !zigzagInt(p.line_join) || !r.f32(p.miter_limit)) {
            return false;
        }
        uint32_t dashes = 0;
        if (!r.count(dashes, m_limits.dashes, "dashes")) {
            return false;
        }
        p.dashes.resize(dashes);
        for (auto& v : p.dashes) {
            if (!r.f32(v)) {
                return false;
            }
        }
        auto& g = p.fill_gradient;
        if (!r.f32(p.dash_offset) || !zigzagInt(g.type) || !r.f32(g.x1) || !r.f32(g.y1) || !r.f32(g.x2) || !r.f32(g.y2) || !r.f32(g.r) ||
            !r.f32(g.fx) || !r.f32(g.fy)) {
            return false;
        }
        uint32_t stops = 0;
        if (!r.count(stops, m_limits.stops, "gradient stops")) {
            return false;
        }
        g.stops.resize(stops);
        for (auto& stop : g.stops) {
            if (!r.f32(stop.first) || !color(stop.second)) {
                return false;
            }
        }
        return true;
    }
    bool imageRef(DecodedImage& image) {
        uint32_t id = 0;
        if (!r.varint(id)) {
            return false;
        }
        auto blob = blobs.find(id);
        const HeldImage* source = nullptr;
        if (blob != blobs.end()) {
            source = &blob->second;
        } else {
            auto held = m_held.find(id);
            if (held == m_held.end()) {
                return r.fail("an image is neither held nor sent");
            }
            source = &held->second;
        }
        image.image = source->image;
        referenced.emplace(id, *source);
        return r.f64(image.width) && r.f64(image.height);
    }
    bool text(TextItem& t) {
        if (!r.string(t.text, m_limits.textBytes, "text bytes")) {
            return false;
        }
        uint32_t fontRef = 0;
        bool hasFont = false;
        if (!r.varint(fontRef) || !r.flag(hasFont)) {
            return false;
        }
        if (fontRef > m_descriptions.size()) {
            return r.fail("a font is not in the table");
        }
        if (fontRef > 0) {
            t.description = m_descriptions[fontRef - 1];
            if (hasFont) {
                t.font = m_fonts[fontRef - 1];
                if (!t.font) {
                    return r.fail("the host made no font");
                }
            }
        } else if (hasFont) {
            return r.fail("a font without a description");
        }
        uint32_t glyphs = 0;
        if (!r.varint(glyphs)) {
            return false;
        }
        m_glyphs += glyphs;
        if (m_glyphs > m_limits.glyphs) {
            return r.fail("glyphs");
        }
        if (r.remaining() < size_t(glyphs) * 5) {
            return r.fail("the message ends early");
        }
        t.shaped.glyphs.resize(glyphs);
        for (auto& glyph : t.shaped.glyphs) {
            if (!r.varint(glyph)) {
                return false;
            }
        }
        t.shaped.advances.resize(glyphs);
        for (auto& advance : t.shaped.advances) {
            if (!r.f32(advance)) {
                return false;
            }
        }
        return color(t.color) && rect(t.pos);
    }
    bool item(PaintItem& item) {
        if (!r.enumeration(item.kind, int(PaintItem::Kind::SetClipPath), "an item kind is unknown") || !rect(item.bounds)) {
            return false;
        }
        switch (payloadIndexOf(item.kind)) {
        case 0: {
            TextItem t;
            if (!text(t)) {
                return false;
            }
            item.payload = std::move(t);
            return true;
        }
        case 1: {
            ListMarkerItem m;
            bool hasFont = false, hasImage = false;
            m.marker.baseurl = nullptr;
            m.marker.font = 0;
            if (!r.enumeration(m.marker.marker_type, litehtml::list_style_type_upper_roman, "a list style is unknown") || !color(m.marker.color) ||
                !rect(m.marker.pos) || !zigzagInt(m.marker.index) || !r.flag(hasFont) || !r.flag(hasImage)) {
                return false;
            }
            if (hasFont) {
                m.font = defaultFont();
                if (!m.font) {
                    return r.fail("the host made no font");
                }
            }
            if (hasImage) {
                DecodedImage image;
                if (!imageRef(image)) {
                    return false;
                }
                m.image = std::move(image);
            }
            item.payload = std::move(m);
            return true;
        }
        case 2: {
            ImageItem i;
            if (!background(i.layer) || !imageRef(i.image)) {
                return false;
            }
            item.payload = std::move(i);
            return true;
        }
        case 3: {
            FillItem f;
            if (!background(f.layer) || !color(f.color)) {
                return false;
            }
            item.payload = std::move(f);
            return true;
        }
        case 4: {
            LinearGradientItem g;
            if (!background(g.layer) || !gradientBase(g.gradient) || !point(g.gradient.start) || !point(g.gradient.end)) {
                return false;
            }
            item.payload = std::move(g);
            return true;
        }
        case 5: {
            RadialGradientItem g;
            if (!background(g.layer) || !gradientBase(g.gradient) || !point(g.gradient.position) || !point(g.gradient.radius)) {
                return false;
            }
            item.payload = std::move(g);
            return true;
        }
        case 6: {
            ConicGradientItem g;
            if (!background(g.layer) || !gradientBase(g.gradient) || !point(g.gradient.position) || !r.f32(g.gradient.angle) || !r.f32(g.gradient.radius)) {
                return false;
            }
            item.payload = std::move(g);
            return true;
        }
        case 7: {
            BordersItem b;
            if (!border(b.borders.left) || !border(b.borders.top) || !border(b.borders.right) || !border(b.borders.bottom) || !radii(b.borders.radius) ||
                !rect(b.drawPos) || !r.flag(b.root)) {
                return false;
            }
            item.payload = std::move(b);
            return true;
        }
        case 8: {
            BoxShadowItem s;
            if (!rect(s.box) || !radii(s.radius) || !shadow(s.shadow)) {
                return false;
            }
            item.payload = std::move(s);
            return true;
        }
        case 9: {
            PathItem p;
            if (!path(p.path)) {
                return false;
            }
            item.payload = std::move(p);
            return true;
        }
        case 10: {
            BackdropItem b;
            if (!filters(b.steps) || !rect(b.bounds) || !rect(b.box) || !radii(b.radius)) {
                return false;
            }
            item.payload = std::move(b);
            return true;
        }
        case 11: {
            ClipItem c;
            if (!rect(c.pos) || !radii(c.radius)) {
                return false;
            }
            item.payload = std::move(c);
            return true;
        }
        case 12: {
            ClipPathItem c;
            if (!path(c.path)) {
                return false;
            }
            item.payload = std::move(c);
            return true;
        }
        default:
            item.payload = std::monostate();
            return true;
        }
    }
    bool layerHeader(Layer& layer, uint32_t& entries) {
        return r.enumeration(layer.kind, int(Layer::Kind::Isolated), "a layer kind is unknown") && group(layer.group) && filters(layer.filter) &&
               rect(layer.box) && r.count(entries, m_limits.entries, "entries");
    }
    bool font(litehtml::font_description& d) {
        int style = 0;
        if (!r.string(d.family, m_limits.familyBytes, "family bytes") || !r.f32(d.size)) {
            return false;
        }
        if (!(float(d.size) > 0 && float(d.size) <= m_limits.fontSize)) {
            return r.fail("font size");
        }
        uint8_t styleByte = 0;
        if (!r.u8(styleByte)) {
            return false;
        }
        if (styleByte > litehtml::font_style_italic) {
            return r.fail("a font style is unknown");
        }
        style = styleByte;
        d.style = litehtml::font_style(style);
        if (!zigzagInt(d.weight)) {
            return false;
        }
        // CSS's 1…1000: the painter's CTWeightFromCSS adds 50 to it.
        if (d.weight < 1 || d.weight > 1000) {
            return r.fail("font weight");
        }
        if (!zigzagInt(d.decoration_line) || !length(d.decoration_thickness) ||
            !r.enumeration(d.decoration_style, litehtml::text_decoration_style_wavy, "a decoration style is unknown") || !color(d.decoration_color) ||
            !r.string(d.emphasis_style, m_limits.stringBytes, "string bytes") || !color(d.emphasis_color) || !zigzagInt(d.emphasis_position) ||
            !r.f32(d.letter_spacing) || !zigzagInt(d.smoothing) || !r.f32(d.shadow_x) || !r.f32(d.shadow_y) || !r.f32(d.shadow_blur) ||
            !color(d.shadow_color)) {
            return false;
        }
        uint32_t shadows = 0;
        if (!r.count(shadows, m_limits.shadows, "shadows")) {
            return false;
        }
        d.extra_shadows.resize(shadows);
        for (auto& s : d.extra_shadows) {
            if (!r.f32(s.x) || !r.f32(s.y) || !r.f32(s.blur) || !color(s.color)) {
                return false;
            }
        }
        return r.flag(d.tabular_nums);
    }
    std::shared_ptr<const HostFont> defaultFont() {
        if (!m_defaultFont) {
            litehtml::font_description d;
            d.family = m_host.defaultFontName();
            d.size = float(m_host.defaultFontSize());
            d.weight = 400;
            litehtml::font_metrics metrics;
            m_defaultFont = m_host.createFont(d, metrics);
        }
        return m_defaultFont;
    }

    Reader& r;
    RenderHost& m_host;
    const CodecLimits& m_limits;
    const std::unordered_map<uint32_t, HeldImage>& m_held;
    uint32_t m_filterLayers = 0;
    uint32_t m_blurredShadows = 0;
    uint32_t m_backdrops = 0;
    std::vector<std::shared_ptr<const litehtml::font_description>> m_descriptions;
    std::vector<std::shared_ptr<const HostFont>> m_fonts;
    std::shared_ptr<const HostFont> m_defaultFont;
    size_t m_glyphs = 0;
    size_t m_pixelBytes = 0;
};

bool TreeReader::blobsAndFonts() {
    uint32_t n = 0;
    if (!r.count(n, m_limits.heldImages, "images held")) {
        return false;
    }
    for (uint32_t k = 0; k < n; k++) {
        uint32_t id = 0, width = 0, height = 0;
        if (!r.varint(id) || !r.varint(width) || !r.varint(height)) {
            return false;
        }
        if (width < 1 || height < 1 || width > m_limits.imageSide || height > m_limits.imageSide || uint64_t(width) * height > m_limits.imagePixels) {
            return r.fail("an image's size");
        }
        if (m_held.count(id) || blobs.count(id)) {
            return r.fail("an image is sent again");
        }
        const size_t bytes = size_t(width) * height * 4;
        m_pixelBytes += bytes;
        if (m_pixelBytes > m_limits.pixelBytes) {
            return r.fail("pixel bytes");
        }
        const uint8_t* pixels = nullptr;
        if (!r.span(pixels, bytes)) {
            return false;
        }
        auto image = m_host.makeImage(pixels, int(width), int(height));
        if (!image) {
            return r.fail("the host made no image");
        }
        blobs.emplace(id, HeldImage{id, std::move(image), bytes});
    }
    uint32_t fonts = 0;
    if (!r.count(fonts, m_limits.fonts, "fonts")) {
        return false;
    }
    for (uint32_t k = 0; k < fonts; k++) {
        litehtml::font_description d;
        if (!font(d)) {
            return false;
        }
        // The app's own check: a family the profile forbids is reduced as WidgetContainer::create_font reduces it.
        d.family = css::policy::reduceFontFamilyText(d.family);
        litehtml::font_metrics metrics;
        m_fonts.push_back(m_host.createFont(d, metrics));
        m_descriptions.push_back(std::make_shared<const litehtml::font_description>(std::move(d)));
    }
    return true;
}

bool TreeReader::layers(Layer& root) {
    struct Frame {
        Layer* layer;
        uint32_t remaining;
        uint32_t openClips = 0;
        uint32_t suspended = 0;
        uint32_t isolated = 0;   // Isolated layers on the path, this one included
    };
    uint32_t total = 0;
    uint32_t count = 0;
    if (!layerHeader(root, count)) {
        return false;
    }
    if (root.kind != Layer::Kind::Root) {
        return r.fail("the root is not a Root layer");
    }
    std::vector<Frame> stack;
    stack.push_back({&root, count, 0, 0, 0});
    while (!stack.empty()) {
        if (stack.back().remaining == 0) {
            if (stack.back().openClips || stack.back().suspended) {
                return r.fail("a layer leaves a clip open");
            }
            stack.pop_back();
            continue;
        }
        stack.back().remaining--;
        Layer* parent = stack.back().layer;
        if (++total > m_limits.entries) {
            return r.fail("entries");
        }
        uint8_t tag = 0;
        if (!r.u8(tag)) {
            return false;
        }
        if (tag == kEntryItem) {
            PaintItem paint;
            if (!item(paint)) {
                return false;
            }
            if (const char* refused = clipStep(paint.kind, stack.back().openClips, stack.back().suspended, m_limits)) {
                return r.fail(refused);
            }
            if (paint.kind == PaintItem::Kind::BoxShadow) {
                if (std::get<BoxShadowItem>(paint.payload).shadow.blur.value() != 0) {
                    m_blurredShadows++;
                }
            } else if (paint.kind == PaintItem::Kind::Backdrop) {
                m_backdrops++;
            }
            parent->entries.emplace_back(std::move(paint));
        } else if (tag == kEntryLayer) {
            if (stack.size() >= m_limits.depth) {
                return r.fail("depth");
            }
            auto child = std::make_unique<Layer>();
            uint32_t entries = 0;
            if (!layerHeader(*child, entries)) {
                return false;
            }
            if (child->kind == Layer::Kind::Root) {
                return r.fail("a Root layer below the root");
            }
            const uint32_t isolated = stack.back().isolated + (child->kind == Layer::Kind::Isolated ? 1 : 0);
            if (isolated > m_limits.isolatedDepth) {
                return r.fail("isolated depth");
            }
            if (child->kind == Layer::Kind::Filter) {
                m_filterLayers++;
            }
            Layer* raw = child.get();
            parent->entries.emplace_back(std::move(child));
            stack.push_back({raw, entries, 0, 0, isolated});
        } else {
            return r.fail("an entry is neither an item nor a layer");
        }
    }
    return true;
}

} // namespace

// ---- The encoder. ----

TreeEncoder::TreeEncoder(RenderHost& host, CodecLimits limits) : m_host(host), m_limits(limits) {}

std::variant<std::vector<uint8_t>, EncodeFailure> TreeEncoder::encode(std::shared_ptr<const LayerTree> tree, const PublishInfo& info) {
    Writer out;
    out.bytes.insert(out.bytes.end(), kMagic, kMagic + 4);
    out.u16(kVersion);
    uint8_t flags = (tree ? kHasTree : 0) | (info.changedRects ? kHasRects : 0) | (info.drawsEffects ? kDrawsEffects : 0);
    out.u8(flags);
    const auto side = [&](double v) {
        if (!(v >= 0 && v <= m_limits.documentSide)) {
            out.fail("a document side");
        }
    };
    side(info.contentWidth);
    side(info.contentHeight);
    out.f64(info.contentWidth);
    out.f64(info.contentHeight);
    if (info.changedRects) {
        if (info.changedRects->size() > m_limits.changedRects) {
            return EncodeFailure{"changed rects"};
        }
        out.varint(uint32_t(info.changedRects->size()));
        for (const auto& r : *info.changedRects) {
            out.f32(r.x, true);
            out.f32(r.y, true);
            out.f32(r.width, true);
            out.f32(r.height, true);
        }
    }
    if (!tree) {
        if (!out.ok()) {
            return EncodeFailure{out.failure};
        }
        return std::move(out.bytes);
    }
    side(tree->width());
    side(tree->height());
    out.f64(tree->width());
    out.f64(tree->height());
    writeColor(out, tree->canvasColor());

    uint32_t nextImageId = m_nextImageId;
    TreeWriter writer(m_limits, m_held, nextImageId);
    if (!writer.tree(tree->root())) {
        return EncodeFailure{writer.body.failure};
    }
    // The blobs: the images the decoder does not hold, in the order the tree first refers to them.
    out.varint(uint32_t(writer.newImages.size()));
    size_t pixelBytes = 0;
    for (const HostImage* key : writer.newImages) {
        auto& referenced = writer.images.at(key);
        std::vector<uint8_t> pixels;
        int width = 0, height = 0;
        if (!m_host.copyPixels(*referenced.image, pixels, width, height)) {
            return EncodeFailure{"an image's pixels cannot be read"};
        }
        if (width < 1 || height < 1 || uint32_t(width) > m_limits.imageSide || uint32_t(height) > m_limits.imageSide ||
            uint64_t(width) * uint64_t(height) > m_limits.imagePixels || pixels.size() != size_t(width) * size_t(height) * 4) {
            return EncodeFailure{"an image's size"};
        }
        pixelBytes += pixels.size();
        if (pixelBytes > m_limits.pixelBytes) {
            return EncodeFailure{"pixel bytes"};
        }
        referenced.bytes = pixels.size();
        out.varint(referenced.id);
        out.varint(uint32_t(width));
        out.varint(uint32_t(height));
        out.bytes.insert(out.bytes.end(), pixels.begin(), pixels.end());
    }
    size_t heldBytes = 0;
    for (const auto& [key, referenced] : writer.images) {
        heldBytes += referenced.bytes;
    }
    if (heldBytes > m_limits.heldPixelBytes) {
        return EncodeFailure{"held pixel bytes"};
    }
    out.varint(uint32_t(writer.fonts.size()));
    for (const auto& description : writer.fonts) {
        writeFont(out, *description, m_limits);
    }
    out.append(writer.body.bytes);
    if (!out.ok()) {
        return EncodeFailure{out.failure};
    }
    if (out.bytes.size() - pixelBytes > m_limits.structureBytes) {
        return EncodeFailure{"structure bytes"};
    }
    // Sent: the decoder now holds exactly the images this tree refers to.
    m_nextImageId = nextImageId;
    m_held.clear();
    for (const auto& [key, referenced] : writer.images) {
        m_held.emplace(key, HeldImage{referenced.id, referenced.image, referenced.bytes});
    }
    return std::move(out.bytes);
}

// ---- The decoder. ----

TreeDecoder::TreeDecoder(RenderHost& host, CodecLimits limits) : m_host(host), m_limits(limits) {}

std::variant<DecodedPublish, DecodeError> TreeDecoder::decode(const uint8_t* bytes, size_t length) {
    Reader r(bytes, length);
    const auto error = [&]() -> std::variant<DecodedPublish, DecodeError> { return DecodeError{r.error, r.errorAt}; };
    if (length > m_limits.structureBytes + m_limits.pixelBytes) {
        r.fail("the message is too long");
        return error();
    }
    for (uint8_t expected : kMagic) {
        uint8_t b = 0;
        if (!r.u8(b)) {
            return error();
        }
        if (b != expected) {
            r.fail("not a layer-tree message");
            return error();
        }
    }
    uint16_t version = 0;
    uint8_t flags = 0;
    if (!r.u16(version) || !r.u8(flags)) {
        return error();
    }
    if (version != kVersion) {
        r.fail("an unknown version");
        return error();
    }
    if (flags & ~kFlagsMask) {
        r.fail("an unknown flag");
        return error();
    }
    DecodedPublish result;
    result.info.drawsEffects = flags & kDrawsEffects;
    const auto side = [&](double v) { return (v >= 0 && v <= m_limits.documentSide) || r.fail("a document side"); };
    if (!r.f64(result.info.contentWidth) || !r.f64(result.info.contentHeight) || !side(result.info.contentWidth) || !side(result.info.contentHeight)) {
        return error();
    }
    if (flags & kHasRects) {
        uint32_t n = 0;
        if (!r.count(n, m_limits.changedRects, "changed rects")) {
            return error();
        }
        if (r.remaining() / 16 < n) {
            r.fail("the message ends early");
            return error();
        }
        std::vector<litehtml::position> rects(n);
        for (auto& rect : rects) {
            if (!r.f32(rect.x, true) || !r.f32(rect.y, true) || !r.f32(rect.width, true) || !r.f32(rect.height, true)) {
                return error();
            }
        }
        result.info.changedRects = std::move(rects);
    }
    if (!(flags & kHasTree)) {
        if (!r.atEnd()) {
            r.fail("bytes follow the message");
            return error();
        }
        if (length > m_limits.structureBytes) {
            r.fail("structure bytes");
            return error();
        }
        if (m_overPaintLimit) {
            result.overPaintLimit = true;
            result.info.drawsEffects = false;
        }
        return result;
    }
    double width = 0, height = 0;
    litehtml::web_color canvas;
    uint8_t current = 0;
    if (!r.f64(width) || !r.f64(height) || !side(width) || !side(height) || !r.u8(canvas.red) || !r.u8(canvas.green) || !r.u8(canvas.blue) ||
        !r.u8(canvas.alpha) || !r.u8(current)) {
        return error();
    }
    if (current > 1) {
        r.fail("a flag is neither 0 nor 1");
        return error();
    }
    canvas.is_current_color = current == 1;
    TreeReader reader(r, m_host, m_limits, m_held);
    Layer root;
    if (!reader.blobsAndFonts()) {
        return error();
    }
    // The pixels are known once the blobs are read, and everything else is structure: checked before the layers.
    if (length - reader.pixelBytes() > m_limits.structureBytes) {
        r.fail("structure bytes");
        return error();
    }
    if (!reader.layers(root)) {
        return error();
    }
    if (!r.atEnd()) {
        r.fail("bytes follow the message");
        return error();
    }
    for (const auto& [id, image] : reader.blobs) {
        if (!reader.referenced.count(id)) {
            r.fail("an image is sent but not drawn");
            return error();
        }
    }
    if (reader.referenced.size() > m_limits.heldImages) {
        r.fail("images held");
        return error();
    }
    size_t heldBytes = 0;
    for (const auto& [id, image] : reader.referenced) {
        heldBytes += image.bytes;
    }
    if (heldBytes > m_limits.heldPixelBytes) {
        r.fail("held pixel bytes");
        return error();
    }
    m_held = std::move(reader.referenced);
    result.pixelBytes = reader.pixelBytes();
    result.filterLayers = reader.filterLayers();
    result.blurredShadows = reader.blurredShadows();
    result.backdrops = reader.backdrops();
    if (result.filterLayers > m_limits.filters || result.blurredShadows > m_limits.blurredShadows || result.backdrops > m_limits.backdrops) {
        m_overPaintLimit = true;
    }
    if (m_overPaintLimit) {
        result.overPaintLimit = true;
        result.info.drawsEffects = false;
    }
    result.tree = std::make_shared<const LayerTree>(width, height, std::move(root), canvas);
    return result;
}

} // namespace wr

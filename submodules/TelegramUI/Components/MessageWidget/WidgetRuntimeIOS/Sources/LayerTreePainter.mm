#include "LayerTreePainter.h"

#include <cmath>
#include <variant>
#include <vector>

#include "CoreTextRenderHost.h"
#include "Sources/Render/LayerTree.h"
#include "third-party/twidget/LiteHTML/LHHostSupport.h"

namespace wr::ios {

namespace {

constexpr size_t kMaxSide = 4096;

// Transparency layers open at once (Groups below opacity 1, each a CGContextBeginTransparencyLayer the size of its clip):
// deeper Groups paint without a layer of their own, at full opacity, or not at all at opacity 0. 16 is the runtime's
// heavy boxes, so no HTML tree it lets draw its effects nests more; an SVG's shapes count nothing there, and each level
// inside an <svg> composites the SVG's whole raster (240 nested `<g opacity>` took 4.1 s a tile). The corpus nests 2.
constexpr int kMaxTransparencyLayers = 16;

CGContextRef createBitmap(size_t width, size_t height) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(nullptr, width, height, 8, 0, space,
                                                 kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    return context;
}

// One walk of a tree's layers into one LHHostContainer, in paint order. A backdrop's source is the same tree walked
// again up to the backdrop (`stopAt`), into a bitmap of the rect behind it, as LHDocument's backdropLockedForOwner
// draws the document with every later item skipped.
class Walk {
public:
    Walk(const LayerTree& tree, LHHostContainer& host, const PaintItem* stopAt, bool effects)
        : m_tree(tree), m_host(host), m_container(host.container()), m_stopAt(stopAt), m_effects(effects) {}

    bool stopped() const { return m_stopped; }

    // Paints `layer`'s entries. Root, Group and (without effects) Filter layers are entered on an explicit stack, so that
    // nesting costs no stack per level: a decoded tree can nest 1,024 layers, and a tile is painted on a 512 KB pool
    // thread, where 576 B a level of recursion ran out (M3b). A filter drawn with its effects and an Isolated layer paint
    // their contents inside the container's callback, each a walk of its own; the decoder bounds how deep those nest
    // (CodecLimits::heavy, isolatedDepth). A stop (`stopAt`) ends every open group on the way out, innermost first.
    void layer(const Layer& layer, CGContextRef ctx) {
        struct Frame {
            const Layer* layer;
            size_t next;
            bool endsGroup;
            bool transparent = false;   // it opened one of the kMaxTransparencyLayers
        };
        const litehtml::uint_ptr hdc = reinterpret_cast<litehtml::uint_ptr>(ctx);
        std::vector<Frame> stack{{&layer, 0, false}};
        while (!stack.empty()) {
            Frame& frame = stack.back();
            if (m_stopped || frame.next == frame.layer->entries.size()) {
                if (frame.endsGroup) {
                    m_container.end_group(hdc);
                }
                if (frame.transparent) {
                    m_transparencyLayers--;
                }
                stack.pop_back();
                continue;
            }
            const auto& entry = frame.layer->entries[frame.next++];
            if (const PaintItem* item = std::get_if<PaintItem>(&entry)) {
                this->item(*item, ctx);
                continue;
            }
            // `frame` is not used past here: a push invalidates it.
            const Layer& child = *std::get<std::unique_ptr<Layer>>(entry);
            switch (child.kind) {
            case Layer::Kind::Root:
                stack.push_back({&child, 0, false});
                break;
            case Layer::Kind::Group: {
                const bool transparent = child.group.opacity < 1;
                if (!m_effects || (transparent && m_transparencyLayers >= kMaxTransparencyLayers)) {
                    // Without effects (widget-sandbox v0.6.0's paint limit), or past the transparency layers open at
                    // once: no transparency. A box at opacity 0 stays invisible, as upstream makes it `visibility: hidden`.
                    if (child.group.opacity <= 0) {
                        break;
                    }
                    litehtml::paint_group opaque = child.group;
                    opaque.opacity = 1;
                    m_container.begin_group(hdc, opaque);
                    stack.push_back({&child, 0, true, false});
                    break;
                }
                m_container.begin_group(hdc, child.group);
                if (transparent) {
                    m_transparencyLayers++;
                }
                stack.push_back({&child, 0, true, transparent});
                break;
            }
            case Layer::Kind::Filter: {
                if (!m_effects) {
                    // Without effects: the contents unfiltered.
                    stack.push_back({&child, 0, false});
                    break;
                }
                // The filter's bitmap spans what litehtml's ink hands LHDocument's draw_filtered: the contents grown by
                // the filter's reach (a blur bleeds out by 3 × its radius, a drop shadow by its offset too). The
                // contents alone cut a blurred circle off at its square.
                const float reach = litehtml::filter_reach(child.filter);
                litehtml::filter_paint filter;
                filter.steps = &child.filter;
                filter.box = child.box;
                filter.bounds = child.box;
                if (reach > 0 && child.box.width.value() > 0 && child.box.height.value() > 0) {
                    filter.bounds = litehtml::position(child.box.x - litehtml::pixel_t(reach), child.box.y - litehtml::pixel_t(reach),
                                                       child.box.width + litehtml::pixel_t(2 * reach),
                                                       child.box.height + litehtml::pixel_t(2 * reach));
                }
                filter.owner = &child;
                m_container.draw_filtered(hdc, filter, [&](litehtml::uint_ptr inner) {
                    this->layer(child, reinterpret_cast<CGContextRef>(inner));
                });
                break;
            }
            case Layer::Kind::Isolated:
                m_container.draw_isolated(hdc, child.box, [&](litehtml::uint_ptr inner) {
                    this->layer(child, reinterpret_cast<CGContextRef>(inner));
                });
                break;
            }
        }
    }

private:
    void item(const PaintItem& item, CGContextRef ctx) {
        if (&item == m_stopAt) {
            m_stopped = true;
            return;
        }
        const litehtml::uint_ptr hdc = reinterpret_cast<litehtml::uint_ptr>(ctx);
        switch (item.kind) {
        case PaintItem::Kind::Text: {
            const auto& text = std::get<TextItem>(item.payload);
            if (const auto* font = dynamic_cast<const IOSHostFont*>(text.font.get())) {
                m_container.draw_text(hdc, text.text.c_str(), font->handle, text.color, text.pos);
            }
            break;
        }
        case PaintItem::Kind::ListMarker: {
            const auto& marker = std::get<ListMarkerItem>(item.payload);
            if (marker.image) {
                if (const auto* image = dynamic_cast<const IOSHostImage*>(marker.image->image.get())) {
                    m_host.drawListMarkerImage(ctx, marker.marker, image->image);
                }
                break;
            }
            litehtml::list_marker copy = marker.marker;
            const auto* font = dynamic_cast<const IOSHostFont*>(marker.font.get());
            copy.font = font ? font->handle : 0;
            m_container.draw_list_marker(hdc, copy);
            break;
        }
        case PaintItem::Kind::Image: {
            const auto& image = std::get<ImageItem>(item.payload);
            if (const auto* decoded = dynamic_cast<const IOSHostImage*>(image.image.image.get())) {
                m_host.drawImage(ctx, image.layer, decoded->image, decoded->serial);
            }
            break;
        }
        case PaintItem::Kind::SolidFill: {
            const auto& fill = std::get<FillItem>(item.payload);
            m_container.draw_solid_fill(hdc, fill.layer, fill.color);
            break;
        }
        case PaintItem::Kind::LinearGradient: {
            const auto& g = std::get<LinearGradientItem>(item.payload);
            m_container.draw_linear_gradient(hdc, g.layer, g.gradient);
            break;
        }
        case PaintItem::Kind::RadialGradient: {
            const auto& g = std::get<RadialGradientItem>(item.payload);
            m_container.draw_radial_gradient(hdc, g.layer, g.gradient);
            break;
        }
        case PaintItem::Kind::ConicGradient: {
            const auto& g = std::get<ConicGradientItem>(item.payload);
            m_container.draw_conic_gradient(hdc, g.layer, g.gradient);
            break;
        }
        case PaintItem::Kind::Borders: {
            const auto& b = std::get<BordersItem>(item.payload);
            m_container.draw_borders(hdc, b.borders, b.drawPos, b.root);
            break;
        }
        case PaintItem::Kind::BoxShadow: {
            const auto& s = std::get<BoxShadowItem>(item.payload);
            // Without effects: an element's shadow layer without blur stays (a ring, an inset fill), a blurred one goes,
            // and a pseudo-element keeps none (upstream's `::before, ::after { box-shadow: none }`; twidget edit 119).
            if (!m_effects && (s.shadow.blur.value() > 0 || s.shadow.generated)) {
                break;
            }
            m_container.draw_box_shadow(hdc, s.box, s.radius, s.shadow);
            break;
        }
        case PaintItem::Kind::Path:
            m_container.draw_path(hdc, std::get<PathItem>(item.payload).path);
            break;
        case PaintItem::Kind::Backdrop: {
            if (!m_effects) {
                break;
            }
            const auto& b = std::get<BackdropItem>(item.payload);
            litehtml::filter_paint filter;
            filter.steps = &b.steps;
            filter.bounds = b.bounds;
            filter.box = b.box;
            filter.radius = b.radius;
            filter.owner = &item;
            m_container.draw_backdrop(hdc, filter);
            break;
        }
        case PaintItem::Kind::SetClip: {
            const auto& clip = std::get<ClipItem>(item.payload);
            m_container.set_clip(clip.pos, clip.radius);
            break;
        }
        case PaintItem::Kind::DelClip:
            m_container.del_clip();
            break;
        case PaintItem::Kind::SuspendClips:
            m_container.suspend_clips();
            break;
        case PaintItem::Kind::ResumeClips:
            m_container.resume_clips();
            break;
        case PaintItem::Kind::SetClipPath:
            m_container.set_clip_path(std::get<ClipPathItem>(item.payload).path);
            break;
        }
    }

    const LayerTree& m_tree;
    LHHostContainer& m_host;
    litehtml::document_container& m_container;
    const PaintItem* m_stopAt;
    const bool m_effects;
    bool m_stopped = false;
    /// Transparency layers open now, across the callbacks' walks too (they share this Walk).
    int m_transparencyLayers = 0;
};

void paintWith(const LayerTree& tree, CGContextRef context, const PaintItem* stopAt, int depth, LHEffectStore* effects,
               bool drawsEffects);

// The tree's backdrops in paint order, on an explicit stack (a tree nests up to 1,024 layers).
void collectBackdrops(const Layer& layer, std::vector<const void*>& owners) {
    std::vector<std::pair<const Layer*, size_t>> stack{{&layer, 0}};
    while (!stack.empty()) {
        auto& [current, next] = stack.back();
        if (next == current->entries.size()) {
            stack.pop_back();
            continue;
        }
        const auto& entry = current->entries[next++];
        if (const PaintItem* item = std::get_if<PaintItem>(&entry)) {
            if (item->kind == PaintItem::Kind::Backdrop) {
                owners.push_back(item);
            }
            continue;
        }
        stack.push_back({std::get<std::unique_ptr<Layer>>(entry).get(), 0});
    }
}

// The source of the backdrop `owner`: the tree painted up to it, inside `rect`, at the filter target's scales.
CGImageRef backdropSource(const LayerTree& tree, const void* owner, CGRect rect, CGFloat sx, CGFloat sy, bool flipped,
                          int depth) {
    if (depth > 0 || !owner) {
        return nullptr;
    }
    const size_t pw = size_t(std::llround(rect.size.width * sx));
    const size_t ph = size_t(std::llround(rect.size.height * sy));
    if (pw == 0 || ph == 0 || pw * ph > (16u << 20)) {
        return nullptr;
    }
    CGContextRef ctx = createBitmap(pw, ph);
    if (!ctx) {
        return nullptr;
    }
    if (flipped) {
        CGContextTranslateCTM(ctx, 0, ph);
        CGContextScaleCTM(ctx, sx, -sy);
    } else {
        CGContextScaleCTM(ctx, sx, sy);
    }
    CGContextTranslateCTM(ctx, -rect.origin.x, -rect.origin.y);
    CGContextSetAllowsFontSmoothing(ctx, false);
    CGContextSetShouldAntialias(ctx, true);
    paintWith(tree, ctx, static_cast<const PaintItem*>(owner), depth + 1, nullptr, true);
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}

// `effects` only for the paint of a tile: a backdrop's source, painted while its backdrop is made, makes its own, so that
// no making waits for another that may be waiting for it.
void paintWith(const LayerTree& tree, CGContextRef context, const PaintItem* stopAt, int depth, LHEffectStore* effects,
               bool drawsEffects) {
    LHHostContainer host;
    host.setBackdropSource([&tree, depth](const void* owner, CGRect r, CGFloat sx, CGFloat sy, bool flipped) {
        return backdropSource(tree, owner, r, sx, sy, flipped, depth);
    });
    host.setEffectStore(effects);
    std::vector<const void*> backdrops;
    collectBackdrops(tree.root(), backdrops);
    host.allowBackdrops(backdrops);
    CGContextSaveGState(context);
    host.beginPaint(context);
    Walk walk(tree, host, stopAt, drawsEffects);
    walk.layer(tree.root(), context);
    host.endPaint();
    CGContextRestoreGState(context);
}

} // namespace

void LayerTreePainter::paint(const LayerTree& tree, CGContextRef context, CGRect rect, CGFloat scale, LHEffectStore* effects,
                             bool drawsEffects) {
    CGContextSaveGState(context);
    CGContextScaleCTM(context, scale, scale);
    CGContextTranslateCTM(context, -rect.origin.x, -rect.origin.y);
    paintWith(tree, context, nullptr, 0, effects, drawsEffects);
    CGContextRestoreGState(context);
}

CGImageRef LayerTreePainter::copyImage(const LayerTree& tree, CGRect rect, CGFloat scale, LHEffectStore* effects, bool drawsEffects) {
    const size_t pw = size_t(std::ceil(rect.size.width * scale));
    const size_t ph = size_t(std::ceil(rect.size.height * scale));
    if (pw == 0 || ph == 0 || pw > kMaxSide || ph > kMaxSide) {
        return nullptr;
    }
    CGContextRef ctx = createBitmap(pw, ph);
    if (!ctx) {
        return nullptr;
    }
    // y down, as LHDocument's copyImage draws: flip, then the rect's origin at the top-left.
    CGContextTranslateCTM(ctx, 0, ph);
    CGContextScaleCTM(ctx, 1, -1);
    CGContextSetAllowsFontSmoothing(ctx, false);
    CGContextSetShouldAntialias(ctx, true);
    LayerTreePainter::paint(tree, ctx, rect, scale, effects, drawsEffects);
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}

} // namespace wr::ios

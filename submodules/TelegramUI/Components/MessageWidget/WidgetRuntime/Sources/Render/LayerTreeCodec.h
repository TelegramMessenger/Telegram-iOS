// The layer-tree codec (the Enhanced Security extension's M3; design
// docs/superpowers/specs/2026-11-12-message-widgets-enhanced-security-extension-design.md, "Drawing in the app, and the
// decoder as the trust boundary"): what a widget's session publishes, as bytes the runtime extension sends and the app
// decodes into a LayerTree its painter paints unchanged.
//
// What crosses: the flattened tree the painter paints (LayerTree::root()), whole, or "unchanged since the last message";
// the session's changed rects, its content size and whether it draws effects. Text crosses as UTF-8 with its
// font_description, from which the app makes the font again (after the font policy reduces the family again), and its
// glyph runs as recorded (the dump and samePaint read them; the painter shapes the string itself). A calc() length crosses
// as its expression tree. Images and canvas snapshots cross as pixels (BGRA8 premultiplied), once: see the image set.
//
// The decoder is the trust boundary. Every read is bounded; any violation refuses the whole message (DecodeError,
// with its offset), never a crash, an assert or a partial tree. Nothing is parsed but this format: no SVG, no image file.
//
// The image set. One TreeEncoder per session and one TreeDecoder per widget hold the same images: after each message
// with a tree, both hold exactly the images that tree references; a message without one keeps them. A blob is sent when
// the tree references an image the decoder does not hold. The decoder refuses a reference to an image it holds not, a
// blob for an id it already holds, and a blob the tree does not reference. What the images a tree references hold is
// bounded across messages (CodecLimits::heldPixelBytes), not only what one message brings: an image the tree leaves is
// let go, and a message past the hold is refused before anything it brought is kept.
//
// The format (version 1). Little-endian. A varint is unsigned LEB128, at most 5 bytes (32 bits); a zigzag varint is a
// signed int32 so mapped. f32 and f64 are IEEE and finite, except that a rect's may be ±infinity (an unbounded box: a
// group's bounds can be), never NaN. A string is a varint byte length then UTF-8 (valid). A colour is
// red, green, blue, alpha (u8 each) then is_current_color (u8 0|1). A rect is x, y, width, height (f32). Counts precede
// their elements and are checked against CodecLimits before anything is allocated.
//
//   message   := "WRLT" u16(version = 1) u8(flags: 1 tree, 2 changed rects, 4 draws effects)
//                f64(content width) f64(content height) [rects] [tree]       (nothing may follow)
//   rects     := varint(count) rect×count
//   tree      := f64(width) f64(height) colour(canvas) blobs fonts layer(root)
//   blobs     := varint(count) (varint(id) varint(pixel width) varint(pixel height) bytes(w × h × 4))×count
//   fonts     := varint(count) description×count               (text items refer to them by index)
//   layer     := u8(kind) group filters rect(box) varint(entry count) (u8(0) item | u8(1) layer)×count
//   item      := u8(kind) rect(bounds) payload(kind)
//   image ref := varint(id) f64(css width) f64(css height)
//   length    := u8(0 value | 1 predefined | 2 calc) u8(units) (f32 | zigzag | calc)
//   calc      := u8(kind) f64×6(px % em rem ex ch) varint(children) (f64(factor) calc)×children
//
// The payloads, groups, filters, gradients, borders, shadows and paths follow the fields of LayerTree.h and litehtml's
// types in declaration order; LayerTreeCodec.cpp's writer and reader are the reference, one function per type.
#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <unordered_map>
#include <variant>
#include <vector>

#include "Sources/Render/LayerTree.h"
#include "Sources/Render/RenderHost.h"

namespace wr {

/// The format's bounds. Every value is a test (LayerTreeCodecLimitsTests). From the corpus's maxima with margins and the
/// runtime's own caps; a tree past one is not encoded (EncodeFailure) and a message past one is not decoded.
struct CodecLimits {
    size_t structureBytes = 4u << 20;   // a message's bytes other than pixels
    /// A message's new pixels, and what the images a tree references hold. The app keeps 24 MiB of decoded images per
    /// session counted in ImageIO's own format (a grayscale image's byte a pixel, `kMaxDecodedImageBytes`), up to 96 MiB
    /// as BGRA, and canvases of 2048² pixels together, 16 MiB: an honest widget never passes either.
    size_t pixelBytes = 112u << 20;
    uint32_t entries = 65536;           // layers and items in a tree
    /// Layers nested. litehtml builds at most 256 levels of elements and an HTML element opens at most two layers (a paint
    /// group and a filter); SVG's <use> can nest deeper, and past this its widget is not sent. The corpus reaches 507.
    uint32_t depth = 1024;
    uint32_t glyphs = 262144;           // in a tree
    uint32_t textBytes = 196608;        // one text item's UTF-8: the document's 49,152 units
    uint32_t familyBytes = 256;
    float fontSize = 4096;              // (0, fontSize]
    uint32_t fonts = 4096;              // distinct descriptions in a tree
    uint32_t shadows = 8;               // a font's extra shadows
    uint32_t functions = 8;             // filter functions in one list
    /// Gradient colour points. A repeating gradient is unrolled into at most 4,096 before its transparent stops add up
    /// to as many again (litehtml VENDOR.md edit 200): 8,192, doubled. The corpus reaches 468.
    uint32_t stops = 16384;
    uint32_t pathOps = 65536;
    uint32_t dashes = 64;
    uint32_t imageSide = 4096;          // pixels, each side 1…imageSide
    uint32_t imagePixels = 16u << 20;   // pixels in one image
    uint32_t heldImages = 256;
    size_t heldPixelBytes = 112u << 20;
    uint32_t calcNodes = 64;            // litehtml's calc_node::max_nodes
    uint32_t calcDepth = 16;            // litehtml's nesting bound for math functions
    /// A calc() tree's largest possible value in px, bounded from its terms: a px 1, a percentage 10,000 (of a base up to
    /// documentSide), an em, rem, ex or ch 4,096 (fontSize); a sum adds, a child is scaled by its factor's size, min, max
    /// and clamp take their largest child. Terms are finite, but could multiply out to an infinity or a NaN in layout.
    double calcMagnitude = 1e7;
    uint32_t changedRects = 4096;
    /// Clips open at once in one layer. litehtml closes every clip in the layer that opened it and resumes what it
    /// suspends; each open clip is reapplied for every item after it, so the decoder also refuses an unbalanced layer.
    uint32_t openClips = 256;
    /// Tests only: false lets the encoder write unbalanced clips, so the decoder's check can be tested. The decoder always
    /// checks.
    bool checksClips = true;
    double documentSide = 1000000;      // a tree's width and height, and the content size: 0…documentSide
    /// The paint limit, re-applied, each category against its own count (the tree carries no elements to count): twice
    /// the runtime's 16 heavy boxes and 2 backdrops (PaintPolicy.h). Filter layers (one an element with a filter), box
    /// shadows with a blur (an element's up to 8 layers, 16 × 8 doubled; an inline one's on every line), backdrops. Past
    /// any, a tree is decoded without its effects (DecodedPublish::overPaintLimit), not refused. Groups below opacity 1
    /// are not counted (a disabled button's dimming, an SVG shape's opacity: the runtime counts neither); the painter
    /// bounds how deep their transparency layers nest.
    uint32_t filters = 32;
    uint32_t blurredShadows = 256;
    uint32_t backdrops = 4;
    /// Isolated layers on one path from the root. Only an <svg> makes one, and it is a leaf: a tree nests them one deep
    /// (the corpus, and nested <svg>, <use> and foreignObject through a session). The painter rasterizes or opens a
    /// transparency layer for each, effects or not, inside a callback.
    uint32_t isolatedDepth = 4;
    uint32_t stringBytes = 256;         // emphasis style and the like
    static const CodecLimits standard;
};

/// An image both sides hold: its id, the host's image and its pixels' bytes (width × height × 4).
struct HeldImage {
    uint32_t id = 0;
    std::shared_ptr<const HostImage> image;
    size_t bytes = 0;
};

struct PublishInfo {
    double contentWidth = 0;
    double contentHeight = 0;
    /// nullopt: every tile changed.
    std::optional<std::vector<litehtml::position>> changedRects;
    bool drawsEffects = false;
};

/// The limit a tree passed: it is not sent.
struct EncodeFailure {
    std::string limit;
};

struct DecodeError {
    std::string what;
    size_t offset = 0;
};

struct DecodedPublish {
    /// null: unchanged since the last message.
    std::shared_ptr<const LayerTree> tree;
    PublishInfo info;
    /// The new pixels the message brought (its other bytes are structure).
    size_t pixelBytes = 0;
    /// The tree's counts against the paint limit (CodecLimits::filters, blurredShadows, backdrops); 0 for an unchanged
    /// message.
    uint32_t filterLayers = 0;
    uint32_t blurredShadows = 0;
    uint32_t backdrops = 0;
    /// A tree of this widget passed the paint limit: this message's or an earlier one's (the verdict sticks), and
    /// `info.drawsEffects` is false. The app stops the widget, as the runtime stops its own (`paint-limit`).
    bool overPaintLimit = false;
};

/// The runtime extension's half: one per session.
class TreeEncoder {
public:
    explicit TreeEncoder(RenderHost& host, CodecLimits limits = CodecLimits::standard);
    /// `tree` null: unchanged since the last message (the images held stay). On a failure nothing changes: the
    /// encoder still holds what the decoder holds.
    std::variant<std::vector<uint8_t>, EncodeFailure> encode(std::shared_ptr<const LayerTree> tree, const PublishInfo& info);

private:
    RenderHost& m_host;
    CodecLimits m_limits;
    uint32_t m_nextImageId = 1;
    /// The images the decoder holds, by identity; kept alive so an identity is never reused.
    std::unordered_map<const HostImage*, HeldImage> m_held;
};

/// The app's half: one per widget.
class TreeDecoder {
public:
    explicit TreeDecoder(RenderHost& host, CodecLimits limits = CodecLimits::standard);
    std::variant<DecodedPublish, DecodeError> decode(const uint8_t* bytes, size_t length);

private:
    RenderHost& m_host;
    CodecLimits m_limits;
    std::unordered_map<uint32_t, HeldImage> m_held;
    /// A tree passed the paint limit: every later message draws without effects.
    bool m_overPaintLimit = false;
};

} // namespace wr

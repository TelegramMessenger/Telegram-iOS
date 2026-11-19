#pragma once

#include <cstddef>
#include <cstdint>

namespace wr {

/// The counted caps of widget-sandbox v0.3.0's policies (docs/decisions.md, "Strict limits from the start"): each about
/// twice what real widgets use. Under strict (every widget the app shows) a cap passed stops the widget with upstream's
/// reason (Runtime::stopForLimit); compat keeps the caps from before v0.3.0 and never stops on one, what was past it
/// being dropped as before: the stress kit's measuring runs and tests only. Counts, never time (the user's rule).
struct Limits {
    /// A counted cap passed stops the widget (strict) or drops what passed it (compat).
    bool stops = true;
    /// One text value: a Text's data, a text attribute, a canvas string, Path2D data. UTF-16 units.
    size_t textValueUnits = 32768;
    /// The document's text: Texts, text attributes, a sheet's text and its strings. UTF-16 units.
    size_t textBudgetUnits = 49152;
    /// One attribute value, an inline `style` included. UTF-16 units. 0: none (compat: the render's byte budget).
    size_t attributeUnits = 8192;
    /// Operations in one batch (a flush): nodes made, inserted or removed, attributes set or removed, text changed, one
    /// per canvas drawn on, one per renderer call (v0.6.0: Runtime::addRendererCall). 0: none.
    size_t opsPerBatch = 10000;
    /// Style rules and `@keyframes` in the document's stylesheets. 0: none.
    size_t cssRules = 400;
    size_t cssKeyframes = 32;
    /// Commands to one canvas in one task: past it the command throws RangeError (strict) or is dropped (compat). 4,000
    /// since widget-sandbox v0.6.0 (10,000 before).
    size_t canvasCommands = 4000;
    /// The canvases a build sees, width × height together. 0: none (compat: the bitmap allocator's own cap).
    uint64_t canvasPixels = uint64_t(2048) * 2048;
    /// Nodes in the document (elements, Texts, Comments; widget-sandbox v0.6.0), compared once a batch is applied. 0:
    /// none (compat: the render walk's 50,000, kMaxRenderNodes).
    size_t documentNodes = 2000;
    /// How deep the document's nodes nest (widget-sandbox v0.6.5): `<html>` is 1, `<body>` 2, a node nested N deep N;
    /// compared with the node cap. 0: none (compat: the render walk's own depth bound, 256).
    size_t nestingDepth = 1024;
    /// widget-sandbox v0.6.0's heavy boxes are counted (16, 2 with backdrop-filter: Render/PaintPolicy.h); compat counts
    /// none.
    bool countsPaint = true;
    /// Live timers (`setTimeout`, `setInterval`): past it `RangeError("too many timers")`.
    size_t timers = 64;
    /// Script animations rendered; the rest are not (`animation-limit`).
    size_t renderedAnimations = 64;
    /// The QuickJS heap (the runtime's Options::memoryLimitBytes, which the embedder sets from this): an allocation past
    /// it stops the widget (StopReason::Memory).
    size_t memoryBytes = size_t(8) << 20;

    static Limits strict() { return Limits{}; }
    /// A widget in the runtime extension (M8): strict, with its canvases' share of the process's 35 MiB. A canvas there
    /// costs about three times its pixels held (its bitmap, its snapshot and the encoder's copy) and two more while a
    /// publish crosses XPC, so the app's 2048² was a death of the extension: 1080×720 together, a full-width 240 pt
    /// canvas at 3x (the corpus's largest honest canvases, its charts, are 0.73 Mpx). The decoded images' share is the host's (`CoreTextRenderHost`).
    static Limits extensionShare() {
        Limits limits;
        limits.canvasPixels = 777600;
        return limits;
    }
    static Limits compat() {
        Limits limits;
        limits.stops = false;
        limits.textValueUnits = 65536;
        limits.textBudgetUnits = 262144;
        limits.attributeUnits = 0;
        limits.opsPerBatch = 0;
        limits.cssRules = 0;
        limits.cssKeyframes = 0;
        limits.canvasCommands = 400000;
        limits.canvasPixels = 0;
        limits.documentNodes = 0;
        limits.nestingDepth = 0;
        limits.countsPaint = false;
        limits.timers = 256;
        limits.renderedAnimations = 1024;
        limits.memoryBytes = size_t(64) << 20;
        return limits;
    }
};

} // namespace wr

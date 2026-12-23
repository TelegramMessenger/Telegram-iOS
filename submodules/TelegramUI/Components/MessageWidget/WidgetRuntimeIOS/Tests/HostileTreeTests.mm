// Trees a compromised runtime extension could send (M3b of the Enhanced Security extension plan), painted as the app
// paints a widget's tiles: each must cost the painter no more time and memory than a hostile widget can in the app.
#import <XCTest/XCTest.h>
#import <WidgetRuntimeIOS/WRSession.h>

#include <mach/mach.h>
#include <pthread.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <functional>
#include <memory>
#include <vector>

#include "../Sources/CoreTextRenderHost.h"
#include "../Sources/LayerTreePainter.h"
#include "Sources/Render/LayerTree.h"
#include "Sources/Render/LayerTreeCodec.h"

using namespace litehtml;

namespace {

std::shared_ptr<const wr::LayerTree> treeOf(std::vector<wr::LayerEntry> entries, double width = 360, double height = 400) {
    wr::Layer root;
    root.kind = wr::Layer::Kind::Root;
    root.box = position(0, 0, float(width), float(height));
    root.entries = std::move(entries);
    return std::make_shared<const wr::LayerTree>(width, height, std::move(root), web_color(255, 255, 255, 255));
}

wr::PaintItem item(wr::PaintItem::Kind kind, decltype(wr::PaintItem::payload) payload, position bounds) {
    wr::PaintItem result;
    result.kind = kind;
    result.bounds = bounds;
    result.payload = std::move(payload);
    return result;
}

/// A `width` × `height` image of one opaque colour, made as the app's decoder makes one.
wr::DecodedImage solidImage(wr::ios::CoreTextRenderHost& host, int width, int height, uint8_t blue, uint8_t green, uint8_t red) {
    std::vector<uint8_t> pixels(size_t(width) * size_t(height) * 4);
    for (size_t i = 0; i < pixels.size(); i += 4) {
        pixels[i] = blue;
        pixels[i + 1] = green;
        pixels[i + 2] = red;
        pixels[i + 3] = 255;
    }
    return wr::DecodedImage{host.makeImage(pixels.data(), width, height), double(width), double(height)};
}

/// Paints `rect` of `tree` at `scale` on another thread; nil when it did not finish within `seconds` (the thread may spin
/// on: the test process ends with it).
CGImageRef paintWithin(std::shared_ptr<const wr::LayerTree> tree, CGRect rect, CGFloat scale, NSTimeInterval seconds) CF_RETURNS_RETAINED {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block CGImageRef image = nullptr;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        image = wr::ios::LayerTreePainter::copyImage(*tree, rect, scale);
        dispatch_semaphore_signal(done);
    });
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, int64_t(seconds * NSEC_PER_SEC))) != 0) {
        return nullptr;
    }
    return image;
}

uint64_t physFootprint() {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, reinterpret_cast<task_info_t>(&info), &count) != KERN_SUCCESS) {
        return 0;
    }
    return info.phys_footprint;
}

/// Runs `work` while another thread samples the footprint every millisecond; the largest growth over the start.
uint64_t footprintGrowthDuring(void (^work)(void)) {
    const uint64_t start = physFootprint();
    auto done = std::make_shared<std::atomic<bool>>(false);
    auto peak = std::make_shared<std::atomic<uint64_t>>(start);
    dispatch_semaphore_t stopped = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        while (!done->load()) {
            const uint64_t now = physFootprint();
            if (now > peak->load()) {
                peak->store(now);
            }
            usleep(1000);
        }
        dispatch_semaphore_signal(stopped);
    });
    work();
    done->store(true);
    dispatch_semaphore_wait(stopped, DISPATCH_TIME_FOREVER);
    return std::max<uint64_t>(physFootprint(), peak->load()) - start;
}

wr::PaintItem fillItem(position box) {
    wr::FillItem f;
    f.layer.clip_box = box;
    f.layer.border_box = box;
    f.color = web_color(255, 0, 0, 255);
    return item(wr::PaintItem::Kind::SolidFill, std::move(f), box);
}

void* runFunction(void* function) {
    (*static_cast<std::function<void()>*>(function))();
    return nullptr;
}

/// Runs `work` on a thread with a 512 KB stack, a GCD worker's (the app paints tiles in `concurrentPerform`).
void onASmallStack(std::function<void()> work) {
    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    pthread_attr_setstacksize(&attributes, 512 * 1024);
    pthread_t thread;
    pthread_create(&thread, &attributes, runFunction, &work);
    pthread_join(thread, nullptr);
    pthread_attr_destroy(&attributes);
}

/// `depth` Groups at opacity 0.5, nested, each with a fill: each makes the painter open a transparency layer.
std::shared_ptr<const wr::LayerTree> nestedTransparency(int depth) {
    wr::Layer root;
    root.kind = wr::Layer::Kind::Root;
    root.box = position(0, 0, 360, 400);
    wr::Layer* parent = &root;
    for (int k = 0; k < depth; k++) {
        auto group = std::make_unique<wr::Layer>();
        group->kind = wr::Layer::Kind::Group;
        group->group.opacity = 0.5f;
        group->group.bounds = position(0, 0, 360, 400);
        group->entries.emplace_back(fillItem(position(0, 0, 360, 400)));
        wr::Layer* raw = group.get();
        parent->entries.emplace_back(std::move(group));
        parent = raw;
    }
    return std::make_shared<const wr::LayerTree>(360, 400, std::move(root), web_color(255, 255, 255, 255));
}

/// Paints one 128 pt tile of `tree` at 3x with its effects: the milliseconds it took and the footprint's growth.
std::pair<double, uint64_t> tileCost(std::shared_ptr<const wr::LayerTree> tree) {
    __block double milliseconds = 0;
    const uint64_t growth = footprintGrowthDuring(^{
        const CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
        CGImageRef image = wr::ios::LayerTreePainter::copyImage(*tree, CGRectMake(0, 0, 128, 128), 3, nullptr, true);
        milliseconds = (CFAbsoluteTimeGetCurrent() - start) * 1000;
        if (image) {
            CGImageRelease(image);
        }
    });
    return {milliseconds, growth};
}

/// The pixel at (`x`, `y`) of `image`, y down: blue, green, red, alpha (premultiplied).
std::array<uint8_t, 4> pixelAt(CGImageRef image, size_t x, size_t y) {
    const size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    std::vector<uint8_t> bytes(width * height * 4);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(bytes.data(), width, height, 8, width * 4, space,
                                                 kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    CGContextDrawImage(context, CGRectMake(0, 0, CGFloat(width), CGFloat(height)), image);
    CGContextRelease(context);
    const uint8_t* p = bytes.data() + (y * width + x) * 4;
    return {p[0], p[1], p[2], p[3]};
}

} // namespace

@interface HostileTreeTests : XCTestCase
@end

@implementation HostileTreeTests

/// A repeating gradient whose rows draw nothing (a clip of no width) down a clip 3e38 tall: before the twidget edit the
/// tile loop's guard counted only drawn tiles and the rows went on forever.
- (void)testAGradientWhoseRowsAreEmptyStillFinishes {
    wr::LinearGradientItem gradient;
    gradient.layer.origin_box = position(0, 0, 1, 1);
    gradient.layer.clip_box = position(0, 0, 0, 3e38f);
    gradient.layer.border_box = position(0, 0, 100, 100);
    gradient.layer.repeat = background_repeat_repeat;
    gradient.gradient.color_points = {background_layer::color_point(0, web_color(255, 0, 0, 255)), background_layer::color_point(1, web_color(0, 0, 255, 255))};
    gradient.gradient.start = pointF(0, 0);
    gradient.gradient.end = pointF(1, 1);
    std::vector<wr::LayerEntry> entries;
    entries.emplace_back(item(wr::PaintItem::Kind::LinearGradient, std::move(gradient), position(0, 0, 100, 100)));
    CGImageRef image = paintWithin(treeOf(std::move(entries)), CGRectMake(0, 0, 128, 128), 3, 2);
    XCTAssertTrue(image != nullptr, @"the tile did not finish");
    if (image) {
        CGImageRelease(image);
    }
}

/// An image repeated down from an x so large that adding its width does not change it (1e17 + 1 == 1e17): every row is
/// empty, and the loop went on forever.
- (void)testAnImageAtAnUnreachableOffsetStillFinishes {
    wr::ios::CoreTextRenderHost host;
    wr::ImageItem image;
    image.layer.origin_box = position(1e17f, 0, 1, 1);
    image.layer.clip_box = position(0, 0, 100, 3e38f);
    image.layer.border_box = position(0, 0, 100, 100);
    image.layer.repeat = background_repeat_repeat_y;
    image.image = solidImage(host, 1, 1, 0, 0, 255);
    std::vector<wr::LayerEntry> entries;
    entries.emplace_back(item(wr::PaintItem::Kind::Image, std::move(image), position(0, 0, 100, 100)));
    CGImageRef painted = paintWithin(treeOf(std::move(entries)), CGRectMake(0, 0, 128, 128), 3, 2);
    XCTAssertTrue(painted != nullptr, @"the tile did not finish");
    if (painted) {
        CGImageRelease(painted);
    }
}

/// The same loop from CSS a widget can send in a chat today: a 1 px gradient tile across a box of no width, 3e38 tall
/// (the recorder keeps the clip (0, 0, 0, 3e38); the painter culls nothing by an item's bounds).
- (void)testTheCSSThatReachedTheLoopPaintsInTheApp {
    WRSession* session = [[WRSession alloc] initWithWidth:360 dark:NO scale:3 delegate:nil];
    XCTAssertTrue([session bootWithSource:@"<!doctype html><body style='margin:0'><div style='width:0;height:3e38px;"
                                           "background:linear-gradient(red,blue);background-size:1px 1px'></div></body>"]);
    WRTree* tree = [session tree];
    XCTAssertNotNil(tree);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block CGImageRef image = nullptr;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        image = [tree copyImageOfRect:CGRectMake(0, 0, 128, 128) scale:3 effects:nil];
        dispatch_semaphore_signal(done);
    });
    const BOOL finished = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0;
    XCTAssertTrue(finished, @"the tile did not finish");
    if (finished && image) {
        CGImageRelease(image);
    }
}

/// 1,000 Filter layers nested, each with a fill, sent as the runtime extension would: past the paint limit the decoder
/// applies again, so the tree draws without its effects, and a tile costs what an unfiltered one does. With them, each
/// level would make CoreImage filter an offscreen image of its own.
- (void)testNestedFiltersPastTheLimitPaintCheaply {
    wr::Layer root;
    root.kind = wr::Layer::Kind::Root;
    root.box = position(0, 0, 360, 400);
    wr::Layer* parent = &root;
    for (int k = 0; k < 1000; k++) {
        auto filter = std::make_unique<wr::Layer>();
        filter->kind = wr::Layer::Kind::Filter;
        filter_function blur;
        blur.radius = css_length(8, css_units_px);
        filter->filter.push_back(std::move(blur));
        filter->box = position(0, 0, 100, 100);
        filter->entries.emplace_back(fillItem(position(0, 0, 100, 100)));
        wr::Layer* raw = filter.get();
        parent->entries.emplace_back(std::move(filter));
        parent = raw;
    }
    auto tree = std::make_shared<const wr::LayerTree>(360, 400, std::move(root), web_color(255, 255, 255, 255));
    wr::ios::CoreTextRenderHost host;
    wr::TreeEncoder encoder(host);
    wr::PublishInfo info;
    info.contentWidth = 360;
    info.contentHeight = 400;
    info.drawsEffects = true;
    auto encoded = encoder.encode(tree, info);
    const auto* bytes = std::get_if<std::vector<uint8_t>>(&encoded);
    XCTAssertTrue(bytes != nullptr);
    if (!bytes) {
        return;
    }
    WRTreeDecoder* decoder = [WRTreeDecoder new];
    NSError* error = nil;
    WRDecodedPublish* decoded = [decoder decode:[NSData dataWithBytes:bytes->data() length:bytes->size()] error:&error];
    XCTAssertNotNil(decoded.tree, @"%@", error);
    XCTAssertTrue(decoded.overPaintLimit);
    XCTAssertFalse(decoded.drawsEffects);
    XCTAssertFalse(decoded.tree.drawsEffects);
    WRTree* decodedTree = decoded.tree;
    __block BOOL finished = NO;
    const CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    const uint64_t growth = footprintGrowthDuring(^{
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            CGImageRef image = [decodedTree copyImageOfRect:CGRectMake(0, 0, 128, 128) scale:3 effects:nil];
            if (image) {
                CGImageRelease(image);
            }
            dispatch_semaphore_signal(done);
        });
        finished = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0;
    });
    const double seconds = CFAbsoluteTimeGetCurrent() - start;
    NSLog(@"nested filters past the paint limit: %.0f ms, footprint growth %.1f MB", seconds * 1000, double(growth) / 1048576.0);
    XCTAssertTrue(finished, @"the tile did not finish within 2 s");
    XCTAssertLessThan(growth, uint64_t(64) << 20);
}

/// The deepest tree the decoder takes, its layers mixed to cost the painter's stack the most: 32 filters drawn with their
/// effects (the paint limit's most) and 4 Isolated layers (the codec's most), whose contents the container's callbacks
/// paint, then Groups down to 1,023 levels below the root. Painted on a 512 KB stack, it finishes.
- (void)testADepth1024TreePaintsOnASmallStack {
    wr::Layer root;
    root.kind = wr::Layer::Kind::Root;
    root.box = position(0, 0, 360, 400);
    wr::Layer* parent = &root;
    for (int k = 0; k < 1023; k++) {
        auto child = std::make_unique<wr::Layer>();
        child->box = position(0, 0, 100, 100);
        if (k < 32) {
            child->kind = wr::Layer::Kind::Filter;
            filter_function blur;
            blur.radius = css_length(2, css_units_px);
            child->filter.push_back(std::move(blur));
        } else if (k < 36) {
            child->kind = wr::Layer::Kind::Isolated;
        } else {
            child->kind = wr::Layer::Kind::Group;
            child->group.bounds = position(0, 0, 100, 100);
        }
        child->entries.emplace_back(fillItem(position(0, 0, 100, 100)));
        wr::Layer* raw = child.get();
        parent->entries.emplace_back(std::move(child));
        parent = raw;
    }
    auto tree = std::make_shared<const wr::LayerTree>(360, 400, std::move(root), web_color(255, 255, 255, 255));
    bool painted = false;
    onASmallStack([tree, &painted] {
        CGImageRef image = wr::ios::LayerTreePainter::copyImage(*tree, CGRectMake(0, 0, 128, 128), 3, nullptr, true);
        painted = image != nullptr;
        if (image) {
            CGImageRelease(image);
        }
    });
    XCTAssertTrue(painted);
}

/// Nested Groups below opacity 1, each opening a transparency layer the size of the tile: 16, the painter's cap (the
/// runtime's heavy boxes), and 32, whose deeper half paints without one. At 3x a 128 pt tile stays within 64 MB and
/// 500 ms (M3b Task 4's bound).
- (void)testNestedTransparencyAtThePaintLimitIsCheap {
    for (int depth : {16, 32}) {
        const auto [milliseconds, growth] = tileCost(nestedTransparency(depth));
        NSLog(@"nested transparency %d: %.0f ms, footprint growth %.1f MB", depth, milliseconds, double(growth) / 1048576.0);
        XCTAssertLessThan(milliseconds, 500.0, @"%d levels", depth);
        XCTAssertLessThan(growth, uint64_t(64) << 20, @"%d levels", depth);
    }
}

/// Past 16 nested transparency layers the painter opens no more: 1,000 nested groups at opacity 0.5, which the decoder
/// takes (they are not counted against the paint limit), paint a tile as cheaply as 16 do.
- (void)testNestedTransparencyPastTheCapPaintsCheaply {
    const auto [milliseconds, growth] = tileCost(nestedTransparency(1000));
    NSLog(@"nested transparency 1000: %.0f ms, footprint growth %.1f MB", milliseconds, double(growth) / 1048576.0);
    XCTAssertLessThan(milliseconds, 500.0);
    XCTAssertLessThan(growth, uint64_t(64) << 20);
}

/// The same in the app: an SVG's shapes count nothing against the runtime's paint limit, so a widget nests `<g
/// opacity>` as deep as litehtml builds (240 here), each a transparency layer, inside the SVG's own raster.
- (void)testNestedSVGOpacityInTheAppPaintsCheaply {
    NSMutableString* html = [NSMutableString stringWithString:@"<!doctype html><body style='margin:0'><svg width='360' height='600'>"];
    for (int k = 0; k < 240; k++) {
        [html appendString:@"<g opacity='.5'>"];
    }
    [html appendString:@"<rect width='300' height='500' fill='red'/>"];
    for (int k = 0; k < 240; k++) {
        [html appendString:@"</g>"];
    }
    [html appendString:@"</svg></body>"];
    WRSession* session = [[WRSession alloc] initWithWidth:360 dark:NO scale:3 delegate:nil];
    XCTAssertTrue([session bootWithSource:html]);
    WRTree* tree = [session tree];
    XCTAssertNotNil(tree);
    XCTAssertTrue(tree.drawsEffects);
    __block double milliseconds = 0;
    const uint64_t growth = footprintGrowthDuring(^{
        const CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
        CGImageRef image = [tree copyImageOfRect:CGRectMake(0, 0, 128, 128) scale:3 effects:nil];
        milliseconds = (CFAbsoluteTimeGetCurrent() - start) * 1000;
        if (image) {
            CGImageRelease(image);
        }
    });
    NSLog(@"nested svg opacity 240: %.0f ms, footprint growth %.1f MB", milliseconds, double(growth) / 1048576.0);
    XCTAssertLessThan(milliseconds, 500.0);
    XCTAssertLessThan(growth, uint64_t(64) << 20);
}

/// Inside an SVG's raster too (twidget edit 208): past the 16 layers its groups may hold, a group at opacity 0 still
/// draws nothing, and one below 1 still draws.
- (void)testAnSVGGroupPastTheLayerCapAtOpacityZeroDrawsNothing {
    for (NSString* innermost in @[@"0", @"0.5"]) {
        NSMutableString* html = [NSMutableString stringWithString:@"<!doctype html><body style='margin:0'><svg width='100' height='100'>"];
        for (int k = 0; k < 20; k++) {
            [html appendString:@"<g opacity='.99'>"];
        }
        [html appendFormat:@"<g opacity='%@'><rect width='100' height='100' fill='red'/></g>", innermost];
        for (int k = 0; k < 20; k++) {
            [html appendString:@"</g>"];
        }
        [html appendString:@"</svg></body>"];
        WRSession* session = [[WRSession alloc] initWithWidth:100 dark:NO scale:1 delegate:nil];
        XCTAssertTrue([session bootWithSource:html]);
        CGImageRef image = [[session tree] copyImageOfRect:CGRectMake(0, 0, 100, 100) scale:1 effects:nil];
        XCTAssertTrue(image != nullptr);
        if (!image) {
            continue;
        }
        const auto pixel = pixelAt(image, 50, 50);
        CGImageRelease(image);
        if ([innermost isEqualToString:@"0"]) {
            XCTAssertLessThan(pixel[2] - pixel[1], 16, @"no red at opacity 0 (red %d, green %d)", pixel[2], pixel[1]);
        } else {
            XCTAssertGreaterThan(pixel[2] - pixel[1], 64, @"red at opacity .5 (red %d, green %d)", pixel[2], pixel[1]);
        }
    }
}

/// A group at opacity 0 past the cap still draws nothing (painted without its own layer, it would show at full opacity).
- (void)testAnInvisibleGroupPastTheCapStaysInvisible {
    wr::Layer root;
    root.kind = wr::Layer::Kind::Root;
    root.box = position(0, 0, 100, 100);
    wr::Layer* parent = &root;
    for (int k = 0; k < 18; k++) {
        auto group = std::make_unique<wr::Layer>();
        group->kind = wr::Layer::Kind::Group;
        group->group.opacity = k < 17 ? 0.99f : 0;
        group->group.bounds = position(0, 0, 100, 100);
        wr::Layer* raw = group.get();
        parent->entries.emplace_back(std::move(group));
        parent = raw;
    }
    parent->entries.emplace_back(fillItem(position(0, 0, 100, 100)));
    auto tree = std::make_shared<const wr::LayerTree>(100, 100, std::move(root), web_color(255, 255, 255, 255));
    CGImageRef image = wr::ios::LayerTreePainter::copyImage(*tree, CGRectMake(0, 0, 100, 100), 1, nullptr, true);
    XCTAssertTrue(image != nullptr);
    if (!image) {
        return;
    }
    const auto pixel = pixelAt(image, 50, 50);
    CGImageRelease(image);
    XCTAssertEqual(pixel[1], 0, @"nothing was painted over the transparent background (green %d)", pixel[1]);
    XCTAssertEqual(pixel[2], 0, @"no red (%d)", pixel[2]);
}

/// An honest repeat: a 1×1 image over 10 × 1,000 points draws all 10,000 tiles, its last row included.
- (void)testAnHonestRepeatIsNotCut {
    wr::ios::CoreTextRenderHost host;
    wr::ImageItem image;
    image.layer.origin_box = position(0, 0, 1, 1);
    image.layer.clip_box = position(0, 0, 10, 1000);
    image.layer.border_box = position(0, 0, 10, 1000);
    image.layer.repeat = background_repeat_repeat;
    image.image = solidImage(host, 1, 1, 0, 0, 255);
    std::vector<wr::LayerEntry> entries;
    entries.emplace_back(item(wr::PaintItem::Kind::Image, std::move(image), position(0, 0, 10, 1000)));
    CGImageRef painted = paintWithin(treeOf(std::move(entries), 10, 1000), CGRectMake(0, 0, 10, 1000), 1, 10);
    XCTAssertTrue(painted != nullptr);
    if (!painted) {
        return;
    }
    // Read the bottom-right pixel in a known format.
    uint8_t pixel[4] = {0, 0, 0, 0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixel, 1, 1, 8, 4, space, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    const size_t width = CGImageGetWidth(painted), height = CGImageGetHeight(painted);
    // The image's top-left lands at y = 1 - height: its bottom-right pixel covers the context's only pixel.
    CGContextDrawImage(context, CGRectMake(1.0 - CGFloat(width), 0, CGFloat(width), CGFloat(height)), painted);
    CGContextRelease(context);
    CGImageRelease(painted);
    XCTAssertEqual(pixel[2], 255, @"the last tile is red");
    XCTAssertEqual(pixel[3], 255);
}

@end

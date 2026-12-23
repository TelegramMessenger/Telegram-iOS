// The layer-tree codec on iOS (M3 of the Enhanced Security extension plan): a session's publish, encoded as the runtime
// extension would send it and decoded as the app would, paints the same pixels as the session's own tree, with CoreText
// making the fonts again from their descriptions and the images made again from their pixels.
#import <XCTest/XCTest.h>

#import <WidgetRuntimeIOS/WRSession.h>

@interface WRCodecTestDelegate : NSObject <WRSessionDelegate>
@end

@implementation WRCodecTestDelegate
@end

@interface LayerTreeCodecIOSTests : XCTestCase
@end

@implementation LayerTreeCodecIOSTests

/// The client fixtures 01–05 and twenty corpus documents chosen for what they paint: text shadows and decorations,
/// right-to-left text, backdrops, filters, canvases, data: images, a list marker's image, conic and repeating
/// gradients, clip paths, SVG paths and nested shadows and filters.
- (NSArray<NSString*>*)documents {
    NSBundle* bundle = [NSBundle bundleForClass:[self class]];
    NSMutableArray<NSString*>* paths = [NSMutableArray array];
    for (NSString* name in @[@"01-weather-card", @"02-split-bill", @"03-faq-accordion", @"04-poll", @"05-countdown"]) {
        NSString* path = [bundle pathForResource:name ofType:@"html"];
        XCTAssertNotNil(path, @"%@", name);
        if (path) {
            [paths addObject:path];
        }
    }
    for (NSString* name in @[@"attacks/paint-ars", @"bot-demos/01-order", @"bot-demos/06-reaction", @"safe-area/2-cards/03-rtl-card",
                             @"htmlbubbles-ported/03-stress-test/11-fuzz", @"attacks/paint-backdrop-3", @"attacks/paint-backdrop-replay",
                             @"htmlbubbles-ported/01-design-crew/05-maya", @"showcase/travel/03-hotel-booking", @"compat/canvas-bar-chart",
                             @"compat/canvas-line-chart", @"attacks/markup-img-onerror", @"attacks/markup-img-srcset",
                             @"attacks/render-gradient-zero-period", @"htmlbubbles-ported/02-deploy-bot/01-bot-bare",
                             @"attacks/css-list-style-image", @"attacks/css-mask", @"compat/svg-line-chart", @"attacks/paint-shadow-layers",
                             @"attacks/paint-nested-filters"]) {
        NSString* path = [bundle pathForResource:[@"corpus/" stringByAppendingString:name] ofType:@"html"];
        XCTAssertNotNil(path, @"%@", name);
        if (path) {
            [paths addObject:path];
        }
    }
    return paths;
}

static NSData* pixelsOf(CGImageRef image) {
    if (!image) {
        return nil;
    }
    CFDataRef data = CGDataProviderCopyData(CGImageGetDataProvider(image));
    return CFBridgingRelease(data);
}

- (void)testDecodedTreesPaintTheSamePixels {
    NSArray<NSString*>* documents = [self documents];
    XCTAssertEqual(documents.count, 25u);
    NSUInteger compared = 0, withImages = 0;
    for (NSString* path in documents) {
        NSString* name = path.lastPathComponent;
        NSString* source = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
        XCTAssertNotNil(source, @"%@", name);
        WRCodecTestDelegate* delegate = [WRCodecTestDelegate new];
        WRSession* session = [[WRSession alloc] initWithWidth:360 dark:NO scale:3 delegate:delegate];
        [session bootWithSource:source];
        WRTree* tree = [session tree];
        if (!tree) {
            continue;   // a document stopped in its boot publishes nothing
        }
        NSError* error = nil;
        NSData* message = [session encodePublish:&error];
        XCTAssertNotNil(message, @"%@: %@", name, error);
        WRTreeDecoder* decoder = [WRTreeDecoder new];
        WRDecodedPublish* decoded = [decoder decode:message error:&error];
        XCTAssertNotNil(decoded, @"%@: %@", name, error);
        XCTAssertNotNil(decoded.tree, @"%@", name);
        XCTAssertEqualObjects(decoded.tree.dump, tree.dump, @"%@", name);
        XCTAssertTrue(CGSizeEqualToSize(decoded.tree.size, tree.size), @"%@", name);
        XCTAssertEqual(decoded.tree.canvasColor, tree.canvasColor, @"%@", name);
        XCTAssertEqual(decoded.tree.drawsEffects, tree.drawsEffects, @"%@", name);
        XCTAssertTrue(CGSizeEqualToSize(decoded.contentSize, session.contentSize), @"%@", name);
        const CGRect rect = CGRectMake(0, 0, tree.size.width, MIN(MAX(tree.size.height, 1), 600));
        CGImageRef original = [tree copyImageOfRect:rect scale:3 effects:nil];
        CGImageRef copy = [decoded.tree copyImageOfRect:rect scale:3 effects:nil];
        XCTAssertTrue(original != nil && copy != nil, @"%@", name);
        XCTAssertEqualObjects(pixelsOf(copy), pixelsOf(original), @"%@: the decoded tree paints other pixels", name);
        compared++;
        withImages += decoded.pixelBytes > 0 ? 1 : 0;
        if (original) {
            CGImageRelease(original);
        }
        if (copy) {
            CGImageRelease(copy);
        }
        // Nothing new: the next message says so, and the decoder hands back no tree.
        NSData* again = [session encodePublish:&error];
        XCTAssertNotNil(again, @"%@: %@", name, error);
        WRDecodedPublish* unchanged = [decoder decode:again error:&error];
        XCTAssertNotNil(unchanged, @"%@: %@", name, error);
        XCTAssertNil(unchanged.tree, @"%@", name);
    }
    // Nearly every document publishes at its boot, and some cross with images or canvases.
    NSLog(@"layer-tree codec: %lu documents compared, %lu with pixels", (unsigned long)compared, (unsigned long)withImages);
    XCTAssertGreaterThanOrEqual(compared, 20u);
    XCTAssertGreaterThanOrEqual(withImages, 2u);
}

/// The paint limit can stop a widget without a new publish: its tree, the one sent last, loses its effects. The next
/// message is "unchanged", and it must still say so.
- (void)testAPaintStopWithoutAPublishCrossesAsUnchangedWithoutEffects {
    WRCodecTestDelegate* delegate = [WRCodecTestDelegate new];
    WRSession* session = [[WRSession alloc] initWithWidth:360 dark:NO scale:3 delegate:delegate];
    XCTAssertTrue([session bootWithSource:@"<!doctype html><body style='margin:0'><div style='height:40px;filter:blur(2px);background:#f00'></div></body>"]);
    WRTree* tree = [session tree];
    XCTAssertNotNil(tree);
    WRTreeDecoder* decoder = [WRTreeDecoder new];
    NSError* error = nil;
    WRDecodedPublish* first = [decoder decode:[session encodePublish:&error] error:&error];
    XCTAssertNotNil(first.tree, @"%@", error);
    XCTAssertTrue(first.drawsEffects);
    [tree dropEffects];
    WRDecodedPublish* stopped = [decoder decode:[session encodePublish:&error] error:&error];
    XCTAssertNotNil(stopped, @"%@", error);
    XCTAssertNil(stopped.tree);
    XCTAssertFalse(stopped.drawsEffects);
}

- (void)testHostileBytesAreAnError {
    WRTreeDecoder* decoder = [WRTreeDecoder new];
    NSError* error = nil;
    XCTAssertNil([decoder decode:[@"WRLT not a tree" dataUsingEncoding:NSUTF8StringEncoding] error:&error]);
    XCTAssertNotNil(error);
    XCTAssertTrue(error.localizedDescription.length > 0);
}

@end

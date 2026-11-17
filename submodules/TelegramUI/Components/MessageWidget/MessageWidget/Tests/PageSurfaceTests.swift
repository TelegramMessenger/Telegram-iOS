import XCTest
@testable import MessageWidget

/// widget-sandbox bot-profile through the facade (sdk-v1 §2.17, §2.19): a page's surface, its two safe-area layers and
/// its viewport reach the widget at the boot, the surface first so neither layer is cut to a bubble's ranges; a layer
/// changed later is one waited layout task with its event; an equal value is nothing.
final class PageSurfaceTests: MessageWidgetTestCase {
    private let page = "<!doctype html><div style=\"height:100px\">text</div><script>window.events = 0;"
        + "TelegramWidget.onEvent('safeAreaChanged', () => window.events++);</script>"

    private func makePage(_ source: String? = nil) -> MessageWidgetInstance {
        let instance = self.make(source ?? self.page, context: MessageWidgetContext(surface: .profile))
        instance.safeArea = MessageWidgetSafeArea(top: 47.0, right: 0.0, bottom: 34.0, left: 0.0)
        instance.contentSafeArea = MessageWidgetContentSafeArea(top: 56.0, bottom: 64.0)
        instance.viewportHeight = 844.0
        return instance
    }

    func testAPageInstanceSeesItsSurfaceAndLayers() {
        let instance = self.makePage()
        _ = instance.layout(width: 390.0)
        XCTAssertEqual(instance.evaluateForTesting("[TelegramWidget.surface, JSON.stringify(TelegramWidget.safeAreaInset), TelegramWidget.contentSafeAreaInset.top, "
            + "getComputedStyle(document.documentElement).getPropertyValue('--tg-viewport-height').trim()].join('|')"),
            "profile|{\"top\":47,\"right\":0,\"bottom\":34,\"left\":0}|56|844px")
        instance.destroy()
    }

    /// A page's header may be taller than a bubble's 64 pt band: the context is set before the layers, so it is kept.
    func testAPageHeaderPastABubblesRangeSurvivesTheBoot() {
        let instance = self.make(self.page, context: MessageWidgetContext(surface: .profile))
        instance.contentSafeArea = MessageWidgetContentSafeArea(top: 120.0)
        _ = instance.layout(width: 390.0)
        XCTAssertEqual(instance.evaluateForTesting("TelegramWidget.contentSafeAreaInset.top"), "120")
        instance.destroy()
    }

    func testALayerChangeReachesTheWidgetOnce() {
        let instance = self.makePage()
        _ = instance.layout(width: 390.0)
        instance.safeArea = MessageWidgetSafeArea(top: 59.0, right: 0.0, bottom: 34.0, left: 0.0)
        _ = instance.layout(width: 390.0)
        XCTAssertEqual(instance.evaluateForTesting("[TelegramWidget.safeAreaInset.top, window.events].join()"), "59,1")
        let layouts = instance.queuedForTesting[.layout]?.waited ?? 0
        instance.safeArea = MessageWidgetSafeArea(top: 59.0, right: 0.0, bottom: 34.0, left: 0.0)
        _ = instance.layout(width: 390.0)
        XCTAssertEqual(instance.queuedForTesting[.layout]?.waited ?? 0, layouts)
        XCTAssertEqual(instance.evaluateForTesting("window.events"), "1")
        instance.destroy()
    }

    /// A new viewport (a rotation) reaches the page's variable as a waited layout task.
    func testAViewportChangeReachesThePage() {
        let instance = self.makePage()
        _ = instance.layout(width: 390.0)
        instance.viewportHeight = 700.0
        _ = instance.layout(width: 390.0)
        XCTAssertEqual(instance.evaluateForTesting("getComputedStyle(document.documentElement).getPropertyValue('--tg-viewport-height').trim()"), "700px")
        instance.destroy()
    }
}

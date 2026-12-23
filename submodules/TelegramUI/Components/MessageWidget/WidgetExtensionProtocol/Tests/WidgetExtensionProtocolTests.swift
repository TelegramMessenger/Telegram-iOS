import Foundation
import XCTest

import CoreGraphics
import WidgetCoreValues
import WidgetExtensionProtocol

final class WidgetExtensionProtocolTests: XCTestCase {
    private func roundTrip<T: Codable>(_ value: T) throws -> T {
        return try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }

    func testRequestsRoundTripThroughJSON() throws {
        XCTAssertEqual(try roundTrip(WidgetExtensionRequest.ping), .ping)
        let selfTest = WidgetExtensionRequest.selfTest(html: Data("<p>x</p>".utf8), width: 360)
        XCTAssertEqual(try roundTrip(selfTest), selfTest)
        XCTAssertEqual(WidgetExtensionProtocol.version, 5)
        XCTAssertEqual(WidgetExtensionProtocol.extensionPointName, "widgetRuntime")
    }

    func testAReplyRoundTrips() throws {
        let full = WidgetExtensionReply(protocolVersion: 1, pid: 42, width: 360, height: 212.5, treeDumpHash: 0xfeed_beef_dead_cafe,
                                        failure: "stopped")
        XCTAssertEqual(try roundTrip(full), full)
        let bare = WidgetExtensionReply(protocolVersion: 1, pid: 7, width: nil, height: nil, treeDumpHash: 0, failure: nil)
        XCTAssertEqual(try roundTrip(bare), bare)
    }

    private func plistRoundTrip<T: Codable>(_ value: T) throws -> T {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try PropertyListDecoder().decode(T.self, from: encoder.encode(value))
    }

    private static let theme = MessageWidgetTheme(colorScheme: .dark, params: ["bg_color": "#112233"],
                                                  button: .init(bg: "#000", radius: "8px", pressedOpacity: 0.7),
                                                  text: .init(fontSize: 17, lineHeight: 1.3, padding: "8px 12px"))
    private static let area = MessageWidgetContentSafeArea(top: 1, right: 2, bottom: 34, left: 0, cornerLeft: 0, cornerRight: 67)
    private static let state = MessageWidgetState(chatData: Data("{\"a\":1}".utf8), publicData: nil)

    /// Every task the app sends, and every request around it, crosses the extension's coder unchanged.
    func testEveryRequestRoundTripsThroughTheBinaryCoder() throws {
        let setup = WidgetCoreSetup(source: "<p>x</p>", stoppedLabel: "Stopped", maxMessageLength: 4096, locale: "en-US",
                                    storage: MessageWidgetStorage(local: [.init(key: "k", value: "v")], session: []),
                                    context: MessageWidgetContext(isCopy: true, canQuery: true, backgroundQuery: false, chatType: .supergroup,
                                                                  viewer: MessageWidgetViewer(id: 7, firstName: "A", lastName: nil, username: "a", isPremium: true),
                                                                  isPreview: false, wallet: true),
                                    startsStopped: false, scale: 3, limits: .strict, cpuLimits: .product,
                                    pinnedPageClock: WidgetPinnedClock(epochMs: 1_800_000_000_000, seed: 1))
        let page = WidgetCoreSetup(source: "<p>x</p>", stoppedLabel: "Stopped", maxMessageLength: 4096, locale: "en-US", storage: .empty,
                                   context: MessageWidgetContext(canQuery: true, backgroundQuery: true, surface: .profile),
                                   startsStopped: false, scale: 3, limits: .strict, cpuLimits: .product)
        let device = MessageWidgetSafeArea(top: 47, right: 0, bottom: 34.5, left: 0)
        let tasks: [WidgetCoreTask] = [
            .boot(WidgetCoreBoot(width: 360, maximumHeight: 600, theme: Self.theme, visible: true, reducedMotion: false, contentSafeArea: Self.area, state: Self.state)),
            .boot(WidgetCoreBoot(width: 390, maximumHeight: 4000, theme: Self.theme, visible: true, reducedMotion: false, contentSafeArea: Self.area, state: Self.state,
                                 safeArea: device, viewportHeight: 844)),
            .setSafeArea(device), .setViewportHeight(700.5),
            .setWidth(300, fill: true), .setMaximumHeight(450), .setContentSafeArea(Self.area), .setTheme(.light), .setReducedMotion(true),
            .setState(Self.state), .completeRequest(id: 9, outcome: .answered(Data("ok".utf8))), .completeRequest(id: 10, outcome: .rateLimited),
            .setVisible(false), .touch(WidgetCoreTouch(action: 0, point: CGPoint(x: 10.5, y: 20), pointer: 3, primary: true, mouse: false, button: 0)),
            .frame(time: 1234.5), .wake(key: "wake", token: 4), .exportSelection(visibleHeight: 200), .draw(request: 2), .evaluate("1+1"),
        ]
        var requests: [WidgetExtensionRequest] = [.ping, .open(widget: 1, setup: setup), .open(widget: 2, setup: page), .wake(widget: 1, wake: 77), .close(widget: 1),
                                                  .documentElementAttribute(widget: 1, name: "data-x"), .stressStats(widget: 1)]
        requests += tasks.map { .task(widget: 1, task: $0) }
        for request in requests {
            XCTAssertEqual(try plistRoundTrip(request), request)
        }
    }

    /// A task's answer: its report with every bridge call, its selection, its press, its publish, commits and wakes.
    func testATaskReplyRoundTripsThroughTheBinaryCoder() throws {
        let calls: [MessageWidgetBridgeCall] = [
            .openLink("https://example.com"), .openTelegramLink("https://t.me/x"), .haptic(kind: "impact", value: "light"),
            .haptic(kind: "selection", value: nil), .request(id: 3, data: Data("q".utf8), wallet: true),
            .wallet(id: 4, call: .sendTransaction(json: "{}", data: Data("d".utf8))), .wallet(id: 5, call: .signData(json: "{\"t\":1}", data: Data())),
            .copyText("hi"), .watchPublicData(true),
        ]
        let run = MessageWidgetSelectableText.Run(start: 0, length: 2, box: CGRect(x: 1, y: 2, width: 30, height: 14), carets: [1, 8, 15],
                                                  transform: CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0), node: 99, nodeOffset: 0)
        let snapshot = WidgetSnapshot(sequence: 5, kind: .touch, width: 360, size: CGSize(width: 360, height: 200), resizeAnchor: .bottom, frame: nil,
                                      needsDraw: true, drawRequest: 0, state: .frozen("CPU limit exceeded"), bridgeCalls: calls, wantsFrame: true,
                                      lastError: "TypeError", diagnostics: [(kind: "uncaught-exception", detail: "TypeError")], bootCpuMilliseconds: 1.5,
                                      cpuMilliseconds: 3.25, selectableText: MessageWidgetSelectableText(text: "hi", runs: [run]), exportsSelection: true,
                                      press: MessageWidgetPress(claim: .horizontal, takesTaps: true, hold: true), evaluation: "2")
        let reply = WidgetTaskReply(report: WidgetCoreReport(snapshot), publish: Data([0x57, 0x52, 0x4c, 0x54]),
                                    commits: [MessageWidgetStorageCommit(area: .local, entries: [.init(key: "k", value: "v")])],
                                    wakes: [WidgetPendingWake(id: 3, key: "wake", at: 1234.5)])
        let full = WidgetExtensionReply(protocolVersion: 2, pid: 9, task: reply, attribute: "x",
                                        stats: MessageWidgetStressStats(stepMilliseconds: 1, drawMilliseconds: 2, flushMilliseconds: 3, frameTasks: 4, drawTasks: 5,
                                                                        totalOps: 6, maxBatchOps: 7, layoutQueries: 8, heapBytes: 9, nodes: 10, jsMilliseconds: 11,
                                                                        queryMilliseconds: 12, largestStepMilliseconds: 13, throttledSteps: 14))
        XCTAssertEqual(try plistRoundTrip(full), full)
        XCTAssertEqual(WidgetCoreReport(snapshot).diagnostics, [WidgetDiagnostic(kind: "uncaught-exception", detail: "TypeError")])
    }
}

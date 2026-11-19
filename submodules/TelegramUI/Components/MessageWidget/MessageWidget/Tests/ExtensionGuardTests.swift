import CoreGraphics
import Foundation
import XCTest
@testable import MessageWidget
import WidgetExtensionProtocol
import WidgetRuntimeExtensionLib

/// M5's exit criterion: a forging runtime extension (the in-memory channel, its replies rewritten) is refused on every
/// check the app runs again, and what an honest widget does still passes.
final class ExtensionGuardTests: XCTestCase {
    private var now = 1000.0
    /// Calls the forging extension adds to the reply of the next task sent.
    private var inject: [MessageWidgetBridgeCall] = []
    private var injectCommits: [MessageWidgetStorageCommit] = []
    private var injectSelection: MessageWidgetSelectableText?
    private var injectDiagnostics = 0
    /// Seconds the forging extension takes over the next task (the clock moves while it runs).
    private var taskDuration = 0.0
    private var lastChannel: InMemoryWidgetExtensionChannel?

    override func setUp() {
        MessageWidgetExtensionSupervisor.shared.resetForTesting()
        super.setUp()
        self.now = 1000.0
        MessageWidgetCore.mediaTimeForTesting = { [unowned self] in self.now }
    }

    override func tearDown() {
        MessageWidgetCore.mediaTimeForTesting = nil
        super.tearDown()
    }

    private func transport(_ context: MessageWidgetContext = MessageWidgetContext(canQuery: true)) -> ExtensionWidgetCoreTransport {
        let channel = InMemoryWidgetExtensionChannel()
        channel.rewrite = { [unowned self] _, result in
            // Every reply that answers a task (a `.task` or a `.wake`).
            guard case var .success(reply) = result, var task = reply.task else {
                return result
            }
            task.report.bridgeCalls += self.inject
            task.commits += self.injectCommits
            if let selection = self.injectSelection {
                task.report.selectableText = selection
            }
            task.report.diagnostics += (0 ..< self.injectDiagnostics).map { WidgetDiagnostic(kind: "forged", detail: "\($0)") }
            self.inject = []
            self.injectCommits = []
            self.injectSelection = nil
            self.injectDiagnostics = 0
            self.now += self.taskDuration
            self.taskDuration = 0.0
            reply.task = task
            return .success(reply)
        }
        let setup = WidgetCoreSetup(source: "<p style='margin:0;height:100px'>x</p>", stoppedLabel: "Stopped", maxMessageLength: 4096, locale: "en-US",
                                    storage: .empty, context: context, startsStopped: false, scale: 2.0, limits: .strict, cpuLimits: .product)
        self.lastChannel = channel
        let transport = ExtensionWidgetCoreTransport(setup: setup, channel: channel, timers: ManualWakeScheduler())
        _ = transport.execute(.boot(WidgetCoreBoot(width: 360, maximumHeight: 600, theme: .light, visible: true, reducedMotion: false,
                                                   contentSafeArea: MessageWidgetContentSafeArea(), state: .empty)))
        return transport
    }

    private func touch(_ action: Int32, pointer: Int32 = 1, mouse: Bool = false) -> WidgetCoreTask {
        return .touch(WidgetCoreTouch(action: action, point: CGPoint(x: 20, y: 20), pointer: pointer, primary: pointer == 1, mouse: mouse, button: 0))
    }

    private func refusals(_ snapshot: WidgetSnapshot) -> [String] {
        return snapshot.diagnostics.filter { $0.kind == "extension-refused" }.map(\.detail)
    }

    private let link = MessageWidgetBridgeCall.openLink("https://example.com/a")

    func testALinkWithoutAPressIsRefused() {
        let t = self.transport()
        self.inject = [self.link]
        let snapshot = t.execute(.frame(time: 1))
        XCTAssertTrue(snapshot.bridgeCalls.isEmpty)
        XCTAssertEqual(self.refusals(snapshot), ["openLink: no press"])
    }

    func testOneLinkPerPress() {
        let t = self.transport()
        _ = t.execute(self.touch(0))
        self.inject = [self.link, self.link]
        let up = t.execute(self.touch(2))
        XCTAssertEqual(up.bridgeCalls, [self.link])
        XCTAssertEqual(self.refusals(up), ["openLink: no press"])
    }

    func testAFingersDownCarriesNoActivationAndAMousesDoes() {
        let t = self.transport()
        self.inject = [self.link]
        XCTAssertTrue(t.execute(self.touch(0)).bridgeCalls.isEmpty, "a finger's down")
        _ = t.execute(self.touch(2))
        self.inject = [self.link]
        XCTAssertEqual(t.execute(self.touch(0, pointer: 2, mouse: true)).bridgeCalls, [self.link], "a mouse's down")
    }

    func testABadURLIsRefusedEvenOnAPress() {
        let t = self.transport()
        _ = t.execute(self.touch(0))
        self.inject = [.openLink("http://example.com"), .openTelegramLink("https://example.com"), .openLink(String(repeating: "a", count: 5000))]
        let up = t.execute(self.touch(2))
        XCTAssertTrue(up.bridgeCalls.isEmpty)
        XCTAssertEqual(self.refusals(up), ["openLink: the URL", "openTelegramLink: the URL", "openLink: the URL"])
    }

    func testCopyTextNeedsAPressAndAShape() {
        let t = self.transport()
        self.inject = [.copyText("hi")]
        XCTAssertEqual(self.refusals(t.execute(.frame(time: 1))), ["copyText: no press"])
        _ = t.execute(self.touch(0))
        self.inject = [.copyText(""), .copyText("hi")]
        let up = t.execute(self.touch(2))
        XCTAssertEqual(up.bridgeCalls, [.copyText("hi")])
        XCTAssertEqual(self.refusals(up), ["copyText: the text"])
    }

    /// The click's events dispatch in a later wake when the press's drain was cut: its call still has the press.
    func testALateClicksCallPasses() {
        let t = self.transport()
        _ = t.execute(self.touch(0))
        _ = t.execute(self.touch(2))
        self.now += 0.5
        self.inject = [self.link]
        XCTAssertEqual(t.execute(.wake(key: "wake", token: 1)).bridgeCalls, [self.link])
        self.now += 11.0
        self.inject = [self.link]
        XCTAssertEqual(self.refusals(t.execute(.wake(key: "wake", token: 2))), ["openLink: no press"], "an activation lasts 10 s")
    }

    func testTwoFingersOneCallEach() {
        let t = self.transport()
        _ = t.execute(self.touch(0, pointer: 1))
        _ = t.execute(self.touch(0, pointer: 2))
        _ = t.execute(self.touch(2, pointer: 1))
        self.inject = [self.link]
        let second = t.execute(self.touch(2, pointer: 2))
        self.inject = [self.link]
        let third = t.execute(.frame(time: 2))
        XCTAssertEqual(second.bridgeCalls, [self.link])
        XCTAssertEqual(third.bridgeCalls, [self.link], "the first finger's activation")
        self.inject = [self.link]
        XCTAssertEqual(self.refusals(t.execute(.frame(time: 3))), ["openLink: no press"])
    }

    func testRequests() {
        let request = MessageWidgetBridgeCall.request(id: 1, data: Data("ping".utf8), wallet: false)
        // No press, no background_query.
        let t = self.transport()
        self.inject = [request]
        XCTAssertEqual(self.refusals(t.execute(.frame(time: 1))), ["request: not allowed now"])
        // 65 bytes of data, on a press.
        _ = t.execute(self.touch(0))
        self.inject = [.request(id: 2, data: Data(repeating: 0x61, count: 65), wallet: false)]
        XCTAssertEqual(self.refusals(t.execute(self.touch(2))), ["request: the data"])
        // Without can_query, even on a press.
        let disabled = self.transport(MessageWidgetContext(canQuery: false))
        _ = disabled.execute(self.touch(0))
        self.inject = [request]
        XCTAssertEqual(self.refusals(disabled.execute(self.touch(2))), ["request: not allowed now"])
    }

    /// background_query: one at appearance, then one per 5 s while visible, one in flight at a time.
    func testBackgroundRequests() {
        let request = MessageWidgetBridgeCall.request(id: 1, data: Data("ping".utf8), wallet: false)
        let t = self.transport(MessageWidgetContext(canQuery: true, backgroundQuery: true))
        self.inject = [request]
        XCTAssertEqual(t.execute(.frame(time: 1)).bridgeCalls, [request])
        self.inject = [request]
        XCTAssertEqual(self.refusals(t.execute(.frame(time: 2))), ["request: not allowed now"], "one in flight")
        _ = t.execute(.completeRequest(id: 1, outcome: .answered(nil)))
        self.now += 1.0
        self.inject = [request]
        XCTAssertEqual(self.refusals(t.execute(.frame(time: 3))), ["request: not allowed now"], "5 s apart")
        self.now += 4.5
        self.inject = [request]
        XCTAssertEqual(t.execute(.frame(time: 4)).bridgeCalls, [request])
        _ = t.execute(.completeRequest(id: 1, outcome: .answered(nil)))
        // Hidden: never; shown again: at once.
        _ = t.execute(.setVisible(false))
        self.inject = [request]
        XCTAssertEqual(self.refusals(t.execute(.frame(time: 5))), ["request: not allowed now"])
        self.inject = [request]
        XCTAssertEqual(t.execute(.setVisible(true)).bridgeCalls, [request], "the held request, at appearance")
    }

    func testWalletCalls() {
        let tx = "{\"messages\":[{\"address\":\"EQCD39VS5jcptHL8vMjEXrzGaRcCVYto7HUn4bpAOg8xqB2N\",\"amount\":\"1\"}]}"
        let raw = "{\"messages\":[{\"address\":\"0:83dfd552e63729b472fcbcc8c45ebcc6691702558b68ec7527e1ba403a0f31a8\",\"amount\":\"1\"}]}"
        let t = self.transport(MessageWidgetContext(canQuery: true, wallet: true))
        _ = t.execute(self.touch(0))
        self.inject = [.wallet(id: 1, call: .sendTransaction(json: raw, data: Data("pay".utf8)))]
        XCTAssertEqual(self.refusals(t.execute(self.touch(2))), ["wallet: the call"])
        // A press's request, answered: one wallet call within 10 s without a press.
        _ = t.execute(self.touch(0))
        self.inject = [.request(id: 2, data: Data("card".utf8), wallet: true)]
        XCTAssertEqual(t.execute(self.touch(2)).bridgeCalls.count, 1)
        _ = t.execute(.completeRequest(id: 2, outcome: .answered(Data())))
        self.now += 5.0
        let call = MessageWidgetBridgeCall.wallet(id: 3, call: .sendTransaction(json: tx, data: Data("pay".utf8)))
        self.inject = [call]
        XCTAssertEqual(t.execute(.wake(key: "wake", token: 1)).bridgeCalls, [call])
        _ = t.execute(.completeRequest(id: 3, outcome: .answered(Data())))
        self.now += 12.0
        self.inject = [call]
        XCTAssertEqual(self.refusals(t.execute(.wake(key: "wake", token: 2))), ["wallet: not allowed now"], "the grant lasts 10 s")
        // No wallet for this user: never.
        let none = self.transport(MessageWidgetContext(canQuery: true, wallet: false))
        _ = none.execute(self.touch(0))
        self.inject = [call]
        XCTAssertEqual(self.refusals(none.execute(self.touch(2))), ["wallet: not allowed now"])
    }

    func testHaptics() {
        let t = self.transport()
        self.inject = [.haptic(kind: "impact", value: "enormous"), .haptic(kind: "impact", value: "light")]
        let snapshot = t.execute(.frame(time: 1))
        XCTAssertEqual(snapshot.bridgeCalls, [.haptic(kind: "impact", value: "light")])
        XCTAssertEqual(self.refusals(snapshot), ["haptic"])
        _ = t.execute(.setVisible(false))
        self.inject = [.haptic(kind: "selection", value: nil)]
        XCTAssertEqual(self.refusals(t.execute(.frame(time: 2))), ["haptic"], "hidden")
    }

    func testAPreviewPassesNoCall() {
        let t = self.transport(MessageWidgetContext(canQuery: true, isPreview: true))
        _ = t.execute(self.touch(0))
        self.inject = [self.link, .watchPublicData(true)]
        let up = t.execute(self.touch(2))
        XCTAssertTrue(up.bridgeCalls.isEmpty)
        XCTAssertEqual(self.refusals(up).count, 2)
    }

    func testAStorageCommitPastTheQuotaIsRefused() {
        let t = self.transport()
        var commits: [MessageWidgetStorageCommit] = []
        t.commitSink.callback = { commits.append($0) }
        let fine = MessageWidgetStorageCommit(area: .local, entries: [MessageWidgetStorage.Entry(key: "k", value: "v")])
        let big = MessageWidgetStorageCommit(area: .session, entries: [MessageWidgetStorage.Entry(key: "k", value: String(repeating: "v", count: 5000))])
        self.injectCommits = [fine, big]
        let snapshot = t.execute(.frame(time: 1))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(commits, [fine])
        XCTAssertEqual(self.refusals(snapshot), ["storage: the session area"])
    }

    func testAMalformedSelectionIsDropped() {
        let t = self.transport()
        let run = MessageWidgetSelectableText.Run(start: 0, length: 4, box: CGRect(x: 0, y: 0, width: 10, height: 10), carets: [0, 1],
                                                  transform: .identity, node: 1, nodeOffset: 0)
        self.injectSelection = MessageWidgetSelectableText(text: "abcd", runs: [run])
        let snapshot = t.execute(.exportSelection(visibleHeight: 100))
        XCTAssertNil(snapshot.selectableText)
        XCTAssertEqual(self.refusals(snapshot), ["selection: its runs"])
        let outside = MessageWidgetSelectableText.Run(start: 3, length: 4, box: .zero, carets: [0, 1, 2, 3, 4], transform: .identity, node: 1, nodeOffset: 0)
        self.injectSelection = MessageWidgetSelectableText(text: "abcd", runs: [outside])
        XCTAssertNil(t.execute(.exportSelection(visibleHeight: 100)).selectableText)
    }

    func testADiagnosticsFloodIsCut() {
        let t = self.transport()
        self.injectDiagnostics = 600
        let snapshot = t.execute(.frame(time: 1))
        XCTAssertEqual(snapshot.diagnostics.filter { $0.kind == "forged" }.count, WidgetCallGuard.maximumDiagnostics)
        XCTAssertEqual(self.refusals(snapshot), ["diagnostics: past 500"])
    }

    // MARK: M5's review

    /// I1: a refused request is answered to the extension (failed), so the widget's own request gate frees.
    func testARefusedRequestIsAnswered() {
        let t = self.transport()
        self.inject = [.request(id: 7, data: Data("ping".utf8), wallet: false)]
        _ = t.execute(.frame(time: 1))
        self.inject = [.wallet(id: 8, call: .signData(json: "{\"type\":\"nonsense\"}", data: Data("x".utf8)))]
        _ = t.execute(.frame(time: 2))
        let answers = (self.lastChannel?.requests ?? []).compactMap { request -> String? in
            if case let .task(_, .completeRequest(id, outcome)) = request {
                return "\(id):\(outcome)"
            }
            return nil
        }
        XCTAssertEqual(answers, ["7:failed", "8:rejected"])
    }

    /// I2a: a call is timed when its task was sent, as the runtime times it, not when a slow reply arrives.
    func testABackgroundRequestIsTimedAtItsTasksStart() {
        let request = MessageWidgetBridgeCall.request(id: 1, data: Data("ping".utf8), wallet: false)
        let t = self.transport(MessageWidgetContext(canQuery: true, backgroundQuery: true))
        self.inject = [request]
        self.taskDuration = 1.0
        XCTAssertEqual(t.execute(.frame(time: 1)).bridgeCalls, [request], "made at 1000, the reply at 1001")
        _ = t.execute(.completeRequest(id: 1, outcome: .answered(nil)))
        self.now = 1005.0
        self.inject = [request]
        XCTAssertEqual(t.execute(.frame(time: 2)).bridgeCalls, [request], "5 s after the first was made")
    }

    /// I2b: the runtime hides the widget in a task of its own after what it had queued: the hide's reply may still
    /// carry a visible widget's background request or haptic.
    func testAHidesReplyStillCarriesAVisibleWidgetsCalls() {
        let request = MessageWidgetBridgeCall.request(id: 1, data: Data("ping".utf8), wallet: false)
        let t = self.transport(MessageWidgetContext(canQuery: true, backgroundQuery: true))
        self.inject = [request, .haptic(kind: "selection", value: nil)]
        XCTAssertEqual(t.execute(.setVisible(false)).bridgeCalls.count, 2)
        _ = t.execute(.completeRequest(id: 1, outcome: .answered(nil)))
        self.now += 6.0
        self.inject = [request]
        XCTAssertEqual(self.refusals(t.execute(.frame(time: 2))), ["request: not allowed now"], "hidden from then on")
    }

    /// I2c: a background request in a press's reply leaves the press to the call that needs it.
    func testABackgroundRequestLeavesThePressToALink() {
        let request = MessageWidgetBridgeCall.request(id: 1, data: Data("ping".utf8), wallet: false)
        let t = self.transport(MessageWidgetContext(canQuery: true, backgroundQuery: true))
        _ = t.execute(self.touch(0))
        self.inject = [request, self.link]
        XCTAssertEqual(t.execute(self.touch(2)).bridgeCalls, [request, self.link])
    }

    /// I3: a NUL in a string is checked whole, never as its prefix.
    func testANulDoesNotShortenAString() {
        let t = self.transport()
        _ = t.execute(self.touch(0))
        self.inject = [.copyText("hi\u{0}" + String(repeating: "x", count: 300))]
        XCTAssertEqual(self.refusals(t.execute(self.touch(2))), ["copyText: the text"])
        _ = t.execute(self.touch(0))
        self.inject = [.openTelegramLink("https://t.me\u{0}@evil.example/x")]
        XCTAssertEqual(self.refusals(t.execute(self.touch(2))), ["openTelegramLink: the URL"])
        self.injectCommits = [MessageWidgetStorageCommit(area: .local, entries: [MessageWidgetStorage.Entry(key: "k", value: "\u{0}" + String(repeating: "v", count: 5000))])]
        XCTAssertEqual(self.refusals(t.execute(.frame(time: 1))), ["storage: the local area"])
    }

    /// I4: an area with a key twice is not one the runtime makes, and its bytes are all counted.
    func testRepeatedStorageKeysAreRefused() {
        let t = self.transport()
        let value = String(repeating: "v", count: 3000)
        self.injectCommits = [MessageWidgetStorageCommit(area: .local, entries: [MessageWidgetStorage.Entry(key: "k", value: value), MessageWidgetStorage.Entry(key: "k", value: value)])]
        XCTAssertEqual(self.refusals(t.execute(.frame(time: 1))), ["storage: the local area"])
    }

    /// I5: a selection's node offsets and transforms are bounded and finite, so nothing that indexes or draws it traps.
    func testASelectionsOffsetsAndTransformsAreChecked() {
        let t = self.transport()
        let huge = MessageWidgetSelectableText.Run(start: 0, length: 1, box: CGRect(x: 0, y: 0, width: 5, height: 5), carets: [0, 5], transform: .identity, node: 1, nodeOffset: Int.max)
        self.injectSelection = MessageWidgetSelectableText(text: "a", runs: [huge])
        XCTAssertNil(t.execute(.exportSelection(visibleHeight: 100)).selectableText)
        let nan = MessageWidgetSelectableText.Run(start: 0, length: 1, box: CGRect(x: 0, y: 0, width: 5, height: 5), carets: [0, 5],
                                                  transform: CGAffineTransform(a: .nan, b: 0, c: 0, d: 1, tx: 0, ty: 0), node: 1, nodeOffset: 0)
        self.injectSelection = MessageWidgetSelectableText(text: "a", runs: [nan])
        XCTAssertNil(t.execute(.exportSelection(visibleHeight: 100)).selectableText)
        // Finite, but past what any document holds: their sums and products overflow to infinity and NaN.
        let big: CGFloat = 1e300
        let runs: [MessageWidgetSelectableText.Run] = [
            .init(start: 0, length: 1, box: CGRect(x: 0, y: 0, width: 5, height: 5), carets: [0, big], transform: .identity, node: 1, nodeOffset: 0),
            .init(start: 0, length: 1, box: CGRect(x: -big, y: 0, width: big, height: 5), carets: [0, 5], transform: .identity, node: 1, nodeOffset: 0),
            .init(start: 0, length: 1, box: CGRect(x: 0, y: 0, width: 5, height: 5), carets: [0, 5], transform: CGAffineTransform(a: big, b: 0, c: 0, d: 1, tx: 0, ty: 0), node: 1, nodeOffset: 0),
            .init(start: 0, length: 1, box: CGRect(x: 0, y: 0, width: 5, height: 5), carets: [0, 5], transform: CGAffineTransform(translationX: 0, y: big), node: 1, nodeOffset: 0),
        ]
        for run in runs {
            self.injectSelection = MessageWidgetSelectableText(text: "a", runs: [run])
            XCTAssertNil(t.execute(.exportSelection(visibleHeight: 100)).selectableText, "\(run)")
        }
        // An honest run, for contrast, passes.
        let honest = MessageWidgetSelectableText.Run(start: 0, length: 1, box: CGRect(x: 10, y: 20, width: 5, height: 14), carets: [0, 5],
                                                     transform: CGAffineTransform(a: 0.5, b: 0.2, c: -0.2, d: 0.5, tx: 30, ty: 40), node: 1, nodeOffset: 3)
        self.injectSelection = MessageWidgetSelectableText(text: "a", runs: [honest])
        XCTAssertNotNil(t.execute(.exportSelection(visibleHeight: 100)).selectableText)
    }

    /// I6: a wallet call's label for the bot has the request data's shape.
    func testAWalletCallsLabelIsChecked() {
        let tx = "{\"messages\":[{\"address\":\"EQCD39VS5jcptHL8vMjEXrzGaRcCVYto7HUn4bpAOg8xqB2N\",\"amount\":\"1\"}]}"
        let t = self.transport(MessageWidgetContext(canQuery: true, wallet: true))
        _ = t.execute(self.touch(0))
        self.inject = [.wallet(id: 1, call: .sendTransaction(json: tx, data: Data(repeating: 0x61, count: 65)))]
        XCTAssertEqual(self.refusals(t.execute(self.touch(2))), ["wallet: the call"])
    }

    /// The review's M1: an honest diagnostic (up to 4,000 bytes a part) is kept whole; a longer one is cut by UTF-16 units,
    /// combining marks included.
    func testDiagnosticsAreCutByUnitsAboveTheRuntimesOwn() {
        let t = self.transport()
        let honest = String(repeating: "e", count: 4000)
        let combining = "a" + String(repeating: "\u{301}", count: 20_000)
        let snapshot: WidgetSnapshot = {
            let channel = self.lastChannel!
            let previous = channel.rewrite
            channel.rewrite = { request, result in
                guard case var .success(reply) = previous?(request, result) ?? result, var task = reply.task else {
                    return result
                }
                task.report.diagnostics += [WidgetDiagnostic(kind: "uncaught-exception", detail: honest), WidgetDiagnostic(kind: "forged", detail: combining)]
                reply.task = task
                return .success(reply)
            }
            return t.execute(.frame(time: 1))
        }()
        XCTAssertTrue(snapshot.diagnostics.contains { $0.kind == "uncaught-exception" && $0.detail == honest })
        let forged = snapshot.diagnostics.first { $0.kind == "forged" }?.detail ?? ""
        XCTAssertLessThanOrEqual(forged.utf16.count, WidgetCallGuard.maximumDetailUnits)
    }
}

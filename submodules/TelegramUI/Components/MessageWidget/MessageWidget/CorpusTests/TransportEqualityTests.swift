import CoreGraphics
import Foundation
import XCTest
@testable import MessageWidget
import WidgetExtensionProtocol
import WidgetRuntimeExtensionLib

/// The extension transport's equality gate (M4's exit criterion): every corpus document, run by one script through the
/// in-process transport and through the extension's (the in-memory channel, every message across the binary coder),
/// gives the same snapshots, the same layer trees, the same tiles and the same wakes. Both run in step on one virtual
/// clock: the core's media time, the page clock (pinned) and a CPU clock that advances per read. The trees must be equal
/// at every step (to the dump's precision, `%g`). Pixels: a tile the two transports drew differently is painted again,
/// serially, from each side's renderer, and those must be equal: a draw paints its tiles in parallel, and a tile so drawn
/// was seen to differ from the same tree painted serially (cause open: the tiles share process-wide caches). A second
/// in-process run is the control: the gate prints the draws two in-process runs paint differently, and the control's
/// tree line beside a difference.
final class TransportEqualityTests: XCTestCase {
    private static let clock = WidgetPinnedClock(epochMs: 1_800_000_000_000, seed: 7)
    /// Every gate open, so honest requests and wallet calls (14 corpus documents make them) cross the app's guard.
    private static let context = MessageWidgetContext(canQuery: true, backgroundQuery: true, chatType: .private, viewer: MessageWidgetViewer(id: 1), wallet: true)
    /// The bot's profile page after Start (widget-sandbox bot-profile): the same flags, no chat type, the profile surface.
    private static let pageContext = MessageWidgetContext(canQuery: true, backgroundQuery: true, viewer: MessageWidgetViewer(id: 1), wallet: true, surface: .profile)
    private var now = 1000.0

    override func setUpWithError() throws {
        try super.setUpWithError()
        // The extension always runs QuickJS (D3): the transports compare equal on one engine, so the app's runs QuickJS
        // here too, whatever the app's default.
        try XCTSkipIf(CorpusTests.engineOverride == .jsc, "the extension runs QuickJS")
        MessageWidgetEngine.debugOverride = .quickJS
    }

    override func setUp() {
        super.setUp()
        self.now = 1000.0
        MessageWidgetCore.mediaTimeForTesting = { [unowned self] in self.now }
        // Deterministic, and each session's own (nothing another session or thread reads moves it): each read is 0.25 ms,
        // so a runaway still meets its slice.
        MessageWidgetCore.cpuClockFactoryForTesting = {
            let lock = NSLock()
            var cpu = 0.0
            return (cpu: {
                lock.lock()
                defer { lock.unlock() }
                cpu += 0.25
                return cpu
            }, wall: {
                lock.lock()
                defer { lock.unlock() }
                return cpu
            })
        }
    }

    override func tearDown() {
        MessageWidgetCore.mediaTimeForTesting = nil
        MessageWidgetCore.cpuClockFactoryForTesting = nil
        MessageWidgetEngine.debugOverride = .server
        super.tearDown()
    }

    private struct Tally {
        var documents = 0
        var tasks = 0
        var draws = 0
        var tiles = 0
        var wakes = 0
        /// Bridge calls the in-process transport's snapshots carried (each compared with the extension's, which the app's
        /// guard filtered), and what the guard refused on the extension path.
        var calls = 0
        var refusals = 0
        var unstableDraws: [String] = []
        /// Tiles that differed as drawn and are equal painted again serially from each side's tree.
        var parallelPaint = 0
        var requests = 0
        var commits = 0
        var differences: [String] = []
    }

    /// One document through both transports.
    private final class Pair {
        let name: String
        var localCommits: [MessageWidgetStorageCommit] = []
        var remoteCommits: [MessageWidgetStorageCommit] = []
        let local: InProcessWidgetCoreTransport
        let remote: ExtensionWidgetCoreTransport
        let localWakes = ManualWakeScheduler()
        let remoteWakes = ManualWakeScheduler()
        let control: InProcessWidgetCoreTransport
        let controlWakes = ManualWakeScheduler()
        var controlDue: [(key: String, token: Int)] = []
        var localDue: [(key: String, token: Int)] = []
        var remoteDue: [(key: String, token: Int)] = []

        init(name: String, setup: WidgetCoreSetup, channel: WidgetExtensionChannel) {
            self.name = name
            self.local = InProcessWidgetCoreTransport(setup: setup, timers: self.localWakes)
            self.remote = ExtensionWidgetCoreTransport(setup: setup, channel: channel, timers: self.remoteWakes)
            self.control = InProcessWidgetCoreTransport(setup: setup, timers: self.controlWakes)
            self.control.onWakeDue = { [unowned self] key, token in self.controlDue.append((key, token)) }
            self.local.onWakeDue = { [unowned self] key, token in self.localDue.append((key, token)) }
            self.remote.onWakeDue = { [unowned self] key, token in self.remoteDue.append((key, token)) }
            self.local.commitSink.callback = { [unowned self] commit in self.localCommits.append(commit) }
            self.remote.commitSink.callback = { [unowned self] commit in self.remoteCommits.append(commit) }
        }
    }

    private func setup(_ source: String, page: Bool = false) -> WidgetCoreSetup {
        return WidgetCoreSetup(source: source, stoppedLabel: "Stopped", maxMessageLength: 4096, locale: "en-US", storage: .empty, context: page ? TransportEqualityTests.pageContext : TransportEqualityTests.context,
                               startsStopped: false, scale: 2.0, limits: .strict, cpuLimits: .product, pinnedPageClock: TransportEqualityTests.clock)
    }

    /// A colour by its space and components (CGColor's description holds its address).
    private func color(_ color: CGColor?) -> String {
        guard let color else {
            return "none"
        }
        return "\(color.colorSpace?.name.map { $0 as String } ?? "?") \(color.components ?? [])"
    }

    private func pixels(_ image: CGImage?) -> Data? {
        guard let image, let data = image.dataProvider?.data else {
            return nil
        }
        return data as Data
    }

    /// Every field of the two snapshots but the CPU milliseconds; the frames tile by tile.
    private func compare(_ a: WidgetSnapshot, _ b: WidgetSnapshot, _ control: WidgetSnapshot?, _ pair: Pair, _ step: String, _ tally: inout Tally) {
        var fields: [String] = []
        func check<T: Equatable>(_ name: String, _ x: T, _ y: T) {
            if x != y {
                fields.append("\(name): \(x) vs \(y)")
            }
        }
        check("sequence", a.sequence, b.sequence)
        check("kind", a.kind, b.kind)
        check("width", a.width, b.width)
        check("size", a.size, b.size)
        check("resizeAnchor", a.resizeAnchor, b.resizeAnchor)
        check("needsDraw", a.needsDraw, b.needsDraw)
        check("drawRequest", a.drawRequest, b.drawRequest)
        // The extension holds a widget to its share of the process's memory (`WRLimitPolicyExtension`): the same canvas stop,
        // with the share as its max, is the same outcome.
        func shared(_ state: WidgetSnapshot.State) -> WidgetSnapshot.State {
            guard case let .frozen(reason) = state, reason.hasPrefix("Canvas limit exceeded:") else {
                return state
            }
            return .frozen(reason.replacingOccurrences(of: #"\(max [0-9]+\)"#, with: "(max)", options: .regularExpression))
        }
        check("state", shared(a.state), shared(b.state))
        check("bridgeCalls", a.bridgeCalls, b.bridgeCalls)
        check("wantsFrame", a.wantsFrame, b.wantsFrame)
        check("lastError", a.lastError, b.lastError)
        check("diagnostics", a.diagnostics.map { "\($0.kind): \($0.detail)" }, b.diagnostics.map { "\($0.kind): \($0.detail)" })
        check("selectableText", a.selectableText, b.selectableText)
        check("exportsSelection", a.exportsSelection, b.exportsSelection)
        check("press", a.press, b.press)
        check("evaluation", a.evaluation, b.evaluation)
        check("frame", a.frame == nil, b.frame == nil)
        if let fa = a.frame, let fb = b.frame {
            check("tiles", Set(fa.tiles.keys), Set(fb.tiles.keys))
            check("frame size", fa.size, fb.size)
            check("canvas colour", self.color(fa.canvasColor), self.color(fb.canvasColor))
            check("canvas top", fa.canvasTop, fb.canvasTop)
            check("bottom colours", [self.color(fa.bottomLeftColor), self.color(fa.bottomRightColor)], [self.color(fb.bottomLeftColor), self.color(fb.bottomRightColor)])
            func same(_ x: WidgetFrame?, _ y: WidgetFrame) -> Bool {
                guard let x else {
                    return false
                }
                return y.tiles.allSatisfy { self.pixels(x.tiles[$0.key]) == self.pixels($0.value) }
            }
            let inProcessAgree = same(control?.frame, fa)
            if !inProcessAgree {
                tally.unstableDraws.append("\(pair.name) \(step)")
            }
            for (key, tile) in fa.tiles where self.pixels(fb.tiles[key]) != self.pixels(tile) {
                // The same tree painted again, serially, on each side.
                let rect = WidgetFrame.rect(forKey: key, size: fa.size)
                let local = pair.local.core.renderer?.image(rect: rect, scale: fa.scale)
                let remote = pair.remote.rendererForTesting?.image(rect: rect, scale: fb.scale)
                if local != nil && self.pixels(local) == self.pixels(remote) {
                    tally.parallelPaint += 1
                } else {
                    fields.append("tile \(key) pixels")
                }
            }
            tally.draws += 1
            tally.tiles += fa.tiles.count
        }
        tally.calls += a.bridgeCalls.count
        tally.refusals += b.diagnostics.filter { $0.kind == "extension-refused" }.count
        let localTree = pair.local.core.renderer?.treeDump ?? "", remoteTree = pair.remote.treeDumpForTesting ?? ""
        if localTree != remoteTree {
            // The first line that differs, with the control's: a tree two in-process runs disagree on is the runtime's own.
            let controlTree = pair.control.core.renderer?.treeDump ?? ""
            let l = localTree.components(separatedBy: "\n"), r = remoteTree.components(separatedBy: "\n"), c = controlTree.components(separatedBy: "\n")
            let index = Array(zip(l, r)).firstIndex(where: { $0.0 != $0.1 }) ?? min(l.count, r.count)
            func line(_ lines: [String]) -> String {
                return index < lines.count ? String(lines[index].prefix(240)) : "(end)"
            }
            fields.append("tree line \(index): \(line(l)) | remote \(line(r)) | control \(line(c))")
        }
        check("wakes", pair.localWakes.pending.map { "\($0.key)@\($0.at)" }, pair.remoteWakes.pending.map { "\($0.key)@\($0.at)" })
        tally.tasks += 1
        if !fields.isEmpty {
            tally.differences.append("\(pair.name) \(step): " + fields.prefix(3).joined(separator: "; "))
        }
    }

    private func step(_ pair: Pair, _ task: WidgetCoreTask, _ label: String, _ tally: inout Tally, answerDepth: Int = 0) -> WidgetSnapshot {
        let a = pair.local.execute(task)
        let b = pair.remote.execute(task)
        let c = pair.control.execute(task)
        self.compare(a, b, c, pair, label, &tally)
        // Each request and wallet call is answered on all three at once (a wallet call declined), as the bot would, so
        // the widget's gate frees and its next call crosses the guard too.
        if answerDepth < 4 {
            for call in a.bridgeCalls {
                switch call {
                case let .request(id, _, _):
                    tally.requests += 1
                    _ = self.step(pair, .completeRequest(id: id, outcome: .answered(Data("{\"ok\":true}".utf8))), "\(label) answer \(id)", &tally, answerDepth: answerDepth + 1)
                case let .wallet(id, _):
                    tally.requests += 1
                    _ = self.step(pair, .completeRequest(id: id, outcome: .rejected), "\(label) wallet \(id)", &tally, answerDepth: answerDepth + 1)
                default:
                    break
                }
            }
        }
        return a
    }

    /// The wakes due by now, fired on both sides and run in order.
    private func runDueWakes(_ pair: Pair, _ label: String, _ tally: inout Tally) {
        for _ in 0 ..< 8 {
            pair.localWakes.fireDue(at: self.now) { key, body in pair.local.wakeFired(key: key, body) }
            pair.remoteWakes.fireDue(at: self.now) { key, body in pair.remote.wakeFired(key: key, body) }
            pair.controlWakes.fireDue(at: self.now) { key, body in pair.control.wakeFired(key: key, body) }
            if pair.localDue.isEmpty && pair.remoteDue.isEmpty {
                return
            }
            if pair.localDue.count != pair.remoteDue.count {
                tally.differences.append("\(pair.name) \(label): \(pair.localDue.count) wakes due vs \(pair.remoteDue.count)")
                pair.localDue.removeAll()
                pair.remoteDue.removeAll()
                pair.controlDue.removeAll()
                return
            }
            let local = pair.localDue, remote = pair.remoteDue, control = pair.controlDue
            pair.localDue.removeAll()
            pair.remoteDue.removeAll()
            pair.controlDue.removeAll()
            for (index, (x, y)) in zip(local, remote).enumerated() {
                let a = pair.local.execute(.wake(key: x.key, token: x.token))
                let b = pair.remote.execute(.wake(key: y.key, token: y.token))
                let c = index < control.count ? pair.control.execute(.wake(key: control[index].key, token: control[index].token)) : nil
                self.compare(a, b, c, pair, "\(label) wake \(x.key)", &tally)
                tally.wakes += 1
            }
        }
    }

    /// `page`: the widget as the bot's profile page (its surface, the device's edges, a header and a button inside them,
    /// the viewport) rather than a bubble.
    private func run(_ file: WidgetCorpus.File, channel: WidgetExtensionChannel, _ tally: inout Tally, page: Bool = false) {
        self.now += 10.0
        let pair = Pair(name: file.path, setup: self.setup(file.source, page: page), channel: channel)
        let boot = page
            ? WidgetCoreTask.boot(WidgetCoreBoot(width: 390, maximumHeight: 600, theme: .light, visible: true, reducedMotion: false,
                                                 contentSafeArea: MessageWidgetContentSafeArea(top: 56, bottom: 64), state: .empty,
                                                 safeArea: MessageWidgetSafeArea(top: 47, right: 0, bottom: 34, left: 0), viewportHeight: 844))
            : WidgetCoreTask.boot(WidgetCoreBoot(width: 360, maximumHeight: 600, theme: .light, visible: true, reducedMotion: false,
                                                 contentSafeArea: MessageWidgetContentSafeArea(), state: .empty))
        var last = self.step(pair, boot, "boot", &tally)
        var draws = 0
        func draw() {
            draws += 1
            last = self.step(pair, .draw(request: draws), "draw \(draws)", &tally)
        }
        draw()
        self.runDueWakes(pair, "boot", &tally)
        for frame in 0 ..< 30 {
            self.now += 1.0 / 60.0
            self.runDueWakes(pair, "frame \(frame)", &tally)
            if last.wantsFrame || pair.local.core.session?.wantsAnimationFrame() == true {
                last = self.step(pair, .frame(time: self.now * 1000.0), "frame \(frame)", &tally)
            }
        }
        let height = max(50.0, last.size?.height ?? 160.0)
        for (index, point) in [CGPoint(x: 180, y: height * 0.25), CGPoint(x: 90, y: height * 0.6), CGPoint(x: 270, y: height * 0.45), CGPoint(x: 45, y: height * 0.85)].enumerated() {
            _ = self.step(pair, .touch(WidgetCoreTouch(action: 0, point: point, pointer: Int32(index + 1), primary: true, mouse: false, button: 0)), "down \(index)", &tally)
            self.now += 0.05
            _ = self.step(pair, .touch(WidgetCoreTouch(action: 2, point: point, pointer: Int32(index + 1), primary: true, mouse: false, button: 0)), "up \(index)", &tally)
            self.runDueWakes(pair, "tap \(index)", &tally)
        }
        // A mouse's click (its activation at the down, as the runtime gives it).
        let mousePoint = CGPoint(x: 150, y: height * 0.5)
        _ = self.step(pair, .touch(WidgetCoreTouch(action: 0, point: mousePoint, pointer: 9, primary: true, mouse: true, button: 0)), "mouse down", &tally)
        self.now += 0.08
        _ = self.step(pair, .touch(WidgetCoreTouch(action: 2, point: mousePoint, pointer: 9, primary: true, mouse: true, button: 0)), "mouse up", &tally)
        self.runDueWakes(pair, "mouse", &tally)
        // A background poll's interval: 6 s on, visible.
        self.now += 6.0
        self.runDueWakes(pair, "poll", &tally)
        draw()
        _ = self.step(pair, .setVisible(false), "hide", &tally)
        self.now += 1.5
        self.runDueWakes(pair, "hidden", &tally)
        _ = self.step(pair, .setVisible(true), "show", &tally)
        _ = self.step(pair, .setWidth(300, fill: false), "width", &tally)
        _ = self.step(pair, .setTheme(.dark), "theme", &tally)
        _ = self.step(pair, .setContentSafeArea(MessageWidgetContentSafeArea(bottom: 34, cornerRight: 67)), "safe area", &tally)
        _ = self.step(pair, .setSafeArea(MessageWidgetSafeArea(top: 59, right: 0, bottom: 21, left: 0)), "device safe area", &tally)
        _ = self.step(pair, .setViewportHeight(700), "viewport", &tally)
        _ = self.step(pair, .setReducedMotion(true), "reduced motion", &tally)
        _ = self.step(pair, .setMaximumHeight(400), "maximum height", &tally)
        _ = self.step(pair, .setState(MessageWidgetState(chatData: Data("{\"n\":1}".utf8), publicData: Data("{\"p\":2}".utf8))), "state", &tally)
        _ = self.step(pair, .completeRequest(id: 1, outcome: .failed), "request outcome", &tally)
        self.now += 0.5
        self.runDueWakes(pair, "after theme", &tally)
        _ = self.step(pair, .exportSelection(visibleHeight: 600), "selection", &tally)
        draw()
        // The commits reach main on its queue: once both transports' have, they must be the same.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        if pair.localCommits != pair.remoteCommits {
            tally.differences.append("\(pair.name): storage commits \(pair.localCommits.count) vs \(pair.remoteCommits.count)")
        }
        tally.commits += pair.localCommits.count
        pair.local.teardown()
        pair.remote.teardown()
        pair.control.teardown()
        tally.documents += 1
    }

    /// widget-sandbox bot-profile: the safe-area corpus as the bot's profile page gives the same through both transports.
    func testEveryPageDocumentGivesTheSameSnapshotsThroughBothTransports() {
        let channel = InMemoryWidgetExtensionChannel()
        var tally = Tally()
        for file in WidgetCorpus.files(in: "safe-area") {
            autoreleasepool {
                self.run(file, channel: channel, &tally, page: true)
            }
        }
        print("transport equality (pages): \(tally.documents) documents, \(tally.tasks) tasks compared, \(tally.differences.count) differences")
        for difference in tally.differences.prefix(40) {
            print("  " + difference)
        }
        XCTAssertGreaterThan(tally.documents, 0)
        XCTAssertTrue(tally.differences.isEmpty)
    }

    func testEveryCorpusDocumentGivesTheSameSnapshotsThroughBothTransports() {
        let channel = InMemoryWidgetExtensionChannel()
        var tally = Tally()
        for folder in WidgetCorpus.folders {
            for file in WidgetCorpus.files(in: folder) {
                autoreleasepool {
                    self.run(file, channel: channel, &tally)
                }
            }
        }
        print("transport equality: \(tally.documents) documents, \(tally.tasks) tasks compared (\(tally.draws) draws, \(tally.tiles) tiles, \(tally.wakes) wakes, \(tally.calls) bridge calls (\(tally.requests) requests and wallet calls), \(tally.refusals) refused by the app, \(tally.commits) storage commits), \(tally.differences.count) differences")
        print("  draws two in-process runs paint differently: \(tally.unstableDraws.count) (\(Set(tally.unstableDraws.map { $0.components(separatedBy: " ").first ?? "" }).sorted().joined(separator: ", ")))")
        print("  tiles drawn apart and equal painted again serially: \(tally.parallelPaint)")
        for difference in tally.differences.prefix(40) {
            print("  " + difference)
        }
        XCTAssertGreaterThanOrEqual(tally.documents, 400)
        XCTAssertTrue(tally.differences.isEmpty)
        XCTAssertEqual(tally.refusals, 0, "the app refuses no honest widget's call")
        XCTAssertGreaterThan(tally.requests, 0, "honest requests crossed the guard")
    }
}

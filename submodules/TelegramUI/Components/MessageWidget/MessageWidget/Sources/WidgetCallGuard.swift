import Foundation
import WidgetExtensionProtocol
import WidgetRuntimeIOS

/// The app's re-checks of what the runtime extension says a widget did (M5; the design's "What the app checks again").
/// A compromised extension acts in every widget's name (the user's accepted risk), so these prove only that a call
/// followed a press the app delivered to that widget and has the shape widget-sandbox defines, as the runtime's own checks
/// would have had it. Fed every task before it is sent (`noteTask`), it filters every reply (`filter`): what fails is
/// dropped with an `extension-refused` diagnostic and the rest applies. The widget's queue only.
final class WidgetCallGuard {
    /// A delivered press's activation lasts this long for the call it allows (the runtime spends it while the press's
    /// events dispatch, in the press's task or, when the drain was cut, a wake soon after).
    static let activationSeconds: Double = 10.0
    /// The request gate's numbers (sdk_policy's BACKGROUND_REQUEST_INTERVAL_MS and WALLET_GRANT_MS), with slack: the app
    /// times a call when the task's reply arrives, the runtime when the call was made inside the task.
    static let backgroundIntervalSeconds: Double = 5.0 - 0.5
    static let walletGrantSeconds: Double = 10.0 + 1.0
    /// What a selection export may hold (the document's text is at most 49,152 units under the strict policy).
    static let maximumSelectionUnits = 65_536
    static let maximumSelectionRuns = 16_384
    static let maximumDiagnostics = 500
    /// Above the runtime's own (`kMaxDiagnosticBytes`, 4,000 bytes a part, two parts and a location): an honest
    /// diagnostic is never cut on the extension path only.
    static let maximumDetailUnits = 8192
    /// The largest coordinate, caret or transform component a selection may hold (`CodecLimits.calcMagnitude`, 10⁷).
    static let maximumSelectionMagnitude: CGFloat = 1e7
    /// sdk_policy's STORAGE_QUOTA_BYTES: an area's keys and values, in UTF-8 bytes.
    static let storageQuotaBytes = 4096

    /// What `filter` dropped: the diagnostics to add, and the requests and wallet calls the extension must hear were
    /// refused (the runtime keeps one in flight until its answer, and has no timeout of its own).
    struct Refusals {
        var diagnostics: [WidgetDiagnostic] = []
        var requests: [(id: Int64, wallet: Bool)] = []
    }

    private let context: MessageWidgetContext
    private var visible = true
    /// Pointers the app delivered a down for and no up or cancel yet: whether each is a mouse.
    private var down: [Int32: Bool] = [:]
    /// Unspent activations of delivered presses, by when each expires.
    private var activations: [Double] = []
    // The request gate, as sdk_policy's RequestGate decides, on what the app knows.
    private var inFlight = false
    private var lastBackground: Double?
    private var granting = false
    private var grantAt: Double?
    /// When the task being answered was sent: the runtime made its calls during it, so they are timed there.
    private var taskStart = 0.0
    /// A hide noted: it applies after this task's reply, since the runtime hides in a task of its own behind what it had
    /// queued, and the reply may still carry a visible widget's calls.
    private var pendingHide = false

    init(context: MessageWidgetContext) {
        self.context = context
    }

    /// Before `task` is sent, at `now` (seconds).
    func noteTask(_ task: WidgetCoreTask, now: Double) {
        self.taskStart = now
        switch task {
        case let .boot(boot):
            self.visible = boot.visible
        case let .setVisible(visible):
            if visible {
                if !self.visible || self.pendingHide {
                    // RequestGate.show: the next background request may go out at once, a held one in this task's reply
                    // (the runtime never posts a held request before, so the app needs no record of it).
                    self.lastBackground = nil
                }
                self.visible = true
                self.pendingHide = false
            } else {
                self.pendingHide = true
            }
        case let .touch(touch):
            switch touch.action {
            case 0:
                self.down[touch.pointer] = touch.mouse
                // A mouse's down carries its activation; a finger's waits for its release (the finger rule).
                if touch.mouse {
                    self.activations.append(now + WidgetCallGuard.activationSeconds)
                }
            case 2:
                if let mouse = self.down.removeValue(forKey: touch.pointer), !mouse {
                    self.activations.append(now + WidgetCallGuard.activationSeconds)
                }
            case 1:
                break
            default:
                self.down.removeValue(forKey: touch.pointer)
            }
        case let .completeRequest(_, outcome):
            // RequestGate.finish: an answer to a call made on a press or a grant grants one wallet call.
            if case .answered = outcome, self.granting {
                self.grantAt = now
            }
            self.inFlight = false
            self.granting = false
        default:
            break
        }
    }

    /// `reply` without what the app refuses, and what was refused. Its calls are timed at the task's start.
    func filter(_ reply: WidgetTaskReply) -> (reply: WidgetTaskReply, refused: Refusals) {
        let now = self.taskStart
        var refused = Refusals()
        func refuse(_ what: String) {
            refused.diagnostics.append(WidgetDiagnostic(kind: "extension-refused", detail: what))
        }
        defer {
            if self.pendingHide {
                self.visible = false
                self.pendingHide = false
            }
        }
        self.activations.removeAll { $0 < now }
        var filtered = reply
        var calls: [MessageWidgetBridgeCall] = []
        for call in reply.report.bridgeCalls {
            if self.context.isPreview {
                refuse("a preview's \(WidgetCallGuard.name(call))")
                continue
            }
            switch call {
            case let .openLink(url), let .openTelegramLink(url):
                let telegram: Bool
                if case .openTelegramLink = call {
                    telegram = true
                } else {
                    telegram = false
                }
                // The runtime posts the URL it checked and normalised: anything else is not its.
                guard url.utf8.count <= MessageWidgetBridgeCall.maximumLinkLength, WRPolicy.checkLink(url, telegram: telegram) == url else {
                    refuse("\(WidgetCallGuard.name(call)): the URL")
                    continue
                }
                guard self.takeActivation() else {
                    refuse("\(WidgetCallGuard.name(call)): no press")
                    continue
                }
            case let .copyText(text):
                guard WRPolicy.checkCopyText(text) else {
                    refuse("copyText: the text")
                    continue
                }
                guard self.takeActivation() else {
                    refuse("copyText: no press")
                    continue
                }
            case let .haptic(kind, value):
                guard WRPolicy.checkHapticKind(kind, value: value), self.visible else {
                    refuse("haptic")
                    continue
                }
            case let .request(id, data, wallet):
                guard WRPolicy.checkRequest(data) else {
                    refuse("request: the data")
                    refused.requests.append((id, false))
                    continue
                }
                guard self.admitRequest(wallet: wallet, now: now) else {
                    refuse("request: not allowed now")
                    refused.requests.append((id, false))
                    continue
                }
            case let .wallet(id, walletCall):
                let checked: String?
                switch walletCall {
                case let .sendTransaction(json, label):
                    checked = WRPolicy.checkRequest(label) ? WRPolicy.checkWalletTransactionJSON(json) : nil
                case let .signData(json, label):
                    checked = WRPolicy.checkRequest(label) ? WRPolicy.checkSignDataJSON(json) : nil
                }
                guard checked != nil else {
                    refuse("wallet: the call")
                    refused.requests.append((id, true))
                    continue
                }
                guard self.admitWallet(now: now) else {
                    refuse("wallet: not allowed now")
                    refused.requests.append((id, true))
                    continue
                }
            case .watchPublicData:
                break
            }
            calls.append(call)
        }
        filtered.report.bridgeCalls = calls
        filtered.commits = reply.commits.filter { commit in
            let entries = commit.entries.map { [$0.key, $0.value] }
            // The runtime commits an area as a map: a key twice is not its, and every byte counts toward the quota.
            let keys = Set(commit.entries.map(\.key))
            let bytes = commit.entries.reduce(0) { $0 + $1.key.utf8.count + $1.value.utf8.count }
            if keys.count == commit.entries.count, bytes <= WidgetCallGuard.storageQuotaBytes,
               WRPolicy.checkStorageArea(commit.area.rawValue, entries: entries) {
                return true
            }
            refuse("storage: the \(commit.area.rawValue) area")
            return false
        }
        if let text = reply.report.selectableText, !WidgetCallGuard.isWellFormed(text) {
            filtered.report.selectableText = nil
            refuse("selection: its runs")
        }
        if filtered.report.diagnostics.count > WidgetCallGuard.maximumDiagnostics {
            filtered.report.diagnostics = Array(filtered.report.diagnostics.prefix(WidgetCallGuard.maximumDiagnostics))
            refuse("diagnostics: past \(WidgetCallGuard.maximumDiagnostics)")
        }
        filtered.report.diagnostics = filtered.report.diagnostics.map {
            WidgetDiagnostic(kind: WidgetCallGuard.cut($0.kind), detail: WidgetCallGuard.cut($0.detail))
        }
        filtered.report.lastError = filtered.report.lastError.map(WidgetCallGuard.cut)
        return (filtered, refused)
    }

    private func takeActivation() -> Bool {
        guard !self.activations.isEmpty else {
            return false
        }
        self.activations.removeFirst()
        return true
    }

    /// sdk_policy's RequestGate.decide on what the app knows: a press it delivered, the visibility, the message's flags.
    private func admitRequest(wallet withWallet: Bool, now: Double) -> Bool {
        guard self.context.canQuery, !withWallet || self.context.wallet else {
            return false
        }
        guard !self.inFlight else {
            return false
        }
        // A hidden widget's background request is held by the runtime, never sent: one that arrives is refused.
        let background = self.context.backgroundQuery && !withWallet && self.visible
            && self.lastBackground.map({ now - $0 >= WidgetCallGuard.backgroundIntervalSeconds }) ?? true
        if self.visible && !self.activations.isEmpty && background {
            // Either way would do: leave the press to a call that needs one, and the interval to the next poll.
            self.inFlight = true
            self.granting = true
            self.grantAt = nil
            return true
        }
        if self.visible, self.takeActivation() {
            self.inFlight = true
            self.granting = true
            self.grantAt = nil
            return true
        }
        guard background else {
            return false
        }
        self.lastBackground = now
        self.inFlight = true
        return true
    }

    /// sdk_policy's RequestGate.decideWallet: on a press, or within the grant an answered request left.
    private func admitWallet(now: Double) -> Bool {
        guard self.context.canQuery, self.context.wallet, !self.inFlight, self.visible else {
            return false
        }
        if self.takeActivation() {
            self.inFlight = true
            self.granting = true
            self.grantAt = nil
            return true
        }
        if let grant = self.grantAt, now - grant <= WidgetCallGuard.walletGrantSeconds {
            self.inFlight = true
            self.granting = true
            self.grantAt = nil
            return true
        }
        return false
    }

    /// The selection the app's text selection indexes: the text within its cap, each run inside the text with one caret
    /// more than its length.
    static func isWellFormed(_ text: MessageWidgetSelectableText) -> Bool {
        let units = text.text.length
        guard units <= WidgetCallGuard.maximumSelectionUnits, text.runs.count <= WidgetCallGuard.maximumSelectionRuns else {
            return false
        }
        for run in text.runs {
            let t = run.transform
            // Finite and within what a document holds (the codec's calc() bound): the selection's geometry adds and
            // multiplies them, and past it the sums overflow to infinity and NaN on their way to the selection's layers.
            let numbers = run.carets + [run.box.origin.x, run.box.origin.y, run.box.width, run.box.height, t.a, t.b, t.c, t.d, t.tx, t.ty]
            guard run.start >= 0, run.length >= 0, run.start <= units - run.length, run.carets.count == run.length + 1,
                  run.nodeOffset >= 0, run.nodeOffset <= Int(Int32.max),
                  numbers.allSatisfy({ $0.isFinite && abs($0) <= WidgetCallGuard.maximumSelectionMagnitude }) else {
                return false
            }
        }
        return true
    }

    /// At most `maximumDetailUnits` UTF-16 units (a Character can hold any number of combining marks).
    private static func cut(_ text: String) -> String {
        guard text.utf16.count > WidgetCallGuard.maximumDetailUnits else {
            return text
        }
        return (text as NSString).substring(to: WidgetCallGuard.maximumDetailUnits)
    }

    private static func name(_ call: MessageWidgetBridgeCall) -> String {
        switch call {
        case .openLink:
            return "openLink"
        case .openTelegramLink:
            return "openTelegramLink"
        case .haptic:
            return "haptic"
        case .request:
            return "request"
        case .wallet:
            return "wallet"
        case .copyText:
            return "copyText"
        case .watchPublicData:
            return "watchPublicData"
        }
    }
}

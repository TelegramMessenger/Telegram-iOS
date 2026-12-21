import Foundation
import XCTest
import SwiftSignalKit
import NetworkPrimitives
import Postbox
import TelegramApi
import SimBindRules
@testable import TelegramCore

/// A scripted iOS check: answers every check with `observation` and records each call's `interactive`.
final class FakeSimStatusChecker: SimStatusChecking {
    private let availableValue = Atomic<Bool>(value: true)
    private let observationValue: Atomic<SimCheckObservation>
    private let callsValue = Atomic<[Bool]>(value: [])

    /// How long each check takes (a slow iOS prompt).
    var checkDuration: Double = 0.0

    init(observation: SimCheckObservation) {
        self.observationValue = Atomic(value: observation)
    }

    var isAvailable: Bool {
        get {
            return self.availableValue.with { $0 }
        }
        set {
            let _ = self.availableValue.swap(newValue)
        }
    }

    var observation: SimCheckObservation {
        get {
            return self.observationValue.with { $0 }
        }
        set {
            let _ = self.observationValue.swap(newValue)
        }
    }

    /// Each check's `interactive`, in order.
    var calls: [Bool] {
        return self.callsValue.with { $0 }
    }

    func check(phoneNumber: String, interactive: Bool) -> Signal<SimCheckObservation, NoError> {
        let _ = self.callsValue.modify { $0 + [interactive] }
        var observation = self.observation
        observation.interactive = interactive
        if self.checkDuration > 0.0 {
            return .single(observation) |> delay(self.checkDuration, queue: Queue.concurrentDefaultQueue())
        }
        return .single(observation)
    }
}

/// SIM binding (India), Part 3: a `SimBindStateContext` on the scripted server with a fake iOS check, an injected clock,
/// the account's phone number and the UI switched on. No tests of its own.
class SimBindContextTestCase: StateSyncTestCase {
    static let reportSimStatus = "account.reportSimStatus"
    static let getSimBindState = "account.getSimBindState"
    /// Part 4's diagnostics call (`D` in the diagnostics tests).
    static let reportDiagnostics = "account.reportSimBindDiagnostics"

    static let boundBit: Int32 = 1 << 0
    static let primaryBit: Int32 = 1 << 1
    static let requiredBit: Int32 = 1 << 4
    static let restrictedBit: Int32 = 1 << 5
    static let limitedBit: Int32 = 1 << 6
    static let mainDevice: Int32 = boundBit | primaryBit | requiredBit

    let clock = Atomic<Double>(value: 1_800_000_000.0)
    var checker: FakeSimStatusChecker!
    var context: SimBindStateContext?
    var disposables: [Disposable] = []

    var nowSeconds: Int32 {
        return Int32(self.clock.with { $0 })
    }

    override func setUp() {
        super.setUp()
        self.checker = FakeSimStatusChecker(observation: SimCheckObservation(authorization: .authorized, authorizationBefore: nil, hint: .availableHigh, interactive: false, checkDate: 0))
        setSimStatusChecker(self.checker)
        self.seedAccountUser(phone: "919800000000")
        self.setSwitches(enabled: true)
    }

    override func tearDown() {
        for disposable in self.disposables {
            disposable.dispose()
        }
        self.disposables = []
        self.context = nil
        setSimStatusChecker(nil)
        super.tearDown()
    }

    // MARK: - Helpers

    func seedAccountUser(phone: String?) {
        let user = TelegramUser(
            id: StateSyncFixture.accountPeerId, accessHash: nil, firstName: "Account", lastName: nil, username: nil,
            phone: phone, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            subscriberCount: nil, verificationIconFileId: nil
        )
        let _ = self.fixture.transaction { transaction in
            // Stored as given: `updatePeersCustom` would merge a phone already stored into a user without one.
            transaction.updatePeersInternal([user], update: { _, updated in
                return updated
            })
        }
    }

    func setSwitches(enabled: Bool, diagnostics: Bool = false) {
        var data: [String: Any] = ["sim_bind_enabled": enabled]
        if diagnostics {
            data["sim_bind_diagnostics"] = true
        }
        let _ = self.fixture.transaction { transaction in
            updateAppConfiguration(transaction: transaction, { _ in
                return AppConfiguration(data: JSON(dictionary: data), hash: (enabled ? 1 : 2) + (diagnostics ? 10 : 0))
            })
        }
    }

    /// An app configuration without data: the switches are not known yet (a new sign-in's store).
    func clearAppConfiguration() {
        let _ = self.fixture.transaction { transaction in
            updateAppConfiguration(transaction: transaction, { _ in
                return AppConfiguration(data: nil, hash: 0)
            })
        }
    }

    func diagnosticsQueue() -> SimDiagnosticsQueue {
        return self.fixture.wait(simBindDiagnosticsQueue(postbox: self.fixture.postbox)) ?? SimDiagnosticsQueue()
    }

    /// The events of the `index`th `account.reportSimBindDiagnostics` (0 first).
    func sentDiagnostics(_ index: Int = 0, file: StaticString = #filePath, line: UInt = #line) -> [Api.InputSimBindDiagnosticEvent.Cons_inputSimBindDiagnosticEvent] {
        let calls = self.server.requests.filter { $0.name == Self.reportDiagnostics }
        guard index < calls.count else {
            XCTFail("no diagnostics call \(index)", file: file, line: line)
            return []
        }
        let payload = calls[index].payload
        // After the function's id: a boxed vector (its id, the count, then each boxed event).
        let buffer = BufferReader(Buffer(data: payload.subdata(in: 4 ..< payload.count)))
        guard let vectorId = buffer.readInt32(), vectorId == 481674261, let count = buffer.readInt32() else {
            XCTFail("the diagnostics call does not decode", file: file, line: line)
            return []
        }
        var result: [Api.InputSimBindDiagnosticEvent.Cons_inputSimBindDiagnosticEvent] = []
        for _ in 0 ..< count {
            guard let signature = buffer.readInt32(), let event = Api.parse(buffer, signature: signature) as? Api.InputSimBindDiagnosticEvent else {
                XCTFail("an event does not decode", file: file, line: line)
                return result
            }
            switch event {
            case let .inputSimBindDiagnosticEvent(data):
                result.append(data)
            }
        }
        return result
    }

    func saveState(flags: Int32, nextCheck: Int32? = nil) {
        let state = SimBindState(apiState: .simBindState(.init(flags: flags | (nextCheck != nil ? 1 << 8 : 0), untilDate: nil, prompt: nil, nextCheck: nextCheck, lastSeq: nil)))
        let _ = self.fixture.transaction { transaction in
            transaction.setPreferencesEntry(key: PreferencesKeys.simBindState, value: PreferencesEntry(SavedSimBindState(state: state, receivedAt: 1)))
        }
    }

    func savedState() -> SimBindState? {
        return self.fixture.wait(savedSimBindState(postbox: self.fixture.postbox) |> take(1)) ?? nil
    }

    func lineage() -> SavedSimBindLineage? {
        return self.fixture.wait(simBindLineage(postbox: self.fixture.postbox))
    }

    func stateUpdates(flags: Int32, prompt: Api.SimBindPrompt? = nil, nextCheck: Int32? = nil) -> Api.Updates {
        var flags = flags
        if prompt != nil {
            flags |= 1 << 7
        }
        if nextCheck != nil {
            flags |= 1 << 8
        }
        return StateSyncApi.updates([.updateSimBindState(.init(state: .simBindState(.init(flags: flags, untilDate: nil, prompt: prompt, nextCheck: nextCheck, lastSeq: nil))))], date: self.baseDate, seq: 0)
    }

    /// `diagnosticsForeground`: what the diagnostics recorder reads as the app's state (`AccountApplicationInForeground`'s
    /// `reported`: nil until the app first says); nil, `foreground`.
    func makeContext(foreground: Signal<Bool, NoError> = .single(true), diagnosticsForeground: Signal<Bool?, NoError>? = nil, timings: SimBindTimings = SimBindTimings(pushWait: 3.0)) {
        let clock = self.clock
        self.context = SimBindStateContext(network: self.network, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, applicationInForeground: foreground, diagnosticsForeground: diagnosticsForeground, timings: timings, now: {
            return clock.with { $0 }
        })
        XCTAssertTrue(self.server.waitForUpdateSink())
    }

    func advance(_ seconds: Double) {
        let _ = self.clock.modify { $0 + seconds }
    }

    func count(_ name: String) -> Int {
        return self.server.requestNames.filter { $0 == name }.count
    }

    /// The `InputSimStatus` of the `index`th `account.reportSimStatus` (0 first).
    func reportedStatus(_ index: Int = 0, file: StaticString = #filePath, line: UInt = #line) -> Api.InputSimStatus.Cons_inputSimStatus? {
        let reports = self.server.requests.filter { $0.name == Self.reportSimStatus }
        guard index < reports.count else {
            XCTFail("no report \(index)", file: file, line: line)
            return nil
        }
        let payload = reports[index].payload
        guard let status = Api.parse(Buffer(data: payload.subdata(in: 4 ..< payload.count))) as? Api.InputSimStatus else {
            XCTFail("the report does not decode", file: file, line: line)
            return nil
        }
        switch status {
        case let .inputSimStatus(data):
            return data
        }
    }

    /// Nothing of `name` goes out within `seconds`.
    func assertNone(_ name: String, beyond count: Int = 0, within seconds: Double = 0.5, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        Thread.sleep(forTimeInterval: seconds)
        self.server.flush()
        XCTAssertEqual(self.count(name), count, message, file: file, line: line)
    }
}

import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The notification extension as a second writer (the M2b plan's Task 8): sessions whose extension polls the
/// difference between steps, on its own manager over the same Postbox (`TruthStep.extensionPoll`), still end with the
/// app holding exactly what the server holds, and the extension does write: some of its polls move the stored state.
final class TruthSecondWriterTests: XCTestCase {
    private let baseDate: Int32 = 1_700_000_000

    /// Seeds 1…200 of the small world, or `TRUTH_SECOND_WRITER_SEEDS=<first>-<last>` from the test environment.
    func testSessionsWithExtensionPollsEndExact() {
        let range = ProcessInfo.processInfo.environment["TRUTH_SECOND_WRITER_SEEDS"]?.split(separator: "-").compactMap { UInt64($0) } ?? []
        let first: UInt64 = range.count == 2 ? range[0] : 1
        let last: UInt64 = range.count == 2 ? range[1] : 200
        var failures: [String] = []
        var polls = 0
        var writes = 0
        for seed in first ... last {
            let session = makeTruthSession(seed: seed, extensionPolls: true, threadSteps: false)
            let world = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: .small)
            let driver: TruthSessionDriver
            do {
                driver = try TruthSessionDriver(world: world, ptsTotalLimit: session.ptsTotalLimit, seed: seed)
            } catch {
                failures.append("seed \(seed): the session did not start: \(error)")
                continue
            }
            driver.run(session.steps)
            driver.converge()
            let found = driver.compare()
            polls += driver.extensionPolls
            writes += driver.extensionWrites
            print("TRUTH secondWriter seed=\(seed) steps=\(session.steps.count) polls=\(driver.extensionPolls) writes=\(driver.extensionWrites) result=\(found.isEmpty ? "ok" : found.map { $0.description }.joined(separator: "; "))")
            if found.contains(where: { $0.kind != .validationPending }) {
                failures.append("seed \(seed): \(found.prefix(3))")
            }
            if !driver.close() {
                failures.append("seed \(seed): the Postbox outlived the session")
            }
        }
        print("TRUTH secondWriter summary seeds=\(first)-\(last) polls=\(polls) writes=\(writes) failing=\(failures.count)")
        XCTAssertEqual(failures, [])
        XCTAssertGreaterThan(writes, 0, "no extension poll moved the stored state")
    }
}

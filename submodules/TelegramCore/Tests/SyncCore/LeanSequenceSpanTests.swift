import XCTest
@testable import TelegramCore

/// The Lean core's span rule (`SyncCore/SyncCore/Sequence.lean`) against Swift's `SequenceSpan.classify` on every
/// small case, `count` above `end` included (where `Nat` subtraction would have truncated).
final class LeanSequenceSpanTests: XCTestCase {
    func testClassifyMatchesSequenceSpan() {
        for local in Int32(0) ... 40 {
            for last in Int32(0) ... 40 {
                for count in Int32(0) ... 5 {
                    for afterHole in [false, true] {
                        let swift = SequenceSpan(end: last, count: count).classify(local: local, afterHole: afterHole)
                        let lean = syncCoreClassify(localValue: UInt64(local), afterHole: afterHole,
                                                    span: SyncCoreSpan(last: UInt64(last), count: UInt64(count)))
                        XCTAssertEqual(name(swift), name(lean),
                                       "local \(local) last \(last) count \(count) afterHole \(afterHole)")
                    }
                }
            }
        }
    }

    private func name(_ classification: SequenceSpan.Classification) -> String {
        switch classification {
        case .alreadyApplied:
            return "alreadyApplied"
        case .apply:
            return "apply"
        case .gap:
            return "gap"
        }
    }

    private func name(_ classification: SyncCoreSpanClass) -> String {
        switch classification {
        case .alreadyApplied:
            return "alreadyApplied"
        case .apply:
            return "apply"
        case .gap:
            return "gap"
        }
    }
}

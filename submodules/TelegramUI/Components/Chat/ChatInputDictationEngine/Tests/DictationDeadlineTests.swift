import Foundation
import XCTest
import ChatInputDictationEngine

/// The time limits on Apple's SpeechAnalyzer calls outside the stop's pass (the review of "Force SpeechAnalyzer", I3):
/// the read of what it serves at a dictation's start (`first`) and for a message (`wait`), given up on after their limit.
final class DictationDeadlineTests: XCTestCase {
    private final class Answers: @unchecked Sendable {
        let lock = NSLock()
        var values: [Int?] = []

        func append(_ value: Int?) {
            self.lock.lock()
            self.values.append(value)
            self.lock.unlock()
        }

        var all: [Int?] {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.values
        }
    }

    func testAnAnswerInTimeIsTaken() {
        let answers = Answers()
        let done = self.expectation(description: "answered")
        DictationDeadline.first(timeout: 1.0, queue: DispatchQueue.main, work: { (answer: @escaping (Int) -> Void) in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                answer(7)
            }
        }, completion: { value in
            answers.append(value)
            done.fulfill()
        })
        self.wait(for: [done], timeout: 5.0)
        XCTAssertEqual(answers.all, [7])
    }

    /// No answer: nil at the limit (then the dictation runs as with the flag off).
    func testNoAnswerIsGivenUpOnAtTheLimit() {
        let answers = Answers()
        let done = self.expectation(description: "given up on")
        let start = CFAbsoluteTimeGetCurrent()
        DictationDeadline.first(timeout: 0.2, queue: DispatchQueue.main, work: { (_: @escaping (Int) -> Void) in
        }, completion: { value in
            answers.append(value)
            done.fulfill()
        })
        self.wait(for: [done], timeout: 5.0)
        XCTAssertEqual(answers.all, [nil])
        XCTAssertGreaterThanOrEqual(CFAbsoluteTimeGetCurrent() - start, 0.19)
    }

    /// An answer after the limit is dropped: the completion runs once (a dictation can't start twice).
    func testALateAnswerIsDropped() {
        let answers = Answers()
        let done = self.expectation(description: "given up on")
        DictationDeadline.first(timeout: 0.1, queue: DispatchQueue.main, work: { (answer: @escaping (Int) -> Void) in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
                answer(7)
            }
        }, completion: { value in
            answers.append(value)
            done.fulfill()
        })
        self.wait(for: [done], timeout: 5.0)
        let late = self.expectation(description: "the late answer's time")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            late.fulfill()
        }
        self.wait(for: [late], timeout: 5.0)
        XCTAssertEqual(answers.all, [nil])
    }

    func testWaitTakesAnAnswerInTime() {
        let answer: DictationDeadline.Answer<Int> = DictationDeadline.wait(timeout: 1.0, isCancelled: { false }, work: { answer in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                answer(3)
            }
        })
        guard case .answered(3) = answer else {
            return XCTFail("\(answer)")
        }
    }

    func testWaitGivesUpAtTheLimit() {
        let start = CFAbsoluteTimeGetCurrent()
        let answer: DictationDeadline.Answer<Int> = DictationDeadline.wait(timeout: 0.2, isCancelled: { false }, work: { _ in
        })
        guard case .timedOut = answer else {
            return XCTFail("\(answer)")
        }
        XCTAssertGreaterThanOrEqual(CFAbsoluteTimeGetCurrent() - start, 0.19)
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - start, 1.0)
    }

    /// A message's job cancelled while the read is out: it goes at once, not at the limit.
    func testWaitEndsOnACancel() {
        let start = CFAbsoluteTimeGetCurrent()
        let answer: DictationDeadline.Answer<Int> = DictationDeadline.wait(timeout: 5.0, isCancelled: { CFAbsoluteTimeGetCurrent() - start > 0.2 }, work: { _ in
        })
        guard case .cancelled = answer else {
            return XCTFail("\(answer)")
        }
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - start, 1.0)
    }
}

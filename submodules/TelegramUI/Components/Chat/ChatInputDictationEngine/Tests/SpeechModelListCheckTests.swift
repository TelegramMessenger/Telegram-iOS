import Foundation
import XCTest
import ChatInputDictationEngine

/// The guide's §2.3: when tinylid is about to be used, the list is asked for again, at most once an hour, so a newer
/// tinylid is seen and downloaded at once.
final class SpeechModelListCheckTests: XCTestCase {
    func testTheListIsAskedForAtMostHourlyBeforeTinyLID() {
        XCTAssertTrue(SpeechModelListCheck.isDueBeforeLanguageIdentification(fetchedAt: nil, now: 1_000_000))
        XCTAssertFalse(SpeechModelListCheck.isDueBeforeLanguageIdentification(fetchedAt: 1_000_000 - 3599, now: 1_000_000))
        XCTAssertTrue(SpeechModelListCheck.isDueBeforeLanguageIdentification(fetchedAt: 1_000_000 - 3600, now: 1_000_000))
    }
}

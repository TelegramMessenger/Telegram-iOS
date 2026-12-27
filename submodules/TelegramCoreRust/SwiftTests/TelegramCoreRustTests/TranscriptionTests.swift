import XCTest
@testable import TelegramCore

final class TranscriptionTests: XCTestCase {
    #if os(macOS)
    func testAudioFileValidationAndServerErrors() throws {
        try replay("transcription") { input in
            if let error = input["error"] as? String {
                return String(describing: audioFileTranscriptionError(error))
            }
            let header = try XCTUnwrap(input["header"] as? String)
            let duration = try XCTUnwrap((input["duration"] as? String).flatMap { Double($0) })
            let data = Data(header.utf8) + Data(count: input["padding"] as? Int ?? 0)
            return validateAudioFileTranscription(data: data, duration: duration).map { String(describing: $0) } ?? "valid"
        }
    }
    #endif
}

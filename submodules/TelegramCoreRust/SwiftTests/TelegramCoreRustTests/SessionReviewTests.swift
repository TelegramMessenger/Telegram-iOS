import Foundation
import XCTest
import Postbox
@testable import TelegramCore

final class SessionReviewTests: XCTestCase {
    func testSessionReviewModel() throws {
        let operations = ["key", "codec", "compare"]
        try replay("session-review", where: { operations.contains($0["operation"] as? String ?? "") }, evaluate: observeReviewModel)
    }
}

private func makeReview(_ input: [String: Any]) -> NewSessionReview {
    NewSessionReview(id: Int64(input["id"] as! String)!, device: input["device"] as! String,
                     location: input["location"] as! String, timestamp: input["timestamp"] as! Int32)
}

private func reviewSnapshot(_ review: NewSessionReview) -> [String: Any] {
    ["id": String(review.id), "device": review.device, "location": review.location, "timestamp": review.timestamp]
}

private func observeReviewModel(_ input: [String: Any]) throws -> Any {
    switch input["operation"] as! String {
    case "key":
        return (input["ids"] as! [String]).map { Array(NewSessionReview.Id(id: Int64($0)!).rawValue.makeData()) }
    case "codec":
        let decoder = JSONDecoder()
        let raw = Data((input["stored"] as! String).utf8)
        guard let review = try? decoder.decode(NewSessionReview.self, from: raw) else { return ["accepted": false] }
        var encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(review)) as! [String: Any]
        encoded["id"] = (encoded["id"] as? NSNumber).map { $0.stringValue as Any } ?? NSNull()
        return ["accepted": true, "value": reviewSnapshot(review), "encoded": encoded] as [String: Any]
    case "compare":
        let base = input["review"] as! [String: Any]
        let original = makeReview(base)
        return (input["changes"] as! [[String: Any]]).map { change in
            original == makeReview(base.merging(change, uniquingKeysWith: { _, replacement in replacement }))
        }
    default:
        fatalError("Unknown session review model operation")
    }
}

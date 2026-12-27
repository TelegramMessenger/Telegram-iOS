import XCTest
@testable import TelegramCore

final class StatisticsTests: XCTestCase {
    func testGraphWireFormat() throws {
        try replay("statistics", evaluate: observeGraphWireFormat)
    }

    func observeGraphWireFormat(_ input: [String: Any]) throws -> Any {
        let data = try JSONSerialization.data(withJSONObject: input)
        let graph: StatsGraph
        do {
            graph = try JSONDecoder().decode(StatsGraph.self, from: data)
        } catch DecodingError.keyNotFound(let key, _) {
            return ["missing": key.stringValue]
        } catch DecodingError.typeMismatch(_, let context) {
            return ["typeMismatch": try XCTUnwrap(context.codingPath.last).stringValue]
        } catch DecodingError.valueNotFound(_, let context) {
            return ["null": try XCTUnwrap(context.codingPath.last).stringValue]
        }
        let encoded = try JSONEncoder().encode(graph)
        let restored = try JSONDecoder().decode(StatsGraph.self, from: encoded)
        return [
            "empty": graph.isEmpty,
            "token": graph.token as Any? ?? NSNull(),
            "encoded": try JSONSerialization.jsonObject(with: encoded),
            "preserved": graph == restored
        ] as [String: Any]
    }

    func testMessageGraphUpdateKeepsCountersAndSamplingInterval() {
        let original = MessageStats(views: 90, forwards: 7, reactions: 11, interactionsGraph: .OnDemand(token: "load"), interactionsGraphDelta: 9_007_199_254_740_993, reactionsGraph: .Failed(error: "offline"))
        let updated = original.withUpdatedInteractionsGraph(.Loaded(token: nil, data: "[1,3]"))
        XCTAssertEqual(original.interactionsGraph, .OnDemand(token: "load"))
        XCTAssertEqual(updated.interactionsGraph, .Loaded(token: nil, data: "[1,3]"))
        XCTAssertEqual(updated.interactionsGraphDelta, 9_007_199_254_740_993)
        XCTAssertEqual(updated.reactionsGraph, .Failed(error: "offline"))
        XCTAssertEqual([updated.views, updated.forwards, updated.reactions], [90, 7, 11])
        XCTAssertNotEqual(updated, original)
        XCTAssertEqual(updated.withUpdatedInteractionsGraph(.OnDemand(token: "load")), original)
    }

    func testStoryInteractionFailureLeavesReactionGraphIntact() {
        let original = StoryStats(interactionsGraph: .Empty, interactionsGraphDelta: 3600, reactionsGraph: .Loaded(token: "detail", data: "[10]"))
        let updated = original.withUpdatedInteractionsGraph(.Failed(error: "retry"))
        XCTAssertEqual(updated.interactionsGraph, .Failed(error: "retry"))
        XCTAssertEqual(updated.interactionsGraphDelta, 3600)
        XCTAssertEqual(updated.reactionsGraph, .Loaded(token: "detail", data: "[10]"))
        XCTAssertNotEqual(original, updated)
        XCTAssertEqual(updated.withUpdatedInteractionsGraph(.Empty), original)
    }

    func testPollUpdateDistinguishesChangedZoomTokens() {
        let original = PollStats(votesGraph: .Loaded(token: "first", data: "[3]"))
        let updated = original.withUpdatedVotesGraph(.Loaded(token: "second", data: "[3]"))
        XCTAssertEqual(original.votesGraph.token, "first")
        XCTAssertEqual(updated.votesGraph.token, "second")
        XCTAssertNotEqual(original, updated)
        XCTAssertEqual(updated.withUpdatedVotesGraph(updated.votesGraph), updated)
    }
}

import XCTest
@testable import TelegramCore

final class CoreBehaviorTests: XCTestCase {
    func testBatches() throws {
        try replay("batches") { x in
            let keys: [Int64?] = (x["groupingKeys"] as! [Any]).map { value in
                if value is NSNull {
                    return nil
                }
                return Int64(value as! String)!
            }
            return standaloneSendBatches(groupingKeys: keys).map { range in
                [range.lowerBound, range.upperBound]
            }
        }
    }

    func testSequence() throws {
        try replay("sequence") { x in
            let span: SequenceSpan
            if let start = x["seqStart"] as? Int32 {
                span = SequenceSpan(seqStart: start, seq: x["seq"] as! Int32)
            } else {
                span = SequenceSpan(end: x["end"] as! Int32, count: x["count"] as! Int32)
            }
            let result = span.classify(local: x["local"] as! Int32, afterHole: x["afterHole"] as! Bool)
            return ["end": span.end, "count": span.count, "classification": String(describing: result)] as [String: Any]
        }
    }

    func testPolicy() throws {
        try replay("policy") { x in
            let replay: ReplayPolicy
            var result: [String: Any] = [:]
            let poller: DifferencePolicy?
            switch x["policy"] as! String {
            case "mainApp": poller = .mainApp
            case "notificationExtension": poller = .notificationExtension
            case "unverifiedChannelReset": poller = nil
            default: preconditionFailure("Unknown policy")
            }
            if let poller = poller {
                result["requestDate"] = poller.requestDate(storedDate: (x["storedDate"] as! NSNumber).int32Value)
                replay = poller.replayPolicy
            } else {
                replay = .unverifiedChannelReset
            }
            result["replayPolicy"] = String(describing: replay)
            result["verifiesTransaction"] = replay.verifiesTransaction
            result["keepsStoredDate"] = replay.keepsStoredDate
            return result
        }
    }

    func testNetworkTelemetry() throws {
        try replay("network-telemetry") { x in
            switch x["operation"] as! String {
            case "token":
                let maxLength = x["maxLength"] as! Int
                return (x["values"] as! [String]).map { networkTelemetryToken($0, maxLength: maxLength) }
            case "dropReason":
                return (x["values"] as! [String]).map(networkTelemetryDropReason)
            case "errorText":
                return (x["values"] as! [String]).map(networkTelemetryErrorText)
            case "sizeBucket":
                return (x["values"] as! [String]).map { networkTelemetrySizeBucket(Int($0)!) }
            case "failureClass":
                return (x["values"] as! [[String: Any]]).map { value in
                    networkFailureClass(code: value["code"] as! Int32, text: value["text"] as! String).rawValue
                }
            default:
                preconditionFailure("Unknown telemetry operation")
            }
        }
    }

    func testThroughput() throws {
        try replay("throughput") { x in
            var configuration = DownloadThroughputMeter.Configuration()
            if let overrides = x["configuration"] as? [String: Any] {
                if let window = overrides["window"] as? Double {
                    configuration.window = window
                }
                if let minimumBytes = overrides["minimumBytes"] as? String {
                    configuration.minimumBytes = Int64(minimumBytes)!
                }
                if let minimumBusyTime = overrides["minimumBusyTime"] as? Double {
                    configuration.minimumBusyTime = minimumBusyTime
                }
                if let maximumSamples = overrides["maximumSamples"] as? Int {
                    configuration.maximumSamples = maximumSamples
                }
            }
            let meter = DownloadThroughputMeter(configuration: configuration)
            let steps = x["steps"] as! [[String: [String: Any]]]
            var estimates: [Any] = []
            for step in steps {
                if let add = step["add"] {
                    let duration = add["duration"] as? Double ?? Double(add["duration"] as! String)!
                    meter.add(bytes: Int64(add["bytes"] as! String)!, networkDuration: duration, isWifi: add["wifi"] as! Bool, completedAt: add["completedAt"] as! Double)
                } else {
                    let estimate = step["estimate"]!
                    let result = meter.estimate(isWifi: estimate["wifi"] as! Bool, now: estimate["now"] as! Double)
                    estimates.append(result.map { $0 as Any } ?? NSNull())
                }
            }
            return estimates
        }
    }
}

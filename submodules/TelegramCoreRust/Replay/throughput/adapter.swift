final class Atomic<Value> {
    private var value: Value

    init(value: Value) {
        self.value = value
    }

    func with<Result>(_ read: (Value) -> Result) -> Result {
        return read(self.value)
    }

    func modify(_ update: (Value) -> Value) -> Value {
        self.value = update(self.value)
        return self.value
    }
}

func run(_ x: [String: Any]) -> Any {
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

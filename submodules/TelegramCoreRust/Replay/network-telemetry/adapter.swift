func run(_ x: [String: Any]) -> Any {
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

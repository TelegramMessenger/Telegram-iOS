private var toggles: [Bool] = []

private func NetworkSetLoggingEnabled(_ value: Bool) {
    toggles.append(value)
}

func run(_ input: [String: Any]) -> Any {
    toggles = []
    let shared = input["shared"] as! Bool
    let logger = shared ? Logger.shared : Logger(rootPath: "", basePath: "")
    var flags = [[logger.logToFile, logger.logToConsole, logger.redactSensitiveData]]
    for change in input["changes"] as! [[Bool]] {
        if change[0] {
            logger.logToFile = change[1]
        } else {
            logger.logToConsole = change[1]
        }
        flags.append([logger.logToFile, logger.logToConsole, logger.redactSensitiveData])
    }
    var result: [String: Any] = ["flags": flags]
    if shared {
        let next = Logger.shared
        result["same"] = logger === next
        result["next"] = [next.logToFile, next.logToConsole, next.redactSensitiveData]
    }
    result["toggles"] = toggles
    return result
}

func run(_ input: [String: Any]) -> Any {
    if let error = input["error"] as? String {
        return String(describing: audioFileTranscriptionError(error))
    }
    var data = Data((input["header"] as! String).utf8)
    data.append(Data(count: input["padding"] as? Int ?? 0))
    let duration = Double(input["duration"] as! String)!
    return validateAudioFileTranscription(data: data, duration: duration).map { String(describing: $0) } ?? "valid"
}

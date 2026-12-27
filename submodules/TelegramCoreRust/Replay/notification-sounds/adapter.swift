enum Api {
    enum NotificationSound {
        struct Local {
            let title: String
            let data: String
        }
        struct Ringtone {
            let id: Int64
        }
        case notificationSoundDefault
        case notificationSoundNone
        case notificationSoundLocal(Local)
        case notificationSoundRingtone(Ringtone)
    }
}

private func observation(_ sound: PeerMessageSound) -> String {
    switch sound.id {
    case .none: return "none"
    case .default: return "default"
    case let .bundledClassic(id): return "classic:\(id)"
    case let .bundledModern(id): return "modern:\(id)"
    case let .cloud(fileId): return "cloud:\(fileId)"
    }
}

private func stored(_ sound: PeerMessageSound) throws -> [String: Any] {
    var record = try JSONSerialization.jsonObject(with: JSONEncoder().encode(sound)) as! [String: Any]
    if let id = record["s.cloud.fileId"] as? NSNumber {
        record["s.cloud.fileId"] = id.stringValue
    }
    return record
}

private func fromAPI(_ raw: String) -> PeerMessageSound {
    PeerMessageSound(apiSound: .notificationSoundLocal(.init(title: "ignored", data: raw)))
}

func run(_ x: [String: Any]) -> Any {
    if let value = x["file"] as? String, let id = Int64(value) {
        let lookup = getCloudLegacySound(id: id)
        let builtin = CloudSoundBuiltinCategory(id: id)
        guard let legacy = lookup, let category = builtin else {
            precondition(lookup == nil && builtin == nil)
            return NSNull()
        }
        return [String(describing: category), String(describing: legacy.category), String(legacy.id)]
    }
    if let values = x["compare"] as? [String] {
        let sounds = values.map(fromAPI)
        return sounds.map { a in sounds.map { b in a == b } }
    }
    do {
        let sound: PeerMessageSound
        if let raw = x["local"] as? String {
            sound = fromAPI(raw)
        } else {
            var record = x["stored"] as! [String: Any]
            if let value = record["s.cloud.fileId"] as? String, let id = Int64(value) {
                record["s.cloud.fileId"] = id
            }
            sound = try JSONDecoder().decode(PeerMessageSound.self, from: JSONSerialization.data(withJSONObject: record))
        }
        let wire = sound.apiSound
        let result: String
        switch wire {
        case .notificationSoundDefault: result = "default"
        case .notificationSoundNone: result = "none"
        case let .notificationSoundLocal(pair): result = "local:\(pair.title):\(pair.data)"
        case let .notificationSoundRingtone(item): result = "ringtone:\(item.id)"
        }
        return ["identity": observation(sound), "stored": try stored(sound), "wire": result, "roundTrip": sound == PeerMessageSound(apiSound: wire)] as [String: Any]
    } catch {
        return ["invalid": true]
    }
}

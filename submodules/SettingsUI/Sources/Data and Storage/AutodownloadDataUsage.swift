import Foundation
import TelegramUIPreferences

enum AutomaticDownloadDataUsage: Int {
    case low
    case medium
    case high
    case custom
    
    init(preset: MediaAutoDownloadPreset) {
        switch preset {
            case .low:
                self = .low
            case .medium:
                self = .medium
            case .high:
                self = .high
            case .custom:
                self = .custom
        }
    }
}

// The data usage slider's stops: Low, Medium and High, and while a custom preset exists a Custom stop where it sorts
// among them (`customPosition`, 0 to 3).

/// Low, Medium and High, with Custom inserted at `customPosition`.
func autodownloadDataUsageLabels(low: String, medium: String, high: String, custom: String, customPosition: Int?) -> [String] {
    var labels = [low, medium, high]
    if let customPosition, customPosition >= 0, customPosition <= labels.count {
        labels.insert(custom, at: customPosition)
    }
    return labels
}

/// The stop a preset shows at: its own index, shifted past the Custom stop. The custom preset without a Custom stop is
/// past the stops (3), as ItemList's picker had it.
func autodownloadDataUsageStop(_ usage: AutomaticDownloadDataUsage, customPosition: Int?) -> Int {
    guard let customPosition else {
        return usage.rawValue
    }
    if case .custom = usage {
        return customPosition
    } else if usage.rawValue >= customPosition {
        return usage.rawValue + 1
    } else {
        return usage.rawValue
    }
}

/// The preset a stop picks, nil for none.
func autodownloadDataUsage(stop: Int, customPosition: Int?) -> AutomaticDownloadDataUsage? {
    let count = customPosition == nil ? 3 : 4
    guard stop >= 0, stop < count else {
        return nil
    }
    guard let customPosition else {
        return AutomaticDownloadDataUsage(rawValue: stop)
    }
    if stop == customPosition {
        return .custom
    } else {
        return AutomaticDownloadDataUsage(rawValue: stop > customPosition ? stop - 1 : stop)
    }
}

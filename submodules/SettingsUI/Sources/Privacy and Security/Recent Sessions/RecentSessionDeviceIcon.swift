import Foundation
import UIKit
import Display
import TelegramPresentationData

// Which device glyph a session gets, decided from the strings the session reports. Kept free of
// images so the decision can be read (and tested) on its own; `image` resolves the list icon and
// `animationName` the Lottie of the session sheet (`device_<name>.json`).
enum RecentSessionDeviceIcon: String {
    case iPhoneDuo
    case iPhonePro
    case iPhoneAir
    case iPhoneStandard
    case iPhoneE
    case iPhoneProClassic
    case iPhoneClassic
    case iPhoneDual
    case iPhoneHome
    case iPhoneGeneric
    case iPhoneSimulator

    case iPadPro
    case iPadAir
    case iPadHome

    case macBookPro
    case macBookAir
    case iMac
    case macMini
    case macStudio
    case macPro

    case watch
    case watchUltra
    case visionPro

    case galaxyS
    case galaxyUltra
    case galaxyFold
    case galaxyFlip
    case galaxyTab
    case pixel
    case xiaomi
    case vivo
    case oppo
    case nothing
    case androidGeneric

    var animationName: String {
        return "device_\(self.rawValue.lowercased())"
    }

    var isAndroid: Bool {
        switch self {
        case .galaxyS, .galaxyUltra, .galaxyFold, .galaxyFlip, .galaxyTab, .pixel, .xiaomi, .vivo, .oppo, .nothing, .androidGeneric:
            return true
        default:
            return false
        }
    }

    var sheetBackgroundColor: UIColor {
        if self.isAndroid {
            return UIColor(rgb: 0x34c759)
        } else if case .iPhoneSimulator = self {
            return UIColor(rgb: 0x8e8e93)
        } else {
            return UIColor(rgb: 0x0a84ff)
        }
    }

    var image: UIImage? {
        switch self {
        case .iPhoneDuo: return PresentationResourcesDevices.iPhoneDuo
        case .iPhonePro: return PresentationResourcesDevices.iPhonePro
        case .iPhoneAir: return PresentationResourcesDevices.iPhoneAir
        case .iPhoneStandard: return PresentationResourcesDevices.iPhoneStandard
        case .iPhoneE: return PresentationResourcesDevices.iPhoneE
        case .iPhoneProClassic: return PresentationResourcesDevices.iPhoneProClassic
        case .iPhoneClassic: return PresentationResourcesDevices.iPhoneClassic
        case .iPhoneDual: return PresentationResourcesDevices.iPhoneDual
        case .iPhoneHome: return PresentationResourcesDevices.iPhoneHome
        case .iPhoneGeneric: return PresentationResourcesDevices.iPhoneGeneric
        case .iPhoneSimulator: return PresentationResourcesDevices.iPhoneSimulator
        case .iPadPro: return PresentationResourcesDevices.iPadPro
        case .iPadAir: return PresentationResourcesDevices.iPadAir
        case .iPadHome: return PresentationResourcesDevices.iPadHome
        case .macBookPro: return PresentationResourcesDevices.macBookPro
        case .macBookAir: return PresentationResourcesDevices.macBookAir
        case .iMac: return PresentationResourcesDevices.iMac
        case .macMini: return PresentationResourcesDevices.macMini
        case .macStudio: return PresentationResourcesDevices.macStudio
        case .macPro: return PresentationResourcesDevices.macPro
        case .watch: return PresentationResourcesDevices.watch
        case .watchUltra: return PresentationResourcesDevices.watchUltra
        case .visionPro: return PresentationResourcesDevices.visionPro
        case .galaxyS: return PresentationResourcesDevices.galaxyS
        case .galaxyUltra: return PresentationResourcesDevices.galaxyUltra
        case .galaxyFold: return PresentationResourcesDevices.galaxyFold
        case .galaxyFlip: return PresentationResourcesDevices.galaxyFlip
        case .galaxyTab: return PresentationResourcesDevices.galaxyTab
        case .pixel: return PresentationResourcesDevices.pixel
        case .xiaomi: return PresentationResourcesDevices.xiaomi
        case .vivo: return PresentationResourcesDevices.vivo
        case .oppo: return PresentationResourcesDevices.oppo
        case .nothing: return PresentationResourcesDevices.nothing
        case .androidGeneric: return PresentationResourcesDevices.androidGeneric
        }
    }
}

private func leadingNumber(_ string: String) -> Int? {
    let digits = string.prefix(while: { $0.isASCII && $0.isNumber })
    return Int(digits)
}

// "(7th gen)" -> 7
private func generationNumber(_ device: String) -> Int? {
    guard let genRange = device.range(of: " gen)"), let openRange = device.range(of: "(", options: .backwards, range: device.startIndex ..< genRange.lowerBound) else {
        return nil
    }
    return leadingNumber(String(device[openRange.upperBound ..< genRange.lowerBound]))
}

private func iPhoneIcon(device: String) -> RecentSessionDeviceIcon {
    if device.contains("simulator") {
        return .iPhoneSimulator
    }
    if device.contains("ipod") {
        return .iPhoneHome
    }
    if device.contains("duo") {
        return .iPhoneDuo
    }
    if device.contains("air") {
        return .iPhoneAir
    }
    guard let nameRange = device.range(of: "iphone") else {
        return .iPhoneGeneric
    }
    let name = device[nameRange.upperBound...].trimmingCharacters(in: .whitespaces)
    if name.hasPrefix("se") {
        return .iPhoneHome
    }
    if name.hasPrefix("xr") {
        return .iPhoneE
    }
    if name.hasPrefix("x") {
        return .iPhoneStandard
    }
    guard let generation = leadingNumber(name) else {
        return .iPhoneGeneric
    }
    if generation <= 8 {
        return .iPhoneHome
    }
    let suffix = name.drop(while: { $0.isASCII && $0.isNumber })
    if suffix == "e" || suffix.hasPrefix("e ") {
        return .iPhoneE
    }
    if name.contains("pro") {
        return generation >= 17 ? .iPhonePro : (generation >= 11 ? .iPhoneProClassic : .iPhoneGeneric)
    }
    if generation >= 16 {
        return .iPhoneStandard
    } else if generation >= 13 {
        return .iPhoneClassic
    } else if generation >= 11 {
        return .iPhoneDual
    } else {
        return .iPhoneGeneric
    }
}

private func iPadIcon(device: String) -> RecentSessionDeviceIcon {
    let generation = generationNumber(device)
    if device.contains("pro") {
        // Home button: 9.7", 10.5" and the first two 12.9" ("iPad Pro 12.9 inch", "iPad Pro (2nd gen)").
        if device.contains("9.7") || device.contains("10.5") {
            return .iPadHome
        }
        if device.contains("12.9") && generation == nil {
            return .iPadHome
        }
        if !device.contains("inch") && generation == 2 {
            return .iPadHome
        }
        return .iPadPro
    }
    if device.contains("air") {
        if device.contains("inch") {
            return .iPadAir
        }
        return (generation ?? 0) >= 4 ? .iPadAir : .iPadHome
    }
    if device.contains("mini") {
        return (generation ?? 0) >= 6 ? .iPadAir : .iPadHome
    }
    if device.contains("unknown") {
        return .iPadAir
    }
    return (generation ?? 0) >= 10 ? .iPadAir : .iPadHome
}

private func macIcon(device: String) -> RecentSessionDeviceIcon {
    // "MacBook Pro" as well as hw.model's "MacBookPro18,3".
    let compact = device.replacingOccurrences(of: " ", with: "")
    if compact.contains("macbookpro") {
        return .macBookPro
    }
    if compact.contains("macbook") {
        return .macBookAir
    }
    if compact.contains("imac") {
        return .iMac
    }
    if compact.contains("macmini") {
        return .macMini
    }
    if compact.contains("macstudio") {
        return .macStudio
    }
    if compact.contains("macpro") {
        return .macPro
    }
    return .macBookAir
}

/// Apple devices, from the strings `MTApiEnvironment` (and the Mac and Watch apps) report. Lowercased input.
func appleDeviceIcon(deviceModel device: String, platform: String, systemVersion: String) -> RecentSessionDeviceIcon? {
    if device.contains("vision") || device.contains("realitydevice") {
        return .visionPro
    }
    if device.contains("watch") {
        return device.contains("ultra") ? .watchUltra : .watch
    }
    if device.contains("iphone") || device.contains("ipod") {
        return iPhoneIcon(device: device)
    }
    if device.contains("ipad") {
        return iPadIcon(device: device)
    }
    if (platform.contains("macos") || systemVersion.contains("macos")) && device.contains("mac") {
        return macIcon(device: device)
    }
    return nil
}

/// Android devices, by Samsung model code (SM-…) or by words of the name. Lowercased input.
func androidDeviceIcon(deviceModel device: String) -> RecentSessionDeviceIcon {
    var samsungCode: [Character] = []
    if let range = device.range(of: "sm-") {
        samsungCode = Array(device[range.upperBound...].prefix(while: { $0.isLetter || $0.isNumber }))
    }
    let isSamsung = !samsungCode.isEmpty || device.contains("samsung") || device.contains("galaxy")
    let code = String(samsungCode)

    if code.hasPrefix("f9") || device.contains("fold") {
        return .galaxyFold
    }
    if code.hasPrefix("f7") || device.contains("flip") || device.contains("razr") {
        return .galaxyFlip
    }
    if code.hasPrefix("x") || code.hasPrefix("t") || code.hasPrefix("p") || device.contains("pad") || device.contains("tablet") || device.contains(" tab") {
        return .galaxyTab
    }
    if isSamsung {
        // SM-S9x8, SM-G9x8 and the Note (SM-N9…).
        if samsungCode.count >= 4 && (samsungCode[0] == "s" || samsungCode[0] == "g") && samsungCode[1] == "9" && samsungCode[3] == "8" {
            return .galaxyUltra
        }
        if code.hasPrefix("n9") || device.contains("ultra") || device.contains("note") {
            return .galaxyUltra
        }
        return .galaxyS
    }
    if device.contains("pixel") {
        return .pixel
    }
    if device.contains("xiaomi") || device.contains("redmi") || device.contains("poco") {
        return .xiaomi
    }
    if device.contains("vivo") || device.contains("iqoo") {
        return .vivo
    }
    if device.contains("oppo") {
        return .oppo
    }
    if device.contains("nothing") || device.contains("cmf") {
        return .nothing
    }
    return .androidGeneric
}

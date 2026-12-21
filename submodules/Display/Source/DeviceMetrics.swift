import UIKit

public enum DeviceType {
    case phone
    case tablet
}

public enum DeviceMetrics: CaseIterable, Equatable {
    public struct Performance {
        public let isGraphicallyCapable: Bool
        
        init() {
            var length: Int = 4
            var cpuCount: UInt32 = 0
            sysctlbyname("hw.ncpu", &cpuCount, &length, nil, 0)
            
            self.isGraphicallyCapable = cpuCount >= 4
        }
    }
    
    case iPhone4
    case iPhone5
    case iPhone6
    case iPhone6Plus
    case iPhoneX
    case iPhoneXSMax
    case iPhoneXr
    case iPhone12Mini
    case iPhone12
    case iPhone12ProMax
    case iPhone13Mini
    case iPhone13
    case iPhone13Pro
    case iPhone13ProMax
    case iPhone14Pro
    case iPhone14ProZoomed
    case iPhone14ProMax
    case iPhone14ProMaxZoomed
    case iPhone16Pro
    case iPhone16ProMax
    case iPhoneAir
    case iPhoneDuo
    case iPhone18Pro
    case iPhone18ProMax
    case iPad
    case iPadMini
    case iPad102Inch
    case iPadPro10Inch
    case iPadPro11Inch
    case iPadPro
    case iPadPro3rdGen
    case iPadMini6thGen
    case unknown(screenSize: CGSize, statusBarHeight: CGFloat, onScreenNavigationHeight: CGFloat?, screenCornerRadius: CGFloat)
    
    public static let performance = Performance()

    private static let currentModelIdentifier: String? = {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]
        #else
        var systemInfo = utsname()
        guard uname(&systemInfo) == 0 else {
            return nil
        }
        return withUnsafeBytes(of: &systemInfo.machine) { bytes in
            return String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        #endif
    }()

    /// The app's window moves between displays whose sensor housings and system bars differ (iPhone
    /// Duo: the outer and the inner display), so no per-model table can describe its insets and they
    /// are taken from the system instead. Keyed on the model identifier, because a profile matched by
    /// screen size (`init(screenSize:…)`) depends on which display was active at launch; the window's
    /// profile (`init(windowScreenSize:…)`) is keyed on it too.
    static let hasMultipleDisplays: Bool = DeviceMetrics.currentModelIdentifier == DeviceMetrics.iPhoneDuoModelIdentifier

    private static let iPhoneDuoModelIdentifier = "iPhone19,4"

    public static var allCases: [DeviceMetrics] {
        return [
            .iPhone4,
            .iPhone5,
            .iPhone6,
            .iPhone6Plus,
            .iPhoneX,
            .iPhoneXSMax,
            .iPhoneXr,
            .iPhone12Mini,
            .iPhone12,
            .iPhone12ProMax,
            .iPhone13Mini,
            .iPhone13,
            .iPhone13Pro,
            .iPhone13ProMax,
            .iPhone14Pro,
            .iPhone14ProZoomed,
            .iPhone14ProMax,
            .iPhone14ProMaxZoomed,
            .iPhone16Pro,
            .iPhone16ProMax,
            .iPhoneAir,
            .iPhoneDuo,
            .iPad,
            .iPadMini,
            .iPad102Inch,
            .iPadPro10Inch,
            .iPadPro11Inch,
            .iPadPro,
            .iPadPro3rdGen,
            .iPadMini6thGen,
            .iPhone18Pro,
            .iPhone18ProMax
        ]
    }
    
    public init(screenSize: CGSize, scale: CGFloat, statusBarHeight: CGFloat, onScreenNavigationHeight: CGFloat?) {
        self.init(screenSize: screenSize, scale: scale, statusBarHeight: statusBarHeight, onScreenNavigationHeight: onScreenNavigationHeight, modelIdentifier: DeviceMetrics.currentModelIdentifier)
    }

    /// The profile of the device the app's window is on, `windowScreenSize` being `UIScreen.main`'s: as
    /// `init(screenSize:…)`, but iPhone Duo is recognized by its model alone, on either of its screens. Its profile is
    /// matched by the cover screen's size. On the simulator `UIScreen.main` stays the cover screen; on a device
    /// launched unfolded it is inferred (c/68104's photos, not measured) to be the inner screen, where a size match
    /// finds no Duo profile and every `case .iPhoneDuo = layout.deviceMetrics` rule falls back to a generic phone's.
    public init(windowScreenSize: CGSize, scale: CGFloat, statusBarHeight: CGFloat, onScreenNavigationHeight: CGFloat?) {
        self.init(windowScreenSize: windowScreenSize, scale: scale, statusBarHeight: statusBarHeight, onScreenNavigationHeight: onScreenNavigationHeight, modelIdentifier: DeviceMetrics.currentModelIdentifier)
    }

    init(windowScreenSize: CGSize, scale: CGFloat, statusBarHeight: CGFloat, onScreenNavigationHeight: CGFloat?, modelIdentifier: String?) {
        if modelIdentifier == DeviceMetrics.iPhoneDuoModelIdentifier {
            self = .iPhoneDuo
            return
        }
        self.init(screenSize: windowScreenSize, scale: scale, statusBarHeight: statusBarHeight, onScreenNavigationHeight: onScreenNavigationHeight, modelIdentifier: modelIdentifier)
    }

    init(screenSize: CGSize, scale: CGFloat, statusBarHeight: CGFloat, onScreenNavigationHeight: CGFloat?, modelIdentifier: String?) {
        var screenSize = screenSize
        if screenSize.width > screenSize.height {
            screenSize = CGSize(width: screenSize.height, height: screenSize.width)
        }
        
        let additionalSize = CGSize(width: screenSize.width, height: screenSize.height + 20.0)
        if let modelIdentifier = modelIdentifier {
            for device in DeviceMetrics.profiles(for: modelIdentifier) {
                let deviceScale: CGFloat = device == .iPhoneXr ? 2.0 : 3.0
                if scale == deviceScale && (device.profileScreenSize == screenSize || device.profileScreenSize == additionalSize) {
                    self = device
                    return
                }
            }
        }

        for device in DeviceMetrics.allCases {
            if let _ = onScreenNavigationHeight, device.onScreenNavigationHeight(inLandscape: false, systemOnScreenNavigationHeight: nil) == nil {
                if case .tablet = device.type {
                    if screenSize.height == 1024.0 && screenSize.width == 768.0 {
                    } else {
                        continue
                    }
                } else {
                    continue
                }
            }
            
            let width = device.profileScreenSize.width
            let height = device.profileScreenSize.height
            if ((screenSize.width.isEqual(to: width) && screenSize.height.isEqual(to: height)) || (additionalSize.width.isEqual(to: width) && additionalSize.height.isEqual(to: height))) {
                if case .iPhoneX = device, statusBarHeight == 47.0 {
                    self = .iPhone14ProMaxZoomed
                } else if case .iPhoneXSMax = device, scale == 2.0 {
                    self = .iPhoneXr
                } else {
                    self = device
                }
                return
            }
        }
        
        let screenCornerRadius: CGFloat
        if screenSize.width >= 1024.0 || screenSize.height >= 1024.0 {
            screenCornerRadius = 0.0
        } else if onScreenNavigationHeight != nil {
            screenCornerRadius = 39.0
        } else {
            screenCornerRadius = 0.0
        }
        
        self = .unknown(screenSize: screenSize, statusBarHeight: statusBarHeight, onScreenNavigationHeight: onScreenNavigationHeight, screenCornerRadius: screenCornerRadius)
    }

    private static func profiles(for modelIdentifier: String) -> [DeviceMetrics] {
        switch modelIdentifier {
            case "iPhone10,3", "iPhone10,6", "iPhone11,2", "iPhone12,3":
                return [.iPhoneX]
            case "iPhone11,4", "iPhone11,6", "iPhone12,5":
                return [.iPhoneXSMax]
            case "iPhone11,8", "iPhone12,1":
                return [.iPhoneXr]
            case "iPhone13,1":
                return [.iPhone12Mini]
            case "iPhone13,2", "iPhone13,3":
                return [.iPhone12]
            case "iPhone13,4":
                return [.iPhone12ProMax]
            case "iPhone14,4":
                return [.iPhone13Mini]
            case "iPhone14,5", "iPhone14,7", "iPhone17,5", "iPhone18,5":
                return [.iPhone13]
            case "iPhone14,2":
                return [.iPhone13Pro]
            case "iPhone14,3", "iPhone14,8":
                return [.iPhone13ProMax]
            case "iPhone15,2", "iPhone15,4", "iPhone16,1", "iPhone17,3":
                return [.iPhone14Pro, .iPhone14ProZoomed]
            case "iPhone15,3", "iPhone15,5", "iPhone16,2", "iPhone17,4":
                return [.iPhone14ProMax, .iPhone14ProMaxZoomed]
            case "iPhone17,1", "iPhone18,1", "iPhone18,3":
                return [.iPhone16Pro]
            case "iPhone17,2", "iPhone18,2":
                return [.iPhone16ProMax]
            case "iPhone18,4":
                return [.iPhoneAir]
            case "iPhone19,4":
                return [.iPhoneDuo]
            case "iPhone19,2":
                return [.iPhone18Pro]
            case "iPhone19,3", "iPhone19,7":
                return [.iPhone18ProMax]
            default:
                return []
        }
    }
    
    public var type: DeviceType {
        switch self {
            case .iPad, .iPad102Inch, .iPadPro10Inch, .iPadPro11Inch, .iPadPro, .iPadPro3rdGen:
                return .tablet
            case let .unknown(screenSize, _, _, _) where screenSize.width >= 744.0 && screenSize.height >= 1024.0:
                return .tablet
            default:
                return .phone
        }
    }
    
    /// The portrait screen size a profile was measured on. It exists only to recognize the device in
    /// `init(screenSize:…)`; layout must never read it, because the space an app gets is dictated by
    /// the system and can be resized (use the layout's own size, or `LayoutMetrics.windowSize`).
    private var profileScreenSize: CGSize {
        switch self {
        case .iPhone4:
            return CGSize(width: 320.0, height: 480.0)
        case .iPhone5:
            return CGSize(width: 320.0, height: 568.0)
        case .iPhone6:
            return CGSize(width: 375.0, height: 667.0)
        case .iPhone6Plus:
            return CGSize(width: 414.0, height: 736.0)
        case .iPhoneX:
            return CGSize(width: 375.0, height: 812.0)
        case .iPhoneXSMax, .iPhoneXr:
            return CGSize(width: 414.0, height: 896.0)
        case .iPhone12Mini:
            return CGSize(width: 375.0, height: 812.0)
        case .iPhone12:
            return CGSize(width: 390.0, height: 844.0)
        case .iPhone12ProMax:
            return CGSize(width: 428.0, height: 926.0)
        case .iPhone13Mini:
            return CGSize(width: 375.0, height: 812.0)
        case .iPhone13:
            return CGSize(width: 390.0, height: 844.0)
        case .iPhone13Pro:
            return CGSize(width: 390.0, height: 844.0)
        case .iPhone13ProMax:
            return CGSize(width: 428.0, height: 926.0)
        case .iPhone14Pro:
            return CGSize(width: 393.0, height: 852.0)
        case .iPhone14ProZoomed:
            return CGSize(width: 320.0, height: 693.0)
        case .iPhone14ProMax:
            return CGSize(width: 430.0, height: 932.0)
        case .iPhone14ProMaxZoomed:
            return CGSize(width: 375.0, height: 812.0)
        case .iPhone16Pro, .iPhone18Pro:
            return CGSize(width: 402.0, height: 874.0)
        case .iPhone16ProMax, .iPhone18ProMax:
            return CGSize(width: 440.0, height: 956.0)
        case .iPhoneAir:
            return CGSize(width: 420.0, height: 912.0)
        case .iPad:
            return CGSize(width: 768.0, height: 1024.0)
        case .iPadMini:
            return CGSize(width: 744.0, height: 1133.0)
        case .iPad102Inch:
            return CGSize(width: 810.0, height: 1080.0)
        case .iPadPro10Inch:
            return CGSize(width: 834.0, height: 1112.0)
        case .iPadPro11Inch:
            return CGSize(width: 834.0, height: 1194.0)
        case .iPadPro, .iPadPro3rdGen:
            return CGSize(width: 1024.0, height: 1366.0)
        case .iPadMini6thGen:
            return CGSize(width: 744.0, height: 1133.0)
        case .iPhoneDuo:
            return CGSize(width: 466.0, height: 678.0)
        case let .unknown(screenSize, _, _, _):
            return screenSize
        }
    }
    
    public var screenCornerRadius: CGFloat {
        switch self {
            case .iPhoneX, .iPhoneXSMax:
                return 39.0
            case .iPhoneXr:
                return 41.5
            case .iPhone12Mini:
                return 44.0
            case .iPhone12, .iPhone13, .iPhone13Pro, .iPhone14ProZoomed:
                return 47.0 + UIScreenPixel
            case .iPhone12ProMax, .iPhone13ProMax, .iPhone14ProMaxZoomed:
                return 53.0 + UIScreenPixel
            case .iPhone14Pro, .iPhone14ProMax:
                return 55.0
            case .iPhone16Pro, .iPhone16ProMax, .iPhone18Pro, .iPhone18ProMax:
                return 62.0
            case .iPhoneAir:
                return 62.0
            case .iPhoneDuo:
                // Measured from the simulator's screen masks: the unfolded screen's corners (the folded
                // screen's outer corners are about 58pt, its hinge side about 6pt).
                return 55.0
            case let .unknown(_, _, _, screenCornerRadius):
                return screenCornerRadius
            default:
                return 0.0
        }
    }
    
    func safeInsets(inLandscape: Bool) -> UIEdgeInsets {
        switch self {
            case .iPhoneX, .iPhoneXSMax, .iPhoneXr, .iPhone14ProZoomed, .iPhone14ProMaxZoomed:
                return inLandscape ? UIEdgeInsets(top: 0.0, left: 44.0, bottom: 0.0, right: 44.0) : UIEdgeInsets(top: 44.0, left: 0.0, bottom: 0.0, right: 0.0)
            case .iPhone12Mini, .iPhone12, .iPhone12ProMax, .iPhone13Mini, .iPhone13, .iPhone13Pro, .iPhone13ProMax:
                return inLandscape ? UIEdgeInsets(top: 0.0, left: 47.0, bottom: 0.0, right: 47.0) : UIEdgeInsets(top: 44.0, left: 0.0, bottom: 0.0, right: 0.0)
            case .iPhone14Pro, .iPhone14ProMax, .iPhone16Pro, .iPhone16ProMax, .iPhone18Pro, .iPhone18ProMax:
                return inLandscape ? UIEdgeInsets(top: 0.0, left: 59.0, bottom: 0.0, right: 59.0) : UIEdgeInsets(top: 44.0, left: 0.0, bottom: 0.0, right: 0.0)
            case .iPhoneAir:
                return inLandscape ? UIEdgeInsets(top: 0.0, left: 68.0, bottom: 0.0, right: 68.0) : UIEdgeInsets(top: 68.0, left: 0.0, bottom: 0.0, right: 0.0)
            default:
                return UIEdgeInsets.zero
        }
    }
    
    public func onScreenNavigationHeight(inLandscape: Bool, systemOnScreenNavigationHeight: CGFloat?) -> CGFloat? {
        switch self {
        case .iPhoneX, .iPhoneXSMax, .iPhoneXr, .iPhone12Mini, .iPhone12, .iPhone12ProMax, .iPhone13Mini, .iPhone13, .iPhone13Pro, .iPhone13ProMax, .iPhone14Pro, .iPhone14ProMax, .iPhone16Pro, .iPhone16ProMax, .iPhoneAir, .iPhoneDuo, .iPhone18Pro, .iPhone18ProMax:
            if #available(iOS 26.0, *) {
                return 20.0
            } else {
                return inLandscape ? 21.0 : 34.0
            }
        case .iPhone14ProZoomed:
            return inLandscape ? 21.0 : 28.0
        case .iPhone14ProMaxZoomed:
            return inLandscape ? 21.0 : 31.0
        case .iPadPro3rdGen, .iPadPro11Inch:
            return 21.0
        case .iPad, .iPadPro, .iPadPro10Inch, .iPadMini, .iPadMini6thGen:
            if let systemOnScreenNavigationHeight = systemOnScreenNavigationHeight, !systemOnScreenNavigationHeight.isZero {
                return 21.0
            } else {
                return nil
            }
        case let .unknown(_, _, onScreenNavigationHeight, _):
            return onScreenNavigationHeight
        default:
            return nil
        }
    }
    
    func statusBarHeight(for size: CGSize) -> CGFloat? {
        let value = self.statusBarHeight
        if self.type == .tablet {
            return value
        } else {
            if size.width < size.height {
                return value
            } else {
                return nil
            }
        }
    }
    
    var statusBarHeight: CGFloat {
        switch self {
            case .iPhone14Pro, .iPhone14ProMax:
                return 54.0
            case .iPhone14ProMaxZoomed:
                return 47.0
            case .iPhone16Pro, .iPhone16ProMax, .iPhone18Pro, .iPhone18ProMax:
                return 54.0
            case .iPhoneAir:
                return 59.0
            case .iPhoneX, .iPhoneXSMax, .iPhoneXr, .iPhone12Mini, .iPhone12, .iPhone12ProMax, .iPhone13Mini, .iPhone13, .iPhone13Pro, .iPhone13ProMax:
                return 44.0
            case .iPadPro11Inch, .iPadPro3rdGen, .iPadMini, .iPadMini6thGen:
                return 24.0
            case let .unknown(_, statusBarHeight, _, _):
                return statusBarHeight
            default:
                return 20.0
        }
    }
    
    public func keyboardHeight(inLandscape: Bool) -> CGFloat {
        var keyboardHeight = _keyboardHeight(inLandscape: inLandscape)
        if #available(iOS 26.0, *) {
            if !inLandscape {
                keyboardHeight -= 1.0
            }
        }
        return keyboardHeight
    }
    
    private func _keyboardHeight(inLandscape: Bool) -> CGFloat {
        if inLandscape {
            switch self {
            case .iPhone4, .iPhone5:
                return 162.0
            case .iPhone6, .iPhone6Plus:
                return 163.0
            case .iPhoneX, .iPhoneXSMax, .iPhoneXr, .iPhone12Mini, .iPhone12, .iPhone12ProMax, .iPhone13Mini, .iPhone13, .iPhone13Pro, .iPhone13ProMax, .iPhone14Pro, .iPhone14ProZoomed, .iPhone14ProMax, .iPhone14ProMaxZoomed, .iPhone16Pro, .iPhone16ProMax, .iPhone18Pro, .iPhone18ProMax:
                return 172.0
            case .iPhoneAir:
                return 172.0
            case .iPad, .iPad102Inch, .iPadPro10Inch:
                return 348.0
            case .iPadPro11Inch, .iPadMini, .iPadMini6thGen:
                return 368.0
            case .iPadPro:
                return 421.0
            case .iPadPro3rdGen:
                return 441.0
            case .iPhoneDuo:
                return 172.0
            case .unknown:
                return 216.0
            }
        } else {
            switch self {
                case .iPhone4, .iPhone5, .iPhone6:
                    return 216.0
                case .iPhone6Plus:
                    return 226.0
                case .iPhoneX, .iPhone12Mini, .iPhone12, .iPhone13Mini, .iPhone13, .iPhone13Pro, .iPhone14Pro, .iPhone14ProZoomed, .iPhone14ProMaxZoomed, .iPhone16Pro, .iPhone18Pro:
                    return 292.0
                case .iPhoneAir:
                    return 292.0
                case .iPhoneXSMax, .iPhoneXr, .iPhone12ProMax, .iPhone13ProMax, .iPhone14ProMax, .iPhone16ProMax, .iPhone18ProMax:
                    return 302.0
                case .iPad, .iPad102Inch, .iPadPro10Inch:
                    return 263.0
                case .iPadPro11Inch:
                    return 283.0
                case .iPadPro, .iPadMini, .iPadMini6thGen:
                    return 328.0
                case .iPadPro3rdGen:
                    return 348.0
                case .iPhoneDuo:
                    return 292.0
                case .unknown:
                    return 216.0
            }
        }
    }
    
    func predictiveInputHeight(inLandscape: Bool) -> CGFloat {
        if inLandscape {
            switch self {
                case .iPhone4, .iPhone5, .iPhone6, .iPhone6Plus, .iPhoneX, .iPhoneXSMax, .iPhoneXr, .iPhone12Mini, .iPhone12, .iPhone12ProMax, .iPhone13Mini, .iPhone13, .iPhone13Pro, .iPhone13ProMax, .iPhone14Pro, .iPhone14ProZoomed, .iPhone14ProMax, .iPhone14ProMaxZoomed, .iPhone16Pro, .iPhone16ProMax, .iPhoneAir, .iPhoneDuo, .iPhone18Pro, .iPhone18ProMax:
                    return 37.0
                case .iPad, .iPad102Inch, .iPadPro10Inch, .iPadPro11Inch, .iPadPro, .iPadPro3rdGen, .iPadMini, .iPadMini6thGen:
                    return 50.0
                case .unknown:
                    return 37.0
            }
        } else {
            switch self {
                case .iPhone4, .iPhone5:
                    return 37.0
                case .iPhone6, .iPhoneX, .iPhoneXSMax, .iPhoneXr, .iPhone12Mini, .iPhone12, .iPhone12ProMax, .iPhone13Mini, .iPhone13, .iPhone13Pro, .iPhone13ProMax, .iPhone14Pro, .iPhone14ProZoomed, .iPhone14ProMax, .iPhone14ProMaxZoomed, .iPhone16Pro, .iPhone16ProMax, .iPhoneAir, .iPhoneDuo, .iPhone18Pro, .iPhone18ProMax:
                    return 44.0
                case .iPhone6Plus:
                    return 45.0
                case .iPad, .iPad102Inch, .iPadPro10Inch, .iPadPro11Inch, .iPadPro, .iPadPro3rdGen, .iPadMini, .iPadMini6thGen:
                    return 50.0
                case .unknown:
                    return 44.0
            }
        }
    }
    
    public func standardInputHeight(inLandscape: Bool) -> CGFloat {
        return self.keyboardHeight(inLandscape: inLandscape) + predictiveInputHeight(inLandscape: inLandscape)
    }
    
    /// A screen's top cutout: its frame in the screen's points and the radius of its bottom corners.
    public struct Cutout: Equatable {
        public let frame: CGRect
        /// Half the height for a Dynamic Island (a capsule). A notch's bottom corners are larger than that: its sides run
        /// straight up into the screen's edge.
        public let bottomCornerRadius: CGFloat

        public init(frame: CGRect, bottomCornerRadius: CGFloat) {
            self.frame = frame
            self.bottomCornerRadius = bottomCornerRadius
        }
    }

    /// The top cutout of the phone this runs on (`cutout(modelIdentifier:)` for the running model).
    public var cutout: Cutout? {
        return self.cutout(modelIdentifier: DeviceMetrics.currentModelIdentifier)
    }

    /// The top cutout of the model `modelIdentifier` on a screen of this profile's size. Display Zoom shrinks a phone's
    /// screen to another model's, and the profile matched by size can have another kind of cutout: a zoomed iPhone 16e
    /// (320 × 693) matches the zoomed iPhone 14 Pro, whose Dynamic Island would be drawn below the 16e's notch. So a model
    /// whose own profiles do not include this one has its own cutout, scaled to this screen's width; a model not known
    /// here has this profile's.
    func cutout(modelIdentifier: String?) -> Cutout? {
        let modelProfiles = modelIdentifier.map { DeviceMetrics.profiles(for: $0) } ?? []
        if let standardDevice = modelProfiles.first, !modelProfiles.contains(self) {
            guard let frame = standardDevice.cutoutFrame, let radius = standardDevice.cutoutBottomCornerRadius else {
                return nil
            }
            let factor = self.profileScreenSize.width / standardDevice.profileScreenSize.width
            return Cutout(frame: CGRect(x: frame.minX * factor, y: frame.minY * factor, width: frame.width * factor, height: frame.height * factor), bottomCornerRadius: radius * factor)
        }
        guard let frame = self.cutoutFrame, let radius = self.cutoutBottomCornerRadius else {
            return nil
        }
        return Cutout(frame: frame, bottomCornerRadius: radius)
    }

    /// The radius of the cutout's bottom corners (`Cutout.bottomCornerRadius`). A notch's, fitted to the simulators' screen
    /// masks (iOS 27, 2026-11-26), rounded up: within 0.2 pt RMS of the outline.
    var cutoutBottomCornerRadius: CGFloat? {
        switch self {
        case .iPhoneX, .iPhoneXSMax, .iPhone12, .iPhone12ProMax:
            return 22.5
        case .iPhone13, .iPhone13Pro, .iPhone13ProMax:
            return 23.0
        case .iPhone12Mini:
            return 24.0
        case .iPhone13Mini:
            return 25.0
        case .iPhoneXr:
            return 26.5
        default:
            return self.cutoutFrame.map { $0.height / 2.0 }
        }
    }

    /// A notch's frame is its body, below the flare where it meets the screen's edge: the simulators' `UIScreen._exclusionArea`
    /// (iOS 27, 2026-11-26), which matches their screen masks within 0.2 pt, except where noted. The widths before were
    /// the flare's, about 7 pt wider on each side than the body: the profile's island drawn there stuck out beside the
    /// notch.
    public var cutoutFrame: CGRect? {
        let size: CGSize
        let top: CGFloat
        switch self {
        case .iPhoneX:
            // iPhone X, XS, 11 Pro.
            size = CGSize(width: 209.0, height: 30.0)
            top = 0.0
        case .iPhoneXSMax:
            // iPhone XS Max, 11 Pro Max.
            size = CGSize(width: 628.0 / 3.0, height: 30.0)
            top = 0.0
        case .iPhoneXr:
            // iPhone XR, 11. The exclusion area is 2 pt narrower than the mask's notch: the narrower, so it stays inside.
            size = CGSize(width: 227.0, height: 32.0)
            top = 0.0
        case .iPhone12Mini:
            // The screen mask's (the exclusion area reads the 13 mini's).
            size = CGSize(width: 226.0, height: 103.0 / 3.0)
            top = 0.0
        case .iPhone12:
            // iPhone 12, 12 Pro. The screen mask's (the exclusion area reads the 13's).
            size = CGSize(width: 210.0, height: 32.0)
            top = 0.0
        case .iPhone12ProMax:
            // The screen mask's (the exclusion area reads the 13 Pro Max's).
            size = CGSize(width: 628.0 / 3.0, height: 32.0)
            top = 0.0
        case .iPhone13Mini:
            size = CGSize(width: 174.0, height: 112.0 / 3.0)
            top = 0.0
        case .iPhone13, .iPhone13Pro, .iPhone13ProMax:
            // iPhone 13, 13 Pro, 13 Pro Max, 14, 14 Plus, 16e, 17e.
            size = CGSize(width: 484.0 / 3.0, height: 101.0 / 3.0)
            top = 0.0
        case .iPhone14Pro, .iPhone14ProMax:
            size = CGSize(width: 126.0, height: 112.0 / 3.0)
            top = 11.0
        case .iPhone16Pro, .iPhone16ProMax:
            size = CGSize(width: 126.0, height: 112.0 / 3.0)
            top = 41.0 / 3.0
        case .iPhone18Pro:
            // The simulator's `UIScreen._exclusionArea` (read in lldb, 2026-11-11): {153.667, 14, 94.667, 36.667}.
            size = CGSize(width: 284.0 / 3.0, height: 110.0 / 3.0)
            top = 14.0
        case .iPhone18ProMax:
            // Temporarily use the iPhone 16 Pro Max cutout geometry (not measured: no simulator).
            size = CGSize(width: 126.0, height: 112.0 / 3.0)
            top = 41.0 / 3.0
        case .iPhoneAir:
            size = CGSize(width: 126.0, height: 112.0 / 3.0)
            top = 59.0 / 3.0
        case .iPhone14ProZoomed, .iPhone14ProMaxZoomed:
            let standardDevice: DeviceMetrics = self == .iPhone14ProZoomed ? .iPhone14Pro : .iPhone14ProMax
            guard let standardFrame = standardDevice.cutoutFrame else {
                return nil
            }
            let factor = self.profileScreenSize.width / standardDevice.profileScreenSize.width
            size = CGSize(width: standardFrame.width * factor, height: standardFrame.height * factor)
            top = standardFrame.minY * factor
        default:
            return nil
        }
        return CGRect(x: (self.profileScreenSize.width - size.width) / 2.0, y: top, width: size.width, height: size.height)
    }

    public var hasTopNotch: Bool {
        switch self {
            case .iPhoneX, .iPhoneXSMax, .iPhoneXr, .iPhone12Mini, .iPhone12, .iPhone12ProMax, .iPhone13Mini, .iPhone13, .iPhone13Pro, .iPhone13ProMax:
                return true
            default:
                return false
        }
    }

    public var hasDynamicIsland: Bool {
        switch self {
            case .iPhone14Pro, .iPhone14ProZoomed, .iPhone14ProMax, .iPhone14ProMaxZoomed, .iPhone16Pro, .iPhone16ProMax, .iPhoneAir, .iPhone18Pro, .iPhone18ProMax:
                return true
            default:
                return false
        }
    }
    
    public var showAppBadge: Bool {
        // The minis are left out as they were while they matched the iPhone X by screen size.
        switch self {
        case .iPhoneX, .iPhone12Mini, .iPhone13Mini:
            return false
        default:
            return self.hasTopNotch
        }
    }
}

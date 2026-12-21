import Foundation
import Metal

/// Where the GPU encoder runs, and where its shaders are.
public enum TinyASRGPUSupport {
    /// The shader library's file name in the app's `ChatInputDictationGPUShaders` bundle.
    public static let libraryFileName = "TinyASRGPU.metallib"

    /// iOS/iPadOS 26 or later (macOS 26 for the host tests) on a Metal 4 device (its matrix multiply), but not in a
    /// Mac Catalyst app or an iOS app on a Mac, nor in the simulator (whose SDK has no Metal 4 family).
    public static func isSupported(device: MTLDevice) -> Bool {
        #if targetEnvironment(macCatalyst) || targetEnvironment(simulator)
        return false
        #else
        guard #available(iOS 26.0, macOS 26.0, *) else {
            return false
        }
        if ProcessInfo.processInfo.isiOSAppOnMac {
            return false
        }
        return device.supportsFamily(.metal4)
        #endif
    }

    /// The shader library in `bundle`, if it has one.
    public static func libraryURL(in bundle: Bundle) -> URL? {
        let name = (TinyASRGPUSupport.libraryFileName as NSString).deletingPathExtension
        return bundle.url(forResource: name, withExtension: "metallib")
    }
}

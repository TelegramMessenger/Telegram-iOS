import Foundation
import Metal

private final class ProfileBundleMarker: NSObject {
}

private var profileMetalLibraryValue: MTLLibrary?
private let profileMetalLibraryLock = NSLock()

/// The module's shaders (`MetalResources/`), from `ProfileScreenBundle.bundle` beside the module's code. Any thread: the
/// gift drops' pipelines are built off the main thread during the profile's open (`profileGiftDropWarmUp`).
func profileMetalLibrary(device: MTLDevice) -> MTLLibrary? {
    profileMetalLibraryLock.lock()
    defer {
        profileMetalLibraryLock.unlock()
    }
    if let profileMetalLibraryValue {
        return profileMetalLibraryValue
    }
    let mainBundle = Bundle(for: ProfileBundleMarker.self)
    guard let path = mainBundle.path(forResource: "ProfileScreenBundle", ofType: "bundle"), let bundle = Bundle(path: path) else {
        return nil
    }
    guard let library = try? device.makeDefaultLibrary(bundle: bundle) else {
        return nil
    }
    profileMetalLibraryValue = library
    return library
}

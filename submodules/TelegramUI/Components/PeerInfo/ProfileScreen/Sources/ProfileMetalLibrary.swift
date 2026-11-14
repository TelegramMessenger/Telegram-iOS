import Foundation
import Metal

private final class ProfileBundleMarker: NSObject {
}

private var profileMetalLibraryValue: MTLLibrary?

/// The module's shaders (`MetalResources/`), from `ProfileScreenBundle.bundle` beside the module's code.
func profileMetalLibrary(device: MTLDevice) -> MTLLibrary? {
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

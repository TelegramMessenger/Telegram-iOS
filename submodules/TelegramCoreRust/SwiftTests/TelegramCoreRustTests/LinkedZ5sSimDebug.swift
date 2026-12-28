#if RUST_REFERENCE
import Foundation
import SimBindRules
import SwiftSignalKit
@testable import TelegramCore

func observeLinkedZ5sSimDebug(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    UserDefaults.standard.register(defaults: input["saved"] as! [String: String])
    let values: [Any] = [
        SimBindDebug.uiOverride?.rawValue ?? "-",
        SimBindDebug.simulatedPrompt?.rawValue ?? "-",
        SimBindDebug.simulatedRole?.rawValue ?? "-"
    ]
    let signals: [Any] = [
        try host.first(SimBindDebug.uiOverrideSignal)?.rawValue ?? "-",
        try host.first(SimBindDebug.simulatedPromptSignal)?.rawValue ?? "-",
        try host.first(SimBindDebug.simulatedRoleSignal)?.rawValue ?? "-"
    ]
    return [values, signals] as [Any]
}
#endif

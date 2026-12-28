#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

func observeLinkedSecretInMedia(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var results: [Any] = []
    try secretInWithPostbox(host) { postbox in
        try secretInSetup(input, postbox: postbox, host: host)
        for step in input["steps"] as! [[String: Any]] {
            if step["do"] as! String == "stored" {
                let fields = step["location"] as! [NSNumber]
                let resource = CloudFileMediaResource(datacenterId: fields[0].intValue, volumeId: fields[1].int64Value, localId: fields[2].int32Value, secret: fields[3].int64Value, size: nil, fileReference: nil)
                postbox.mediaBox.dataQueue.sync {}
                var stored: Any = NSNull()
                if let path = postbox.mediaBox.completedResourcePath(resource), let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                    stored = secretInHex(data)
                }
                results.append(stored)
            } else if let result = try secretInStep(step, postbox: postbox, host: host, provider: SecretInProvider()) {
                results.append(result)
            }
        }
    }
    return results
}
#endif

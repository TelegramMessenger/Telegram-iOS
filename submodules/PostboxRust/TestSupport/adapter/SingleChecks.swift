import Foundation
@testable import Postbox

private struct SinglePathKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
}

func singleChecks(_ op: [Any]) -> [Any] {
    let path: [CodingKey] = [SinglePathKey(stringValue: op[2] as! String), SinglePathKey(intValue: op[3] as! Int)]
    let info = Dictionary(uniqueKeysWithValues: (op[4] as! [String: Any]).map { (CodingUserInfoKey(rawValue: $0.key)!, $0.value) })
    func observe(_ keys: [CodingKey], _ metadata: [CodingUserInfoKey: Any]) -> [Any] {
        return [keys.map(\.stringValue), keys.compactMap(\.intValue), Dictionary(uniqueKeysWithValues: metadata.map { ($0.key.rawValue, $0.value) })]
    }
    switch op[1] as? String {
    case "encode":
        let container = _AdaptedPostboxEncoder.SingleValueContainer(codingPath: path, userInfo: info)
        return observe(container.codingPath, container.userInfo)
    case "decode":
        let container = _AdaptedPostboxDecoder.SingleValueContainer(codingPath: path, userInfo: info)
        return observe(container.codingPath, container.userInfo)
    default:
        return []
    }
}

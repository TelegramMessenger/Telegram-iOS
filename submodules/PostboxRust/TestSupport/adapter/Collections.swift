import Foundation
@testable import Postbox

func collectionsProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "indices":
        let keys = op[2] as! [Int]
        let pairs = keys.enumerated().map { ($0.offset, $0.element) }
        return (op[3] as! [Int]).map { value -> [Any] in
            let plain: Any = binarySearch(keys, searchItem: value).map { $0 as Any } ?? NSNull()
            let projected: Any = binarySearch(pairs, extract: { $0.1 }, searchItem: value).map { $0 as Any } ?? NSNull()
            return [plain, projected, binaryInsertionIndex(keys, searchItem: value), binaryInsertionIndex(pairs, extract: { $0.1 }, searchItem: value), binaryInsertionIndexReverse(Array(keys.reversed()), searchItem: value)]
        }
    case "dictionary":
        var dict = SimpleDictionary<Int, Int>()
        var saved = dict
        var result: [Any] = []
        for row in op.dropFirst(2) {
            let args = row as! [Any]
            switch args[0] as! String {
            case "save": saved = dict
            case "put": dict[args[1] as! Int] = args[2] as? Int
            case "filter":
                if let changed = dict.filteredOut(keysIn: Set(args[1] as! [Int])) {
                    result.append(changed.map { [$0.0, $0.1] })
                } else {
                    result.append(NSNull())
                }
            default: fatalError()
            }
            result.append([dict.isEmpty, dict.count, dict.map { [$0.0, $0.1] }, dict.isEqual(other: saved, with: ==)] as [Any])
        }
        return result
    default: fatalError()
    }
}

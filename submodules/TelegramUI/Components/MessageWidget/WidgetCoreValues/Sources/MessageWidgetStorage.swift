import Foundation

/// SDK v1 §2.8 (V2b plan, Task 4): a widget's stored areas as the client keeps them, [key, value] in insertion order.
public struct MessageWidgetStorage: Equatable {
    public struct Entry: Equatable {
        public var key: String
        public var value: String

        public init(key: String, value: String) {
            self.key = key
            self.value = value
        }
    }

    public var local: [Entry]
    public var session: [Entry]

    public init(local: [Entry], session: [Entry]) {
        self.local = local
        self.session = session
    }

    public static let empty = MessageWidgetStorage(local: [], session: [])
}

public enum MessageWidgetStorageArea: String {
    case local
    case session
}

/// §3.2: the whole content of a storage area a task changed, as the widget left it at the task's end.
public struct MessageWidgetStorageCommit: Equatable {
    public let area: MessageWidgetStorageArea
    public let entries: [MessageWidgetStorage.Entry]

    public init(area: MessageWidgetStorageArea, entries: [MessageWidgetStorage.Entry]) {
        self.area = area
        self.entries = entries
    }
}

extension MessageWidgetStorage: Codable {}
extension MessageWidgetStorage.Entry: Codable {}
extension MessageWidgetStorageArea: Codable {}
extension MessageWidgetStorageCommit: Codable {}

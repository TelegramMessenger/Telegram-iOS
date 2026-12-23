import Foundation
import UIKit
import Display
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting

public struct NotificationSoundSettings {
    public var value: PeerMessageSound?
    
    public init(value: PeerMessageSound? = nil) {
        self.value = value
    }
}

import Foundation
import UIKit
import Display
import SwiftSignalKit
import Pasteboard
import ProfileModel
import SupportUserInfoScreen

/// A support account's note about the user (`PeerInfoScreenOpenSupportInfo.swift`): its editor and its copy.
final class ProfileSupportHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment
    private let editDisposable = MetaDisposable()

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    deinit {
        self.editDisposable.dispose()
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        let environment = self.environment
        switch action {
        case .editSupportInfo:
            if let peerId = environment.peerId(for: .user) {
                openSupportUserInfoEditor(context: environment.context, peerId: peerId, presentationData: environment.presentationData, controller: environment.viewController, disposable: self.editDisposable)
            }
        case .copySupportInfo:
            if let info = environment.data?.supportUserInfo {
                storeMessageTextInPasteboard(info.text, entities: info.entities)
                environment.toast(.copy(text: environment.presentationData.strings.Support_Info_Copied))
            }
        default:
            return false
        }
        return true
    }
}

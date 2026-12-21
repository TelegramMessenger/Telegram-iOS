import Foundation
import UIKit
import CarPlay
import SwiftSignalKit
import TelegramPresentationData

/// The CarPlay scene (`CPTemplateApplicationSceneSessionRoleApplication` in the scene manifest).
///
/// App Review requires a communication CarPlay app to set a root template. Ours is a tab bar:
/// - Chats: picking a chat hands its `conversationIdentifier` to Siri, which reads and replies
///   through the intents extension, so the car never shows message content.
/// - Calls: picking a recent call calls that peer back through CallKit.
/// - Frequent: the top peers, picked the same way as a chat.
@objc(CarPlaySceneDelegate) final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var chatListController: CarPlayChatListController?
    private var frequentController: CarPlayChatListController?
    private var callListController: CarPlayCallListController?

    private var appDelegate: AppDelegate? {
        return UIApplication.shared.delegate as? AppDelegate
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        guard let appDelegate = self.appDelegate else {
            return
        }
        appDelegate.hasActiveCarPlayScene.set(true)
        CarPlayImage.carTraits = interfaceController.carTraitCollection

        // One lock-state poll and account subscription for all tabs.
        let state = Promise<CarPlayAccountState>()
        state.set(CarPlayAccountState.signal(sharedContext: appDelegate.carPlaySharedContext))

        // The tab titles are needed at once: a tab without one shows its icon instead. The shared
        // context usually exists already; before it does, the titles start in English.
        var strings = defaultPresentationStrings
        let _ = (appDelegate.carPlaySharedContext |> take(1)).startStandalone(next: { sharedContext in
            strings = sharedContext.currentPresentationData.with { $0 }.strings
        })

        let chatListController = CarPlayChatListController(mode: .chats, state: state.get(), strings: strings)
        let frequentController = CarPlayChatListController(mode: .frequent, state: state.get(), strings: strings)
        let callListController = CarPlayCallListController(state: state.get(), strings: strings)
        self.chatListController = chatListController
        self.frequentController = frequentController
        self.callListController = callListController

        let tabBar = CPTabBarTemplate(templates: [chatListController.template, callListController.template, frequentController.template])
        interfaceController.setRootTemplate(tabBar, animated: false, completion: nil)
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        self.chatListController = nil
        self.frequentController = nil
        self.callListController = nil
        self.appDelegate?.hasActiveCarPlayScene.set(false)
    }
}

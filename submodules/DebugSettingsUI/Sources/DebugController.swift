import Foundation
import UIKit
import MessageWidget
import MessageWidgetStress
import Display
import SwiftSignalKit
import TelegramCore
import MessageWidget
import MtProtoKit
import MessageUI
import TelegramPresentationData
import TelegramUIPreferences
import FormScreen
import PresentationDataUtils
import OverlayStatusController
import AccountContext
import AppBundle
import ZipArchive
import WebKit
import InAppPurchaseManager
import TelegramVoip
import ComponentFlow
import AlertComponent
import AlertCheckComponent
import WalletContext
import CpuProfiler
import CrashReporting
import ContextUI
import ImageObjectSeparation
import ImageInpainting
import FaceScanScreen
import ChatInputDictation
import ChatMessageLocalTranscription
import TelegramNotices
import Metal
import CallVideoFilter
import SimBindRules
import SimBindingCore

@objc private final class DebugControllerMailComposeDelegate: NSObject, MFMailComposeViewControllerDelegate {
    public func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
        controller.dismiss(animated: true, completion: nil)
    }
}

private final class DebugControllerArguments {
    let sharedContext: SharedAccountContext
    let context: AccountContext?
    let mailComposeDelegate: DebugControllerMailComposeDelegate
    let presentController: (ViewController, ViewControllerPresentationArguments?) -> Void
    let pushController: (ViewController) -> Void
    let getRootController: () -> UIViewController?
    let getNavigationController: () -> NavigationController?
    var openLogs: () -> Void = {}
    var isTestingPasscodeMigration = false
    
    init(sharedContext: SharedAccountContext, context: AccountContext?, mailComposeDelegate: DebugControllerMailComposeDelegate, presentController: @escaping (ViewController, ViewControllerPresentationArguments?) -> Void, pushController: @escaping (ViewController) -> Void, getRootController: @escaping () -> UIViewController?, getNavigationController: @escaping () -> NavigationController?) {
        self.sharedContext = sharedContext
        self.context = context
        self.mailComposeDelegate = mailComposeDelegate
        self.presentController = presentController
        self.pushController = pushController
        self.getRootController = getRootController
        self.getNavigationController = getNavigationController
    }
}

private func presentPasscodeMigrationTest(arguments: DebugControllerArguments) {
    guard arguments.sharedContext.applicationBindings.isMainApp, !arguments.isTestingPasscodeMigration else {
        return
    }

    let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
    let checkState = AlertCheckComponent.ExternalState()
    let actionsEnabled = ValuePromise<Bool>(true, ignoreRepeated: true)
    var hasSelectedPasscode = false
    let test: (PostboxAccessChallengeData) -> Void = { challenge in
        guard !hasSelectedPasscode, !arguments.isTestingPasscodeMigration else {
            return
        }
        hasSelectedPasscode = true
        arguments.isTestingPasscodeMigration = true
        actionsEnabled.set(false)
        let isLocked = checkState.value

        let signal = updatePresentationPasscodeSettingsInteractively(accountManager: arguments.sharedContext.accountManager, { _ in
            return .defaultSettings
        })
        |> mapToSignalPromotingError { _ -> Signal<Never, Error> in
            return arguments.sharedContext.accountManager._internalTestPasscodeMigration(challenge, prepare: { commitAndCrash in
                try _internalResetLocalSecretsForPasscodeMigrationTest(then: commitAndCrash)
            }, crash: {
                try arguments.sharedContext.appLockContext._internalCrashForPasscodeMigrationTest(isLocked: isLocked)
            })
        }
        let _ = (signal
        |> deliverOnMainQueue).start(error: { error in
            arguments.isTestingPasscodeMigration = false
            let controller = textAlertController(sharedContext: arguments.sharedContext, title: "Test Passcode Migration Failed", text: "Preparation failed. Local passcode or wallet data may already have been removed.\n\n\(error.localizedDescription)", actions: [
                TextAlertAction(type: .genericAction, title: presentationData.strings.Common_OK, action: {})
            ])
            arguments.presentController(controller, nil)
        })
    }

    let controller = AlertScreen(
        configuration: AlertScreen.Configuration(actionAlignment: .vertical),
        content: [
            AnyComponentWithIdentity(id: "title", component: AnyComponent(AlertTitleComponent(title: "test passcode migration"))),
            AnyComponentWithIdentity(id: "lock", component: AnyComponent(AlertCheckComponent(title: "Lock on next launch", initialValue: true, externalState: checkState)))
        ],
        actions: [
            .init(title: "6-digits (123456)", action: {
                test(.numericalPassword(value: "123456"))
            }, isEnabled: actionsEnabled.get()),
            .init(title: "4-digits (1234)", action: {
                test(.numericalPassword(value: "1234"))
            }, isEnabled: actionsEnabled.get()),
            .init(title: "alphanumeric (qwerty)", action: {
                test(.plaintextPassword(value: "qwerty"))
            }, isEnabled: actionsEnabled.get()),
            .init(title: presentationData.strings.Common_Cancel, isEnabled: actionsEnabled.get())
        ],
        updatedPresentationData: (presentationData, arguments.sharedContext.presentationData)
    )
    arguments.presentController(controller, nil)
}

private extension ExperimentalUISettings.VideoMessageCameraMode {
    var debugTitle: String {
        switch self {
        case .legacy:
            return "Legacy"
        case .vga:
            return "VGA (640×480)"
        case .hdBilinear:
            return "HD · Bilinear"
        case .hdLanczos:
            return "HD · Lanczos"
        }
    }
}

private enum DebugControllerItemTag: Hashable {
    case sendLogs
}

private final class DebugLogsContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds, insets: UIEdgeInsets(top: -4.0, left: 0.0, bottom: -4.0, right: 0.0))
    }
}

private enum DebugLogDestination {
    case telegram
    case email
}

private enum DebugLogAction {
    case sendLogs
    case sendOneLog
    case sendShareLogs
    case sendGroupCallLogs
    case sendNotificationLogs
    case sendCriticalLogs
    case sendAllLogs
    case sendStorageStats

    var title: String {
        switch self {
        case .sendLogs: return "Logs"
        case .sendOneLog: return "Latest Logs"
        case .sendShareLogs: return "Share Logs"
        case .sendGroupCallLogs: return "Group Call Logs"
        case .sendNotificationLogs: return "Notification Logs"
        case .sendCriticalLogs: return "Critical Logs"
        case .sendAllLogs: return "All Logs"
        case .sendStorageStats: return "Storage Stats"
        }
    }

    var textLayout: ContextMenuActionItemTextLayout {
        switch self {
        case .sendLogs, .sendShareLogs, .sendGroupCallLogs, .sendNotificationLogs:
            return .secondLineWithValue("Up to 40 MB")
        case .sendOneLog:
            return .secondLineWithValue("Up to 4 MB")
        case .sendCriticalLogs, .sendAllLogs, .sendStorageStats:
            return .singleLine
        }
    }

    func perform(arguments: DebugControllerArguments, destination: DebugLogDestination) {
        switch self {
        case .sendLogs:
            let _ = (Logger.shared.collectLogs()
            |> deliverOnMainQueue).start(next: { logs in

                if destination == .telegram, let context = arguments.context, context.sharedContext.applicationBindings.isMainApp {
                    let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled]))
                    controller.peerSelected = { [weak controller] peer, _ in
                        let peerId = peer.id

                        if let strongController = controller {
                            strongController.dismiss()

                            let lineFeed = "\n".data(using: .utf8)!
                            var rawLogData: Data = Data()
                            for (name, path) in logs {
                                if !rawLogData.isEmpty {
                                    rawLogData.append(lineFeed)
                                    rawLogData.append(lineFeed)
                                }

                                rawLogData.append("------ File: \(name) ------\n".data(using: .utf8)!)

                                if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                                    rawLogData.append(data)
                                }
                            }

                            let tempSource = EngineTempBox.shared.tempFile(fileName: "Log.txt")
                            let tempZip = EngineTempBox.shared.tempFile(fileName: "destination.zip")

                            let _ = try? rawLogData.write(to: URL(fileURLWithPath: tempSource.path))

                            SSZipArchive.createZipFile(atPath: tempZip.path, withFilesAtPaths: [tempSource.path])

                            guard let gzippedData = try? Data(contentsOf: URL(fileURLWithPath: tempZip.path)) else {
                                return
                            }

                            EngineTempBox.shared.dispose(tempSource)
                            EngineTempBox.shared.dispose(tempZip)

                            let id = Int64.random(in: Int64.min ... Int64.max)
                            let fileResource = LocalFileMediaResource(fileId: id, size: Int64(gzippedData.count), isSecretRelated: false)
                            context.engine.resources.storeResourceData(id: EngineMediaResource.Id(fileResource.id), data: gzippedData)

                            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: fileResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/text", size: Int64(gzippedData.count), attributes: [.FileName(fileName: "Log-iOS-Full.txt.zip")], alternativeRepresentations: [])
                            let message: EnqueueMessage = .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])

                            let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [message]).start()
                        }
                    }
                    arguments.pushController(controller)
                }
                if destination == .email {
                    let composeController = MFMailComposeViewController()
                    composeController.mailComposeDelegate = arguments.mailComposeDelegate
                    composeController.setSubject("Telegram Logs")
                    for (name, path) in logs {
                        if let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) {
                            composeController.addAttachmentData(data, mimeType: "application/text", fileName: name)
                        }
                    }
                    arguments.getRootController()?.present(composeController, animated: true, completion: nil)
                }

            })
        case .sendOneLog:
            let _ = (Logger.shared.collectLogs()
                |> deliverOnMainQueue).start(next: { logs in

                    if destination == .telegram, let context = arguments.context, context.sharedContext.applicationBindings.isMainApp {
                        let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled]))
                        controller.peerSelected = { [weak controller] peer, _ in
                            let peerId = peer.id

                            if let strongController = controller {
                                strongController.dismiss()

                                let lineFeed = "\n".data(using: .utf8)!
                                var logData: Data = Data()

                                var latestLogs: [(String, String)] = []
                                if logs.count < 2 {
                                    latestLogs = logs
                                } else {
                                    for i in (logs.count - 2) ..< logs.count {
                                        latestLogs.append(logs[i])
                                    }
                                }

                                for (name, path) in latestLogs {
                                    if !logData.isEmpty {
                                        logData.append(lineFeed)
                                        logData.append(lineFeed)
                                    }

                                    logData.append("------ File: \(name) ------\n".data(using: .utf8)!)

                                    if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                                        logData.append(data)
                                    }
                                }

                                let id = Int64.random(in: Int64.min ... Int64.max)
                                let fileResource = LocalFileMediaResource(fileId: id, size: Int64(logData.count), isSecretRelated: false)
                                context.engine.resources.storeResourceData(id: EngineMediaResource.Id(fileResource.id), data: logData)

                                let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: fileResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/text", size: Int64(logData.count), attributes: [.FileName(fileName: "Log-iOS-Short.txt")], alternativeRepresentations: [])
                                let message: EnqueueMessage = .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])

                                let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [message]).start()
                            }
                        }
                        arguments.pushController(controller)
                    }

                    if destination == .email {
                        let composeController = MFMailComposeViewController()
                        composeController.mailComposeDelegate = arguments.mailComposeDelegate
                        composeController.setSubject("Telegram Logs")
                        for (name, path) in logs {
                            if let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) {
                                composeController.addAttachmentData(data, mimeType: "application/text", fileName: name)
                            }
                        }
                        arguments.getRootController()?.present(composeController, animated: true, completion: nil)
                    }

                })
        case .sendShareLogs:
            let _ = (Logger.shared.collectLogs(prefix: "/logs/share-logs")
            |> deliverOnMainQueue).start(next: { logs in

                if destination == .telegram, let context = arguments.context, context.sharedContext.applicationBindings.isMainApp {
                    let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled]))
                    controller.peerSelected = { [weak controller] peer, _ in
                        let peerId = peer.id

                        if let strongController = controller {
                            strongController.dismiss()

                            let lineFeed = "\n".data(using: .utf8)!
                            var rawLogData: Data = Data()
                            for (name, path) in logs {
                                if !rawLogData.isEmpty {
                                    rawLogData.append(lineFeed)
                                    rawLogData.append(lineFeed)
                                }

                                rawLogData.append("------ File: \(name) ------\n".data(using: .utf8)!)

                                if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                                    rawLogData.append(data)
                                }
                            }

                            let tempSource = EngineTempBox.shared.tempFile(fileName: "Log.txt")
                            let tempZip = EngineTempBox.shared.tempFile(fileName: "destination.zip")

                            let _ = try? rawLogData.write(to: URL(fileURLWithPath: tempSource.path))

                            SSZipArchive.createZipFile(atPath: tempZip.path, withFilesAtPaths: [tempSource.path])

                            guard let gzippedData = try? Data(contentsOf: URL(fileURLWithPath: tempZip.path)) else {
                                return
                            }

                            EngineTempBox.shared.dispose(tempSource)
                            EngineTempBox.shared.dispose(tempZip)

                            let id = Int64.random(in: Int64.min ... Int64.max)
                            let fileResource = LocalFileMediaResource(fileId: id, size: Int64(gzippedData.count), isSecretRelated: false)
                            context.engine.resources.storeResourceData(id: EngineMediaResource.Id(fileResource.id), data: gzippedData)

                            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: fileResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/text", size: Int64(gzippedData.count), attributes: [.FileName(fileName: "Log-iOS-Full.txt.zip")], alternativeRepresentations: [])
                            let message: EnqueueMessage = .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])

                            let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [message]).start()
                        }
                    }
                    arguments.pushController(controller)
                }
                if destination == .email {
                    let composeController = MFMailComposeViewController()
                    composeController.mailComposeDelegate = arguments.mailComposeDelegate
                    composeController.setSubject("Telegram Logs")
                    for (name, path) in logs {
                        if let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) {
                            composeController.addAttachmentData(data, mimeType: "application/text", fileName: name)
                        }
                    }
                    arguments.getRootController()?.present(composeController, animated: true, completion: nil)
                }

            })
        case .sendGroupCallLogs:
            let _ = (Logger.shared.collectLogs(basePath: arguments.context!.account.basePath + "/group-calls")
            |> deliverOnMainQueue).start(next: { logs in

                if destination == .telegram, let context = arguments.context, context.sharedContext.applicationBindings.isMainApp {
                    let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled]))
                    controller.peerSelected = { [weak controller] peer, _ in
                        let peerId = peer.id

                        if let strongController = controller {
                            strongController.dismiss()

                            let lineFeed = "\n".data(using: .utf8)!
                            var rawLogData: Data = Data()
                            for (name, path) in logs {
                                if !rawLogData.isEmpty {
                                    rawLogData.append(lineFeed)
                                    rawLogData.append(lineFeed)
                                }

                                rawLogData.append("------ File: \(name) ------\n".data(using: .utf8)!)

                                if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                                    rawLogData.append(data)
                                }
                            }

                            let tempSource = EngineTempBox.shared.tempFile(fileName: "Log.txt")
                            let tempZip = EngineTempBox.shared.tempFile(fileName: "destination.zip")

                            let _ = try? rawLogData.write(to: URL(fileURLWithPath: tempSource.path))

                            SSZipArchive.createZipFile(atPath: tempZip.path, withFilesAtPaths: [tempSource.path])

                            guard let gzippedData = try? Data(contentsOf: URL(fileURLWithPath: tempZip.path)) else {
                                return
                            }

                            EngineTempBox.shared.dispose(tempSource)
                            EngineTempBox.shared.dispose(tempZip)

                            let id = Int64.random(in: Int64.min ... Int64.max)
                            let fileResource = LocalFileMediaResource(fileId: id, size: Int64(gzippedData.count), isSecretRelated: false)
                            context.engine.resources.storeResourceData(id: EngineMediaResource.Id(fileResource.id), data: gzippedData)

                            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: fileResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/text", size: Int64(gzippedData.count), attributes: [.FileName(fileName: "Log-iOS-Full.txt.zip")], alternativeRepresentations: [])
                            let message: EnqueueMessage = .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])

                            let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [message]).start()
                        }
                    }
                    arguments.pushController(controller)
                }
                if destination == .email {
                    let composeController = MFMailComposeViewController()
                    composeController.mailComposeDelegate = arguments.mailComposeDelegate
                    composeController.setSubject("Telegram Logs")
                    for (name, path) in logs {
                        if let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) {
                            composeController.addAttachmentData(data, mimeType: "application/text", fileName: name)
                        }
                    }
                    arguments.getRootController()?.present(composeController, animated: true, completion: nil)
                }

            })
        case .sendNotificationLogs:
            let logsPath = arguments.sharedContext.basePath + "/logs/notification-logs"
            let _ = (Logger(rootPath: logsPath, basePath: logsPath).collectLogs()
                |> deliverOnMainQueue).start(next: { logs in

                if destination == .telegram, let context = arguments.context, context.sharedContext.applicationBindings.isMainApp {
                    let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled]))
                    controller.peerSelected = { [weak controller] peer, _ in
                        let peerId = peer.id

                        if let strongController = controller {
                            strongController.dismiss()

                            let lineFeed = "\n".data(using: .utf8)!
                            var rawLogData: Data = Data()
                            for (name, path) in logs {
                                if !rawLogData.isEmpty {
                                    rawLogData.append(lineFeed)
                                    rawLogData.append(lineFeed)
                                }

                                rawLogData.append("------ File: \(name) ------\n".data(using: .utf8)!)

                                if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                                    rawLogData.append(data)
                                }
                            }

                            let tempSource = EngineTempBox.shared.tempFile(fileName: "Log.txt")
                            let tempZip = EngineTempBox.shared.tempFile(fileName: "destination.zip")

                            let _ = try? rawLogData.write(to: URL(fileURLWithPath: tempSource.path))

                            SSZipArchive.createZipFile(atPath: tempZip.path, withFilesAtPaths: [tempSource.path])

                            guard let gzippedData = try? Data(contentsOf: URL(fileURLWithPath: tempZip.path)) else {
                                return
                            }

                            EngineTempBox.shared.dispose(tempSource)
                            EngineTempBox.shared.dispose(tempZip)

                            let id = Int64.random(in: Int64.min ... Int64.max)
                            let fileResource = LocalFileMediaResource(fileId: id, size: Int64(gzippedData.count), isSecretRelated: false)
                            context.engine.resources.storeResourceData(id: EngineMediaResource.Id(fileResource.id), data: gzippedData)

                            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: fileResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/text", size: Int64(gzippedData.count), attributes: [.FileName(fileName: "Log-iOS-Full.txt.zip")], alternativeRepresentations: [])
                            let message: EnqueueMessage = .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])

                            let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [message]).start()
                        }
                    }
                    arguments.pushController(controller)
                }
                if destination == .email {
                    let composeController = MFMailComposeViewController()
                    composeController.mailComposeDelegate = arguments.mailComposeDelegate
                    composeController.setSubject("Telegram Logs")
                    for (name, path) in logs {
                        if let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) {
                            composeController.addAttachmentData(data, mimeType: "application/text", fileName: name)
                        }
                    }
                    arguments.getRootController()?.present(composeController, animated: true, completion: nil)
                }

            })
        case .sendCriticalLogs:
            let _ = (Logger.shared.collectShortLogFiles()
                |> deliverOnMainQueue).start(next: { logs in

                    if destination == .telegram, let context = arguments.context, context.sharedContext.applicationBindings.isMainApp {
                        let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled]))
                        controller.peerSelected = { [weak controller] peer, _ in
                            let peerId = peer.id

                            if let strongController = controller {
                                strongController.dismiss()

                                let messages = logs.map { (name, path) -> EnqueueMessage in
                                    let id = Int64.random(in: Int64.min ... Int64.max)
                                    let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileReferenceMediaResource(localFilePath: path, randomId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/text", size: nil, attributes: [.FileName(fileName: name)], alternativeRepresentations: [])
                                    return .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                                }
                                let _ = enqueueMessages(account: context.account, peerId: peerId, messages: messages).start()
                            }
                        }
                        arguments.pushController(controller)
                    }

                    if destination == .email {
                        let composeController = MFMailComposeViewController()
                        composeController.mailComposeDelegate = arguments.mailComposeDelegate
                        composeController.setSubject("Telegram Logs")
                        for (name, path) in logs {
                            if let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) {
                                composeController.addAttachmentData(data, mimeType: "application/text", fileName: name)
                            }
                        }
                        arguments.getRootController()?.present(composeController, animated: true, completion: nil)
                    }
                })
        case .sendAllLogs:
            let logTypes: [String] = [
                "app-logs",
                "broadcast-logs",
                "siri-logs",
                "widget-logs",
                "notificationcontent-logs",
                "notification-logs"
            ]

            var logByType: [Signal<(type: String, logs: [(String, String)]), NoError>] = []
            for type in logTypes {
                let logsPath = arguments.sharedContext.basePath + "/logs/\(type)"
                logByType.append(Logger(rootPath: logsPath, basePath: logsPath).collectLogs()
                |> map { result -> (type: String, logs: [(String, String)]) in
                    return (type, result)
                })
            }

            let allLogs = combineLatest(logByType)

            let _ = (allLogs
            |> deliverOnMainQueue).start(next: { allLogs in

                if destination == .telegram, let context = arguments.context, context.sharedContext.applicationBindings.isMainApp {
                    let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled]))
                    controller.peerSelected = { [weak controller] peer, _ in
                        let peerId = peer.id

                        if let strongController = controller {
                            strongController.dismiss()

                            let lineFeed = "\n".data(using: .utf8)!

                            var tempSources: [EngineTempBox.File] = []
                            for (type, logItems) in allLogs {
                                let tempSource = EngineTempBox.shared.tempFile(fileName: "Log-\(type).txt")

                                var rawLogData: Data = Data()
                                for (name, path) in logItems {
                                    if !rawLogData.isEmpty {
                                        rawLogData.append(lineFeed)
                                        rawLogData.append(lineFeed)
                                    }

                                    rawLogData.append("------ File: \(name) ------\n".data(using: .utf8)!)

                                    if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                                        rawLogData.append(data)
                                    }
                                }

                                let _ = try? rawLogData.write(to: URL(fileURLWithPath: tempSource.path))
                                tempSources.append(tempSource)
                            }

                            let tempZip = EngineTempBox.shared.tempFile(fileName: "destination.zip")
                            SSZipArchive.createZipFile(atPath: tempZip.path, withFilesAtPaths: tempSources.map(\.path))

                            guard let gzippedData = try? Data(contentsOf: URL(fileURLWithPath: tempZip.path)) else {
                                return
                            }

                            tempSources.forEach(EngineTempBox.shared.dispose)
                            EngineTempBox.shared.dispose(tempZip)

                            let id = Int64.random(in: Int64.min ... Int64.max)
                            let fileResource = LocalFileMediaResource(fileId: id, size: Int64(gzippedData.count), isSecretRelated: false)
                            context.engine.resources.storeResourceData(id: EngineMediaResource.Id(fileResource.id), data: gzippedData)

                            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: fileResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/zip", size: Int64(gzippedData.count), attributes: [.FileName(fileName: "Log-iOS-All.txt.zip")], alternativeRepresentations: [])
                            let message: EnqueueMessage = .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])

                            let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [message]).start()
                        }
                    }
                    arguments.pushController(controller)
                }

            })
        case .sendStorageStats:
            guard let context = arguments.context, context.sharedContext.applicationBindings.isMainApp else {
                return
            }

            let allStats: Signal<Data, NoError> = Signal { subscriber in
                DispatchQueue.global().async {
                    let log = collectRawStorageUsageReport(containerPath: context.sharedContext.applicationBindings.containerPath)
                    subscriber.putNext(log.data(using: .utf8) ?? Data())
                }

                return EmptyDisposable
            }

            let _ = (allStats
            |> deliverOnMainQueue).start(next: { allStatsData in

                if destination == .telegram, let context = arguments.context, context.sharedContext.applicationBindings.isMainApp {
                    let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled]))
                    controller.peerSelected = { [weak controller] peer, _ in
                        let peerId = peer.id

                        if let strongController = controller {
                            strongController.dismiss()

                            let id = Int64.random(in: Int64.min ... Int64.max)
                            let fileResource = LocalFileMediaResource(fileId: id, size: Int64(allStatsData.count), isSecretRelated: false)
                            context.engine.resources.storeResourceData(id: EngineMediaResource.Id(fileResource.id), data: allStatsData)

                            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: fileResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/zip", size: Int64(allStatsData.count), attributes: [.FileName(fileName: "StorageReport.txt")], alternativeRepresentations: [])
                            let message: EnqueueMessage = .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])

                            let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [message]).start()
                        }
                    }
                    arguments.pushController(controller)
                }

            })
        }
    }
}

private enum DebugControllerSection: Int32 {
    case appInfo
    case logs
    case simBinding
    case speedLimit
    case accounts
    case resetApp
    case sticker
    case experiments
    case translation
    case videoExperiments2
    case info
    case profiling
}

private enum DebugControllerEntry: Comparable {
    case testStickerImport(PresentationTheme)
    case logsHeader(PresentationTheme)
    case logsInfo(PresentationTheme)
    case simBindingHeader
    case simPlanStatusCheck
    case simPlanStatusInfo
    case simulateSimFreeze(Bool)
    /// The simulated role's title (`SimBindDebugRole` exists in DEBUG builds only).
    case simulateSimRole(String)
    /// SIM binding Part 3's simulations (DEBUG builds): the values' titles, since their types exist in DEBUG builds only.
    case simBindingUI(String)
    case simulateSimCheck(String)
    case simulatePrompt(String)
    case simulateLimited(Bool)
    case simulateSmsCapability(Bool)
    case simDiagnostics(String)
    case simDiagnosticsQueue(Int)
    case simulateSimFreezeInfo
    case speedLimitHeader
    case simulateSpeedLimit(Bool)
    case simulateSpeedLimitInfo
    case resetAppHeader(PresentationTheme)
    case experimentsHeader(PresentationTheme)
    case sendLogs(PresentationTheme)
    case accounts(PresentationTheme)
    case logToFile(PresentationTheme, Bool)
    case logToConsole(PresentationTheme, Bool)
    case redactSensitiveData(PresentationTheme, Bool)
    case crashReports
    case keepChatNavigationStack(PresentationTheme, Bool)
    case skipReadHistory(PresentationTheme, Bool)
    case alwaysDisplayTyping(Bool)
    case debugRatingLayout(Bool)
    case crashOnSlowQueries(PresentationTheme, Bool)
    case crashOnMemoryPressure(PresentationTheme, Bool)
    case clearTips(PresentationTheme)
    case resetNotifications
    case crash(PresentationTheme)
    case testPasscodeMigration
    case fillLocalSavedMessageCache
    case resetDatabase(PresentationTheme)
    case resetDatabaseAndCache(PresentationTheme)
    case resetHoles(PresentationTheme)
    case resetTagHoles
    case reindexUnread(PresentationTheme)
    case resetCacheIndex
    case reindexCache
    case resetBiometricsData(PresentationTheme)
    case resetWebViewCache(PresentationTheme)
    case optimizeDatabase(PresentationTheme)
    case photoPreview(PresentationTheme, Bool)
    case knockoutWallpaper(PresentationTheme, Bool)
    case experimentalCompatibility(Bool)
    case enableDebugDataDisplay(Bool)
    case fakeGlass(Bool)
    case forceClearGlass(Bool)
    case debugRipple(Bool)
    case inputDecTextBackend(Bool)
    case inputDecEngineEditor(Bool)
    case coreListChatBackend(Bool)
    case coreListScrollTrace(Bool)
    case springSendAnimation(Bool)
    case chatCompanion(Bool)
    case fakeWalletTransfers(Bool)
    case chatMediaEditorLegacy(Bool)
    case insertWidgetConformanceSet
    case insertWidgetGames
    case mediaGridLegacy(Bool)
    case sharedMediaGridLegacy(Bool)
    case runWidgetStressKit(production: Bool)
    case showWidgetWalletWindow
    case widgetExtensionSelfTest
    case widgetsInExtension(Bool)
    case widgetEngine(Int32)
    case openWidgetProfilePage
    case profileLegacy(Bool)
    case mediaPanelPinchZoomDisabled(Bool)
    case chatListLegacy(Bool)
    case settingsV2(Bool)
    case storyLegacyVideoWriter(Bool)
    case chatLegacyVideoWriter(Bool)
    case chatSideListLegacy(Bool)
    case respectSystemMicrophone(Bool)
    case useModernVideoMessagePipeline(Bool)
    case videoMessageCameraMode(ExperimentalUISettings.VideoMessageCameraMode)
    case browserExperiment(Bool)
    case allForumsHaveTabs(Bool)
    case enableReactionOverrides(Bool)
    case compressedEmojiCache(Bool)
    case storiesJpegExperiment(Bool)
    case checkSerializedData(Bool)
    case enableQuickReactionSwitch(Bool)
    case disableReloginTokens(Bool)
    case experimentalCallMute(Bool)
    case groupCallCustomEngine(Bool)
    case callVideoDebugControls(Bool)
    case groupCallScreenShareAsCamera(Bool)
    case groupCallAv1ScreenSharing(Bool)
    case groupCallDredLoss(Int32?)
    case callDred(Bool?)
    case callVideoFilterPreset(CallVideoFilterPreset?)
    case callVideoSharpening(Int32?)
    case callVideoSharpeningStrength(Float)
    case callVideoSuperResolution(Bool?)
    case callVideoSuperResolutionReport
    case dualVideoMessages(Bool)
    case groupCallSmoothScreenShare(Bool)
    case groupCallSteadyVideoTiming(Bool)
    case playerV2(Bool)
    case devRequests(Bool)
    case enableUpdates(Bool)
    case concurrentAudioSession(Bool)
    case pwa(Bool)
    case enableLocalTranslation(Bool)
    case formGallery
    case speechModels
    case deleteLocalTranscriptions
    case recordDictationAudio(Bool)
    case sendDictationAudio(Int)
    case speechGPUEncoder(Bool)
    case speechRetranscribe(Bool)
    case disableVideoAspectScaling(Bool)
    case enableNetworkFramework(Bool)
    case enableNetworkExperiments(Bool)
    case rustMTProtoEngine(Bool)
    case networkEngineInfo(String)
    case ptsTotalLimitOverride(Int32?)
    case useLeanSyncCore(LeanSyncCoreVariant?)
    case provedHistoryIndexSwiftRules(Bool)
    case provedHistoryWritesSwift(Bool)
    case exportSyncRecording
    case restorePurchases(PresentationTheme)
    case removeDownloadedModels
    case logTranslationRecognition(Bool)
    case resetTranslationStates
    case hostInfo(PresentationTheme, String)
    case versionInfo(PresentationTheme)
    case collectCpuProfile
    case sendProfileLogs

    var section: Int32 {
        switch self {
        case .testStickerImport:
            return DebugControllerSection.sticker.rawValue
        case .logsHeader, .logsInfo, .sendLogs:
            return DebugControllerSection.logs.rawValue
        case .simBindingHeader, .simPlanStatusCheck, .simPlanStatusInfo, .simulateSimFreeze, .simulateSimRole, .simBindingUI, .simulateSimCheck, .simulatePrompt, .simulateLimited, .simulateSmsCapability, .simDiagnostics, .simDiagnosticsQueue, .simulateSimFreezeInfo:
            return DebugControllerSection.simBinding.rawValue
        case .speedLimitHeader, .simulateSpeedLimit, .simulateSpeedLimitInfo:
            return DebugControllerSection.speedLimit.rawValue
        case .accounts:
            return DebugControllerSection.accounts.rawValue
        case .crashReports:
            return DebugControllerSection.logs.rawValue
        case .logToFile, .logToConsole, .redactSensitiveData:
            return DebugControllerSection.logs.rawValue
        case .resetAppHeader, .resetDatabase, .resetDatabaseAndCache, .clearTips, .resetNotifications, .fillLocalSavedMessageCache, .resetHoles, .resetTagHoles, .reindexUnread, .resetCacheIndex, .reindexCache, .optimizeDatabase, .restorePurchases, .removeDownloadedModels, .resetWebViewCache:
            return DebugControllerSection.resetApp.rawValue
        case .experimentsHeader, .keepChatNavigationStack, .skipReadHistory, .alwaysDisplayTyping, .debugRatingLayout, .crashOnSlowQueries, .crashOnMemoryPressure:
            return DebugControllerSection.experiments.rawValue
        case .crash, .resetBiometricsData, .photoPreview, .knockoutWallpaper, .compressedEmojiCache, .storiesJpegExperiment, .checkSerializedData, .enableQuickReactionSwitch, .experimentalCompatibility, .enableDebugDataDisplay, .fakeGlass, .forceClearGlass, .debugRipple, .inputDecEngineEditor, .coreListChatBackend, .coreListScrollTrace, .respectSystemMicrophone, .useModernVideoMessagePipeline, .videoMessageCameraMode, .browserExperiment, .allForumsHaveTabs, .enableReactionOverrides, .disableReloginTokens, .experimentalCallMute, .groupCallCustomEngine, .callVideoDebugControls, .groupCallScreenShareAsCamera, .groupCallAv1ScreenSharing, .groupCallDredLoss, .callDred, .callVideoFilterPreset, .callVideoSharpening, .callVideoSharpeningStrength, .callVideoSuperResolution, .callVideoSuperResolutionReport, .dualVideoMessages, .groupCallSmoothScreenShare, .groupCallSteadyVideoTiming, .playerV2, .devRequests, .enableUpdates, .pwa, .enableLocalTranslation, .formGallery, .speechModels, .deleteLocalTranscriptions, .recordDictationAudio, .sendDictationAudio, .speechGPUEncoder, .speechRetranscribe, .testPasscodeMigration, .concurrentAudioSession:
            return DebugControllerSection.experiments.rawValue
        case .inputDecTextBackend, .springSendAnimation, .chatCompanion, .fakeWalletTransfers, .chatMediaEditorLegacy, .insertWidgetConformanceSet, .insertWidgetGames, .mediaGridLegacy, .sharedMediaGridLegacy, .storyLegacyVideoWriter, .chatLegacyVideoWriter, .chatSideListLegacy, .runWidgetStressKit, .showWidgetWalletWindow, .widgetExtensionSelfTest, .widgetsInExtension, .widgetEngine, .openWidgetProfilePage, .profileLegacy, .mediaPanelPinchZoomDisabled, .chatListLegacy, .settingsV2:
            return DebugControllerSection.experiments.rawValue
        case .logTranslationRecognition, .resetTranslationStates:
            return DebugControllerSection.translation.rawValue
        case .disableVideoAspectScaling, .enableNetworkFramework, .enableNetworkExperiments, .rustMTProtoEngine, .networkEngineInfo, .ptsTotalLimitOverride, .useLeanSyncCore, .exportSyncRecording, .provedHistoryIndexSwiftRules, .provedHistoryWritesSwift:
            return DebugControllerSection.videoExperiments2.rawValue
        case .versionInfo:
            return DebugControllerSection.appInfo.rawValue
        case .hostInfo:
            return DebugControllerSection.info.rawValue
        case .collectCpuProfile, .sendProfileLogs:
            return DebugControllerSection.profiling.rawValue
        }
    }

    var stableId: Int {
        switch self {
        case .testStickerImport:
            return 0
        case .logsHeader:
            return -2
        case .logsInfo:
            return 13
        case .resetAppHeader:
            return 14
        case .experimentsHeader:
            return 17
        case .sendLogs:
            return 1
        case .accounts:
            return -3
        case .logToFile:
            return 10
        case .logToConsole:
            return 11
        case .redactSensitiveData:
            return 12
        case .crashReports:
            return 2
        case .resetWebViewCache:
            return 71
        case .keepChatNavigationStack:
            return 18
        case .skipReadHistory:
            return 19
        case .alwaysDisplayTyping:
            return 20
        case .debugRatingLayout:
            return 21
        case .coreListChatBackend:
            return 22
        case .coreListScrollTrace:
            // Appended right after `coreListChatBackend`, in the same section; see the ordering note at
            // `inputDecTextBackend`.
            return 23
        case .respectSystemMicrophone:
            return 24
        case .useModernVideoMessagePipeline:
            return 25
        case .videoMessageCameraMode:
            return 26
        case .crashOnSlowQueries:
            return 27
        case .crashOnMemoryPressure:
            return 28
        case .clearTips:
            return 29
        case .resetNotifications:
            return 30
        case .crash:
            return 31
        case .testPasscodeMigration:
            return 32
        case .fillLocalSavedMessageCache:
            return 33
        case .resetDatabase:
            return 34
        case .resetDatabaseAndCache:
            return 35
        case .resetHoles:
            return 36
        case .resetTagHoles:
            return 37
        case .reindexUnread:
            return 38
        case .resetCacheIndex:
            return 39
        case .reindexCache:
            return 40
        case .resetBiometricsData:
            return 41
        case .optimizeDatabase:
            return 42
        case .photoPreview:
            return 43
        case .knockoutWallpaper:
            return 44
        case .experimentalCompatibility:
            return 45
        case .enableDebugDataDisplay:
            return 46
        case .fakeGlass:
            return 47
        case .forceClearGlass:
            return 48
        case .debugRipple:
            return 49
        case .inputDecEngineEditor:
            return 50
        case .browserExperiment:
            return 51
        case .allForumsHaveTabs:
            return 52
        case .enableReactionOverrides:
            return 53
        case .restorePurchases:
            return 54
        case .removeDownloadedModels:
            return 113
        case .logTranslationRecognition:
            return 68
        case .resetTranslationStates:
            return 69
        case .compressedEmojiCache:
            return 55
        case .storiesJpegExperiment:
            return 56
        case .disableReloginTokens:
            return 57
        case .checkSerializedData:
            return 58
        case .enableQuickReactionSwitch:
            return 59
        case .experimentalCallMute:
            return 61
        case .groupCallCustomEngine:
            return 62
        case .callVideoDebugControls:
            return 114
        case .groupCallScreenShareAsCamera:
            return 115
        case .groupCallAv1ScreenSharing:
            // Appended right after `groupCallScreenShareAsCamera` (115); 116 to 120 are taken (two equal ids crash the
            // list's merge).
            return 121
        case .groupCallDredLoss:
            // Appended right after `groupCallAv1ScreenSharing` (121).
            return 122
        case .callDred:
            // Appended right after `groupCallDredLoss` (122).
            return 123
        case .callVideoFilterPreset:
            // Appended right after `callDred` (123).
            return 124
        case .callVideoSharpening:
            return 125
        case .callVideoSharpeningStrength:
            return 126
        case .callVideoSuperResolution:
            return 127
        case .callVideoSuperResolutionReport:
            return 128
        case .mediaPanelPinchZoomDisabled:
            // Appended after the highest used id (128, `callVideoSuperResolutionReport`).
            return 129
        case .dualVideoMessages:
            // Appended after the highest used id (129, `mediaPanelPinchZoomDisabled`), on iOS 17 and later.
            return 130
        case .groupCallSmoothScreenShare:
            // Appended after `dualVideoMessages` (130), last in its section, above the highest used id (136,
            // `simulateSpeedLimitInfo`): two equal ids crash the list's merge.
            return 137
        case .groupCallSteadyVideoTiming:
            // Right after `groupCallSmoothScreenShare`.
            return 138
        case .playerV2:
            return 63
        case .devRequests:
            return 64
        case .pwa:
            return 65
        case .enableLocalTranslation:
            return 66
        case .enableUpdates:
            return 67
        case .inputDecTextBackend:
            // After `enableUpdates`, where it is appended. Entries are appended in increasing order
            // (`<`: section, then `sortIndex`, which is the stableId here), so an id must match the
            // position the entry is appended at.
            return 72
        case .springSendAnimation:
            // Appended right after `inputDecTextBackend`; see the ordering note above.
            return 73
        case .fakeWalletTransfers:
            // Appended right after `springSendAnimation`; see the ordering note above.
            return 74
        case .chatMediaEditorLegacy:
            return 75
        case .insertWidgetConformanceSet:
            return 76
        case .chatCompanion:
            // Appended right after `insertWidgetConformanceSet`; see the ordering note above.
            return 77
        case .insertWidgetGames:
            return 78
        case .mediaGridLegacy:
            return 79
        case .sharedMediaGridLegacy:
            return 80
        case .storyLegacyVideoWriter:
            return 81
        case .chatLegacyVideoWriter:
            return 82
        case .chatSideListLegacy:
            return 83
        case let .runWidgetStressKit(production):
            return production ? 85 : 84
        case .showWidgetWalletWindow:
            return 86
        case .widgetExtensionSelfTest:
            return 87
        case .widgetsInExtension:
            return 88
        case .widgetEngine:
            return 89
        case .openWidgetProfilePage:
            // Appended right after `widgetEngine`, before 104 in the same section.
            return 90
        case .profileLegacy:
            // Was `profileV2` (the opt-in before v2 became the default), in the same place. Appended right after
            // `openWidgetProfilePage`; see the ordering note above.
            return 91
        case .chatListLegacy:
            // Was `chatListV2` (the opt-in before v2 became the default), in the same place. Appended right after `profileLegacy` (then `profileV2`; 92 was "Chat: voice dictation", now Speech to Text's Live Text While
            // Recording); see the ordering note above.
            return 93
        case .settingsV2:
            // Appended right after `chatListLegacy` (then `chatListV2`); see the ordering note above.
            return 94
        case .formGallery:
            // Appended right after `settingsV2`, before `speechModels`: 95 was "Force SpeechAnalyzer" (removed
            // 2026-11-25), the one free id there, as 96 and 97 are taken; see the ordering note above.
            return 95
        case .speechModels:
            // After `settingsV2` (95 was "Force SpeechAnalyzer", removed 2026-11-25; now `formGallery`); see the
            // ordering note above.
            return 96
        case .concurrentAudioSession:
            // Right after `speechModels`; see the ordering note above.
            return 97
        case .deleteLocalTranscriptions:
            // After `concurrentAudioSession`; see the ordering note above.
            return 98
        case .recordDictationAudio:
            // After `deleteLocalTranscriptions`; see the ordering note above.
            return 99
        case .sendDictationAudio:
            // After `recordDictationAudio`; see the ordering note above.
            return 100
        case .speechGPUEncoder:
            // After `sendDictationAudio`; see the ordering note above.
            return 101
        case .speechRetranscribe:
            // After `speechGPUEncoder`; see the ordering note above.
            return 102
        case .disableVideoAspectScaling:
            return 104
        case .enableNetworkFramework:
            return 105
        case .enableNetworkExperiments:
            return 106
        case .rustMTProtoEngine:
            return 107
        case .networkEngineInfo:
            return 108
        case .ptsTotalLimitOverride:
            // Appended right after `networkEngineInfo`, in the same section: the id must sort after 108 there
            // (see `inputDecTextBackend`). 109 is `hostInfo`, 111 and 112 are taken.
            return 110
        case .useLeanSyncCore:
            // Appended right after `ptsTotalLimitOverride`, in the same section: after 110 there; 111-115 are taken
            // (114 and 115 by `callVideoDebugControls` and `groupCallScreenShareAsCamera`: two equal ids crash the
            // list's merge, as opening Debug Settings did once both were merged).
            return 116
        case .exportSyncRecording:
            // Right after `useLeanSyncCore`, in the same section.
            return 117
        case .provedHistoryIndexSwiftRules:
            // After `exportSyncRecording`, in the same section; 118-130 are taken (124 by `callVideoFilterPreset`: two
            // equal ids crash the list's merge).
            return 131
        case .provedHistoryWritesSwift:
            // After `provedHistoryIndexSwiftRules`, last in the same section (104-110, 116, 117, 131); 132 is
            // `simulateSimFreeze` and 133-138 are taken: two equal ids crash the list's merge, as opening Debug Settings
            // did once both were merged.
            return 139
        case .simBindingHeader:
            return 118
        case .simPlanStatusCheck:
            return 119
        case .simPlanStatusInfo:
            return 120
        case .simulateSimFreeze:
            // Appended after the highest used id (131, `provedHistoryIndexSwiftRules`): two equal ids crash the list's merge.
            return 132
        case .simulateSimRole:
            // After the highest used id (139, `provedHistoryWritesSwift`): two equal ids crash the list's merge. Its place
            // between the switch and its info text is `sortIndex`'s.
            return 140
        case .simBindingUI:
            // Part 3's rows take the ids after the highest in use (140): two equal ids crash the list's merge.
            return 141
        case .simulateSimCheck:
            return 142
        case .simulatePrompt:
            return 143
        case .simulateLimited:
            return 144
        case .simulateSmsCapability:
            return 145
        case .simDiagnostics:
            // Part 4's rows take the ids after the highest in use (145): two equal ids crash the list's merge.
            return 146
        case .simDiagnosticsQueue:
            return 147
        case .simulateSimFreezeInfo:
            return 133
        case .speedLimitHeader:
            return 134
        case .simulateSpeedLimit:
            return 135
        case .simulateSpeedLimitInfo:
            return 136
        case .hostInfo:
            return 109
        case .versionInfo:
            return -4
        case .collectCpuProfile:
            return 111
        case .sendProfileLogs:
            return 112
        }
    }

    private var sortIndex: Int {
        switch self {
        case .resetAppHeader: return 0
        case .clearTips: return 1
        case .resetDatabase: return 2
        case .resetDatabaseAndCache: return 3
        case .resetNotifications: return 4
        case .fillLocalSavedMessageCache: return 5
        case .resetHoles: return 6
        case .resetTagHoles: return 7
        case .reindexUnread: return 8
        case .resetCacheIndex: return 9
        case .reindexCache: return 10
        case .optimizeDatabase: return 11
        case .restorePurchases: return 12
        case .removeDownloadedModels: return 13
        case .resetWebViewCache: return 14
        // After the role (140), Part 3's rows (141-145) and Part 4's (146, 147), which sit between the switch (132) and
        // this text but have the next free ids.
        case .simulateSimFreezeInfo: return 148
        default: return self.stableId
        }
    }

    static func <(lhs: DebugControllerEntry, rhs: DebugControllerEntry) -> Bool {
        if lhs.section != rhs.section {
            return lhs.section < rhs.section
        }
        return lhs.sortIndex < rhs.sortIndex
    }

    /// The form section the entry is drawn in: its section's, except for the rows after a text that sits between rows
    /// (a form section ends at its footer), which start a section of their own.
    var formSectionId: AnyHashable {
        switch self {
        case .simulateSimFreeze, .simulateSimRole, .simBindingUI, .simulateSimCheck, .simulatePrompt, .simulateLimited, .simulateSmsCapability, .simDiagnostics, .simDiagnosticsQueue, .simulateSimFreezeInfo, .ptsTotalLimitOverride, .useLeanSyncCore, .exportSyncRecording, .provedHistoryIndexSwiftRules, .provedHistoryWritesSwift:
            return AnyHashable("\(self.section).after")
        default:
            return AnyHashable(self.section)
        }
    }

    func formElement(presentationData: PresentationData, arguments: DebugControllerArguments) -> FormElement {
        switch self {
        case .testStickerImport:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Simulate Stickers Import", style: .generic, action: {
                guard let context = arguments.context else {
                    return
                }
                if let url = getAppBundle().url(forResource: "importstickers", withExtension: "json"), let data = try? Data(contentsOf: url) {
                    let dataType = "org.telegram.third-party.stickerset"
                    if #available(iOS 10.0, *) {
                        UIPasteboard.general.setItems([[dataType: data]], options: [UIPasteboard.OptionsKey.localOnly: true, UIPasteboard.OptionsKey.expirationDate: NSDate(timeIntervalSinceNow: 60)])
                    } else {
                        UIPasteboard.general.setData(data, forPasteboardType: dataType)
                    }
                    context.sharedContext.openResolvedUrl(.importStickers, context: context, urlContext: .generic, navigationController: arguments.getNavigationController(), forceExternal: false, forceUpdate: false, openPeer: { _, _ in }, sendFile: nil, sendSticker: nil, sendEmoji: nil, requestMessageActionUrlAuth: nil, joinVoiceChat: nil, present: { c, a in arguments.presentController(c, a as? ViewControllerPresentationArguments) }, dismissInput: {}, contentContext: nil, progress: nil, completion: nil)
                }
            }))))
        case .logsHeader:
            return .header("LOGS")
        case .logsInfo:
            return .footer(.plain("When enabled, your message text and other sensitive information are excluded from logs."))
        case .simBindingHeader:
            return .header("SIM BINDING")
        case .simPlanStatusCheck:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "SIM Plan Check", style: .generic, action: {
                guard let context = arguments.context else {
                    return
                }
                presentSimPlanStatusCheck(context: context, present: { controller in
                    arguments.presentController(controller, nil)
                })
            }))))
        case .simPlanStatusInfo:
            return .footer(.plain("Asks iOS whether this iPhone has an active mobile plan for your number, as India's SIM binding requires. iOS 27 or later."))
        case let .simulateSimFreeze(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Simulate SIM Freeze", isOn: value, isEnabled: true, updated: { value in
                #if DEBUG
                SimBindDebug.simulatesFreeze = value
                #endif
            }))))
        case let .simulateSimRole(title):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Simulated SIM Role", value: title, icon: nil, titleIcon: nil, action: {
                #if DEBUG
                // Server, This Device, Another Device, No Main Device, and around.
                let roles: [SimBindDebugRole?] = [nil] + SimBindDebugRole.allCases.map { Optional($0) }
                let index = roles.firstIndex(where: { $0 == SimBindDebug.simulatedRole }) ?? 0
                SimBindDebug.simulatedRole = roles[(index + 1) % roles.count]
                #endif
            }))))
        case let .simBindingUI(title):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "SIM Binding UI", value: title, icon: nil, titleIcon: nil, action: {
                #if DEBUG
                // Server, On, On + Native, and around.
                let values: [SimBindDebugUI?] = [nil] + SimBindDebugUI.allCases.map { Optional($0) }
                let index = values.firstIndex(where: { $0 == SimBindDebug.uiOverride }) ?? 0
                SimBindDebug.uiOverride = values[(index + 1) % values.count]
                #endif
            }))))
        case let .simulateSimCheck(title):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Simulated SIM Check", value: title, icon: nil, titleIcon: nil, action: {
                #if DEBUG
                // Real, then each of iOS's answers, and around.
                let values: [SimBindDebugCheck?] = [nil] + SimBindDebugCheck.allCases.map { Optional($0) }
                let index = values.firstIndex(where: { $0 == SimBindingCoreDebug.simulatedCheck }) ?? 0
                SimBindingCoreDebug.simulatedCheck = values[(index + 1) % values.count]
                #endif
            }))))
        case let .simulatePrompt(title):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Simulated Prompt", value: title, icon: nil, titleIcon: nil, action: {
                #if DEBUG
                // Server, Permission, Warning, Bind, and around.
                let values: [SimBindPromptKind?] = [nil, .permission, .warning, .bind]
                let index = values.firstIndex(where: { $0 == SimBindDebug.simulatedPrompt }) ?? 0
                SimBindDebug.simulatedPrompt = values[(index + 1) % values.count]
                #endif
            }))))
        case let .simulateLimited(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Simulate Limited", isOn: value, isEnabled: true, updated: { value in
                #if DEBUG
                SimBindDebug.simulatesLimited = value
                #endif
            }))))
        case let .simulateSmsCapability(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Simulate SMS Capability", isOn: value, isEnabled: true, updated: { value in
                #if DEBUG
                SimBindingCoreDebug.simulatesSmsCapability = value
                #endif
            }))))
        case let .simDiagnostics(title):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "SIM Diagnostics", value: title, icon: nil, titleIcon: nil, action: {
                #if DEBUG
                // Server, On, and around.
                SimBindDebug.diagnosticsOverride = !SimBindDebug.diagnosticsOverride
                #endif
            }))))
        case let .simDiagnosticsQueue(count):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Diagnostics Queue", value: "\(count)", icon: nil, titleIcon: nil, action: {
            }))))
        case .simulateSimFreezeInfo:
            return .footer(.plain("Holds this account's requests as a session frozen for SIM binding is held, without asking the server, and shows the frozen screen. The role decides who confirms the SIM in the simulated state (Server: as the server last said), so each text of the screen can be seen. Turn the freeze off, then send the app to the background and back: the server's real state releases the requests and lifts the screen. SIM Binding UI turns SIM Verification, the prompts and the native binding on whatever the server says. Simulated SIM Check answers for iOS (from Not Authorized a tap asks a stand-in alert). Simulated Prompt and Simulate Limited are laid over the state, never saved; Simulate Limited parks sent messages at the gate without sending them. Simulate SMS Capability replaces the SMS composer with an alert. SIM Diagnostics On records and sends the diagnostics report whatever the server says (the server answers the state and keeps nothing for an account outside its cohort); Diagnostics Queue is how many events wait to be sent. All of these are kept across launches. Reports and flows still go to the real server."))
        case .speedLimitHeader:
            return .header("PREMIUM SPEED LIMIT")
        case let .simulateSpeedLimit(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Simulate Speed Limit", isOn: value, isEnabled: true, updated: { value in
                #if DEBUG
                NetworkSpeedLimitDebug.simulatesPremiumWait = value
                if value {
                    arguments.context?.account.network.resetNetworkSpeedLimitToasts()
                }
                #endif
            }))))
        case .simulateSpeedLimitInfo:
            return .footer(.plain("Answers every upload and download part once with FLOOD_PREMIUM_WAIT_0, as the server does for an account without Premium, and sends it at once. Turning it on lets each toast show again; then send or download a file in a chat."))
        case .resetAppHeader:
            return .header("RESET APP")
        case .experimentsHeader:
            return .header("EXPERIMENTAL SETTINGS")
        case .sendLogs:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: DebugControllerItemTag.sendLogs, kind: .action(FormAction(title: "Send Logs", style: .generic, action: {
                arguments.openLogs()
            }))))
        case .accounts:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Accounts", value: "", icon: nil, titleIcon: nil, action: {
                guard let context = arguments.context else {
                    return
                }
                arguments.pushController(debugAccountsController(context: context, accountManager: arguments.sharedContext.accountManager))
            }))))
        case let .logToFile(_, value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Log to File", isOn: value, isEnabled: true, updated: { value in
                let _ = updateLoggingSettings(accountManager: arguments.sharedContext.accountManager, {
                    $0.withUpdatedLogToFile(value)
                }).start()
            }))))
        case let .logToConsole(_, value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Log to Console", isOn: value, isEnabled: true, updated: { value in
                let _ = updateLoggingSettings(accountManager: arguments.sharedContext.accountManager, {
                    $0.withUpdatedLogToConsole(value)
                }).start()
            }))))
        case .crashReports:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Crash Logs", value: "", icon: nil, titleIcon: nil, action: {
                arguments.pushController(crashReportsController(sharedContext: arguments.sharedContext, context: arguments.context))
            }))))
        case let .redactSensitiveData(_, value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Remove Sensitive Data", isOn: value, isEnabled: true, updated: { value in
                let _ = updateLoggingSettings(accountManager: arguments.sharedContext.accountManager, {
                    $0.withUpdatedRedactSensitiveData(value)
                }).start()
            }))))
        case let .keepChatNavigationStack(_, value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Keep Chat Stack", isOn: value, isEnabled: true, updated: { value in
                let _ = updateExperimentalUISettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.keepChatNavigationStack = value
                    return settings
                }).start()
            }))))
        case let .skipReadHistory(_, value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Skip read history", isOn: value, isEnabled: true, updated: { value in
                let _ = updateExperimentalUISettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.skipReadHistory = value
                    return settings
                }).start()
            }))))
        case let .alwaysDisplayTyping(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Show Typing", isOn: value, isEnabled: true, updated: { value in
                let _ = updateExperimentalUISettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.alwaysDisplayTyping = value
                    return settings
                }).start()
            }))))
        case let .debugRatingLayout(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Rating Debug", isOn: value, isEnabled: true, updated: { value in
                let _ = updateExperimentalUISettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.debugRatingLayout = value
                    return settings
                }).start()
            }))))
        case let .crashOnSlowQueries(_, value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Crash when slow", isOn: value, isEnabled: true, updated: { value in
                let _ = updateExperimentalUISettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.crashOnLongQueries = value
                    return settings
                }).start()
            }))))
        case let .crashOnMemoryPressure(_, value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Crash on memory pressure", isOn: value, isEnabled: true, updated: { value in
                let _ = updateExperimentalUISettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.crashOnMemoryPressure = value
                    return settings
                }).start()
            }))))
        case .clearTips:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Clear Tips", style: .generic, action: {
                let _ = (arguments.sharedContext.accountManager.transaction { transaction -> Void in
                    transaction.clearNotices()
                }).start()
                if let context = arguments.context {
                    let _ = context.engine.itemCache.clear(collectionIds: [
                        Namespaces.CachedItemCollection.cachedPollResults,
                        Namespaces.CachedItemCollection.cachedStickerPacks
                    ]).start()

                    let _ = context.engine.peers.unmarkChatListFeaturedFiltersAsSeen()
                    let _ = ApplicationSpecificNotice.resetNewsPrompts(engine: context.engine).start()
                }
            }))))
        case let .logTranslationRecognition(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Log Language Recognition", isOn: value, isEnabled: true, updated: { value in
                let _ = updateExperimentalUISettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.logLanguageRecognition = value
                    return settings
                }).start()
            }))))
        case .resetTranslationStates:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Reset Translation States", style: .generic, action: {
                if let context = arguments.context {
                    let _ = context.engine.itemCache.clear(collectionIds: [
                        ApplicationSpecificItemCacheCollectionId.translationState
                    ]).start()
                }
            }))))
        case .resetNotifications:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Reset Notifications", style: .generic, action: {
                UIApplication.shared.unregisterForRemoteNotifications()
                
                if let context = arguments.context {
                    let controller = textAlertController(context: context, title: nil, text: "Now restart the app", actions: [TextAlertAction(type: .genericAction, title: "OK", action: {})])
                    arguments.presentController(controller, nil)
                }
            }))))
        case .crash:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Crash", style: .generic, action: {
                preconditionFailure()
            }))))
        case .testPasscodeMigration:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Test Passcode Migration", style: .destructive, action: {
                presentPasscodeMigrationTest(arguments: arguments)
            }))))
        case .fillLocalSavedMessageCache:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Reload Saved Messages", style: .generic, action: {
                guard let context = arguments.context else {
                    return
                }
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                arguments.presentController(controller, nil)
                let _ = (_internal_fillSavedMessageHistory(accountPeerId: context.account.peerId, postbox: context.account.postbox, network: context.account.network)
                |> deliverOnMainQueue).start(completed: {
                    controller.dismiss()
                })
            }))))
        case .resetDatabase:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Clear Database", style: .destructive, action: {
                guard let context = arguments.context else {
                    return
                }
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                let controller = AlertScreen(
                    configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                    text: "All secret chats will be lost.",
                    actions: [
                        .init(title: "Clear Database", type: .defaultDestructive, action: {
                            let databasePath = context.account.basePath + "/postbox/db"
                            let _ = try? FileManager.default.removeItem(atPath: databasePath)
                            exit(0)
                        }),
                        .init(title: presentationData.strings.Common_Cancel)
                    ],
                    updatedPresentationData: (presentationData, arguments.sharedContext.presentationData)
                )
                arguments.presentController(controller, nil)
            }))))
        case .resetDatabaseAndCache:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Clear Database and Cache", style: .destructive, action: {
                guard let context = arguments.context else {
                    return
                }
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                let controller = AlertScreen(
                    configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                    text: "All secret chats will be lost.",
                    actions: [
                        .init(title: "Clear Database", type: .defaultDestructive, action: {
                            let databasePath = context.account.basePath + "/postbox"
                            let _ = try? FileManager.default.removeItem(atPath: databasePath)
                            exit(0)
                        }),
                        .init(title: presentationData.strings.Common_Cancel)
                    ],
                    updatedPresentationData: (presentationData, arguments.sharedContext.presentationData)
                )
                arguments.presentController(controller, nil)
            }))))
        case .resetHoles:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Reset Holes", style: .destructive, action: {
                guard let context = arguments.context else {
                    return
                }
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                arguments.presentController(controller, nil)
                let _ = (context.engine.messages.debugAddHoles()
                |> deliverOnMainQueue).start(completed: {
                    controller.dismiss()
                })
            }))))
        case .resetTagHoles:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Reset Tag Holes", style: .destructive, action: {
                guard let context = arguments.context else {
                    return
                }
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                arguments.presentController(controller, nil)
                let _ = (context.engine.messages.debugResetTagHoles()
                |> deliverOnMainQueue).start(completed: {
                    controller.dismiss()
                })
            }))))
        case .reindexUnread:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Reindex Unread Counters", style: .destructive, action: {
                guard let context = arguments.context else {
                    return
                }
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                arguments.presentController(controller, nil)
                let _ = (context.engine.messages.debugReindexUnreadCounters()
                |> deliverOnMainQueue).start(completed: {
                    controller.dismiss()
                })
            }))))
        case .resetCacheIndex:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Reset Cache Index [!]", style: .destructive, action: {
                guard let context = arguments.context else {
                    return
                }
                
                context.engine.resources.resetStorageIndex()
            }))))
        case .reindexCache:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Reindex Cache", style: .destructive, action: {
                guard let context = arguments.context else {
                    return
                }
                
                var signal = context.engine.resources.reindexCacheInBackground(lowImpact: false)
                
                var cancelImpl: (() -> Void)?
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                let progressSignal = Signal<Never, NoError> { subscriber in
                    let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
                        cancelImpl?()
                    }))
                    arguments.presentController(controller, nil)
                    return ActionDisposable { [weak controller] in
                        Queue.mainQueue().async() {
                            controller?.dismiss()
                        }
                    }
                }
                |> runOn(Queue.mainQueue())
                |> delay(0.15, queue: Queue.mainQueue())
                let progressDisposable = progressSignal.start()
                
                let reindexDisposable = MetaDisposable()
                
                signal = signal
                |> afterDisposed {
                    Queue.mainQueue().async {
                        progressDisposable.dispose()
                    }
                }
                cancelImpl = {
                    reindexDisposable.set(nil)
                }
                reindexDisposable.set((signal
                |> deliverOnMainQueue).start(completed: {
                }))
            }))))
        case .resetBiometricsData:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Reset Biometrics Data", style: .destructive, action: {
                let _ = updatePresentationPasscodeSettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                    return settings.withUpdatedBiometricsDomainState(nil).withUpdatedShareBiometricsDomainState(nil)
                }).start()
            }))))
        case .resetWebViewCache:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Clear Web View Cache", style: .destructive, action: {
                WKWebsiteDataStore.default().removeData(ofTypes: [
                    WKWebsiteDataTypeDiskCache,
                    WKWebsiteDataTypeOfflineWebApplicationCache,
                    WKWebsiteDataTypeMemoryCache,
                    WKWebsiteDataTypeLocalStorage,
                    WKWebsiteDataTypeCookies,
                    WKWebsiteDataTypeSessionStorage,
                    WKWebsiteDataTypeIndexedDBDatabases,
                    WKWebsiteDataTypeWebSQLDatabases,
                    WKWebsiteDataTypeFetchCache,
                    WKWebsiteDataTypeServiceWorkerRegistrations
                ], modifiedSince: Date(timeIntervalSince1970: 0), completionHandler:{ })
            }))))
        case .removeDownloadedModels:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Remove Downloaded Models", style: .destructive, action: {
                removeDownloadedCutoutModel()
                removeDownloadedImageInpaintingModel()
                removeDownloadedAgeVerificationModels()
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                arguments.presentController(OverlayStatusController(theme: presentationData.theme, type: .success), nil)
            }))))
        case .optimizeDatabase:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Optimize Database", style: .generic, action: {
                guard let context = arguments.context else {
                    return
                }
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                arguments.presentController(controller, nil)
                let _ = (context.account.postbox.optimizeStorage()
                |> deliverOnMainQueue).start(completed: {
                    controller.dismiss()
                    
                    let controller = OverlayStatusController(theme: presentationData.theme, type: .success)
                    arguments.presentController(controller, nil)
                })
            }))))
        case let .photoPreview(_, value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Media Preview (Updated)", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.chatListPhotos = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .knockoutWallpaper(_, value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Knockout Wallpaper", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.knockoutWallpaper = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .experimentalCompatibility(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Experimental Compatibility", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.experimentalCompatibility = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .enableDebugDataDisplay(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Debug Data Display", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.enableDebugDataDisplay = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .fakeGlass(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Fake glass", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.fakeGlass = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .forceClearGlass(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Force clear glass", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.forceClearGlass = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .debugRipple(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Debug Ripple", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.debugRipple = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .widgetsInExtension(value):
            // The message widget runtime extension (design 2026-11-12, M4): widgets booted from now on run in it, for
            // comparison with the in-app path on one device. iOS 26 and later, a build that embeds it.
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Widgets in the runtime extension", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.widgetsInExtension = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .widgetEngine(value):
            // The message widget runtime's engine (replaceable-engine design §9) for widgets booted in the app from now
            // on: the server's key (JSC by default), QuickJS, or JavaScriptCore. The engine chosen is the engine run: where
            // JSC cannot run (its private functions missing) a widget on it fails to start, and the row says so.
            // Widgets in the runtime extension always run QuickJS. A tap moves to the next.
            let choices: Int32 = 3
            let titles = ["Server", "QuickJS", MessageWidgetEngine.jscAvailable ? "JSC" : "JSC (unavailable here)"]
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Widget engine", value: titles[Int(max(0, min(2, value)))], icon: nil, titleIcon: nil, action: {
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.widgetEngine = settings.widgetEngine + 1 < choices ? settings.widgetEngine + 1 : 0
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .inputDecEngineEditor(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Input V3", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.useInputDecEngine = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .inputDecTextBackend(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Text Field v2: InputDec backend", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.inputDecTextBackend = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .coreListChatBackend(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Chat: CoreList backend (PoC)", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.coreListChatBackend = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .coreListScrollTrace(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Chat: CoreList scroll trace", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.coreListScrollTrace = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .chatMediaEditorLegacy(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Chat: legacy media editor", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.chatMediaEditorLegacy = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .mediaGridLegacy(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Media picker: legacy grid", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.mediaGridLegacy = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .sharedMediaGridLegacy(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Shared media: legacy grid", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.sharedMediaGridLegacy = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .storyLegacyVideoWriter(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Stories: legacy video writer", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.storyLegacyVideoWriter = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .chatLegacyVideoWriter(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Chat videos: legacy video writer", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.chatLegacyVideoWriter = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .chatSideListLegacy(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Chat side list: legacy strip", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.chatSideListLegacy = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .chatListLegacy(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Chat list: legacy screen [Restart App]", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.chatListLegacy = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .settingsV2(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Settings v2 [Restart App]", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.settingsV2 = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .profileLegacy(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Profile: legacy screen", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.profileLegacy = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .mediaPanelPinchZoomDisabled(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Media panel pinch zoom: off", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.mediaPanelPinchZoomDisabled = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .dualVideoMessages(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Video Messages v2 (Dual)", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.dualVideoMessages = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .springSendAnimation(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Chat: spring send animation", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.springSendAnimation = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .chatCompanion(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Chat: companion", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.chatCompanion = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .fakeWalletTransfers(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Wallet: fake transfers", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.fakeWalletTransfers = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case .insertWidgetConformanceSet, .insertWidgetGames:
            let title: String
            let posts: () -> [EngineLocalWidgetPost]
            switch self {
            case .insertWidgetConformanceSet:
                title = "Insert widget conformance set"
                posts = widgetConformanceDebugPosts
            default:
                title = "Insert widget games"
                posts = widgetGamesDebugPosts
            }
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: title, style: .generic, action: {
                guard let context = arguments.context else {
                    return
                }
                // Local messages in Saved Messages (My Notes), in the order the test channel posts them; nothing is sent.
                let posts = posts()
                if posts.isEmpty {
                    return
                }
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                arguments.presentController(controller, nil)
                let _ = (context.engine.messages.debugInsertLocalWidgetMessages(peerId: context.account.peerId, posts: posts)
                |> deliverOnMainQueue).start(completed: {
                    controller.dismiss()
                })
            }))))
        case let .runWidgetStressKit(production):
            // widget-sandbox v0.3.0's renderer stress kit (packages/stress CLIENTS.md): run on a device, with no debugger
            // attached, low power mode off and the device cool; the run file is offered to share at the end. DEBUG builds
            // carry the kit; elsewhere the item does nothing.
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: production ? "Run widget stress kit (production)" : "Run widget stress kit (measure)", style: .generic, action: {
                guard let root = widgetStressDebugKitRoot(), let kit = try? MessageWidgetStressKit(root: root), let presenter = arguments.getRootController() else {
                    return
                }
                let controller = MessageWidgetStressViewController(kit: kit, options: MessageWidgetStressRunner.Options(pass: production ? .production : .measure))
                controller.modalPresentationStyle = .fullScreen
                controller.onFinish = { [weak controller] url in
                    let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    share.completionWithItemsHandler = { [weak controller] _, _, _, _ in
                        controller?.dismiss(animated: true)
                    }
                    controller?.present(share, animated: true)
                }
                presenter.present(controller, animated: true)
            }))))
        case .openWidgetProfilePage:
            // The bot-profile widget design's debug path (§6.8): a conformance case on a page (`auto/46`–`48`, whose
            // header says `"surface": "profile"`) shows on the next bot profile opened, in place of the server's widget.
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Open widget profile page", style: .generic, action: {
                let cases = widgetProfilePageDebugCases()
                let present: (String) -> Void = { text in
                    let controller = textAlertController(sharedContext: arguments.sharedContext, title: "Widget profile page", text: text, actions: [TextAlertAction(type: .genericAction, title: "OK", action: {})])
                    arguments.presentController(controller, nil)
                }
                if cases.isEmpty {
                    present("No profile cases in this build (WidgetConformance.bundle)")
                    return
                }
                var actions = cases.map { item -> TextAlertAction in
                    return TextAlertAction(type: .genericAction, title: item.name, action: {
                        MessageWidgetProfilePageDebug.setNextOpen(html: item.html)
                        present("Open a bot's profile: it shows \(item.name) before Start, its button inert, once.")
                    })
                }
                actions.append(TextAlertAction(type: .defaultAction, title: "Cancel", action: {}))
                let controller = textAlertController(sharedContext: arguments.sharedContext, title: "Widget profile page", text: "Show on the next bot profile opened", actions: actions, actionLayout: .vertical)
                arguments.presentController(controller, nil)
            }))))
        case .widgetExtensionSelfTest:
            // The message widget runtime extension (design 2026-11-12, M1): launches it, boots the widget games in it and
            // in this process, and shows whether they match. iOS 26 and later, and only in a build that embeds it.
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Widget extension self-test", style: .generic, action: {
                let present: (String) -> Void = { text in
                    let controller = textAlertController(sharedContext: arguments.sharedContext, title: "Widget extension", text: text, actions: [TextAlertAction(type: .genericAction, title: "OK", action: {})])
                    arguments.presentController(controller, nil)
                }
                guard #available(iOS 26.0, *) else {
                    present("Needs iOS 26 or later")
                    return
                }
                Task {
                    let text = await widgetExtensionDebugSelfTest()
                    await MainActor.run {
                        present(text)
                    }
                }
            }))))
        case .showWidgetWalletWindow:
            // widget-sandbox v0.5.0: the wallet window a message widget opens, with a bot of the account's in its header
            // and its touch shield (0.8 s, as MessageWidgetWalletWindow's), to look at on a device or the simulator.
            // Confirm only closes it: nothing is sent.
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Show widget wallet window (nothing is sent)", style: .generic, action: {
                guard let context = arguments.context, let walletContext = context.walletContext else {
                    return
                }
                let _ = (context.engine.contacts.searchLocalPeers(query: "bot")
                |> take(1)
                |> deliverOnMainQueue).start(next: { peers in
                    let bot = peers.compactMap { $0.peer }.first(where: { peer in
                        if case let .user(user) = peer {
                            return user.botInfo != nil
                        }
                        return false
                    })
                    guard let bot else {
                        return
                    }
                    guard case let .user(user) = bot else {
                        return
                    }
                    let requester = WalletContext.WidgetWalletRequester(botId: user.id.id._internalGetInt64Value(), name: bot.compactDisplayTitle, username: user.addressName)
                    let request = WalletContext.TonConnectOperationRequest(
                        id: "debug-widget-wallet",
                        applicationName: requester.name,
                        domain: requester.displayDomain,
                        icon: nil,
                        method: .sendTransaction,
                        messages: [WalletContext.TonConnectOperationRequest.Message(id: "debug-widget-wallet:0", destination: "EQCD39VS5jcptHL8vMjEXrzGaRcCVYto7HUn4bpAOg8xqB2N", amountNanograms: "1500000000", payload: .empty, stateInit: nil)],
                        feeNanograms: "3000000",
                        validUntil: UInt64(Date().timeIntervalSince1970) + 3600,
                        relayerWillSubmit: false,
                        needsWalletStateInit: false,
                        warnings: [],
                        actions: []
                    )
                    arguments.pushController(context.sharedContext.makeWalletTransferScreen(context: context, walletContext: walletContext, request: request, requester: bot, ignoresTouchesFor: 0.8, cancelled: {}, confirm: { completion in
                        completion(.success(()))
                    }))
                })
            }))))
        case let .respectSystemMicrophone(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Recording: respect system microphone", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.respectSystemMicrophone = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .useModernVideoMessagePipeline(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Use Modern Video Message Pipeline", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.useModernVideoMessagePipeline = value
                        if value && settings.videoMessageCameraMode == .legacy {
                            settings.videoMessageCameraMode = .hdBilinear
                        }
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .videoMessageCameraMode(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Video Message Camera", value: value.debugTitle, icon: nil, titleIcon: nil, action: {
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                var actions: [AlertScreen.Action] = []
                for mode in ExperimentalUISettings.VideoMessageCameraMode.allCases {
                    actions.append(.init(title: mode.debugTitle, action: {
                        let _ = updateExperimentalUISettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                            var settings = settings
                            settings.useModernVideoMessagePipeline = mode != .legacy
                            settings.videoMessageCameraMode = mode
                            return settings
                        }).start()
                    }))
                }
                actions.append(.init(title: presentationData.strings.Common_Cancel))
                let controller = AlertScreen(
                    configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                    text: "Reopen the camera to apply. VGA and HD use the Modern Video Message Pipeline and record 480×480 at 30 FPS.",
                    actions: actions,
                    updatedPresentationData: (presentationData, arguments.sharedContext.presentationData)
                )
                arguments.presentController(controller, nil)
            }))))
        case let .browserExperiment(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Inline UI", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.browserExperiment = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .allForumsHaveTabs(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Forum Tabs Debug", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.allForumsHaveTabs = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .enableReactionOverrides(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Effect Overrides", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.enableReactionOverrides = value
                        if !value {
                            settings.accountReactionEffectOverrides.removeAll()
                            settings.accountStickerEffectOverrides.removeAll()
                        }
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .compressedEmojiCache(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Compressed Emoji Cache", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.compressedEmojiCache = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .storiesJpegExperiment(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "JPEG X", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.storiesJpegExperiment = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .checkSerializedData(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Check Serialized Data", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.checkSerializedData = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .enableQuickReactionSwitch(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Enable Quick Reaction", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.disableQuickReaction = !value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .experimentalCallMute(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "[WIP] OS mic mute", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.experimentalCallMute = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .groupCallCustomEngine(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Group calls: custom engine", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.groupCallCustomEngine = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .callVideoDebugControls(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Call video debug controls", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.callVideoDebugControls = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .groupCallScreenShareAsCamera(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Group calls: screen share as camera", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.groupCallScreenShareAsCamera = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .groupCallAv1ScreenSharing(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Group calls: AV1 screen sharing", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.groupCallAv1ScreenSharing = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .groupCallSteadyVideoTiming(value):
            // Like TG_GROUP_CALL_STEADY_VIDEO_TIMING (TelegramCallsUI GroupCallScreenSharePlayout): with the smooth screen
            // share, every incoming video (cameras too) is scheduled by tgcalls' steady model; without this switch the
            // reference engine logs WebRTC's timing measured. Read when a call starts.
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Group calls: steady video timing (with smooth share, every video)", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.groupCallSteadyVideoTiming = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .groupCallSmoothScreenShare(value):
            // Like TG_GROUP_CALL_SMOOTH_SCREEN_SHARE (TelegramCallsUI GroupCallScreenSharePlayout): screen shares this
            // user watches wait at least 300 ms between arriving and being shown. Read when a call starts.
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Group calls: smooth screen share (300 ms)", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.groupCallSmoothScreenShare = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .groupCallDredLoss(value):
            // Like TG_GROUP_CALL_DRED_LOSS (TelegramCallsUI GroupCallDredSettings): the loss figure group calls send
            // Opus DRED with, in place of the server's group_call_dred_loss.
            func title(_ value: Int32?) -> String {
                guard let value else {
                    return "Server"
                }
                return value == 0 ? "Off" : "\(value)%"
            }
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Group calls: DRED loss", value: title(value), icon: nil, titleIcon: nil, action: {
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                var actions: [AlertScreen.Action] = []
                // With in-band FEC off, DRED's share of the bitrate grows with the figure up to 25% and no further
                // (libopus compute_dred_bitrate); above it only the main codec's loss hardening changes.
                for option: Int32? in [nil, 0, 5, 10, 15, 20, 25] {
                    actions.append(.init(title: title(option), action: {
                        let _ = updateExperimentalUISettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                            var settings = settings
                            settings.groupCallDredLossOverride = option
                            return settings
                        }).start()
                    }))
                }
                actions.append(.init(title: presentationData.strings.Common_Cancel))
                let controller = AlertScreen(
                    configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                    text: "The loss figure the next group call sends Opus DRED with (1 s of DRED at 40 kbit/s, no in-band FEC), in place of the server's group_call_dred_loss. Off sends none. Receiving is unchanged.",
                    actions: actions,
                    updatedPresentationData: (presentationData, arguments.sharedContext.presentationData)
                )
                arguments.presentController(controller, nil)
            }))))
        case let .callDred(value):
            // Opus DRED in 1:1 calls (TelegramCallsUI CallDredSettings), in place of the server's audio_dred.
            func title(_ value: Bool?) -> String {
                guard let value else {
                    return "Server"
                }
                return value ? "On" : "Off"
            }
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Calls: DRED", value: title(value), icon: nil, titleIcon: nil, action: {
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                var actions: [AlertScreen.Action] = []
                for option: Bool? in [nil, true, false] {
                    actions.append(.init(title: title(option), action: {
                        let _ = updateExperimentalUISettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                            var settings = settings
                            settings.callDredOverride = option
                            return settings
                        }).start()
                    }))
                }
                actions.append(.init(title: presentationData.strings.Common_Cancel))
                let controller = AlertScreen(
                    configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                    text: "Opus DRED in the next 1:1 call (call versions 10.0.0 and 11.0.0), in place of the server's audio_dred: the amount follows the loss the other side reports, at 48–64 kbit/s. Both sides decide for themselves.",
                    actions: actions,
                    updatedPresentationData: (presentationData, arguments.sharedContext.presentationData)
                )
                arguments.presentController(controller, nil)
            }))))
        case let .callVideoFilterPreset(value):
            // One switch over the two overrides below (CallVideoFilterPreset); "Custom" when those rows set something
            // else.
            func title(_ value: CallVideoFilterPreset?) -> String {
                switch value {
                case .none:
                    return "Custom"
                case .server:
                    return "Server"
                case .sharpen:
                    return "Sharpen"
                case .superResolution:
                    return "Super-resolution"
                case .superResolutionSharpened:
                    return "Super-resolution + sharpen"
                }
            }
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Calls: video sharpening", value: title(value), icon: nil, titleIcon: nil, action: {
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                var actions: [AlertScreen.Action] = []
                for option in CallVideoFilterPreset.allCases {
                    actions.append(.init(title: title(option), action: {
                        let _ = updateExperimentalUISettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                            var settings = settings
                            settings.callVideoSharpeningOverride = option.sharpeningOverride
                            settings.callVideoSuperResolutionOverride = option.superResolutionOverride
                            return settings
                        }).start()
                    }))
                }
                actions.append(.init(title: presentationData.strings.Common_Cancel))
                let controller = AlertScreen(
                    configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                    text: "Server: the server's keys decide (without them, as Super-resolution). Sharpen: adaptive sharpening alone. Super-resolution: Apple's low-latency upscaler alone, nothing sharpened (iOS 26 devices; where the upscaler cannot run, the video as before). Super-resolution + sharpen: adaptive sharpening after the upscaler. The rows below set each part apart.",
                    actions: actions,
                    updatedPresentationData: (presentationData, arguments.sharedContext.presentationData)
                )
                arguments.presentController(controller, nil)
            }))))
        case let .callVideoSharpening(value):
            // Call video's filter (TelegramCallsUI callVideoFilterSettings), in place of the server's
            // ios_call_video_sharpening; read live by open call screens.
            func title(_ value: Int32?) -> String {
                switch value {
                case .none:
                    return "Server"
                case 0:
                    return "Off"
                case 1:
                    return "Fixed"
                default:
                    return "Adaptive"
                }
            }
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Calls: sharpening mode", value: title(value), icon: nil, titleIcon: nil, action: {
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                var actions: [AlertScreen.Action] = []
                for option: Int32? in [nil, 0, 1, 2] {
                    actions.append(.init(title: title(option), action: {
                        let _ = updateExperimentalUISettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                            var settings = settings
                            settings.callVideoSharpeningOverride = option
                            return settings
                        }).start()
                    }))
                }
                actions.append(.init(title: presentationData.strings.Common_Cancel))
                let controller = AlertScreen(
                    configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                    text: "How received call video is drawn, in place of the server's ios_call_video_sharpening. Off (the default): not sharpened; the main video is drawn at screen resolution where the upscaler may run, any other video as before. Fixed: the old 3×3 kernel at the video's own size, never upscaled. Adaptive: drawn at screen resolution, sharpened by how much it is enlarged and the resolution it was sent at.",
                    actions: actions,
                    updatedPresentationData: (presentationData, arguments.sharedContext.presentationData)
                )
                arguments.presentController(controller, nil)
            }))))
        case let .callVideoSharpeningStrength(value):
            func title(_ value: Float) -> String {
                return "×\(value == value.rounded() ? String(Int(value)) : String(value))"
            }
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Calls: sharpening strength", value: title(value), icon: nil, titleIcon: nil, action: {
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                var actions: [AlertScreen.Action] = []
                for option: Float in [0.5, 1.0, 1.5, 2.0] {
                    actions.append(.init(title: title(option), action: {
                        let _ = updateExperimentalUISettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                            var settings = settings
                            settings.callVideoSharpeningStrength = option
                            return settings
                        }).start()
                    }))
                }
                actions.append(.init(title: presentationData.strings.Common_Cancel))
                let controller = AlertScreen(
                    configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                    text: "A multiplier on adaptive sharpening's amount, for tuning.",
                    actions: actions,
                    updatedPresentationData: (presentationData, arguments.sharedContext.presentationData)
                )
                arguments.presentController(controller, nil)
            }))))
        case let .callVideoSuperResolution(value):
            func title(_ value: Bool?) -> String {
                guard let value else {
                    return "Server"
                }
                return value ? "On" : "Off"
            }
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Calls: video upscaler", value: title(value), icon: nil, titleIcon: nil, action: {
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                var actions: [AlertScreen.Action] = []
                for option: Bool? in [nil, true, false] {
                    actions.append(.init(title: title(option), action: {
                        let _ = updateExperimentalUISettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                            var settings = settings
                            settings.callVideoSuperResolutionOverride = option
                            return settings
                        }).start()
                    }))
                }
                actions.append(.init(title: presentationData.strings.Common_Cancel))
                let controller = AlertScreen(
                    configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                    text: "Apple's low-latency upscaler for the main call video (adaptive sharpening only, iOS 26 devices), in place of the server's ios_call_video_super_resolution.",
                    actions: actions,
                    updatedPresentationData: (presentationData, arguments.sharedContext.presentationData)
                )
                arguments.presentController(controller, nil)
            }))))
        case .callVideoSuperResolutionReport:
            // What this device's upscaler can do (support, factors, formats, timings); it differs per device and iOS.
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Calls: video upscaler report", style: .generic, action: {
                // Loads the model and processes frames, a second or two: off the main thread.
                DispatchQueue.global(qos: .userInitiated).async {
                    let report: String
                    if let device = MTLCreateSystemDefaultDevice() {
                        report = CallVideoSuperResolutionReport.run(device: device)
                    } else {
                        report = "No Metal device."
                    }
                    Logger.shared.log("CallVideoSR", "report:\n\(report)")
                    DispatchQueue.main.async {
                        let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                        let controller = AlertScreen(
                            title: "Video upscaler",
                            text: report,
                            actions: [.init(title: presentationData.strings.Common_OK)],
                            updatedPresentationData: (presentationData, arguments.sharedContext.presentationData)
                        )
                        arguments.presentController(controller, nil)
                    }
                }
            }))))
        case let .playerV2(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "PlayerV2", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.playerV2 = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .devRequests(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "DevRequests", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.devRequests = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .enableUpdates(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Enable Updates", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.enableUpdates = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .concurrentAudioSession(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Concurrent Audio Session [Restart App]", isOn: value, isEnabled: true, updated: { value in
                UserDefaults.standard.set(value, forKey: ExperimentalUISettings.concurrentAudioSessionDefaultsKey)
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.concurrentAudioSession = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .pwa(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Test1", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.enablePWA = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .enableLocalTranslation(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Local Translation", isOn: value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.enableLocalTranslation = value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case .formGallery:
            // Every row kind and bar button of the form screen (`FormScreen`), debug builds only.
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Form Gallery", value: "", icon: nil, titleIcon: nil, action: {
                #if DEBUG
                guard let context = arguments.context else {
                    return
                }
                arguments.pushController(formGalleryDebugController(context: context))
                #endif
            }))))
        case .speechModels:
            // The speech models from messages.getTranscriptionModels: what the server lists, what is downloaded.
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Speech Models", value: "", icon: nil, titleIcon: nil, action: {
                guard let context = arguments.context else {
                    return
                }
                arguments.pushController(speechModelsDebugController(context: context))
            }))))
        case .deleteLocalTranscriptions:
            // The transcriptions this phone made of voice and video messages (the guide's beta-only tool; the user,
            // 2026-11-25: in Debug Settings, not Dictation's screen).
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Delete Local Transcriptions", style: .destructive, action: {
                guard let context = arguments.context else {
                    return
                }
                let _ = (LocalMessageTranscription.deleteAllMadeOnDevice(context: context)
                |> deliverOnMainQueue).startStandalone(next: { count in
                    arguments.presentController(textAlertController(sharedContext: arguments.sharedContext, title: nil, text: "Deleted the transcriptions of \(count) messages made on this phone.", actions: [
                        TextAlertAction(type: .defaultAction, title: "OK", action: {})
                    ]), nil)
                })
            }))))
        case let .recordDictationAudio(value):
            // The full audio of the last 3 dictations into the text field, rotating, each with a note of what the session
            // did (the user, 2026-11-26): `ChatInputDictationAudioArchive`. Off, nothing more is kept; what was kept stays.
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Record Dictation Audio (Last 3)", isOn: value, isEnabled: true, updated: { value in
                ChatInputDictationAudioArchive.shared.isEnabled = value
            }))))
        case let .speechGPUEncoder(value):
            // tinyasr's encoder on the GPU for whole-file passes (voice and video messages, a dictation's stop) where the
            // device runs it (`ChatInputDictationModels.fileEncoder`); off, they encode on the CPU. Takes effect at the next pass.
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Speech: GPU", isOn: value, isEnabled: true, updated: { value in
                ChatInputDictationModels.gpuEncoderEnabled = value
            }))))
        case let .speechRetranscribe(value):
            // Every open of a voice or video message's transcription transcribes it anew on the device, ignoring the text
            // stored on the message (`ChatInputDictationModels.retranscribesEveryTime`): for timing the device's path.
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Speech: Re-transcribe Every Time", isOn: value, isEnabled: true, updated: { value in
                ChatInputDictationModels.retranscribesEveryTime = value
            }))))
        case let .sendDictationAudio(count):
            // The kept dictations (WAVs and notes) in one zip, sent to a chat as the logs are.
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Send Dictation Audio (\(count))", style: count == 0 ? .disabled : .generic, action: {
                guard count != 0, let context = arguments.context, context.sharedContext.applicationBindings.isMainApp else {
                    return
                }
                let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled]))
                controller.peerSelected = { [weak controller] peer, _ in
                    let peerId = peer.id
                    controller?.dismiss()
                    ChatInputDictationAudioArchive.shared.withRecordings { urls in
                        // On the archive's queue: no dictation is written or rotated out while they are zipped.
                        let zipPath = NSTemporaryDirectory() + "Dictation-Audio-\(UUID().uuidString).zip"
                        defer {
                            try? FileManager.default.removeItem(atPath: zipPath)
                        }
                        guard !urls.isEmpty, SSZipArchive.createZipFile(atPath: zipPath, withFilesAtPaths: urls.map(\.path)), let data = try? Data(contentsOf: URL(fileURLWithPath: zipPath)) else {
                            return
                        }
                        Queue.mainQueue().async {
                            let id = Int64.random(in: Int64.min ... Int64.max)
                            let fileResource = LocalFileMediaResource(fileId: id, size: Int64(data.count), isSecretRelated: false)
                            context.engine.resources.storeResourceData(id: EngineMediaResource.Id(fileResource.id), data: data)
                            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: fileResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/zip", size: Int64(data.count), attributes: [.FileName(fileName: "Dictation-Audio-iOS.zip")], alternativeRepresentations: [])
                            let message: EnqueueMessage = .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                            let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [message]).start()
                        }
                    }
                }
                arguments.pushController(controller)
            }))))
        case let .disableVideoAspectScaling(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Video Cropping Optimization", isOn: !value, isEnabled: true, updated: { value in
                let _ = arguments.sharedContext.accountManager.transaction ({ transaction in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { settings in
                        var settings = settings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                        settings.disableVideoAspectScaling = !value
                        return EnginePreferencesEntry(settings)
                    })
                }).start()
            }))))
        case let .enableNetworkFramework(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Network X [Restart App]", isOn: value, isEnabled: true, updated: { value in
                if let context = arguments.context {
                    let _ = updateNetworkSettingsInteractively(postbox: context.account.postbox, network: context.account.network, { settings in
                        var settings = settings
                        settings.useNetworkFramework = value
                        return settings
                    }).start()
                }
            }))))
        case let .enableNetworkExperiments(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Download X [Restart App]", isOn: value, isEnabled: true, updated: { value in
                if let context = arguments.context {
                    let _ = updateNetworkSettingsInteractively(postbox: context.account.postbox, network: context.account.network, { settings in
                        var settings = settings
                        settings.useExperimentalDownload = value
                        return settings
                    }).start()
                }
            }))))
        case let .rustMTProtoEngine(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Rust MTProto [Restart App]", isOn: value, isEnabled: true, updated: { value in
                let _ = updateNetworkEngineSettings(accountManager: arguments.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.engine = value ? .rust : .mtProtoKit
                    return settings
                }).start()
            }))))
        case let .networkEngineInfo(text):
            return .footer(.plain(text))
        case let .ptsTotalLimitOverride(value):
            let label: String
            if let value {
                label = value >= 1 ? "\(value)" : "No limit"
            } else {
                label = "App config"
            }
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Difference limit", value: label, icon: nil, titleIcon: nil, action: {
                guard let context = arguments.context else {
                    return
                }
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                var actions: [AlertScreen.Action] = []
                let options: [(title: String, value: Int32?)] = [
                    ("App config", nil),
                    ("10", 10),
                    ("100", 100),
                    ("1000", 1000),
                    ("No limit", 0)
                ]
                for option in options {
                    actions.append(.init(title: option.title, action: {
                        let _ = updateStateSyncDebugSettings(engine: context.engine, { settings in
                            var settings = settings
                            settings.ptsTotalLimitOverride = option.value
                            return settings
                        }).start()
                    }))
                }
                actions.append(.init(title: presentationData.strings.Common_Cancel))
                let controller = AlertScreen(
                    configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                    text: "The pts total limit sent with updates.getDifference, from the next poll on (debug builds only). A small value makes a short offline gap answer differenceTooLong, so the account goes through a real reset.",
                    actions: actions,
                    updatedPresentationData: (presentationData, arguments.sharedContext.presentationData)
                )
                arguments.presentController(controller, nil)
            }))))
        case let .useLeanSyncCore(value):
            let label: String
            switch value {
            case .none:
                label = "Server key"
            case .some(.core):
                label = "On"
            case .some(.old):
                label = "Off"
            case .some(.oneMachine):
                label = "One machine"
            }
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Lean sync core [Restart App]", value: label, icon: nil, titleIcon: nil, action: {
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                let actionSheet = ActionSheetController(presentationData: presentationData)
                var items: [ActionSheetItem] = [
                    ActionSheetTextItem(title: "Every account's state sync on the Lean sync core, from the next launch. Kept by the app, so Clear Database keeps it. Server key: each account's app configuration (ios_lean_sync_core) decides. One machine: the core's machines behind one step (ios_lean_sync_core 2).", parseMarkdown: false)
                ]
                let options: [(title: String, value: LeanSyncCoreVariant?)] = [
                    ("Server key", nil),
                    ("On", .core),
                    ("Off", .old),
                    ("One machine", .oneMachine)
                ]
                for option in options {
                    items.append(ActionSheetButtonItem(title: option.title, color: .accent, action: { [weak actionSheet] in
                        actionSheet?.dismissAnimated()
                        let _ = updateLeanSyncCoreSettings(accountManager: arguments.sharedContext.accountManager, { _ in
                            return LeanSyncCoreSettings.with(overrideVariant: option.value)
                        }).start()
                    }))
                }
                actionSheet.setItemGroups([
                    ActionSheetItemGroup(items: items),
                    ActionSheetItemGroup(items: [
                        ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                            actionSheet?.dismissAnimated()
                        })
                    ])
                ])
                arguments.presentController(actionSheet, nil)
            }))))
        case let .provedHistoryIndexSwiftRules(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "History index: Swift rules [Restart App]", isOn: value, isEnabled: true, updated: { value in
                // Every account's Postbox opens with Postbox's Swift history index rules from the next launch, whatever
                // ios_killswitch_disable_proved_history_index says (`ProvedHistoryIndexSettings`, the app's).
                let _ = updateProvedHistoryIndexSettings(accountManager: arguments.sharedContext.accountManager, { _ in
                    return ProvedHistoryIndexSettings(forcesSwiftRules: value)
                }).start()
            }))))
        case let .provedHistoryWritesSwift(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "History writes: Swift [Restart App]", isOn: value, isEnabled: true, updated: { value in
                // Today's Swift history writers from the next launch, whatever the default and
                // ios_killswitch_disable_proved_history_writes say (`ProvedHistoryWritesSettings`, the app's).
                let _ = updateProvedHistoryWritesSettings(accountManager: arguments.sharedContext.accountManager, { _ in
                    return ProvedHistoryWritesSettings(forcesSwift: value)
                }).start()
            }))))
        case .exportSyncRecording:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Export sync recording", style: .generic, action: {
                guard let context = arguments.context else {
                    return
                }
                // The Lean sync core's last 4096 inputs and effects, structure only (no message, name or update).
                let _ = (context.account.stateManager.syncCoreRecording()
                |> take(1)
                |> deliverOnMainQueue).start(next: { data in
                    guard let data else {
                        return
                    }
                    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sync-recording.json")
                    guard let _ = try? data.write(to: url) else {
                        return
                    }
                    let activityController = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    arguments.getRootController()?.present(activityController, animated: true, completion: nil)
                })
            }))))
        case .restorePurchases:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Restore Purchases", style: .generic, action: {
                arguments.context?.inAppPurchaseManager?.restorePurchases(completion: { state in
                    let text: String
                    switch state {
                        case .succeed:
                            text = "Done"
                        case .failed:
                            text = "Failed"
                    }
                    if let context = arguments.context {
                        let controller = textAlertController(context: context, title: nil, text: text, actions: [TextAlertAction(type: .genericAction, title: "OK", action: {})])
                        arguments.presentController(controller, nil)
                    }
                })
            }))))
        case let .disableReloginTokens(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: "Disable Relogin Tokens", isOn: value, isEnabled: true, updated: { value in
                let _ = updateExperimentalUISettingsInteractively(accountManager: arguments.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.disableReloginTokens = value
                    return settings
                }).start()
            }))))
        case let .hostInfo(_, string):
            return .footer(.plain(string))
        case .versionInfo:
            let bundle = Bundle.main
            let bundleId = bundle.bundleIdentifier ?? ""
            let bundleVersion = bundle.infoDictionary?["CFBundleShortVersionString"] ?? ""
            let bundleBuild = bundle.infoDictionary?[kCFBundleVersionKey as String] ?? ""
            return .footer(.plain("Telegram for iOS \(bundleVersion) (\(bundleBuild))\n\(bundleId)"))
        case .collectCpuProfile:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Collect CPU Profile (10s)", style: .generic, action: {
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                let statusController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                arguments.presentController(statusController, nil)

                let basePath = arguments.sharedContext.basePath
                CpuProfiler.collectProfile(withDuration: 10.0, sampleRate: 100.0, completion: { report in
                    statusController.dismiss()

                    guard let report = report else {
                        arguments.presentController(OverlayStatusController(theme: presentationData.theme, type: .genericSuccess("A profile is already running", false)), nil)
                        return
                    }

                    let logsPath = basePath + "/logs/profile-logs"
                    let _ = try? FileManager.default.createDirectory(atPath: logsPath, withIntermediateDirectories: true, attributes: nil)

                    let dateFormatter = DateFormatter()
                    dateFormatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
                    // Logger.collectLogs() only picks up files whose name starts with "log-",
                    // so the profile travels with Send Logs without any extra plumbing.
                    let fileName = "log-cpu-profile-\(dateFormatter.string(from: Date())).txt"

                    do {
                        try report.write(toFile: logsPath + "/" + fileName, atomically: true, encoding: .utf8)
                        arguments.presentController(OverlayStatusController(theme: presentationData.theme, type: .genericSuccess("Saved \(fileName). Send it with Send Profile Logs.", false)), nil)
                    } catch let error {
                        arguments.presentController(OverlayStatusController(theme: presentationData.theme, type: .genericSuccess("Could not save the profile: \(error.localizedDescription)", false)), nil)
                    }
                })
            }))))
        case .sendProfileLogs:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "Send Profile Logs", value: "", icon: nil, titleIcon: nil, action: {
                let logsPath = arguments.sharedContext.basePath + "/logs/profile-logs"
                let _ = (Logger(rootPath: logsPath, basePath: logsPath).collectLogs()
                    |> deliverOnMainQueue).start(next: { logs in
                    let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                    var actions: [AlertScreen.Action] = []

                    if let context = arguments.context, context.sharedContext.applicationBindings.isMainApp {
                        actions.append(.init(title: "Via Telegram", action: {
                            let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled]))
                            controller.peerSelected = { [weak controller] peer, _ in
                                let peerId = peer.id

                                if let strongController = controller {
                                    strongController.dismiss()

                                    let lineFeed = "\n".data(using: .utf8)!
                                    var rawLogData: Data = Data()
                                    for (name, path) in logs {
                                        if !rawLogData.isEmpty {
                                            rawLogData.append(lineFeed)
                                            rawLogData.append(lineFeed)
                                        }

                                        rawLogData.append("------ File: \(name) ------\n".data(using: .utf8)!)

                                        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                                            rawLogData.append(data)
                                        }
                                    }

                                    let tempSource = EngineTempBox.shared.tempFile(fileName: "Profiles.txt")
                                    let tempZip = EngineTempBox.shared.tempFile(fileName: "destination.zip")
                                    
                                    let _ = try? rawLogData.write(to: URL(fileURLWithPath: tempSource.path))
                                    
                                    SSZipArchive.createZipFile(atPath: tempZip.path, withFilesAtPaths: [tempSource.path])

                                    guard let gzippedData = try? Data(contentsOf: URL(fileURLWithPath: tempZip.path)) else {
                                        return
                                    }
                                    
                                    EngineTempBox.shared.dispose(tempSource)
                                    EngineTempBox.shared.dispose(tempZip)

                                    let id = Int64.random(in: Int64.min ... Int64.max)
                                    let fileResource = LocalFileMediaResource(fileId: id, size: Int64(gzippedData.count), isSecretRelated: false)
                                    context.engine.resources.storeResourceData(id: EngineMediaResource.Id(fileResource.id), data: gzippedData)

                                    let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: fileResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/text", size: Int64(gzippedData.count), attributes: [.FileName(fileName: "Profiles-iOS.txt.zip")], alternativeRepresentations: [])
                                    let message: EnqueueMessage = .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])

                                    let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [message]).start()
                                }
                            }
                            arguments.pushController(controller)
                        }))
                    }
                    actions.append(.init(title: "Via Email", action: {
                        let composeController = MFMailComposeViewController()
                        composeController.mailComposeDelegate = arguments.mailComposeDelegate
                        composeController.setSubject("Telegram CPU Profiles")
                        for (name, path) in logs {
                            if let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) {
                                composeController.addAttachmentData(data, mimeType: "application/text", fileName: name)
                            }
                        }
                        arguments.getRootController()?.present(composeController, animated: true, completion: nil)
                    }))

                    actions.append(.init(title: presentationData.strings.Common_Cancel))
                    let controller = AlertScreen(
                        configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                        content: [
                            AnyComponentWithIdentity(id: "title", component: AnyComponent(AlertTitleComponent(title: "Send Profile Logs")))
                        ],
                        actions: actions,
                        updatedPresentationData: (presentationData, arguments.sharedContext.presentationData)
                    )
                    arguments.presentController(controller, nil)
                })
            }))))
        }
    }
}

/// SIM binding Part 3's simulations as Debug Settings shows them (titles: their types exist in DEBUG builds only).
private struct SimBindingDebugValues: Equatable {
    var ui: String
    var check: String
    var prompt: String
    var limited: Bool
    var smsCapability: Bool
    var diagnostics: String
    var diagnosticsQueue: Int
}

private func debugControllerEntries(context: AccountContext?, sharedContext: SharedAccountContext, presentationData: PresentationData, loggingSettings: LoggingSettings, mediaInputSettings: MediaInputSettings, experimentalSettings: ExperimentalUISettings, networkSettings: NetworkSettings?, networkEngineSettings: NetworkEngineSettings, hasLegacyAppData: Bool, useBetaFeatures: Bool, stateSyncDebugSettings: StateSyncDebugSettings, leanSyncCoreSettings: LeanSyncCoreSettings, provedHistoryIndexSettings: ProvedHistoryIndexSettings, provedHistoryWritesSettings: ProvedHistoryWritesSettings, dictationAudio: ChatInputDictationAudioArchive.State, simulatesSimFreeze: Bool, simulatedSimRole: String, simBindingDebug: SimBindingDebugValues, simulatesSpeedLimit: Bool) -> [DebugControllerEntry] {
    var entries: [DebugControllerEntry] = [.versionInfo(presentationData.theme)]

    let isMainApp = sharedContext.applicationBindings.isMainApp
    
    entries.append(.logsHeader(presentationData.theme))
    entries.append(.sendLogs(presentationData.theme))
    if isMainApp {
        entries.append(.crashReports)
    }

    entries.append(.logToFile(presentationData.theme, loggingSettings.logToFile))
    entries.append(.logToConsole(presentationData.theme, loggingSettings.logToConsole))
    entries.append(.redactSensitiveData(presentationData.theme, loggingSettings.redactSensitiveData))
    entries.append(.logsInfo(presentationData.theme))

    // SIM Plan Check only where the app config says dev (1): its alert shows the account's number and plan status.
    if isMainApp, let data = context?.currentAppConfiguration.with({ $0 }).data, let isDev = data["dev"] as? Double, isDev == 1.0 {
        entries.append(.simBindingHeader)
        entries.append(.simPlanStatusCheck)
        entries.append(.simPlanStatusInfo)
        #if DEBUG
        entries.append(.simulateSimFreeze(simulatesSimFreeze))
        entries.append(.simulateSimRole(simulatedSimRole))
        entries.append(.simBindingUI(simBindingDebug.ui))
        entries.append(.simulateSimCheck(simBindingDebug.check))
        entries.append(.simulatePrompt(simBindingDebug.prompt))
        entries.append(.simulateLimited(simBindingDebug.limited))
        entries.append(.simulateSmsCapability(simBindingDebug.smsCapability))
        entries.append(.simDiagnostics(simBindingDebug.diagnostics))
        entries.append(.simDiagnosticsQueue(simBindingDebug.diagnosticsQueue))
        entries.append(.simulateSimFreezeInfo)
        #endif
    }

    #if DEBUG
    if isMainApp, context != nil {
        entries.append(.speedLimitHeader)
        entries.append(.simulateSpeedLimit(simulatesSpeedLimit))
        entries.append(.simulateSpeedLimitInfo)
    }
    #endif

    if isMainApp {
        entries.append(.accounts(presentationData.theme))
    }

    entries.append(.resetAppHeader(presentationData.theme))
    if isMainApp {
        entries.append(.clearTips(presentationData.theme))
    }
    entries.append(.resetDatabase(presentationData.theme))
    entries.append(.resetDatabaseAndCache(presentationData.theme))
    if isMainApp {
        entries.append(.resetNotifications)
    }
    entries.append(.fillLocalSavedMessageCache)
    entries.append(.resetHoles(presentationData.theme))
    entries.append(.resetTagHoles)
    if isMainApp {
        entries.append(.reindexUnread(presentationData.theme))
        entries.append(.resetCacheIndex)
        entries.append(.reindexCache)
    }
    entries.append(.optimizeDatabase(presentationData.theme))
    if isMainApp {
        entries.append(.restorePurchases(presentationData.theme))
        entries.append(.removeDownloadedModels)
        entries.append(.resetWebViewCache(presentationData.theme))
    }

    entries.append(.experimentsHeader(presentationData.theme))
    if isMainApp {
        entries.append(.keepChatNavigationStack(presentationData.theme, experimentalSettings.keepChatNavigationStack))
        #if DEBUG
        entries.append(.skipReadHistory(presentationData.theme, experimentalSettings.skipReadHistory))
        #endif
        entries.append(.alwaysDisplayTyping(experimentalSettings.alwaysDisplayTyping))
        entries.append(.debugRatingLayout(experimentalSettings.debugRatingLayout))
    }
    entries.append(.coreListChatBackend(experimentalSettings.coreListChatBackend))
    entries.append(.coreListScrollTrace(experimentalSettings.coreListScrollTrace))
    entries.append(.respectSystemMicrophone(experimentalSettings.respectSystemMicrophone))
    let useModernVideoMessagePipeline = (experimentalSettings.useModernVideoMessagePipeline ?? (context?.getAppConfigValue("ios_killswitch_disable_neo_round_camera_v2") == nil)) && experimentalSettings.videoMessageCameraMode != .legacy
    entries.append(.useModernVideoMessagePipeline(useModernVideoMessagePipeline))
    entries.append(.videoMessageCameraMode(useModernVideoMessagePipeline ? experimentalSettings.videoMessageCameraMode : .legacy))
    entries.append(.crashOnSlowQueries(presentationData.theme, experimentalSettings.crashOnLongQueries))
    entries.append(.crashOnMemoryPressure(presentationData.theme, experimentalSettings.crashOnMemoryPressure))
    entries.append(.crash(presentationData.theme))
    #if DEBUG
    if isMainApp {
        entries.append(.testPasscodeMigration)
    }
    #endif
    if isMainApp {
        entries.append(.knockoutWallpaper(presentationData.theme, experimentalSettings.knockoutWallpaper))
        entries.append(.experimentalCompatibility(experimentalSettings.experimentalCompatibility))
        entries.append(.enableDebugDataDisplay(experimentalSettings.enableDebugDataDisplay))
        entries.append(.fakeGlass(experimentalSettings.fakeGlass))
        entries.append(.forceClearGlass(experimentalSettings.forceClearGlass))
        entries.append(.debugRipple(experimentalSettings.debugRipple))
        entries.append(.inputDecEngineEditor(experimentalSettings.useInputDecEngine))
        #if DEBUG
        entries.append(.browserExperiment(experimentalSettings.browserExperiment))
        #else
        if sharedContext.applicationBindings.appBuildType == .internal {
            entries.append(.browserExperiment(experimentalSettings.browserExperiment))
        }
        #endif
        entries.append(.allForumsHaveTabs(experimentalSettings.allForumsHaveTabs))
        if case .internal = sharedContext.applicationBindings.appBuildType {
            entries.append(.enableReactionOverrides(experimentalSettings.enableReactionOverrides))
        }
        
        entries.append(.compressedEmojiCache(experimentalSettings.compressedEmojiCache))
        entries.append(.storiesJpegExperiment(experimentalSettings.storiesJpegExperiment))
        entries.append(.disableReloginTokens(experimentalSettings.disableReloginTokens))
        
        entries.append(.checkSerializedData(experimentalSettings.checkSerializedData))
        entries.append(.enableQuickReactionSwitch(!experimentalSettings.disableQuickReaction))
        entries.append(.experimentalCallMute(experimentalSettings.experimentalCallMute))
        entries.append(.groupCallCustomEngine(experimentalSettings.groupCallCustomEngine))
        
        entries.append(.playerV2(experimentalSettings.playerV2))
        
        entries.append(.devRequests(experimentalSettings.devRequests))
        
        if let data = context?.currentAppConfiguration.with({ $0 }).data {
            var displayPwa = false
            if let _ = data["ios_display_pwa"] {
                displayPwa = true
            } else if let isDev = data["dev"] as? Double, isDev == 1.0 {
                displayPwa = true
            }
            if displayPwa {
                entries.append(.pwa(experimentalSettings.enablePWA))
            }
        }
        entries.append(.enableLocalTranslation(experimentalSettings.enableLocalTranslation))
        entries.append(.enableUpdates(experimentalSettings.enableUpdates))
        #if DEBUG
        entries.append(.inputDecTextBackend(experimentalSettings.inputDecTextBackend))
        #else
        if sharedContext.applicationBindings.appBuildType == .internal {
            entries.append(.inputDecTextBackend(experimentalSettings.inputDecTextBackend))
        }
        #endif
        entries.append(.springSendAnimation(experimentalSettings.springSendAnimation))
        if let data = context?.currentAppConfiguration.with({ $0 }).data, let isDev = data["dev"] as? Double, isDev == 1.0 {
            entries.append(.fakeWalletTransfers(experimentalSettings.fakeWalletTransfers))
        }
        entries.append(.chatMediaEditorLegacy(experimentalSettings.chatMediaEditorLegacy))
        entries.append(.insertWidgetConformanceSet)
        // The chat companion is off for now (`ChatControllerNode.isCompanionAvailable`), so its switch is not offered.
        entries.append(.insertWidgetGames)
        entries.append(.mediaGridLegacy(experimentalSettings.mediaGridLegacy))
        entries.append(.sharedMediaGridLegacy(experimentalSettings.sharedMediaGridLegacy))
        entries.append(.storyLegacyVideoWriter(experimentalSettings.storyLegacyVideoWriter))
        entries.append(.chatLegacyVideoWriter(experimentalSettings.chatLegacyVideoWriter))
        entries.append(.chatSideListLegacy(experimentalSettings.chatSideListLegacy))
        entries.append(.runWidgetStressKit(production: false))
        entries.append(.runWidgetStressKit(production: true))
        #if DEBUG
        entries.append(.showWidgetWalletWindow)
        entries.append(.widgetExtensionSelfTest)
        #endif
        entries.append(.widgetsInExtension(experimentalSettings.widgetsInExtension))
        entries.append(.widgetEngine(experimentalSettings.widgetEngine))
        #if DEBUG
        entries.append(.openWidgetProfilePage)
        #endif
        entries.append(.profileLegacy(experimentalSettings.profileLegacy))
        entries.append(.chatListLegacy(experimentalSettings.chatListLegacy))
        entries.append(.settingsV2(experimentalSettings.settingsV2))
        #if DEBUG
        if context != nil {
            entries.append(.formGallery)
        }
        #endif
        entries.append(.speechModels)
        entries.append(.concurrentAudioSession(experimentalSettings.concurrentAudioSession))
        entries.append(.deleteLocalTranscriptions)
        entries.append(.recordDictationAudio(dictationAudio.isEnabled))
        entries.append(.sendDictationAudio(dictationAudio.count))
        entries.append(.speechGPUEncoder(ChatInputDictationModels.gpuEncoderEnabled))
        entries.append(.speechRetranscribe(ChatInputDictationModels.retranscribesEveryTime))
        // Rows are appended in stable-id order: 114, 115, 121 to 128 are the highest.
        entries.append(.callVideoDebugControls(experimentalSettings.callVideoDebugControls))
        entries.append(.groupCallScreenShareAsCamera(experimentalSettings.groupCallScreenShareAsCamera))
        entries.append(.groupCallAv1ScreenSharing(experimentalSettings.groupCallAv1ScreenSharing))
        entries.append(.groupCallDredLoss(experimentalSettings.groupCallDredLossOverride))
        entries.append(.callDred(experimentalSettings.callDredOverride))
        entries.append(.callVideoFilterPreset(CallVideoFilterPreset(sharpeningOverride: experimentalSettings.callVideoSharpeningOverride, superResolutionOverride: experimentalSettings.callVideoSuperResolutionOverride)))
        entries.append(.callVideoSharpening(experimentalSettings.callVideoSharpeningOverride))
        entries.append(.callVideoSharpeningStrength(experimentalSettings.callVideoSharpeningStrength))
        entries.append(.callVideoSuperResolution(experimentalSettings.callVideoSuperResolutionOverride))
        entries.append(.callVideoSuperResolutionReport)
        // Its id (129) is over the call rows', and the list traps on any id out of order.
        entries.append(.mediaPanelPinchZoomDisabled(experimentalSettings.mediaPanelPinchZoomDisabled))
        if #available(iOS 17.0, *) {
            // 130, after `mediaPanelPinchZoomDisabled` (129): the dual round video's recording screen needs iOS 17.
            entries.append(.dualVideoMessages(experimentalSettings.dualVideoMessages))
        }
        // 137 and 138, last in the section, over `dualVideoMessages` (130).
        entries.append(.groupCallSmoothScreenShare(experimentalSettings.groupCallSmoothScreenShare))
        entries.append(.groupCallSteadyVideoTiming(experimentalSettings.groupCallSteadyVideoTiming))

        entries.append(.logTranslationRecognition(experimentalSettings.logLanguageRecognition))
        entries.append(.resetTranslationStates)
    }

    if isMainApp {
        entries.append(.disableVideoAspectScaling(experimentalSettings.disableVideoAspectScaling))
        entries.append(.enableNetworkFramework(networkSettings?.useNetworkFramework ?? useBetaFeatures))
        entries.append(.enableNetworkExperiments(networkSettings?.useExperimentalDownload ?? true))
        entries.append(.rustMTProtoEngine(networkEngineSettings.engine == .rust))
        if let context {
            // The engine this account actually runs. The switch alone does not say: the factory
            // still declines (WEB proxy, DC address overrides) and mtproto_engine_rust_disabled
            // forces MtProtoKit.
            entries.append(.networkEngineInfo("Engine: \(context.account.network.engineKind.rawValue)"))
            // The account's `pts_total_limit` override (`currentPtsTotalLimit`), in every build.
            entries.append(.ptsTotalLimitOverride(stateSyncDebugSettings.ptsTotalLimitOverride))
            // Overrides `ios_lean_sync_core` for every account when it is opened (`storedLeanSyncCoreVariant`), in every
            // build: the app's setting, so it takes effect at the next launch and Clear Database keeps it.
            entries.append(.useLeanSyncCore(leanSyncCoreSettings.overrideVariant))
            // The recording exists on the core path only: shown in DEBUG builds, and to the key's testers.
            #if DEBUG
            entries.append(.exportSyncRecording)
            #else
            if context.account.stateManager.usesLeanSyncCore {
                entries.append(.exportSyncRecording)
            }
            #endif
            // Forces Postbox's Swift history index rules for every account when it is opened
            // (`storedProvedHistoryIndexRules`), in every build: the app's setting, from the next launch.
            entries.append(.provedHistoryIndexSwiftRules(provedHistoryIndexSettings.forcesSwiftRules))
            // Forces today's Swift history writers (`storedProvedHistoryWrites`), in every build: the app's setting,
            // from the next launch.
            entries.append(.provedHistoryWritesSwift(provedHistoryWritesSettings.forcesSwift))
        }
    }

    if let backupHostOverride = networkSettings?.backupHostOverride {
        entries.append(.hostInfo(presentationData.theme, "Host: \(backupHostOverride)"))
    }
    
    entries.append(.collectCpuProfile)
    entries.append(.sendProfileLogs)
    
    return entries
}

public func debugController(sharedContext: SharedAccountContext, context: AccountContext?, modal: Bool = false) -> ViewController {
    var presentControllerImpl: ((ViewController, ViewControllerPresentationArguments?) -> Void)?
    var pushControllerImpl: ((ViewController) -> Void)?
    var dismissImpl: (() -> Void)?
    var getRootControllerImpl: (() -> UIViewController?)?
    var getNavigationControllerImpl: (() -> NavigationController?)?
    
    let arguments = DebugControllerArguments(sharedContext: sharedContext, context: context, mailComposeDelegate: DebugControllerMailComposeDelegate(), presentController: { controller, arguments in
        presentControllerImpl?(controller, arguments)
    }, pushController: { controller in
        pushControllerImpl?(controller)
    }, getRootController: {
        return getRootControllerImpl?()
    }, getNavigationController: {
        return getNavigationControllerImpl?()
    })
    
    let appGroupName = "group.\(Bundle.main.bundleIdentifier!)"
    let maybeAppGroupUrl = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupName)
    
    var hasLegacyAppData = false
    if let appGroupUrl = maybeAppGroupUrl {
        let statusPath = appGroupUrl.path + "/Documents/importcompleted"
        hasLegacyAppData = FileManager.default.fileExists(atPath: statusPath)
    }
    
    let preferencesSignal: Signal<(EnginePreferencesEntry?, EnginePreferencesEntry?), NoError>
    if let context = context {
        preferencesSignal = context.engine.data.subscribe(
            TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.networkSettings),
            TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.stateSyncDebugSettings)
        )
    } else {
        preferencesSignal = .single((nil, nil))
    }
    
    let simulatesSimFreezeSignal: Signal<Bool, NoError>
    #if DEBUG
    simulatesSimFreezeSignal = SimBindDebug.simulatesFreezeSignal
    #else
    simulatesSimFreezeSignal = .single(false)
    #endif
    let simulatesSpeedLimitSignal: Signal<Bool, NoError>
    #if DEBUG
    simulatesSpeedLimitSignal = NetworkSpeedLimitDebug.simulatesPremiumWaitSignal
    #else
    simulatesSpeedLimitSignal = .single(false)
    #endif
    
    let simulatedSimRoleSignal: Signal<String, NoError>
    #if DEBUG
    simulatedSimRoleSignal = SimBindDebug.simulatedRoleSignal
    |> map { role -> String in
        switch role {
        case .none:
            return "Server"
        case .thisDevice:
            return "This Device"
        case .anotherDevice:
            return "Another Device"
        case .noMainDevice:
            return "No Main Device"
        }
    }
    #else
    simulatedSimRoleSignal = .single("Server")
    #endif
    
    let simBindingDebugSignal: Signal<SimBindingDebugValues, NoError>
    #if DEBUG
    simBindingDebugSignal = combineLatest(
        SimBindDebug.uiOverrideSignal,
        SimBindingCoreDebug.simulatedCheckSignal,
        SimBindDebug.simulatedPromptSignal,
        SimBindDebug.simulatesLimitedSignal,
        SimBindingCoreDebug.simulatesSmsCapabilitySignal,
        SimBindDebug.diagnosticsOverrideSignal,
        context?.engine.accountData.simBindDiagnosticsQueueLength() ?? .single(0)
    )
    |> map { ui, check, prompt, limited, smsCapability, diagnostics, diagnosticsQueue -> SimBindingDebugValues in
        let uiTitle: String
        switch ui {
        case .none:
            uiTitle = "Server"
        case .on:
            uiTitle = "On"
        case .onNative:
            uiTitle = "On + Native"
        }
        let checkTitle: String
        switch check {
        case .none:
            checkTitle = "Real"
        case .notAuthorized:
            checkTitle = "Not Authorized"
        case .availableHigh:
            checkTitle = "Available, High"
        case .availableLow:
            checkTitle = "Available, Low"
        case .unavailable:
            checkTitle = "Unavailable"
        case .restricted:
            checkTitle = "Restricted"
        case .notSupported:
            checkTitle = "Not Supported"
        }
        let promptTitle: String
        switch prompt {
        case .none:
            promptTitle = "Server"
        case .permission:
            promptTitle = "Permission"
        case .warning:
            promptTitle = "Warning"
        case .bind:
            promptTitle = "Bind"
        }
        return SimBindingDebugValues(ui: uiTitle, check: checkTitle, prompt: promptTitle, limited: limited, smsCapability: smsCapability, diagnostics: diagnostics ? "On" : "Server", diagnosticsQueue: diagnosticsQueue)
    }
    #else
    simBindingDebugSignal = .single(SimBindingDebugValues(ui: "Server", check: "Real", prompt: "Server", limited: false, smsCapability: false, diagnostics: "Server", diagnosticsQueue: 0))
    #endif

    let signal = combineLatest(sharedContext.presentationData, sharedContext.accountManager.sharedData(keys: Set([SharedDataKeys.loggingSettings, ApplicationSpecificSharedDataKeys.mediaInputSettings, ApplicationSpecificSharedDataKeys.experimentalUISettings, SharedDataKeys.networkEngineSettings, SharedDataKeys.leanSyncCoreSettings, SharedDataKeys.provedHistoryIndexSettings, SharedDataKeys.provedHistoryWritesSettings])), preferencesSignal, ChatInputDictationAudioArchive.shared.state, simulatesSimFreezeSignal, simulatesSpeedLimitSignal, simulatedSimRoleSignal, simBindingDebugSignal)
    |> map { presentationData, sharedData, preferences, dictationAudio, simulatesSimFreeze, simulatesSpeedLimit, simulatedSimRole, simBindingDebug -> FormScreenContent in
        let loggingSettings: LoggingSettings
        if let value = sharedData.entries[SharedDataKeys.loggingSettings]?.get(LoggingSettings.self) {
            loggingSettings = value
        } else {
            loggingSettings = LoggingSettings.defaultSettings
        }
        
        let mediaInputSettings: MediaInputSettings
        if let value = sharedData.entries[ApplicationSpecificSharedDataKeys.mediaInputSettings]?.get(MediaInputSettings.self) {
            mediaInputSettings = value
        } else {
            mediaInputSettings = MediaInputSettings.defaultSettings
        }
        
        let experimentalSettings: ExperimentalUISettings = sharedData.entries[ApplicationSpecificSharedDataKeys.experimentalUISettings]?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
        
        let networkSettings: NetworkSettings? = preferences.0?.get(NetworkSettings.self)
        let stateSyncDebugSettings: StateSyncDebugSettings = preferences.1?.get(StateSyncDebugSettings.self) ?? StateSyncDebugSettings.defaultSettings
        let networkEngineSettings: NetworkEngineSettings = sharedData.entries[SharedDataKeys.networkEngineSettings]?.get(NetworkEngineSettings.self) ?? NetworkEngineSettings.defaultSettings
        let leanSyncCoreSettings: LeanSyncCoreSettings = sharedData.entries[SharedDataKeys.leanSyncCoreSettings]?.get(LeanSyncCoreSettings.self) ?? LeanSyncCoreSettings.defaultSettings
        let provedHistoryIndexSettings: ProvedHistoryIndexSettings = sharedData.entries[SharedDataKeys.provedHistoryIndexSettings]?.get(ProvedHistoryIndexSettings.self) ?? ProvedHistoryIndexSettings.defaultSettings
        let provedHistoryWritesSettings: ProvedHistoryWritesSettings = sharedData.entries[SharedDataKeys.provedHistoryWritesSettings]?.get(ProvedHistoryWritesSettings.self) ?? ProvedHistoryWritesSettings.defaultSettings
        
        var leftButton: FormBarButton?
        if modal {
            leftButton = FormBarButton(content: .close, style: .regular, action: {
                dismissImpl?()
            })
        }
        
        var useBetaFeatures: Bool = false
        if let context {
            useBetaFeatures = context.account.network.useBetaFeatures
        }
        
        let entries = debugControllerEntries(context: context, sharedContext: sharedContext, presentationData: presentationData, loggingSettings: loggingSettings, mediaInputSettings: mediaInputSettings, experimentalSettings: experimentalSettings, networkSettings: networkSettings, networkEngineSettings: networkEngineSettings, hasLegacyAppData: hasLegacyAppData, useBetaFeatures: useBetaFeatures, stateSyncDebugSettings: stateSyncDebugSettings, leanSyncCoreSettings: leanSyncCoreSettings, provedHistoryIndexSettings: provedHistoryIndexSettings, provedHistoryWritesSettings: provedHistoryWritesSettings, dictationAudio: dictationAudio, simulatesSimFreeze: simulatesSimFreeze, simulatedSimRole: simulatedSimRole, simBindingDebug: simBindingDebug, simulatesSpeedLimit: simulatesSpeedLimit)

        return FormScreenContent(
            presentationData: presentationData,
            title: "Debug Settings",
            backTitle: presentationData.strings.Common_Back,
            leftButton: leftButton,
            rightButton: nil,
            animateChanges: true,
            sections: formSections(entries, section: { $0.formSectionId }, element: { $0.formElement(presentationData: presentationData, arguments: arguments) })
        )
    }
    
    
    let controller = FormScreen(sharedContext: sharedContext, content: signal)
    arguments.openLogs = { [weak controller, weak arguments] in
        guard let controller, let arguments, let sourceView = controller.rowView(tag: DebugControllerItemTag.sendLogs) else {
            return
        }
        var options: [DebugLogAction] = [.sendLogs, .sendShareLogs]
        if arguments.context != nil {
            options.append(.sendGroupCallLogs)
        }
        options.append(contentsOf: [.sendNotificationLogs, .sendCriticalLogs, .sendAllLogs, .sendStorageStats])
        let items: [ContextMenuItem] = options.map { option in
            return .action(ContextMenuActionItem(text: option.title, textLayout: option.textLayout, icon: { _ in nil }, action: { menu, _ in
                var subItems: [ContextMenuItem] = [
                    .action(ContextMenuActionItem(text: sharedContext.currentPresentationData.with { $0 }.strings.Common_Back, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Back"), color: theme.contextMenu.primaryColor)
                    }, iconPosition: .left, action: { menu, _ in
                        menu?.popItems()
                    })),
                    .separator
                ]
                if let context = arguments.context, context.sharedContext.applicationBindings.isMainApp {
                    subItems.append(.action(ContextMenuActionItem(text: "Via Telegram", icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Telegram"), color: theme.contextMenu.primaryColor)
                    }, action: { menu, _ in
                        menu?.dismiss(completion: {
                            option.perform(arguments: arguments, destination: .telegram)
                        })
                    })))
                }
                if option != .sendAllLogs && option != .sendStorageStats {
                    subItems.append(.action(ContextMenuActionItem(text: "Via Email", icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Item List/Icons/Email"), color: theme.contextMenu.primaryColor)
                    }, action: { menu, _ in
                        menu?.dismiss(completion: {
                            option.perform(arguments: arguments, destination: .email)
                        })
                    })))
                }
                menu?.pushItems(items: .single(ContextController.Items(content: .list(subItems))))
            }))
        }
        let menu = makeContextController(
            presentationData: sharedContext.currentPresentationData.with { $0 },
            source: .reference(DebugLogsContextReferenceContentSource(sourceView: sourceView)),
            items: .single(ContextController.Items(content: .list(items))),
            gesture: nil
        )
        controller.presentInGlobalOverlay(menu, with: nil)
    }
    presentControllerImpl = { [weak controller] c, a in
        controller?.present(c, in: .window(.root), with: a)
    }
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    dismissImpl = { [weak controller] in
        controller?.dismiss()
    }
    getRootControllerImpl = { [weak controller] in
        return controller?.view.window?.rootViewController
    }
    getNavigationControllerImpl = { [weak controller] in
        return controller?.navigationController as? NavigationController
    }
    return controller
}

public func triggerDebugSendLogsUI(context: AccountContext, additionalInfo: String = "", pushController: @escaping (ViewController) -> Void) {
    let _ = (Logger.shared.collectLogs()
    |> deliverOnMainQueue).start(next: { logs in
        let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled]))
        controller.peerSelected = { [weak controller] peer, _ in
            let peerId = peer.id

            if let strongController = controller {
                strongController.dismiss()

                let lineFeed = "\n".data(using: .utf8)!
                var rawLogData: Data = Data()
                for (name, path) in logs {
                    if !rawLogData.isEmpty {
                        rawLogData.append(lineFeed)
                        rawLogData.append(lineFeed)
                    }

                    rawLogData.append("------ File: \(name) ------\n".data(using: .utf8)!)

                    if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                        rawLogData.append(data)
                    }
                }
                
                if !additionalInfo.isEmpty {
                    rawLogData.append("------ Additional Info ------\n".data(using: .utf8)!)
                    rawLogData.append("\(additionalInfo)".data(using: .utf8)!)
                }
                
                let tempSource = EngineTempBox.shared.tempFile(fileName: "Log.txt")
                let tempZip = EngineTempBox.shared.tempFile(fileName: "destination.zip")
                
                let _ = try? rawLogData.write(to: URL(fileURLWithPath: tempSource.path))
                
                SSZipArchive.createZipFile(atPath: tempZip.path, withFilesAtPaths: [tempSource.path])

                guard let gzippedData = try? Data(contentsOf: URL(fileURLWithPath: tempZip.path)) else {
                    return
                }
                
                EngineTempBox.shared.dispose(tempSource)
                EngineTempBox.shared.dispose(tempZip)

                let id = Int64.random(in: Int64.min ... Int64.max)
                let fileResource = LocalFileMediaResource(fileId: id, size: Int64(gzippedData.count), isSecretRelated: false)
                context.engine.resources.storeResourceData(id: EngineMediaResource.Id(fileResource.id), data: gzippedData)

                let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: fileResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/text", size: Int64(gzippedData.count), attributes: [.FileName(fileName: "Log-iOS-Full.txt.zip")], alternativeRepresentations: [])
                let message: EnqueueMessage = .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])

                let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [message]).start()
            }
        }
        pushController(controller)
    })
}

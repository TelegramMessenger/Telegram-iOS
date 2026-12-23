import ExtensionFoundation
import Foundation
import XPC

import WidgetExtensionProtocol
import WidgetRuntimeExtensionLib

/// The extension's one service: every session's requests are answered by it, on the session's queue.
/// `.exit` ends the process without its static destructors, which a hung widget thread may still be using.
private let widgetRuntimeService = WidgetExtensionService(exitProcess: { _exit(0) })

protocol WidgetRuntimeAppExtension: AppExtension {}

extension WidgetRuntimeAppExtension {
    var configuration: some AppExtensionConfiguration {
        return ConnectionHandler(onSessionRequest: { request in
            // A widget's request is answered from its own queue, later: the handler never waits, so one session carries
            // every widget's tasks at once (the app's two pool threads).
            return request.accept(incomingMessageHandler: { (message: XPCReceivedMessage) -> (any Encodable)? in
                guard let decoded = try? message.decode(as: WidgetExtensionRequest.self) else {
                    return WidgetExtensionReply(protocolVersion: WidgetExtensionProtocol.version, pid: getpid(), failure: "the request did not decode")
                }
                widgetRuntimeService.handle(decoded) { reply in
                    message.reply(reply)
                }
                return nil
            })
        })
    }
}

/// The runtime extension's entry point, bound to its host's extension point (`<host bundle id>.widgetRuntime`; the
/// host's bundle ID comes from the build, `extension.bzl`).
@main
struct WidgetRuntimeExtensionMain: WidgetRuntimeAppExtension {
    @AppExtensionPoint.Bind
    var boundExtensionPoint: AppExtensionPoint {
        AppExtensionPoint.Identifier(host: widgetRuntimeHostBundleId, name: "widgetRuntime")
    }
}

import Foundation
import UIKit
import SwiftSignalKit
import AsyncDisplayKit
import Display
import TelegramCore
import TelegramPresentationData
import AccountContext
import AppBundle
import ComponentFlow
import AlertComponent
import AvatarComponent
import AlertTransferHeaderComponent

/// What a mini app's `getUserMedia` call asks for, as `WKMediaCaptureType` says it.
enum WebAppMediaPermissionKind {
    case camera
    case microphone
    case cameraAndMicrophone
    
    var includesCamera: Bool {
        switch self {
        case .camera, .cameraAndMicrophone:
            return true
        case .microphone:
            return false
        }
    }
    
    var includesMicrophone: Bool {
        switch self {
        case .microphone, .cameraAndMicrophone:
            return true
        case .camera:
            return false
        }
    }
}

private func generateMediaPermissionIcon(kind: WebAppMediaPermissionKind) -> UIImage? {
    let size = CGSize(width: 24.0, height: 24.0)
    let iconName: String
    let colors: [CGColor]
    switch kind {
    case .camera, .cameraAndMicrophone:
        iconName = "Item List/Icons/Video"
        colors = [UIColor(rgb: 0x34c759).cgColor, UIColor(rgb: 0x32ade6).cgColor]
    case .microphone:
        iconName = "Item List/Icons/Microphone"
        colors = [UIColor(rgb: 0xff9f0a).cgColor, UIColor(rgb: 0xff453a).cgColor]
    }
    return generateImage(size, contextGenerator: { size, context in
        let bounds = CGRect(origin: .zero, size: size)
        context.clear(bounds)
        
        context.addEllipse(in: bounds)
        context.clip()
        
        var locations: [CGFloat] = [1.0, 0.0]
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: &locations)!
        context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: size.width, y: size.height), options: CGGradientDrawingOptions())
        
        if let image = generateTintedImage(image: UIImage(bundleImageName: iconName), color: .white), let cgImage = image.cgImage {
            let imageSize = image.size.aspectFitted(bounds.insetBy(dx: 4.0, dy: 4.0).size)
            context.draw(cgImage, in: CGRect(origin: CGPoint(x: floor((size.width - imageSize.width) / 2.0), y: floor((size.height - imageSize.height) / 2.0)), size: imageSize))
        }
        
        context.resetClip()
    }, opaque: false)
}

func webAppMediaPermissionAlertController(context: AccountContext, accountPeer: EnginePeer, botPeer: EnginePeer, kind: WebAppMediaPermissionKind, completion: @escaping (Bool) -> Void) -> ViewController {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings
    
    let icon = generateMediaPermissionIcon(kind: kind)
    
    let text: String
    switch kind {
    case .camera:
        text = strings.WebApp_CameraPermission_Text(botPeer.compactDisplayTitle, botPeer.compactDisplayTitle).string
    case .microphone:
        text = strings.WebApp_MicrophonePermission_Text(botPeer.compactDisplayTitle, botPeer.compactDisplayTitle).string
    case .cameraAndMicrophone:
        text = strings.WebApp_CameraMicrophonePermission_Text(botPeer.compactDisplayTitle, botPeer.compactDisplayTitle).string
    }
    
    var content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = []
    content.append(AnyComponentWithIdentity(
        id: "header",
        component: AnyComponent(
            AlertTransferHeaderComponent(
                fromComponent: AnyComponentWithIdentity(id: "user", component: AnyComponent(
                    AvatarComponent(
                        context: context,
                        theme: presentationData.theme,
                        peer: accountPeer,
                        icon: AnyComponent(Image(image: icon, contentMode: .center))
                    )
                )),
                toComponent: AnyComponentWithIdentity(id: "bot", component: AnyComponent(
                    AvatarComponent(
                        context: context,
                        theme: presentationData.theme,
                        peer: botPeer
                    )
                )),
                type: .transfer
            )
        )
    ))
    content.append(AnyComponentWithIdentity(
        id: "text",
        component: AnyComponent(
            AlertTextComponent(content: .plain(text))
        )
    ))
    
    var completed = false
    let alertController = AlertScreen(
        context: context,
        content: content,
        actions: [
            .init(title: strings.WebApp_LocationPermission_Decline, action: {
                if !completed {
                    completed = true
                    completion(false)
                }
            }),
            .init(title: strings.WebApp_LocationPermission_Allow, type: .default, action: {
                if !completed {
                    completed = true
                    completion(true)
                }
            })
        ]
    )
    // Actions run before the alert dismisses, so a dismissal with no choice made (outside tap, the mini app closing)
    // is a decline: WebKit's decision handler must still be called once.
    alertController.dismissed = { _ in
        if !completed {
            completed = true
            completion(false)
        }
    }
    return alertController
}

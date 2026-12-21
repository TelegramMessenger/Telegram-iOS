import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import NetworkPrimitives
import TelegramPresentationData
import TelegramUIPreferences
import TelegramNotices
import AccountContext
import WalletContext

private let baseTelegramMePaths = [
    "telegram.me",
    "t.me", "telegram.dog"
]
private let telegramWebShortLinkHosts = [
    "a.t.me", 
    "k.t.me",
    "z.t.me"
]
private let baseTelegraPhPaths = [
    "telegra.ph/",
    "te.legra.ph/",
    "graph.org/",
    "t.me/iv?",
    "telegram.org/blog/",
    "telegram.org/tour/"
]

public func isTelegramWebShortLink(_ url: String) -> Bool {
    var urlWithScheme = url
    if !urlWithScheme.contains("://") {
        urlWithScheme = "https://\(urlWithScheme)"
    }
    guard let parsedUrl = URL(string: urlWithScheme), let host = parsedUrl.host?.lowercased() else {
        return false
    }
    if let scheme = parsedUrl.scheme?.lowercased(), scheme != "http" && scheme != "https" {
        return false
    }
    return telegramWebShortLinkHosts.contains(host)
}

extension ResolvedBotAdminRights {
    init?(_ string: String) {
        var rawValue: UInt32 = 0
        
        let components = string.lowercased().components(separatedBy: "+")
        if components.contains("change_info") {
            rawValue |= ResolvedBotAdminRights.changeInfo.rawValue
        }
        if components.contains("post_messages") {
            rawValue |= ResolvedBotAdminRights.postMessages.rawValue
        }
        if components.contains("delete_messages") {
            rawValue |= ResolvedBotAdminRights.deleteMessages.rawValue
        }
        if components.contains("edit_messages") {
            rawValue |= ResolvedBotAdminRights.editMessages.rawValue
        }
        if components.contains("restrict_members") {
            rawValue |= ResolvedBotAdminRights.restrictMembers.rawValue
        }
        if components.contains("invite_users") {
            rawValue |= ResolvedBotAdminRights.inviteUsers.rawValue
        }
        if components.contains("pin_messages") {
            rawValue |= ResolvedBotAdminRights.pinMessages.rawValue
        }
        if components.contains("promote_members") {
            rawValue |= ResolvedBotAdminRights.promoteMembers.rawValue
        }
        if components.contains("manage_video_chats") {
            rawValue |= ResolvedBotAdminRights.manageVideoChats.rawValue
        }
        if components.contains("manage_chat") {
            rawValue |= ResolvedBotAdminRights.manageChat.rawValue
        }
        if components.contains("manage_topics") {
            rawValue |= ResolvedBotAdminRights.manageTopics.rawValue
        }
        if components.contains("anonymous") {
            rawValue |= ResolvedBotAdminRights.canBeAnonymous.rawValue
        }
                
        if rawValue != 0 {
            self.init(rawValue: rawValue)
        } else {
            return nil
        }
    }
}

public enum ParsedInternalPeerUrlParameter {
    public enum Story {
        case live
        case id(Int32)
    }
    
    case botStart(String)
    case groupBotStart(String, ResolvedBotAdminRights?)
    case channelBotStart(String, ResolvedBotAdminRights?)
    case attachBotStart(String, String?)
    case gameStart(String)
    case channelMessage(Int32, Double?)
    case replyThread(Int32, Int32)
    case voiceChat(String?)
    case appStart(String, String?, ResolvedStartAppMode)
    case story(Story)
    case boost
    case text(String)
    case profile
    case direct
    case referrer(String)
    case storyFolder(Int64)
    case giftCollection(Int64)
    case noPaidMessagesToken(String)
}

public enum ParsedInternalUrl {
    public enum UrlPeerReference {
        case name(String)
        case id(EnginePeer.Id)
    }
    
    public enum UrlMessageSubject {
        case timecode(Double)
        case todoItem(Int32)
        case pollOption(String)
    }
    
    case peer(UrlPeerReference, ParsedInternalPeerUrlParameter?)
    case peerId(EnginePeer.Id)
    case privateMessage(messageId: EngineMessage.Id, threadId: Int32?, subject: UrlMessageSubject?)
    case stickerPack(name: String, type: StickerPackUrlType)
    case invoice(String)
    case join(String)
    case joinCall(String)
    case localization(String)
    case proxy(host: String, port: Int32, username: String?, password: String?, secret: Data?)
    case webProxy(host: String, path: String, secret: Data)
    case internalInstantView(url: String)
    case confirmationCode(Int)
    case cancelAccountReset(phone: String, hash: String)
    case share(url: String?, text: String?, to: String?)
    case wallpaper(WallpaperUrlParameter)
    case theme(String)
    case phone(String, String?, String?, String?, String?)
    case startAttach(String, String?, String?)
    case contactToken(String, String?)
    case chatFolder(slug: String)
    case premiumOffer(reference: String)
    case premiumGiftCode(slug: String)
    case messageLink(slug: String)
    case collectible(slug: String)
    case auction(slug: String)
    case oauth(url: String)
    case createBot(parentBot: String, username: String?, title: String?)
    case textStyle(slug: String)
    case botInvite(username: String)
    case sendGrams(queryItems: [URLQueryItem])
    /// `t.me/sendgrams/stake`: the wallet with its staking sheet.
    case walletStaking
    case externalUrl(url: String)
}

private enum ParsedUrl {
    case externalUrl(String)
    case internalUrl(ParsedInternalUrl)
}

public func parseInternalUrl(sharedContext: SharedAccountContext, context: AccountContext?, query: String) -> ParsedInternalUrl? {
    return parseInternalUrl(context: context, query: query)
}

// The parse itself needs no shared context; this overload lets tests run it without one.
func parseInternalUrl(context: AccountContext?, query: String) -> ParsedInternalUrl? {
    var query = query
    if query.hasPrefix("s/") {
        query = String(query[query.index(query.startIndex, offsetBy: 2)...])
    }
    if let components = URLComponents(string: "/" + query) {
        if components.path.components(separatedBy: "/").dropFirst().first?.lowercased() == "getpremium" {
            var reference = "tme_getpremium"
            if let ref = components.queryItems?.first(where: { $0.name == "ref" })?.value,
               !ref.isEmpty, ref.count <= 32,
               ref.rangeOfCharacter(from: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_").inverted) == nil {
                reference += "_" + ref.lowercased()
            }
            return .premiumOffer(reference: reference)
        }
        if components.path.lowercased() == "/sendgrams" || components.path.lowercased() == "/sendgrams/" {
            return .sendGrams(queryItems: components.queryItems ?? [])
        }
        if components.path.lowercased() == "/sendgrams/stake" || components.path.lowercased() == "/sendgrams/stake/" {
            return .walletStaking
        }
    }
    if query.hasSuffix("/") {
        query.removeLast()
    }
    if let components = URLComponents(string: "/" + query) {
        var pathComponents = components.path.components(separatedBy: "/")
        if !pathComponents.isEmpty {
            pathComponents.removeFirst()
        }
        if let lastComponent = pathComponents.last, lastComponent.isEmpty {
            pathComponents.removeLast()
        }
        if !pathComponents.isEmpty && !pathComponents[0].isEmpty {
            let peerName: String = pathComponents[0]
            
            if query.hasPrefix("tonsite/") {
                return .externalUrl(url: "tonsite://" + String(query[query.index(query.startIndex, offsetBy: "tonsite/".count)...]))
            }
            
            if pathComponents[0].hasPrefix("+") || pathComponents[0].hasPrefix("%20") {
                let component = pathComponents[0].replacingOccurrences(of: "%20", with: "+")
                if component.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789+").inverted) == nil {
                    var attach: String?
                    var startAttach: String?
                    var text: String?
                    var noPaidMessagesToken: String?
                    if let queryItems = components.queryItems {
                        for queryItem in queryItems {
                            if let value = queryItem.value {
                                if queryItem.name == "attach" {
                                    attach = value
                                } else if queryItem.name == "startattach" {
                                    startAttach = value
                                } else if queryItem.name == "text" {
                                    text = value
                                } else if queryItem.name == "free" {
                                    noPaidMessagesToken = value
                                }
                            }
                        }
                    }
                    
                    return .phone(component.replacingOccurrences(of: "+", with: ""), attach, startAttach, text, noPaidMessagesToken)
                } else {
                    return .join(String(component.dropFirst()))
                }
            }
            if pathComponents.count == 1 {
                if let queryItems = components.queryItems {
                    if peerName == "webproxy" {
                        // Deliberately the same strict rule the proxy editor applies, not a
                        // looser local loop: a link must resolve identically however the user
                        // reached it.
                        if let link = parseWebProxyLinkQueryItems(queryItems) {
                            return .webProxy(host: link.host, path: link.path, secret: link.secret)
                        }
                        return nil
                    }
                    if peerName == "socks" || peerName == "proxy" {
                        var server: String?
                        var port: String?
                        var user: String?
                        var pass: String?
                        var secret: Data?
                        if let queryItems = components.queryItems {
                            for queryItem in queryItems {
                                if let value = queryItem.value {
                                    if queryItem.name == "server" || queryItem.name == "proxy" {
                                        server = value
                                    } else if queryItem.name == "port" {
                                        port = value
                                    } else if queryItem.name == "user" {
                                        user = value
                                    } else if queryItem.name == "pass" {
                                        pass = value
                                    } else if queryItem.name == "secret" {
                                        let parsedSecret = MTProxySecret.parse(value)
                                        if let parsedSecret = parsedSecret {
                                            secret = parsedSecret.serialize()
                                        }
                                    }
                                }
                            }
                        }
                        
                        if let server = server, !server.isEmpty, let port = port, let portValue = Int32(port) {
                            return .proxy(host: server, port: portValue, username: user, password: pass, secret: secret)
                        }
                    } else if peerName == "iv" {
                        var url: String?
                        for queryItem in queryItems {
                            if let value = queryItem.value {
                                if queryItem.name == "url" {
                                    url = value
                                }
                            }
                        }
                        if let _ = url {
                            return .internalInstantView(url: "https://t.me/\(query)")
                        }
                    } else if peerName == "contact" {
                        var code: String?
                        for queryItem in queryItems {
                            if let value = queryItem.value {
                                if queryItem.name == "code" {
                                    code = value
                                }
                            }
                        }
                        if let code = code, let codeValue = Int(code) {
                            return .confirmationCode(codeValue)
                        }
                    } else if peerName == "confirmphone" {
                        var phone: String?
                        var hash: String?
                        for queryItem in queryItems {
                            if let value = queryItem.value {
                                if queryItem.name == "phone" {
                                    phone = value
                                } else if queryItem.name == "hash" {
                                    hash = value
                                }
                            }
                        }
                        if let phone = phone, let hash = hash {
                            return .cancelAccountReset(phone: phone, hash: hash)
                        }
                    } else if peerName == "msg" || peerName == "share" {
                        var url: String?
                        var text: String?
                        var to: String?
                        for queryItem in queryItems {
                            if let value = queryItem.value {
                                if queryItem.name == "url" {
                                    url = value
                                } else if queryItem.name == "text" {
                                    text = value.replacingOccurrences(of: "+", with: " ")
                                } else if queryItem.name == "to" && peerName != "share" {
                                    to = value
                                }
                            }
                        }
                        return .share(url: url, text: text, to: to)
                    } else if peerName == "boost" {
                        for queryItem in queryItems {
                            if queryItem.name == "c", let value = queryItem.value, let channelId = Int64(value), channelId > 0 {
                                let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(channelId))
                                return .peer(.id(peerId), .boost)
                            }
                        }
                    } else if peerName == "oauth" {
                        var token: String?
                        for queryItem in queryItems {
                            if let value = queryItem.value {
                                if queryItem.name == "startapp" {
                                    token = value
                                }
                            }
                        }
                        if let _ = token {
                            return .oauth(url: "https://t.me/\(query)")
                        }
                    } else {
                        if let value = queryItems.first(where: { $0.name == "free" })?.value, !value.isEmpty {
                            return .peer(.name(peerName), .noPaidMessagesToken(value))
                        }
                        for queryItem in queryItems {
                            if let value = queryItem.value {
                                if queryItem.name == "text" {
                                    return .peer(.name(peerName), .text(value))
                                } else if queryItem.name == "attach" {
                                    var startAttach: String?
                                    for queryItem in queryItems {
                                        if queryItem.name == "startattach", let value = queryItem.value {
                                            startAttach = value
                                            break
                                        }
                                    }
                                    return .peer(.name(peerName), .attachBotStart(value, startAttach))
                                } else if queryItem.name == "start" {
                                    var linkRefPrefix = "_tgr_"
                                    if let context {
                                        if let data = context.currentAppConfiguration.with({ $0 }).data, let value = data["starref_start_param_prefixes"] as? String {
                                            linkRefPrefix = value
                                        }
                                    }
                                    if value.hasPrefix(linkRefPrefix) {
                                        let referrer = String(value[value.index(value.startIndex, offsetBy: linkRefPrefix.count)...])
                                        return .peer(.name(peerName), .referrer(referrer))
                                    } else {
                                        return .peer(.name(peerName), .botStart(value))
                                    }
                                } else if queryItem.name == "startgroup" {
                                    var botAdminRights: ResolvedBotAdminRights?
                                    for queryItem in queryItems {
                                        if queryItem.name == "admin", let value = queryItem.value {
                                            botAdminRights = ResolvedBotAdminRights(value)
                                            break
                                        }
                                    }
                                    return .peer(.name(peerName), .groupBotStart(value, botAdminRights))
                                } else if queryItem.name == "startchannel" {
                                    var botAdminRights: ResolvedBotAdminRights?
                                    for queryItem in queryItems {
                                        if queryItem.name == "admin", let value = queryItem.value {
                                            botAdminRights = ResolvedBotAdminRights(value)
                                            break
                                        }
                                    }
                                    return .peer(.name(peerName), .channelBotStart(value, botAdminRights))
                                } else if queryItem.name == "game" {
                                    return .peer(.name(peerName), .gameStart(value))
                                } else if ["voicechat", "videochat", "livestream"].contains(queryItem.name) {
                                    return .peer(.name(peerName), .voiceChat(value))
                                } else if queryItem.name == "startattach" {
                                    var choose: String?
                                    for queryItem in queryItems {
                                        if queryItem.name == "choose", let value = queryItem.value {
                                            choose = value
                                            break
                                        }
                                    }
                                    return .startAttach(peerName, value, choose)
                                 } else if queryItem.name == "startapp" {
                                     var mode: ResolvedStartAppMode = .generic
                                     if let queryItems = components.queryItems {
                                         for queryItem in queryItems {
                                             if let value = queryItem.value {
                                                 if queryItem.name == "mode" {
                                                     switch value {
                                                     case "compact":
                                                         mode = .compact
                                                     case "fullscreen":
                                                         mode = .fullscreen
                                                     default:
                                                         break
                                                     }
                                                     break
                                                 }
                                             }
                                         }
                                     }
                                     return .peer(.name(peerName), .appStart("", queryItem.value, mode))
                                 } else if queryItem.name == "story" {
                                    if value == "live" {
                                        return .peer(.name(peerName), .story(.live))
                                    } else if let id = Int32(value) {
                                        return .peer(.name(peerName), .story(.id(id)))
                                    }
                                 } else if queryItem.name == "album" {
                                    if let id = Int64(value) {
                                        return .peer(.name(peerName), .storyFolder(id))
                                    }
                                 } else if queryItem.name == "ref", let referrer = queryItem.value {
                                     return .peer(.name(peerName), .referrer(referrer))
                                 }
                            } else if ["voicechat", "videochat", "livestream"].contains(queryItem.name)  {
                                return .peer(.name(peerName), .voiceChat(nil))
                            } else if queryItem.name == "startattach" {
                                var choose: String?
                                for queryItem in queryItems {
                                    if queryItem.name == "choose", let value = queryItem.value {
                                        choose = value
                                        break
                                    }
                                }
                                return .startAttach(peerName, nil, choose)
                            } else if queryItem.name == "startgroup" {
                                var botAdminRights: ResolvedBotAdminRights?
                                for queryItem in queryItems {
                                    if queryItem.name == "admin", let value = queryItem.value {
                                        botAdminRights = ResolvedBotAdminRights(value)
                                        break
                                    }
                                }
                                return .peer(.name(peerName), .groupBotStart("", botAdminRights))
                            } else if queryItem.name == "startchannel" {
                                var botAdminRights: ResolvedBotAdminRights?
                                for queryItem in queryItems {
                                    if queryItem.name == "admin", let value = queryItem.value {
                                        botAdminRights = ResolvedBotAdminRights(value)
                                        break
                                    }
                                }
                                return .peer(.name(peerName), .channelBotStart("", botAdminRights))
                            } else if queryItem.name == "boost" {
                                return .peer(.name(peerName), .boost)
                            } else if queryItem.name == "profile" {
                                return .peer(.name(peerName), .profile)
                            } else if queryItem.name == "direct" {
                                return .peer(.name(peerName), .direct)
                            } else if queryItem.name == "startapp" {
                                var mode: ResolvedStartAppMode = .generic
                                if let queryItems = components.queryItems {
                                    for queryItem in queryItems {
                                        if let value = queryItem.value {
                                            if queryItem.name == "mode" {
                                                switch value {
                                                case "compact":
                                                    mode = .compact
                                                case "fullscreen":
                                                    mode = .fullscreen
                                                default:
                                                    break
                                                }
                                                break
                                            }
                                        }
                                    }
                                }
                                return .peer(.name(peerName), .appStart("", queryItem.value, mode))
                            } else if queryItem.name == "ref", let referrer = queryItem.value {
                                return .peer(.name(peerName), .referrer(referrer))
                            }
                        }
                    }
                } else if pathComponents[0].hasPrefix(phonebookUsernamePathPrefix), let idValue = Int64(String(pathComponents[0][pathComponents[0].index(pathComponents[0].startIndex, offsetBy: phonebookUsernamePathPrefix.count)...])), idValue > 0 {
                    return .peerId(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(idValue)))
                } else if pathComponents[0].hasPrefix("$") || pathComponents[0].hasPrefix("%24") {
                    var component = pathComponents[0].replacingOccurrences(of: "%24", with: "$")
                    if component.hasPrefix("$") {
                        component = String(component[component.index(after: component.startIndex)...])
                    }
                    return .invoice(component)
                }
                return .peer(.name(peerName), nil)
            } else if pathComponents.count == 2 || pathComponents.count == 3 || pathComponents.count == 4 {
                if pathComponents[0] == "addstickers" {
                    return .stickerPack(name: pathComponents[1], type: .stickers)
                } else if pathComponents[0] == "addemoji" {
                    return .stickerPack(name: pathComponents[1], type: .emoji)
                } else if pathComponents[0] == "invoice" {
                    return .invoice(pathComponents[1])
                } else if pathComponents[0] == "joinchat" || pathComponents[0] == "joinchannel" {
                    return .join(pathComponents[1])
                } else if pathComponents[0] == "call" {
                    var callHash = pathComponents[1]
                    if callHash.hasPrefix("+") {
                        callHash = String(callHash.dropFirst())
                    }
                    return .joinCall(callHash)
                } else if pathComponents[0] == "setlanguage" {
                    return .localization(pathComponents[1])
                } else if pathComponents[0] == "login" {
                    if let code = Int(pathComponents[1]) {
                        return .confirmationCode(code)
                    }
                } else if peerName == "contact" {
                    let noPaidMessagesToken = components.queryItems?.first(where: { $0.name == "free" })?.value
                    return .contactToken(pathComponents[1], noPaidMessagesToken.flatMap { $0.isEmpty ? nil : $0 })
                } else if pathComponents[0] == "share" && pathComponents[1] == "url" {
                    if let queryItems = components.queryItems {
                        var url: String?
                        var text: String?
                        for queryItem in queryItems {
                            if let value = queryItem.value {
                                if queryItem.name == "url" {
                                    url = value
                                } else if queryItem.name == "text" {
                                    text = value
                                }
                            }
                        }
                        
                        if let url = url {
                            return .share(url: url, text: text, to: nil)
                        }
                    }
                    return nil
                } else if pathComponents[0] == "bg" {
                    let component = pathComponents[1]
                    let parameter: WallpaperUrlParameter
                    if [6, 8].contains(component.count), component.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789abcdefABCDEF").inverted) == nil, let color = UIColor(hexString: component) {
                        parameter = .color(color)
                    } else if [13, 15, 17].contains(component.count), component.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789abcdefABCDEF-~").inverted) == nil {
                        var rotation: Int32?
                        if let queryItems = components.queryItems {
                            for queryItem in queryItems {
                                if let value = queryItem.value {
                                    if queryItem.name == "rotation" {
                                        rotation = wallpaperUrlRotation(value)
                                    }
                                }
                            }
                        }
                        if component.contains("~") {
                            let components = component.components(separatedBy: "~")

                            var colors: [UInt32] = []
                            if components.count >= 2 && components.count <= 4 {
                                colors = components.compactMap { component in
                                    return UIColor(hexString: component)?.rgb
                                }
                            }

                            if !colors.isEmpty {
                                parameter = .gradient(colors, rotation)
                            } else {
                                return nil
                            }
                        } else {
                            let components = component.components(separatedBy: "-")
                            if components.count == 2, let topColor = UIColor(hexString: components[0]), let bottomColor = UIColor(hexString: components[1])  {
                                parameter = .gradient([topColor.rgb, bottomColor.rgb], rotation)
                            } else {
                                return nil
                            }
                        }
                    } else if component.contains("~") {
                        let components = component.components(separatedBy: "~")
                        if components.count >= 1 && components.count <= 4 {
                            let colors = components.compactMap { component in
                                return UIColor(hexString: component)?.rgb
                            }
                            parameter = .gradient(colors, nil)
                        } else {
                            parameter = .color(UIColor(rgb: 0xffffff))
                        }
                    } else {
                        var options: WallpaperPresentationOptions = []
                        var intensity: Int32?
                        var colors: [UInt32] = []
                        var rotation: Int32?
                        if let queryItems = components.queryItems {
                            for queryItem in queryItems {
                                if let value = queryItem.value {
                                    if queryItem.name == "mode" {
                                        for option in value.components(separatedBy: "+") {
                                            switch option.lowercased() {
                                                case "motion":
                                                    options.insert(.motion)
                                                case "blur":
                                                    options.insert(.blur)
                                                default:
                                                    break
                                            }
                                        }
                                    } else if queryItem.name == "bg_color" {
                                        if [6, 8].contains(value.count), value.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789abcdefABCDEF").inverted) == nil, let color = UIColor(hexString: value) {
                                            colors = [color.rgb]
                                        } else if [13, 15, 17].contains(value.count), value.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789abcdefABCDEF-").inverted) == nil {
                                            let components = value.components(separatedBy: "-")
                                            if components.count == 2, let topColorValue = UIColor(hexString: components[0]), let bottomColorValue = UIColor(hexString: components[1]) {
                                                colors = [topColorValue.rgb, bottomColorValue.rgb]
                                            }
                                        } else if value.contains("~") {
                                            let components = value.components(separatedBy: "~")
                                            if components.count >= 2 && components.count <= 4 {
                                                colors = components.compactMap { component in
                                                    return UIColor(hexString: component)?.rgb
                                                }
                                            }
                                        }
                                    } else if queryItem.name == "intensity" {
                                        intensity = wallpaperUrlIntensity(value)
                                    } else if queryItem.name == "rotation" {
                                        rotation = wallpaperUrlRotation(value)
                                    }
                                }
                            }
                        }
                        parameter = .slug(component, options, colors, intensity, rotation)
                    }
                    return .wallpaper(parameter)
                } else if pathComponents[0] == "addtheme" {
                    return .theme(pathComponents[1])
                } else if pathComponents[0] == "nft" {
                    return .collectible(slug: pathComponents[1])
                } else if pathComponents[0] == "auction" {
                    return .auction(slug: pathComponents[1])
                } else if pathComponents[0] == "addlist" || pathComponents[0] == "folder" || pathComponents[0] == "list" {
                    return .chatFolder(slug: pathComponents[1])
                } else if pathComponents[0] == "boost", pathComponents.count == 2 {
                    return .peer(.name(pathComponents[1]), .boost)
                } else if pathComponents[0] == "giftcode", pathComponents.count == 2 {
                    return .premiumGiftCode(slug: pathComponents[1])
                } else if pathComponents.count >= 2 && pathComponents[0] == "newbot" {
                    let parentBot = pathComponents[1]
                    var username: String?
                    if pathComponents.count >= 3 {
                        username = pathComponents[2]
                    }
                    var title: String?
                    for queryItem in components.queryItems ?? [] {
                        if let value = queryItem.value {
                            if queryItem.name == "name" {
                                title = value.replacingOccurrences(of: "+", with: " ")
                            }
                        }
                    }
                    return .createBot(parentBot: parentBot, username: username, title: title)
                } else if pathComponents.count == 2 && pathComponents[0] == "botinvite" {
                    return .botInvite(username: pathComponents[1])
                } else if pathComponents.count >= 2 && pathComponents[0] == "addstyle" {
                    return .textStyle(slug: pathComponents[1])
                } else if pathComponents[0] == "m" {
                    return .messageLink(slug: pathComponents[1])
                } else if pathComponents.count == 3 && pathComponents[0] == "c" {
                    if let channelId = Int64(pathComponents[1]), let messageId = Int32(pathComponents[2]), channelId > 0 {
                        var threadId: Int32?
                        var subject: ParsedInternalUrl.UrlMessageSubject?
                        if let queryItems = components.queryItems {
                            for queryItem in queryItems {
                                if let value = queryItem.value {
                                    if queryItem.name == "thread" || queryItem.name == "topic" {
                                        if let intValue = Int32(value) {
                                            threadId = intValue
                                        }
                                    } else if queryItem.name == "t" {
                                        if let timestampValue = hTmeParseDuration(value), timestampValue != 0 {
                                            subject = .timecode(Double(timestampValue))
                                        }
                                    } else if queryItem.name == "task" {
                                        if let intValue = Int32(value) {
                                            subject = .todoItem(intValue)
                                        }
                                    } else if queryItem.name == "option" {
                                        subject = .pollOption(value)
                                    }
                                }
                            }
                        }
                        return .privateMessage(messageId: EngineMessage.Id(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(channelId)), namespace: Namespaces.Message.Cloud, id: messageId), threadId: threadId, subject: subject)
                    } else {
                        return nil
                    }
                } else if pathComponents.count >= 3 && pathComponents[1] == "s" {
                    if pathComponents[2] == "live" {
                        return .peer(.name(pathComponents[0]), .story(.live))
                    } else if let storyId = Int32(pathComponents[2]) {
                        return .peer(.name(pathComponents[0]), .story(.id(storyId)))
                    } else {
                        return nil
                    }
                } else if pathComponents.count >= 3 && pathComponents[1] == "c" {
                    if let collectionId = Int64(pathComponents[2]) {
                        return .peer(.name(pathComponents[0]), .giftCollection(collectionId))
                    } else {
                        return nil
                    }
                } else if pathComponents.count == 4 && pathComponents[0] == "c" {
                    if let channelId = Int64(pathComponents[1]),  let threadId = Int32(pathComponents[2]), let messageId = Int32(pathComponents[3]), channelId > 0 {
                        var subject: ParsedInternalUrl.UrlMessageSubject?
                        if let queryItems = components.queryItems {
                            for queryItem in queryItems {
                                if let value = queryItem.value {
                                    if queryItem.name == "t" {
                                        if let timestampValue = hTmeParseDuration(value), timestampValue != 0 {
                                            subject = .timecode(Double(timestampValue))
                                        }
                                    } else if queryItem.name == "task" {
                                        if let intValue = Int32(value) {
                                            subject = .todoItem(intValue)
                                        }
                                    } else if queryItem.name == "option" {
                                        subject = .pollOption(value)
                                    }
                                }
                            }
                        }
                        return .privateMessage(messageId: EngineMessage.Id(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(channelId)), namespace: Namespaces.Message.Cloud, id: messageId), threadId: threadId, subject: subject)
                    } else {
                        return nil
                    }
                } else if pathComponents.count == 2 && pathComponents[0] == "c" {
                    if let channelId = Int64(pathComponents[1]), channelId > 0 {
                        var threadId: Int32?
                        var boost: Bool = false
                        if let queryItems = components.queryItems {
                            for queryItem in queryItems {
                                if let value = queryItem.value {
                                    if queryItem.name == "thread" || queryItem.name == "topic" {
                                        if let intValue = Int32(value) {
                                            threadId = intValue
                                        }
                                    }
                                } else {
                                    if queryItem.name == "boost" {
                                        boost = true
                                    }
                                }
                            }
                        }
                        
                        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(channelId))
                        if boost {
                            return .peer(.id(peerId), .boost)
                        } else if let threadId = threadId {
                            return .peer(.id(peerId), .replyThread(threadId, threadId))
                        } else {
                            return nil
                        }
                    } else {
                        return nil
                    }
                } else if pathComponents.count >= 3 && pathComponents[1] == "a" {
                    if let folderId = Int64(pathComponents[2]) {
                        return .peer(.name(pathComponents[0]), .storyFolder(folderId))
                    } else {
                        return nil
                    }
                } else if let value = Int32(pathComponents[1]) {
                    var threadId: Int32?
                    var commentId: Int32?
                    var timecode: Double?
                    if let queryItems = components.queryItems {
                        for queryItem in queryItems {
                            if let value = queryItem.value {
                                if queryItem.name == "thread" || queryItem.name == "topic" {
                                    if let intValue = Int32(value) {
                                        threadId = intValue
                                    }
                                } else if queryItem.name == "comment" {
                                    if let intValue = Int32(value) {
                                        commentId = intValue
                                    }
                                } else if queryItem.name == "t" {
                                    if let timestampValue = hTmeParseDuration(value), timestampValue != 0 {
                                        timecode = Double(timestampValue)
                                    }
                                }
                            }
                        }
                    }
                    
                    if pathComponents.count >= 3, let subMessageId = Int32(pathComponents[2]) {
                        return .peer(.name(peerName), .replyThread(value, subMessageId))
                    } else if let threadId = threadId {
                        return .peer(.name(peerName), .replyThread(threadId, value))
                    } else if let commentId = commentId {
                        return .peer(.name(peerName), .replyThread(value, commentId))
                    } else {
                        return .peer(.name(peerName), .channelMessage(value, timecode))
                    }
                } else if pathComponents.count == 2 {
                    let appName = pathComponents[1]
                    var startApp: String?
                    var mode: ResolvedStartAppMode = .generic
                    if let queryItems = components.queryItems {
                        for queryItem in queryItems {
                            if let value = queryItem.value {
                                if queryItem.name == "startapp" {
                                    startApp = value
                                }
                                if queryItem.name == "mode" {
                                    switch value {
                                    case "compact":
                                        mode = .compact
                                    case "fullscreen":
                                        mode = .fullscreen
                                    default:
                                        break
                                    }
                                }
                            }
                        }
                    }
                    return .peer(.name(peerName), .appStart(appName, startApp, mode))
                } else {
                    return nil
                }
            }
        } else {
            return nil
        }
    }
    return nil
}

private func resolveNoPaidMessagesToken(context: AccountContext, peer: EnginePeer, token: String) -> Signal<ResolveInternalUrlResult, NoError> {
    guard case let .user(user) = peer, user.botInfo == nil, peer.id != context.account.peerId else {
        return .single(.result(.peer(peer._asPeer(), .chat(textInputState: nil, subject: nil, peekData: nil))))
    }
    return .single(.result(.noPaidMessagesToken(peer: peer._asPeer(), token: token)))
}

private enum ResolveInternalUrlResult {
    case progress
    case result(ResolvedUrl?)
}

// Resolves a link that points inside a forum topic.
//
// A link whose target message *is* the topic's root message (`messageId.id == threadId`) addresses
// the topic itself, not a message within it — that is the canonical topic link, e.g.
// `t.me/<name>/<threadId>` or `t.me/c/<channelId>/<threadId>`. Resolving it to a specific message
// would pin the history anchor to the topic's very first message, so the topic would always open at
// its oldest message instead of at the unread position. Returning `.replyThread` leaves the anchor
// unset, which lets it fall back to `maxReadIncomingMessageId`.
//
// `.replyThread` carries no thread id: every consumer rederives one as `Int64(messageId.id)`, which is
// well-formed only because the equality below holds. Widening that condition therefore means changing
// the case that is returned, not just the set of links that collapse.
//
// The forum flags — not the numeric comparison — are what exclude monoforums. A monoforum's `threadId`
// is a `PeerId.toInt64()`, and for a `CloudUser` peer (namespace 0) that is just the raw user id, so it
// can collide with a small message id. `isForum` and `isMonoforum` are independent server flags, so
// both are checked. A monoforum link therefore always takes the `.replyThreadMessage` branch below,
// where `isMonoforumPost` tells the consumer to open the sublist by thread id rather than rediscover
// it from a root message id it does not have.
private func resolvedForumTopicUrl(channel: TelegramChannel, threadId: Int64, messageId: EngineMessage.Id) -> ResolvedUrl {
    if channel.flags.contains(.isForum), !channel.flags.contains(.isMonoforum), threadId == Int64(messageId.id) {
        return .replyThread(messageId: messageId)
    }
    return .replyThreadMessage(
        replyThreadMessage: ChatReplyThreadMessage(
            peerId: channel.id,
            threadId: threadId,
            channelMessageId: nil,
            isChannelPost: false,
            isForumPost: true,
            isMonoforumPost: channel.flags.contains(.isMonoforum),
            maxMessage: nil,
            maxReadIncomingMessageId: nil,
            maxReadOutgoingMessageId: nil,
            unreadCount: 0,
            initialFilledHoles: IndexSet(),
            initialAnchor: .automatic,
            isNotAvailable: false
        ),
        messageId: messageId
    )
}

private func resolveInternalUrl(context: AccountContext, url: ParsedInternalUrl) -> Signal<ResolveInternalUrlResult, NoError> {
    switch url {
        case let .premiumOffer(reference):
            return .single(.result(.premiumOffer(reference: reference)))
        case .walletStaking:
            return .single(.result(.walletStaking))
        case let .sendGrams(queryItems):
            var walletUrl = URLComponents(string: "https://t.me/sendgrams")!
            walletUrl.queryItems = queryItems
            walletUrl.percentEncodedQuery = walletUrl.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            if let value = walletUrl.string, WalletContext.isTonConnectUrl(value) {
                return .single(.result(.sendGrams(transfer: nil, tonConnectUrl: value)))
            }
            guard let link = SendGramsLink(queryItems: queryItems) else {
                return .complete()
            }
            guard let recipient = link.recipient else {
                return .single(.result(.sendGrams(transfer: nil)))
            }
            if recipient.hasPrefix("@") {
                return context.engine.peers.resolvePeerByName(name: String(recipient.dropFirst()), referrer: nil)
                |> map { result -> ResolveInternalUrlResult in
                    switch result {
                    case .progress:
                        return .progress
                    case let .result(peer):
                        guard let peer, case let .user(user) = peer,
                              user.isGenericUser, !peer.isService, peer.id != context.account.peerId else {
                            return .result(.inaccessiblePeer)
                        }
                        return .result(.sendGrams(transfer: WalletSendRequest(recipient: .peer(peer), amountNanograms: link.amountNanograms)))
                    }
                }
            } else {
                guard WalletContext.transferAddress(from: recipient) != nil else {
                    return .complete()
                }
                return .single(.result(.sendGrams(transfer: WalletSendRequest(recipient: .address(recipient), amountNanograms: link.amountNanograms))))
            }
        case let .phone(phone, attach, startAttach, text, noPaidMessagesToken):
            return context.engine.peers.resolvePeerByPhone(phone: phone)
            |> mapToSignal { peer -> Signal<ResolveInternalUrlResult, NoError> in
                if let noPaidMessagesToken, let peer {
                    return resolveNoPaidMessagesToken(context: context, peer: peer, token: noPaidMessagesToken)
                }
                if let peer = peer?._asPeer() {
                    var textInputState: ChatTextInputState?
                    if let text, !text.isEmpty {
                        textInputState = ChatTextInputState(inputText: NSAttributedString(string: text))
                    }
                    if let attach = attach {
                        return context.engine.peers.resolvePeerByName(name: attach, referrer: nil)
                        |> map { result -> ResolveInternalUrlResult in
                            switch result {
                            case .progress:
                                return .progress
                            case let .result(botPeer):
                                if let botPeer = botPeer?._asPeer() {
                                    return .result(.peer(peer, .withAttachBot(ChatControllerInitialAttachBotStart(botId: botPeer.id, payload: startAttach, justInstalled: false))))
                                } else {
                                    return .result(.peer(peer, .chat(textInputState: textInputState, subject: nil, peekData: nil)))
                                }
                            }
                        }
                    } else {
                        return .single(.result(.peer(peer, .chat(textInputState: textInputState, subject: nil, peekData: nil))))
                    }
                } else {
                    return .single(.result(.peer(nil, .info(nil))))
                }
            }
        case let .peer(reference, parameter):
            let resolvedPeer: Signal<ResolvePeerResult, NoError>
            switch reference {
            case let .name(name):
                var referrer: String?
                if case let .referrer(value) = parameter {
                    referrer = value
                }
                resolvedPeer = context.engine.peers.resolvePeerByName(name: name, referrer: referrer)
                |> mapToSignal { result -> Signal<ResolvePeerResult, NoError> in
                    switch result {
                    case .progress:
                        return .single(.progress)
                    case let .result(peer):
                        return .single(.result(peer))
                    }
                }
            case let .id(id):
                if id.namespace == Namespaces.Peer.CloudChannel {
                    resolvedPeer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id))
                    |> mapToSignal { peer -> Signal<ResolvePeerResult, NoError> in
                        let foundPeer: Signal<ResolvePeerResult, NoError>
                        if let peer = peer {
                            foundPeer = .single(.result(peer))
                        } else {
                            foundPeer = .single(.progress) |> then(context.engine.peers.findChannelById(channelId: id.id._internalGetInt64Value())
                            |> map { peer -> ResolvePeerResult in
                                return .result(peer)
                            })
                        }
                        return foundPeer
                    }
                } else {
                    resolvedPeer = .single(.result(nil))
                }
            }
        
            return resolvedPeer
            |> mapToSignal { result -> Signal<ResolveInternalUrlResult, NoError> in
                guard case let .result(peer) = result else {
                    return .single(.progress)
                }
                
                if let peer = peer {
                    if let parameter = parameter {
                        switch parameter {
                            case let .noPaidMessagesToken(token):
                                return resolveNoPaidMessagesToken(context: context, peer: peer, token: token)
                            case .profile:
                                return .single(.result(.peer(peer._asPeer(), .info(nil))))
                            case .direct:
                                if case let .channel(channel) = peer, let monoforumId = channel.linkedMonoforumId {
                                    return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: monoforumId))
                                    |> mapToSignal { peer -> Signal<EnginePeer?, NoError> in
                                        if let peer {
                                            return .single(peer)
                                        } else {
                                            return context.engine.peers.fetchAndUpdateCachedPeerData(peerId: channel.id)
                                            |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                                                if result {
                                                    return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: monoforumId))
                                                } else {
                                                    return .single(nil)
                                                }
                                            }
                                        }
                                    }
                                    |> map { peer -> ResolveInternalUrlResult in
                                        if let peer {
                                            return .result(.peer(peer._asPeer(), .chat(textInputState: nil, subject: nil, peekData: nil)))
                                        } else {
                                            return .result(.peer(nil, .info(nil)))
                                        }
                                    }
                                } else {
                                    return .single(.result(.peer(nil, .info(nil))))
                                }
                            case let .text(text):
                                var textInputState: ChatTextInputState?
                                if !text.isEmpty {
                                    textInputState = ChatTextInputState(inputText: NSAttributedString(string: text))
                                }
                                return .single(.result(.peer(peer._asPeer(), .chat(textInputState: textInputState, subject: nil, peekData: nil))))
                            case let .botStart(payload):
                                return .single(.result(.botStart(peer: peer._asPeer(), payload: payload)))
                            case let .groupBotStart(payload, adminRights):
                                return .single(.result(.groupBotStart(peerId: peer.id, payload: payload, adminRights: adminRights, peerType: .group)))
                            case let .channelBotStart(payload, adminRights):
                                return .single(.result(.groupBotStart(peerId: peer.id, payload: payload, adminRights: adminRights, peerType: .channel)))
                            case let .gameStart(game):
                                return .single(.result(.gameStart(peerId: peer.id, game: game)))
                            case let .attachBotStart(name, payload):
                                return context.engine.peers.resolvePeerByName(name: name, referrer: nil)
                                |> mapToSignal { botPeerResult -> Signal<ResolveInternalUrlResult, NoError> in
                                    switch botPeerResult {
                                    case .progress:
                                        return .single(.progress)
                                    case let .result(botPeer):
                                        if let botPeer = botPeer {
                                            return .single(.result(.peer(peer._asPeer(), .withAttachBot(ChatControllerInitialAttachBotStart(botId: botPeer.id, payload: payload, justInstalled: false)))))
                                        } else {
                                            return .single(.result(.peer(peer._asPeer(), .chat(textInputState: nil, subject: nil, peekData: nil))))
                                        }
                                    }
                                }
                            case let .appStart(name, payload, mode):
                                if name.isEmpty {
                                    if case let .user(user) = peer, let botInfo = user.botInfo, botInfo.flags.contains(.hasWebApp) {
                                        return .single(.result(.peer(peer._asPeer(), .withBotApp(ChatControllerInitialBotAppStart(botApp: nil, payload: payload, justInstalled: false, mode: mode)))))
                                    } else {
                                        return .single(.result(.peer(peer._asPeer(), .chat(textInputState: nil, subject: nil, peekData: nil))))
                                    }
                                } else {
                                    return .single(.progress) |> then(context.engine.messages.getBotApp(botId: peer.id, shortName: name, cached: false)
                                    |> map(Optional.init)
                                    |> `catch` { _ -> Signal<BotApp?, NoError> in
                                        return .single(nil)
                                    }
                                    |> mapToSignal { botApp -> Signal<ResolveInternalUrlResult, NoError> in
                                        if let botApp {
                                            return .single(.result(.peer(peer._asPeer(), .withBotApp(ChatControllerInitialBotAppStart(botApp: botApp, payload: payload, justInstalled: false, mode: mode)))))
                                        } else {
                                            return .single(.result(.peer(peer._asPeer(), .chat(textInputState: nil, subject: nil, peekData: nil))))
                                        }
                                    })
                                }
                            case let .channelMessage(id, timecode):
                                if case let .channel(channel) = peer, channel.isForumOrMonoForum {
                                    let messageId = EngineMessage.Id(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: id)
                                    return context.engine.messages.getMessagesLoadIfNecessary([messageId], strategy: .cloud(skipLocal: false))
                                    |> `catch` { _ in
                                        return .single(.result([]))
                                    }
                                    |> mapToSignal { result -> Signal<ResolveInternalUrlResult, NoError> in
                                        switch result {
                                        case .progress:
                                            return .single(.progress)
                                        case let .result(messages):
                                            if let threadId = messages.first?.threadId {
                                                return context.engine.peers.fetchForumChannelTopic(id: channel.id, threadId: threadId)
                                                |> map { result -> ResolveInternalUrlResult in
                                                    switch result {
                                                    case .progress:
                                                        return .progress
                                                    case let .result(info):
                                                        if let _ = info {
                                                            return .result(resolvedForumTopicUrl(channel: channel, threadId: threadId, messageId: messageId))
                                                        } else {
                                                            return .result(.peer(peer._asPeer(), .chat(textInputState: nil, subject: nil, peekData: nil)))
                                                        }
                                                    }
                                                }
                                            } else {
                                                return .single(.result(.peer(peer._asPeer(), .chat(textInputState: nil, subject: nil, peekData: nil))))
                                            }
                                        }
                                    }
                                } else {
                                    return .single(.result(.channelMessage(peer: peer._asPeer(), messageId: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), timecode: timecode)))
                                }
                            case let .replyThread(id, replyId):
                                let replyThreadMessageId = EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id)
                            
                                if case let .channel(channel) = peer, channel.isForumOrMonoForum {
                                    return context.engine.peers.fetchForumChannelTopic(id: channel.id, threadId: Int64(replyThreadMessageId.id))
                                    |> map { result -> ResolveInternalUrlResult in
                                        switch result {
                                        case .progress:
                                            return .progress
                                        case let .result(info):
                                            if let _ = info {
                                                return .result(resolvedForumTopicUrl(channel: channel, threadId: Int64(replyThreadMessageId.id), messageId: EngineMessage.Id(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: replyId)))
                                            } else {
                                                return .result(.peer(peer._asPeer(), .chat(textInputState: nil, subject: nil, peekData: nil)))
                                            }
                                        }
                                    }
                                } else {
                                    return .single(.progress) |> then(context.engine.messages.fetchChannelReplyThreadMessage(messageId: replyThreadMessageId, atMessageId: replyId)
                                    |> map(Optional.init)
                                    |> `catch` { _ -> Signal<ChatReplyThreadMessage?, NoError> in
                                        return .single(nil)
                                    }
                                    |> map { result -> ResolveInternalUrlResult in
                                        guard let result = result else {
                                            return .result(.channelMessage(peer: peer._asPeer(), messageId: replyThreadMessageId, timecode: nil))
                                        }
                                        return .result(.replyThreadMessage(replyThreadMessage: result, messageId: EngineMessage.Id(peerId: result.peerId, namespace: Namespaces.Message.Cloud, id: replyId)))
                                    })
                                }
                            case let .voiceChat(invite):
                                return .single(.result(.joinVoiceChat(peer.id, invite)))
                            case let .story(story):
                                switch story {
                                case .live:
                                    return .single(.progress)
                                    |> then(context.engine.messages.pollAndGetLiveStory(peerId: peer.id)
                                    |> map { id -> ResolveInternalUrlResult in
                                        if let id {
                                            return .result(.story(peerId: peer.id, id: id))
                                        } else {
                                            return .result(nil)
                                        }
                                    })
                                case let .id(id):
                                    return .single(.progress)
                                    |> then(context.engine.messages.refreshStories(peerId: peer.id, ids: [id])
                                    |> map { _ -> ResolveInternalUrlResult in
                                    }
                                    |> then(.single(.result(.story(peerId: peer.id, id: id)))))
                                }
                            case .boost:
                                return .single(.progress) 
                                |> then(
                                    combineLatest(
                                        context.engine.peers.getChannelBoostStatus(peerId: peer.id),
                                        context.engine.peers.getMyBoostStatus()
                                    )
                                    |> map { boostStatus, myBoostStatus -> ResolveInternalUrlResult in
                                        return .result(.boost(peerId: peer.id, status: boostStatus, myBoostStatus: myBoostStatus))
                                    }
                                )
                            case .referrer:
                                return .single(.result(.peer(peer._asPeer(), .chat(textInputState: nil, subject: nil, peekData: nil))))
                            case let .storyFolder(folderId):
                                return .single(.result(.storyFolder(peerId: peer.id, id: folderId)))
                            case let .giftCollection(collectionId):
                                return .single(.result(.giftCollection(peerId: peer.id, id: collectionId)))
                        }
                    } else {
                        return .single(.result(.peer(peer._asPeer(), .chat(textInputState: nil, subject: nil, peekData: nil))))
                    }
                } else {
                    if case .boost = parameter {
                        return .single(.result(.boost(peerId: nil, status: nil, myBoostStatus: nil)))
                    } else {
                        return .single(.result(.peer(nil, .info(nil))))
                    }
                }
            }
        case let .peerId(peerId):
            return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> mapToSignal { peer -> Signal<ResolveInternalUrlResult, NoError> in
                if let peer = peer {
                    return .single(.result(.peer(peer._asPeer(), .chat(textInputState: nil, subject: nil, peekData: nil))))
                } else {
                    return .single(.result(.inaccessiblePeer))
                }
            }
        case let .contactToken(token, noPaidMessagesToken):
        return .single(.progress) |> then(context.engine.peers.importContactToken(token: token)
            |> mapToSignal { peer -> Signal<ResolveInternalUrlResult, NoError> in
                if let noPaidMessagesToken, let peer {
                    return resolveNoPaidMessagesToken(context: context, peer: peer, token: noPaidMessagesToken)
                }
                if let peer = peer {
                    return .single(.result(.peer(peer._asPeer(), .info(nil))))
                } else {
                    return .single(.result(.peer(nil, .info(nil))))
                }
            })
        case let .privateMessage(messageId, threadId, subject):
            return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: messageId.peerId))
            |> mapToSignal { peer -> Signal<ResolveInternalUrlResult, NoError> in
                let foundPeer: Signal<EnginePeer?, NoError>
                if let peer = peer {
                    foundPeer = .single(peer)
                } else {
                    foundPeer = context.engine.peers.findChannelById(channelId: messageId.peerId.id._internalGetInt64Value())
                }
                return .single(.progress) |> then(foundPeer
                |> mapToSignal { foundPeer -> Signal<ResolveInternalUrlResult, NoError> in
                    if let foundPeer = foundPeer {
                        if case let .channel(channel) = foundPeer, channel.isForumOrMonoForum {
                            if let threadId = threadId {
                                return context.engine.peers.fetchForumChannelTopic(id: channel.id, threadId: Int64(threadId))
                                |> map { result -> ResolveInternalUrlResult in
                                    switch result {
                                    case .progress:
                                        return .progress
                                    case let .result(info):
                                        if let _ = info {
                                            return .result(resolvedForumTopicUrl(channel: channel, threadId: Int64(threadId), messageId: messageId))
                                        } else {
                                            return .result(.peer(peer?._asPeer(), .chat(textInputState: nil, subject: nil, peekData: nil)))
                                        }
                                    }
                                }
                            } else {
                                return context.engine.messages.getMessagesLoadIfNecessary([messageId], strategy: .cloud(skipLocal: false))
                                |> `catch` { _ in
                                    return .single(.result([]))
                                }
                                |> mapToSignal { result -> Signal<ResolveInternalUrlResult, NoError> in
                                    switch result {
                                    case .progress:
                                        return .single(.progress)
                                    case let .result(messages):
                                        if let threadId = messages.first?.threadId {
                                            return context.engine.peers.fetchForumChannelTopic(id: channel.id, threadId: threadId)
                                            |> map { result -> ResolveInternalUrlResult in
                                                switch result {
                                                case .progress:
                                                    return .progress
                                                case let .result(info):
                                                    if let _ = info {
                                                        return .result(resolvedForumTopicUrl(channel: channel, threadId: threadId, messageId: messageId))
                                                    } else {
                                                        return .result(.peer(peer?._asPeer(), .chat(textInputState: nil, subject: nil, peekData: nil)))
                                                    }
                                                }
                                            }
                                        } else {
                                            return context.engine.peers.fetchForumChannelTopic(id: channel.id, threadId: Int64(messageId.id))
                                            |> map { result -> ResolveInternalUrlResult in
                                                switch result {
                                                case .progress:
                                                    return .progress
                                                case let .result(info):
                                                    if let _ = info {
                                                        return .result(.replyThread(messageId: messageId))
                                                    } else {
                                                        return .result(.peer(foundPeer._asPeer(), .chat(textInputState: nil, subject: nil, peekData: nil)))
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        } else if let threadId = threadId {
                            let replyThreadMessageId = EngineMessage.Id(peerId: foundPeer.id, namespace: Namespaces.Message.Cloud, id: threadId)
                            return .single(.progress) |> then(context.engine.messages.fetchChannelReplyThreadMessage(messageId: replyThreadMessageId, atMessageId: messageId.id)
                            |> map(Optional.init)
                            |> `catch` { _ -> Signal<ChatReplyThreadMessage?, NoError> in
                                return .single(nil)
                            }
                            |> map { result -> ResolveInternalUrlResult in
                                guard let result = result else {
                                    var timecode: Double?
                                    if case let .timecode(timecodeValue) = subject {
                                        timecode = timecodeValue
                                    }
                                    return .result(.channelMessage(peer: foundPeer._asPeer(), messageId: replyThreadMessageId, timecode: timecode))
                                }
                                return .result(.replyThreadMessage(replyThreadMessage: result, messageId: messageId))
                            })
                        } else {
                            var timecode: Double?
                            if case let .timecode(timecodeValue) = subject {
                                timecode = timecodeValue
                            }
                            var highlightSubject: EngineMessageReplyInnerSubject?
                            switch subject {
                            case let .todoItem(todoItemId):
                                highlightSubject = .todoItem(todoItemId)
                            case let .pollOption(pollOption):
                                let decodeBase64: (String) -> Data? = { string in
                                    var string = string.replacingOccurrences(of: "-", with: "+")
                                        .replacingOccurrences(of: "_", with: "/")
                                    while string.count % 4 != 0 {
                                        string.append("=")
                                    }
                                    return Data(base64Encoded: string)
                                }
                                if let opaqueIdentifier = decodeBase64(pollOption) {
                                    highlightSubject = .pollOption(opaqueIdentifier)
                                }
                            default:
                                break
                            }
                            return .single(.result(.peer(foundPeer._asPeer(), .chat(textInputState: nil, subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil, subject: highlightSubject), timecode: timecode, setupReply: false), peekData: nil))))
                        }
                    } else {
                        return .single(.result(.inaccessiblePeer))
                    }
                })
            }
        case let .stickerPack(name, type):
            return .single(.result(.stickerPack(name: name, type: type)))
        case let .chatFolder(slug):
            return .single(.result(.chatFolder(slug: slug)))
        case let .invoice(slug):
            return .single(.progress) |> then(context.engine.payments.fetchBotPaymentInvoice(source: .slug(slug))
            |> map(Optional.init)
            |> `catch` { _ -> Signal<TelegramMediaInvoice?, NoError> in
                return .single(nil)
            }
            |> map { invoice -> ResolveInternalUrlResult in
                guard let invoice = invoice else {
                    return .result(.invoice(slug: slug, invoice: nil))
                }
                return .result(.invoice(slug: slug, invoice: invoice))
            })
        case let .join(link):
            return .single(.result(.join(link)))
        case let .joinCall(link):
            return .single(.result(.joinCall(link)))
        case let .localization(identifier):
            return .single(.result(.localization(identifier)))
        case let .proxy(host, port, username, password, secret):
            return .single(.result(.proxy(host: host, port: port, username: username, password: password, secret: secret)))
        case let .webProxy(host, path, secret):
            return .single(.result(.webProxy(host: host, path: path, secret: secret)))
        case let .internalInstantView(url):
            return resolveInstantViewUrl(account: context.account, url: url)
            |> map { result in
                switch result {
                case .progress:
                    return .progress
                case let .result(result):
                    return .result(result)
                }
            }
        case let .confirmationCode(code):
            return .single(.result(.confirmationCode(code)))
        case let .cancelAccountReset(phone, hash):
            return .single(.result(.cancelAccountReset(phone: phone, hash: hash)))
        case let .share(url, text, to):
            return .single(.result(.share(url: url, text: text, to: to)))
        case let .wallpaper(parameter):
            return .single(.result(.wallpaper(parameter)))
        case let .theme(slug):
            return .single(.result(.theme(slug)))
        case let .startAttach(name, payload, chooseValue):
            var choose: ResolvedBotChoosePeerTypes = []
            if let chooseValue = chooseValue?.lowercased() {
                let components = chooseValue.components(separatedBy: "+")
                if components.contains("users") {
                    choose.insert(.users)
                }
                if components.contains("bots") {
                    choose.insert(.bots)
                }
                if components.contains("groups") {
                    choose.insert(.groups)
                }
                if components.contains("channels") {
                    choose.insert(.channels)
                }
            }
            return context.engine.peers.resolvePeerByName(name: name, referrer: nil)
            |> mapToSignal { result -> Signal<ResolveInternalUrlResult, NoError> in
                switch result {
                case .progress:
                    return .single(.progress)
                case let .result(peer):
                    if let peer = peer {
                        return .single(.result(.startAttach(peerId: peer.id, payload: payload, choose: !choose.isEmpty ? choose : nil)))
                    } else {
                        return .single(.result(.inaccessiblePeer))
                    }
                }
            }
        case let .premiumGiftCode(slug):
            return .single(.result(.premiumGiftCode(slug: slug)))
        case let .collectible(slug):
            return .single(.progress) |> then(context.engine.payments.getUniqueStarGift(slug: slug)
            |> map { gift -> ResolveInternalUrlResult in
                return .result(.collectible(.gift(gift)))
            })
            |> `catch` { error -> Signal<ResolveInternalUrlResult, NoError> in
                switch error {
                case .alreadyBurned:
                    return .single(.result(.collectible(.alreadyBurned)))
                default:
                    return .single(.result(.collectible(.invalidSlug)))
                }
            }
        case let .auction(slug):
            if let giftAuctionsManager = context.giftAuctionsManager {
                return .single(.progress) |> then(giftAuctionsManager.auctionContext(for: .slug(slug))
                |> map { auction -> ResolveInternalUrlResult in
                    return .result(.auction(auction: auction))
                })
            } else {
                return .single(.result(nil))
            }
        case let .messageLink(slug):
            return .single(.progress)
            |> then(context.engine.peers.resolveMessageLink(slug: slug)
            |> mapToSignal { result -> Signal<ResolveInternalUrlResult, NoError> in
                guard let result else {
                    return .single(.result(.messageLink(link: nil)))
                }
                var customEmojiIds: [Int64] = []
                for entity in result.entities {
                    if case let .CustomEmoji(_, fileId) = entity.type {
                        if !customEmojiIds.contains(fileId) {
                            customEmojiIds.append(fileId)
                        }
                    }
                }
                
                return context.engine.stickers.resolveInlineStickers(fileIds: customEmojiIds)
                |> mapToSignal { _ -> Signal<ResolveInternalUrlResult, NoError> in
                    return .single(.result(.messageLink(link: result)))
                }
            })
        case let .externalUrl(url):
            return .single(.result(.externalUrl(url)))
        case let .oauth(url):
            return .single(.result(.oauth(url: url)))
        case let .createBot(parentBotName, username, title):
            return context.engine.peers.resolvePeerByName(name: parentBotName, referrer: nil)
            |> mapToSignal { result -> Signal<ResolveInternalUrlResult, NoError> in
                switch result {
                case .progress:
                    return .single(.progress)
                case let .result(peer):
                    if let peer {
                        return .single(.result(.createBot(parentBot: peer.id, username: username, title: title)))
                    } else {
                        return .single(.result(.inaccessiblePeer))
                    }
                }
            }
        case let .botInvite(username):
            return context.engine.peers.resolvePeerByName(name: username, referrer: nil)
            |> mapToSignal { result -> Signal<ResolveInternalUrlResult, NoError> in
                switch result {
                case .progress:
                    return .single(.progress)
                case let .result(peer):
                    if let peer {
                        return .single(.result(.botInvite(peerId: peer.id)))
                    } else {
                        return .single(.result(.inaccessiblePeer))
                    }
                }
            }
        case let .textStyle(slug):
            let signal: Signal<ResolveInternalUrlResult, NoError> = context.engine.messages.requestAIMessageStyle(slug: slug)
            |> map { result -> ResolveInternalUrlResult in
                guard let result else {
                    return .result(nil)
                }
                guard case let .custom(style) = result.style.content else {
                    return .result(nil)
                }
                return .result(.textStyle(style: style, initialPreview: result.initialPreview))
            }
            return .single(.progress)
            |> then(signal)
    }
}

public func isTelegramMeLink(_ url: String) -> Bool {
    let schemes = ["http://", "https://", ""]
    for basePath in baseTelegramMePaths {
        for scheme in schemes {
            let basePrefix = scheme + basePath + "/"
            if url.lowercased().hasPrefix(basePrefix) {
                return true
            }
        }
    }
    return false
}

public func isTelegraPhLink(_ url: String) -> Bool {
    let schemes = ["http://", "https://", ""]
    for basePath in baseTelegraPhPaths {
        for scheme in schemes {
            let basePrefix = scheme + basePath
            if url.lowercased().hasPrefix(basePrefix) {
                return true
            }
        }
    }
    return false
}

public func parseProxyUrl(sharedContext: SharedAccountContext, url: String) -> (host: String, port: Int32, username: String?, password: String?, secret: Data?)? {
    let schemes = ["http://", "https://", ""]
    for basePath in baseTelegramMePaths {
        for scheme in schemes {
            let basePrefix = scheme + basePath + "/"
            if url.lowercased().hasPrefix(basePrefix) {
                if let internalUrl = parseInternalUrl(sharedContext: sharedContext, context: nil, query: String(url[basePrefix.endIndex...])), case let .proxy(host, port, username, password, secret) = internalUrl {
                    return (host, port, username, password, secret)
                }
            }
        }
    }
    if let parsedUrl = URL(string: url), parsedUrl.scheme == "tg", let host = parsedUrl.host, let query = parsedUrl.query {
        if let internalUrl = parseInternalUrl(sharedContext: sharedContext, context: nil, query: host + "?" + query), case let .proxy(host, port, username, password, secret) = internalUrl {
            return (host, port, username, password, secret)
        }
    }
    
    return nil
}

public func parseStickerPackUrl(sharedContext: SharedAccountContext, url: String) -> String? {
    let schemes = ["http://", "https://", ""]
    for basePath in baseTelegramMePaths {
        for scheme in schemes {
            let basePrefix = scheme + basePath + "/"
            if url.lowercased().hasPrefix(basePrefix) {
                if let internalUrl = parseInternalUrl(sharedContext: sharedContext, context: nil, query: String(url[basePrefix.endIndex...])), case let .stickerPack(name, _) = internalUrl {
                    return name
                }
            }
        }
    }
    if let parsedUrl = URL(string: url), parsedUrl.scheme == "tg", let host = parsedUrl.host, let query = parsedUrl.query {
        if let internalUrl = parseInternalUrl(sharedContext: sharedContext, context: nil, query: host + "?" + query), case let .stickerPack(name, _) = internalUrl {
            return name
        }
    }
    
    return nil
}

public func parseWallpaperUrl(sharedContext: SharedAccountContext, url: String) -> WallpaperUrlParameter? {
    let schemes = ["http://", "https://", ""]
    for basePath in baseTelegramMePaths {
        for scheme in schemes {
            let basePrefix = scheme + basePath + "/"
            if url.lowercased().hasPrefix(basePrefix) {
                if let internalUrl = parseInternalUrl(sharedContext: sharedContext, context: nil, query: String(url[basePrefix.endIndex...])), case let .wallpaper(wallpaper) = internalUrl {
                    return wallpaper
                }
            }
        }
    }
    if let parsedUrl = URL(string: url), parsedUrl.scheme == "tg", let host = parsedUrl.host, let query = parsedUrl.query {
        if let internalUrl = parseInternalUrl(sharedContext: sharedContext, context: nil, query: host + "?" + query), case let .wallpaper(wallpaper) = internalUrl {
            return wallpaper
        }
    }
    
    return nil
}

public func parseAdUrl(sharedContext: SharedAccountContext, context: AccountContext, url: String) -> ParsedInternalUrl? {
    let schemes = ["http://", "https://", ""]
    for basePath in baseTelegramMePaths {
        for scheme in schemes {
            let basePrefix = scheme + basePath + "/"
            if url.lowercased().hasPrefix(basePrefix) {
                if let internalUrl = parseInternalUrl(sharedContext: sharedContext, context: context, query: String(url[basePrefix.endIndex...])), case .peer = internalUrl {
                    return internalUrl
                }
            }
        }
    }
    if let parsedUrl = URL(string: url), parsedUrl.scheme == "tg", let host = parsedUrl.host, let query = parsedUrl.query {
        if let internalUrl = parseInternalUrl(sharedContext: sharedContext, context: context, query: host + "?" + query), case .peer = internalUrl {
            return internalUrl
        }
    }
    
    return nil
}

public func parseFullInternalUrl(sharedContext: SharedAccountContext, context: AccountContext, url: String) -> ParsedInternalUrl? {
    return parseFullInternalUrl(context: context, url: url)
}

// Like parseInternalUrl(context:query:), callable from tests without a shared context.
func parseFullInternalUrl(context: AccountContext?, url: String) -> ParsedInternalUrl? {
    let schemes = ["http://", "https://", ""]
    for basePath in baseTelegramMePaths {
        for scheme in schemes {
            let basePrefix = scheme + basePath + "/"
            if url.lowercased().hasPrefix(basePrefix) {
                if let internalUrl = parseInternalUrl(context: context, query: String(url[basePrefix.endIndex...])) {
                    return internalUrl
                }
            }
        }
    }
    return nil
}

private struct UrlHandlingConfiguration {
    static var defaultValue: UrlHandlingConfiguration {
        return UrlHandlingConfiguration(domains: [], urlAuthDomains: [])
    }
    
    public let domains: [String]
    public let urlAuthDomains: [String]
    
    fileprivate init(domains: [String], urlAuthDomains: [String]) {
        self.domains = domains
        self.urlAuthDomains = urlAuthDomains
    }
    
    static func with(appConfiguration: AppConfiguration) -> UrlHandlingConfiguration {
        if let data = appConfiguration.data {
            let urlAuthDomains = data["url_auth_domains"] as? [String] ?? []
            if let domains = data["autologin_domains"] as? [String] {
                return UrlHandlingConfiguration(domains: domains, urlAuthDomains: urlAuthDomains)
            }
        }
        return .defaultValue
    }
}

public func resolveUrlImpl(context: AccountContext, peerId: EnginePeer.Id?, url: String, skipUrlAuth: Bool) -> Signal<ResolveUrlResult, NoError> {
    let schemes = ["http://", "https://", ""]
    
    return ApplicationSpecificNotice.getSecretChatLinkPreviews(accountManager: context.sharedContext.accountManager)
    |> mapToSignal { linkPreviews -> Signal<ResolveUrlResult, NoError> in
        return context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.App(), TelegramEngine.EngineData.Item.Configuration.Links())
        |> mapToSignal { appConfiguration, linksConfiguration -> Signal<ResolveUrlResult, NoError> in
            let urlHandlingConfiguration = UrlHandlingConfiguration.with(appConfiguration: appConfiguration)
            
            var skipUrlAuth = skipUrlAuth
            if let peerId = peerId, peerId.namespace == Namespaces.Peer.SecretChat {
                if let linkPreviews = linkPreviews, linkPreviews {
                } else {
                    skipUrlAuth = true
                }
            }
            
            var url = url
            if !url.contains("://") && !url.hasPrefix("tel:") && !url.hasPrefix("mailto:") && !url.hasPrefix("calshow:") {
                if !(url.hasPrefix("http") || url.hasPrefix("https")) {
                    if let mappedURL = URL(string: "https://\(url)"), let host = mappedURL.host, host.lowercased().hasSuffix(".ton") {
                        url = "tonsite://\(url)"
                    } else {
                        url = "http://\(url)"
                    }
                }
            }
            
            if let urlValue = URL(string: url), let host = urlValue.host?.lowercased() {
                if urlHandlingConfiguration.domains.contains(host), var components = URLComponents(string: url) {
                    components.scheme = "https"
                    var queryItems = components.queryItems ?? []
                    queryItems.append(URLQueryItem(name: "autologin_token", value: linksConfiguration.autologinToken))
                    components.queryItems = queryItems
                    url = components.url?.absoluteString ?? url
                } else if !skipUrlAuth && urlHandlingConfiguration.urlAuthDomains.contains(host) {
                    return .single(.result(.urlAuth(url)))
                }
            }
            
            if isTelegramWebShortLink(url) {
                return .single(.result(.externalUrl(url)))
            }

            for basePath in baseTelegramMePaths {
                for scheme in schemes {
                    let basePrefix = scheme + basePath + "/"
                    var url = url
                    let lowercasedUrl = url.lowercased()
                    if (lowercasedUrl.hasPrefix(scheme) && (lowercasedUrl.hasSuffix(".\(basePath)") || lowercasedUrl.contains(".\(basePath)/") || lowercasedUrl.contains(".\(basePath)?"))) {
                        let restUrl = String(url[scheme.endIndex...])
                        if let slashRange = restUrl.range(of: "/"), let baseRange = restUrl.range(of: basePath), slashRange.lowerBound < baseRange.lowerBound {
                        } else {
                            url = basePrefix + restUrl.replacingOccurrences(of: ".\(basePath)/", with: "/").replacingOccurrences(of: ".\(basePath)", with: "")
                        }
                    }
                    if url.lowercased().hasPrefix(basePrefix) {
                        if let internalUrl = parseInternalUrl(sharedContext: context.sharedContext, context: context, query: String(url[basePrefix.endIndex...])) {
                            return resolveInternalUrl(context: context, url: internalUrl)
                            |> map { result -> ResolveUrlResult in
                                switch result {
                                case .progress:
                                    return .progress
                                case let .result(resolved):
                                    if let resolved = resolved {
                                        return .result(resolved)
                                    } else {
                                        return .result(.externalUrl(url))
                                    }
                                }
                            }
                        } else {
                            return .single(.result(.externalUrl(url)))
                        }
                    }
                }
            }
            for basePath in baseTelegraPhPaths {
                for scheme in schemes {
                    let basePrefix = scheme + basePath
                    if url.lowercased().hasPrefix(basePrefix) {
                        return resolveInstantViewUrl(account: context.account, url: url)
                    }
                }
            }
            return .single(.result(.externalUrl(url)))
        }
    }
}

public func resolveInstantViewUrl(account: Account, url: String) -> Signal<ResolveUrlResult, NoError> {
    return webpagePreview(account: account, urls: [url])
    |> mapToSignal { result -> Signal<ResolveUrlResult, NoError> in
        switch result {
        case .progress:
            return .single(.progress)
        case let .result(webpageResult):
            if let webpageResult = webpageResult {
                if case let .Loaded(content) = webpageResult.webpage.content {
                    if content.instantPage != nil {
                        var anchorValue: String?
                        if let anchorRange = url.range(of: "#") {
                            let anchor = url[anchorRange.upperBound...]
                            if !anchor.isEmpty {
                                anchorValue = String(anchor)
                            }
                        }
                        return .single(.result(.instantView(webpageResult.webpage, anchorValue)))
                    } else {
                        return .single(.result(.externalUrl(url)))
                    }
                } else {
                    return .complete()
                }
            } else {
                return .single(.result(.externalUrl(url)))
            }
        }
    }
}

public func cleanDomain(url: String) -> (domain: String, fullUrl: String) {
    if let parsedUrl = URL(string: url) {
        let host: String?
        let scheme = parsedUrl.scheme ?? "https"
        if #available(iOS 16.0, *) {
            host = parsedUrl.host(percentEncoded: true)?.lowercased()
        } else {
            host = parsedUrl.host?.lowercased()
        }
        return (host ?? url, "\(scheme)://\(host ?? "")")
    } else {
        return (url, url)
    }
}

// A t.me/bg link's pattern intensity (-100...100) and gradient rotation (0..<360), nil when out of range: a link
// preview takes abs(intensity) while it lays out, and the wallpaper gallery adds to the rotation.
private func wallpaperUrlIntensity(_ value: String) -> Int32? {
    guard let intensity = Int32(value), (-100 ... 100).contains(intensity) else {
        return nil
    }
    return intensity
}

private func wallpaperUrlRotation(_ value: String) -> Int32? {
    guard let rotation = Int32(value), (0 ..< 360).contains(rotation) else {
        return nil
    }
    return rotation
}

// Optional hours, optional minutes, optional seconds
private let hTmeDurationRegex = try? NSRegularExpression(pattern: "^(?:(\\d+)h)?(?:(\\d+)m)?(?:(\\d+)s)?$", options: [])

// Seconds in the `t` parameter of a t.me message link, or nil when it is malformed or outside 0...Int32.max.
// It comes from untrusted links and is parsed while a chat lays out its inline URL buttons, so it must never trap.
func hTmeParseDuration(_ durationStr: String) -> Int? {
    let maxDuration = Int(Int32.max)
    
    // Search for a match
    let range = NSRange(durationStr.startIndex..., in: durationStr)
    if let regex = hTmeDurationRegex, let match = regex.firstMatch(in: durationStr, options: [], range: range) {
        var result = 0
        // Capture groups for hours, minutes and seconds
        for (group, multiplier) in [(1, 3600), (2, 60), (3, 1)] {
            let nsRange = match.range(at: group)
            guard nsRange.location != NSNotFound, let substringRange = Range(nsRange, in: durationStr) else {
                continue
            }
            guard let value = Int(durationStr[substringRange]) else {
                return nil
            }
            let (product, productOverflow) = value.multipliedReportingOverflow(by: multiplier)
            let (sum, sumOverflow) = result.addingReportingOverflow(product)
            if productOverflow || sumOverflow || sum > maxDuration {
                return nil
            }
            result = sum
        }
        return result
    }
    
    // If the string didn't match the pattern, parse it as a positive integer
    guard let value = Int(durationStr), value >= 0, value <= maxDuration else {
        return nil
    }
    return value
}

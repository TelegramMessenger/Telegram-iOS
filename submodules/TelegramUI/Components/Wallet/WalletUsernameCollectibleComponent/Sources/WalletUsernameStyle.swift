import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramPresentationData
import TelegramUIPreferences

public struct WalletUsernameBackdrop: Equatable, Codable {
    private enum CodingKeys: String, CodingKey {
        case centerColor = "c"
        case edgeColor = "e"
        case patternColor = "p"
    }

    public let centerColor: UInt32
    public let edgeColor: UInt32
    public let patternColor: UInt32
    /// Stands in, in the theme's placeholder colour, until the username's colours are known: no pattern, no sparkles.
    public private(set) var isPlaceholder: Bool = false
    private var placeholderTextColor: UInt32 = 0

    public init(centerColor: UInt32, edgeColor: UInt32, patternColor: UInt32) {
        self.centerColor = centerColor
        self.edgeColor = edgeColor
        self.patternColor = patternColor
    }

    public static func placeholder(theme: PresentationTheme) -> WalletUsernameBackdrop {
        let color = theme.list.mediaPlaceholderColor.rgb
        var backdrop = WalletUsernameBackdrop(centerColor: color, edgeColor: color, patternColor: color)
        backdrop.isPlaceholder = true
        backdrop.placeholderTextColor = theme.list.itemSecondaryTextColor.rgb
        return backdrop
    }

    public var titleColor: UIColor {
        return self.isPlaceholder ? UIColor(rgb: self.placeholderTextColor) : .white
    }

    public var subtitleColor: UIColor {
        return self.isPlaceholder ? UIColor(rgb: self.placeholderTextColor).withAlphaComponent(0.75) : UIColor.white.withAlphaComponent(0.75)
    }

    /// The glass of buttons and pills over the plate.
    public var overlayColor: UIColor {
        return self.isPlaceholder ? .clear : UIColor(rgb: self.patternColor).withAlphaComponent(0.4)
    }

    /// The glass of the sheet's controls and header buttons, as the gift header does it.
    public var controlColor: UIColor {
        if self.isPlaceholder {
            return UIColor(rgb: self.centerColor).mixedWith(.black, alpha: 0.25)
        }
        return UIColor(rgb: self.centerColor).mixedWith(UIColor(rgb: self.edgeColor), alpha: 0.5).mixedWith(.white, alpha: 0.2)
    }
}

/// What is kept on disk of a username's info, to draw it at once on the next launch.
private struct WalletUsernameCachedInfo: Codable {
    var purchaseDate: Int32
    var currency: String
    var currencyAmount: Int64
    var cryptoCurrency: String
    var cryptoCurrencyAmount: Int64
    var url: String
    var isBotAllowed: Bool
    var backdrop: TelegramShareThemeBackdrop?
    var assignedToPeerId: Int64?
    var ownerAddress: String?
    var isAssignedToMyWallet: Bool?

    init(info: TelegramCollectibleItemInfo) {
        self.purchaseDate = info.purchaseDate
        self.currency = info.currency
        self.currencyAmount = info.currencyAmount
        self.cryptoCurrency = info.cryptoCurrency
        self.cryptoCurrencyAmount = info.cryptoCurrencyAmount
        self.url = info.url
        self.isBotAllowed = info.isBotAllowed
        self.backdrop = info.backdrop
        self.assignedToPeerId = info.assignedToPeerId?.toInt64()
        self.ownerAddress = info.ownerAddress
        self.isAssignedToMyWallet = info.isAssignedToMyWallet
    }

    func info(username: String) -> TelegramCollectibleItemInfo {
        return TelegramCollectibleItemInfo(
            subject: .username(username),
            purchaseDate: self.purchaseDate,
            currency: self.currency,
            currencyAmount: self.currencyAmount,
            cryptoCurrency: self.cryptoCurrency,
            cryptoCurrencyAmount: self.cryptoCurrencyAmount,
            url: self.url,
            isBotAllowed: self.isBotAllowed,
            backdrop: self.backdrop,
            assignedToPeerId: self.assignedToPeerId.flatMap { EnginePeer.Id($0) },
            ownerAddress: self.ownerAddress,
            isAssignedToMyWallet: self.isAssignedToMyWallet ?? false
        )
    }
}

/// Each username's info (`fragment.getCollectibleInfo`) and the colours of its card (its `backdrop`). The info is kept
/// in the account's item cache and read from it first, then fetched once per username per session; the wallet reads
/// its usernames' cache as soon as it opens, so that their plates draw in their colours from the first frame.
public final class WalletUsernameBackdrops {
    public static let shared = WalletUsernameBackdrops()

    /// When a username's info has no backdrop: neutral grey, as Fragment's own cover of a username.
    public static let fallback = WalletUsernameBackdrop(centerColor: 0x9C9FA6, edgeColor: 0x6E727A, patternColor: 0x4E5158)

    private var infos: [String: TelegramCollectibleItemInfo] = [:]
    private var cacheRequested = Set<String>()
    private var loading = Set<String>()
    private var fetched = Set<String>()
    private let revisionPromise = ValuePromise<Int>(0, ignoreRepeated: true)
    private var revision = 0
    private let disposables = DisposableSet()

    private init() {
    }

    /// Fires when any username's info arrives.
    public var updated: Signal<Int, NoError> {
        return self.revisionPromise.get()
    }

    /// The username's colours; nil while its info is unknown.
    public func backdrop(username: String) -> WalletUsernameBackdrop? {
        guard let info = self.infos[username.lowercased()] else {
            return nil
        }
        return info.backdrop.flatMap(WalletUsernameBackdrop.init(backdrop:)) ?? WalletUsernameBackdrops.fallback
    }

    /// The username's colours, or the theme's placeholder while they are unknown.
    public func backdrop(username: String, theme: PresentationTheme) -> WalletUsernameBackdrop {
        return self.backdrop(username: username) ?? .placeholder(theme: theme)
    }

    public func info(username: String) -> TelegramCollectibleItemInfo? {
        return self.infos[username.lowercased()]
    }

    /// Keeps an info fetched elsewhere (the profile fetches its own), and stores it in the cache.
    public func set(context: AccountContext, info: TelegramCollectibleItemInfo, username: String) {
        let key = username.lowercased()
        self.fetched.insert(key)
        self.loading.remove(key)
        if self.infos[key] == info {
            return
        }
        self.infos[key] = info
        let _ = context.engine.itemCache.put(collectionId: ApplicationSpecificItemCacheCollectionId.walletUsernameBackdrops, id: EngineDataBuffer(key), item: WalletUsernameCachedInfo(info: info)).start()
        self.bump()
    }

    private func bump() {
        self.revision += 1
        self.revisionPromise.set(self.revision)
    }

    /// The username's info as it is now and whenever it changes; nil until it is known.
    public func infoSignal(username: String) -> Signal<TelegramCollectibleItemInfo?, NoError> {
        return self.revisionPromise.get()
        |> map { [weak self] _ -> TelegramCollectibleItemInfo? in
            return self?.info(username: username)
        }
        |> distinctUntilChanged(isEqual: { $0 == $1 })
    }

    /// Reads the cached info of each username not read yet. The wallet calls it as soon as it knows its usernames.
    public func preload(context: AccountContext, usernames: [String]) {
        for username in usernames {
            let key = username.lowercased()
            if self.infos[key] != nil || self.cacheRequested.contains(key) {
                continue
            }
            self.cacheRequested.insert(key)
            self.disposables.add((context.engine.data.get(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.walletUsernameBackdrops, id: EngineDataBuffer(key)))
            |> deliverOnMainQueue).start(next: { [weak self] entry in
                guard let self, self.infos[key] == nil, let cached = entry?.get(WalletUsernameCachedInfo.self) else {
                    return
                }
                self.infos[key] = cached.info(username: username)
                self.bump()
            }))
        }
    }

    /// Fetches the username's info again (after it was assigned elsewhere), keeping the old one until the new arrives.
    public func reload(context: AccountContext, username: String) {
        self.disposables.add((context.engine.peers.getCollectibleUsernameInfo(username: username)
        |> deliverOnMainQueue).start(next: { [weak self] info in
            if let self, let info {
                self.set(context: context, info: info, username: username)
            }
        }))
    }

    /// Reads each username's cached info, then fetches it, once per session.
    public func load(context: AccountContext, usernames: [String]) {
        self.preload(context: context, usernames: usernames)
        for username in usernames {
            let key = username.lowercased()
            if self.fetched.contains(key) || self.loading.contains(key) {
                continue
            }
            // A failed fetch stays in `loading`, so that the grid's updates do not retry it over and over.
            self.loading.insert(key)
            self.disposables.add((context.engine.peers.getCollectibleUsernameInfo(username: username)
            |> deliverOnMainQueue).start(next: { [weak self] info in
                if let self, let info {
                    self.set(context: context, info: info, username: username)
                }
            }))
        }
    }
}

private extension WalletUsernameBackdrop {
    init(backdrop: TelegramShareThemeBackdrop) {
        self.init(
            centerColor: UInt32(bitPattern: backdrop.centerColor),
            edgeColor: UInt32(bitPattern: backdrop.edgeColor),
            patternColor: UInt32(bitPattern: backdrop.patternColor)
        )
    }
}

/// A collectible's username without its "@" or ".t.me", as the wallet names it.
public func walletCollectibleUsername(name: String) -> String {
    var username = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if username.hasPrefix("@") {
        username.removeFirst()
    }
    if username.lowercased().hasSuffix(".t.me") {
        username.removeLast(".t.me".count)
    }
    return username
}

import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import DualRoundVideoModel

/// The recording screen's features behind Telegram Premium, in the order of the paywall's pages.
public enum DualVideoMessageFeature: Int, CaseIterable {
    case dual
    case shapes
    case effects
}

/// Who has the features behind Premium: worked out here, handed to the screen.
public struct DualVideoMessageFeatures: Equatable {
    public enum State: Equatable {
        case open
        /// Its button carries a lock: a tap opens the paywall.
        case locked
        /// Not there: no Premium, and it cannot be bought (or, for Dual, one camera only).
        case absent
    }

    /// The server's key: any value opens all three for everybody.
    public static let killswitchKey = "ios_killswitch_disable_dual_video_premium"

    public var dual: State
    public var shapes: State
    public var effects: State
    /// The account has Premium: what the paywall may congratulate on.
    public var isPremium: Bool

    public init(dual: State, shapes: State, effects: State, isPremium: Bool) {
        self.dual = dual
        self.shapes = shapes
        self.effects = effects
        self.isPremium = isPremium
    }

    /// The server's key wins over everything, then Premium, then the purchase block.
    public static func resolve(killswitchValue: Any?, isPremium: Bool, isPurchaseBlocked: Bool, isDualSupported: Bool) -> DualVideoMessageFeatures {
        let state: State
        if killswitchValue != nil || isPremium {
            state = .open
        } else if isPurchaseBlocked {
            state = .absent
        } else {
            state = .locked
        }
        return DualVideoMessageFeatures(dual: isDualSupported ? state : .absent, shapes: state, effects: state, isPremium: isPremium)
    }

    /// While the screen is open, features only open: what is in use goes on if Premium runs out, and the next recording
    /// starts locked.
    public func following(_ newer: DualVideoMessageFeatures) -> DualVideoMessageFeatures {
        func follow(_ current: State, _ newer: State) -> State {
            return newer == .open ? .open : current
        }
        return DualVideoMessageFeatures(
            dual: follow(self.dual, newer.dual),
            shapes: follow(self.shapes, newer.shapes),
            effects: follow(self.effects, newer.effects),
            isPremium: newer.isPremium
        )
    }

    public subscript(_ feature: DualVideoMessageFeature) -> State {
        switch feature {
        case .dual:
            return self.dual
        case .shapes:
            return self.shapes
        case .effects:
            return self.effects
        }
    }

    /// The paywall's pages, in order.
    public var locked: [DualVideoMessageFeature] {
        return DualVideoMessageFeature.allCases.filter { self[$0] == .locked }
    }

    /// The shape a recording starts in: the one picked last, only with the shapes open.
    public func startShape(remembered: DualRoundVideoShape) -> DualRoundVideoShape {
        return self.shapes == .open ? remembered : .circle
    }

    public func startsWithEffects(remembered: Bool) -> Bool {
        return self.effects == .open && remembered
    }
}

extension DualVideoMessageFeatures {
    /// As they are now.
    public static func current(context: AccountContext, isDualSupported: Bool) -> DualVideoMessageFeatures {
        return self.resolve(
            killswitchValue: context.getAppConfigValue(self.killswitchKey),
            isPremium: context.isPremium,
            isPurchaseBlocked: PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 }).isPremiumDisabled,
            isDualSupported: isDualSupported,
            debug: self.debugOverride
        )
    }

    /// Following the account and the server's configuration; on the main queue.
    public static func updates(context: AccountContext, isDualSupported: Bool) -> Signal<DualVideoMessageFeatures, NoError> {
        return context.engine.data.subscribe(
            TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId),
            TelegramEngine.EngineData.Item.Configuration.App()
        )
        |> map { peer, appConfiguration -> DualVideoMessageFeatures in
            return self.resolve(
                killswitchValue: appConfiguration.data?[self.killswitchKey],
                isPremium: peer?.isPremium ?? false,
                isPurchaseBlocked: PremiumConfiguration.with(appConfiguration: appConfiguration).isPremiumDisabled,
                isDualSupported: isDualSupported,
                debug: self.debugOverride
            )
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue
    }

    private struct DebugOverride {
        var isPremium: Bool?
        var isPurchaseBlocked: Bool?
    }

    /// `-DVMDebugPremium 0` is an account without Premium, `1` one with it; `-DVMDebugPremiumBlocked 1`: it cannot be
    /// bought.
    private static var debugOverride: DebugOverride {
        var result = DebugOverride()
        #if DEBUG
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "DVMDebugPremium") != nil {
            result.isPremium = defaults.bool(forKey: "DVMDebugPremium")
        }
        if defaults.object(forKey: "DVMDebugPremiumBlocked") != nil {
            result.isPurchaseBlocked = defaults.bool(forKey: "DVMDebugPremiumBlocked")
        }
        #endif
        return result
    }

    private static func resolve(killswitchValue: Any?, isPremium: Bool, isPurchaseBlocked: Bool, isDualSupported: Bool, debug: DebugOverride) -> DualVideoMessageFeatures {
        return self.resolve(
            killswitchValue: killswitchValue,
            isPremium: debug.isPremium ?? isPremium,
            isPurchaseBlocked: debug.isPurchaseBlocked ?? isPurchaseBlocked,
            isDualSupported: isDualSupported
        )
    }
}

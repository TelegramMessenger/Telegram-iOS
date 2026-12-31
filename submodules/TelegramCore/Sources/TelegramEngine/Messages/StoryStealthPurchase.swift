import Foundation
import Postbox
import SwiftSignalKit
import NetworkPrimitives
internal import TelegramApi

/// Why the server did not turn Stealth Mode on.
public enum StoryStealthModeError: Equatable {
    /// It is on or cooling down: `stars` buy it now, `seconds` make it free again.
    case starsNeeded(stars: Int64, seconds: Int32)
    /// The same where nothing is for sale.
    case wait(seconds: Int32)
    case balanceTooLow
    case premiumRequired
    case generic
}

public struct StoryStealthModeConfiguration: Equatable {
    /// How far back a free activation hides views, in seconds.
    public let pastPeriod: Int32
    /// How long the mode lasts, and what one purchase adds.
    public let futurePeriod: Int32
    /// The price of one purchase, nil when nothing is for sale.
    public let stars: Int64?

    public init(pastPeriod: Int32, futurePeriod: Int32, stars: Int64?) {
        self.pastPeriod = pastPeriod
        self.futurePeriod = futurePeriod
        self.stars = stars
    }

    public static func with(appConfiguration: AppConfiguration) -> StoryStealthModeConfiguration {
        func value(_ key: String) -> Int32? {
            return (appConfiguration.data?[key] as? Double).flatMap { Int32(exactly: $0) }.flatMap { $0 > 0 ? $0 : nil }
        }
        return StoryStealthModeConfiguration(
            pastPeriod: value("stories_stealth_past_period") ?? 5 * 60,
            futurePeriod: value("stories_stealth_future_period") ?? 25 * 60,
            stars: value("stories_stealth_stars_amount").flatMap { Int64($0) }
        )
    }
}

/// What a refusal means, nil for one after which the request is sent again.
private func storyStealthModeError(_ error: MTRpcError) -> StoryStealthModeError? {
    let text = error.errorDescription ?? ""
    let floodWaitPrefix = "FLOOD_WAIT_"
    if text.hasPrefix(floodWaitPrefix) {
        let parts = text.dropFirst(floodWaitPrefix.count).components(separatedBy: "_OR_STARS_")
        guard let seconds = parts.first.flatMap({ Int32($0) }) else {
            return .generic
        }
        if parts.count == 2, let stars = Int64(parts[1]), stars > 0 {
            return .starsNeeded(stars: stars, seconds: seconds)
        }
        return .wait(seconds: seconds)
    }
    guard historyFillRequestErrorIsDefinite(error) else {
        return nil
    }
    switch text {
    case "PREMIUM_ACCOUNT_REQUIRED":
        return .premiumRequired
    case "BALANCE_TOO_LOW":
        return .balanceTooLow
    default:
        return .generic
    }
}

/// Sends `stories.activateStealthMode` until the server answers for good, and stores the mode it names. Nothing else turns
/// the mode on: a refusal leaves the stored state as it is, except that a cooldown the server tells of is kept.
///
/// A flood wait is an answer here. By default `Network` would wait it out in silence, for hours.
///
/// `starsSpent`: called with a purchase's price when its answer names no new balance.
private func activateStoryStealthMode(postbox: Postbox, network: Network, stateManager: AccountStateManager, purchase: (stars: Int64, randomId: Int64, starsSpent: (Int64) -> Void)?) -> Signal<Never, StoryStealthModeError> {
    let request: Signal<Api.Updates, MTRpcError>
    if let purchase {
        request = network.request(Api.functions.stories.activateStealthMode(flags: (1 << 1) | (1 << 2) | (1 << 3), allowPaidStars: purchase.stars, randomId: purchase.randomId), automaticFloodWait: false)
    } else {
        request = network.request(Api.functions.stories.activateStealthMode(flags: (1 << 0) | (1 << 1), allowPaidStars: nil, randomId: nil), automaticFloodWait: false)
    }
    // The server says to send an expired form again with the same id. One that stays expired is a refusal.
    let expiredForms = Atomic<Int>(value: 0)
    return retryingOnError(request, retryDelay: { error, failures in
        if purchase != nil, error.errorDescription == "FORM_EXPIRED", expiredForms.modify({ $0 + 1 }) < 5 {
            return readStateRetryDelay(failures: failures)
        }
        return storyStealthModeError(error) == nil ? readStateRetryDelay(failures: failures) : nil
    })
    |> mapError { error -> StoryStealthModeError in
        return storyStealthModeError(error) ?? .generic
    }
    |> mapToSignal { updates -> Signal<Never, StoryStealthModeError> in
        return postbox.transaction { transaction -> Void in
            var configuration = _internal_getStoryConfigurationState(transaction: transaction)
            var isTold = false
            for case let .updateStoriesStealthMode(update) in updates.allUpdates {
                configuration.stealthModeState = Stories.StealthModeState(apiMode: update.stealthMode)
                isTold = true
            }
            if !isTold {
                // Accepted without saying until when.
                let appConfiguration = transaction.getPreferencesEntry(key: PreferencesKeys.appConfiguration)?.get(AppConfiguration.self) ?? .defaultValue
                let now = Int32(Date().timeIntervalSince1970)
                let state = configuration.stealthModeState
                configuration.stealthModeState.activeUntilTimestamp = max(now, state.activeUntilTimestamp ?? now) + StoryStealthModeConfiguration.with(appConfiguration: appConfiguration).futurePeriod
                if purchase == nil, let cooldownPeriod = (appConfiguration.data?["stories_stealth_cooldown_period"] as? Double).flatMap({ Int32(exactly: $0) }) {
                    configuration.stealthModeState.cooldownUntilTimestamp = now + cooldownPeriod
                }
            }
            _internal_setStoryConfigurationState(transaction: transaction, state: configuration)
        }
        |> beforeCompleted {
            stateManager.addUpdates(updates)
            if let purchase, !updates.allUpdates.contains(where: { if case .updateStarsBalance = $0 { return true } else { return false } }) {
                purchase.starsSpent(purchase.stars)
            }
        }
        |> castError(StoryStealthModeError.self)
        |> ignoreValues
    }
    |> `catch` { error -> Signal<Never, StoryStealthModeError> in
        let seconds: Int32
        switch error {
        case let .starsNeeded(_, value), let .wait(value):
            seconds = value
        case .balanceTooLow, .premiumRequired, .generic:
            return .fail(error)
        }
        return postbox.transaction { transaction -> Void in
            var configuration = _internal_getStoryConfigurationState(transaction: transaction)
            // While the mode is on, the seconds may be those until it ends.
            if configuration.stealthModeState.actualizedNow().activeUntilTimestamp == nil {
                configuration.stealthModeState.cooldownUntilTimestamp = Int32(clamping: Int64(Date().timeIntervalSince1970) + Int64(seconds))
                _internal_setStoryConfigurationState(transaction: transaction, state: configuration)
            }
        }
        |> castError(StoryStealthModeError.self)
        |> mapToSignal { _ -> Signal<Never, StoryStealthModeError> in
            return .fail(error)
        }
    }
}

/// The free activation: hides the last minutes' views and those of the next ones.
func _internal_enableStoryStealthMode(postbox: Postbox, network: Network, stateManager: AccountStateManager) -> Signal<Never, StoryStealthModeError> {
    return activateStoryStealthMode(postbox: postbox, network: network, stateManager: stateManager, purchase: nil)
}

/// Buys more of Stealth Mode, one purchase at a time.
///
/// A purchase keeps its random id until the server answers for good, so a lost answer costs nothing twice, and it does not
/// end with the screen that started it. The id is not stored: after a restart the server's state says whether the purchase
/// went through, and one made again adds its own minutes.
final class StoryStealthPurchase {
    private let queue: Queue
    private let request: (_ stars: Int64, _ randomId: Int64) -> Signal<Never, StoryStealthModeError>
    private let disposable = MetaDisposable()
    /// The answer to the one being sent, nil for a success.
    private var result: Promise<StoryStealthModeError?>?

    init(queue: Queue, request: @escaping (_ stars: Int64, _ randomId: Int64) -> Signal<Never, StoryStealthModeError>) {
        self.queue = queue
        self.request = request
    }

    deinit {
        self.disposable.dispose()
    }

    /// Starts a purchase, or joins the one that is running.
    func buy(stars: Int64) -> Signal<Never, StoryStealthModeError> {
        return Signal<StoryStealthModeError?, NoError> { [weak self] subscriber in
            guard let self else {
                subscriber.putNext(.generic)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            return ((self.result ?? self.start(stars: stars)).get()
            |> take(1)).start(next: subscriber.putNext, completed: subscriber.putCompletion)
        }
        |> runOn(self.queue)
        |> castError(StoryStealthModeError.self)
        |> mapToSignal { error in
            return error.flatMap { .fail($0) } ?? .complete()
        }
    }

    /// The answer to the purchase that is running: an error, or nil for a success. Completes at once when none runs.
    func running() -> Signal<StoryStealthModeError?, NoError> {
        return Signal { [weak self] subscriber in
            guard let result = self?.result else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            return (result.get()
            |> take(1)).start(next: subscriber.putNext, completed: subscriber.putCompletion)
        }
        |> runOn(self.queue)
    }

    private func start(stars: Int64) -> Promise<StoryStealthModeError?> {
        let result = Promise<StoryStealthModeError?>()
        self.result = result
        let finish: (StoryStealthModeError?) -> Void = { [weak self] error in
            self?.result = nil
            result.set(.single(error))
        }
        self.disposable.set((self.request(stars, Int64.random(in: 1 ... Int64.max))
        |> deliverOn(self.queue)).start(error: { finish($0) }, completed: { finish(nil) }))
        return result
    }
}

func makeStoryStealthPurchase(queue: Queue, postbox: Postbox, network: Network, stateManager: AccountStateManager, starsSpent: @escaping (Int64) -> Void) -> StoryStealthPurchase {
    return StoryStealthPurchase(queue: queue, request: { [weak stateManager] stars, randomId in
        guard let stateManager else {
            return .fail(.generic)
        }
        return activateStoryStealthMode(postbox: postbox, network: network, stateManager: stateManager, purchase: (stars, randomId, starsSpent))
    })
}

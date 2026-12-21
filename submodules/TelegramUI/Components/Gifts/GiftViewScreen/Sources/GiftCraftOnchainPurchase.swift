import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PresentationDataUtils
import TelegramStringFormatting
import WalletContext
import PasscodeCore

/// Where a gift bought for crafting is on its way to the user's profile.
public enum GiftCraftOnchainPurchaseState: Equatable {
    /// Bought; not yet in My Gifts (the purchase or the deposit is still on its way).
    case inProgress
    /// In My Gifts: it can be crafted.
    case ready
    /// The move did not finish: the gift stays in the wallet (or was never paid for).
    case failed
}

/// One purchase's progress as `buy` sees it, shared by its callbacks.
private final class CraftPurchaseAttempt {
    var isConfirmed = false
    var isSent = false
    var isInProgress = false
}

/// A step of the move did not finish (timed out, or the deposit failed).
private struct GiftCraftMoveError {}

/// What the wallet keeps for the deposit after a purchase for crafting: the deposit's attached amount and network fee.
/// The fee cannot be estimated before the gift is in the wallet; this is the gift page's threshold for a transfer.
private let craftDepositReserve: Int64 = 100_000_000
private let craftPollInterval: Double = 3.0
private let craftStepTimeout: Double = 10.0 * 60.0
/// How long a finished state stays for screens that subscribe late.
private let craftFinishedStateLifetime: Double = 60.0
/// The pause before the deposit is tried again after a failure that left it unsent (the wallet busy with another
/// operation, a network error).
private let craftDepositRetryDelay: Double = 5.0

/// Buys an on-chain fixed-sale lot from the craft screen and moves it to the user's profile, signing both transfers
/// under one flow session. Runs at app level: closing the craft screen does not stop it (killing the app does, and the
/// gift then stays in the wallet). Main queue only.
public final class GiftCraftOnchainPurchaseManager {
    /// Only managers with purchases in flight or recently finished: one is dropped once it has nothing left, so that it
    /// does not keep its account alive.
    private static var managers: [AccountRecordId: GiftCraftOnchainPurchaseManager] = [:]
    /// Every account's purchase states, so that a screen can follow them without creating a manager.
    private static let allStates = ValuePromise<[AccountRecordId: [String: GiftCraftOnchainPurchaseState]]>([:], ignoreRepeated: true)
    private static var allStatesValue: [AccountRecordId: [String: GiftCraftOnchainPurchaseState]] = [:]

    public static func shared(context: AccountContext) -> GiftCraftOnchainPurchaseManager {
        assert(Queue.mainQueue().isCurrent())
        if let current = self.managers[context.account.id] {
            return current
        }
        let manager = GiftCraftOnchainPurchaseManager(context: context)
        self.managers[context.account.id] = manager
        return manager
    }

    /// The states of the account's purchases for crafting, by gift slug.
    public static func states(context: AccountContext) -> Signal<[String: GiftCraftOnchainPurchaseState], NoError> {
        let accountId = context.account.id
        return self.allStates.get()
        |> map { states -> [String: GiftCraftOnchainPurchaseState] in
            return states[accountId] ?? [:]
        }
        |> distinctUntilChanged
    }

    /// The state of the purchase of the gift with `slug`; nil when there is none. `.inProgress` from the moment the
    /// purchase is confirmed, so that the craft screen shows the gift in its slot at once; nil again if it is never sent.
    public static func state(context: AccountContext, slug: String) -> Signal<GiftCraftOnchainPurchaseState?, NoError> {
        return self.states(context: context)
        |> map { states -> GiftCraftOnchainPurchaseState? in
            return states[slug]
        }
        |> distinctUntilChanged
    }

    /// Whether `gift` is bought through this manager when bought for crafting.
    public static func handles(gift: StarGift.UniqueGift) -> Bool {
        return gift.flags.contains(.isOnchainSale) && gift.flags.contains(.isFixedSale)
    }

    private let context: AccountContext
    private var states: [String: GiftCraftOnchainPurchaseState] = [:]
    private var tasks: [String: Disposable] = [:]
    private var sessions: [String: PasscodeSession] = [:]
    /// The gifts bought but not yet in the wallet's collectibles, and the one timer that refetches the list for all.
    private var awaitedInWallet = Set<String>()
    private var collectiblesRefreshTimer: SwiftSignalKit.Timer?

    private init(context: AccountContext) {
        self.context = context
    }

    /// Buys `gift` for crafting: the usual on-chain purchase steps (signing access, confirmation, balance), then the
    /// move to the profile. `purchaseSent` runs once the purchase is sent, when the gift can take its slot.
    /// The manager is made only once the purchase is sent, so a cancelled purchase leaves none behind.
    public static func buy(
        context: AccountContext,
        gift: StarGift.UniqueGift,
        getController: @escaping () -> ViewController?,
        updateProgress: @escaping (Bool) -> Void,
        purchaseConfirmed: @escaping () -> Void = {},
        purchaseSent: @escaping () -> Void
    ) {
        assert(Queue.mainQueue().isCurrent())
        if self.allStatesValue[context.account.id]?[gift.slug] == .inProgress {
            return
        }
        let slug = gift.slug
        let attempt = CraftPurchaseAttempt()
        buyStarGiftOnchainImpl(
            context: context,
            uniqueGift: gift,
            autoDeposit: GiftOnchainBuyAutoDeposit(reserve: craftDepositReserve, purchaseConfirmed: {
                // Shown as on its way from here, before the wallet's prompt; the caller then puts it in its slot.
                attempt.isConfirmed = true
                GiftCraftOnchainPurchaseManager.shared(context: context).setState(.inProgress, slug: slug)
                purchaseConfirmed()
            }, purchaseSent: { session in
                attempt.isSent = true
                GiftCraftOnchainPurchaseManager.shared(context: context).start(gift: gift, session: session)
            }),
            getController: getController,
            updateProgress: { inProgress in
                attempt.isInProgress = inProgress
                updateProgress(inProgress)
                guard !inProgress, attempt.isConfirmed, !attempt.isSent else {
                    return
                }
                // The work after the confirmation stopped without sending the purchase (cancelled at the wallet's
                // prompt, or an error) unless it goes straight on (earnings moved to the wallet, then the purchase):
                // the gift was not bought.
                Queue.mainQueue().after(0.0, {
                    guard attempt.isConfirmed, !attempt.isSent, !attempt.isInProgress else {
                        return
                    }
                    attempt.isConfirmed = false
                    let manager = GiftCraftOnchainPurchaseManager.shared(context: context)
                    if manager.tasks[slug] == nil && manager.states[slug] == .inProgress {
                        manager.setState(nil, slug: slug)
                    }
                })
            },
            updateIsBalanceVisible: { _ in },
            completion: purchaseSent
        )
    }

    private func setState(_ state: GiftCraftOnchainPurchaseState?, slug: String) {
        self.states[slug] = state
        let accountId = self.context.account.id
        GiftCraftOnchainPurchaseManager.allStatesValue[accountId] = self.states.isEmpty ? nil : self.states
        GiftCraftOnchainPurchaseManager.allStates.set(GiftCraftOnchainPurchaseManager.allStatesValue)
        if self.states.isEmpty && self.tasks.isEmpty && GiftCraftOnchainPurchaseManager.managers[accountId] === self {
            GiftCraftOnchainPurchaseManager.managers.removeValue(forKey: accountId)
        }
    }

    private func start(gift: StarGift.UniqueGift, session: PasscodeSession) {
        let slug = gift.slug
        self.tasks[slug]?.dispose()
        self.sessions[slug]?.invalidate()
        self.sessions[slug] = session
        self.setState(.inProgress, slug: slug)

        let context = self.context
        let accountPeerId = context.account.peerId

        // In the wallet once the wallet's own collectibles list it, not by comparing the gift's owner with the
        // wallet's address: a wallet with a TON DNS name gets the name as the owner (`name.ton`). The list is also
        // what the deposit takes the NFT from.
        let inWallet = self.waitInWallet(slug: slug)
        let inProfile = craftPollGift(context: context, slug: slug, until: { gift in
            if case let .peerId(peerId) = gift.owner {
                return peerId == accountPeerId
            }
            return false
        })

        let signal: Signal<Never, GiftCraftMoveError> = inWallet
        |> then(deferred {
            return craftDepositRetrying(context: context, gift: gift, session: session, deadline: CFAbsoluteTimeGetCurrent() + craftStepTimeout)
        })
        |> then(inProfile |> ignoreValues)

        self.tasks[slug] = (signal
        |> deliverOnMainQueue).start(error: { [weak self] _ in
            self?.finish(slug: slug, gift: gift, state: .failed)
        }, completed: { [weak self] in
            self?.finish(slug: slug, gift: gift, state: .ready)
        })
    }

    /// Completes once the wallet's collectibles list the gift with `slug` (a gift just bought was never there, so the
    /// stored list counts as well); fails after the step timeout.
    private func waitInWallet(slug: String) -> Signal<Never, GiftCraftMoveError> {
        guard let walletContext = self.context.walletContext else {
            return .fail(GiftCraftMoveError())
        }
        let arrived: Signal<Never, GiftCraftMoveError> = walletContext.state
        |> filter { state in
            return !state.collectibles.isRefreshing && state.collectibles.items.contains(where: { $0.giftSlug == slug })
        }
        |> take(1)
        |> ignoreValues
        |> castError(GiftCraftMoveError.self)
        return Signal { [weak self] subscriber in
            self?.beginAwaitingInWallet(slug: slug)
            let disposable = (arrived
            |> timeout(craftStepTimeout, queue: .mainQueue(), alternate: .fail(GiftCraftMoveError()))).start(error: { error in
                subscriber.putError(error)
            }, completed: {
                subscriber.putCompletion()
            })
            return ActionDisposable { [weak self] in
                disposable.dispose()
                Queue.mainQueue().async {
                    self?.endAwaitingInWallet(slug: slug)
                }
            }
        }
        |> runOn(.mainQueue())
    }

    /// One refetch of the collectibles every few seconds while any bought gift is awaited, however many there are.
    private func beginAwaitingInWallet(slug: String) {
        assert(Queue.mainQueue().isCurrent())
        self.awaitedInWallet.insert(slug)
        if self.collectiblesRefreshTimer == nil {
            self.context.walletContext?.refreshCollectibles()
            let timer = SwiftSignalKit.Timer(timeout: craftPollInterval, repeat: true, completion: { [weak self] in
                self?.context.walletContext?.refreshCollectibles()
            }, queue: .mainQueue())
            self.collectiblesRefreshTimer = timer
            timer.start()
        }
    }

    private func endAwaitingInWallet(slug: String) {
        self.awaitedInWallet.remove(slug)
        if self.awaitedInWallet.isEmpty {
            self.collectiblesRefreshTimer?.invalidate()
            self.collectiblesRefreshTimer = nil
        }
    }

    private func finish(slug: String, gift: StarGift.UniqueGift, state: GiftCraftOnchainPurchaseState) {
        self.tasks.removeValue(forKey: slug)?.dispose()
        self.sessions.removeValue(forKey: slug)?.invalidate()
        self.setState(state, slug: slug)
        if state == .failed {
            presentCraftMoveFailedAlert(context: self.context, gift: gift)
        }
        Queue.mainQueue().after(craftFinishedStateLifetime, { [weak self] in
            guard let self, self.tasks[slug] == nil, self.states[slug] == state else {
                return
            }
            self.setState(nil, slug: slug)
        })
    }
}

/// Craft for a gift held in the user's own wallet, opened outside the gift page (the wallet's collectible screen): the
/// craft screen, which moves the gift to the profile before crafting it. A gift recorded on the blockchain (every
/// wallet gift is) may be the first one only where the server allows it (`stargifts_craft_minted_first_source`);
/// otherwise the same alert as on the gift page. `dismissSource` closes the screen Craft was opened from.
public func openWalletGiftCraft(context: AccountContext, gift: StarGift.UniqueGift, controller: ViewController, dismissSource: @escaping () -> Void) {
    let configuration = GiftViewConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
    guard gift.giftAddress == nil || configuration.craftMintedFirstSource else {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        controller.present(textAlertController(
            context: context,
            title: presentationData.strings.Gift_Craft_UnavailableBlockchain_Title,
            text: presentationData.strings.Gift_Craft_UnavailableBlockchain_Text,
            actions: [
                TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
            ],
            actionLayout: .vertical
        ), in: .window(.root))
        return
    }
    let craftScreen = context.sharedContext.makeGiftCraftScreen(context: context, gift: gift, profileGiftsContext: nil)
    if let navigationController = controller.navigationController as? NavigationController {
        dismissSource()
        navigationController.pushViewController(craftScreen)
    } else {
        controller.push(craftScreen)
    }
}

/// Crafts from gifts held in the user's own wallet: the craft request needs them on the profile, so each is moved there
/// first. Asks for what signing needs before anything starts: the wallet's key on this device (its prompts may be left
/// without an answer, so nothing is reported before it is usable), then enough TON for the moves' fees and one flow
/// session for all of them, between `preparing` and either `cancelled` or `started`. `started` runs once the moves
/// are on their way, when the craft screen starts its cube; `completion` runs once every gift is on the profile
/// (true), or when a move did not finish (false; the alert that says the gift is in the wallet is shown). Main queue
/// only.
public func moveWalletGiftsToProfileForCrafting(
    context: AccountContext,
    gifts: [StarGift.UniqueGift],
    getController: @escaping () -> ViewController?,
    preparing: @escaping () -> Void,
    started: @escaping () -> Void,
    cancelled: @escaping () -> Void,
    completion: @escaping (Bool) -> Void
) {
    guard let walletContext = context.walletContext, !gifts.isEmpty else {
        return
    }
    requestGiftWalletSigningAccess(context: context, getController: getController, action: {
        preparing()
        // Each move's network fee and attached amount are paid from the wallet.
        let reserve = craftDepositReserve * Int64(gifts.count)
        if let balance = walletContext.stateValue.balance.currentValue, balance < reserve {
            cancelled()
            guard let controller = getController() else {
                return
            }
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            controller.present(textAlertController(
                context: context,
                title: presentationData.strings.Wallet_Backup_InsufficientFundsTitle,
                text: presentationData.strings.Wallet_Transfer_CollectibleTopUpText,
                actions: [
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                    TextAlertAction(type: .defaultAction, title: presentationData.strings.Wallet_Backup_TopUp, action: {
                        guard let controller = getController(), let address = walletContext.stateValue.walletAddress else {
                            return
                        }
                        controller.push(context.sharedContext.makeWalletReceiveScreen(context: context, address: address))
                    })
                ]
            ), in: .window(.root))
            return
        }
        let _ = (walletContext.beginWalletFlow(reason: "Craft gift from wallet")
        |> take(1)
        |> deliverOnMainQueue).start(next: { session in
            started()
            let accountPeerId = context.account.peerId
            let deadline = CFAbsoluteTimeGetCurrent() + craftStepTimeout
            // One after another: the wallet signs one transfer at a time.
            var signal: Signal<Never, GiftCraftMoveError> = .complete()
            for gift in gifts {
                let inProfile = craftPollGift(context: context, slug: gift.slug, until: { gift in
                    if case let .peerId(peerId) = gift.owner {
                        return peerId == accountPeerId
                    }
                    return false
                })
                signal = signal
                |> then(deferred {
                    return craftDepositRetrying(context: context, gift: gift, session: session, deadline: deadline)
                })
                |> then(inProfile |> ignoreValues)
            }
            let _ = (signal
            |> deliverOnMainQueue).start(error: { _ in
                session.invalidate()
                // Whatever did not reach the profile is in the wallet: the first such gift is named.
                if let gift = gifts.first {
                    presentCraftMoveFailedAlert(context: context, gift: gift)
                }
                completion(false)
            }, completed: {
                session.invalidate()
                completion(true)
            })
        }, error: { _ in
            cancelled()
        })
    })
}

/// The gift, refetched every few seconds until `until` holds; fails after the step timeout.
private func craftPollGift(context: AccountContext, slug: String, until: @escaping (StarGift.UniqueGift) -> Bool) -> Signal<StarGift.UniqueGift, GiftCraftMoveError> {
    let fetch: Signal<StarGift.UniqueGift?, NoError> = context.engine.payments.getUniqueStarGift(slug: slug)
    |> map(Optional.init)
    |> `catch` { _ -> Signal<StarGift.UniqueGift?, NoError> in
        return .single(nil)
    }
    let poll: Signal<StarGift.UniqueGift?, NoError> = (fetch |> then(Signal<StarGift.UniqueGift?, NoError>.complete() |> delay(craftPollInterval, queue: .mainQueue()))) |> restart
    return poll
    |> mapToSignal { gift -> Signal<StarGift.UniqueGift, NoError> in
        if let gift, until(gift) {
            return .single(gift)
        }
        return .complete()
    }
    |> take(1)
    |> castError(GiftCraftMoveError.self)
    |> timeout(craftStepTimeout, queue: .mainQueue(), alternate: .fail(GiftCraftMoveError()))
}

/// The deposit, tried again until `deadline` while a failure left it unsent: it starts unattended, when the gift lands
/// in the wallet, and may meet the wallet busy with another operation or a network error. A deposit that was submitted
/// is never repeated.
private func craftDepositRetrying(context: AccountContext, gift: StarGift.UniqueGift, session: PasscodeSession, deadline: CFAbsoluteTime) -> Signal<Never, GiftCraftMoveError> {
    let submitted = Atomic<Bool>(value: false)
    return craftDeposit(context: context, gift: gift, session: session, submitted: {
        let _ = submitted.swap(true)
    })
    |> `catch` { error -> Signal<Never, GiftCraftMoveError> in
        guard !submitted.with({ $0 }), CFAbsoluteTimeGetCurrent() + craftDepositRetryDelay < deadline, session.isValid else {
            return .fail(error)
        }
        return (Signal<Never, GiftCraftMoveError>.complete() |> delay(craftDepositRetryDelay, queue: .mainQueue()))
        |> then(craftDepositRetrying(context: context, gift: gift, session: session, deadline: deadline))
    }
}

/// Moves the gift from the wallet to the user's profile under `session`, with the wallet's pending row as "Move to
/// Gifts" shows it.
private func craftDeposit(context: AccountContext, gift: StarGift.UniqueGift, session: PasscodeSession, submitted: @escaping () -> Void) -> Signal<Never, GiftCraftMoveError> {
    guard let walletContext = context.walletContext else {
        return .fail(GiftCraftMoveError())
    }
    var collectible = walletContext.stateValue.collectibles.items.first(where: { $0.giftSlug == gift.slug })
    if collectible == nil, let giftAddress = gift.giftAddress {
        collectible = WalletContext.Collectible(address: giftAddress, name: "\(gift.title) #\(gift.number)", kind: .gift, giftSlug: gift.slug)
    }
    let placeholder: Signal<String?, NoError>
    if let collectible {
        placeholder = walletContext.showCollectibleDepositPlaceholder(collectible: collectible)
        |> map(Optional.init)
        |> `catch` { _ -> Signal<String?, NoError> in
            return .single(nil)
        }
    } else {
        placeholder = .single(nil)
    }
    return placeholder
    |> take(1)
    |> castError(TransferStarGiftError.self)
    |> mapToSignal { placeholderId -> Signal<Never, TransferStarGiftError> in
        return depositStarGiftFromWallet(context: context, gift: gift, peerId: context.account.peerId, placeholderId: placeholderId, session: session, submitted: submitted)
        |> `catch` { error -> Signal<Never, TransferStarGiftError> in
            if let placeholderId {
                let _ = walletContext.discardCollectibleDepositPlaceholder(id: placeholderId).start()
            }
            return .fail(error)
        }
    }
    |> mapError { _ -> GiftCraftMoveError in
        return GiftCraftMoveError()
    }
}

/// The gift did not reach the profile: it is in the wallet (or the purchase never went through), on whatever screen
/// is on top.
private func presentCraftMoveFailedAlert(context: AccountContext, gift: StarGift.UniqueGift) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings
    let giftTitle = "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: presentationData.dateTimeFormat))"
    let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController
    let alertController = textAlertController(
        context: context,
        title: nil,
        text: strings.Gift_Craft_MoveFailed(giftTitle).string,
        actions: [
            TextAlertAction(type: .genericAction, title: strings.Common_OK, action: {}),
            TextAlertAction(type: .defaultAction, title: strings.Gift_Onchain_OpenWallet, action: { [weak navigationController] in
                navigationController?.pushViewController(context.sharedContext.makeWalletScreen(context: context, subject: .collectibles), animated: true)
            })
        ],
        parseMarkdown: true
    )
    // Every failure after payment says where the gift is: on the top screen, or globally when there is none.
    if let topController = navigationController?.viewControllers.last as? ViewController {
        topController.present(alertController, in: .window(.root))
    } else {
        context.sharedContext.presentGlobalController(alertController, nil)
    }
}

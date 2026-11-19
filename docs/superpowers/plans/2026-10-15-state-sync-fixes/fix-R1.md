# Fix R1 (events group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `R1`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

AccountFinalStateEvents.union(with:) (submodules/TelegramCore/Sources/Account/AccountIntermediateState.swift:1063-1135) loses data or keeps the wrong value in six places. (1) The notification delay is read from self twice and other's value is never read (`if let other = self.delayNotificatonsUntil`, :1065). (2) updatedTypingActivities is self's only (:1104). (3) updatedOutgoingThreadReadStates is never passed, so the init default [:] drops both sides. (4) updatedIncomingThreadReadStates keeps the earlier side on a key clash (:1119), i.e. the smaller readMaxId, although the replay itself keeps the maximum (StateReplay.swift:981-987, 1034-1040). (5) Stars/TON balances, revenue status and both auction-state maps keep the earlier side (:1122-1123, :1127, :1131-1132). (6) updatedEmojiGameInfo is self's only (:1133). Every caller unions earlier.union(with: later): difference slices into the events of the running pollDifference, starting from empty events (AccountStateManager.swift:935); the difference's events into the channel-operations context (:946); and the channel-reset replay after the difference (:758). Result: for every getDifference-delivered replay, typing clears, outgoing thread read states, emoji game info and the delay are dropped, and multi-slice differences announce the OLDER balance. No unit test pins union today; WebpageUpdateEventsTests covers only updatedWebpages.

## Design

Two edits. The function header plus delay block reads other.delayNotificatonsUntil (max). The return expression gives every field one explicit policy:
- Lists append (unchanged).
- Sets and flags unite (unchanged).
- Typing merges per PeerActivitySpace, then per peer, the later activity winning. Both levels use Dictionary.merging, which keeps a nil activity ("stop typing"); a subscript assignment would drop it.
- updatedIncomingThreadReadStates and updatedOutgoingThreadReadStates merge with max, matching the replay's own policy. The outgoing one is now actually passed.
- Balances, revenue status and both auction maps take the later value per key (`{ _, later in later }`), like updatedWebpages already did.
- updatedEmojiGameInfo becomes `other ?? self`, like updatedWalletState already did.
- maxMessageId and qts are unchanged (max).
A doc comment on union states the earlier/later contract and the policies.

The memberwise init keeps its default values. Removing them is seam 7 (stage 3) and is not trivial: AccountStateManager.swift:181, 434, 965, 981, 1053 and 1056 and WebpageUpdateEventsTests build events with defaults. So it is not done here.

Rejected for read states: later-wins. The server's read max only grows, and the replay keeps the max within one replay.

## Behaviour change

Only events delivered through the union paths change: getDifference (launch, reconnect, gap recovery) and the async channel resets. The push path does not union and is unchanged.
- Typing: typing CLEARS for authors of messages that arrive in a difference now reach PeerInputActivityManager. Typing starts never come from a difference: the `updatesDate` gate (UpdateInterpreter.swift:808-892) is nil there.
- Thread read states: updatedOutgoingThreadReadStates from a difference now reach threadReadStateUpdatesPipe (AccountStateManager.swift:1150). Read checkmarks in an open comment thread or forum topic now update live. On an incoming read-state clash the larger readMaxId is now delivered.
- Emoji game info: from a difference it is now written by processEvents (AccountStateManager.swift:1126) instead of waiting up to an hour for the poll.
- Balances, revenue, auction states: with several slices the LATER slice's value is announced.
- Notification delay: an own-presence-only difference (delayNotificatonsUntil set, nothing else) now yields non-empty events, so a processEvents operation is queued: one Postbox transaction that builds an empty notification batch. The push path already does this. delayNotificatonsUntil has no other reader.
Nothing persisted changes, isUpdating is unchanged, and no request is added.

## RED (before the production change)

Measured on HEAD: hand-linked bundle with HEAD's libTelegramCore.a, 5 of 5 runs identical. testUnionIntoEmptyEventsKeepsEveryField fails 4 times:
- :194 typing: ("[:]") is not equal to ("[PeerActivitySpace(...)...]")
- :204 delay: ("nil") is not equal to ("Optional(20)")
- :210 outgoing read states: ("[:]") is not equal to ("[PeerAndBoundThreadId(...)...]")
- :223 emoji: ("nil") is not equal to ("Optional(TelegramCore.EmojiGameInfo.unavailable)")
testUnionMergesEachFieldByItsPolicy fails 10 times:
- typing: only the earlier dictionary
- incoming read states: thread 2 is 5, not 7
- outgoing read states: [:]
- delay: Optional(10) vs Optional(20)
- stars balance: userA 1, not 2
- TON balance: userA 1, not 2
- revenue: earlier value
- auction state: earlier value
- auction my-state: earlier value
- emoji: .available("earlier") vs .unavailable
testUnionKeepsTheEarlierValueWhenTheLaterHasNone passes on HEAD by design: it pins the max and keep-earlier policies that HEAD already honours. It is a policy pin, not a RED test.
pinFlips is empty because no existing assertion pins union beyond updatedWebpages; WebpageUpdateEventsTests stays green.

## Risks

- Later-wins and max are correct only if `other` is always the LATER replay. True for all three callers today (AccountStateManager.swift:758, 935, 946). A future caller with reversed order would invert the policies; the new doc comment states the contract.
- An own-presence-only getDifference now queues a processEvents (delay is an isEmpty term), costing one Postbox transaction that produces an empty notification batch. This matches what the push path already does.
- Events that used to be dropped now reach consumers from the difference path: typing clears, outgoing thread read states, emoji game info writes. Their consumers already handle the same events from pushes.
- Not done here: the memberwise init's defaults are kept (seam 7). If stage 3 removes them, the call sites at AccountStateManager.swift:181, 434, 965, 981, 1053 and 1056 and WebpageUpdateEventsTests must spell every field.
- Alternative rejected: later-wins for thread read states. Max matches the replay's own per-replay policy and the server's monotonic read max.

## New test files created by `apply_fix.py --tests`

### `submodules/TelegramCore/Tests/StateSync/AccountFinalStateEventsUnionTests.swift`

```swift
import Foundation
import XCTest
import Postbox
import TelegramApi
@testable import TelegramCore

/// `AccountFinalStateEvents.union(with:)`. `pollDifference` starts from empty events and unions each
/// difference slice in, and the channel resets replayed after a difference are unioned after it, always
/// as `earlier.union(with: later)`. Pins R1: no field may be dropped, and each has one merge policy.
final class AccountFinalStateEventsUnionTests: XCTestCase {
    private let userA = StateSyncFixture.userPeerId(1)
    private let userB = StateSyncFixture.userPeerId(2)
    private let channel = StateSyncFixture.channelPeerId(3)

    private func messageId(_ id: Int32) -> MessageId {
        return MessageId(peerId: self.channel, namespace: Namespaces.Message.Cloud, id: id)
    }

    private func thread(_ threadId: Int64) -> PeerAndBoundThreadId {
        return PeerAndBoundThreadId(peerId: self.channel, threadId: threadId)
    }

    private var globalSpace: PeerActivitySpace {
        return PeerActivitySpace(peerId: self.channel, category: .global)
    }

    private func threadSpace(_ threadId: Int64) -> PeerActivitySpace {
        return PeerActivitySpace(peerId: self.channel, category: .thread(threadId))
    }

    private func webpageId(_ id: Int64) -> MediaId {
        return MediaId(namespace: Namespaces.Media.CloudWebpage, id: id)
    }

    private func stars(_ value: Int64) -> StarsAmount {
        return StarsAmount(value: value, nanos: 0)
    }

    private func revenue(_ value: Int64) -> StarsRevenueStats.Balances {
        let amount = CurrencyAmount(amount: self.stars(value), currency: .stars)
        return StarsRevenueStats.Balances(currentBalance: amount, availableBalance: amount, overallRevenue: amount, withdrawEnabled: false, nextWithdrawalTimestamp: nil)
    }

    private func auctionState(averagePrice: Int64) -> GiftAuctionContext.State.AuctionState {
        return .finished(startDate: 1, endDate: 2, averagePrice: averagePrice, listedCount: nil, fragmentListedCount: nil, fragmentListedUrl: nil)
    }

    private func auctionMyState(bidAmount: Int64) -> GiftAuctionContext.State.MyState {
        return GiftAuctionContext.State.MyState(isReturned: false, bidAmount: bidAmount, bidDate: nil, minBidAmount: nil, bidPeerId: nil, acquiredCount: 0)
    }

    private func emojiGame(_ gameHash: String) -> EmojiGameInfo {
        return .available(EmojiGameInfo.Info(gameHash: gameHash, previousStake: 0, currentStreak: 0, parameters: [], playsLeft: nil))
    }

    private func gasless(left: Int32) -> WalletTransferUpdate {
        return .gaslessInfo(WalletGaslessInfo(available: true, left: left, resetAt: 0, minAmount: 0, relayerAddress: "relayer"))
    }

    private func reactionEvent(timestamp: Int32) -> (reactionAuthor: Peer, reaction: MessageReaction.Reaction, message: Message, timestamp: Int32) {
        return (reactionAuthor: StateSyncFixture.makeUser(id: self.userA, firstName: "A"), reaction: .builtin("👍"), message: SparseFixtures.message(self.channel, 1, timestamp: timestamp), timestamp: timestamp)
    }

    private func callIds(_ calls: [Api.PhoneCall]) -> [Int64] {
        return calls.map { call -> Int64 in
            if case let .phoneCallEmpty(data) = call {
                return data.id
            } else {
                return -1
            }
        }
    }

    private func storyReadMaxIds(_ updates: [InternalStoryUpdate]) -> [Int32] {
        return updates.map { update -> Int32 in
            if case let .read(_, maxId) = update {
                return maxId
            } else {
                return -1
            }
        }
    }

    /// Nil when the value is not `walletStateEmpty`.
    private func walletStateEmptyFlags(_ state: Api.WalletState?) -> Int32? {
        if case let .walletStateEmpty(data)? = state {
            return data.flags
        } else {
            return nil
        }
    }

    /// Every field set. Keys and values overlap `later`'s so that each merge policy is observable.
    private var earlier: AccountFinalStateEvents {
        return AccountFinalStateEvents(
            addedIncomingMessageIds: [self.messageId(1)],
            addedReactionEvents: [self.reactionEvent(timestamp: 1)],
            wasScheduledMessageIds: [self.messageId(2)],
            deletedMessageIds: [.global(1)],
            updatedTypingActivities: [
                self.globalSpace: [self.userA: .typingText, self.userB: .typingText],
                self.threadSpace(7): [self.userA: .typingText]
            ],
            updatedWebpages: [self.webpageId(1): nil],
            updatedCalls: [.phoneCallEmpty(.init(id: 1))],
            addedCallSignalingData: [(1, Data([1]))],
            updatedGroupCallParticipants: [(1, .conferenceChainBlocks(subChainId: 0, blocks: [], nextOffset: 1))],
            groupCallMessageUpdates: [GroupCallMessageUpdate(callId: 1, update: .newOpaqueMessage(authorId: self.userA, data: Data([1])))],
            storyUpdates: [.read(peerId: self.userA, maxId: 1)],
            displayAlerts: [(text: "earlier", isDropAuth: false)],
            dismissBotWebViews: [1],
            joinChatWebViewDecisions: [JoinChatWebViewDecision(peerId: self.channel, queryId: 1, result: .approved)],
            delayNotificatonsUntil: 10,
            updatedMaxMessageId: 10,
            updatedQts: 10,
            externallyUpdatedPeerId: [self.userA],
            authorizationListUpdated: true,
            updatedIncomingThreadReadStates: [self.thread(1): 7, self.thread(2): 5, self.thread(3): 4],
            updatedOutgoingThreadReadStates: [self.thread(1): 7, self.thread(2): 5, self.thread(3): 4],
            updateConfig: true,
            isPremiumUpdated: false,
            updatedStarsBalance: [self.userA: self.stars(1), self.userB: self.stars(10)],
            updatedTonBalance: [self.userA: self.stars(1), self.userB: self.stars(10)],
            walletTransferUpdates: [self.gasless(left: 1)],
            walletTonConnectEvents: [.pendingDisconnect(sessionIds: [1])],
            updatedWalletState: .walletStateEmpty(.init(flags: 0)),
            updatedStarsRevenueStatus: [self.userA: self.revenue(1), self.userB: self.revenue(10)],
            sentScheduledMessageIds: [self.messageId(3)],
            reportMessageDelivery: [self.messageId(4)],
            addedConferenceInvitationMessagesIds: [self.messageId(5)],
            updatedStarGiftAuctionState: [1: self.auctionState(averagePrice: 1), 2: self.auctionState(averagePrice: 10)],
            updatedStarGiftAuctionMyState: [1: self.auctionMyState(bidAmount: 1), 2: self.auctionMyState(bidAmount: 10)],
            updatedEmojiGameInfo: self.emojiGame("earlier")
        )
    }

    /// Every field set.
    private var later: AccountFinalStateEvents {
        return AccountFinalStateEvents(
            addedIncomingMessageIds: [self.messageId(11)],
            addedReactionEvents: [self.reactionEvent(timestamp: 2)],
            wasScheduledMessageIds: [self.messageId(12)],
            deletedMessageIds: [.global(2)],
            updatedTypingActivities: [
                // userA stopped typing: a nil activity, which must survive the merge.
                self.globalSpace: [self.userA: nil],
                self.threadSpace(8): [self.userB: .typingText]
            ],
            updatedWebpages: [self.webpageId(2): nil],
            updatedCalls: [.phoneCallEmpty(.init(id: 2))],
            addedCallSignalingData: [(2, Data([2]))],
            updatedGroupCallParticipants: [(2, .conferenceChainBlocks(subChainId: 0, blocks: [], nextOffset: 2))],
            groupCallMessageUpdates: [GroupCallMessageUpdate(callId: 2, update: .newOpaqueMessage(authorId: self.userB, data: Data([2])))],
            storyUpdates: [.read(peerId: self.userA, maxId: 2)],
            displayAlerts: [(text: "later", isDropAuth: true)],
            dismissBotWebViews: [2],
            joinChatWebViewDecisions: [JoinChatWebViewDecision(peerId: self.channel, queryId: 2, result: .declined)],
            delayNotificatonsUntil: 20,
            updatedMaxMessageId: 5,
            updatedQts: 20,
            externallyUpdatedPeerId: [self.userB],
            authorizationListUpdated: false,
            updatedIncomingThreadReadStates: [self.thread(1): 5, self.thread(2): 7, self.thread(4): 9],
            updatedOutgoingThreadReadStates: [self.thread(1): 5, self.thread(2): 7, self.thread(4): 9],
            updateConfig: false,
            isPremiumUpdated: true,
            updatedStarsBalance: [self.userA: self.stars(2)],
            updatedTonBalance: [self.userA: self.stars(2)],
            walletTransferUpdates: [self.gasless(left: 2)],
            walletTonConnectEvents: [.pendingDisconnect(sessionIds: [2])],
            updatedWalletState: .walletStateEmpty(.init(flags: 1 << 0)),
            updatedStarsRevenueStatus: [self.userA: self.revenue(2)],
            sentScheduledMessageIds: [self.messageId(13)],
            reportMessageDelivery: [self.messageId(14)],
            addedConferenceInvitationMessagesIds: [self.messageId(15)],
            updatedStarGiftAuctionState: [1: self.auctionState(averagePrice: 2)],
            updatedStarGiftAuctionMyState: [1: self.auctionMyState(bidAmount: 2)],
            updatedEmojiGameInfo: .unavailable
        )
    }

    /// The shape of every getDifference: the first slice is unioned into empty events. Nothing of the
    /// slice may be lost (R1: typing, the notification delay, outgoing thread read states and emoji game
    /// info were).
    func testUnionIntoEmptyEventsKeepsEveryField() {
        let later = self.later
        let merged = AccountFinalStateEvents().union(with: later)

        XCTAssertEqual(merged.addedIncomingMessageIds, later.addedIncomingMessageIds)
        XCTAssertEqual(merged.addedReactionEvents.map { $0.timestamp }, [2])
        XCTAssertEqual(merged.wasScheduledMessageIds, later.wasScheduledMessageIds)
        XCTAssertEqual(merged.deletedMessageIds, later.deletedMessageIds)
        XCTAssertEqual(merged.sentScheduledMessageIds, later.sentScheduledMessageIds)
        XCTAssertEqual(merged.updatedTypingActivities, later.updatedTypingActivities)
        XCTAssertEqual(Set(merged.updatedWebpages.keys), Set(later.updatedWebpages.keys))
        XCTAssertEqual(self.callIds(merged.updatedCalls), [2])
        XCTAssertEqual(merged.addedCallSignalingData.map { $0.0 }, [2])
        XCTAssertEqual(merged.updatedGroupCallParticipants.map { $0.0 }, [2])
        XCTAssertEqual(merged.groupCallMessageUpdates.map { $0.callId }, [2])
        XCTAssertEqual(self.storyReadMaxIds(merged.storyUpdates), [2])
        XCTAssertEqual(merged.displayAlerts.map { $0.text }, ["later"])
        XCTAssertEqual(merged.dismissBotWebViews, later.dismissBotWebViews)
        XCTAssertEqual(merged.joinChatWebViewDecisions.map { $0.queryId }, [2])
        XCTAssertEqual(merged.delayNotificatonsUntil, later.delayNotificatonsUntil)
        XCTAssertEqual(merged.updatedMaxMessageId, later.updatedMaxMessageId)
        XCTAssertEqual(merged.updatedQts, later.updatedQts)
        XCTAssertEqual(merged.externallyUpdatedPeerId, later.externallyUpdatedPeerId)
        XCTAssertEqual(merged.authorizationListUpdated, later.authorizationListUpdated)
        XCTAssertEqual(merged.updatedIncomingThreadReadStates, later.updatedIncomingThreadReadStates)
        XCTAssertEqual(merged.updatedOutgoingThreadReadStates, later.updatedOutgoingThreadReadStates)
        XCTAssertEqual(merged.updateConfig, later.updateConfig)
        XCTAssertEqual(merged.isPremiumUpdated, later.isPremiumUpdated)
        XCTAssertEqual(merged.updatedStarsBalance, later.updatedStarsBalance)
        XCTAssertEqual(merged.updatedTonBalance, later.updatedTonBalance)
        XCTAssertEqual(merged.walletTransferUpdates, later.walletTransferUpdates)
        XCTAssertEqual(merged.walletTonConnectEvents, later.walletTonConnectEvents)
        XCTAssertEqual(self.walletStateEmptyFlags(merged.updatedWalletState), 1)
        XCTAssertEqual(merged.updatedStarsRevenueStatus, later.updatedStarsRevenueStatus)
        XCTAssertEqual(merged.reportMessageDelivery, later.reportMessageDelivery)
        XCTAssertEqual(merged.addedConferenceInvitationMessagesIds, later.addedConferenceInvitationMessagesIds)
        XCTAssertEqual(merged.updatedStarGiftAuctionState, later.updatedStarGiftAuctionState)
        XCTAssertEqual(merged.updatedStarGiftAuctionMyState, later.updatedStarGiftAuctionMyState)
        XCTAssertEqual(merged.updatedEmojiGameInfo, later.updatedEmojiGameInfo)
        XCTAssertFalse(merged.isEmpty)
    }

    /// Lists append in replay order, sets unite, flags OR; current-state values (balances, revenue,
    /// auction states, wallet state, emoji game info, web pages, a peer's typing activity in a chat)
    /// take the later value; read maxima, the max message id, qts and the notification delay take the
    /// maximum.
    func testUnionMergesEachFieldByItsPolicy() {
        let merged = self.earlier.union(with: self.later)

        // Appended, earlier first.
        XCTAssertEqual(merged.addedIncomingMessageIds, [self.messageId(1), self.messageId(11)])
        XCTAssertEqual(merged.addedReactionEvents.map { $0.timestamp }, [1, 2])
        XCTAssertEqual(merged.wasScheduledMessageIds, [self.messageId(2), self.messageId(12)])
        XCTAssertEqual(merged.deletedMessageIds, [.global(1), .global(2)])
        XCTAssertEqual(self.callIds(merged.updatedCalls), [1, 2])
        XCTAssertEqual(merged.addedCallSignalingData.map { $0.0 }, [1, 2])
        XCTAssertEqual(merged.updatedGroupCallParticipants.map { $0.0 }, [1, 2])
        XCTAssertEqual(merged.groupCallMessageUpdates.map { $0.callId }, [1, 2])
        XCTAssertEqual(self.storyReadMaxIds(merged.storyUpdates), [1, 2])
        XCTAssertEqual(merged.displayAlerts.map { $0.text }, ["earlier", "later"])
        XCTAssertEqual(merged.dismissBotWebViews, [1, 2])
        XCTAssertEqual(merged.joinChatWebViewDecisions.map { $0.queryId }, [1, 2])
        XCTAssertEqual(merged.walletTransferUpdates, [self.gasless(left: 1), self.gasless(left: 2)])
        XCTAssertEqual(merged.walletTonConnectEvents, [.pendingDisconnect(sessionIds: [1]), .pendingDisconnect(sessionIds: [2])])
        XCTAssertEqual(merged.addedConferenceInvitationMessagesIds, [self.messageId(5), self.messageId(15)])

        // United.
        XCTAssertEqual(merged.sentScheduledMessageIds, [self.messageId(3), self.messageId(13)])
        XCTAssertEqual(merged.reportMessageDelivery, [self.messageId(4), self.messageId(14)])
        XCTAssertEqual(merged.externallyUpdatedPeerId, [self.userA, self.userB])
        XCTAssertTrue(merged.authorizationListUpdated)
        XCTAssertTrue(merged.updateConfig)
        XCTAssertTrue(merged.isPremiumUpdated)

        // Per chat, then per peer, the later activity winning; userA's stop is kept as a nil activity.
        let expectedTyping: [PeerActivitySpace: [PeerId: PeerInputActivity?]] = [
            self.globalSpace: [self.userA: nil, self.userB: .typingText],
            self.threadSpace(7): [self.userA: .typingText],
            self.threadSpace(8): [self.userB: .typingText]
        ]
        XCTAssertEqual(merged.updatedTypingActivities, expectedTyping)
        XCTAssertEqual(Set(merged.updatedWebpages.keys), [self.webpageId(1), self.webpageId(2)])

        // The maximum per thread, whichever side holds it.
        let expectedReadStates: [PeerAndBoundThreadId: MessageId.Id] = [self.thread(1): 7, self.thread(2): 7, self.thread(3): 4, self.thread(4): 9]
        XCTAssertEqual(merged.updatedIncomingThreadReadStates, expectedReadStates)
        XCTAssertEqual(merged.updatedOutgoingThreadReadStates, expectedReadStates)
        XCTAssertEqual(merged.delayNotificatonsUntil, 20)
        XCTAssertEqual(merged.updatedMaxMessageId, 10)
        XCTAssertEqual(merged.updatedQts, 20)

        // The later value per key; keys only the earlier side has are kept.
        XCTAssertEqual(merged.updatedStarsBalance, [self.userA: self.stars(2), self.userB: self.stars(10)])
        XCTAssertEqual(merged.updatedTonBalance, [self.userA: self.stars(2), self.userB: self.stars(10)])
        XCTAssertEqual(merged.updatedStarsRevenueStatus, [self.userA: self.revenue(2), self.userB: self.revenue(10)])
        XCTAssertEqual(merged.updatedStarGiftAuctionState, [1: self.auctionState(averagePrice: 2), 2: self.auctionState(averagePrice: 10)])
        XCTAssertEqual(merged.updatedStarGiftAuctionMyState, [1: self.auctionMyState(bidAmount: 2), 2: self.auctionMyState(bidAmount: 10)])
        XCTAssertEqual(self.walletStateEmptyFlags(merged.updatedWalletState), 1)
        XCTAssertEqual(merged.updatedEmojiGameInfo, .unavailable)
    }

    /// A value only the earlier side holds is kept, and a maximum is a maximum whichever side holds it.
    func testUnionKeepsTheEarlierValueWhenTheLaterHasNone() {
        let earlier = AccountFinalStateEvents(delayNotificatonsUntil: 30, updatedMaxMessageId: 30, updatedQts: 30, updatedWalletState: .walletStateEmpty(.init(flags: 1 << 0)), updatedEmojiGameInfo: self.emojiGame("earlier"))

        let withNothingLater = earlier.union(with: AccountFinalStateEvents())
        XCTAssertEqual(withNothingLater.delayNotificatonsUntil, 30)
        XCTAssertEqual(withNothingLater.updatedMaxMessageId, 30)
        XCTAssertEqual(withNothingLater.updatedQts, 30)
        XCTAssertEqual(self.walletStateEmptyFlags(withNothingLater.updatedWalletState), 1)
        XCTAssertEqual(withNothingLater.updatedEmojiGameInfo, self.emojiGame("earlier"))

        let withSmallerLater = earlier.union(with: AccountFinalStateEvents(delayNotificatonsUntil: 20, updatedMaxMessageId: 20, updatedQts: 20))
        XCTAssertEqual(withSmallerLater.delayNotificatonsUntil, 30)
        XCTAssertEqual(withSmallerLater.updatedMaxMessageId, 30)
        XCTAssertEqual(withSmallerLater.updatedQts, 30)
    }
}

```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/Account/AccountIntermediateState.swift`

Replace:

```swift
    func union(with other: AccountFinalStateEvents) -> AccountFinalStateEvents {
        var delayNotificatonsUntil = self.delayNotificatonsUntil
        if let other = self.delayNotificatonsUntil {
            if delayNotificatonsUntil == nil || other > delayNotificatonsUntil! {
                delayNotificatonsUntil = other
            }
        }

```

with:

```swift
    /// These events followed by `other`, the events of a LATER replay: every caller unions in replay
    /// order (difference slices in turn, then the channel resets replayed after the difference). Lists
    /// append and sets unite; a value that describes current state (a balance, revenue status, auction
    /// state, wallet state, emoji game info, web page, or a peer's typing activity in a chat) takes the
    /// later one; read maxima, the max message id, qts and the notification delay take the maximum.
    func union(with other: AccountFinalStateEvents) -> AccountFinalStateEvents {
        var delayNotificatonsUntil = self.delayNotificatonsUntil
        if let otherDelayNotificatonsUntil = other.delayNotificatonsUntil {
            if delayNotificatonsUntil == nil || otherDelayNotificatonsUntil > delayNotificatonsUntil! {
                delayNotificatonsUntil = otherDelayNotificatonsUntil
            }
        }

```

### `submodules/TelegramCore/Sources/Account/AccountIntermediateState.swift`

Replace:

```swift
        return AccountFinalStateEvents(
            addedIncomingMessageIds: self.addedIncomingMessageIds + other.addedIncomingMessageIds,
            addedReactionEvents: self.addedReactionEvents + other.addedReactionEvents,
            wasScheduledMessageIds: self.wasScheduledMessageIds + other.wasScheduledMessageIds,
            deletedMessageIds: self.deletedMessageIds + other.deletedMessageIds,
            updatedTypingActivities: self.updatedTypingActivities,
            updatedWebpages: self.updatedWebpages.merging(other.updatedWebpages, uniquingKeysWith: { _, later in later }),
            updatedCalls: self.updatedCalls + other.updatedCalls,
            addedCallSignalingData: self.addedCallSignalingData + other.addedCallSignalingData,
            updatedGroupCallParticipants: self.updatedGroupCallParticipants + other.updatedGroupCallParticipants,
            groupCallMessageUpdates: self.groupCallMessageUpdates + other.groupCallMessageUpdates,
            storyUpdates: self.storyUpdates + other.storyUpdates,
            displayAlerts: self.displayAlerts + other.displayAlerts,
            dismissBotWebViews: self.dismissBotWebViews + other.dismissBotWebViews,
            joinChatWebViewDecisions: self.joinChatWebViewDecisions + other.joinChatWebViewDecisions,
            delayNotificatonsUntil: delayNotificatonsUntil,
            updatedMaxMessageId: updatedMaxMessageId,
            updatedQts: updatedQts,
            externallyUpdatedPeerId: externallyUpdatedPeerId,
            authorizationListUpdated: authorizationListUpdated,
            updatedIncomingThreadReadStates: self.updatedIncomingThreadReadStates.merging(other.updatedIncomingThreadReadStates, uniquingKeysWith: { lhs, _ in lhs }),
            updateConfig: updateConfig,
            isPremiumUpdated: isPremiumUpdated,
            updatedStarsBalance: self.updatedStarsBalance.merging(other.updatedStarsBalance, uniquingKeysWith: { lhs, _ in lhs }),
            updatedTonBalance: self.updatedTonBalance.merging(other.updatedTonBalance, uniquingKeysWith: { lhs, _ in lhs }),
            walletTransferUpdates: self.walletTransferUpdates + other.walletTransferUpdates,
            walletTonConnectEvents: self.walletTonConnectEvents + other.walletTonConnectEvents,
            updatedWalletState: other.updatedWalletState ?? self.updatedWalletState,
            updatedStarsRevenueStatus: self.updatedStarsRevenueStatus.merging(other.updatedStarsRevenueStatus, uniquingKeysWith: { lhs, _ in lhs }),
            sentScheduledMessageIds: sentScheduledMessageIds,
            reportMessageDelivery: reportMessageDelivery,
            addedConferenceInvitationMessagesIds: addedConferenceInvitationMessagesIds,
            updatedStarGiftAuctionState: self.updatedStarGiftAuctionState.merging(other.updatedStarGiftAuctionState, uniquingKeysWith: { lhs, _ in lhs }),
            updatedStarGiftAuctionMyState: self.updatedStarGiftAuctionMyState.merging(other.updatedStarGiftAuctionMyState, uniquingKeysWith: { lhs, _ in lhs }),
            updatedEmojiGameInfo: self.updatedEmojiGameInfo
        )

```

with:

```swift
        return AccountFinalStateEvents(
            addedIncomingMessageIds: self.addedIncomingMessageIds + other.addedIncomingMessageIds,
            addedReactionEvents: self.addedReactionEvents + other.addedReactionEvents,
            wasScheduledMessageIds: self.wasScheduledMessageIds + other.wasScheduledMessageIds,
            deletedMessageIds: self.deletedMessageIds + other.deletedMessageIds,
            // Per chat, then per peer. `merging` keeps a nil activity (stop typing), which a subscript
            // assignment would drop.
            updatedTypingActivities: self.updatedTypingActivities.merging(other.updatedTypingActivities, uniquingKeysWith: { earlier, later in
                return earlier.merging(later, uniquingKeysWith: { _, laterActivity in laterActivity })
            }),
            updatedWebpages: self.updatedWebpages.merging(other.updatedWebpages, uniquingKeysWith: { _, later in later }),
            updatedCalls: self.updatedCalls + other.updatedCalls,
            addedCallSignalingData: self.addedCallSignalingData + other.addedCallSignalingData,
            updatedGroupCallParticipants: self.updatedGroupCallParticipants + other.updatedGroupCallParticipants,
            groupCallMessageUpdates: self.groupCallMessageUpdates + other.groupCallMessageUpdates,
            storyUpdates: self.storyUpdates + other.storyUpdates,
            displayAlerts: self.displayAlerts + other.displayAlerts,
            dismissBotWebViews: self.dismissBotWebViews + other.dismissBotWebViews,
            joinChatWebViewDecisions: self.joinChatWebViewDecisions + other.joinChatWebViewDecisions,
            delayNotificatonsUntil: delayNotificatonsUntil,
            updatedMaxMessageId: updatedMaxMessageId,
            updatedQts: updatedQts,
            externallyUpdatedPeerId: externallyUpdatedPeerId,
            authorizationListUpdated: authorizationListUpdated,
            updatedIncomingThreadReadStates: self.updatedIncomingThreadReadStates.merging(other.updatedIncomingThreadReadStates, uniquingKeysWith: { lhs, rhs in max(lhs, rhs) }),
            updatedOutgoingThreadReadStates: self.updatedOutgoingThreadReadStates.merging(other.updatedOutgoingThreadReadStates, uniquingKeysWith: { lhs, rhs in max(lhs, rhs) }),
            updateConfig: updateConfig,
            isPremiumUpdated: isPremiumUpdated,
            updatedStarsBalance: self.updatedStarsBalance.merging(other.updatedStarsBalance, uniquingKeysWith: { _, later in later }),
            updatedTonBalance: self.updatedTonBalance.merging(other.updatedTonBalance, uniquingKeysWith: { _, later in later }),
            walletTransferUpdates: self.walletTransferUpdates + other.walletTransferUpdates,
            walletTonConnectEvents: self.walletTonConnectEvents + other.walletTonConnectEvents,
            updatedWalletState: other.updatedWalletState ?? self.updatedWalletState,
            updatedStarsRevenueStatus: self.updatedStarsRevenueStatus.merging(other.updatedStarsRevenueStatus, uniquingKeysWith: { _, later in later }),
            sentScheduledMessageIds: sentScheduledMessageIds,
            reportMessageDelivery: reportMessageDelivery,
            addedConferenceInvitationMessagesIds: addedConferenceInvitationMessagesIds,
            updatedStarGiftAuctionState: self.updatedStarGiftAuctionState.merging(other.updatedStarGiftAuctionState, uniquingKeysWith: { _, later in later }),
            updatedStarGiftAuctionMyState: self.updatedStarGiftAuctionMyState.merging(other.updatedStarGiftAuctionMyState, uniquingKeysWith: { _, later in later }),
            updatedEmojiGameInfo: other.updatedEmojiGameInfo ?? self.updatedEmojiGameInfo
        )

```

## Commit message

```
TelegramCore: merge every field in AccountFinalStateEvents.union (R1)

union dropped updatedOutgoingThreadReadStates, took typing and emoji game info
from the earlier events only, read the notification delay from the earlier
events twice, and kept the earlier balances, revenue and auction states.
Every getDifference starts from empty events, so its typing clears, outgoing
thread read states, emoji game info and delay never reached the app, and a
multi-slice difference announced the older balance.

Each field now has one policy: lists append, sets unite, current-state values
take the later events', read maxima, max message id, qts and the delay take the
maximum, typing merges per chat with the later activity winning per peer (a nil
stop-typing activity is kept). AccountFinalStateEventsUnionTests sets every
field on both sides.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

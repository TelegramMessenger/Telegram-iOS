#if RUST_REFERENCE
import Foundation
import XCTest
@testable import TelegramCore

final class RustReferenceBridge: OfflineAccountCase {
    func testExchange() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["TELEGRAM_CORE_EXCHANGE"], let suite = env["TELEGRAM_CORE_SUITE"] else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let data = try Data(contentsOf: folder.appendingPathComponent("inputs.json"))
        guard let inputs = try JSONSerialization.jsonObject(with: data) as? [[String: Any]], !inputs.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let observe: ([String: Any]) throws -> Any
        switch suite {
        case "linked-sticker_installs": observe = { try observeLinkedStickerInstalls($0, host: self) }
        case "linked-auctions": observe = { try observeLinkedAuctions($0, host: self) }
        case "linked-story_viewers": observe = { try observeLinkedStoryViewers($0, host: self) }
        case "linked-pending_manager": observe = { try observeLinkedPendingManager($0, host: self) }
        case "linked-peer_reports": observe = { try observeLinkedPeerReports($0, host: self) }
        case "linked-interactive_reads": observe = { try observeLinkedInteractiveReads($0, host: self) }
        case "linked-sync_hosts": observe = observeLinkedSyncHosts
        case "linked-call_context": observe = { try observeLinkedCallContext($0, host: self) }
        case "linked-gift_mutations": observe = { try observeLinkedGiftMutations($0, host: self) }
        case "linked-call_broadcast": observe = { try observeLinkedCallBroadcast($0, host: self) }
        case "linked-message_search": observe = { try observeLinkedMessageSearch($0, host: self) }
        case "linked-message_facade": observe = { try observeLinkedMessageFacade($0, host: self) }
        case "linked-engine_peer_data": observe = { try observeLinkedEnginePeerData($0, host: self) }
        case "linked-pending_content": observe = { try observeLinkedPendingContent($0, host: self) }
        case "linked-feed": observe = { try observeLinkedFeed($0, host: self) }
        case "linked-standalone": observe = { try observeLinkedStandalone($0, host: self) }
        case "linked-view_tracker": observe = { try observeLinkedViewTracker($0, host: self) }
        case "linked-store_payments": observe = { try observeLinkedStorePayments($0, host: self) }
        case "linked-sparse_lists": observe = { try observeLinkedSparseLists($0, host: self) }
        case "linked-ephemeral": observe = { try observeLinkedEphemeral($0, host: self) }
        case "linked-history_import": observe = { try observeLinkedHistoryImport($0, host: self) }
        case "linked-attach_bots": observe = { try observeLinkedAttachBots($0, host: self) }
        case "linked-peer_facade": observe = { try observeLinkedPeerFacade($0, host: self) }
        case "linked-statistics_requests": observe = { try observeLinkedStatisticsRequests($0, host: self) }
        case "linked-peer_membership": observe = { try observeLinkedPeerMembership($0, host: self) }
        case "linked-authorization": observe = { try observeLinkedAuthorization($0, host: self) }
        case "linked-peer_photos": observe = { try observeLinkedPeerPhotos($0, host: self) }
        case "linked-browser": observe = { try observeLinkedBrowser($0, host: self) }
        case "linked-group_calls": observe = { try observeLinkedGroupCalls($0, host: self) }
        case "linked-quick_replies": observe = { try observeLinkedQuickReplies($0, host: self) }
        case "linked-enqueue": observe = { try observeLinkedEnqueue($0, host: self) }
        case "linked-themes": observe = { try observeLinkedThemes($0, host: self) }
        case "linked-web_previews": observe = { try observeLinkedWebPreviews($0, host: self) }
        case "linked-uploads": observe = { try observeLinkedUploads($0, host: self) }
        case "linked-contact_requests": observe = { try observeLinkedContactRequests($0, host: self) }
        case "linked-admin_logs": observe = { try observeLinkedAdminLogs($0, host: self) }
        case "linked-story_lists": observe = { try observeLinkedStoryLists($0, host: self) }
        case "linked-communities": observe = { try observeLinkedCommunities($0, host: self) }
        case "linked-reply_threads": observe = { try observeLinkedReplyThreads($0, host: self) }
        case "linked-cached_peers": observe = { try observeLinkedCachedPeers($0, host: self) }
        case "linked-translations": observe = { try observeLinkedTranslations($0, host: self) }
        case "linked-invitations": observe = { try observeLinkedInvitations($0, host: self) }
        case "linked-payments": observe = { try observeLinkedPayments($0, host: self) }
        case "linked-gifts": observe = { try observeLinkedGifts($0, host: self) }
        case "linked-stars": observe = { try observeLinkedStars($0, host: self) }
        case "linked-poll_requests": observe = { try observeLinkedPollRequests($0, host: self) }
        case "linked-sticker_requests": observe = { try observeLinkedStickerRequests($0, host: self) }
        case "linked-message_actions": observe = { try observeLinkedMessageActions($0, host: self) }
        case "linked-stories": observe = { try observeLinkedStories($0, host: self) }
        case "linked-web_views": observe = { try observeLinkedWebViews($0, host: self) }
        case "linked-reactions_rpc": observe = { try observeLinkedReactions($0, host: self) }
        case "linked-forums_rpc": observe = { try observeLinkedForums($0, host: self) }
        case "linked-folders": observe = { try observeLinkedFolders($0, host: self) }
        case "linked-boosts": observe = { try observeLinkedBoosts($0, host: self) }
        case "linked-pins": observe = { try AdAndPinNetworkContracts().observePins($0, host: self) }
        case "linked-cached_users": observe = observeLinkedCachedUsers
        case "linked-cached_channels": observe = observeLinkedCachedChannels
        case "linked-users": observe = observeLinkedUsers
        case "linked-groups": observe = observeLinkedGroups
        case "linked-polls": observe = observeLinkedPolls
        case "linked-input_pages": observe = observeLinkedInputPages
        case "linked-channels": observe = observeLinkedChannels
        case "linked-accounts": observe = observeLinkedAccounts
        case "linked-files": observe = observeLinkedFiles
        case "linked-entities": observe = observeLinkedEntities
        case "account-session": observe = SessionTests().observeAccountSessionFlags
        case "admin-rights":
            observe = { input in
                let flags = try adminFlags(input)
                return [flags.rawValue, flags.count] as [Any]
            }
        case "contacts": observe = observeContacts
        case "contact-settings": observe = observeContactSettings
        case "admin-errors": observe = AdminErrorsTests().observeChannelAdminRightsErrorClassification
        case "app-log": observe = LogPrivacyTests().observeAppLogEvents
        case "auth":
            observe = { input in
                if input["operation"] as? String == "code" { return try AuthorizationTests().observeAuthorizationCodePostboxRoundTrip(input) }
                return try AuthorizationTests().observeSIMSignUpFlags(input)
            }
        case "batches": observe = CoreBehaviorTests().observeBatches
        case "billing": observe = linkedBillingReplay
        case "cache-settings": observe = observeCacheSettings
        case "calls": observe = CallsTests().observeDisplayAsPeerCacheCodec
        case "chat-list-filter-include-peers": observe = FolderTests().observeIncludedPeers
        case "chat-list-filter-sync": observe = FolderTests().observeFilterSync
        case "composer": observe = observeComposer
        case "drafts": observe = DraftsTests().observeDraftFixtures
        case "feed": observe = FeedTests().observeFeed
        case "fetch": observe = FetchTests().observeFetchV2PrioritySelection
        case "giveaway": observe = GiveawayTests().observeGiveawayResultsReplay
        case "global-privacy": observe = PrivacyTests().observeGlobalPrivacySettings
        case "gram-transfer":
            observe = { input in
                if input["operation"] == nil { return try TransferTests().observeGramTransferMatching(input) }
                return try TransferTests().observePendingTransferAttribute(input)
            }
        case "image-representations": observe = RepresentationTests().observeImageAndVideoRepresentationSelection
        case "invoice": observe = InvoiceTests().observeInvoiceMapping
        case "json":
            let model = JSONTests()
            observe = { input in
                switch input["operation"] as? String {
                case "string", "data", "dictionary", "dictionaryLiteral", "arrayLiteral": return try model.observeFoundationConversion(input)
                case "codec", "codingKey": return try model.observeTaggedCodableValuesAndCodingKeys(input)
                case "lookup", "collect", "nullIndex": return try model.observeCollectionAndLookup(input)
                default: throw CocoaError(.featureUnsupported)
                }
            }
        case "localization": observe = LocalizationTests().observeCountryListPersistenceAndEquality
        case "login-keys": observe = observeLoginKeys
        case "message-rules": observe = MessageRulesTests().observeVoiceTranscriptionSearch
        case "namespaces": observe = NamespaceTests().observeStoredKeyShapeAndCollectionOffsets
        case "network-rules": observe = NetworkRulesTests().observeCDNPartLengthRules
        case "network-telemetry": observe = CoreBehaviorTests().observeNetworkTelemetry
        case "notification-sounds": observe = observeSound
        case "peer-rules": observe = PeerRulesTests().observeAddressNameFormat
        case "pending-references": observe = PendingTests().observePendingMessageReferences
        case "policy": observe = CoreBehaviorTests().observePolicy
        case "proxy-settings": observe = ProxyTests().observeProxySettingsPersistenceAndSelection
        case "reference":
            observe = { input in
                if input["op"] as? String != "equality" { return try ReferenceTests().observePeerReferencePostbox(input) }
                return try ReferenceTests().observePeerReferenceEqualityAfterDecoding(input)
            }
        case "removechat": observe = ReferenceTests().observeRemoveChatPostbox
        case "replay-batching": observe = BatchingTests().observeBatchContentAndDeferStateOperations
        case "reply-quote": observe = QuoteTests().observeQuoteRangesAndSelectionBoundaries
        case "reply-record": observe = observeReplyRecord
        case "replypeer": observe = PendingTests().observeOutgoingReplyPeer
        case "saved-tags": observe = SavedTagContracts().observeSavedTagStorageMatchesPortableFixtures
        case "secret-state": observe = observeSecretState
        case "sequence": observe = CoreBehaviorTests().observeSequence
        case "session-review": observe = observeReviewModel
        case "settings-defaults": observe = observeSettingsDefaults
        case "sparse-calendar": observe = CalendarTests().observeCalendarPaging
        case "sparse-list": observe = SparseTests().observeSparseMessageList
        case "speed-limit": observe = SpeedTests().observeSpeedLimitNotificationClaims
        case "stars":
            observe = { input in
                let amount: StarsAmount
                switch input["op"] as? String {
                case "apiStars":
                    let fields = input["fields"] as! [String: Any]
                    amount = StarsAmount(apiAmount: .starsAmount(.init(amount: Int64(fields["value"] as! String)!, nanos: fields["nanos"] as! Int32)))
                case "apiTon":
                    amount = StarsAmount(apiAmount: .starsTonAmount(.init(amount: Int64(input["value"] as! String)!)))
                default: return try StarsTests().observeStarsAmountReplay(input)
                }
                return ["value": String(amount.value), "nanos": amount.nanos] as [String: Any]
            }
        case "statequeue": observe = QueueTests().observeStateQueue
        case "statistics": observe = StatisticsTests().observeGraphWireFormat
        case "stickers": observe = observeStickerThumbnails
        case "strings": observe = StringsTests().observeLocalizationPackWireAndEquality
        case "suggested-post": observe = observeSuggestedPost
        case "thread": observe = ThreadTests().observeReplyThreadOpenPlan
        #if os(macOS)
        case "transcription-stream": observe = { try TranscriptionTests().observeStream($0, host: self) }
        case "transcription": observe = TranscriptionTests().observeTranscription
        #endif
        case "throughput": observe = CoreBehaviorTests().observeThroughput
        case "utils-text": observe = UtilsTextTests().observeRestrictionPlatformMatching
        case "video-metadata": observe = observeVideoMetadata
        case "widget-polling": observe = WidgetPollingTests().observeWidgetPublicDataPolling
        default: throw CocoaError(.featureUnsupported)
        }
        let observations = try inputs.map(observe)
        let output = try JSONSerialization.data(withJSONObject: observations)
        try output.write(to: folder.appendingPathComponent("outputs.json"), options: .atomic)
    }
}
#endif

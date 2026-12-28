# Suspected problems in TelegramCore

The tests record what the code does now, including the behavior below. No production code was changed. A fix needs a change to the expectation that pins it. See also the [review list](../BLOCKERS.md). Paths are relative to TelegramCore/Sources unless they name another module, and line numbers may shift.

## Confirmed

| Problem | Where | Evidence |
|---|---|---|
| Paid reactions can be charged twice. Queuing Stars in a second chat starts the first chat's payment again, each time with a new random ID, so the server cannot recognize the repeat. | State/MessageReactions.swift, ManagedApplyPendingMessageReactionsActionsHelper.update | Two tests in `viewing_reactions.rs` pin the repeated requests. |
| A message in an encrypted conference call can be sent unencrypted. When its text cannot be encoded as JSON, for example with an unpaired UTF-16 surrogate, the code falls through to the plain request. | TelegramEngine/Calls/GroupCalls.swift ~4385 | Pinned in `r7_calls.rs` and read in the source. |
| Cached join requests show the wrong value for joining through a folder link. The decoder reads the dates array. | TelegramEngine/Peers/InvitationLinks.swift:752-757 | Read in the source. |
| The app stops when an album or a forward is answered with exactly FILE_REFERENCE_EXPIRED. The prefix and suffix overlap, so the index range is 15..<14. | State/PendingMessageManager.swift:1561-1562 | Reproduced in a debug build and read in the source. Release builds keep the same check. |
| After a login that required payment, the new account is not made current. The inner transaction is returned but never started. | Account/Account.swift:143-170 | Read in the source. |
| Listened music is never reported to the server. The cast to the reference type always fails. | TelegramEngine/Messages/TelegramEngineMessages.swift:2254 | Pinned in `z4_engine_misc.rs` and read in the source. |

## Reported by test authors

These come from writing the tests. Each needs a check before anyone acts on it. "Read" means nobody has reproduced it.

### StarGifts / stickers / gift codes

- StarGifts.swift ~2824-2848, 2882-2922, 3005-3010: cache rewrites decode without render, encode writes fromPeer?.id -> cached gifts lose senders (pinned by a test)
- SearchStickers.swift ~212: recent loop stops after first recent sticker with display text; ~915-919, ~1400: cached non-premium results duplicated; no cache -> first emission empty, network error loses local matches
- StarGifts decoding: nil minResaleStars -> 0; omitted resellAmounts -> []; ~632 nil entities -> []; valueAmount stored only with currency (read)
- StarGifts ~4780-4845: market + forCrafting sends flag bit 4 contrary to comment
- ProfileGiftsContext: later page overwrites notificationsEnabled with nil; first filtered load ready not loading; transferStarGift never restores on error; insert doesn't update count; filteredCount not updated; cache rewrites drop notifications flag; shared actionDisposable cancels earlier unsent request (read); pin in filtered view empties gifts on reload (read)
- CraftGiftsContext removeGifts ~3770 subtracts references.count for non matching refs
- GiftCodes.swift ~199-213: network error overwrites cached premium gift code options with []
- CachedStickerPack.swift ~82-96: emoji/mask packs by id never served from cache (read)

### History

- ResetState.swift ~224-270 + State/Sync/SyncResolve.swift:422: forum moved by reset loses stored topic records (State/CLAUDE.md seems to accept it)
- ResetState.swift ~122-146: registerReferences not suppressed on too-old return false
- Holes.swift: reply-header story requested twice; stale fill still writes topic and top message
- HistoryViewStateValidation.swift ~461-464, ~490-493: scheduled and quick-reply validation share one 60 s throttle keyed by peer
- ChatHistoryPreloadManager: existing view's isPriority never updated; old path doesn't re-sort in place updates; MediaItem.< lists lowest priority chat first; HistoryPreloadIndex.< true both ways for nil
- AdMessages.swift activate(): empty answer equals initial State -> cached ads stay on screen; sponsoredMessagesEmpty leaves cache
- AccountViewTracker.swift ~2706-2724: ExtractedChatListItemCachedData == compares only isSpam, hash includes isPremiumRequiredToMessage

### Queued sync operations

- ManagedSynchronizeEmojiKeywordsOperations.swift:208 + SynchronizeEmojiKeywordsOperation.swift:16: full refetch lost on language mismatch (pinned by a test); spaces kept by full fetch, stripped from added keywords only in difference
- SyncCoreHost2.swift:723-725: app-log .sync queued before loop start may wait 30 s (seen once, not pinned)

### Stories / feed / statistics

- Statistics/PeerStatistics.swift ~192-247: ChannelStats == ignores 4 per-post fields; requestGraph ~336-372 completes empty without CachedChannelData; public loadDetailedGraph never completes on empty inner
- StoryListContext ~2950-3000: failed getPeerStories calls setStoryItems([]) -> wipes cached stories
- BotPreview reorderItems (~3870), deleteBotPreviews* (Stories ~1800-1900): every photo appended to inputMedia twice
- Stories _internal_uploadStoryImpl: invalid privacy/unknown toPeerId completes without removing pending item -> queue blocked; bot preview upload same on failure
- StorySubscriptionsContext: network error on getAllStories -> isLoading stays true; loadMore skipped after allStoriesNotModified
- PeerExpiringStoryListContext placeholders report isCloseFriends false
- _internal_sendStoryStars adds stars twice locally, never sends (request commented out)
- _internal_dropStoryFromActiveList ~2723-2740 removes placeholder siblings
- Stories.Item == ignores isMy; EngineStorySubscriptions.Item == ignores hasPending
- StarsRevenueStatistics ~233-240: unguarded cache read can overwrite a live answer (not pinned)

### Stars / statistics

- Stars.swift 1643-1653, BotPaymentForm.swift 807-817: premium and Stars giveaway payments never return receiptMessageId (globallyUniqueId always nil from API)
- Stars.swift 1080-1082: StarsContext.State == true when flags differ; ignores canLoadMoreSubscriptions
- Stars.swift 1271: filtered history compares with initial rows; 1506-1535 load(force:) doesn't update balance, isLoading without state; 1154-1164 onUpdate never completes
- PeerStatistics.swift 85: StatsGraph.OnDemand encoded with TypeKey.empty -> decodes as Empty; 336-372 requestGraph without CachedChannelData completes empty (two authors reported it)

### Sync host, packs, messages and peers

- State/Core/SyncCoreHost.swift ~612-626 foregroundChanged fires refresh timers by wall clock incl. request leases; Host2 uses connected clock (pinned by a test)
- Peers/RemovePeerChat.swift:82 removing isInNews channel puts it back in chat list (pinned by a test); :37 secret chat pinned in folder stays in pinnedPeers
- Peers/TogglePeerChatPinned.swift:140-143 reorder with different set returns true, changes nothing
- Contacts/ImportContact.swift:16 flags 0 -> contact note never sent
- Peers/ChannelAdminEventLogContext.swift:172 no error handler blocks paging
- State/UserLimitsConfiguration.swift:180,188 two limits default to wrong fields
- Peers/PeerAdmins.swift:237 USER_NOT_PARTICIPANT fallback emits twice, admin counted twice
- State/SynchronizeAppLogEventsOperation.swift peerId ignored
- packs: _internal_loadedStickerPack drops ignoreCache; cached emoji pack refetched by id; mask packs written under sticker key; revalidation context swallows errors -> attached sets hang (pinned by a test); saved GIF/sticker sync adds second .sync hourly; local search first captioned recent only (break) (pinned by a test); updateTheme force-unwraps; managedThemesUpdates ignores getTheme error; unchanged theme list keeps old hash (pinned by a test); upload.getFile 400 LOCATION_INVALID hangs (MultipartFetch case .generic: break)
- ApiUtils/StoreMessage_Telegram.swift 1444,1616 flag bit 27 invert_media sets .IsForumTopic; ~122 secret rich images get photo tags; 986 cashtag -> .Hashtag; ~1582 personal twice; ~1277 ttl voice consumed; geo access_hash dropped
- ApiUtils/TelegramMediaAction.swift 346 balance_too_low without rejected -> rejected
- ApiUtils/TelegramUser.swift 205,341 min merge drops requireStars; merge drops closeFriend/requirePremium/mutualContact
- ApiUtils/ApiGroupOrChannel.swift 413 mergeChannel drops slow mode, adminRights, sendPaidMessageStars; 61,401 collapsedInDialogs overwrites
- Utils/PeerUtils.swift 396 hasCustomNameColor true for all groups; Utils/MessageUtils.swift 722 hasReactions ignores pending stars; 460 accumulated render omits monoforum peers
- ApiUtils/ReactionsMessageAttribute.swift 47-49 min update keeps first chosen reaction only
- State/ApplyUpdateMessage.swift ~718 album apply uses local media for recents; 52 nil sizes equal
- Postbox: views update before PeerTimeoutProperties write; ViewTracker.removeCombinedView keeps topic holes; MessageHistoryTagsSummaryTable.getCustomTags returns thread N-1 tags; PeerNotificationSettingsTable.swift:254 reset skips pending mutes; PeerNameIndexRepresentation.swift ~87 matches first token only
- SynchronizeSavedGifsOperation.swift toggleGifSaved(false) calls removeSavedSticker; limitExceeded still adds
- ManagedConsumePersonalMessagesActions.swift ~434 recounts not cancelled
- ManagedGlobalNotificationSettings.swift stories sound uses sound instead of storiesSound in 3 branches
- ManagedPendingPeerNotificationSettings legacy bundled sound never cleared
- ManagedSynchronizePinnedChatsOperations.swift base == local: server list drops pinned secret chats
- frozen account clears stored default auto-delete timer
- Peers/ShareTheme.swift:282 + Payments/StarGifts.swift:905 failed gift theme not rolled back (pinned by a test)
- TelegramEnginePeers.swift:1141-1147 getNextUnreadChannel checks first match only (pinned by a test)

### Messages / accounts / network / login

- ReportMessageDelivery.swift never emits true for non-empty ids (pinned by a test) -> NotificationService combineLatest ~2216
- ForwardGame.swift topMsgId without flag bit 9; DeleteMessagesInteractively.swift:40 deleteAllInGroup not passed on
- TelegramEngineMessages.swift:356-366 + AccountStateManager.swift:23-41 non-cloud deleted ids never reported / wrong namespace match
- ApplyMaxReadIndexInteractively.swift ~241 monoforum unread leaves out parent_peer flag; forum topic toggle ignores setToValue
- CommunityChatListSummary refused getFullChannel replaces cache with empty; FactCheck.swift indexes response by position; ChatList.swift PinnedIndex < returns >=; DeleteMessages autoremove setter hides RPC error
- Account/Account.swift ~137-167 sentCodeSuccess.authorization returns unsubscribed accountManager.transaction: postbox authorized, record not switched
- AccountManager.swift performAppGroupUpgrades backup exclusion race
- Account.swift decryptedNotificationPayload guards count >= 8, reads 8..<24 -> trap
- _internal_twoStepAuthData preconditionFailure on SHA512 new_secure_algo
- ContactManagement.swift syncContactsOnce drops response users when list stored
- processIncomingCallUpdate rings for absent admin user; AdaptedPostboxUnkeyedDecodingContainer.swift:89 assert; currentAccountRecord(false) emits nil once; SqliteValueBox traps
- SimBindStateContext.reportForPush ~448-486 -1 without +1; FetchedMediaResource genericItem ~420 empty error closure -> hang (two authors); Log.collectShortLog length check -> trap/overread
- Authorization.swift ~1560-1577 sign-up with avatar hangs on rejected upload; Network.swift ~1097-1111 getAuthKeyId never completes -> passkey login with DC migration hangs; ~1347-1361, ~132-142 boolFalse; first sendCode sentCodePaymentRequired -> .never(); resend sentCodeSuccess not saved; firebaseSecretStream without match ends silently
- Settings/GlobalNotificationSettings.swift ~45-55 story sound uses message sound (two authors)
- uploadSecureIdFile rejects >10 MiB only after upload

### State

- Wallpapers.swift:125-127 uploadWallpaper drops mimeType; :13 FROZEN_METHOD_INVALID replaces cached list with empty and hash -1
- MacOS/NotificationAutolockReportManager.swift:41 unix deadline minus CFAbsoluteTime -> ~978307200 too large
- State/PeerInputActivityManager.swift:337-341 choosingSticker removes typing first, may drop context
- Statistics/MessageStatistics.swift:69, PollStatistics.swift:48 dark flag 1<<1, schema has flags.0
- ForumChannels.swift:1652-1653 statePromise never set; new topic keeps hole [1,54]
- ChannelResetCoordinator Q9 gap: second chain end replays and reports twice

### Web views and message tools

- BotWebView.swift ~308-310 monoforum without reply: inputReplyToMonoForum built, flags bit 0 unset; ~213-218 first request vs prolong differ (read)
- Translate.swift 294/523 unaddressable peer -> .never()
- ScheduledMessages "send now" deletes local message even if request fails
- Transcription rating marks didRate without request; merge carries didRate to another id
- toggling managing bot with no cached settings sends paused=false
- _internal_searchMessageIdByTimestamp secret chats skips exact timestamp (Postbox MessageHistoryTable.swift ~3261); secret search order oldest first

### Reply threads

- ReplyThreadHistory.swift applyMaxReadIndex ~224-253: "all topics read" loop reads the current topic's old unread count before the new one is saved; reading the last unread topic does not mark the forum read until the next read.
- Postbox MessageHistoryThreadHoleIndexTable.swift 222-240: `containing` returns the next hole at or above the id even if it does not contain it; unread counter is not cleared (ReplyThreadHistory ~217-221) while a hole exists above.
- Postbox.swift 266-281 getThreadMessageCount: uncached read-position message with nothing older cached starts after the next newer message, counts 0 instead of 1.

### Viewmore

- ChannelPollingContext has no deinit disposing its poll: a polledChannel subscription dropped without dispose() could keep polling (read only).
- ExtractedChatListItemCachedData equality ignores isPremiumRequiredToMessage while hash includes it.
- Debug-only: ChannelPolling.pollChannel getChannelDifference limit 2 in DEBUG, 100 in Release; tests expect 2.

### Netmore

- Legacy MultipartFetch: 400 on upload.getFile (`case .generic: break`) gives no error/completion; a single-part file hangs. CDN parts refused/too long dropped likewise. FetchV2 errors instead.
- Legacy fetch with known size completes once requested range filled; later range changes ignored.
- FetchV2: secret-file part with length not multiple of 16 delivered as zeros.
- FetchV2: empty file of unknown size reports size 0 twice.
- Upload: empty .data succeeds with 0 parts, empty complete .custom fails.

### Pendmore

- ApplyUpdateMessage.swift:432,709 store currentMessage.threadId, not server's (quick reply shortcut).
- updateShortSentMessage answer never records correlation id.

### Viewing, peers, msgmore

- PaidMessages.swift ~235-241 same missing check; no double send seen.
- AccountViewTracker ~670-690 updatePolls remainingTime computed as elapsed time; timed poll requested every 0.5 s.
- AccountViewTracker ~606 pending web previews in scheduled/quick-reply cloud messages never refetched.
- MessageReactions ~470 wrong action class; updateMessageReactionsInteractively add:true adds others' reactions; requestSendStarsReaction count 0 leaves count-0 attribute.
- ShareTheme.swift:282 + StarGifts.swift:905 failed setShareTheme with unlisted unique gift never rolled back.
- TelegramEnginePeers.swift:1141-1147 getNextUnreadChannel stops at first match then filters, can miss unread channels.
- Postbox PeerNotificationSettingsTable.swift:254 resetAll skips pending-only mutes.
- Postbox PeerNameIndexRepresentation.swift ~87 matchesByTokens checks only first token.
- RecentPeers.swift:223-228 FROZEN_METHOD_INVALID wipes recent inline bots.
- BotWebView.swift ~1195 _internal_updateStarRefProgram without cached data writes empty CachedUserData and drops the program.
- _internal_allowBotSendMessages with unknown bot never completes.
- First search page keeps a message the server sent twice.

### Sendmore

- StandaloneSendMessage: send into a monoforum thread without a reply drops the recipient.
- StandaloneSendMessage 971-995: threadId without reply passes message flags to InputReplyTo; pollOption bit set with nil would abort; no caller passes threadId.
- Standalone batch forwards ignore hideNames/hideCaptions.
- StandaloneSendMessage ~244-257: photo shared into a secret chat loses its caption (share extension path).
- EnqueueMessage ~1364-1392: isScheduled checks `attributes`, not requestedAttributes; scheduled forwards get the auto-delete timer.
- EnqueueMessage ~1210-1220: hashtag entity past the end records text from position 0.
- EnqueueMessage ~1008-1023: secret chat reply to another chat's message stores forwarded copy and reply; returned ids shift.
- PendingMessageManager ~848-860,1406: forwards from different source chats batched into one request; debug assertion, release likely 400.

### Media references, storage and channels

- FetchedMediaResource.swift:420 genericItem passes empty error closure; refused refetch never reaches subscribers, revalidation hangs.
- BotPaymentForm.swift:808-817, Stars.swift:1644-1653: giveaway payments never get receiptMessageId (globallyUniqueId always nil for API messages).
- Postbox StorageBox.all() never appends the last id group.
- EditableBotInfo not registered with declareEncodable (AccountManager.swift ~125); CachedUserData.editableBotInfo lost on reload.
- ChatListFiltering ~1908-1933 intermediate base-order store is dead code.
- UpdateCachedPeerData ~668-675, ~1040-1050: any getFullChannel error replaces cached channel data with an empty inaccessible record.

### State

- State/AccountViewTracker.swift:2052 force-unwraps weak account in a tracker-queue block for CloudChannel history views; crashes if it runs after the account is released

### Stickers / secret chats / Passport

- Stickers/SearchStickers.swift:212,802,1212: break after the first eligible recent sticker, later recent ones never matched
- SecretChats/SecretChatRekeySession.swift:114,132,135: remote pfsCommitKey for unknown session or pfsAcceptKey in wrong state reaches assertionFailure (debug crash on remote input; release ignores)
- SecureId/SaveSecureIdValue.swift:212-221,255: deletes the old Passport value before saving and ignores a delete error; a failed save after a good delete may lose it (order pinned in z8d_secureid_text)
- State history fills: after a failed shared-media fill the same anchor waits up to 20 s and other loadHole calls complete at once (seen in msglast_sparse work)

### Calls / contacts

- State/CallSessionManager.swift:759-767: a failed phone.receivedCall ends an already active call as missed and sends no discardCall (pinned by a test)
- State/ManagedConsumePersonalMessagesActions.swift:104-108: reset() skips validateDisposables, in-flight validations are not cancelled (read)
- State/ContactSyncManager.swift:60-62: deinit doesn't dispose significantStateUpdateCompletedDisposable (read, harmless)
- State/ConferenceCallE2EContext.swift:98: second begin leaks the first 10 s timer (read)

### Pending / network / utils

- State/PendingMessageManager.swift:712-731: new-topic next runs without deliverOn(queue), reads manager state from the postbox queue (read)
- State/PendingMessageManager.swift:751-763: a moved topic message may be sent twice (read)
- Network/MultipartFetch.swift:888: two intervals in one aligned block request it twice, the first request is never cancelled (pinned by a test)
- Network/FetchedMediaResource.swift:420-421: failed revalidation never errors or completes (pinned by a test)
- Utils/TelegramMedia_FlatBuffers.swift:10,15,79,84: union guards can't fail, a record with a type but no value is read as garbage (crashed an early test)
- Network/MultipartFetch.swift:888,955: a CDN redirect can overwrite a running part, the old request is never cancelled (pinned by a test)
- CloudData/Sources/CloudData.swift: get never stores the context, so the 60 s throttle never applies (read)

### Payments / resources

- Payments/StarGifts.swift 2375,2449-2451: loadMore pushes state before storing its disposable; reload() from that push is lost and state stays loading (pinned by a test)
- Postbox/Sources/StorageBox/StorageBox.swift 776-818: all() never appends the last id group, cache usage skips one resource (pinned by a test)
- Giveaway receipt id never found (second author agrees): BotPaymentForm.swift 808-817, Stars.swift 1644-1653
- Network/MultipartFetch.swift:917-918 does nothing on a generic download error (second report, not pinned)

### Account

- Account/Account.swift:545: a server reply with securePasswordKdfAlgoSHA512 as new algorithm hits preconditionFailure (looks deliberate)
- TelegramEngineMessages.swift:2254 reportMusicListened casts MediaResourceReference to a protocol it doesn't conform to, so messages.reportMusicListen is never sent (pinned by a test)
- TelegramEngine/Messages/AudioFileTranscription.swift:166: the 120 s timeout is cancelled by the first value, so a pending transcription whose update never arrives never ends (pinned by a test)

### Found in the final review

- SyncCore/SyncCore_TelegramMediaImage.swift:25-50: TelegramMediaImageReference is never registered with declareEncodable, so decoding a stored one always throws (pinned by a test)
- SyncCore/SyncCore_TelegramMediaImage.swift ~445: one branch of representationForDisplayAtSize needs a height both above and below the target, so it never runs
- State/ChatHistoryPreloadManager.swift:550-574: two views with an equal preload hole share one entry, and releasing either stops the preload for both (pinned by a test)
- State/MessageMediaPreuploadManager.swift ~107: an upload prepared for a secret chat is reused for a cloud send of the same file. The upload fails, or a document edit is sent without its media (pinned by a test). Not checked whether the app reuses a file ID this way
- Network/MultipartUpload.swift:489: a leftover print runs for uploads from a custom source
- TelegramEngine/Peers/AddressNames.swift ~496: reordering a bot's usernames casts to TelegramChannel, so the bot's stored names never update (pinned by a test)
- TelegramEngine/Peers/AddressNames.swift:202-209: removing a theme's name stops the process
- TelegramEngine/Calls/GroupCalls.swift ~4853: the server's live chat limits never parse, because JSON numbers arrive as Double
- TelegramEngine/Peers/ChatListFiltering.swift:1910-1917: a new folder order is never stored when the server answers, because the handler runs after completion
- TelegramEngine/Stickers/SearchStickers.swift ~190-214: only the first recent sticker with a display text is considered, even when it does not match the emoji (read)

### Found by the crash tests

- SyncCore/SyncCore_TelegramMediaFile.swift:100-101: StickerPackReference.tonGifts is stored as 6, but 6 is read back as iconChannelStatusEmoji (7 is tonGifts), and storing that value again stops the process. The Codable encoder stops the process on tonGifts directly (127-128). Not checked whether the app stores such a value through these encoders (read)
- State/PendingMessageManager.swift ~1406: pending forwards are grouped by destination, not by source chat, so two queued forwards from different chats to one chat share a batch. A debug build stops there (pinned by a test); a release build would fail the whole batch (read). Not checked how often the app queues such a pair
- State/CallSessionManager.swift 1137,1269,1313: after a discarded call loses its last subscriber, its context is removed but contextIdByStableId keeps the id, so a late update for that call stops a debug build; release ignores it (pinned by a test). Not checked whether the server sends such updates

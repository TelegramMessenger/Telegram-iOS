# Branches for owner review

Reference commit `6493349cc16897e8e7dbd1287448898c7cd6be46`. Paths below are relative to TelegramCore/Sources. Keep these lines in raw coverage. Skip attempts to manufacture impossible states. Recheck when model definitions or platforms change.

| Source | Evidence | Disposition |
|---|---|---|
| ChatInputContent/ChatInputContentModel.swift 1230 | flatOffset clamps the target index after guarding against an empty array. The inclusive loop returns at that index for both participating and off-axis blocks, regardless of path depth. | Unreachable at this pin |
| ChatInputContent/ChatInputContentReplaceRange.swift 46 | Both calls to the private chatInputRebuilt helper (117 and 146) require chatInputFlatTextRuns to succeed for the same block. Only paragraphs, code and pull quotes pass that guard. | Unreachable at this pin |
| State/ChannelBoost.swift 149–150 | The RPC emits a nonoptional MyBoosts wrapped by Optional.init on success. The error path completes without a value. Neither path emits nil to the following mapToSignal. | Unreachable at this pin |
| State/ChannelBoost.swift 353–366 | The private updateCache method has no caller in its file. The context persists the first page through a separate code path. | Unreachable through the linked module |
| TelegramEngine/Calls/GroupCalls.swift 1187–1201 | The only reference to the private binaryInsertionIndex helper in its file is the declaration. | Unreachable through the linked module |
| TelegramEngine/Contacts/ContactManagement.swift 7–13 | The private md5 helper is never referenced in this file. | Unreachable through the linked module |
| TelegramEngine/Messages/EphemeralMessages.swift 61–105, 195–211 | The private enqueueEphemeralTextMessage function has no caller in its file. It alone references generateEphemeralOutgoingRandomId and makeEphemeralStoreMessage. The retry path uses preparedEphemeralMessageSend. | Unreachable through the linked module |
| Postbox/Sources/SqliteValueBox.swift 686 | Two full macOS runs and one isolated class run stopped at journal_mode=WAL while opening temporary stores for ThemeNetworkContracts. The test harness now waits for account manager storage and cache queues before removing the directory. | All 162 isolated classes passed afterward. Five additional processes each passed all seven theme tests. The underlying cause remains unconfirmed. Retain for review if it recurs. |
| TelegramEngine/Payments/Stars.swift 412 | Suggested posts with nonzero TON nanos retain them in storage. Conversion to an API amount asserts in debug and silently omits the fraction in the optimized reference. | Reproduced in the isolated suggested-post suite. Review before choosing candidate handling. |
| Network/FetchedMediaResource.swift 406–421 | A saved-music refresh after FILE_REFERENCE_EXPIRED timed out when the lookup RPC failed. MediaReferenceRevalidationContextImpl.genericItem registers an empty error callback and only notifies subscribers on success. | Review failure propagation. SavedMusicEdgesContracts checks direct lookup errors and the separate case where a successful lookup returns the wrong document. |
| PendingMessages/StandaloneUploadedMedia.swift, standaloneUploadedFile | A simulator run completed without a file result or error when the main upload and thumbnail used independently scheduled acknowledgments. An isolated rerun reproduced it even with the thumbnail acknowledgment first. The success test schedules the main response 100 ms after the thumbnail acknowledgment and checks both payloads and the resulting document. | Investigate competing completion orders. The cause of the original missing result is unconfirmed. |
| SyncCore/SyncCore_ReplyMessageAttribute.swift 26, 29 | A stored negative ephemeral reply ID triggered a checked integer conversion trap in the linked debug test. The decoder masks the upper half of the packed value before converting to Int32, so a negative ID exceeds Int32.max. The thread field uses the same conversion. Four isolated debug cases in `reply-record` reproduce negative IDs and overflowing namespaces for both fields. | Review the supported ID range before migration. The linked test uses zero to check rejection without terminating XCTest. No coverage exclusion. |
| SyncCore/SyncCore_CachedUserData.swift 1427, 1531 | In ContactNetworkContracts the offline account loses editable bot info after the seeded record goes through Postbox. The decoder uses dynamic dispatch for `ebi`. Successful bot edits send the expected RPCs but leave public fields unchanged. | Review decoder registration in other hosts. No test-only registration or coverage exclusion. |
| TelegramEngine/Peers/TogglePeerChatPinned.swift 39–40 | Postbox/Sources/PinnedItemId.swift defines only the peer case. The fallback requires a different case. | Unreachable at this pin |
| TelegramEngine/Peers/ChatListFiltering.swift 254–255 | addIncludePeer rejects membership in either list before calling addPeer. Its only two false returns check the same lists, with no intervening mutation. | Unreachable at this pin |
| SyncCore/SyncCore_AccountBackupDataAttribute.swift 212 | After a sealing failure the code falls back to a fresh JSONEncoder for AccountBackupData. The fixed data, integer and collection fields have no known throwing input. | No reproducer at this pin. Review before any exclusion. |
| TelegramEngine/Messages/SearchMessages.swift 108 | Foundation enumerates words with the substring included. The nil guard needs the callback to withhold that string. | No reproducer on the tested runtime |
| SyncCore/SyncCore_Localization.swift 43–45 | The input is a Swift String. The fallback requires conversion to UTF-8 to fail. | No failing input on this platform |
| SyncCore/SyncCore_SynchronizeableChatInputState.swift 69 and 103 | The standalone draft adapter cannot encode or decode a structured page. The linked simulator profile hits both lines using real Postbox. | Linked coverage only. Keep the extract gap visible |
| Utils/JSON.swift 50 | The input is already a Swift String and UTF-8 represents every Unicode scalar. | No failing conversion found on this platform |
| Utils/JSON.swift 193 | The bytes come directly from successful Foundation JSON serialization using UTF-8. | Requires invalid output from Foundation |
| Utils/JSON.swift 190 | Swift error return from the serializer. Non-finite test values instead cause NSInvalidArgumentException on this runtime. | Open platform-specific gap. Do not count as proven unreachable |
| Network/FetchV2.swift 43 | No supported aligned length satisfies the supplied range. This precondition terminates the process before a normal profile flush. | Reachable with invalid parameters. Checked by the isolated debug-traps fixture. The aborted process cannot flush its coverage.|

Debug assertions in Authorization, PeerReference, StateOperationQueue, outgoing attributes, global privacy and buffered fetch remain visible in debug profiles. Optimized fixtures verify their fallback behavior separately. The standalone runner also checks each trap in a separate process against its pinned declaration line. Other gaps discovered by linked coverage remain open until independently classified.

## Out-of-bounds read in incoming secret messages

SecretChats/SecretChatIncomingEncryptedOperation.swift, keyFingerprintFromBytes accepts any payload of at least 4 bytes and copies 8 bytes from it. A server payload of 4 to 7 bytes is read past its end. No test pins this because the result is undefined. The check should require 8 bytes.

## Missing simulator instrumentation

The simulator export contains 854 of 864 tracked Swift files. Keep all ten omissions visible when merging reports.

- ApiUtils/EncryptedMediaResource.swift, SyncCore/SyncCore_TelegramMediaResource.swift and TelegramEngine/Peers/OpaqueChatState.swift declare protocols.
- State/Sync/DifferenceOutcome.swift declares enum cases. TelegramEngine/Utils/TempBox.swift declares type aliases.
- MacOS/GroupReturnAndLeft.swift, TelegramEngine/Messages/FeedHistory.swift, TelegramEngine/Stickers/InlineStickers.swift and Utils/StringFormat.swift have no executable declarations in this configuration.
- TelegramEngine/Messages/AudioFileTranscription.swift is macOS-only. The linked macOS and replay suites check validation and server error mapping. Request, cancellation and update ordering remain separate obligations.

## Simulator diagnostics to review

In a supplemental debug run of the instrumented TelegramCoreTests bundle with TELEGRAM_CORE_BENCHMARK=1, testBenchmarkAccountReset passed. testBenchmarkFillCommit and testBenchmarkTooLongAnswer each terminated with SIGBUS in l_SyncCore_Index_newItems. The fill crash report identifies a stack guard and repeated frames during setUpChannel. SyncCore/Index/Store.lean lines 46–48 build the result recursively for fresh items. The benchmark setup loads batches of 5,000 records. The repository prescribes optimized TelegramCoreBenchmarks for these cases. Keep these debug crashes separate from the four unmodified reference configurations. No assertion, stack limit or production implementation was changed.

All three cases subsequently passed using TelegramCoreBenchmarks with Bazel -c opt, --features=swift.enable_testing and --@build_bazel_rules_swift//swift:per_module_swiftcopt=@@//submodules/TelegramCore:TelegramCore=-DDEBUG. Without the last flag, six references to the debug-only queueForTesting accessor prevented compilation of the shared test library. Keep the debug stack issue open.

The reference simulator logs also repeatedly report SQLite error 1 for missing table t19. These diagnostics occurred in the preexisting reference suites and also in the new offline account tests. The passing assertions do not rule out a storage issue. The logs alone do not identify the exact database or operation. Keep this open pending a separate storage investigation.

## Invitation cache

CachedPeerInvitationImporters in TelegramEngine/Peers/InvitationLinks.swift iterates the joinedViaFolderLink array length but reads both elements from datesArray. A nonzero date can change a false membership flag to true. A longer folder array could index beyond the dates. Keep this behavior under review before porting the codec.

## Cache enumeration

In Postbox/Sources/StorageBox/StorageBox.swift, all(completion:) emits a resource group when a different ID arrives. It does not flush the final group after scanning. The eviction fixture observed a missing retained ID with bulk enumeration. It uses get(ids:) for all seeded IDs and verifies file contents separately. No Postbox implementation was changed.

## Offline account observations

- TelegramEngine/Peers/InvitationLinks.swift only saves a persistent replacement for a group with existing CachedGroupData. The channel path creates its cache if missing. Tests verify both cases and the group return value independently.
- TelegramEngine/Peers/AddressNames.swift passes a nil slug with bit zero set when updating a theme. Keep this potential serialization trap out of the shared process pending an isolated test. Theme availability is covered.
- Sending 3 then 4 Stars to a story yields counts of 6 then 11 in the local story cache and 3 then 7 in the list. The offline fixture checks both stored copies. It does not establish a server-side charge or balance change.
- The legacy sticker cache returns IDs [42, 41, 42, 41] for two seeded files on both warm and recovered reads. The test records order and duplicates in the current implementation.
- The featured filter codec restores both isShared and hasSharedLinks as false even when the server supplies a shared filter with invite links. FolderNetworkContracts checks the persisted result.
- Authorization.swift reads login tokens from NSUbiquitousKeyValueStore.default and can write them back. Keep these paths out of the offline account fixtures until the store can be isolated from real credentials.
- The inline bot cache key includes raw JSON whose field order is unspecified. A second identical query missed the cache on both platforms. The fixture checks the actual stored value, then seeds that entry under all 24 equivalent key orders to exercise the read path deterministically. This does not guarantee an unseeded hit.

## Channel view polling

In SyncCore/Channels/Step.lean, State.onTimerFired drops a view timer that fires while the channel is waiting in `.retry`, because its token differs from the retry token. The channel keeps `viewTimer` set to the fired token. State.viewTimer only starts a timer when that field is empty, so view polling stays off after the retry succeeds until the last watcher leaves or the channel is excluded. The Rust test `step2_channel_view_timer_firing_during_retry_is_dropped_and_never_rearmed` pins the current behavior. Review it before the rewrite copies it.

## Secret chat sending

The Rust tests under `tests/linked/secret_out_*.rs` pin the current behavior in each case. No production code was changed.

- State/ManagedSecretChatOutgoingOperations.swift, addSecretChatOutgoingOperation converts an outgoing log index with canonicalIncomingOperationIndex before choosing the key whose use is counted.
- In the same file, the acceptEncryption step turns an RPC error into nil and activates the chat regardless of the result. It then reports layer support 46.
- In the same file, standalone message sending prepares thumbnail data and then passes an empty dictionary to boxedDecryptedMessage.
- SecretChats/UpdateSecretChat.swift, an unsafe remote key marks the chat state as terminated and returns without updating the peer or sending a discard request.
- SyncCore/SyncCore_SecretChatOutgoingOperation.swift, reportLayerSupport encodes the layer and the supported layer under the same key `l`. The second value replaces the first.
- SyncCore/SyncCore_SecretChatState.swift, equality ignores keyFingerprint.

## Wallet staking requests

In TelegramEngine/Wallet/WalletStaking.swift, saved withdrawal requests are stored as a CodableEntry with an array at the root. Reading them back returns an empty list. The Rust test `staking_cache_and_withdrawal_requests_are_kept_per_address` pins this. The missing last group in StorageBox.all, described under Cache enumeration, also makes the legacy cache report ignore the entry that sorts last.

## Secret chat receiving

The Rust tests under `tests/linked/secret_in_*.rs` pin the current behavior.

- SecretChats/SecretChatLayerNegotiation.swift, secretChatCommonSupportedLayer returns layer 144 for every layer it does not list, including lower ones such as 66.
- State/ProcessSecretChatIncomingDecryptedOperations.swift, a resend request that covers a missing outgoing entry skips all incoming processing for that pass.
- In the same file, the parsers for layers 73, 101 and 144 read the preview of an external document and then create the file without previews.

## Calls

The Rust tests under `tests/linked/calls_*.rs` pin the current behavior.

- State/CallSessionManager.swift, a conference invitation that becomes stopped is removed without calling ringingStatesUpdated. Subscribers keep showing the call.
- State/ConferenceCallE2EContext.swift, the requests that remove participants map success to true and pollBlocksAndRetry to false, and the result is read as shouldRetry. Successful removals are sent again and failed ones are forgotten.
- TelegramEngine/Calls/GroupCalls.swift, sending without a random ID generates one ID for the local message and another for the request, so the local message never receives the server ID.
- In the same file, the message limits from `stars_groupcall_message_limits` store a pin period of 0 for every nonzero value. The tests also show that the whole list is ignored for JSON numbers.

## Cloud drafts and poll votes

The Rust tests under `tests/linked/synch_*.rs` pin the exact request bytes sent now.

- State/ManagedSynchronizeChatInputStateOperations.swift and TelegramEngine/Messages/ClearCloudDrafts.swift set flag bit 0 for the reply of messages.saveDraft, but the scheme puts reply_to at bit 4. The reply, topic and monoforum peer are never sent, so a topic draft is saved as a draft of the whole chat.
- In the first file, the suggested post is built without the flag for its price, so the price is not sent.
- State/MessageCounterExecutors.swift sets a saved peer for poll votes in a monoforum thread, but messages.readPollVotes has no such field. The request covers the whole chat.

## Account and contacts

- Account/Account.swift, decryptedNotificationPayload checks for 8 bytes and then reads the first 24. A payload of 8 to 23 bytes with a matching key ID stops the process. Found by reading the source.
- TelegramEngine/Contacts/ImportContact.swift computes the flag for the contact note and then sends 0, so the note never reaches the server.
- State/SynchronizeSavedGifsOperation.swift, toggleGifSaved calls removeSavedSticker when a GIF is removed.

## Sending messages

- State/PendingMessageManager.swift, an album or a forward that is answered with FILE_REFERENCE_EXPIRED stops the process. The error matches both the prefix `FILE_REFERENCE_` and the suffix `_EXPIRED`, which share an underscore, so the range between them is inverted. No test pins it yet because the test process stops too. A single message that is not a forward handles the same answer.

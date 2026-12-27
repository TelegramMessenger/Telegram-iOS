# Branches for owner review

Reference commit `32c67f0439d687ab81fb288ec40ca7df5f9d5e8b`. Paths below are relative to TelegramCore/Sources. Keep these lines in raw coverage. Skip attempts to manufacture impossible states. Recheck when model definitions or platforms change.

| Source | Evidence | Disposition |
|---|---|---|
| TelegramEngine/Peers/TogglePeerChatPinned.swift 39–40 | Postbox/Sources/PinnedItemId.swift defines only the peer case. The fallback requires a different case. | Unreachable at this pin |
| TelegramEngine/Peers/ChatListFiltering.swift 254–255 | addIncludePeer rejects membership in either list before calling addPeer. Its only two false returns check the same lists, with no intervening mutation. | Unreachable at this pin |
| SyncCore/SyncCore_AccountBackupDataAttribute.swift 212 | After a sealing failure the code falls back to a fresh JSONEncoder for AccountBackupData. The fixed data, integer and collection fields have no known throwing input. | No reproducer at this pin. Review before any exclusion. |
| Utils/JSON.swift 50 | The input is already a Swift String and UTF-8 represents every Unicode scalar. | No failing conversion found on this platform |
| Utils/JSON.swift 193 | The bytes come directly from successful Foundation JSON serialization using UTF-8. | Requires invalid output from Foundation |
| Utils/JSON.swift 190 | Swift error return from the serializer. Non-finite test values instead cause NSInvalidArgumentException on this runtime. | Open platform-specific gap. Do not count as proven unreachable |
| Network/FetchV2.swift 43 | No supported aligned length satisfies the supplied range. This precondition terminates the process before a normal profile flush. | Reachable with invalid parameters. Checked by the isolated debug-traps fixture. The aborted process cannot flush its coverage.|

Debug assertions in Authorization, PeerReference, StateOperationQueue, outgoing attributes, global privacy and buffered fetch remain visible in debug profiles. Optimized fixtures verify their fallback behavior separately. The standalone runner also checks each trap in a separate process against its pinned declaration line. Other gaps discovered by linked coverage remain open until independently classified.

# Truth server: the missing features (owner: approved, 2026-11-03)

Owner, 2026-11-03, asked which of the truth server's gaps to build: "All of them". The gaps (handoff section 8): chat
folders, stories, stickers, pinned saved chats, monoforums, and drafts made on another device. This plan is the survey
and the decisions.

**The owner's answers (2026-11-03):** the plan "Approve as written (Recommended)"; decision 7, pinned saved chats: "Fix
the loop, both paths (Recommended)" (an approved old-path change); decision 9, a draft push dropped during the gap
wait: "Count it as a loss": Q5 (keeping pushes that land during the account's gap wait) becomes part of this work, and
such a draft is judged. Then, asked whether the server's `getDifference` re-delivers `updateDraftMessage`,
`updatePinnedDialogs` and read updates sent while the app waited out the gap: "Yes, difference carries them". So Q5 is
not a loss in the app (its difference after the wait gets them); the gap is the truth server's, whose differences skip
drafts and pinned orders (`T/TruthAnswers.swift:515-519`) and no channel or topic read. Decision 9 therefore makes the
world's differences carry every draft, pinned order and read made in the window they cover, and the oracle then judges
drafts and pinned orders made elsewhere as told by the difference that covers them (and reads as now, with those
added).

Paths are under `submodules/TelegramCore/`; `T/` is `Tests/StateSync/TruthServer/`, `S/` is `Sources/State/`.

## What exists today (survey)

- **Chat folders (dialog filters): nothing.** `TruthEvent.folder` is the archive (folder 1), not dialog filters. The app's
  `managedChatListFilters` (`Sources/TelegramEngine/Peers/ChatListFiltering.swift:1545`) asks `getDialogFilters`,
  writes `updateDialogFilter`/`updateDialogFiltersOrder`, and takes `updateDialogFilter(s)` pushes
  (`S/Sync/StateReplay+ChatList.swift:114-158`); the core path has the `.chatListFilters` outbox tag. The truth server
  answers none of these, and the session never starts that loop.
- **Stories: nothing.** World messages carry no media. The app fetches a story a message references (old path
  `SyncResolve.swift:554`, core path refs kind 2, `S/Core/SyncCoreRefs.swift:257-266`) and applies `updateStory`.
- **Stickers: nothing.** The installed-packs loop (`S/ManagedSynchronizeInstalledStickerPacksOperations.swift`) asks
  `getAllStickers`/`getEmojiStickers`/`getStickerSet`; custom emoji in messages are fetched as documents (old path
  `resolveUnknownEmojiFiles`, core refs kind 4). World messages carry no entities.
- **Pinned saved chats: partial.** Saved messages exist (`savedMessages` shape), but `getSavedDialogs` always answers
  nothing pinned, `getPinnedSavedDialogs` is unanswered, and **the app's loop throws the server's answer away**
  (`S/ManagedSynchronizePinnedChatsOperations.swift:327-388`: `let _ = dialogs`, the merge commented out): an order
  pinned elsewhere arrives only by push.
- **Monoforums: requests left hanging.** `getSavedDialogs`/`getSavedDialogsByID` with a parent peer answer nil, which
  holds the request silently (never reported `unanswered`, `T/TruthSession.swift:1061-1063`).
- **Drafts made elsewhere: pushed, never judged.** Dialogs always carry `draft: nil`; the app restores a draft from a
  dialog only when it is non-empty and newer, so a draft cleared elsewhere is never told by a dialog; pushes are not
  "told" (the open Q5: a push landing during the account's gap wait is dropped).

Every earlier feature was added off by default, behind a shape flag and a `TRUTH_*` switch, drawing from its own RNG
stream, so existing seeds stay as they were (M2b ledger :51, M6 ledger :864). Adding a bucket to the base roll would
shift every seed.

## Decisions (each with a recommendation)

1. **Reproducibility.** Each feature off by default, behind a `TruthShape` flag and a `TRUTH_*` switch, with its own
   XOR stream (new constants) for its steps and its initial world. *Recommended.* The gate adds one run with every
   feature on (core and old, small 1-300), beside today's runs, which stay as they are.
2. **Both paths.** Each feature runs on both targets: these subsystems are shared, so an old-path failure is a product
   bug of today's app. *Recommended:* any failure the oracle flags on either path stops the work for the owner with a
   recommendation (the standing rule), not excused.
3. **The Lean model diff.** The Lean model server (`SyncCore/Model/`) does not model these features. *Recommended:* leave
   them out of the model diff (`SyncModelShape` stays), and say so in its file; modelling them is its own milestone.
4. **Chat folders.** World: a list of filters (id, title, included, excluded and pinned chats), their order. Steps: an
   edit elsewhere (pushed `updateDialogFilter` / `updateDialogFilterOrder`, sometimes lost), a local edit through the
   app's own call (the outbox), a filter deleted elsewhere. Answers: `getDialogFilters`, `updateDialogFilter`,
   `updateDialogFiltersOrder`, `getSuggestedDialogFilters` (empty). The session starts `managedChatListFilters`.
   Oracle: at rest, the app's `ChatListFiltersState.filters` equals the world's, once the app was told (a
   `getDialogFilters` answer after the last change, or its push delivered); a local edit is a change the server must
   hold (the M6 outbox rule). *Recommended.*
5. **Stories.** World: per-peer stories (id, expiry), deleted or expired ones; some messages reference a story (media
   story, reply to story). Steps: post, delete, expire elsewhere (`updateStory` pushed, sometimes lost). Answers:
   `getStoriesByID`, `getPeerStories`, `getPeerMaxIDs` (on both the main and the download session). Oracle: A10
   extended (`compareReferences`): at rest a stored message's referenced story is stored, or known expired/deleted.
   *Recommended scope:* references and pushes; not the story list contexts (`getAllStories`, which are UI views).
6. **Stickers and custom emoji.** World: installed sticker and emoji sets with order and hash; messages with custom
   emoji entities and the documents. Steps: install, remove, reorder elsewhere (`updateStickerSets`,
   `updateStickerSetsOrder`, lost or not), a local reorder (outbox). Answers: `getAllStickers`, `getEmojiStickers`,
   `getMaskStickers` (empty), `getStickerSet`, `getCustomEmojiDocuments`. The session starts the installed-packs loop.
   Oracle: at rest the installed sets and order equal the world's once told; every custom emoji of a stored message
   has its document stored (A10 for kind 4). *Recommended.*
7. **Pinned saved chats: a product decision first.** The app ignores the server's pinned saved dialogs, so the world can
   only be told by push. Options: (a) fix the loop to apply the server's order (`ManagedSynchronizePinnedChatsOperations`,
   both paths, an old-path change, RED first), then judge it like the root list's pins (`wrongPinned` with
   `pinnedUntold`); (b) leave the app as it is and judge only orders delivered by push. *Recommended: (a)*: today a
   pin made on another device is lost whenever its push is.
8. **Monoforums.** World: a channel with the monoforum flag, its saved dialogs per user, messages in them. Answers:
   `getSavedDialogs(parentPeer)`, `getSavedDialogsByID(parentPeer)`, `markDialogUnread(parentPeer)`. Oracle: the
   thread index as `compareTopicLists` reads it for forums. Also: a request whose answer the world cannot give fails
   with a definite error instead of hanging silently, so a gap shows as a failure. *Recommended.*
9. **Drafts made elsewhere.** Told signal: a dialog carrying the draft with its date (`noteDelivered`, as reads), and a
   delivered `updateDraftMessage` push. Judge a non-empty draft told so; a draft cleared elsewhere only when its push
   was delivered. *Recommended*, with Q5 (a push dropped during the gap wait) judged as a loss only if the owner says
   so; until then such a draft is excused as untold.
10. **Order and size.** One feature at a time, in the order 8, 4, 6, 5, 9, 7 (cheapest and most core-relevant first;
    7 after the owner's answer), each with a truth run of its own (core and old, small 1-300, minutes) and the full
    gate at the end. Each feature's harness changes are tests; a product bug found stops the work for the owner.

## Cost

Roughly: monoforums and folders a day each, stickers/emoji and stories a day or two each, drafts half a day, pinned
saved chats half a day after the decision. Every truth run is minutes; the full gate is about 70 minutes, run once at
the end and after any product fix.

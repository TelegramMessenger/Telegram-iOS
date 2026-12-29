# Postbox in Rust

Postbox in Rust, moved part by part. Nothing in the app uses it yet. It is checked as a candidate of [`PostboxRust`](../PostboxRust).

| Crate | Contents |
|---|---|
| `sqlite` | Bindings to the SQLCipher in `submodules/sqlcipher`, and in `crypto` to the AES, HMAC, MD5 and random bytes of the library that SQLCipher uses, in `process` the start time of a process and the current user, in `volume` whether a folder is on a local disk and a thread's lowest priority. The only crate with `unsafe` |
| `codec` | How values, table keys and stored messages become bytes. It has its own [README](codec/README.md) |
| `core` | `value_box`: tables, ranges, full text search, transactions, opening with a key. `reencryption`: changing the key of a file, the owner's lock. `key_probe`: which key opens a file, without changing it. `postbox`: opening, transactions and watches. `schema_upgrades`: bringing a database of an older version up to date. `preferences`, `ordered_list`, `unordered_list`, `item_cache`, `collections`, `stories` and `operation_log`: the tables with these names and their views. `peers`, `peer_names` and `notification_settings`: peers, cached data, presences, contacts, their search and settings. `peer_views`: the views on them. `entry_table`: chat states, notices and the keychain. `history`: messages, with `message_index`, `message_ids`, `message_lists`, `media`, `text_index`, `recent_messages` (what was deleted or edited in the last five minutes) and `pending_actions` under it. `holes` and `history_holes`: the parts of a history that aren't loaded yet, and clearing a history. `complete_history`: up to which message a history is known to have no gaps, and which parts to mark as missing when messages are stored, changed or cleared. `history_pages`: reading a history in parts, scans, a random message, the media of all messages. `history_view`: an open chat, the messages around a place in it, kept up to date. `history_input` reads them, `history_entries` puts them in order and finds the missing parts next to them, `history_state` keeps them between commits. `interest_view`: the media right after the last read message and the missing part next to it, for loading them before the chat is opened. `time_attributes`: which message has to do something first, for example disappear. `message_tags`: messages by global and local tag. `tag_summaries`: how many messages have a tag, `tag_views`: the views on these counts. `read_states`: what is read and how much is unread, and the queue of changes for the server. `counters`: unread mentions, reactions and poll votes, `counter_conversion`: making them once from the tags that counted them before. `threads`: the topics of a chat, their order, pins and unread counts, `thread_views`: the lists of topics and of saved chats. `typing_drafts`: the text that somebody, for example a bot, is typing right now, and the views on it. `interface_states`: what the app keeps for an open chat or topic. `chat_list`: which chats are listed, in which group, their order, pins and holes, `chat_commit`: moving a chat when its messages, draft or group change, `chat_marks`: what changed since a request to the server started, `chat_queries`: search, counting the chats of a folder, the next unread chat, and the list as one message namespace sees it, `chat_views`: the views on one chat's place, on the last message of several chats and on the newest hole, `chat_list_view`: a page of the list, `chat_rows`: what one row shows, `chat_filter`: the chats of a folder, `chat_groups`: the preview of the archive, `additional_chats`: rows that the app adds to the list. `unread_counters`: the unread totals of a chat group by kind of chat and by message namespace, `unread_commit`: keeping them up to date and counting them anew, `unread_views`: the views on them. `rendered_message`: a message with its peers, media, stories and the messages it answers. `message_views`: the views on one message, several messages, an album and a local tag. `global_tag_view`: a page of the messages with a global tag. `newest_indexed`: the newest message of a chat or topic that brought a reply keyboard. `wanted_holes`: which missing parts of histories, the chat list and topic lists are on the screen, so that the app loads them. `media_cipher`: the encryption of downloaded files, their headers and the marks of a finished migration, `media_files`: reading, writing and converting such files, `media_map`: which parts of a file are downloaded. `media_contents`: which folders are encrypted with which key, and reading, copying, exporting and appending to a file of any folder. `media_leases`: decrypted copies for the parts of the system that need a plain file, deleted when nobody uses them. `media_leftovers`: deleting files that no key opens any more, and half written ones. `media_migration`: encrypting the files that were stored before. `media_usage`: how much space a file takes, and bringing the index in line with the folder. `media_volume`: what such a scan needs to know about the file system and the clock. `media_access`: stopping the writes to a file that is about to be deleted. `purge_journal`: which files are still to be deleted, kept over a crash. `temporary_files`: files under a name of the caller's choice until they are dropped. `media_index`: which messages a downloaded file belongs to and how much space each chat and kind of file takes. `media_cleanup`: removing files by age and by total size, in a thread of its own. `media_box`: storing, reading, copying and removing the downloaded files and their previews, with the two indexes and the cleanup. `media_purge`: deleting everything that belongs to a file, also after a crash. `representations`: making a preview once for everybody who waits for it, and showing it while it grows. `downloads`: loading a file once for everybody who waits for a part of it, and telling them what is there. `partial_file`: the unfinished file on the disk, plain or encrypted, with the map of its parts. `worker`: a thread that owns a value and does jobs on it in order |
| `probe` | The program that the suite runs |

There are no outside crates in `sqlite`, `codec` and `core`. `probe` uses `serde_json`, as the suite does.

## Checking

On Linux the build links OpenSSL's `libcrypto`, on macOS CommonCrypto.

```sh
cd submodules/PostboxRustCore && cargo build
cd ../PostboxRust
POSTBOX_BACKEND=candidate POSTBOX_CANDIDATE="$PWD/../PostboxRustCore/target/debug/postbox-probe" \
    cargo test --locked --test conformance
```

5,664 tests of the suite pass on Linux. A full run takes about five minutes, because two tests wait for a lock that long. For an operation it doesn't have the probe stops with "unsupported operation", and the test fails. In the parts that are done:

- all of `storage_matrix`, `list_matrix`, `preference_matrix`, `story_matrix`, `list_boundaries`, `lists`, `story_boundaries`, `stories`, `peer_matrix`, `peers`, `identity`, `message_matrix`, `message_boundaries`, `messages`, `groups`, `references`, `ops`, `queue_matrix`, `queue_boundaries`, `hole_matrix`, `hole_boundaries`, `unread_matrix`, `storage_review`, `queries`, `sqlnext`, `walnext`, `snapshotnext`, `durability`, `recovery`, `storegaps`, `storeaudit`, `database_checks`, `portable_wal` and the preference tests in `conformance.rs` pass;
- in `peeraudit`, `peergaps` and `states` the tests pass, except those that need imported contacts, compare objects of Swift or reach into its tables;
- all of `peer_boundaries`, `tags`, `tagextra` and `global` passes, in `tagaudit` and `taglast` the tests pass, except those that compare objects of Swift or reach into its tables, and except `taglast::custom_tag_summaries_…`, see below;
- all of `history`, `anchor`, `holdback`, `windows`, `drafts` and `watchers` passes, in `replay` all but the test that looks at entries of Swift that aren't rendered yet, in `viewgaps` all but `combined_histories_…`, see below;
- all of `holes`, `interestedge` and `spaces` passes, in `index` and `rulegaps` the tests that ask for the Swift rules alone, see below;
- in `phase2_history_misc_d` the tests pass, except ten, which look at objects of Swift or count the reads of one of its tables;
- in `phase2_index_counters_c` the tests pass, except 32 that read the decisions of the Lean rules or their bindings;
- all of `chatlast`, `chats`, `folders` and `pages` passes, in `badgegaps`, `chataudit`, `chatgaps`, `reindex` and `replaychats` the tests pass, except those that compare objects of Swift or reach into its tables;
- all of `upgrades`, `phase3_migrations`, `recovery_boundaries` and `early` passes;
- all of `open` and `openedge` passes;
- of `MediaBox` there are the files themselves, their contents for the rest of the app, their index, the cleanup, the operations on whole files, the previews, the downloads, encrypting older files and updating the index. `collectAllResourceUsage`, `collectOtherResourceUsage`, `removeOtherCachedResources` and `collectResourceCacheUsage` aren't here, because only tests call them, and those tests fail. All of `retention`, `reach_media`, `partial` and `fetch` passes, and in `cache`, `content`, `encryption`, `fileaudit`, `filegaps`, `files`, `leasenext`, `media`, `media_checks`, `mediaaudit`, `mediaextra`, `mediagaps`, `medialast`, `phase1_media`, `phase2_media_a`, `phase2_media_storage_b`, `phase3_storage_format`, `portable_media`, `protected` and `purge` the tests of these parts;
- all of `counters`, `convert`, `external`, `ranges`, `threads`, `timing` and `unread` passes;
- 11 in `phase1_storage` look at the text of Swift's log and at functions that only its adapter calls;
- `storage::value_box_key_comparison_and_binary_operations` is about `ValueBoxKey`.

The 555 tests of `codec` need its own program, see its README.

The objects of the tests are stored as Swift stores them, so with `POSTBOX_BACKEND=both` the two programs can take turns on one database. That needs a Mac. `cargo test -p postbox-probe` compares the bytes of the objects with ones that Swift wrote.

## Differences from Swift

- An open that fails returns an `OpenFailure`. Swift returns `nil` or stops the process, depending on the kind of client. What is deleted, and when, is the same.
- `begin` returns SQLite's error instead of stopping the process.
- The caller supplies the free space of the disk through `OpenObserver::available_space`. Without it the space check before a key change is skipped.
- `Key` has only what the tables here need. It isn't a replacement for `ValueBoxKey`.
- A failed `BEGIN` or `COMMIT` comes back as an `Error` from `transaction` and `open`. Swift stops the process.
- Encoded values are plain bytes. The app supplies what depends on their type through `Host`.
- Custom tags with a count in a whole chat (`getCustomTags` without a topic) include the tags of its topics, as in Swift after a commit. In Swift the ones changed in the current transaction are left out until it commits.
- `between` has an end that is included or not, as the caller says. Swift includes it in topics and custom tags and leaves it out in a whole chat.
- A typing draft goes away twenty seconds after its last change. Swift has a timer for it. Here the caller asks `next_expiration` when that is and then calls `expire_typing_drafts`.
- The missing parts of a history inside a `CombinedView` are reported as soon as the view opens. Swift reports them after the next commit that changes a history, or when another history opens. `viewgaps::combined_histories_…` expects the delay and fails. With only this changed in the test the rest of it passes.
- `MessageGroupView` notices an album when the message joins one after the view was opened, and new times and groups of its messages. In Swift the additional messages of an open chat do that, the same view on its own doesn't.
- An open chat has other views as `companions` for what Swift calls additional data. Swift reads a preference among them once, a `PreferencesView` here follows it.
- Swift has two sets of rules for the parts of a history that are missing, its own and a proved one in Lean, and a mode that compares them. Here there is one set. Most tests of `index` and `rulegaps` run each case in all three modes and expect the trace of the proved rules in two of them, so the probe has no answer for these. With the list of modes in the test cut to `swift` all these cases pass.
- A temporary or read-only client that finds another schema version gets `UnsupportedSchema`, Swift gives it an error without a reason. Every step of an upgrade is a transaction of its own, and there is no second kind of step that builds a new file: Swift has one such step, 21 to 22, and it only raises the version.
- In the step 22 to 23 the old message tables are dropped only if the new ones have as many rows. Swift doesn't check that every row was copied. A read state that ends too early is dropped in the step 17 to 18, Swift reads on past its end.
- Opening a copy is two calls: `copy_database` and then `open` on the copy. The caller chooses the folder and deletes it.
- After a change of the unread totals `UnreadCountsView` shows the preference of its `Total` entry as it is stored. The view in Swift keeps the old one if the preference changed in an earlier transaction that left the totals alone.
- A plain media file is copied byte by byte. Swift first asks the file system for a clone, which takes no time and space.
- An encrypted file that replaces another one is written next to it under a name that ends in `.mbtmp`, which `MediaBox` cleans up after a crash. For small files Swift leaves the name to Foundation.
- What `MediaBox` in Swift does either at once or in its queue is one function here. `later` runs it in the queue. The caller takes the permit first, so a file that is suspended before the job starts isn't written.
- `cachedResourceRepresentation` and `customResourceData` are one function, `representation`. A `Place` says where the result is kept. If the maker ends without a file, the observers are told that it is over. In Swift they get the unfinished file as a complete one, or nothing.
- `fetchedResource` and `fetchedResourceData` are one function, `download`, with a range or without. It says whether the part is there, so a failed or suspended request for a part isn't reported as a finished one.
- `download` doesn't record which message a file belongs to, the caller adds that to `index`. The size of the stored part is kept there without the caller.
- After a `Reset` the parts that had been there before the download started are asked for again. Swift forgets them, but doesn't ask for them.
- All observers of a file are told in the thread that writes it. Swift has a separate queue for the status.
- `MediaBoxPartialFile`, the older way to download that the app no longer uses, isn't here. The tests that open it directly fail: `content_partial_…`, `legacy_partial_file_…`, `legacy_initial_fetch_…` and three of `medialast`.
- `MediaBox` works without its indexes if they can't be opened.
- `MediaContents` is a value that the app keeps, Swift has one list of protected folders for the whole process. `copy` of a folder keeps the permissions of its files, but not their dates.
- A `MediaLease` is released when it is dropped, there is no separate call.
- A `TemporaryFile` is deleted when it is dropped. In Swift the caller gives it back with `dispose`.
- `encrypt_stored_files` looks whether a file is in use before it encrypts a copy, and again before it replaces the file. Swift looks only the second time, so at each start it encrypts for nothing what is open, or has a link outside of the folder. A file of an old key that somebody has suspended is left for later. Swift deletes it and lifts the suspension.
- `MediaMap::read` rejects a map with an empty or negative part. Swift never writes one, and a negative one stops its process.
- `MediaIndex::all_but_last` leaves out the last entry, as `StorageBox.all()` does in Swift. It looks like a mistake there, but two tests of the suite expect it. The cache screen reads this list, so it misses one file.
- `update_index` reads the folder in parts of 1,000 files. Swift means to do that too, but its `nextBatch` ignores the count and puts all files into one transaction. Files of `MediaBox` itself, whose names start with a dot, and empty files aren't added. An update that is dropped stops in its second half too.
- `space_used` of an unfinished file counts blocks of 512 bytes, as `stat` does. Swift multiplies them by `st_blksize`, so it gets eight times the size on a disk with blocks of 4 KB.
- Changes of the media index wait while its transactions aren't allowed, whoever makes them.
- `MediaCleanup` doesn't touch the index itself. It tells its observer which files it removed. Swift keeps the list of found files in a SQLite database in memory, here it is a sorted array, and the sizes of the folders aren't estimated first.
- A file that can't be deleted stays in the index. Swift removes it from the index anyway.
- Files that were used recently are marked in the same thread that cleans up, before the next scan starts. Swift does it in another queue.

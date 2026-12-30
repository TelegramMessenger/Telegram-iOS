use std::cell::RefCell;
use std::path::Path;
use std::rc::Rc;
use std::{env, fs, process};

use postbox_core::additional_chats::AdditionalChat;
use postbox_core::chat_list::{ChatInclusion, ROOT_GROUP};
use postbox_core::chat_list_view::{ChatListItem, ChatListRequest, ChatListView};
use postbox_core::collections::{CollectionId, Item, ItemIndex, SearchQuery};
use postbox_core::entry_table::MasterClientView;
use postbox_core::history_input::HistoryLocation;
use postbox_core::history_view::{HistoryAnchor, HistoryRequest, HistoryView};
use postbox_core::holes::HoleSpace;
use postbox_core::host::{AttributeInfo, CachedPeerData, Host, MediaInfo, Peer, PeerName, Transliteration};
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::key::Key;
use postbox_core::message::{flags, StoreMessage};
use postbox_core::message_actions::MessageEvents;
use postbox_core::message_views::MessageGroupView;
use postbox_core::operation_log::{LogEntryUpdate, MergedIndexUpdate, MergedLogView};
use postbox_core::peer_views::PeerView;
use postbox_core::postbox::{Error, Postbox, Tables, Transaction};
use postbox_core::preferences::PreferencesTable;
use postbox_core::read_states::ReadState;
use postbox_core::seed::Seed;
use postbox_core::stories::{StoryItem, StoryStatsView};
use postbox_core::tag_summaries::TagSummaryKey;
use postbox_core::threads::ThreadInfo;
use postbox_core::value_box::Options;
use postbox_core::view::{CombinedPart, CombinedView, View, ViewKey};

fn mute_key() -> Key {
    Key::from_i64(1)
}

struct TextOnly;

impl Host for TextOnly {
    fn counts_by_default(&self, preferences: &PreferencesTable, _peer: &[u8]) -> bool {
        preferences.get(&mute_key()).is_none()
    }

    fn collection_item_index_keys(&self, item: &[u8]) -> Vec<Vec<u8>> {
        vec![item.to_vec()]
    }

    fn tokens(&self, text: &str, _transliteration: Transliteration) -> Vec<Key> {
        text.split_whitespace().map(Key::from).collect()
    }

    fn peer(&self, _peer: &[u8]) -> Peer {
        Peer {
            id: PeerId { namespace: 0, id: 7 },
            name: PeerName::Title { title: String::new(), address_names: vec![] },
            associated: None,
            additional_associated: None,
            associated_overrides_identity: false,
            container: None,
            notification_settings: None,
            timeout: None,
        }
    }

    fn cached_peer_data(&self, _data: &[u8]) -> CachedPeerData {
        CachedPeerData::default()
    }

    fn counts_threads(&self, peer: &[u8], _associated: Option<&[u8]>) -> bool {
        peer == b"forum"
    }

    fn shows_as_regular_chat(&self, cached_data: &[u8]) -> bool {
        cached_data[0] == 1
    }

    fn counter_tags(&self, peer: &[u8], _is_contact: bool) -> i32 {
        i32::from(peer == b"forum")
    }

    fn notification_reset_timestamp(&self, _settings: &[u8]) -> Option<i32> {
        unreachable!()
    }

    fn attribute(&self, _attribute: &[u8]) -> AttributeInfo {
        unreachable!()
    }

    fn media(&self, _media: &[u8]) -> MediaInfo {
        unreachable!()
    }

    fn additional_chat(&self, _item: &[u8]) -> AdditionalChat {
        unreachable!()
    }
}

fn message(id: i32, text: &str) -> StoreMessage {
    let peer = PeerId { namespace: 0, id: 7 };
    let mut message = StoreMessage::new(MessageId { peer, namespace: 0, id }, 100 + id);
    message.data.text = text.to_owned();
    message
}

fn open_postbox(folder: &Path) -> Postbox {
    let options =
        Options { is_temporary: true, is_read_only: false, use_caches: true, remove_on_error: false, encryption: None };
    let seed = Seed { chat_namespaces: [0].into(), text_index_namespaces: [0].into(), ..Seed::default() };
    Postbox::open(folder.to_str().unwrap(), options, Rc::new(TextOnly), seed).ok().unwrap()
}

fn with_postbox(name: &str, check: impl FnOnce(&mut Postbox)) {
    let folder = env::temp_dir().join(format!("postbox-{name}-{}", process::id()));
    let mut postbox = open_postbox(&folder);
    check(&mut postbox);
    drop(postbox);
    fs::remove_dir_all(folder).unwrap();
}

#[test]
fn an_action_changes_new_messages_in_the_same_transaction() {
    with_postbox("actions", check_actions);
}

fn check_actions(postbox: &mut Postbox) {
    let peer = message(1, "").peer;
    let calls = Rc::new(RefCell::new(Vec::new()));
    let log = calls.clone();
    let action = postbox.on_messages(peer, MessageEvents::StoredOrUpdated, move |tx, messages| {
        log.borrow_mut().push(messages.iter().map(|message| message.data.text.clone()).collect::<Vec<_>>());
        for unseen in messages.iter().filter(|message| message.data.text == "unseen") {
            let id = unseen.index().unwrap().id;
            tx.update_message(id, |_| Some(message(id.id, "seen")));
        }
    });
    let texts = |postbox: &mut Postbox, id: i32| {
        postbox
            .transaction(|tx| {
                tx.add_messages(vec![message(id, "unseen"), message(id + 1, "plain")]);
                let text = |id| tx.message(message(id, "").index().unwrap().id).unwrap().text;
                [text(id), text(id + 1)]
            })
            .unwrap()
    };
    assert_eq!(texts(postbox, 1), ["seen", "plain"]);
    assert_eq!(calls.take(), [vec!["unseen", "plain"], vec!["seen"]]);
    postbox.unwatch(action);
    assert_eq!(texts(postbox, 3), ["unseen", "plain"]);
    assert!(calls.take().is_empty());
}

#[test]
fn reading_a_chat_reads_the_earlier_messages_of_its_other_namespaces() {
    with_postbox("reading", |postbox| {
        let [read, earlier, later] = [(0, 1, 100), (1, 1, 90), (1, 2, 110)].map(|(namespace, id, timestamp)| {
            let id = MessageId { namespace, ..message(id, "").index().unwrap().id };
            MessageIndex { id, timestamp }
        });
        let unread = |postbox: &mut Postbox| {
            let states = postbox.read(|tables| tables.history.read_states.get(read.id.peer)).unwrap().unwrap();
            states.values().map(|state| state.count).collect::<Vec<_>>()
        };
        postbox
            .transaction(|tx| {
                let incoming = |index: MessageIndex| {
                    let mut message = StoreMessage::new(index.id, index.timestamp);
                    message.data.flags = flags::INCOMING;
                    message
                };
                tx.add_messages([read, earlier, later].map(incoming).into());
                let states = [(0, ReadState::ids(0, 0, 1, 1, false)), (1, ReadState::ids(0, 0, 2, 2, false))];
                tx.reset_read_states(&[(read.id.peer, states.into())].into());
            })
            .unwrap();
        assert_eq!(unread(postbox), [1, 2]);
        postbox.transaction(|tx| tx.read_interactively(read)).unwrap();
        assert_eq!(unread(postbox), [0, 1]);
    });
}

#[test]
fn a_chat_is_read_up_to_its_highest_id_after_an_import() {
    with_postbox("imported", |postbox| {
        let peer = message(1, "").peer;
        let incoming = |id: i32| {
            let id = MessageId { peer, namespace: 0, id };
            let mut message = StoreMessage::new(id, if id.id <= 10 { 1000 + id.id } else { 100 + id.id });
            message.data.flags = flags::INCOMING;
            message
        };
        postbox
            .transaction(|tx| {
                tx.reset_read_states(&[(peer, [(0, ReadState::ids(0, 0, 0, 0, false))].into())].into());
                tx.add_messages((1..=20).map(incoming).collect());
            })
            .unwrap();
        let unread = |tables: &Tables| tables.history.read_states.get(peer).unwrap()[&0].count;
        assert_eq!(postbox.read(unread).unwrap(), 20);
        let top = postbox.read(|tables| tables.history.top_by_id(peer)).unwrap().unwrap();
        assert_eq!((top.id.id, top.timestamp), (20, 120));
        postbox.transaction(|tx| tx.read_interactively(top)).unwrap();
        assert_eq!(postbox.read(unread).unwrap(), 0);
    });
}

#[test]
fn a_forum_that_becomes_a_regular_chat_counts_its_messages() {
    let updates: [(&[[u8; 2]], _); 3] =
        [(&[[1, 0]], (40, 1)), (&[[1, 0], [1, 5]], (40, 1)), (&[[1, 0], [0, 5]], (1, 1))];
    for (updates, expected) in updates {
        with_postbox("regular", |postbox| {
            let peer = message(1, "").peer;
            postbox
                .transaction(|tx| {
                    tx.update_peer(peer, |_| Some(b"forum".to_vec()));
                    tx.set_chat_inclusion(
                        peer,
                        ChatInclusion::Included { group: ROOT_GROUP, pin: None, minimum: None },
                    );
                    let mut message = message(1, "");
                    message.data.flags = flags::INCOMING;
                    message.data.thread = Some(1);
                    tx.add_messages(vec![message]);
                    tx.set_thread_info(
                        peer,
                        1,
                        Some(ThreadInfo { data: vec![1], unread: 40, ..ThreadInfo::default() }),
                    );
                    tx.reset_read_states(&[(peer, [(0, ReadState::ids(0, 0, 1, 40, false))].into())].into());
                })
                .unwrap();
            let total = |tables: &Tables| {
                let totals = tables.unread.totals(ROOT_GROUP);
                (totals.all[&1].messages, totals.all[&1].chats)
            };
            assert_eq!(postbox.read(total).unwrap(), (1, 1));
            let update = |tx: &mut Transaction| {
                updates.iter().for_each(|data| tx.update_cached_peer_data(peer, |_| Some(data.to_vec())));
            };
            postbox.transaction(update).unwrap();
            assert_eq!(postbox.read(total).unwrap(), expected, "{updates:?}");
        });
    }
}

#[test]
fn a_regular_chat_does_not_show_the_topic_of_its_last_message() {
    with_postbox("topics", |postbox| {
        let peer = message(1, "").peer;
        postbox
            .transaction(|tx| {
                let mut message = message(1, "in a topic");
                message.data.thread = Some(5);
                tx.set_thread_info(peer, 5, Some(ThreadInfo { data: vec![9], ..ThreadInfo::default() }));
                tx.add_messages(vec![message]);
                tx.set_chat_inclusion(peer, ChatInclusion::Included { group: ROOT_GROUP, pin: None, minimum: None });
            })
            .unwrap();
        let view = postbox.read(|tables| ChatListView::new(tables, ChatListRequest::top(ROOT_GROUP, 5))).unwrap();
        let [ChatListItem::Chat(row)] = view.items()[..] else { panic!("one chat") };
        assert_eq!(row.messages[0].stored.text, "in a topic");
        assert_eq!(row.top_thread, None);
        assert_eq!(row.messages[0].thread_info, Some(vec![9]));
        postbox.transaction(|tx| tx.set_thread_info(peer, 5, None)).unwrap();
        let last = postbox.read(|tables| tables.message(row.messages[0].id())).unwrap();
        assert_eq!(last.unwrap().thread_info, None);
    });
}

#[test]
fn an_own_message_that_was_scheduled_becomes_read() {
    with_postbox("scheduled", |postbox| {
        let peer = message(1, "").peer;
        let with_flags = |id, flags| {
            let mut message = message(id, "");
            message.data.flags = flags;
            message
        };
        let scheduled = flags::WAS_SCHEDULED | flags::COUNTED_AS_INCOMING;
        postbox
            .transaction(|tx| {
                tx.add_messages(vec![
                    with_flags(1, 0),
                    with_flags(2, scheduled),
                    with_flags(3, scheduled),
                    with_flags(4, flags::INCOMING),
                ]);
                tx.reset_read_states(&[(peer, [(0, ReadState::ids(4, 2, 4, 0, false))].into())].into());
            })
            .unwrap();
        let location = HistoryLocation::Chat { peer, thread: None };
        let request = HistoryRequest::new(location, HistoryAnchor::Latest, 10);
        let snapshot = postbox.read(|tables| HistoryView::new(tables, request).snapshot()).unwrap();
        let read: Vec<_> = snapshot.entries.iter().map(|entry| entry.is_read).collect();
        assert_eq!(read, [true, true, false, false]);
    });
}

#[test]
fn a_message_with_a_new_time_is_still_found() {
    with_postbox("retimed", |postbox| {
        for (id, flags) in [(1, 0), (2, flags::INCOMING)] {
            let mut stored = message(id, "hello");
            stored.data.flags = flags;
            let index = stored.index().unwrap();
            let later = StoreMessage { timestamp: 500 + id, ..stored.clone() };
            let found = |postbox: &mut Postbox| {
                postbox.transaction(|tx| tx.search_messages(Some(index.id.peer), "hello", None).len()).unwrap()
            };
            postbox.transaction(|tx| tx.add_messages(vec![stored]).len()).unwrap();
            assert_eq!(found(postbox), 1);
            postbox.transaction(|tx| tx.update_message(index.id, |_| Some(later))).unwrap();
            assert_eq!(found(postbox), 1);
            postbox.transaction(|tx| tx.delete_messages(&[index.id], |_| ())).unwrap();
            assert_eq!(found(postbox), 0);
        }
    });
}

#[test]
fn muting_all_chats_reaches_the_open_chat_list() {
    with_postbox("muted", |postbox| {
        let peer = message(1, "").peer;
        postbox
            .transaction(|tx| {
                tx.update_peer(peer, |_| Some(vec![]));
                tx.add_messages(vec![message(1, "")]);
                tx.set_chat_inclusion(peer, ChatInclusion::Included { group: ROOT_GROUP, pin: None, minimum: None });
            })
            .unwrap();
        let told = Rc::new(RefCell::new(Vec::new()));
        let log = told.clone();
        let request = ChatListRequest::top(ROOT_GROUP, 5);
        let watch = postbox
            .watch(
                |tables| ChatListView::new(tables, request),
                move |view| {
                    let [ChatListItem::Chat(row)] = view.items()[..] else { panic!("one chat") };
                    log.borrow_mut().push(row.is_silenced);
                },
            )
            .unwrap();
        postbox
            .transaction(|tx| {
                tx.set_preferences_entry(mute_key(), Some(vec![]));
                tx.note_global_notification_change();
            })
            .unwrap();
        assert_eq!(told.take(), [false, true]);
        postbox.transaction(|tx| tx.note_global_notification_change()).unwrap();
        assert!(told.take().is_empty());
        postbox.unwatch(watch);
    });
}

#[cfg(unix)]
#[test]
fn nothing_of_a_failed_commit_stays_after_a_commit_of_another_process() {
    let limited = "trap '' XFSZ; ulimit -f 1000; exec \"$0\" --exact --ignored a_large_transaction_fails";
    let status = process::Command::new("sh").args(["-c", limited]).arg(env::current_exe().unwrap()).status();
    assert!(status.unwrap().success());
}

#[test]
#[ignore = "needs a limit on the size of files"]
fn a_large_transaction_fails() {
    let folder = env::temp_dir().join(format!("postbox-limited-{}", process::id()));
    let open = || open_postbox(&folder);
    let (mut app, mut extension) = (open(), open());
    let [large, small] = [2, 3].map(Key::from_i64);
    let store = |postbox: &mut Postbox, key: &Key, size: usize| {
        postbox.transaction(|tx| tx.set_preferences_entry(key.clone(), Some(vec![0; size])))
    };
    let sizes = |postbox: &mut Postbox| {
        let size = |tables: &Tables, key| tables.preferences.get(key).map(|value| value.len());
        postbox.read(|tables| [size(tables, &large), size(tables, &small)]).unwrap()
    };
    store(&mut app, &large, 1).unwrap();
    assert_eq!(sizes(&mut app), [Some(1), None]);
    assert!(matches!(store(&mut app, &large, 2_000_000), Err(Error::Commit(_))));
    store(&mut extension, &small, 1).unwrap();
    assert_eq!(sizes(&mut app), [Some(1), Some(1)]);
    drop((app, extension));
    fs::remove_dir_all(folder).unwrap();
}

#[test]
fn a_master_client_hears_that_another_process_took_over() {
    let folder = env::temp_dir().join(format!("postbox-master-{}", process::id()));
    let (mut first, mut second) = (open_postbox(&folder), open_postbox(&folder));
    let told = Rc::new(RefCell::new(Vec::new()));
    let log = told.clone();
    first.watch(MasterClientView::new, move |view| log.borrow_mut().push(view.id())).unwrap();
    first.transaction(|tx| tx.become_master_client(1)).unwrap();
    first.transaction(|tx| tx.become_master_client(1)).unwrap();
    second.transaction(|tx| tx.become_master_client(2)).unwrap();
    first.read(|_| ()).unwrap();
    assert_eq!(told.take(), [0, 1, 2]);
    drop((first, second));
    fs::remove_dir_all(folder).unwrap();
}

#[test]
fn deleted_messages_are_named_once() {
    with_postbox("deleted", |postbox| {
        let [first, second] = [1, 2].map(|id| message(id, "").index().unwrap().id);
        postbox.transaction(|tx| tx.add_messages(vec![message(1, ""), message(2, "")]).len()).unwrap();
        let told = Rc::new(RefCell::new(Vec::new()));
        let log = told.clone();
        let keys = [ViewKey::DeletedMessages(first.peer), ViewKey::Messages([first, second].into())];
        let watch = postbox
            .watch(
                |tables| CombinedView::new(tables, &keys),
                move |view| {
                    let CombinedPart::DeletedMessages(deleted) = &view.parts()[0] else { panic!("another view") };
                    log.borrow_mut().push(deleted.ids().to_vec());
                },
            )
            .unwrap();
        postbox.transaction(|tx| tx.delete_messages(&[first], |_| ())).unwrap();
        postbox.transaction(|tx| tx.update_message(second, |_| Some(message(2, "new")))).unwrap();
        assert_eq!(told.take(), [vec![], vec![first], vec![]]);
        postbox.unwatch(watch);
    });
}

type Window = (Vec<i32>, Option<i32>, Option<i32>);

fn window(view: &HistoryView) -> Window {
    let view = view.snapshot();
    let number = |index: MessageIndex| index.id.id;
    let shown = view.entries.iter().map(|entry| number(entry.index())).collect();
    (shown, view.earlier.map(number), view.later.map(number))
}

fn chat_request(anchor: HistoryAnchor, limit: usize) -> HistoryRequest {
    let location = HistoryLocation::Chat { peer: PeerId { namespace: 0, id: 7 }, thread: None };
    HistoryRequest::new(location, anchor, limit)
}

fn album_request(anchor: HistoryAnchor, limit: usize) -> HistoryRequest {
    let mut request = chat_request(anchor, limit);
    request.space = HoleSpace::Tag(1);
    request.completes_groups = true;
    request
}

fn at(id: i32) -> HistoryAnchor {
    HistoryAnchor::Index(message(id, "").index().unwrap())
}

fn shown_after<V: View + 'static, T: std::fmt::Debug + PartialEq + 'static>(
    postbox: &mut Postbox,
    open: impl Fn(&Tables) -> V,
    show: fn(&V) -> T,
    change: impl FnOnce(&mut Transaction),
) -> T {
    let shown = Rc::new(RefCell::new(None));
    let log = shown.clone();
    let watch = postbox.watch(&open, move |view| *log.borrow_mut() = Some(show(view))).unwrap();
    postbox.transaction(change).unwrap();
    postbox.unwatch(watch);
    let new = postbox.read(|tables| show(&open(tables))).unwrap();
    assert_eq!(shown.take().as_ref(), Some(&new));
    new
}

fn window_after(postbox: &mut Postbox, request: HistoryRequest, change: impl FnOnce(&mut Transaction)) -> Window {
    shown_after(postbox, |tables| HistoryView::new(tables, request.clone()), window, change)
}

fn add_tagged(postbox: &mut Postbox, ids: std::ops::RangeInclusive<i32>, albums: impl Fn(i32) -> Option<i64>) {
    let tagged = |id| {
        let mut message = message(id, "");
        message.data.tags = 1;
        message.data.grouping_key = albums(id);
        message
    };
    postbox.transaction(|tx| tx.add_messages(ids.map(tagged).collect()).len()).unwrap();
}

fn ids(range: std::ops::RangeInclusive<i32>) -> Vec<MessageId> {
    range.map(|id| message(id, "").index().unwrap().id).collect()
}

#[test]
fn a_commit_that_deletes_and_adds_leaves_no_gap_in_an_open_chat() {
    with_postbox("gap", |postbox| {
        add_tagged(postbox, 1..=20, |_| None);
        let shown = window_after(postbox, chat_request(at(5), 6), |tx| {
            tx.delete_messages(&ids(6..=7), |_| ());
            tx.add_messages(vec![message(21, "")]);
        });
        assert_eq!(shown, (vec![1, 2, 3, 4, 5, 8, 9, 10, 11, 12, 13], None, Some(14)));
    });
}

#[test]
fn a_view_with_whole_albums_still_knows_of_earlier_messages_after_a_deletion() {
    with_postbox("albums", |postbox| {
        add_tagged(postbox, 1..=20, |_| None);
        let request = album_request(HistoryAnchor::Latest, 4);
        let shown = window_after(postbox, request, |tx| tx.delete_messages(&ids(17..=19), |_| ()));
        assert_eq!(shown, (vec![14, 15, 16, 20], Some(13), None));
    });
}

#[test]
fn both_halves_of_an_open_album_show_it_whole_again() {
    with_postbox("rejoined", |postbox| {
        add_tagged(postbox, 1..=3, |id| (id != 2).then_some(5));
        let show = |view: &MessageGroupView| view.messages().iter().map(|message| message.id().id).collect::<Vec<_>>();
        for (id, separator) in [(1, 2), (3, 2)] {
            let open = move |tables: &Tables| MessageGroupView::new(tables, ids(id..=id)[0]);
            let shown = shown_after(postbox, open, show, |tx| tx.delete_messages(&ids(separator..=separator), |_| ()));
            assert_eq!(shown, [1, 3]);
            let shown = shown_after(postbox, open, show, |tx| {
                tx.add_messages(vec![message(separator, "")]);
            });
            assert_eq!(shown, [id]);
        }
    });
}

#[test]
fn the_tags_of_a_topic_leave_out_the_topic_before_it() {
    with_postbox("topic-tags", |postbox| {
        let key = |thread, tag: Option<u8>| TagSummaryKey {
            peer: PeerId { namespace: 0, id: 7 },
            namespace: 0,
            tag: 0,
            thread: Some(thread),
            custom_tag: tag.map(|tag| vec![tag]),
        };
        let keys = [key(255, Some(1)), key(256, None), key(256, Some(2))];
        postbox
            .transaction(|tx| {
                for key in &keys {
                    tx.replace_tag_summary(key, 1, 10);
                    tx.invalidate_tag_summary(key);
                }
                tx.confirm_custom_tag_summaries(&key(256, None));
            })
            .unwrap();
        postbox
            .read(|tables| {
                let summaries = &tables.history.summaries;
                let tags = [255, 256, 257].map(|thread| summaries.custom_tags(&key(thread, None)));
                assert_eq!(tags, [vec![vec![1]], vec![vec![2]], vec![]]);
                let pending = keys.each_ref().map(|key| summaries.invalidated(key).is_some());
                assert_eq!(pending, [true, false, false]);
            })
            .unwrap();
    });
}

#[test]
fn open_views_follow_new_stories() {
    with_postbox("stories", |postbox| {
        let peer = PeerId { namespace: 0, id: 7 };
        let show = |view: &StoryStatsView| view.stats().values().map(|stats| stats.total).sum::<usize>();
        let open = |tables: &Tables| StoryStatsView::new(&tables.stories, [peer].into());
        let story =
            StoryItem { id: 1, value: vec![1], expiration: None, is_close_friends: false, is_live_stream: false };
        assert_eq!(shown_after(postbox, open, show, |tx| tx.set_inexact_top_story(peer, 1, false)), 1);
        assert_eq!(shown_after(postbox, open, show, |tx| tx.clear_inexact_top_story(peer)), 0);
        assert_eq!(shown_after(postbox, open, show, |tx| tx.replace_story_items(peer, &[story.clone(), story])), 1);
        let show = |view: &PeerView| view.story_stats.map(|stats| stats.total);
        let open = |tables: &Tables| PeerView::new(tables, peer);
        assert_eq!(shown_after(postbox, open, show, |tx| tx.replace_story_items(peer, &[])), None);
    });
}

#[test]
fn an_open_log_shows_what_a_new_one_shows() {
    with_postbox("log", |postbox| {
        let [first, second] = [1, 2].map(|id| PeerId { namespace: 0, id });
        let show = |view: &MergedLogView| {
            view.entries().iter().map(|entry| (entry.peer.id, entry.contents.clone())).collect::<Vec<_>>()
        };
        let open = |tables: &Tables| MergedLogView::new(&tables.operation_log, 5, None, 2);
        postbox
            .transaction(|tx| {
                for (peer, contents) in [(first, 0), (second, 1), (first, 2)] {
                    tx.add_log_entry(peer, 5, None, true, vec![contents]);
                }
            })
            .unwrap();
        let shown = shown_after(postbox, open, show, |tx| {
            tx.update_log_entry(second, 5, 0, |_| LogEntryUpdate {
                merged_index: MergedIndexUpdate::Keep,
                contents: Some(vec![9]),
            });
        });
        assert_eq!(shown, [(1, vec![0]), (2, vec![9])]);
        let shown = shown_after(postbox, open, show, |tx| {
            tx.remove_log_entry(first, 5, 0);
            tx.add_log_entry(first, 5, None, true, vec![3]);
        });
        assert_eq!(shown, [(2, vec![9]), (1, vec![2])]);
    });
}

#[test]
fn a_search_finds_words_by_their_beginning() {
    with_postbox("words", |postbox| {
        let words = |list: &[&str]| {
            let item = |(id, word): (i32, &&str)| Item {
                index: ItemIndex { index: id, id: i64::from(id) },
                object: word.as_bytes().to_vec(),
            };
            let items = (0..).zip(list).map(item).collect::<Vec<_>>();
            [(CollectionId { namespace: 0, id: 1 }, vec![1], items)]
        };
        let search = |tables: &Tables, query: SearchQuery| {
            tables.collections.search(0, &query).into_iter().map(|item| item.object).collect::<Vec<_>>()
        };
        let one = |word: &str| SearchQuery::Matching(vec![word.into()]);
        postbox
            .transaction(|tx| {
                tx.replace_collections(0, &words(&["cat", "cbz"]));
                assert_eq!(search(tx.tables(), one("ca")), [b"cat"]);
            })
            .unwrap();
        postbox
            .read(|tables| {
                assert!(search(tables, one("cc")).is_empty());
                assert_eq!(search(tables, SearchQuery::Any(["cow", "cat"].map(Key::from).into())), [b"cat"]);
            })
            .unwrap();
        postbox
            .transaction(|tx| {
                tx.replace_collections(0, &words(&["cat", "cbz", "ca"]));
                assert_eq!(search(tx.tables(), one("ca")), [&b"cat"[..], b"ca"]);
                assert_eq!(search(tx.tables(), SearchQuery::Exact("ca".into())), [b"ca"]);
            })
            .unwrap();
    });
}

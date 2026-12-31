use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use postbox_core::chat_list::{ChatInclusion, ROOT_GROUP};
use postbox_core::complete_history::CompleteHistory;
use postbox_core::counters::CounterKey;
use postbox_core::holes::{HolePlace, HoleSpace};
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::item_cache::CacheEntryId;
use postbox_core::key::Key;
use postbox_core::message::{flags, StoreMessage};
use postbox_core::metadata::{MediaEncryptionKey, MetadataTable};
use postbox_core::ordered_list::OrderedEntry;
use postbox_core::postbox::{Postbox, Transaction};
use postbox_core::read_states::ReadState;
use postbox_core::seed::Seed;
use postbox_core::stories::{PeerStoryState, StoryGroup, StoryItem, StoryStateKey};
use postbox_core::threads::ThreadInfo;
use postbox_core::unordered_list::UnorderedEntry;
use postbox_core::value_box::{Options, ValueBox};
use postbox_sqlite::{Connection, Statement};
use serde_json::{json, Value};

use crate::fixtures::{cached_data, seed, text_message};
use crate::objects::{ACCOUNT_STATE, LEAF, LIST_REVISION, MUTED_SETTINGS, PEER, PENDING_READ};
use crate::{hex, main_options, Fixtures};

const FAILED: &str = "the database is read";
const FULL_TEXT_TABLES: &str = "__meta_fulltext_tables";
const MESSAGE_TAG: u32 = 4;
const GLOBAL_TAG: u32 = 2;
const MENTION: i32 = 1;
const REACTION: i32 = 2;

type Fill = fn(&mut Transaction);

pub struct Format {
    fill: Fill,
    then: Option<Fill>,
    seed: fn() -> Seed,
    tables: &'static [&'static str],
}

fn format(fill: Fill, tables: &'static [&'static str]) -> Format {
    Format { fill, then: None, seed, tables }
}

pub fn of(name: &str) -> Option<Format> {
    Some(match name {
        "tables_metadata_and_prefs" => format(account, &["t0", "t35"]),
        "tables_peers" => format(peers, &["t2", "t18", "t19"]),
        "tables_message_history" => format(message, &["t7", "t4", "t10", "ft41", FULL_TEXT_TABLES]),
        "tables_holes_and_anchor" => Format { seed: tracked, ..format(holes, &["t56", "t89"]) },
        "tables_tags_and_threads" => format(thread, &["t12", "t39", "t62", "t72", "t73"]),
        "tables_readstate_and_counters" => format(read_states, &["t14", "t86", "t87", "t88"]),
        "tables_chatlist" => Format { then: Some(hide_chat), ..format(chats, &["t9", "t8"]) },
        "tables_caches_and_lists" => format(lists, &["t25", "t38", "t37", "t42"]),
        "tables_pending_and_oplog" => format(pending, &["t46", "t45", "t31", "t29", "t30"]),
        "tables_stories" => format(stories, &["t69", "t80", "t65", "t79"]),
        _ => return None,
    })
}

impl Format {
    pub fn run(self, folder: &str) -> Vec<Value> {
        let options = Options { use_caches: false, encryption: None, ..main_options(true) };
        let mut postbox =
            Postbox::open(folder, options, Rc::<Fixtures>::default(), (self.seed)()).expect("the database opens");
        postbox.prepare(true, 0).expect("prepare");
        for fill in [Some(self.fill), self.then].into_iter().flatten() {
            postbox.transaction(fill).expect("transaction");
        }
        let mut output = vec![dump(&format!("{folder}/db"), self.tables)];
        if self.tables.contains(&"t0") {
            output.push(metadata(&format!("{folder}/metadata")));
        }
        output
    }
}

fn number(statement: &Statement) -> Value {
    json!([statement.column_i64(0)])
}

fn texts(statement: &Statement) -> Value {
    json!([0, 1, 2, 3].map(|column| statement.column_text(column)))
}

fn number_and_bytes(statement: &Statement) -> Value {
    json!([statement.column_i64(0), hex(statement.column_blob(1))])
}

fn bytes_and_bytes(statement: &Statement) -> Value {
    json!([0, 1].map(|column| hex(statement.column_blob(column))))
}

pub fn dump(folder: &str, tables: &[&str]) -> Value {
    let connection = Connection::open(&format!("{folder}/db_sqlite"), true).expect("the database opens");
    let table = |name: &&str| {
        let mut schema = connection.prepare("SELECT sql FROM sqlite_master WHERE name = ?").expect(FAILED);
        schema.bind_text(1, name);
        assert!(schema.step().expect(FAILED), "{name} exists");
        let sql = schema.column_text(0).expect(FAILED);
        let (columns, order, row): (_, _, fn(&Statement) -> Value) = if *name == FULL_TEXT_TABLES {
            ("name", "name", number)
        } else if name.starts_with("ft") {
            ("collectionId, itemId, contents, tags", "itemId", texts)
        } else if sql.contains("key INTEGER") {
            ("key, value", "key", number_and_bytes)
        } else {
            ("key, value", "key", bytes_and_bytes)
        };
        let query = format!("SELECT {columns} FROM {name} ORDER BY {order}");
        let mut statement = connection.prepare(&query).expect(FAILED);
        let mut rows = Vec::new();
        while statement.step().expect(FAILED) {
            rows.push(row(&statement));
        }
        ((*name).to_owned(), json!({"sql": sql, "rows": rows}))
    };
    Value::Object(tables.iter().map(table).collect())
}

fn metadata(folder: &str) -> Value {
    let options = Options { use_caches: false, encryption: None, ..main_options(true) };
    let store = Rc::new(ValueBox::open(folder, options).expect("the store opens"));
    let table = MetadataTable::new(store.clone(), 0);
    let key: Vec<_> = (0..32).collect();
    store.begin().expect("begin");
    table.set_user_version(25);
    table.set_master_client_id(987_654_321);
    table.set_remote_contact_count(12);
    table.set_message_counters_converted(true);
    table.set_media_encryption_key(&MediaEncryptionKey::new(0x0102_0304, &key).expect("key"));
    table.set_state(&ACCOUNT_STATE.object(&json!(77)));
    store.commit().expect("commit");
    dump(folder, &["t0"])
}

fn tracked() -> Seed {
    Seed {
        chat_namespaces: BTreeSet::from([0]),
        tracked_histories: BTreeMap::from([(0, BTreeSet::from([0]))]),
        ..Seed::default()
    }
}

fn user(id: i64) -> PeerId {
    PeerId { namespace: 0, id }
}

fn channel(id: i64) -> PeerId {
    PeerId { namespace: 2, id }
}

fn message_id(peer: PeerId, id: i32) -> MessageId {
    MessageId { peer, namespace: 0, id }
}

fn add_peer(tx: &mut Transaction, id: PeerId, title: &str, associated: Option<PeerId>, is_forum: bool) {
    let associated = associated.map(PeerId::to_i64);
    let peer = PEER.object(&json!([id.to_i64(), title, null, associated, false, is_forum]));
    tx.update_peer(id, |_| Some(peer));
}

fn numbered_message(peer: PeerId, id: i32, stable_id: u32, timestamp: i32, text: &str) -> StoreMessage {
    StoreMessage { stable_id: Some(stable_id), ..text_message(message_id(peer, id), timestamp, text) }
}

fn account(tx: &mut Transaction) {
    tx.set_account_state(ACCOUNT_STATE.object(&json!(77)));
    tx.set_remote_contact_count(12);
    tx.set_preferences_entry(Key::new().with_i32(0x1122_3344), Some(vec![0xca, 0xfe, 0xba, 0xbe]));
}

fn peers(tx: &mut Transaction) {
    let (first, second) = (user(1001), channel(2002));
    add_peer(tx, first, "Alice", None, false);
    add_peer(tx, second, "Channel", Some(first), false);
    let cached = cached_data(json!([second.to_i64()]), Some(message_id(second, 55)));
    tx.update_cached_peer_data(first, |_| Some(cached));
    tx.set_notification_settings(first, MUTED_SETTINGS.object(&json!(true)));
    tx.set_pending_notification_settings(first, Some(MUTED_SETTINGS.object(&json!(false))));
}

fn message(tx: &mut Transaction) {
    let peer = user(500);
    add_peer(tx, peer, "Chat", None, false);
    let mut message = numbered_message(peer, 10, 42, 1_700_000_000, "hello world");
    message.data.unique_id = Some(9001);
    message.data.grouping_key = Some(777);
    message.data.thread = Some(123);
    message.data.flags = flags::INCOMING;
    message.data.tags = MESSAGE_TAG;
    message.data.global_tags = GLOBAL_TAG;
    message.data.local_tags = 1;
    message.data.author = Some(peer);
    tx.add_messages(vec![message]);
}

fn holes(tx: &mut Transaction) {
    let (first, second) = (user(600), user(601));
    tx.add_hole(&HolePlace::new(first, 0, None, HoleSpace::Everywhere), &(10..=20));
    tx.add_hole(&HolePlace::new(first, 0, None, HoleSpace::Tag(8)), &(30..=40));
    tx.set_complete_history(first, 0, CompleteHistory::Through(99));
    tx.set_complete_history(second, 0, CompleteHistory::Unknown);
}

fn thread(tx: &mut Transaction) {
    let peer = channel(700);
    add_peer(tx, peer, "Forum", None, true);
    tx.replace_global_tag_hole(GLOBAL_TAG, MessageIndex::HIGHEST, None, Vec::new());
    let mut message = numbered_message(peer, 15, 1, 1_700_000_100, "thread msg");
    message.data.thread = Some(500);
    message.data.tags = MESSAGE_TAG;
    message.data.global_tags = GLOBAL_TAG;
    tx.add_messages(vec![message]);
    let info = ThreadInfo {
        data: vec![0x11, 0x22],
        unread: 3,
        is_marked_unread: true,
        muted_until: Some(1_800_000_000),
        max_outgoing_read: 10,
    };
    tx.set_thread_info(peer, 500, Some(info));
}

fn read_states(tx: &mut Transaction) {
    let (first, second) = (user(800), user(801));
    let index = |id, timestamp| MessageIndex::new(second, 0, id, timestamp);
    tx.reset_read_states(&BTreeMap::from([
        (first, BTreeMap::from([(0, ReadState::ids(10, 12, 15, 3, true))])),
        (second, BTreeMap::from([(0, ReadState::indices(index(5, 1000), index(6, 1005), 2, false))])),
    ]));
    let mentions = CounterKey::of_chat(first, MENTION);
    tx.reset_counter(&mentions, 100, (4, true), &[10, 20]);
    tx.fill_counter_hole(&mentions, &(1..=30), &[10, 20], Some(4));
    tx.reset_counter(&CounterKey { peer: first, thread: Some(77), kind: REACTION }, 50, (1, false), &[25]);
}

fn chats(tx: &mut Transaction) {
    let [pinned, regular, hidden] = [900, 901, 902].map(user);
    for (peer, title) in [(pinned, "Pinned"), (regular, "Regular"), (hidden, "Hidden")] {
        add_peer(tx, peer, title, None, false);
    }
    tx.add_messages(vec![
        numbered_message(pinned, 5, 1, 1_700_001_000, "a"),
        numbered_message(regular, 8, 2, 1_700_002_000, "b"),
    ]);
    for (peer, pin, minimum) in [(pinned, Some(2), Some(1_700_000_500)), (regular, None, None), (hidden, None, None)] {
        tx.set_chat_inclusion(peer, ChatInclusion::Included { group: ROOT_GROUP, pin, minimum });
    }
    tx.add_chat_list_hole(ROOT_GROUP, MessageIndex::new(regular, 0, 1, 1_699_999_999));
}

fn hide_chat(tx: &mut Transaction) {
    tx.set_chat_inclusion(user(902), ChatInclusion::Excluded);
}

fn lists(tx: &mut Transaction) {
    tx.put_cache_entry(CacheEntryId { collection: 3, key: Key::new().with_i32(0x0a0b_0c0d) }, &[0xde, 0xad]);
    let entry = |id: [u8; 2], contents: &[u8]| OrderedEntry { id: id.into(), contents: contents.into() };
    tx.replace_ordered_list(7, vec![entry([1, 2], &[0xaa]), entry([3, 4], &[0xbb, 0xcc])]);
    let item = UnorderedEntry {
        id: Key::from(vec![0x77, 0x88]),
        hash: 0x0102_0304_0506_0708,
        contents: LEAF.object(&json!([9, "u"])),
    };
    let tag = Key::from(vec![0x55, 0x66]);
    assert!(tx.tables().unordered_lists.apply(&tag, None, &LIST_REVISION.object(&json!(5)), &[item], &[]));
}

fn pending(tx: &mut Transaction) {
    let peer = user(1100);
    tx.add_messages(vec![numbered_message(peer, 33, 1, 1_700_003_000, "act")]);
    tx.set_pending_action(message_id(peer, 33), 0, Some(PENDING_READ.object(&json!([]))));
    tx.add_log_entry(peer, 4, None, true, LEAF.object(&json!([88, "op"])));
}

fn stories(tx: &mut Transaction) {
    let peer = user(1200);
    let story = |id, value, expiration, is_close_friends| StoryItem {
        id,
        value,
        expiration,
        is_close_friends,
        is_live_stream: !is_close_friends,
    };
    let items = [story(7, vec![0x10, 0x20, 0x30], Some(1_700_050_000), true), story(9, vec![0x40], None, false)];
    tx.replace_story_items(peer, &items);
    tx.set_story_state(StoryStateKey::Local, Some(&[0xab, 0xcd]));
    tx.set_story_state(StoryStateKey::Group(StoryGroup::Filtered), Some(&[0xef]));
    tx.set_peer_story_state(peer, Some(&PeerStoryState { entry: vec![1, 2], max_seen_id: 7 }));
}

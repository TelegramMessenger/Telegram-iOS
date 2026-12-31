use std::rc::Rc;

use postbox_core::history_holes::HistoryPart;
use postbox_core::history_holes::MessageNamespaces;
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::key::Key;
use postbox_core::metadata::MetadataTable;
use postbox_core::postbox::{Error, Postbox, Transaction};
use postbox_core::stories::{PeerStoryState, StoryChanges, StoryGroup, StoryTables};
use postbox_core::value_box::{Options, TableSpec, ValueBox};
use serde_json::{json, Value};

use crate::fixtures::{seed, text_message};
use crate::{bytes, hex, int, key, list, long, main_options, open_kept, stories, text, unsupported};

const HISTORY: TableSpec = TableSpec::binary(7);
const HISTORY_INDEX: TableSpec = TableSpec::binary(4);
const PEERS: TableSpec = TableSpec::int64(2);
const ROW_OF_A_MESSAGE: u8 = 1;

pub fn edit<T>(folder: &str, change: impl FnOnce(&ValueBox) -> T) -> T {
    let options = Options { encryption: None, ..main_options(false) };
    let store = Rc::new(ValueBox::open(&format!("{folder}/db"), options).expect("the rows open"));
    store.begin().expect("begin");
    let result = change(&store);
    MetadataTable::new(store.clone(), 0).increment_transaction_state_version();
    store.commit().expect("commit");
    store.close();
    result
}

pub fn forget_peer(folder: &str, peer: PeerId) {
    edit(folder, |store| store.remove(PEERS, &Key::from_i64(peer.to_i64()), false));
}

fn index_key(id: MessageId) -> Key {
    Key::from_i64(id.peer.to_i64()).with_i32(id.namespace).with_i32(id.id)
}

fn row_key(id: MessageId, timestamp: i32) -> Key {
    let key = Key::from_i64(id.peer.to_i64()).with_i32(id.namespace).with_i32(timestamp).with_i32(id.id);
    key.with_u8(ROW_OF_A_MESSAGE)
}

fn clear(peer: PeerId, thread: Option<i64>, timestamps: Option<(i32, i32)>) -> impl FnOnce(&mut Transaction) {
    let part = HistoryPart { peer, thread, timestamps, namespaces: MessageNamespaces::All };
    move |tx| tx.clear_history(&part, |_| {})
}

fn index_without_a_message(folder: &str, postbox: &mut Postbox) -> Result<Vec<Value>, Error> {
    let id = MessageId { peer: PeerId::from_i64(6070), namespace: 0, id: 10 };
    let row = [&[0][..], &100_i32.to_le_bytes()].concat();
    edit(folder, |store| store.set(HISTORY_INDEX, &index_key(id), &row));
    let is_missing = postbox.transaction(|tx| [tx.tables().message_group(id).is_none(), tx.message(id).is_none()])?;
    let other = MessageId { peer: PeerId { namespace: 3, id: 6071 }, namespace: 0, id: 7 };
    let row = row_key(other, 500);
    edit(folder, |store| store.set(HISTORY, &row, &[]));
    postbox.transaction(clear(other.peer, None, Some((400, 600))))?;
    let size = |store: &ValueBox| store.get(HISTORY, &row).map_or(-1, |value| value.len() as i64);
    let sizes = edit(folder, |store| {
        let kept = size(store);
        store.remove(HISTORY, &row, false);
        [kept, size(store)]
    });
    Ok(vec![json!(is_missing[0]), json!(is_missing[1]), json!(sizes)])
}

fn empty_row_in_a_topic(folder: &str, postbox: &mut Postbox, op: &[Value]) -> Result<Vec<Value>, Error> {
    let (peer, thread) = (PeerId { namespace: 0, id: long(&op[2]) }, long(&op[3]));
    let id = |id| MessageId { peer, namespace: 0, id };
    let message = |number, timestamp, thread| {
        let mut message = text_message(id(number), timestamp, "topic");
        message.data.thread = Some(thread);
        message
    };
    let are_stored = |tx: &Transaction| [10, 11].map(|number| json!(tx.message(id(number)).is_some()));
    postbox.transaction(|tx| drop(tx.add_messages(vec![message(10, 100, thread), message(11, 101, thread + 1)])))?;
    edit(folder, |store| store.set(HISTORY, &row_key(id(12), 102), &[]));
    let part = postbox.transaction(|tx| {
        clear(peer, Some(thread), Some((50, 150)))(tx);
        let stored = are_stored(tx);
        tx.add_messages(vec![message(10, 100, thread)]);
        stored
    })?;
    let whole = postbox.transaction(|tx| {
        clear(peer, Some(thread), None)(tx);
        are_stored(tx)
    })?;
    Ok(part.into_iter().chain(whole).collect())
}

pub fn history(directory: &str, op: &[Value]) -> Result<Vec<Value>, Error> {
    let name = text(&op[1]);
    let folder = format!("{directory}/{name}");
    let mut postbox = open_kept(directory, name, seed())?;
    match name {
        "dangling-index" => index_without_a_message(&folder, &mut postbox),
        "clear-thread-missing-message" => empty_row_in_a_topic(&folder, &mut postbox, op),
        name => unsupported(name),
    }
}

fn story_row(store: &ValueBox, tables: &StoryTables, a: &Value) -> Option<Value> {
    let (states, top_items, groups) = (
        TableSpec::binary(stories::PEER_STATES),
        TableSpec::binary(stories::TOP_ITEMS),
        TableSpec::binary(stories::GROUPS),
    );
    let peer = PeerId::from_i64(77);
    let state_key = Key::new().with_u8(2).with_i64(peer.to_i64());
    let group_key = key(&json!("000001"));
    let mut changes = StoryChanges::default();
    let damaged_state = |row| {
        store.set(states, &state_key, &bytes(&json!(row)));
        Some(json!(tables.peer_state(peer).map(|state| state.max_seen_id)))
    };
    match text(&a[0]) {
        "badVersion" => damaged_state("630000000000000000"),
        "badLength" => damaged_state("6408000000aabb"),
        "negativeLength" => damaged_state("64ffffffff"),
        "badTop" => {
            store.set(top_items, &Key::from_i64(peer.to_i64()), &bytes(&json!("650100000003")));
            Some(json!(tables.stats(peer).map(|stats| stats.total)))
        }
        "write" => {
            let state = PeerStoryState { entry: bytes(&a[1]), max_seen_id: int(&a[2]) };
            tables.set_peer_state(peer, Some(&state), &mut changes);
            let row = store.get(states, &state_key).map(|row| hex(&row));
            let state = tables.peer_state(peer).expect("the state is stored");
            let count = changes.peer_states.len();
            Some(json!([hex(&state_key), row, hex(&state.entry), state.max_seen_id, count]))
        }
        "shortKey" => {
            store.set(groups, &group_key, &[0xff]);
            None
        }
        "replace" => {
            let peers: Vec<_> = list(&a[1]).iter().map(|peer| PeerId::from_i64(long(peer))).collect();
            tables.replace_group(StoryGroup::Filtered, None, &peers, &mut changes);
            let stored: Vec<_> = tables.group(StoryGroup::Filtered).into_iter().map(PeerId::to_i64).collect();
            let row = store.get(groups, &group_key).map(|row| hex(&row));
            Some(json!([stored, row, changes.groups.len()]))
        }
        name => unsupported(name),
    }
}

pub fn story_rows(directory: &str, op: &[Value]) -> Vec<Value> {
    stories::in_own_tables(directory, |store, tables| {
        op[2..].iter().filter_map(|action| story_row(store, tables, action)).collect()
    })
}

use std::cell::RefCell;
use std::rc::Rc;

use postbox_core::ids::PeerId;
use postbox_core::media_index::{ContentSizes, MediaEntry, MediaIndex, MediaReference, NewMedia, ResourceId};
use postbox_core::value_box::{Options, TableSpec, ValueBox};
use postbox_sqlite::Connection;
use serde_json::{json, Value};

use crate::{bytes, hex, int, list, long, text, unsupported};

const FAILED: &str = "the index can be read and written";

#[derive(Default)]
pub struct Indexes {
    files: Option<MediaIndex>,
    retention: Option<MediaIndex>,
}

pub fn open(folder: &str, is_owner: bool) -> MediaIndex {
    MediaIndex::open(folder, is_owner).expect("the index opens")
}

fn byte(value: &Value) -> u8 {
    value.as_u64().and_then(|value| u8::try_from(value).ok()).expect("byte")
}

pub fn id(name: &Value) -> ResourceId {
    text(name).as_bytes().to_vec()
}

fn ids(names: &Value) -> Vec<ResourceId> {
    list(names).iter().map(id).collect()
}

fn name(id: ResourceId) -> String {
    String::from_utf8(id).expect("name")
}

pub fn names(ids: Vec<ResourceId>) -> Value {
    let mut names: Vec<String> = ids.into_iter().map(name).collect();
    names.sort();
    json!(names)
}

fn reference(row: &[Value]) -> MediaReference {
    MediaReference { peer: long(&row[0]), namespace: byte(&row[1]), message: int(&row[2]) }
}

fn new_media(rows: &Value) -> Vec<NewMedia> {
    let item = |row: &Value| NewMedia {
        reference: reference(list(row)),
        id: id(&row[3]),
        content_type: byte(&row[4]),
        size: long(&row[5]),
    };
    list(rows).iter().map(item).collect()
}

fn entries(mut entries: Vec<MediaEntry>, is_sorted: bool) -> Value {
    if is_sorted {
        entries.sort_by(|first, second| first.id.cmp(&second.id));
    }
    let observe = |entry: MediaEntry| {
        let mut references: Vec<_> =
            entry.references.iter().map(|row| (row.peer, i64::from(row.namespace), i64::from(row.message))).collect();
        references.sort();
        json!([name(entry.id), references])
    };
    entries.into_iter().map(observe).collect()
}

fn sizes(index: &MediaIndex, op: &Value) -> [Value; 2] {
    let sizes = index.sizes().expect(FAILED);
    let types: Vec<u8> = list(&op[1]).iter().map(byte).collect();
    let row = |sizes: Option<&ContentSizes>| -> Vec<i64> {
        types.iter().map(|kind| sizes.and_then(|sizes| sizes.get(kind)).map_or(0, |found| found.size)).collect()
    };
    let peers = list(&op[2]).iter().map(|peer| json!(row(sizes.peers.get(&PeerId::from_i64(long(peer)))))).collect();
    [json!(row(Some(&sizes.total))), peers]
}

impl Indexes {
    pub fn files(&mut self, directory: &str, actions: &[Value]) -> Vec<Value> {
        let index = self.files.get_or_insert_with(|| open(&format!("{directory}/files-probe/storage"), true));
        let mut output = Vec::new();
        for op in actions {
            let op_list = list(op);
            match text(&op[0]) {
                "add" => index.add(reference(&op_list[1..]), &id(&op[4]), byte(&op[5])).expect(FAILED),
                "batch" => index.add_all(&new_media(&op[1])).expect(FAILED),
                "size" => index.set_size(&id(&op[1]), long(&op[2])).expect(FAILED),
                "remove" => index.remove(&op_list[1..].iter().map(id).collect::<Vec<_>>()).expect(FAILED),
                "prune" => {
                    let types: Vec<u8> = list(&op[2]).iter().map(byte).collect();
                    let removed = index.remove_types(op[1].as_i64(), &types, &ids(&op[3]), &ids(&op[4]));
                    output.push(names(removed.expect(FAILED)));
                }
                "refs" => {
                    let ids: Vec<_> = op_list[1..].iter().map(id).collect();
                    output.push(entries(index.entries(&ids).expect(FAILED), false));
                }
                "filter" => {
                    let kind = byte(&op[2]);
                    let only = index.ids_of(long(&op[1]), |other| other == kind).expect(FAILED);
                    let except = index.ids_of(long(&op[1]), |other| other != kind).expect(FAILED);
                    output.push(json!([names(only), names(except)]));
                }
                "stats" => {
                    let [total, peers] = sizes(index, op);
                    output.push(json!([index.total_size(), total, peers]));
                }
                name => unsupported(name),
            }
        }
        output
    }

    pub fn retention(&mut self, directory: &str, actions: &[Value]) -> Vec<Value> {
        let index = self.retention.get_or_insert_with(|| open(&format!("{directory}/retention-index"), false));
        let updates = Rc::<RefCell<Vec<i64>>>::default();
        let observed = updates.clone();
        index.observe_total_size(Box::new(move |size| observed.borrow_mut().push(size)));
        let mut output = Vec::new();
        for op in actions {
            match text(&op[0]) {
                "batch" => {
                    let items = new_media(&op[1]);
                    index.when_allowed(move |index| index.add_all(&items).expect(FAILED));
                }
                "total" => output.push(json!(index.total_size())),
                "drain" => output.push(json!(updates.take())),
                "get" => output.push(entries(index.entries(&ids(&op[1])).expect(FAILED), true)),
                "all" => output.push(entries(index.all_but_last().expect(FAILED), true)),
                "peers" => output.push(json!(index.peers().expect(FAILED))),
                "stats" => output.push(json!(sizes(index, op))),
                "removePeers" => {
                    let peers: Vec<i64> = list(&op[1]).iter().map(long).collect();
                    output.push(names(index.remove_peers(&peers, &ids(&op[2]), &ids(&op[3])).expect(FAILED)));
                }
                "gate" => index.allow_transactions(op[1].as_bool().expect("gate")),
                "reset" => index.reset().expect(FAILED),
                name => unsupported(name),
            }
        }
        output
    }
}

pub fn forget_peer_sizes(directory: &str) -> Vec<Value> {
    let options = Options {
        is_temporary: false,
        is_read_only: false,
        use_caches: false,
        remove_on_error: false,
        encryption: None,
    };
    let store = ValueBox::open(&format!("{directory}/retention-index/db"), options).expect("the database opens");
    store.begin().expect(FAILED);
    store.set(TableSpec::compact(21), &bytes(&json!("0000")), br#"{"version":1}"#);
    store.remove_all(TableSpec::compact(19));
    store.commit().expect(FAILED);
    Vec::new()
}

pub fn message_sizes(folder: &str) -> Vec<Value> {
    let mut index = open(folder, false);
    let item = |message, name: &str, content_type, size| NewMedia {
        reference: MediaReference { peer: 65, namespace: 0, message },
        id: name.as_bytes().to_vec(),
        content_type,
        size,
    };
    index.add_all(&[item(21, "generic", 0, 13), item(22, "typed", 2, 7)]).expect(FAILED);
    let sizes = index.sizes().expect(FAILED);
    let peer = &sizes.peers[&PeerId::from_i64(65)];
    let messages = |sizes: &ContentSizes| sizes[&2].messages.values().copied().collect::<Vec<i64>>();
    vec![
        json!(sizes.total[&0].size),
        json!(sizes.total[&0].messages.len()),
        json!(peer[&0].size),
        json!(peer[&0].messages.len()),
        json!(sizes.total[&2].size),
        json!(messages(&sizes.total)),
        json!(peer[&2].size),
        json!(messages(peer)),
    ]
}

pub fn tables(folder: &str) -> Vec<Value> {
    let mut index = open(folder, true);
    let (first, second) = (b"res_alpha", b"res_beta");
    let reference = |namespace, message| {
        let id = if namespace == 0 { 3001 } else { 3002 };
        MediaReference { peer: PeerId { namespace, id }.to_i64(), namespace: 0, message }
    };
    index.add(reference(0, 10), first, 1).expect(FAILED);
    index.set_size(first, 1024).expect(FAILED);
    index.add(reference(2, 20), first, 1).expect(FAILED);
    index.add(reference(0, 11), second, 2).expect(FAILED);
    index.set_size(second, 2048).expect(FAILED);
    index.set_size(second, 4096).expect(FAILED);
    let connection = Connection::open(&format!("{folder}/db/db_sqlite"), true).expect("the database opens");
    let table = |name: &str| {
        let mut schema = connection.prepare("SELECT sql FROM sqlite_master WHERE name = ?").expect(FAILED);
        schema.bind_text(1, name);
        assert!(schema.step().expect(FAILED), "{name} exists");
        let mut statement = connection.prepare(&format!("SELECT key, value FROM {name} ORDER BY key")).expect(FAILED);
        let mut rows = Vec::new();
        while statement.step().expect(FAILED) {
            rows.push(json!([hex(statement.column_blob(0)), hex(statement.column_blob(1))]));
        }
        (name.to_owned(), json!({"sql": schema.column_text(0), "rows": rows}))
    };
    vec![Value::Object(["t15", "t16", "t17", "t19", "t20", "t21"].map(table).into_iter().collect())]
}

use std::fs;

use postbox_core::value_box::{CipherKey, Encryption, KeyType, Options, TableSpec, ValueBox};
use postbox_sqlite::{self as sqlite, Connection};
use serde_json::{json, Value};

use crate::storage::{decode, encode};
use crate::{bytes, hex, int, list, long, text};

const TEXTS: i32 = 90;
const LATE_TEXTS: i32 = 91;
const EXPORT_KEY: CipherKey = CipherKey { key: [57; 32], salt: [58; 16] };

fn table(layout: &Value) -> TableSpec {
    match text(layout) {
        "binary" => TableSpec::binary(1),
        "int64" => TableSpec::int64(2),
        "late" => TableSpec::compact(3),
        "compact" => TableSpec::compact(4),
        "legacy" => TableSpec::binary(5),
        name => panic!("unknown table layout {name}"),
    }
}

fn open(path: &str, is_read_only: bool, key: Option<CipherKey>) -> Option<ValueBox> {
    let encryption = key.map(|current| Encryption { force_if_not_set: false, current, previous: None });
    ValueBox::open(
        path,
        Options { is_temporary: true, is_read_only, use_caches: true, remove_on_error: false, encryption },
    )
    .ok()
}

pub fn run(directory: &str, op: &[Value]) -> Vec<Value> {
    let root = format!("{directory}/queries");
    let (source, export) = (format!("{root}/source"), format!("{root}/export"));
    let store = match text(&op[1]) {
        "seedLegacy" => {
            fs::create_dir_all(&source).expect("directory");
            let connection = Connection::open(&format!("{source}/db_sqlite"), false).expect("the connection opens");
            let statements = [
                "CREATE TABLE t5 (key BLOB, value BLOB)",
                "CREATE UNIQUE INDEX t5_key ON t5 (key)",
                "INSERT INTO t5 (key, value) VALUES (x'01', x'0011')",
            ];
            return statements.map(|sql| json!(connection.execute(sql).is_ok())).into();
        }
        "openMissing" => return vec![json!(open(&format!("{root}/missing"), true, None).is_some())],
        "openWithoutCredentials" => return vec![json!(open(&export, true, None).is_some())],
        "checkpointWAL" => return checkpoint(&source, &op[2], &op[3]),
        "source" => open(&source, false, None),
        "export" => open(&export, false, Some(EXPORT_KEY)),
        name => panic!("unknown query store {name}"),
    };
    let store = store.expect("the store opens");
    op[2..].iter().filter_map(|action| perform(list(action), &store, &source, &export)).collect()
}

fn read(store: &ValueBox, spec: TableSpec, name: &Value) -> Option<String> {
    store.get(spec, &decode(name, spec)).map(|value| hex(&value))
}

fn checkpoint(source: &str, row: &Value, value: &Value) -> Vec<Value> {
    let spec = TableSpec::binary(1);
    let path = format!("{source}/db_sqlite");
    let store = open(source, false, None).expect("the store opens");
    let writer = Connection::open(&path, false).expect("the writer opens");
    let update = format!("UPDATE t{} SET value=x'{}' WHERE key=x'{}'", spec.id, text(value), text(row));
    writer.execute("PRAGMA wal_autocheckpoint=0").and_then(|()| writer.execute(&update)).expect("update");
    let main_file = |name: &str| {
        let snapshot = format!("{source}/{name}");
        fs::create_dir_all(&snapshot).expect("directory");
        fs::copy(&path, format!("{snapshot}/db_sqlite")).expect("copy");
        json!(read(&open(&snapshot, false, None).expect("the copy opens"), spec, row))
    };
    let before = main_file("before-checkpoint");
    let live = json!(read(&store, spec, row));
    store.checkpoint();
    vec![before, live, main_file("after-checkpoint")]
}

fn search(store: &ValueBox, id: i32, query: &Value, collection: &Value, tags: &Value, stop: i64) -> Vec<[String; 2]> {
    let mut matches = Vec::new();
    store.text_match(id, collection.as_str(), text(query), tags.as_str(), |collection, item| {
        matches.push([collection.to_owned(), item.to_owned()]);
        stop <= 0 || (matches.len() as i64) < stop
    });
    matches.sort();
    matches
}

fn reload(reader: &ValueBox, source: &str) -> Value {
    let spec = TableSpec::compact(3);
    let snapshot = || {
        let matches = search(reader, LATE_TEXTS, &json!("signal"), &json!("new"), &Value::Null, 0);
        json!([read(reader, spec, &json!("01")), matches])
    };
    let writer = open(source, false, None).expect("the writer opens");
    writer.begin().expect("begin");
    writer.set(spec, &[1], &[0x10, 0x42]);
    writer.text_set(LATE_TEXTS, "new", "fresh", "bright signal", "");
    writer.commit().expect("commit");
    let before = snapshot();
    reader.reload_tables();
    json!([before, snapshot()])
}

fn perform(action: &[Value], store: &ValueBox, source: &str, export: &str) -> Option<Value> {
    match text(&action[0]) {
        "begin" => store.begin().expect("begin"),
        "commit" => store.commit().expect("commit"),
        "checkpoint" => store.checkpoint(),
        "statsBegin" | "statsEnd" => {}
        "size" => return Some(json!(store.database_size())),
        "vacuum" => store.vacuum(),
        "release" => store.release_memory(),
        "reloadNewTables" => return Some(reload(store, source)),
        "export" => store.export_encrypted(export, &EXPORT_KEY),
        "get" => return Some(json!(read(store, table(&action[1]), &action[2]))),
        name @ ("set" | "ignore") => {
            let spec = table(&action[1]);
            let (key, value) = (decode(&action[2], spec), bytes(&action[3]));
            if name == "set" {
                store.set(spec, &key, &value)
            } else {
                store.set_or_ignore(spec, &key, &value)
            }
        }
        "copy" => {
            let (from, to) = (table(&action[1]), table(&action[3]));
            store.copy(from, &decode(&action[2], from), to, &decode(&action[4], to));
        }
        "clear" => store.remove_all(table(&action[1])),
        "count" => return Some(json!(store.count(table(&action[1])))),
        "scanInt64" => {
            let spec = TableSpec::int64(2);
            let mut rows = Vec::new();
            store.scan(spec, |key, value| {
                rows.push(json!([encode(key, spec), hex(value)]));
                (rows.len() as i64) < long(&action[1])
            });
            return Some(Value::Array(rows));
        }
        "blobRead" | "blobReadWrite" => {
            let spec = table(&action[1]);
            let value = store.get(spec, &decode(&action[2], spec));
            return Some(json!(value.map(|value| value.len()).filter(|length| *length > 0)));
        }
        "index" => store.text_set(TEXTS, text(&action[1]), text(&action[2]), text(&action[3]), text(&action[4])),
        "removeIndex" => store.text_remove(TEXTS, &[text(&action[1]).into()], action[2] == true),
        name @ ("search" | "searchStop") => {
            let matches = search(store, TEXTS, &action[1], &action[2], &action[3], long(&action[4]));
            return Some(if name == "search" { json!(matches) } else { json!(matches.len()) });
        }
        name => panic!("unknown query action {name}"),
    }
    None
}

fn numbered(spec: TableSpec, number: i64) -> Vec<u8> {
    let mut key = number.to_be_bytes().to_vec();
    if spec.key_type == KeyType::Binary {
        key.extend(7_i32.to_be_bytes());
    }
    key
}

pub fn existence(name: &str) -> Vec<Value> {
    let store = ValueBox::open_in_memory().expect("the store opens");
    let exists = |spec, number| store.exists(spec, &numbered(spec, number));
    let pair =
        |spec, number| json!([exists(spec, number), store.get(spec, &numbered(spec, number)).map(|it| hex(&it))]);
    let change = |write: &dyn Fn()| {
        store.begin().expect("begin");
        write();
        store.commit().expect("commit");
    };
    let layout = |spec| {
        let is_early = exists(spec, 1);
        let sizes = [(1, 64), (2, 0), (3, 20_000)];
        change(&|| {
            sizes.iter().for_each(|&(number, size)| store.set(spec, &numbered(spec, number), &vec![0x5a; size]))
        });
        let pairs: Vec<_> = (0..=4).map(|number| pair(spec, number)).collect();
        let found = [1, 2, 3, 4].map(|number| exists(spec, number));
        change(&|| store.remove(spec, &numbered(spec, 1), false));
        json!([is_early, pairs, found, exists(spec, 1), exists(spec, 2)])
    };
    let compact = TableSpec::compact(1101);
    match name {
        "sql_exists_layouts" => {
            let specs = [TableSpec::binary(1100), compact, TableSpec::int64(1102), TableSpec::compact_int64(1103)];
            specs.map(layout).into()
        }
        "sql_exists_interleaved" => {
            change(&|| {
                (0..50).step_by(2).for_each(|number| store.set(compact, &numbered(compact, number), &[0x5a; 16]))
            });
            (0..3).map(|_| (0..50).map(|number| pair(compact, number)).collect()).collect()
        }
        name => panic!("unknown existence check {name}"),
    }
}

pub fn statements(op: &[Value]) -> Vec<Value> {
    let connection = Connection::open(":memory:", false).expect("the connection opens");
    let wide = |value: &Value| text(value).parse::<i64>().expect("number");
    match text(&op[1]) {
        "columns" => columns(&connection, int(&op[2]), wide(&op[3])),
        "constraint" => constraint(&connection, wide(&op[2]), wide(&op[3])),
        name => panic!("unknown statement fixture {name}"),
    }
}

fn columns(connection: &Connection, narrow: i32, wide: i64) -> Vec<Value> {
    let mut statement = connection.prepare("SELECT ?1, ?2, ?3, x'c3a90078', x'', x'ff'").expect("statement");
    statement.bind_i64(1, narrow.into());
    statement.bind_i64(2, wide);
    assert!(statement.step().expect("row"), "the statement has a row");
    let number = json!(statement.column_i64(1).to_string());
    let numbers = json!([statement.column_i64(0), number, number, number]);
    let texts: Vec<_> = (2..=5).map(|column| statement.column_text(column)).collect();
    let copy = hex(statement.column_blob(3));
    let has_ended = !statement.step().expect("end");
    statement.reset();
    assert!(statement.step().expect("row"), "the statement has a row");
    let are_cleared: Vec<_> = (0..=2).map(|column| statement.column_text(column).is_none()).collect();
    vec![numbers, json!(texts), json!([copy, copy]), json!(has_ended), json!(are_cleared)]
}

fn constraint(connection: &Connection, value: i64, recovery: i64) -> Vec<Value> {
    connection.execute("CREATE TABLE fixture (value INTEGER PRIMARY KEY)").expect("table");
    let mut insert = connection.prepare("INSERT INTO fixture VALUES (?1)").expect("statement");
    let mut run = |value: i64| {
        insert.reset();
        insert.bind_i64(1, value);
        insert.step()
    };
    let code = |result: &Result<bool, sqlite::Error>| result.as_ref().map_or_else(|error| error.code, |_| sqlite::OK);
    let (inserted, duplicate, repeated, recovered) = (run(value), run(value), run(value), run(recovery));
    let mut select = connection.prepare("SELECT value FROM fixture ORDER BY value").expect("statement");
    let mut values = Vec::new();
    while select.step().expect("row") {
        values.push(select.column_i64(0).to_string());
    }
    let has_row = matches!(repeated, Ok(true));
    vec![json!(code(&inserted)), json!(code(&duplicate)), json!(has_row), json!(code(&recovered)), json!(values)]
}

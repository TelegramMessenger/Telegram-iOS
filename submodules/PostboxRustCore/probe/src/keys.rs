use std::collections::VecDeque;
use std::fs::{self, File};
use std::io::Read;
use std::path::Path;
use std::time::{Duration, Instant};

use postbox_core::key_probe::{first_page_status, key_status, main_file_status, probe_key, wal_aware_status, KeyState};
use postbox_core::reencryption::{
    export_directory, migrate, reencrypt, Failure, Migration, OpenObserver, OwnerLock, Step,
};
use postbox_core::value_box::{
    consecutive_open_failures, counts_as_open_failure, is_empty_database, open_connection, remove_database_files,
    schema_status, CipherKey, Encryption, OpenFailure, Options, TableSpec, ValueBox,
};
use postbox_sqlite::{self as sqlite, Connection};
use serde_json::{json, Value};

use crate::{bytes, hex, int, list, long, text};

const ROWS: TableSpec = TableSpec::binary(1000);
pub const NUMBERED_ROWS: TableSpec = TableSpec::int64(1000);
const COMPACT_ROWS: TableSpec = TableSpec::compact(1000);
pub const TEXTS: i32 = 2000;
const PROBE_KEY: CipherKey = CipherKey { key: [1; 32], salt: [2; 16] };

type StepHook<'a> = Box<dyn FnMut(Step) -> bool + 'a>;

#[derive(Default)]
pub struct Recorder<'a> {
    progress: Vec<Value>,
    pub steps: Vec<Value>,
    stop: Option<String>,
    space: Option<u64>,
    on_step: Option<StepHook<'a>>,
    on_rejected: Option<Box<dyn FnOnce() + 'a>>,
}

impl OpenObserver for Recorder<'_> {
    fn progress(&mut self, value: f32) {
        self.progress.push(json!(value as i64));
    }

    fn key_rejected(&mut self) {
        if let Some(hook) = self.on_rejected.take() {
            hook();
        }
    }

    fn reencryption_step(&mut self, step: Step) -> bool {
        self.steps.push(json!(step.name()));
        self.on_step.as_mut().is_none_or(|hook| hook(step)) && self.stop.as_deref() != Some(step.name())
    }

    fn available_space(&mut self, _: &str) -> Option<u64> {
        self.space
    }
}

impl<'a> Recorder<'a> {
    pub fn new(stop: &Value, space: &Value) -> Self {
        Self { stop: stop.as_str().map(str::to_owned), space: space.as_u64(), ..Self::default() }
    }

    pub fn hooked(hook: impl FnMut(Step) -> bool + 'a) -> Self {
        Self { on_step: Some(Box::new(hook)), ..Self::default() }
    }
}

pub fn cipher(seed: u8) -> CipherKey {
    CipherKey { key: [seed; 32], salt: [seed.wrapping_add(1); 16] }
}

pub fn encryption(current: u8, previous: Option<u8>) -> Encryption {
    Encryption { force_if_not_set: true, current: cipher(current), previous: previous.map(cipher) }
}

fn parameters(value: &Value) -> Option<Encryption> {
    let values = value.as_array()?;
    let seed = |value: &Value| value.as_u64().map(|seed| seed as u8);
    let force_if_not_set = values[2].as_bool().expect("flag");
    Some(Encryption { force_if_not_set, ..encryption(seed(&values[0]).expect("key"), seed(&values[1])) })
}

fn required(value: &Value) -> Encryption {
    parameters(value).expect("encryption parameters")
}

fn state_name(state: KeyState) -> &'static str {
    match state {
        KeyState::Missing => "missing",
        KeyState::Plaintext => "plaintext",
        KeyState::Current => "current",
        KeyState::Previous => "previous",
        KeyState::Unreadable => "unreadable",
        KeyState::Unavailable(_) => "unavailable",
    }
}

pub fn state(state: KeyState) -> Value {
    match state {
        KeyState::Unavailable(code) => json!(["unavailable", code]),
        state => json!([state_name(state)]),
    }
}

pub fn migration(result: Migration, describe: impl Fn(KeyState) -> Value) -> Value {
    match result {
        Migration::Missing => json!(["missing"]),
        Migration::AlreadyCurrent => json!(["alreadyCurrent"]),
        Migration::PlaintextKept => json!(["plaintextKept"]),
        Migration::Migrated(from) => json!(["migrated", describe(from)]),
        Migration::Unreadable => json!(["unreadable"]),
        Migration::Unavailable(code) => json!(["unavailable", code]),
        Migration::Failed(from, reason) => json!(["failed", describe(from), reason.to_string()]),
    }
}

fn brief_migration(path: &str, encryption: &Encryption, observer: &mut dyn OpenObserver) -> Value {
    match migrate(path, encryption, observer) {
        Migration::Unavailable(code) => json!(["unavailable", code.to_string()]),
        result => migration(result, |state| json!(state_name(state))),
    }
}

pub fn open(
    path: &str,
    mode: &str,
    encryption: Option<Encryption>,
    observer: &mut dyn OpenObserver,
) -> Result<ValueBox, OpenFailure> {
    let (is_temporary, is_read_only, remove_on_error) = match mode {
        "owner" => (false, false, true),
        "nonOwner" => (false, false, false),
        "temporary" => (true, false, true),
        "reader" => (true, true, true),
        name => panic!("unknown connection mode {name}"),
    };
    let options = Options { is_temporary, is_read_only, use_caches: false, remove_on_error, encryption };
    ValueBox::open_observed(path, options, observer)
}

pub fn owner(path: &str, encryption: Option<Encryption>) -> ValueBox {
    open(path, "owner", encryption, &mut ()).expect("the owner opens")
}

fn put(store: &ValueBox, spec: TableSpec, rows: &[Value]) {
    for row in rows {
        store.set(spec, &bytes(&row[0]), &bytes(&row[1]));
    }
}

fn rows(store: &ValueBox) -> Value {
    let mut rows = Vec::new();
    store.scan(ROWS, |key, value| {
        rows.push(json!([hex(key), hex(value)]));
        true
    });
    Value::Array(rows)
}

fn write(store: &ValueBox, rows: &[Value]) {
    store.begin().expect("begin");
    put(store, ROWS, rows);
    store.commit().expect("commit");
}

fn raw(path: &str) -> Connection {
    Connection::open(path, false).expect("the plain connection opens")
}

fn execute(connection: &Connection, sql: &str) {
    connection.execute(sql).expect(sql);
}

fn exists(path: &str) -> bool {
    Path::new(path).exists()
}

fn named_path(directory: &str, folder: &str, name: &Value) -> String {
    let name = text(name);
    let is_plain = name.bytes().all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit() || byte == b'-');
    assert!(is_plain && !name.is_empty(), "unknown store name {name}");
    format!("{directory}/{folder}/{name}")
}

pub fn durability(directory: &str, op: &[Value]) -> Vec<Value> {
    let path = named_path(directory, "durability", &op[1]);
    op[2..].iter().map(|action| durability_action(list(action), &path)).collect()
}

fn durability_action(action: &[Value], path: &str) -> Value {
    let database = format!("{path}/db_sqlite");
    match text(&action[0]) {
        "probe" => state(probe_key(path, &required(&action[1])).state),
        "migrate" => {
            let mut recorder = Recorder::new(&action[2], &action[3]);
            let result = migrate(path, &required(&action[1]), &mut recorder);
            json!([migration(result, state), recorder.steps])
        }
        "open" => {
            let mut recorder = Recorder::default();
            let Ok(store) = open(path, text(&action[2]), parameters(&action[1]), &mut recorder) else {
                return json!([false, recorder.progress, []]);
            };
            store.begin().expect("begin");
            let reads: Vec<Value> =
                list(&action[3]).iter().filter_map(|action| durability_row(&store, list(action))).collect();
            store.commit().expect("commit");
            json!([true, recorder.progress, reads])
        }
        "files" => json!([exists(&database), exists(&export_directory(&database))]),
        "header" => {
            let mut header = [0; 20];
            let read = File::open(&database).and_then(|mut file| file.read_exact(&mut header));
            read.map_or(Value::Null, |()| json!([hex(&header[..16]), hex(&header[18..])]))
        }
        name => panic!("unknown durability action {name}"),
    }
}

fn durability_row(store: &ValueBox, action: &[Value]) -> Option<Value> {
    match text(&action[0]) {
        "put" => store.set(COMPACT_ROWS, &bytes(&action[1]), &bytes(&action[2])),
        "get" => return Some(json!(store.get(COMPACT_ROWS, &bytes(&action[1])).map(|value| hex(&value)))),
        "scan" => return Some(rows(store)),
        "index" => store.text_set(TEXTS, text(&action[1]), text(&action[2]), text(&action[3]), ""),
        "search" => {
            let mut matches = Vec::new();
            store.text_match(TEXTS, action[1].as_str(), text(&action[2]), None, |collection, item| {
                matches.push(json!([collection, item]));
                true
            });
            return Some(Value::Array(matches));
        }
        name => panic!("unknown row action {name}"),
    }
    None
}

pub fn recovery(directory: &str, op: &[Value]) -> Vec<Value> {
    let path = named_path(directory, "recovery", &op[1]);
    op[2..].iter().map(|action| recovery_action(list(action), &path)).collect()
}

fn recovery_action(action: &[Value], path: &str) -> Value {
    let database = format!("{path}/db_sqlite");
    let export = export_directory(&database);
    match text(&action[0]) {
        "classify" => {
            let code = int(&action[1]);
            let is_key_rejected = sqlite::primary_code(code) == sqlite::NOTADB;
            json!([is_key_rejected, sqlite::is_transient(code), sqlite::is_lock_contention(code)])
        }
        "errnoPolicy" => json!([1, 13, 24, 23, 12, 28, 11, 4, 5, 21, 0].map(counts_as_open_failure)),
        "open" => recovery_open(action, path),
        "state" => state(probe_key(path, &required(&action[1])).state),
        "keyCodes" => {
            let probe = probe_key(path, &required(&action[1]));
            json!([state(probe.state), [probe.plaintext_code, probe.current_code, probe.previous_code]])
        }
        "migrate" => migration(migrate(path, &required(&action[1]), &mut ()), state),
        "lateWal" => {
            let mut recorder = Recorder::hooked(|step| {
                if step == Step::Verified {
                    fs::write(format!("{database}-wal"), [0x57]).expect("WAL");
                }
                true
            });
            migration(migrate(path, &required(&action[1]), &mut recorder), state)
        }
        "restoredSource" => {
            let snapshot = fs::read(&database).expect("database");
            let staged = format!("{database}-restored");
            let mut is_restored = false;
            let mut recorder = Recorder::hooked(|step| {
                if step == Step::CleanedUp {
                    fs::write(&staged, &snapshot).and_then(|()| fs::rename(&staged, &database)).expect("restore");
                    is_restored = true;
                }
                true
            });
            let store = open(path, "owner", parameters(&action[1]), &mut recorder).expect("the owner opens");
            drop(recorder);
            json!([is_restored, store.get(ROWS, &[1]).map(|value| hex(&value))])
        }
        "incompleteExport" => {
            let parameters = required(&action[1]);
            let mut edits = Vec::new();
            let mut recorder = Recorder::hooked(|step| {
                if step == Step::Exported {
                    let copy = open_connection(&format!("{export}/db_sqlite"), false, Some(&parameters.current));
                    let copy = copy.expect("the export opens");
                    edits.push(copy.execute("DELETE FROM t1000 WHERE key = x'01'").is_ok());
                    edits.push(copy.close().is_ok());
                }
                true
            });
            let result = migration(migrate(path, &parameters, &mut recorder), state);
            drop(recorder);
            json!([edits, result])
        }
        "exportExists" => json!(exists(&export)),
        "seedSides" => {
            fs::create_dir_all(path).expect("directory");
            SIDE_SUFFIXES.iter().for_each(|suffix| fs::write(format!("{database}{suffix}"), "2").expect("file"));
            json!(consecutive_open_failures(&database))
        }
        "clearFiles" => {
            remove_database_files(&database);
            json!(SIDE_SUFFIXES.map(|suffix| exists(&format!("{database}{suffix}"))))
        }
        "walOnly" => {
            fs::create_dir_all(path).expect("directory");
            fs::write(&database, []).and_then(|()| fs::write(format!("{database}-wal"), [0x57])).expect("files");
            json!(is_empty_database(&database))
        }
        "busy" => {
            let holder = raw(&database);
            let mut run = |sql| holder.execute(sql).is_ok();
            let started = ["PRAGMA locking_mode=EXCLUSIVE", "BEGIN IMMEDIATE", "CREATE TABLE lock_fixture (v INTEGER)"]
                .map(&mut run);
            let is_opened = open(path, "temporary", None, &mut ()).is_ok();
            json!([started[0], started[1], started[2], is_opened, run("ROLLBACK")])
        }
        "stale" => {
            fs::create_dir_all(path).expect("directory");
            let replacement = format!("{path}/replacement");
            let (original, next) = (raw(&database), raw(&replacement));
            let created = original.execute("CREATE TABLE original (v INTEGER)").is_ok();
            let replaced = next.execute("CREATE TABLE replacement (v INTEGER)").is_ok();
            let next_closed = next.close().is_ok();
            let stale = raw(&database);
            let was_moved = stale.has_moved();
            let original_closed = original.close().is_ok();
            let installed = fs::rename(&replacement, &database).is_ok();
            let is_moved = stale.has_moved();
            json!([
                created,
                replaced,
                next_closed,
                was_moved,
                original_closed,
                installed,
                is_moved,
                stale.close().is_ok()
            ])
        }
        "lock" => {
            fs::create_dir_all(path).expect("directory");
            let take = || OwnerLock::acquire(&database, Duration::ZERO);
            let holder = take();
            let is_blocked = take().is_some();
            let is_held = holder.is_some();
            drop(holder);
            json!([is_held, is_blocked, take().is_some()])
        }
        "rollbackMode" => {
            let connection = raw(&database);
            json!([connection.execute("PRAGMA journal_mode=DELETE").is_ok(), connection.close().is_ok()])
        }
        "rotationSnapshots" => rotation_snapshots(action, path),
        "reopenSnapshot" => {
            let snapshot = format!("{path}-{}", text(&action[2]));
            let parameters = required(&action[1]);
            let before = probe_key(&snapshot, &parameters).state;
            let records = rotation_rows(&owner(&snapshot, Some(parameters.clone())), 1, long(&action[3]));
            let after = probe_key(&snapshot, &parameters).state;
            json!([state(before), records, state(after), exists(&export_directory(&format!("{snapshot}/db_sqlite")))])
        }
        name => panic!("unknown recovery action {name}"),
    }
}

const SIDE_SUFFIXES: [&str; 6] = ["", "-wal", "-shm", "-open-failures", "-guard", "-neighbor"];

fn recovery_open(action: &[Value], path: &str) -> Value {
    let mut recorder = Recorder::new(&action[3], &action[4]);
    let store = open(path, text(&action[2]), parameters(&action[1]), &mut recorder);
    let Ok(store) = store else { return json!([false, recorder.progress, recorder.steps, []]) };
    write(&store, list(&action[5]));
    json!([true, recorder.progress, recorder.steps, rows(&store)])
}

pub fn rotation_rows(store: &ValueBox, first: i64, count: i64) -> Value {
    let value = |number: i64| store.get(NUMBERED_ROWS, &number.to_be_bytes()).map(|value| hex(&value));
    let values: Vec<_> = (first..first + count).map(value).collect();
    let mut matches = Vec::new();
    store.text_match(TEXTS, Some("c"), "rotation", None, |_, item| {
        matches.push(json!(item));
        true
    });
    json!([values, matches])
}

pub fn copy_directory(from: &str, to: &str) {
    fs::create_dir_all(to).expect("directory");
    for entry in fs::read_dir(from).expect("directory") {
        let entry = entry.expect("entry");
        let target = format!("{to}/{}", entry.file_name().to_string_lossy());
        if entry.path().is_dir() {
            copy_directory(&entry.path().to_string_lossy(), &target);
        } else {
            fs::copy(entry.path(), target).expect("copy");
        }
    }
}

fn rotation_snapshots(action: &[Value], path: &str) -> Value {
    let values = list(&action[4]);
    let writer = owner(path, parameters(&action[1]));
    writer.begin().expect("begin");
    for (index, value) in values.iter().enumerate() {
        writer.set(NUMBERED_ROWS, &(index as i64 + 1).to_be_bytes(), &bytes(value));
    }
    writer.text_set(TEXTS, "c", "item1", "rotation keeps search 1", "");
    writer.commit().expect("commit");
    if action[3] == true {
        copy_directory(path, &format!("{path}-live"));
        drop(writer);
        fs::rename(path, format!("{path}-closed")).expect("move");
        fs::rename(format!("{path}-live"), path).expect("move");
    } else {
        drop(writer);
    }
    let wal_size = fs::metadata(format!("{path}/db_sqlite-wal")).map_or(0, |metadata| metadata.len());
    let mut recorder = Recorder::hooked(|step| {
        copy_directory(path, &format!("{path}-{}", step.name()));
        true
    });
    let migrated = open(path, "owner", parameters(&action[2]), &mut recorder).expect("the owner opens");
    json!([wal_size, recorder.steps, rotation_rows(&migrated, 1, values.len() as i64)])
}

fn gap_parameters(value: &Value) -> Option<Encryption> {
    match long(value) {
        0 => None,
        1 => Some(encryption(17, None)),
        2 => Some(encryption(34, None)),
        _ => Some(encryption(34, Some(17))),
    }
}

pub fn gaps(directory: &str, op: &[Value]) -> Vec<Value> {
    let path = named_path(directory, "store-gaps", &op[1]);
    op[2..].iter().map(|action| gap_action(list(action), &path)).collect()
}

fn gap_action(action: &[Value], path: &str) -> Value {
    let database = format!("{path}/db_sqlite");
    let stage = export_directory(&database);
    let encryption = |index: usize| gap_parameters(&action[index]);
    match text(&action[0]) {
        "open" => {
            let store = match text(&action[1]) {
                "memory" => ValueBox::open_in_memory(),
                "nonowner" => open(path, "nonOwner", encryption(2), &mut ()),
                mode => open(path, mode, encryption(2), &mut ()),
            };
            let store = store.expect("the store opens");
            let before = rows(&store);
            write(&store, list(&action[3]));
            json!([before, rows(&store)])
        }
        "stage" => {
            let marker = format!("{stage}/sentinel");
            fs::create_dir_all(&stage).and_then(|()| fs::write(&marker, "interrupted export")).expect("stage");
            json!(exists(&marker))
        }
        "hasStage" => json!(exists(&stage)),
        "hasDatabase" => json!(exists(&database)),
        "fault" => filesystem_fault(text(&action[1]), path),
        "migrate" => brief_migration(path, &encryption(1).expect("key"), &mut ()),
        "state" => json!(state_name(probe_key(path, &encryption(1).expect("key")).state)),
        "wal" => {
            let store = owner(path, encryption(1));
            write(&store, list(&action[2]));
            let has_wal = fs::metadata(format!("{database}-wal")).is_ok_and(|metadata| metadata.len() > 0);
            let code = wal_aware_status(&database, encryption(1).map(|encryption| encryption.current).as_ref());
            json!([has_wal, code, rows(&store)])
        }
        "legacy" => legacy_rows(path, &database),
        "absent" => {
            let absent = format!("{path}/absent/db_sqlite");
            let lock = OwnerLock::acquire(&absent, Duration::ZERO);
            let code = match open_connection(&absent, true, None) {
                Err(OpenFailure::CannotOpen { code, .. }) => Some(code),
                _ => None,
            };
            json!([lock.is_some(), code, key_status(&absent, &cipher(17)), wal_aware_status(&absent, None)])
        }
        name => panic!("unknown gap action {name}"),
    }
}

fn filesystem_fault(name: &str, path: &str) -> Value {
    let database = format!("{path}/db_sqlite");
    let (stage, journal) = (export_directory(&database), format!("{database}-journal"));
    let copy = format!("{stage}/db_sqlite");
    let mut is_applied = false;
    let mut recorder = Recorder::hooked(|step| {
        let result = match (name, step) {
            ("stage-file", Step::Exclusive) => fs::write(&stage, "stage barrier"),
            ("attach-directory", Step::ExportPrepared) => fs::create_dir(&copy),
            ("reopen-directory", Step::Exported) => fs::remove_file(&copy).and_then(|()| fs::create_dir(&copy)),
            ("cold-journal", Step::Verified) => fs::write(&journal, [0]),
            ("active-journal", Step::Verified) => fs::write(&journal, [1]),
            ("inaccessible-journal", Step::Verified) => fs::write(&journal, []).and_then(|()| {
                let mut permissions = fs::metadata(&journal)?.permissions();
                std::os::unix::fs::PermissionsExt::set_mode(&mut permissions, 0o000);
                fs::set_permissions(&journal, permissions)
            }),
            ("rename-missing-export", Step::SourceSidecarsRemoved) => fs::remove_file(&copy),
            _ => return true,
        };
        is_applied = result.is_ok();
        true
    });
    let outcome = brief_migration(path, &encryption(34, Some(17)), &mut recorder);
    drop(recorder);
    if matches!(name, "active-journal" | "inaccessible-journal") {
        let _ = fs::remove_file(&journal);
    }
    json!([is_applied, outcome, exists(&stage)])
}

fn legacy_rows(path: &str, database: &str) -> Value {
    fs::create_dir_all(path).expect("directory");
    let connection = raw(database);
    let mut setup: Vec<bool> = [
        "CREATE TABLE t1000 (key BLOB, value BLOB)",
        "CREATE UNIQUE INDEX fixture_legacy_key ON t1000 (key)",
        "INSERT INTO t1000 VALUES (x'00', x'1234'), (x'01', x'abcd')",
    ]
    .map(|sql| connection.execute(sql).is_ok())
    .into();
    let is_closed = connection.close().is_ok();
    setup.extend([is_closed, is_closed]);
    let store = open(path, "nonOwner", None, &mut ()).expect("the store opens");
    store.begin().expect("begin");
    store.set_or_ignore(ROWS, &[0], &[0x12, 0x34]);
    store.copy(ROWS, &[0], ROWS, &[1]);
    store.set(ROWS, &[2], &[0xff]);
    store.commit().expect("commit");
    json!([setup, rows(&store)])
}

fn values(store: &ValueBox) -> Value {
    json!(list(&rows(store)).iter().map(|row| row[1].clone()).collect::<Vec<_>>())
}

pub fn audit(directory: &str, op: &[Value]) -> Result<Vec<Value>, sqlite::Error> {
    let name = text(&op[1]);
    if name == "strictBusy" {
        return strict_busy(&format!("{directory}/database-guard"));
    }
    let folder = match op.get(2).and_then(Value::as_bool) {
        Some(true) => "snapshot",
        Some(false) => "idle",
        None => name,
    };
    let path = format!("{directory}/store-audit/{folder}");
    let seed = |parameters: Option<Encryption>, value: &str| write(&owner(&path, parameters), &[json!(["01", value])]);
    Ok(match name {
        "strict" => {
            seed(None, "0042");
            vec![values(&owner(&path, None))]
        }
        "alternate" => {
            seed(Some(encryption(17, None)), "abcdef");
            let is_opened = open(&path, "reader", Some(encryption(34, Some(51))), &mut ()).is_ok();
            let renewed = open(&path, "reader", Some(encryption(17, None)), &mut ()).expect("the reader opens");
            vec![json!(is_opened), values(&renewed)]
        }
        "delayed" | "owner-timeout" | "migration-timeout" => locked_open(&path, name),
        "contention" => contention(&path, op[2] == true),
        "schema-lock" => schema_lock(&path),
        "probes" => file_probes(&path),
        "replacement" | "current-missing" | "previous-missing" => replacement(&path, name),
        name => panic!("unknown audited storage probe {name}"),
    })
}

fn strict_busy(path: &str) -> Result<Vec<Value>, sqlite::Error> {
    let store = owner(path, None);
    let other = raw(&format!("{path}/db_sqlite"));
    execute(&other, "BEGIN IMMEDIATE");
    store.begin().map(|()| Vec::new())
}

fn locked_open(path: &str, mode: &str) -> Vec<Value> {
    let parameters = encryption(81, None);
    write(&owner(path, Some(parameters.clone())), &[json!(["01", "a1"])]);
    let mut lock = OwnerLock::acquire(&format!("{path}/db_sqlite"), Duration::ZERO);
    assert!(lock.is_some(), "the lock is free");
    let start = Instant::now();
    let mut reads = Vec::new();
    let mut release = None;
    match mode {
        "delayed" => {
            let held = lock.take();
            release = Some(std::thread::spawn(move || {
                std::thread::sleep(Duration::from_millis(5500));
                drop(held);
            }));
        }
        "migration-timeout" => {
            reads.push(brief_migration(path, &parameters, &mut ()));
            lock = None;
        }
        _ => {}
    }
    let opened = owner(path, Some(parameters));
    drop(lock);
    release.into_iter().for_each(|thread| thread.join().expect("release"));
    let expected = if mode == "delayed" { 5 } else { 299 };
    reads.extend([json!(start.elapsed().as_secs() >= expected), values(&opened)]);
    reads
}

fn contention(path: &str, has_snapshot: bool) -> Vec<Value> {
    let (old, rotated) = (encryption(17, None), encryption(34, Some(17)));
    write(&owner(path, Some(old.clone())), &[json!(["01", "aa"])]);
    let reader = open(path, "reader", Some(old.clone()), &mut ()).expect("the reader opens");
    reader.begin().expect("begin");
    let before = values(&reader);
    if has_snapshot {
        let writer = open(path, "nonOwner", Some(old), &mut ()).expect("the writer opens");
        write(&writer, &[json!(["02", "bb"])]);
    } else {
        reader.commit().expect("commit");
    }
    let blocked = brief_migration(path, &rotated, &mut ());
    let held = values(&reader);
    if has_snapshot {
        reader.commit().expect("commit");
    }
    drop(reader);
    let recovered = brief_migration(path, &rotated, &mut ());
    let last = open(path, "reader", Some(rotated), &mut ()).expect("the reader opens");
    vec![before, blocked, held, recovered, values(&last)]
}

fn schema_lock(path: &str) -> Vec<Value> {
    fs::create_dir_all(path).expect("directory");
    let file = format!("{path}/probe.sqlite");
    let writer = raw(&file);
    execute(&writer, "PRAGMA journal_mode=DELETE");
    execute(&writer, "CREATE TABLE items (id INTEGER PRIMARY KEY)");
    let reader = Connection::open(&file, true).expect("the reader opens");
    execute(&writer, "BEGIN EXCLUSIVE");
    let code = schema_status(&reader);
    let is_busy = schema_status(&reader) == sqlite::BUSY;
    execute(&writer, "ROLLBACK");
    let is_readable = schema_status(&reader) == sqlite::OK;
    let is_closed = reader.close().is_ok();
    vec![
        json!(code),
        json!(is_busy),
        json!(is_readable),
        json!(is_closed),
        json!(is_closed),
        json!(writer.close().is_ok()),
    ]
}

fn file_probes(path: &str) -> Vec<Value> {
    let file = |name: &str| format!("{path}/{name}");
    fs::create_dir_all(file("folder")).expect("directory");
    let empty_closed = raw(&file("empty")).close().is_ok();
    let wide = raw(&file("wide"));
    let is_prepared = wide.execute("PRAGMA page_size=8192").is_ok();
    let is_written = wide.execute("CREATE TABLE fixture (v INTEGER)").is_ok();
    let wide_closed = wide.close().is_ok();
    let blocked = file("blocked");
    for name in ["db_sqlite", "db_sqlite-wal"] {
        fs::create_dir_all(format!("{blocked}/{name}")).expect("directory");
    }
    let known = cipher(17);
    vec![
        json!(main_file_status(&file("absent"), None)),
        json!(empty_closed),
        json!(is_prepared),
        json!(is_written),
        json!(wide_closed),
        json!(first_page_status(&file("folder"), &known)),
        json!(first_page_status(&file("empty"), &known)),
        json!(first_page_status(&file("wide"), &known)),
        json!(main_file_status(&file("wide"), None)),
        json!(true),
        json!(open(&blocked, "reader", None, &mut ()).is_ok()),
    ]
}

fn replacement(path: &str, mode: &str) -> Vec<Value> {
    let is_replaced = mode == "replacement";
    let original = encryption(11, None);
    let current = encryption(22, (mode == "previous-missing").then_some(11));
    let (parked, staged) = (format!("{path}-original"), format!("{path}-staged"));
    write(&owner(path, Some(original.clone())), &[json!(["01", "1100"])]);
    if is_replaced {
        write(&owner(&staged, Some(current.clone())), &[json!(["01", "22ff"])]);
    }
    let mut is_moved = false;
    let mut recorder = Recorder {
        on_rejected: Some(Box::new(|| {
            is_moved = true;
            fs::rename(path, &parked).expect("move");
            if is_replaced {
                fs::rename(&staged, path).expect("move");
            }
        })),
        ..Recorder::default()
    };
    let opened = open(path, "reader", Some(current.clone()), &mut recorder);
    drop(recorder);
    let is_unavailable = matches!(opened, Err(OpenFailure::CannotOpen { code: sqlite::CANTOPEN, .. }));
    let found = opened.as_ref().ok().map(values);
    drop(opened);
    let read = |path: &str, parameters: &Encryption| {
        open(path, "reader", Some(parameters.clone()), &mut ()).ok().as_ref().map(values)
    };
    let remains = exists(&format!("{path}/db_sqlite"));
    let old = read(&parked, &original);
    if !is_replaced {
        fs::rename(&parked, path).expect("move");
    }
    let last = read(path, if is_replaced { &current } else { &original });
    vec![
        json!(is_moved),
        json!(is_moved && found.is_some()),
        json!(is_unavailable),
        json!(found),
        json!(remains),
        json!(old),
        json!(last),
    ]
}

fn numbers(connection: &Connection, sql: &str) -> Vec<i64> {
    let mut statement = connection.prepare(sql).expect("statement");
    let mut numbers = Vec::new();
    while statement.step().expect("row") {
        numbers.push(statement.column_i64(0));
    }
    numbers
}

pub fn checks(directory: &str, op: &[Value]) -> Vec<Value> {
    let scenario = text(&op[1]);
    if scenario == "busy-close" {
        return busy_close();
    }
    let root = format!("{directory}/database-checks-{scenario}");
    fs::create_dir(&root).expect("directory");
    let path = format!("{root}/source");
    let schema = "CREATE TABLE fixture (value INTEGER PRIMARY KEY)";
    if scenario == "open" {
        fs::create_dir(&path).expect("directory");
    } else {
        let source = raw(&path);
        ["PRAGMA journal_mode=DELETE", schema, "INSERT INTO fixture VALUES (73)"]
            .iter()
            .for_each(|sql| execute(&source, sql));
    }
    let export = export_directory(&path);
    let sidecar = format!("{path}-shm");
    let mut reader = None;
    let mut recorder = Recorder::hooked(|step| {
        match (scenario, step) {
            ("reader", Step::Checkpointed) => {
                let connection = Connection::open(&path, true).expect("the reader opens");
                execute(&connection, "BEGIN; SELECT value FROM fixture");
                reader = Some(connection);
            }
            ("collision", Step::ExportPrepared) => {
                let other = open_connection(&format!("{export}/source"), false, Some(&PROBE_KEY));
                execute(&other.expect("the export opens"), schema);
            }
            ("sidecar", Step::Verified) => fs::create_dir(&sidecar).expect("sidecar"),
            _ => {}
        }
        true
    });
    let failure = reencrypt(&path, (scenario == "schema").then_some(&PROBE_KEY), &PROBE_KEY, &mut recorder);
    drop(recorder);
    drop(reader);
    let (step, reason) = match failure {
        Ok(()) => return vec![json!("unexpected success")],
        Err(Failure::Step(step, reason)) => (step.name(), reason),
        Err(Failure::CannotOpen) => ("", "open".to_owned()),
        Err(Failure::LowDiskSpace) => ("", "lowDiskSpace".to_owned()),
    };
    let left = if scenario == "open" {
        json!(fs::read_dir(&path)
            .expect("directory")
            .map(|entry| entry.expect("entry").file_name().into_string().ok())
            .collect::<Vec<_>>())
    } else {
        let source = Connection::open(&path, true).expect("the source opens");
        json!(numbers(&source, "SELECT value FROM fixture ORDER BY value"))
    };
    let result = vec![json!(step), json!(reason), json!(exists(&export)), left];
    fs::remove_dir_all(&root).expect("remove");
    result
}

fn busy_close() -> Vec<Value> {
    let connection = raw(":memory:");
    let mut statement = connection.prepare("SELECT 73").expect("statement");
    let (is_closed, connection) = match connection.close() {
        Ok(()) => (true, None),
        Err(connection) => (false, Some(connection)),
    };
    let has_row = statement.step().expect("row");
    let value = statement.column_i64(0);
    drop(statement);
    let is_retried = connection.is_some_and(|connection| connection.close().is_ok());
    vec![json!(is_closed), json!(has_row), json!(value), json!(is_retried), json!(is_retried), json!(is_retried)]
}

pub fn wal(directory: &str, op: &[Value]) -> Vec<Value> {
    let mode = text(&op[1]);
    let root = format!("{directory}/wal-{mode}");
    let (path, source) = (format!("{root}/db_sqlite"), format!("{root}/source"));
    fs::create_dir(&root).expect("directory");
    let parameters = Encryption { force_if_not_set: true, current: PROBE_KEY, previous: None };
    if mode == "directory" {
        fs::create_dir(&path).expect("directory");
        let probe = probe_key(&root, &parameters);
        let KeyState::Unavailable(code) = probe.state else { return vec![state(probe.state)] };
        let codes = [probe.plaintext_code, probe.current_code, probe.previous_code];
        return [json!("unavailable"), json!(code)].into_iter().chain(codes.map(|code| json!(code))).collect();
    }
    let writer = raw(&source);
    execute(
        &writer,
        "PRAGMA page_size=1024; PRAGMA journal_mode=WAL; CREATE TABLE sample(id INTEGER); INSERT INTO sample VALUES(5)",
    );
    let mut main = fs::read(&source).expect("database");
    main[100] = 0;
    fs::write(&path, main).expect("copy");
    fs::copy(format!("{source}-wal"), format!("{path}-wal")).expect("copy");
    let locker = (mode == "locked").then(|| {
        let locker = raw(&path);
        execute(&locker, "PRAGMA locking_mode=EXCLUSIVE; BEGIN EXCLUSIVE; SELECT * FROM sample");
        locker
    });
    let main_code = main_file_status(&path, None);
    let probe = probe_key(&root, &parameters);
    drop(locker);
    vec![
        json!(main_code),
        json!(probe.state == KeyState::Plaintext),
        json!(probe.state == KeyState::Unavailable(sqlite::BUSY)),
        json!(probe.plaintext_code),
    ]
}

pub fn snapshot(directory: &str, op: &[Value]) -> Vec<Value> {
    use std::os::unix::fs::PermissionsExt;
    let mode = text(&op[1]);
    let (source, path) = (format!("{directory}/snapshot-source"), format!("{directory}/snapshot-copy"));
    let wal = format!("{path}-wal");
    let writer = open_connection(&source, false, Some(&PROBE_KEY)).expect("the writer opens");
    let mut script = VecDeque::from(["PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; BEGIN".to_owned()]);
    script.extend(
        (0..96).map(|index| format!("CREATE TABLE sample_{index}(id INTEGER PRIMARY KEY, stored_message TEXT)")),
    );
    script
        .push_back("INSERT INTO sample_95 VALUES (1,'committed'); COMMIT; PRAGMA wal_checkpoint(TRUNCATE)".to_owned());
    script.iter().for_each(|sql| execute(&writer, sql));
    let original = fs::read(&source).expect("database");
    execute(&writer, "VACUUM");
    let length = match mode {
        "empty" => 0,
        "short" | "short-denied" => 100,
        _ => 4096,
    };
    fs::write(&path, &original[..length]).expect("copy");
    if mode != "partial" {
        fs::copy(format!("{source}-wal"), &wal).expect("copy");
    }
    if mode.ends_with("-denied") {
        fs::set_permissions(&wal, fs::Permissions::from_mode(0o000)).expect("permissions");
    }
    let main = main_file_status(&path, Some(&PROBE_KEY));
    let status = key_status(&path, &PROBE_KEY);
    let mut rows = None;
    if status == sqlite::OK {
        let reader = open_connection(&path, true, Some(&PROBE_KEY)).expect("the reader opens");
        if let Ok(mut statement) = reader.prepare("SELECT id, stored_message FROM sample_95 ORDER BY id") {
            let rows = rows.insert(Vec::new());
            while statement.step().expect("row") {
                rows.push(json!([statement.column_i64(0), statement.column_text(1)]));
            }
        }
    }
    if mode.ends_with("-denied") {
        fs::set_permissions(&wal, fs::Permissions::from_mode(0o600)).expect("permissions");
    }
    vec![json!(main), json!(status), json!(rows)]
}

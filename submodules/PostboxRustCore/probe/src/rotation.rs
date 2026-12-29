use std::fs::{self, OpenOptions};
use std::os::unix::fs::FileExt;
use std::path::{Path, PathBuf};
use std::thread;
use std::time::{Duration, Instant};

use postbox_core::key_probe::{first_page_status, main_file_status, probe_key, KeyProbe};
use postbox_core::reencryption::{export_directory, migrate, OpenObserver, Step};
use postbox_core::value_box::{
    open_connection, remove_database_files, Encryption, OpenFailure, Options, TableSpec, ValueBox,
};
use postbox_sqlite::{self as sqlite, Connection};
use serde_json::{json, Value};

use crate::keys::{
    cipher, copy_directory, encryption, migration, open, owner, rotation_rows, state, Recorder, NUMBERED_ROWS, TEXTS,
};
use crate::{hex, unsupported};

const ROW_COUNT: i64 = 300;
const PAGE: usize = 4096;
const FRAME_HEADER: usize = 24;
const WAL_HEADER: usize = 32;
const GARBAGE: &[u8] = b"not a databas";
const STEPS: [&str; 10] = [
    "sourceOpened",
    "checkpointed",
    "exclusive",
    "exportPrepared",
    "exported",
    "verified",
    "sourceSidecarsRemoved",
    "renamed",
    "sourceClosed",
    "cleanedUp",
];

fn old() -> Encryption {
    encryption(0x11, None)
}

fn new() -> Encryption {
    encryption(0x22, None)
}

fn rotating() -> Encryption {
    encryption(0x22, Some(0x11))
}

fn foreign() -> Encryption {
    encryption(0x22, Some(0x33))
}

fn unforced(encryption: Encryption) -> Encryption {
    Encryption { force_if_not_set: false, ..encryption }
}

fn database(path: &str) -> String {
    format!("{path}/db_sqlite")
}

fn key_state(path: &str, encryption: &Encryption) -> Value {
    state(probe_key(path, encryption).state)
}

fn codes(probe: &KeyProbe) -> Value {
    json!([state(probe.state), probe.plaintext_code, probe.current_code, probe.previous_code])
}

fn probe(path: &str, encryption: &Encryption) -> Value {
    codes(&probe_key(path, encryption))
}

fn is_mismatch(code: Option<i32>) -> Value {
    json!(code.map(|code| sqlite::primary_code(code) == sqlite::NOTADB))
}

fn key_codes(path: &str) -> Value {
    let wrong = probe_key(path, &foreign());
    let others = [new(), rotating(), old()].map(|encryption| probe(path, &encryption));
    json!([codes(&wrong), others[0], others[1], others[2], is_mismatch(wrong.current_code)])
}

fn change(path: &str, encryption: &Encryption) -> Value {
    migration(migrate(path, encryption, &mut ()), state)
}

fn row_value(index: i64) -> Vec<u8> {
    (0..64).map(|offset| (offset * 31 + index) as u8).collect()
}

fn set(store: &ValueBox, rows: impl Iterator<Item = (i64, Vec<u8>)>) {
    rows.for_each(|(index, value)| store.set(NUMBERED_ROWS, &index.to_be_bytes(), &value));
}

fn populate(store: &ValueBox, first: i64) {
    store.begin().expect("begin");
    set(store, (first..first + ROW_COUNT).map(|index| (index, row_value(index))));
    let (item, contents) = (format!("item{first}"), format!("rotation keeps search {first}"));
    store.text_set(TEXTS, "c", &item, &contents, "");
    store.commit().expect("commit");
}

fn all_rows(store: Result<ValueBox, OpenFailure>) -> Value {
    json!(store.ok().map(|store| rotation_rows(&store, 1, ROW_COUNT)))
}

fn row_count(store: &ValueBox, last: i64) -> usize {
    (1..=last).filter(|index| store.get(NUMBERED_ROWS, &index.to_be_bytes()).is_some()).count()
}

fn wal_size(path: &str) -> u64 {
    fs::metadata(format!("{path}/db_sqlite-wal")).map_or(0, |metadata| metadata.len())
}

fn raw(path: &str, encryption: &Encryption) -> Connection {
    open_connection(&database(path), false, Some(&encryption.current)).expect("the connection opens")
}

fn overwrite(path: &str, bytes: &[u8], offset: u64) {
    let file = OpenOptions::new().write(true).open(path).expect("file");
    file.write_all_at(bytes, offset).and_then(|()| file.sync_all()).expect("a write");
}

struct Rotation<'a> {
    directory: &'a str,
    root: PathBuf,
}

impl Rotation<'_> {
    fn path(&self, name: &str) -> String {
        self.root.join(name).to_string_lossy().into_owned()
    }

    fn create(&self, name: &str, encryption: Option<Encryption>) -> String {
        let path = self.path(name);
        populate(&owner(&path, encryption), 1);
        path
    }

    fn garbage(&self) -> String {
        let path = self.path("garbage");
        fs::create_dir_all(&path).and_then(|()| fs::write(database(&path), GARBAGE)).expect("file");
        path
    }

    fn without_wal(&self, source: &str) -> String {
        let path = self.path("without-wal");
        fs::create_dir_all(&path).expect("directory");
        fs::copy(database(source), database(&path)).expect("copy");
        path
    }

    fn keep(&self, path: &str, name: &str) -> Value {
        json!(fs::copy(path, Path::new(self.directory).join(name)).ok().map(|_| name))
    }

    fn keep_both(&self, path: &str, name: &str, stage: &str) -> Value {
        let keep = |suffix: &str| self.keep(&format!("{path}{suffix}"), &format!("{name}{suffix}-{stage}"));
        json!([keep(""), keep("-wal")])
    }

    fn partly_checkpointed(&self, encryption: Option<Encryption>) -> (String, i64) {
        let live = self.create("live", encryption.clone());
        let store = owner(&live, encryption);
        let mut next = ROW_COUNT + 1;
        for table in 0..40 {
            store.begin().expect("begin");
            store.set(TableSpec::int64(3000 + table), &1i64.to_be_bytes(), &row_value(table.into()));
            set(&store, (next..next + 40).map(|index| (index, vec![index as u8; 1000])));
            store.commit().expect("commit");
            next += 40;
        }
        let crashed = self.path("crashed");
        copy_directory(&live, &crashed);
        drop(store);
        let wal = fs::read(format!("{crashed}/db_sqlite-wal")).expect("WAL");
        let (frames, _) = wal[WAL_HEADER..].as_chunks::<{ FRAME_HEADER + PAGE }>();
        let first_page = frames.iter().rfind(|frame| frame[..4] == [0, 0, 0, 1]).expect("the first page");
        overwrite(&database(&crashed), &first_page[FRAME_HEADER..], 0);
        (crashed, next - 1)
    }

    fn race(&self, hold: Duration) -> Vec<Value> {
        let path = self.create("raced", Some(old()));
        thread::scope(|scope| {
            let mut waiter = None;
            let mut recorder = Recorder::hooked(|step| {
                if step == Step::Exclusive && waiter.is_none() {
                    waiter = Some(scope.spawn(|| row_count(&owner(&path, Some(rotating())), ROW_COUNT)));
                    thread::sleep(hold);
                }
                true
            });
            let result = migration(migrate(&path, &rotating(), &mut recorder), state);
            drop(recorder);
            let rows = waiter.expect("the exclusive step").join().expect("the owner opens");
            vec![result, json!(rows)]
        })
    }

    fn failed_step(&self, step: &str, is_plaintext: bool) -> Value {
        let source = if is_plaintext { "plaintext" } else { "previous" };
        let path = self.create(&format!("{step}-{source}"), (!is_plaintext).then(old));
        let mut recorder = Recorder::new(&json!(step), &Value::Null);
        let store = open(&path, "owner", Some(rotating()), &mut recorder).expect("the owner opens");
        let injected = recorder.steps.contains(&json!(step)).then_some(step);
        let first = rotation_rows(&store, 1, ROW_COUNT);
        populate(&store, 1000);
        drop(store);
        let after = key_state(&path, &rotating());
        let has_export = Path::new(&export_directory(&database(&path))).exists();
        let store = owner(&path, Some(rotating()));
        let rows = [1, 1000].map(|first| rotation_rows(&store, first, ROW_COUNT));
        drop(store);
        json!([source, injected, first, after, has_export, rows[0], rows[1], key_state(&path, &rotating())])
    }

    fn low_space(&self, is_plaintext: bool) -> Value {
        const MEGABYTE: u64 = 1024 * 1024;
        let path = self.create(&format!("space-{is_plaintext}"), (!is_plaintext).then(old));
        let size = fs::metadata(database(&path)).expect("database").len();
        let mut recorder = Recorder::new(&Value::Null, &json!(size + 32 * MEGABYTE));
        let first = all_rows(open(&path, "owner", Some(rotating()), &mut recorder));
        let refused = migration(migrate(&path, &rotating(), &mut recorder), state);
        let steps = std::mem::take(&mut recorder.steps);
        let before = key_state(&path, &rotating());
        let has_export = Path::new(&export_directory(&database(&path))).exists();
        let mut recorder = Recorder::new(&Value::Null, &json!(size + 128 * MEGABYTE));
        let changed = migration(migrate(&path, &rotating(), &mut recorder), state);
        json!([first, refused, steps, before, has_export, changed, all_rows(Ok(owner(&path, Some(new()))))])
    }

    fn every_state(&self) -> Vec<Value> {
        let keys = rotating();
        let missing = self.path("missing");
        let mut reads = vec![key_state(&missing, &keys), change(&missing, &keys)];
        reads.push(json!(Path::new(&database(&missing)).exists()));
        let plain = self.create("plain", None);
        reads.extend([
            key_state(&plain, &keys),
            change(&plain, &unforced(rotating())),
            key_state(&plain, &keys),
            change(&plain, &keys),
            key_state(&plain, &keys),
            all_rows(Ok(owner(&plain, Some(new())))),
        ]);
        let previous = self.create("previous", Some(old()));
        reads.extend([
            key_state(&previous, &keys),
            key_state(&previous, &old()),
            change(&previous, &keys),
            change(&previous, &keys),
            all_rows(Ok(owner(&previous, Some(new())))),
        ]);
        let other = self.create("foreign", Some(encryption(0x33, None)));
        let before = self.keep(&database(&other), "p2mb67-foreign-before");
        reads.extend([key_state(&other, &keys), change(&other, &keys), before]);
        reads.push(self.keep(&database(&other), "p2mb67-foreign-after"));
        reads.push(all_rows(Ok(owner(&other, Some(encryption(0x33, None))))));
        reads
    }

    fn all_codes(&self) -> Vec<Value> {
        let classes = [26, 0, 11, 8, 10, 10 | 2 << 8, 5, 14, 1].map(|code| json!([code, is_mismatch(Some(code))]));
        let garbage = self.garbage();
        let mut reads = vec![json!(classes), probe(&self.path("missing"), &rotating()), probe(&garbage, &rotating())];
        reads.push(json!(fs::read(database(&garbage)).ok().map(|bytes| hex(&bytes))));

        let previous = self.create("previous", Some(old()));
        let file = database(&previous);
        let before = self.keep(&file, "p2mb76-previous-before");
        let observed = [probe(&previous, &rotating()), key_state(&previous, &rotating())];
        let sides = ["-wal", "-shm"].map(|suffix| Path::new(&format!("{file}{suffix}")).exists());
        let after = self.keep(&file, "p2mb76-previous-after");
        reads.push(json!([observed[0], observed[1], before, after, sides[0], sides[1]]));

        let corrupt = self.create("corrupt", Some(old()));
        let connection = raw(&corrupt, &old());
        for sql in [
            "PRAGMA writable_schema=ON",
            "UPDATE sqlite_master SET sql='CREATE TABLE broken(' WHERE type='table'",
            "PRAGMA writable_schema=OFF",
        ] {
            connection.execute(sql).expect(sql);
        }
        assert!(connection.close().is_ok(), "the connection closes");
        let before = self.keep(&database(&corrupt), "p2mb76-corrupt-before");
        let found = probe_key(&corrupt, &rotating());
        reads.push(json!([
            codes(&found),
            is_mismatch(found.previous_code),
            found.previous_code.map(sqlite::is_transient),
            before,
            self.keep(&database(&corrupt), "p2mb76-corrupt-after")
        ]));

        let busy = self.create("busy", Some(old()));
        let holder = raw(&busy, &old());
        for sql in ["PRAGMA journal_mode=DELETE", "PRAGMA locking_mode=EXCLUSIVE", "BEGIN EXCLUSIVE"] {
            holder.execute(sql).expect(sql);
        }
        let started = Instant::now();
        let found = probe(&busy, &rotating());
        reads.push(json!([started.elapsed().as_secs_f64(), found, sqlite::is_transient(sqlite::BUSY)]));
        holder.execute("COMMIT").expect("commit");
        assert!(holder.close().is_ok(), "the connection closes");
        reads.push(probe(&busy, &rotating()));
        reads
    }

    fn wal_sizes(&self, target: u64) -> Value {
        let live = self.path(&format!("live-{target}"));
        let store = owner(&live, Some(old()));
        let mut next = 1;
        while wal_size(&live) < target {
            store.begin().expect("begin");
            set(&store, (next..next + 50).map(|index| (index, vec![index as u8; 512])));
            store.commit().expect("commit");
            next += 50;
        }
        let while_open = key_codes(&live);
        let crashed = self.path(&format!("crashed-{target}"));
        copy_directory(&live, &crashed);
        drop(store);
        let name = format!("p2mb77-{target}-db");
        let before = self.keep_both(&database(&crashed), &name, "before");
        let after_crash = key_codes(&crashed);
        let after = self.keep_both(&database(&crashed), &name, "after");
        let wal_only = self.path(&format!("wal-only-{target}"));
        fs::create_dir_all(&wal_only).and_then(|()| fs::write(database(&wal_only), [])).expect("file");
        fs::copy(format!("{crashed}/db_sqlite-wal"), format!("{wal_only}/db_sqlite-wal")).expect("copy");
        let rows = row_count(&owner(&crashed, Some(old())), next - 1);
        json!([
            while_open,
            before,
            after_crash,
            after,
            probe(&wal_only, &rotating()),
            wal_size(&live),
            key_codes(&live),
            rows,
            next - 1
        ])
    }

    fn quiet_probes(&self) -> Vec<Value> {
        let (stored, garbage) = (self.create("quiet", Some(old())), self.garbage());
        let cases = [(&stored, old()), (&stored, rotating()), (&stored, foreign()), (&garbage, foreign())];
        let fastest = cases.map(|(path, encryption)| {
            let runs = (0..5).map(|_| {
                let started = Instant::now();
                (probe_key(path, &encryption), started.elapsed())
            });
            let (probe, elapsed) = runs.min_by_key(|(_, elapsed)| *elapsed).expect("a probe");
            json!([state(probe.state), probe.current_code, probe.previous_code, elapsed.as_secs_f64()])
        });
        fastest.to_vec()
    }

    fn torn_page(&self) -> Vec<Value> {
        let live = self.path("live");
        let store = owner(&live, Some(old()));
        let write = |rows: std::ops::RangeInclusive<i64>| {
            store.begin().expect("begin");
            set(&store, rows.map(|index| (index, vec![index as u8; 200])));
            store.commit().expect("commit");
        };
        write(1..=1500);
        store.checkpoint();
        write(1501..=3000);
        let crashed = self.path("crashed");
        copy_directory(&live, &crashed);
        drop(store);
        let size = wal_size(&crashed);
        overwrite(&database(&crashed), &[0xa5; PAGE / 2], PAGE as u64 / 2);
        let found = probe_key(&crashed, &rotating());
        let mut reads = vec![json!(size), codes(&found), is_mismatch(found.previous_code)];
        reads.extend([probe(&crashed, &old()), probe(&crashed, &foreign())]);
        reads.push(probe(&self.without_wal(&crashed), &old()));
        let reader = open(&crashed, "reader", Some(unforced(old())), &mut ()).expect("the reader opens");
        reads.push(json!(row_count(&reader, 3000)));
        reads
    }

    fn encrypted_checkpoint(&self) -> Vec<Value> {
        let (crashed, rows) = self.partly_checkpointed(Some(old()));
        let file = database(&crashed);
        let mut reads =
            vec![json!(main_file_status(&file, Some(&cipher(0x11)))), json!(first_page_status(&file, &cipher(0x11)))];
        let before = self.keep_both(&file, "p2mb80-db", "before");
        reads.extend([old(), rotating(), foreign()].map(|encryption| probe(&crashed, &encryption)));
        reads.extend([before, self.keep_both(&file, "p2mb80-db", "after")]);
        let damaged = probe_key(&self.without_wal(&crashed), &old());
        reads.extend([codes(&damaged), is_mismatch(damaged.current_code)]);
        reads.extend([change(&crashed, &rotating()), key_state(&crashed, &new())]);
        reads.push(json!(row_count(&owner(&crashed, Some(new())), rows)));
        reads
    }

    fn plain_checkpoint(&self) -> Vec<Value> {
        let (crashed, rows) = self.partly_checkpointed(None);
        let file = database(&crashed);
        let keep = |stage: &str| {
            let paths = [file.clone(), format!("{file}-wal")];
            let keep = |index: usize| self.keep(&paths[index], &format!("p2mb81-{stage}-{index}"));
            json!([keep(0), keep(1)])
        };
        let status = main_file_status(&file, None);
        let before = keep("before");
        let found = probe_key(&crashed, &rotating());
        let after = keep("after");
        let without_wal = key_state(&self.without_wal(&crashed), &new());
        let encrypted = self.create("encrypted", Some(old()));
        let writer = owner(&encrypted, Some(old()));
        populate(&writer, 1000);
        let size = wal_size(&encrypted);
        let wrong = key_state(&encrypted, &foreign());
        drop(writer);
        vec![
            json!(status),
            state(found.state),
            json!(found.plaintext_code),
            before,
            after,
            without_wal,
            json!(size),
            wrong,
            json!(row_count(&owner(&crashed, None), rows)),
            json!(rows),
        ]
    }

    fn progress(&self) -> Vec<Value> {
        struct Calls<'a> {
            path: &'a str,
            values: Vec<f32>,
            first: Option<(Value, String)>,
        }
        impl OpenObserver for Calls<'_> {
            fn progress(&mut self, value: f32) {
                if self.first.is_none() {
                    let header = fs::read(database(self.path)).expect("database");
                    self.first = Some((key_state(self.path, &new()), hex(&header[..92])));
                }
                self.values.push(value);
            }
        }
        let path = self.create("progress", None);
        let before = key_state(&path, &new());
        let mut calls = Calls { path: &path, values: Vec::new(), first: None };
        let rows = all_rows(open(&path, "owner", Some(new()), &mut calls));
        let (state, header) = calls.first.unzip();
        let values: Vec<_> = calls.values.iter().map(|value| *value as i64).collect();
        vec![before, rows, json!(values), json!(state), json!(header), key_state(&path, &new())]
    }

    fn other_tables(&self) -> Vec<Value> {
        let path = self.path("tables");
        let tables = [TableSpec::binary(1001), TableSpec::compact(1002)];
        let key = |index: i64| [&index.to_be_bytes()[..], &(index as i32).to_be_bytes()].concat();
        let store = owner(&path, Some(old()));
        store.begin().expect("begin");
        for index in 1..=200 {
            tables.iter().for_each(|table| store.set(*table, &key(index), &[index as u8; 100]));
        }
        store.commit().expect("commit");
        drop(store);
        let store = owner(&path, Some(rotating()));
        let is_kept = |index: i64| tables.iter().filter(|table| store.get(**table, &key(index)).is_some()).count();
        let count: usize = (1..=200).map(is_kept).sum();
        drop(store);
        vec![json!(count), key_state(&path, &rotating())]
    }
}

fn exists_key(spec: TableSpec, id: i64) -> Vec<u8> {
    let mut key = id.to_be_bytes().to_vec();
    if spec.key_type == postbox_core::value_box::KeyType::Binary {
        key.extend(7i32.to_be_bytes());
    }
    key
}

fn lookup(store: &ValueBox, spec: TableSpec, id: i64) -> Value {
    let key = exists_key(spec, id);
    json!([store.exists(spec, &key), store.get(spec, &key).map(|value| hex(&value))])
}

fn layouts() -> Vec<Value> {
    let store = ValueBox::open_in_memory().expect("a store in memory");
    let tables =
        [TableSpec::binary(1100), TableSpec::compact(1101), TableSpec::int64(1102), TableSpec::compact_int64(1103)];
    let check = |spec: TableSpec| {
        let exists = |id| store.exists(spec, &exists_key(spec, id));
        let before = exists(1);
        store.begin().expect("begin");
        for (id, length) in [(1, 64), (2, 0), (3, 20_000)] {
            store.set(spec, &exists_key(spec, id), &vec![0x5a; length]);
        }
        store.commit().expect("commit");
        let reads: Value = (0..=4).map(|id| lookup(&store, spec, id)).collect();
        let checks = [1, 2, 3, 4].map(exists);
        store.begin().expect("begin");
        store.remove(spec, &exists_key(spec, 1), false);
        store.commit().expect("commit");
        json!([before, reads, checks, exists(1), exists(2)])
    };
    tables.map(check).to_vec()
}

fn interleaved() -> Vec<Value> {
    let store = ValueBox::open_in_memory().expect("a store in memory");
    let spec = TableSpec::compact(1101);
    store.begin().expect("begin");
    (0..50).step_by(2).for_each(|id| store.set(spec, &exists_key(spec, id), &[0x5a; 16]));
    store.commit().expect("commit");
    (0..3).map(|_| (0..50).map(|id| lookup(&store, spec, id)).collect()).collect()
}

fn removed_files(root: &Path) -> Vec<Value> {
    let files = ["other", "other-wal", "other-shm", "other-open-failures", "db_sqlite"].map(|name| root.join(name));
    files.iter().for_each(|path| fs::write(path, "2").expect("file"));
    remove_database_files(&files[0].to_string_lossy());
    files.iter().map(|path| json!(path.exists())).collect()
}

fn refused_open(root: &Path) -> Vec<Value> {
    let path = root.join("db_sqlite");
    fs::create_dir_all(&path).expect("directory");
    match Connection::open(&path.to_string_lossy(), false) {
        Ok(_) => vec![json!("success")],
        Err(error) => vec![json!("failure"), json!(error.code), json!(error.system_errno)],
    }
}

fn plain_for_others(path: &str) -> Vec<Value> {
    let created = open(path, "owner", None, &mut ());
    if let Ok(store) = &created {
        store.begin().expect("begin");
        store.set(NUMBERED_ROWS, &5i64.to_be_bytes(), &[5, 5]);
        store.commit().expect("commit");
    }
    let is_created = created.is_ok();
    drop(created);
    let other = |remove_on_error, encryption| {
        let options =
            Options { is_temporary: true, is_read_only: false, use_caches: false, remove_on_error, encryption };
        ValueBox::open(path, options)
    };
    let is_refused = other(true, Some(encryption(3, None))).is_err();
    let reader = other(false, None);
    let value = reader.as_ref().ok().and_then(|store| store.get(NUMBERED_ROWS, &5i64.to_be_bytes()));
    vec![json!(is_created), json!(is_refused), json!(reader.is_ok()), json!(value.unwrap_or_default())]
}

pub fn run(directory: &str, name: &str) -> Vec<Value> {
    let root = Path::new(directory).join(name);
    fs::create_dir_all(&root).expect("directory");
    let rotation = Rotation { directory, root };
    match name {
        "rot_non_owners" => {
            let path = rotation.create("shared", Some(old()));
            let page = || hex(&fs::read(database(&path)).expect("database")[..PAGE]);
            let before = page();
            let read = |mode, encryption| all_rows(open(&path, mode, Some(encryption), &mut ()));
            let reads =
                [read("reader", unforced(rotating())), read("temporary", rotating()), read("nonOwner", rotating())];
            let after = [key_state(&path, &rotating()), json!(before), json!(page())];
            reads.into_iter().chain(after).collect()
        }
        "rot_failure_every_step" => {
            STEPS.iter().flat_map(|step| [false, true].map(|is_plain| rotation.failed_step(step, is_plain))).collect()
        }
        "rot_blocked_by_reader" => {
            let path = rotation.create("shared", Some(old()));
            let reader = open(&path, "reader", Some(unforced(rotating())), &mut ()).expect("the reader opens");
            let before = rotation_rows(&reader, 1, ROW_COUNT);
            let blocked = [change(&path, &rotating()), key_state(&path, &rotating())];
            let after = rotation_rows(&reader, 1, ROW_COUNT);
            drop(reader);
            let changed = change(&path, &rotating());
            let [blocked, state] = blocked;
            vec![before, blocked, state, after, changed, all_rows(Ok(owner(&path, Some(new()))))]
        }
        "rot_probe_migrate" => rotation.every_state(),
        "rot_owner_straddle" => rotation.race(Duration::from_millis(300)),
        "rot_owner_long_hold" => rotation.race(Duration::from_secs(11)),
        "rot_binary_compact_tables" => rotation.other_tables(),
        "rot_empty_direct" => {
            let path = rotation.path("empty");
            let mut recorder = Recorder::default();
            populate(&open(&path, "owner", Some(new()), &mut recorder).expect("the owner opens"), 1);
            let header = hex(&fs::read(database(&path)).expect("database")[..16]);
            let rows = all_rows(Ok(owner(&path, Some(new()))));
            vec![json!(recorder.steps), key_state(&path, &new()), json!(header), rows]
        }
        "rot_readonly_rollback" => {
            let path = rotation.create("rollback", Some(old()));
            let connection = raw(&path, &old());
            let is_switched = connection.execute("PRAGMA journal_mode=DELETE").is_ok();
            let is_closed = connection.close().is_ok();
            let rows = all_rows(open(&path, "reader", Some(unforced(rotating())), &mut ()));
            vec![json!(is_switched), json!(is_closed), rows[0].clone(), rows[1].clone()]
        }
        "rot_low_disk_space" => [false, true].map(|is_plaintext| rotation.low_space(is_plaintext)).to_vec(),
        "rot_garbage_file" => {
            let path = rotation.garbage();
            let content = || json!(fs::read(database(&path)).ok().map(|bytes| hex(&bytes)));
            let mut reads = vec![key_state(&path, &rotating()), change(&path, &rotating()), content()];
            let is_opened = open(&path, "reader", Some(unforced(rotating())), &mut ()).is_ok();
            reads.extend([json!(is_opened), content()]);
            let store = owner(&path, Some(rotating()));
            populate(&store, 1);
            reads.push(all_rows(Ok(store)));
            reads.push(key_state(&path, &rotating()));
            reads
        }
        "rot_probe_codes" => rotation.all_codes(),
        "rot_probe_wal_sizes" => [16 * 1024, 1024 * 1024].map(|target| rotation.wal_sizes(target)).to_vec(),
        "rot_probe_quiet_timing" => rotation.quiet_probes(),
        "rot_torn_page_one" => rotation.torn_page(),
        "rot_partial_ckpt_enc" => rotation.encrypted_checkpoint(),
        "rot_partial_ckpt_plain" => rotation.plain_checkpoint(),
        "rot_readonly_non_forcing" => {
            let plain = rotation.create("plain", None);
            let rows = all_rows(open(&plain, "reader", Some(unforced(new())), &mut ()));
            let is_opened = open(&plain, "reader", Some(new()), &mut ()).is_ok();
            let encrypted = rotation.create("encrypted", Some(new()));
            let after = all_rows(open(&encrypted, "reader", Some(unforced(new())), &mut ()));
            vec![rows, json!(is_opened), key_state(&plain, &new()), after]
        }
        "rot_progress_before_export" => rotation.progress(),
        "rot_ext_no_rewrite_plain" => {
            let check = |(index, mode)| {
                let path = rotation.create(mode, None);
                let keep = |stage| rotation.keep(&database(&path), &format!("p2mb84-{index}-db-{stage}"));
                let before = keep("before");
                let rows = all_rows(open(&path, mode, Some(unforced(new())), &mut ()));
                json!([rows, before, keep("after"), key_state(&path, &new())])
            };
            ["nonOwner", "temporary"].into_iter().enumerate().map(check).collect()
        }
        "sql_exists_layouts" => layouts(),
        "sql_exists_interleaved" => interleaved(),
        "rec_transient_codes" => {
            let classify = |codes: &[i32]| codes.iter().map(|code| json!(sqlite::is_transient(*code))).collect();
            vec![classify(&[5, 6, 10, 10 | 2 << 8, 14, 15, 7, 13, 9]), classify(&[0, 100, 101, 1, 11, 26])]
        }
        "rec_remove_set" => removed_files(&rotation.root),
        "rec_open_errno" => refused_open(&rotation.root),
        "rec_non_owner_plaintext" => plain_for_others(&rotation.path("plain")),
        name => unsupported(name),
    }
}

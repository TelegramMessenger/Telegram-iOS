use std::fs::{self, File};
use std::io::{Read, Seek, SeekFrom, Write};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

use postbox_core::key_probe::{first_page_status, main_file_status, probe_key, KeyProbe, KeyState};
use postbox_core::reencryption::{export_directory, migrate, OpenObserver, Step};
use postbox_core::value_box::{open_connection, remove_database_files, Encryption, OpenFailure, TableSpec, ValueBox};
use postbox_sqlite::{self as sqlite, Connection};
use serde_json::{json, Value};

use super::{
    cipher, copy_directory, encryption, execute, exists, migration, open, owner, rotation_rows, state, Recorder,
    NUMBERED_ROWS, TEXTS,
};
use crate::hex;

const ROW_COUNT: i64 = 300;
const PAGE_SIZE: usize = 4096;
const WAL_HEADER: usize = 32;
const FRAME_HEADER: usize = 24;
const NO_DATABASE: &[u8] = b"not a databas";
const STEPS: [Step; 10] = [
    Step::SourceOpened,
    Step::Checkpointed,
    Step::Exclusive,
    Step::ExportPrepared,
    Step::Exported,
    Step::Verified,
    Step::SourceSidecarsRemoved,
    Step::Renamed,
    Step::SourceClosed,
    Step::CleanedUp,
];

struct Folder<'a> {
    directory: &'a str,
    root: String,
}

type Check = fn(&Folder) -> Vec<Value>;

pub fn check(directory: &str, name: &str) -> Option<Vec<Value>> {
    let run: Check = match name {
        "rec_transient_codes" => transient_codes,
        "rec_remove_set" => removed_files,
        "rec_open_errno" => failed_open,
        "rec_non_owner_plaintext" => temporary_with_key,
        "rot_non_owners" => non_owners,
        "rot_failure_every_step" => failure_at_every_step,
        "rot_blocked_by_reader" => blocked_by_reader,
        "rot_probe_migrate" => probe_and_migrate,
        "rot_owner_straddle" => |folder| raced_by_owner(folder, Duration::from_millis(300)),
        "rot_owner_long_hold" => |folder| raced_by_owner(folder, Duration::from_secs(11)),
        "rot_binary_compact_tables" => table_kinds,
        "rot_empty_direct" => new_database,
        "rot_readonly_rollback" => rollback_mode,
        "rot_low_disk_space" => low_disk_space,
        "rot_garbage_file" => no_database,
        "rot_probe_codes" => probe_codes,
        "rot_probe_wal_sizes" => wal_sizes,
        "rot_probe_quiet_timing" => quiet_timing,
        "rot_torn_page_one" => torn_first_page,
        "rot_partial_ckpt_enc" => partial_checkpoint_encrypted,
        "rot_partial_ckpt_plain" => partial_checkpoint_plain,
        "rot_readonly_non_forcing" => read_only_without_force,
        "rot_progress_before_export" => progress_before_export,
        "rot_ext_no_rewrite_plain" => plaintext_kept,
        _ => return None,
    };
    let root = format!("{directory}/{name}");
    fs::create_dir(&root).expect("folder");
    let reads = run(&Folder { directory, root });
    fs::remove_dir_all(format!("{directory}/{name}")).expect("remove");
    Some(reads)
}

impl Folder<'_> {
    fn path(&self, name: &str) -> String {
        format!("{}/{name}", self.root)
    }

    fn filled(&self, name: &str, encryption: Option<Encryption>) -> String {
        let path = self.path(name);
        fill(&owner(&path, encryption), 1);
        path
    }

    fn with_file(&self, name: &str, contents: &[u8]) -> String {
        let path = self.path(name);
        fs::create_dir(&path).and_then(|()| fs::write(database(&path), contents)).expect("file");
        path
    }

    fn snapshot(&self, path: &str, name: String) -> Value {
        let Ok(contents) = fs::read(path) else { return Value::Null };
        fs::write(format!("{}/{name}", self.directory), contents).expect("snapshot");
        json!(name)
    }

    fn snapshots(&self, path: &str, name: &str, stage: &str) -> Value {
        json!(["", "-wal"].map(|suffix| self.snapshot(&format!("{path}{suffix}"), format!("{name}{suffix}-{stage}"))))
    }

    fn partial_checkpoint(&self, encryption: Option<Encryption>) -> (String, i64) {
        let path = self.filled("live", encryption.clone());
        let store = owner(&path, encryption);
        let mut next = ROW_COUNT + 1;
        for table in 0..40 {
            store.begin().expect("begin");
            store.set(TableSpec::int64(3000 + table), &1_i64.to_be_bytes(), &row(i64::from(table)));
            for number in next..next + 40 {
                store.set(NUMBERED_ROWS, &number.to_be_bytes(), &[number as u8; 1000]);
            }
            next += 40;
            store.commit().expect("commit");
        }
        let crashed = self.path("crashed");
        copy_directory(&path, &crashed);
        let first_page = last_frame(&format!("{}-wal", database(&crashed)), 1);
        overwrite(&database(&crashed), 0, &first_page);
        (crashed, next - 1)
    }
}

fn database(path: &str) -> String {
    format!("{path}/db_sqlite")
}

fn relaxed(current: u8, previous: Option<u8>) -> Option<Encryption> {
    Some(Encryption { force_if_not_set: false, ..encryption(current, previous) })
}

fn rotated() -> Encryption {
    encryption(0x22, Some(0x11))
}

fn row(number: i64) -> Vec<u8> {
    (0..64).map(|offset: i64| (offset * 31 + number) as u8).collect()
}

fn fill(store: &ValueBox, from: i64) {
    store.begin().expect("begin");
    for number in from..from + ROW_COUNT {
        store.set(NUMBERED_ROWS, &number.to_be_bytes(), &row(number));
    }
    store.text_set(TEXTS, "c", &format!("item{from}"), &format!("rotation keeps search {from}"), "");
    store.commit().expect("commit");
}

fn filled_rows(store: Result<ValueBox, OpenFailure>) -> Value {
    json!(store.ok().map(|store| rotation_rows(&store, 1..=ROW_COUNT)))
}

fn row_count(store: &ValueBox, last: i64) -> usize {
    (1..=last).filter(|number| store.get(NUMBERED_ROWS, &number.to_be_bytes()).is_some()).count()
}

fn wal_length(path: &str) -> u64 {
    fs::metadata(format!("{}-wal", database(path))).map_or(0, |metadata| metadata.len())
}

fn contents(path: &str) -> Value {
    json!(fs::read(database(path)).ok().map(|contents| hex(&contents)))
}

fn beginning(path: &str, length: u64) -> Value {
    let mut bytes = Vec::new();
    File::open(database(path)).expect("database").take(length).read_to_end(&mut bytes).expect("header");
    json!(hex(&bytes))
}

fn overwrite(path: &str, offset: u64, contents: &[u8]) {
    let mut file = File::options().write(true).open(path).expect("database");
    file.seek(SeekFrom::Start(offset)).and_then(|_| file.write_all(contents)).expect("write");
}

fn last_frame(path: &str, page: u32) -> Vec<u8> {
    let wal = fs::read(path).expect("WAL");
    let (frames, _) = wal[WAL_HEADER..].as_chunks::<{ FRAME_HEADER + PAGE_SIZE }>();
    let frame = frames.iter().rfind(|frame| frame[..4] == page.to_be_bytes()).expect("frame");
    frame[FRAME_HEADER..].to_vec()
}

fn keyed(path: &str, seed: u8) -> Connection {
    open_connection(&database(path), false, Some(&cipher(seed))).expect("the connection opens")
}

fn key_state(path: &str, encryption: &Encryption) -> Value {
    state(probe_key(path, encryption).state)
}

fn is_mismatch(code: Option<i32>) -> Value {
    json!(code.map(|code| sqlite::primary_code(code) == sqlite::NOTADB))
}

fn codes(probe: &KeyProbe) -> Value {
    json!([state(probe.state), probe.plaintext_code, probe.current_code, probe.previous_code])
}

fn all_codes(path: &str) -> Value {
    let wrong = probe_key(path, &encryption(0x22, Some(0x33)));
    let probe = |current, previous| codes(&probe_key(path, &encryption(current, previous)));
    json!([
        codes(&wrong),
        probe(0x22, None),
        probe(0x22, Some(0x11)),
        probe(0x11, None),
        is_mismatch(wrong.current_code)
    ])
}

fn migrated(path: &str, encryption: &Encryption, observer: &mut dyn OpenObserver) -> Value {
    migration(migrate(path, encryption, observer), state)
}

fn transient_codes(_: &Folder) -> Vec<Value> {
    let transient = [
        sqlite::BUSY,
        sqlite::LOCKED,
        sqlite::IOERR,
        sqlite::IOERR | 2 << 8,
        sqlite::CANTOPEN,
        sqlite::PROTOCOL,
        sqlite::NOMEM,
        sqlite::FULL,
        sqlite::INTERRUPT,
    ];
    let verdicts = [sqlite::OK, 100, 101, sqlite::ERROR, sqlite::CORRUPT, sqlite::NOTADB];
    vec![json!(transient.map(sqlite::is_transient)), json!(verdicts.map(sqlite::is_transient))]
}

fn removed_files(folder: &Folder) -> Vec<Value> {
    let paths = ["other", "other-wal", "other-shm", "other-open-failures", "db_sqlite"].map(|name| folder.path(name));
    paths.iter().for_each(|path| fs::write(path, "2").expect("file"));
    remove_database_files(&paths[0]);
    paths.iter().map(|path| json!(exists(path))).collect()
}

fn failed_open(folder: &Folder) -> Vec<Value> {
    match open_connection(&folder.root, false, None) {
        Err(OpenFailure::CannotOpen { code, system_errno }) => vec![json!("failure"), json!(code), json!(system_errno)],
        _ => vec![json!("success")],
    }
}

fn temporary_with_key(folder: &Folder) -> Vec<Value> {
    let path = folder.path("store");
    let number = 5_i64.to_be_bytes();
    let first = open(&path, "owner", None, &mut ()).ok();
    let is_opened = first.as_ref().is_some_and(|store| {
        store.set(NUMBERED_ROWS, &number, &[5, 5]);
        store.exists(NUMBERED_ROWS, &number)
    });
    drop(first);
    let is_refused = open(&path, "temporary", Some(encryption(3, None)), &mut ()).is_err();
    let reader = open(&path, "temporary", None, &mut ()).ok();
    let value = reader.as_ref().and_then(|reader| reader.get(NUMBERED_ROWS, &number));
    vec![json!(is_opened), json!(is_refused), json!(reader.is_some()), json!(value.unwrap_or_default())]
}

fn non_owners(folder: &Folder) -> Vec<Value> {
    let path = folder.filled("store", Some(encryption(0x11, None)));
    let before = beginning(&path, PAGE_SIZE as u64);
    let rows = |mode, encryption| filled_rows(open(&path, mode, encryption, &mut ()));
    vec![
        rows("reader", relaxed(0x22, Some(0x11))),
        rows("temporary", Some(rotated())),
        rows("nonOwner", Some(rotated())),
        key_state(&path, &rotated()),
        before,
        beginning(&path, PAGE_SIZE as u64),
    ]
}

fn failure_at_every_step(folder: &Folder) -> Vec<Value> {
    let failure = |failing: Step, source: Option<Encryption>| {
        let name = if source.is_some() { "previous" } else { "plaintext" };
        let path = folder.filled(&format!("{}-{name}", failing.name()), source);
        let mut injected = None;
        let mut recorder = Recorder::hooked(|step| {
            let fails = step == failing;
            injected = fails.then_some(step.name()).or(injected);
            !fails
        });
        let store = open(&path, "owner", Some(rotated()), &mut recorder).expect("the owner opens");
        drop(recorder);
        let first_rows = rotation_rows(&store, 1..=ROW_COUNT);
        fill(&store, 1000);
        drop(store);
        let key = key_state(&path, &rotated());
        let has_export = exists(&export_directory(&database(&path)));
        let next = owner(&path, Some(rotated()));
        let rows = [1, 1000].map(|from| rotation_rows(&next, from..=from + ROW_COUNT - 1));
        drop(next);
        json!([name, injected, first_rows, key, has_export, rows[0], rows[1], key_state(&path, &rotated())])
    };
    STEPS.iter().flat_map(|step| [Some(encryption(0x11, None)), None].map(|source| failure(*step, source))).collect()
}

fn blocked_by_reader(folder: &Folder) -> Vec<Value> {
    let path = folder.filled("store", Some(encryption(0x11, None)));
    let reader = open(&path, "reader", relaxed(0x22, Some(0x11)), &mut ()).expect("the reader opens");
    let before = rotation_rows(&reader, 1..=ROW_COUNT);
    let blocked = migrated(&path, &rotated(), &mut ());
    let key = key_state(&path, &rotated());
    let after = rotation_rows(&reader, 1..=ROW_COUNT);
    drop(reader);
    let retried = migrated(&path, &rotated(), &mut ());
    vec![before, blocked, key, after, retried, filled_rows(open(&path, "owner", Some(encryption(0x22, None)), &mut ()))]
}

fn probe_and_migrate(folder: &Folder) -> Vec<Value> {
    let key = |path: &str| key_state(path, &rotated());
    let migrate = |path: &str| migrated(path, &rotated(), &mut ());
    let rows = |path: &str, seed| filled_rows(open(path, "owner", Some(encryption(seed, None)), &mut ()));
    let missing = folder.path("missing");
    let mut reads = vec![key(&missing), migrate(&missing), json!(exists(&database(&missing)))];
    let plain = folder.filled("plain", None);
    let kept = [key(&plain), migrated(&plain, &relaxed(0x22, Some(0x11)).expect("key"), &mut ()), key(&plain)];
    reads.extend(kept);
    reads.extend([migrate(&plain), key(&plain), rows(&plain, 0x22)]);
    let previous = folder.filled("previous", Some(encryption(0x11, None)));
    reads.extend([key(&previous), key_state(&previous, &encryption(0x11, None))]);
    reads.extend([migrate(&previous), migrate(&previous), rows(&previous, 0x22)]);
    let foreign = folder.filled("foreign", Some(encryption(0x33, None)));
    let snapshot = |stage| folder.snapshot(&database(&foreign), format!("p2mb67-foreign-{stage}"));
    let before = snapshot("before");
    reads.extend([key(&foreign), migrate(&foreign), before, snapshot("after"), rows(&foreign, 0x33)]);
    reads
}

fn raced_by_owner(folder: &Folder, hold: Duration) -> Vec<Value> {
    let path = folder.filled("store", Some(encryption(0x11, None)));
    let mut racer: Option<JoinHandle<usize>> = None;
    let mut recorder = Recorder::hooked(|step| {
        if step == Step::Exclusive && racer.is_none() {
            let path = path.clone();
            racer = Some(thread::spawn(move || row_count(&owner(&path, Some(rotated())), ROW_COUNT)));
            thread::sleep(hold);
        }
        true
    });
    let result = migrated(&path, &rotated(), &mut recorder);
    drop(recorder);
    vec![result, json!(racer.map(|racer| racer.join().expect("the owner opens")))]
}

fn table_kinds(folder: &Folder) -> Vec<Value> {
    let path = folder.path("store");
    let key = |number: i32| [&i64::from(number).to_be_bytes()[..], &number.to_be_bytes()].concat();
    let tables = [TableSpec::binary(1001), TableSpec::compact(1002)];
    let writer = owner(&path, Some(encryption(0x11, None)));
    writer.begin().expect("begin");
    for number in 1..=200 {
        tables.iter().for_each(|table| writer.set(*table, &key(number), &[number as u8; 100]));
    }
    writer.commit().expect("commit");
    drop(writer);
    let reader = owner(&path, Some(rotated()));
    let found = |table: &TableSpec| (1..=200).filter(|number| reader.get(*table, &key(*number)).is_some()).count();
    let count: usize = tables.iter().map(found).sum();
    drop(reader);
    vec![json!(count), key_state(&path, &rotated())]
}

fn new_database(folder: &Folder) -> Vec<Value> {
    let path = folder.path("store");
    let current = encryption(0x22, None);
    let mut recorder = Recorder::default();
    fill(&open(&path, "owner", Some(current.clone()), &mut recorder).expect("the owner opens"), 1);
    let (key, header) = (key_state(&path, &current), beginning(&path, 16));
    vec![json!(recorder.steps), key, header, filled_rows(open(&path, "owner", Some(current), &mut ()))]
}

fn rollback_mode(folder: &Folder) -> Vec<Value> {
    let path = folder.filled("store", Some(encryption(0x11, None)));
    let connection = keyed(&path, 0x11);
    let is_switched = connection.execute("PRAGMA journal_mode=DELETE").is_ok();
    let is_closed = connection.close().is_ok();
    let rows = filled_rows(open(&path, "reader", relaxed(0x22, Some(0x11)), &mut ()));
    vec![json!(is_switched), json!(is_closed), rows[0].clone(), rows[1].clone()]
}

fn low_disk_space(folder: &Folder) -> Vec<Value> {
    let attempt = |name: &str, source: Option<Encryption>| {
        let path = folder.filled(name, source);
        let size = fs::metadata(database(&path)).expect("database").len();
        let mut recorder = Recorder { space: Some(size + (32 << 20)), ..Recorder::default() };
        let rows = filled_rows(open(&path, "owner", Some(rotated()), &mut recorder));
        let refused = migrated(&path, &rotated(), &mut recorder);
        let key = key_state(&path, &rotated());
        let has_export = exists(&export_directory(&database(&path)));
        let mut roomy = Recorder { space: Some(size + (128 << 20)), ..Recorder::default() };
        let retried = migrated(&path, &rotated(), &mut roomy);
        let reopened = filled_rows(open(&path, "owner", Some(encryption(0x22, None)), &mut ()));
        json!([rows, refused, recorder.steps, key, has_export, retried, reopened])
    };
    vec![attempt("previous", Some(encryption(0x11, None))), attempt("plaintext", None)]
}

fn no_database(folder: &Folder) -> Vec<Value> {
    let path = folder.with_file("store", NO_DATABASE);
    let mut reads = vec![key_state(&path, &rotated()), migrated(&path, &rotated(), &mut ()), contents(&path)];
    let is_read = open(&path, "reader", relaxed(0x22, Some(0x11)), &mut ()).is_ok();
    reads.extend([json!(is_read), contents(&path)]);
    let store = owner(&path, Some(rotated()));
    fill(&store, 1);
    reads.push(filled_rows(Ok(store)));
    reads.push(key_state(&path, &rotated()));
    reads
}

fn probe_codes(folder: &Folder) -> Vec<Value> {
    let probe = |path: &str| probe_key(path, &rotated());
    let results = [
        sqlite::NOTADB,
        sqlite::OK,
        sqlite::CORRUPT,
        8,
        sqlite::IOERR,
        sqlite::IOERR | 2 << 8,
        sqlite::BUSY,
        sqlite::CANTOPEN,
        sqlite::ERROR,
    ];
    let missing = codes(&probe(&folder.path("missing")));
    let garbage = folder.with_file("garbage", NO_DATABASE);
    let garbage_codes = codes(&probe(&garbage));

    let previous = folder.filled("previous", Some(encryption(0x11, None)));
    let file = database(&previous);
    let before = folder.snapshot(&file, "p2mb76-previous-before".to_owned());
    let previous_codes = codes(&probe(&previous));
    let key = key_state(&previous, &rotated());
    let after = folder.snapshot(&file, "p2mb76-previous-after".to_owned());
    let sides = ["-wal", "-shm"].map(|suffix| exists(&format!("{file}{suffix}")));

    let corrupt = folder.filled("corrupt", Some(encryption(0x11, None)));
    let connection = keyed(&corrupt, 0x11);
    execute(&connection, "PRAGMA writable_schema=ON");
    execute(&connection, "UPDATE sqlite_master SET sql='CREATE TABLE broken(' WHERE type='table'");
    execute(&connection, "PRAGMA writable_schema=OFF");
    drop(connection);
    let corrupt_before = folder.snapshot(&database(&corrupt), "p2mb76-corrupt-before".to_owned());
    let broken = probe(&corrupt);
    let corrupt_after = folder.snapshot(&database(&corrupt), "p2mb76-corrupt-after".to_owned());

    let busy = folder.filled("busy", Some(encryption(0x11, None)));
    let holder = keyed(&busy, 0x11);
    execute(&holder, "PRAGMA journal_mode=DELETE");
    execute(&holder, "PRAGMA locking_mode=EXCLUSIVE");
    execute(&holder, "BEGIN EXCLUSIVE");
    let start = Instant::now();
    let busy_codes = codes(&probe(&busy));
    let elapsed = start.elapsed().as_secs_f64();
    execute(&holder, "COMMIT");
    drop(holder);

    vec![
        json!(results.map(|code| json!([code, is_mismatch(Some(code))]))),
        missing,
        garbage_codes,
        contents(&garbage),
        json!([previous_codes, key, before, after, sides[0], sides[1]]),
        json!([
            codes(&broken),
            is_mismatch(broken.previous_code),
            broken.previous_code.map(sqlite::is_transient),
            corrupt_before,
            corrupt_after
        ]),
        json!([elapsed, busy_codes, sqlite::is_transient(sqlite::BUSY)]),
        codes(&probe(&busy)),
    ]
}

fn wal_sizes(folder: &Folder) -> Vec<Value> {
    let observe = |target: u64| {
        let path = folder.path(&format!("live-{target}"));
        let store = owner(&path, Some(encryption(0x11, None)));
        let mut count = 0_i64;
        while wal_length(&path) < target {
            store.begin().expect("begin");
            for number in count + 1..=count + 50 {
                store.set(NUMBERED_ROWS, &number.to_be_bytes(), &[number as u8; 512]);
            }
            count += 50;
            store.commit().expect("commit");
        }
        let live = all_codes(&path);
        let crashed = folder.path(&format!("crashed-{target}"));
        copy_directory(&path, &crashed);
        drop(store);
        let snapshots = |stage| folder.snapshots(&database(&crashed), &format!("p2mb77-{target}-db"), stage);
        let before = snapshots("before");
        let crashed_codes = all_codes(&crashed);
        let after = snapshots("after");
        let wal_only = folder.with_file(&format!("wal-{target}"), &[]);
        let wal = |path: &str| format!("{}-wal", database(path));
        fs::copy(wal(&crashed), wal(&wal_only)).expect("copy");
        let wal_codes = codes(&probe_key(&wal_only, &rotated()));
        let rows = row_count(&owner(&crashed, Some(encryption(0x11, None))), count);
        json!([live, before, crashed_codes, after, wal_codes, wal_length(&path), all_codes(&path), rows, count])
    };
    vec![observe(16 << 10), observe(1 << 20)]
}

fn quiet_timing(folder: &Folder) -> Vec<Value> {
    let path = folder.filled("store", Some(encryption(0x11, None)));
    let garbage = folder.with_file("garbage", NO_DATABASE);
    let fastest = |path: &str, encryption: Encryption| {
        let mut probe = probe_key(path, &encryption);
        let mut run = || {
            let start = Instant::now();
            probe = probe_key(path, &encryption);
            start.elapsed()
        };
        let best = (0..5).map(|_| run()).min().expect("time");
        json!([state(probe.state), probe.current_code, probe.previous_code, best.as_secs_f64()])
    };
    vec![
        fastest(&path, encryption(0x11, None)),
        fastest(&path, rotated()),
        fastest(&path, encryption(0x22, Some(0x33))),
        fastest(&garbage, encryption(0x22, Some(0x33))),
    ]
}

fn torn_first_page(folder: &Folder) -> Vec<Value> {
    let path = folder.path("store");
    let store = owner(&path, Some(encryption(0x11, None)));
    let write = |from: i64| {
        store.begin().expect("begin");
        for number in from..from + 1500 {
            store.set(NUMBERED_ROWS, &number.to_be_bytes(), &[number as u8; 200]);
        }
        store.commit().expect("commit");
    };
    write(1);
    store.checkpoint();
    write(1501);
    let crashed = folder.path("crashed");
    copy_directory(&path, &crashed);
    let length = wal_length(&crashed);
    overwrite(&database(&crashed), 2048, &[0xa5; 2048]);
    let probe = |current, previous| probe_key(&crashed, &encryption(current, previous));
    let previous = probe(0x22, Some(0x11));
    let without_wal = folder.with_file("without-wal", &fs::read(database(&crashed)).expect("database"));
    let mut reads = vec![json!(length), codes(&previous), is_mismatch(previous.previous_code)];
    reads.extend([codes(&probe(0x11, None)), codes(&probe(0x22, Some(0x33)))]);
    reads.push(codes(&probe_key(&without_wal, &encryption(0x11, None))));
    let reader = open(&crashed, "reader", relaxed(0x11, None), &mut ()).expect("the reader opens");
    reads.push(json!(row_count(&reader, 3000)));
    reads
}

fn partial_checkpoint_encrypted(folder: &Folder) -> Vec<Value> {
    let (path, count) = folder.partial_checkpoint(Some(encryption(0x11, None)));
    let file = database(&path);
    let mut reads = vec![json!(main_file_status(&file, Some(&cipher(0x11))))];
    reads.push(json!(first_page_status(&file, &cipher(0x11))));
    let before = folder.snapshots(&file, "p2mb80-db", "before");
    reads.extend(
        [(0x11, None), (0x22, Some(0x11)), (0x22, Some(0x33))]
            .map(|(current, previous)| codes(&probe_key(&path, &encryption(current, previous)))),
    );
    reads.extend([before, folder.snapshots(&file, "p2mb80-db", "after")]);
    let without_wal = folder.with_file("without-wal", &fs::read(&file).expect("database"));
    let damaged = probe_key(&without_wal, &encryption(0x11, None));
    reads.extend([codes(&damaged), is_mismatch(damaged.current_code), migrated(&path, &rotated(), &mut ())]);
    reads.push(key_state(&path, &encryption(0x22, None)));
    reads.push(json!(row_count(&owner(&path, Some(encryption(0x22, None))), count)));
    reads
}

fn partial_checkpoint_plain(folder: &Folder) -> Vec<Value> {
    let (path, count) = folder.partial_checkpoint(None);
    let file = database(&path);
    let snapshots = |stage: &str| {
        let sources = [file.clone(), format!("{file}-wal")];
        let copy = |(index, source): (usize, &String)| folder.snapshot(source, format!("p2mb81-{stage}-{index}"));
        json!(sources.iter().enumerate().map(copy).collect::<Vec<_>>())
    };
    let main = main_file_status(&file, None);
    let before = snapshots("before");
    let probe = probe_key(&path, &rotated());
    let after = snapshots("after");
    let without_wal = folder.with_file("without-wal", &fs::read(&file).expect("database"));
    let encrypted = folder.filled("encrypted", Some(encryption(0x11, None)));
    let writer = owner(&encrypted, Some(encryption(0x11, None)));
    fill(&writer, 1000);
    let (length, wrong) = (wal_length(&encrypted), key_state(&encrypted, &encryption(0x22, Some(0x33))));
    drop(writer);
    vec![
        json!(main),
        state(probe.state),
        json!(probe.plaintext_code),
        before,
        after,
        key_state(&without_wal, &encryption(0x22, None)),
        json!(length),
        wrong,
        json!(row_count(&owner(&path, None), count)),
        json!(count),
    ]
}

fn read_only_without_force(folder: &Folder) -> Vec<Value> {
    let plain = folder.filled("plain", None);
    let read = |path: &str, encryption| open(path, "readOnly", encryption, &mut ());
    let rows = filled_rows(read(&plain, relaxed(0x22, None)));
    let is_forced = read(&plain, Some(encryption(0x22, None))).is_ok();
    let key = key_state(&plain, &encryption(0x22, None));
    let encrypted = folder.filled("encrypted", Some(encryption(0x22, None)));
    vec![rows, json!(is_forced), key, filled_rows(read(&encrypted, relaxed(0x22, None)))]
}

struct ProgressWatch<'a> {
    path: &'a str,
    calls: Vec<i64>,
    first: Option<(KeyState, Value)>,
}

impl OpenObserver for ProgressWatch<'_> {
    fn progress(&mut self, value: f32) {
        let path = self.path;
        let look = || (probe_key(path, &encryption(0x22, None)).state, beginning(path, 92));
        self.first.get_or_insert_with(look);
        self.calls.push(value as i64);
    }
}

fn progress_before_export(folder: &Folder) -> Vec<Value> {
    let path = folder.filled("store", None);
    let current = encryption(0x22, None);
    let before = key_state(&path, &current);
    let mut watch = ProgressWatch { path: &path, calls: Vec::new(), first: None };
    let rows = filled_rows(open(&path, "owner", Some(current.clone()), &mut watch));
    let (key, header) = watch.first.expect("progress");
    vec![before, rows, json!(watch.calls), state(key), header, key_state(&path, &current)]
}

fn plaintext_kept(folder: &Folder) -> Vec<Value> {
    let open_plain = |(index, mode): (usize, &str)| {
        let path = folder.filled(mode, None);
        let snapshot = |stage| folder.snapshot(&database(&path), format!("p2mb84-{index}-db-{stage}"));
        let before = snapshot("before");
        let rows = filled_rows(open(&path, mode, relaxed(0x22, None), &mut ()));
        json!([rows, before, snapshot("after"), key_state(&path, &encryption(0x22, None))])
    };
    ["nonOwner", "temporary"].into_iter().enumerate().map(open_plain).collect()
}

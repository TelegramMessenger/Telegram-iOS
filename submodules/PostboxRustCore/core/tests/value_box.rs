use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::PathBuf;
use std::{env, fs, process};

use postbox_core::reencryption::OpenObserver;
use postbox_core::value_box::{open_connection, CipherKey, Encryption, OpenFailure, Options, TableSpec, ValueBox};

const TABLE: TableSpec = TableSpec::binary(5);

fn try_open(folder: &str) -> Result<ValueBox, OpenFailure> {
    let options =
        Options { is_temporary: false, is_read_only: false, use_caches: true, remove_on_error: true, encryption: None };
    ValueBox::open(folder, options)
}

fn open(folder: &str) -> ValueBox {
    try_open(folder).unwrap()
}

fn count(store: &ValueBox) -> usize {
    let mut count = 0;
    store.scan(TABLE, |_, _| {
        count += 1;
        true
    });
    count
}

#[test]
fn a_damaged_database_is_empty_after_the_next_start() {
    let folder = env::temp_dir().join(format!("postbox-damaged-{}", process::id()));
    let (path, database) = (folder.to_str().unwrap(), folder.join("db_sqlite"));
    let store = open(path);
    store.begin().unwrap();
    (0..300_u32).for_each(|row| store.set(TABLE, &row.to_be_bytes(), &[7; 3000]));
    store.commit().unwrap();
    store.vacuum();
    assert_eq!(count(&store), 300);
    drop(store);

    let mut bytes = fs::read(&database).unwrap();
    let half = bytes.len() / 2;
    bytes[half..].fill(0xff);
    fs::write(&database, bytes).unwrap();
    let store = open(path);
    assert!(catch_unwind(AssertUnwindSafe(|| count(&store))).is_err());
    drop(store);

    assert_eq!(count(&open(path)), 0);
    fs::remove_dir_all(folder).unwrap();
}

#[test]
fn a_database_damaged_where_opening_reads_is_empty_after_the_next_start() {
    let folder = env::temp_dir().join(format!("postbox-damaged-start-{}", process::id()));
    let (path, database) = (folder.to_str().unwrap(), folder.join("db_sqlite"));
    let store = open(path);
    store.set(TABLE, &[1], &[7; 3000]);
    store.vacuum();
    drop(store);

    let mut bytes = fs::read(&database).unwrap();
    let page = usize::from(u16::from_be_bytes([bytes[16], bytes[17]]));
    bytes[page..2 * page].fill(0xff);
    fs::write(&database, bytes).unwrap();
    assert!(matches!(try_open(path), Err(OpenFailure::Setup(_))));

    assert_eq!(count(&open(path)), 0);
    fs::remove_dir_all(folder).unwrap();
}

#[test]
fn a_database_keeps_its_tables_after_an_interrupted_first_start() {
    let folder = env::temp_dir().join(format!("postbox-interrupted-{}", process::id()));
    let key = CipherKey { key: [1; 32], salt: [2; 16] };
    let table = TableSpec::binary(35);
    for _ in 0..20 {
        fs::create_dir_all(&folder).unwrap();
        let first = open_connection(folder.join("db_sqlite").to_str().unwrap(), false, Some(&key)).ok().unwrap();
        first.execute("PRAGMA journal_mode=WAL").unwrap();
        drop(first);
        let start = || {
            let encryption = Encryption { force_if_not_set: true, current: key.clone(), previous: None };
            let options = Options {
                is_temporary: false,
                is_read_only: false,
                use_caches: true,
                remove_on_error: true,
                encryption: Some(encryption),
            };
            ValueBox::open(folder.to_str().unwrap(), options).ok().unwrap()
        };
        start().set(table, b"key", b"value");
        assert_eq!(start().get(table, b"key").as_deref(), Some(&b"value"[..]));
        fs::remove_dir_all(&folder).unwrap();
    }
}

struct Replacement {
    from: PathBuf,
    to: PathBuf,
}

impl OpenObserver for Replacement {
    fn key_rejected(&mut self) {
        fs::rename(&self.from, &self.to).unwrap();
    }
}

#[test]
fn a_database_that_gets_its_new_key_while_the_owner_opens_it_keeps_its_rows() {
    let folder = env::temp_dir().join(format!("postbox-replaced-{}", process::id()));
    let [old, new] = [0x11, 0x22].map(|byte| CipherKey { key: [byte; 32], salt: [byte; 16] });
    let start = |name: &str, current: &CipherKey, previous: Option<&CipherKey>, observer: &mut dyn OpenObserver| {
        let encryption = Encryption { force_if_not_set: true, current: current.clone(), previous: previous.cloned() };
        let options = Options {
            is_temporary: false,
            is_read_only: false,
            use_caches: true,
            remove_on_error: true,
            encryption: Some(encryption),
        };
        ValueBox::open_observed(folder.join(name).to_str().unwrap(), options, observer).ok().unwrap()
    };
    for (name, key) in [("store", &old), ("changed", &new)] {
        let store = start(name, key, None, &mut ());
        (0..300_u32).for_each(|row| store.set(TABLE, &row.to_be_bytes(), &[7; 100]));
    }

    let [from, to] = ["changed", "store"].map(|name| folder.join(name).join("db_sqlite"));
    let mut replacement = Replacement { from, to };
    assert_eq!(count(&start("store", &new, Some(&old), &mut replacement)), 300);
    assert!(!replacement.from.exists());
    assert_eq!(count(&start("store", &new, None, &mut ())), 300);
    fs::remove_dir_all(folder).unwrap();
}

use std::cell::Cell;
use std::fs;

use postbox_core::key_probe::probe_key;
use postbox_core::reencryption::{export_directory, migrate, Step};
use postbox_core::value_box::{Encryption, TableSpec};
use serde_json::{json, Value};

use super::{encryption, exists, migration, owner, state, Recorder};
use crate::hex;

const TABLE: TableSpec = TableSpec::binary(35);
const PAGE_SIZE: usize = 4096;

pub fn check(name: &str) -> Option<fn(&str) -> Vec<Value>> {
    Some(match name {
        "sqlite_plaintext_and_wal_headers" => headers,
        "sqlite_encrypted_header_and_ciphertext" => encrypted,
        "sqlite_reencryption_transition" => key_changes,
        _ => return None,
    })
}

fn file(folder: &str, suffix: &str, length: usize) -> Value {
    let bytes = fs::read(format!("{folder}/db_sqlite{suffix}")).expect("file");
    json!(hex(&bytes[..length.min(bytes.len())]))
}

fn store(folder: &str, encryption: Option<Encryption>, key: &[u8], value: &[u8]) {
    let store = owner(folder, encryption);
    store.begin().expect("begin");
    store.set(TABLE, key, value);
    store.commit().expect("commit");
    store.checkpoint();
}

fn headers(folder: &str) -> Vec<Value> {
    let store = owner(folder, None);
    store.begin().expect("begin");
    store.set(TABLE, b"k1", b"PLAIN_PAYLOAD_12345");
    store.commit().expect("commit");
    let wal = file(folder, "-wal", 56);
    store.checkpoint();
    vec![file(folder, "", 100), wal]
}

fn encrypted(folder: &str) -> Vec<Value> {
    store(folder, Some(encryption(0x41, None)), b"secret", b"POSTBOX_SECRET_MARKER_9876543210");
    let [wrong, right] = [0x99, 0x41].map(|seed| probe_key(folder, &encryption(seed, None)));
    vec![file(folder, "", usize::MAX), json!(wrong.current_code), json!(right.current_code), state(right.state)]
}

fn changed(folder: &str, encryption: &Encryption) -> [Value; 5] {
    let export = export_directory(&format!("{folder}/db_sqlite"));
    let (exported, verified) = (Cell::new(None), Cell::new(None));
    let mut recorder = Recorder::hooked(|step| {
        match step {
            Step::Exported => exported.set(Some(exists(&export))),
            Step::Verified => verified.set(Some(exists(&format!("{export}/db_sqlite")))),
            _ => {}
        }
        true
    });
    let result = migration(migrate(folder, encryption, &mut recorder), state);
    drop(recorder);
    [result, json!(exported.get()), json!(verified.get()), json!(exists(&export)), file(folder, "", PAGE_SIZE)]
}

fn key_changes(folder: &str) -> Vec<Value> {
    store(folder, None, b"reenc_k", &[0x12, 0x34, 0x56, 0x78, 0x9a, 0xbc, 0xde, 0xf0]);
    let plain = file(folder, "", PAGE_SIZE);
    let first = encryption(0x11, None);
    let [encrypted, is_exported, is_verified, is_left, encrypted_page] = changed(folder, &first);
    let [rotated, is_exported_again, _, is_left_again, rotated_page] = changed(folder, &encryption(0x22, Some(0x11)));
    let old_code = probe_key(folder, &first).current_code;
    let value = owner(folder, Some(encryption(0x22, None))).get(TABLE, b"reenc_k");
    vec![
        encrypted,
        rotated,
        is_exported,
        is_verified,
        is_left,
        is_exported_again,
        is_left_again,
        plain,
        encrypted_page,
        rotated_page,
        json!(old_code),
        json!(value.map(|value| hex(&value))),
    ]
}

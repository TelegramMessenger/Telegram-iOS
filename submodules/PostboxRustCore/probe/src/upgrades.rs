use std::fs;
use std::rc::Rc;

use postbox_codec::coding::Reader;
use postbox_core::host::MediaInfo;
use postbox_core::ids::{MediaId, MessageId, PeerId};
use postbox_core::metadata::MetadataTable;
use postbox_core::postbox::{Error, Postbox, Transaction, SCHEMA_VERSION};
use postbox_core::reencryption::OpenObserver;
use postbox_core::schema_upgrades::{upgrade, OLDEST_VERSION};
use postbox_core::value_box::{open_connection, Options, TableSpec, ValueBox};
use serde_json::{json, Value};

use crate::opening::{open, options, Mode};
use crate::{bytes, hex, int, key, list, long, text, unsupported, Fixtures, Probe};

const STANDALONE_UPGRADE: i32 = 21;
const OLD_MEDIA: [i32; 2] = [0x5033_4d47, 0xfa20_2314_u32 as i32];

pub fn old_media(object: &[u8]) -> Option<MediaInfo> {
    let media = Reader::new(object).object("_").filter(|media| OLD_MEDIA.contains(&media.hash))?;
    let id = media.reader().i64("i").map(|id| MediaId { namespace: 1, id });
    Some(MediaInfo { id, ..MediaInfo::default() })
}

#[derive(Default)]
pub struct Progress(Vec<f32>);

impl OpenObserver for Progress {
    fn progress(&mut self, progress: f32) {
        self.0.push(progress);
    }
}

impl Progress {
    pub fn values(&self) -> &[f32] {
        &self.0
    }

    fn basis_points(&self) -> Value {
        self.0.iter().map(|value| json!(basis_points(*value))).collect()
    }
}

fn basis_points(progress: f32) -> i64 {
    (f64::from(progress) * 10_000.0).round() as i64
}

fn table(id: &Value) -> TableSpec {
    match int(id) {
        id @ (2 | 3 | 14 | 19) => TableSpec::int64(id),
        8 => TableSpec::compact_int64(8),
        id @ (6 | 7 | 31 | 35 | 99) => TableSpec::binary(id),
        id => TableSpec::compact(id),
    }
}

pub fn store(folder: &str, options: Options) -> Option<(Rc<ValueBox>, MetadataTable)> {
    let store = Rc::new(ValueBox::open(folder, options).ok()?);
    Some((store.clone(), MetadataTable::new(store, 0)))
}

fn plain_store(folder: &str) -> (Rc<ValueBox>, MetadataTable) {
    store(folder, Options { encryption: None, ..options(Mode::NonOwner, false) }).expect("fixture store")
}

fn seed_store(folder: &str, version: &Value, client: i64, rows: &Value, is_encrypted: bool) {
    let mut options = options(Mode::Owner, true);
    options.encryption = options.encryption.filter(|_| is_encrypted);
    let (store, metadata) = store(folder, options).expect("fixture store");
    store.begin().expect("begin");
    if !version.is_null() {
        metadata.set_user_version(int(version));
    }
    metadata.set_master_client_id(client);
    for row in list(rows) {
        store.set(table(&row[0]), &key(&row[1]), &bytes(&row[2]));
    }
    store.commit().expect("commit");
}

fn query(store: &ValueBox, query: &Value) -> Value {
    let table = table(&query[0]);
    match (text(&query[1]), query.get(2).map(text)) {
        ("count", None) => json!(store.count(table)),
        ("keys", None) => {
            let mut keys = Vec::new();
            store.scan_keys(table, |key| {
                keys.push(hex(key));
                true
            });
            json!(keys)
        }
        (_, Some("exists")) => json!(store.exists(table, &key(&query[1]))),
        _ => json!(store.get(table, &key(&query[1])).map(|value| hex(&value))),
    }
}

fn state(store: &ValueBox, metadata: &MetadataTable, queries: &Value) -> Vec<Value> {
    let mut state = vec![json!(metadata.user_version()), json!(metadata.master_client_id())];
    state.extend(list(queries).iter().map(|row| query(store, row)));
    state
}

fn kind(version: i32) -> &'static str {
    if version == STANDALONE_UPGRADE {
        "standalone"
    } else {
        "inplace"
    }
}

fn is_registered(version: i32) -> bool {
    (OLDEST_VERSION..SCHEMA_VERSION).contains(&version)
}

fn run_upgrade(folder: &str, version: i32, is_committed: bool) -> (Value, Value) {
    let (store, metadata) = plain_store(folder);
    let before = json!(metadata.user_version());
    let mut progress = Progress::default();
    store.begin().expect("begin");
    upgrade(&store, &Fixtures::default(), version, &mut |value| progress.progress(value));
    if is_committed {
        store.commit().expect("commit");
    }
    (before, progress.basis_points())
}

struct Folder(String);

impl Drop for Folder {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn message(tx: &Transaction, a: &Value) -> Value {
    let peer = PeerId::from_i64(long(&a[1]) << 32 | long(&a[2]));
    let message = tx.message(MessageId { peer, namespace: int(&a[3]), id: int(&a[4]) });
    json!(message.map(|message| json!([message.index.id.id, message.index.timestamp, message.text, message.tags])))
}

fn busy_open(path: &str, mode: Mode) -> Value {
    let holder = open_connection(&format!("{path}/db/db_sqlite"), false, None).expect("lock holder");
    let run = |sql| holder.execute(sql).is_ok();
    let locked = ["PRAGMA locking_mode=EXCLUSIVE", "BEGIN IMMEDIATE", "CREATE TABLE p3mig_lock_hold (v INTEGER)"];
    let locked = locked.map(run);
    let mut progress = Progress::default();
    let outcome = if open(path, mode, false, &mut progress).is_some() { "open" } else { "error" };
    let rolled_back = run("ROLLBACK");
    json!([locked, outcome, progress.basis_points(), [rolled_back, holder.close().is_ok()]])
}

fn corrupt(path: &str, contents: &Value) {
    let file = format!("{path}/db/db_sqlite");
    fs::write(&file, bytes(contents)).expect("database file");
    for suffix in ["-wal", "-shm"] {
        let _ = fs::remove_file(format!("{file}{suffix}"));
    }
}

fn interrupted_upgrade(folder: &str, version: i32, cutoff: Option<i64>) -> ! {
    let (store, metadata) = plain_store(folder);
    let stop = |progress: Option<i64>| -> ! {
        let state = json!(["interrupted", progress, metadata.user_version(), metadata.master_client_id()]);
        println!("{state}");
        std::process::exit(77)
    };
    store.begin().expect("begin");
    upgrade(&store, &Fixtures::default(), version, &mut |value| {
        let progress = basis_points(value);
        if cutoff.is_some_and(|cutoff| progress >= cutoff) {
            stop(Some(progress));
        }
    });
    assert_eq!(cutoff, None, "the upgrade ended before it was interrupted");
    store.commit().expect("commit");
    stop(None)
}

fn file_head(path: &str, count: &Value) -> String {
    let contents = fs::read(format!("{path}/db/db_sqlite")).unwrap_or_default();
    hex(&contents[..contents.len().min(long(count) as usize)])
}

fn chain_step(path: &str, active: &mut Option<Postbox>, a: &Value) -> Result<Value, Error> {
    let database = format!("{path}/db");
    if !text(&a[0]).starts_with("tx-") {
        *active = None;
    }
    let mut transaction =
        |body: &dyn Fn(&mut Transaction) -> Value| active.as_mut().expect("open postbox").transaction(|tx| body(tx));
    Ok(match text(&a[0]) {
        "open" => {
            let mut progress = Progress::default();
            let mode = Mode::named(text(&a[1]));
            let is_encrypted = a[2].as_bool().expect("flag");
            *active = open(path, mode, is_encrypted, &mut progress);
            if let Some(postbox) = active {
                postbox.prepare(mode.is_main(), 0)?;
            }
            json!([if active.is_some() { "open" } else { "error" }, progress.basis_points()])
        }
        "tx-get-pref" => transaction(&|tx| json!(tx.preferences_entry(&key(&a[1])).map(|value| hex(&value))))?,
        "tx-put-pref" => transaction(&|tx| {
            tx.set_preferences_entry(key(&a[1]), Some(bytes(&a[2])));
            json!(true)
        })?,
        "tx-get-msg" => transaction(&|tx| message(tx, a))?,
        "close" => json!(true),
        "inspect" => {
            let mut options = options(Mode::Reader, true);
            options.encryption = options.encryption.filter(|_| a.get(2).and_then(Value::as_bool) == Some(true));
            match store(&database, options) {
                Some((store, metadata)) => Value::Array(state(&store, &metadata, &a[1])),
                None => json!(["open-failed"]),
            }
        }
        "uncommitted-upgrade" => {
            let (before, progress) = run_upgrade(&database, int(&a[1]), false);
            json!([before, progress])
        }
        "busy-open-attempt" => busy_open(path, Mode::named(text(&a[1]))),
        "corrupt-db" => {
            corrupt(path, &a[1]);
            json!(true)
        }
        "file-head" => json!(file_head(path, &a[1])),
        name => unsupported(name),
    })
}

impl Probe {
    fn upgrade_folder(&mut self) -> Folder {
        self.own_databases += 1;
        Folder(format!("{}/upgrade-{}", self.directory, self.own_databases))
    }

    pub fn upgrades(&mut self, op: &[Value]) -> Vec<Value> {
        if op.len() == 1 {
            return (OLDEST_VERSION..SCHEMA_VERSION).map(|version| json!([version, kind(version)])).collect();
        }
        let version = int(&op[1]);
        let Folder(path) = &self.upgrade_folder();
        seed_store(path, &op[1], 1234, &op[2], false);
        let (before, _) = run_upgrade(path, version, true);
        let (store, metadata) = plain_store(path);
        let mut reads = vec![json!(kind(version)), before];
        reads.extend(state(&store, &metadata, &op[3]));
        reads
    }

    pub fn migrations(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let kept = format!("{}/store", self.directory);
        match text(&op[1]) {
            "crash-seed" => {
                seed_store(&kept, &op[2], long(&op[3]), &op[4], false);
                return Ok(Vec::new());
            }
            "crash-migrate" => interrupted_upgrade(&kept, int(&op[2]), op[3].as_i64()),
            "crash-inspect" => {
                let (store, metadata) = plain_store(&kept);
                return Ok(state(&store, &metadata, &op[2]));
            }
            _ => {}
        }
        let folder = self.upgrade_folder();
        let Folder(path) = &folder;
        Ok(match text(&op[1]) {
            "registry" => (11..=26).map(|v| json!([v, is_registered(v).then(|| kind(v))])).collect(),
            "step" => {
                let version = int(&op[2]);
                if !is_registered(version) {
                    return Ok(vec![Value::Null]);
                }
                seed_store(path, &op[2], op.get(5).map_or(1234, long), &op[3], false);
                let (before, progress) = run_upgrade(path, version, true);
                let (store, metadata) = plain_store(path);
                let mut state = state(&store, &metadata, &op[4]);
                let queried = state.split_off(2);
                let mut reads = vec![json!(kind(version)), before];
                reads.append(&mut state);
                reads.extend([json!(true), progress]);
                reads.extend(queried);
                reads
            }
            "step-chain" => {
                seed_store(path, &op[2], 4242, &op[4], false);
                let steps: Vec<Value> = (int(&op[2])..int(&op[3]))
                    .map(|version| {
                        let (before, progress) = run_upgrade(path, version, true);
                        json!([before, kind(version), plain_store(path).1.user_version(), progress])
                    })
                    .collect();
                let (store, metadata) = plain_store(path);
                let mut reads = vec![json!(steps)];
                reads.extend(state(&store, &metadata, &op[5]));
                reads
            }
            "open-chain" => {
                seed_store(
                    &format!("{path}/db"),
                    &op[2],
                    7777,
                    &op[3],
                    op.get(5).and_then(Value::as_bool) == Some(true),
                );
                let mut active = None;
                list(&op[4]).iter().map(|action| chain_step(path, &mut active, action)).collect::<Result<_, _>>()?
            }
            name => unsupported(name),
        })
    }
}

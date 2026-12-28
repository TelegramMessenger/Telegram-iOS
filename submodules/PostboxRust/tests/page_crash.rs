use serde_json::{json, Value};
use std::{
    env,
    fmt::Write as _,
    fs::{self, File, OpenOptions},
    io::{Seek, SeekFrom, Write},
    path::Path,
    process::Command,
    time::Duration,
};
use tempfile::TempDir;
use wait_timeout::ChildExt;

const OLD_VERSION: u32 = 22;
const NEW_VERSION: u32 = 23;
const MASTER_CLIENT: u32 = 6318;
const HISTORY: u32 = 7;
const TAGS: u32 = 12;
const PREFERENCES: u32 = 35;
const TEMP_HISTORY: u32 = 99;
const TEMP_TAGS: u32 = 100;
const WAL_HEADER: usize = 32;
const FRAME_HEADER: usize = 24;

struct Row {
    table: u32,
    legacy_key: String,
    migrated_key: String,
    value: String,
}

impl Row {
    fn key(&self, version: u32) -> &str {
        if version == NEW_VERSION {
            &self.migrated_key
        } else {
            &self.legacy_key
        }
    }
}

fn message_body(id: u32, tag: u32) -> String {
    let text = format!("neighbor {id:03} {}", "x".repeat(4990));
    let mut bytes = vec![0];
    bytes.extend(id.to_le_bytes());
    bytes.extend(0_u32.to_le_bytes());
    bytes.push(0);
    bytes.extend(4_u32.to_le_bytes());
    bytes.extend(tag.to_le_bytes());
    bytes.extend([0, 0]);
    bytes.extend((text.len() as u32).to_le_bytes());
    bytes.extend(text.bytes());
    bytes.extend([0; 12]);
    let mut hex = String::with_capacity(bytes.len() * 2);
    for byte in bytes {
        write!(hex, "{byte:02x}").unwrap();
    }
    hex
}

fn rows() -> Vec<Row> {
    let mut rows = Vec::new();
    for id in 1..=96 {
        let peer = 0x0000_0000_0000_10a1_u64;
        let namespace = 1 + id % 3;
        let timestamp = 1_700_000_000 + id;
        let tag = 1 << (id % 3);
        let legacy_suffix = format!("{timestamp:08x}{namespace:08x}{id:08x}");
        let migrated_suffix = format!("{namespace:08x}{timestamp:08x}{id:08x}");
        rows.push(Row {
            table: HISTORY,
            legacy_key: format!("{peer:016x}{legacy_suffix}"),
            migrated_key: format!("{peer:016x}{migrated_suffix}"),
            value: message_body(id, tag),
        });
        rows.push(Row {
            table: TAGS,
            legacy_key: format!("{peer:016x}{tag:08x}{legacy_suffix}"),
            migrated_key: format!("{peer:016x}{tag:08x}{migrated_suffix}"),
            value: String::new(),
        });
    }
    for (key, value) in [("00ff", "c0ffee"), ("0100", "00"), ("0101", "f00d0101")] {
        rows.push(Row {
            table: PREFERENCES,
            legacy_key: key.into(),
            migrated_key: key.into(),
            value: value.into(),
        });
    }
    rows
}

struct Store {
    root: TempDir,
    rows: Vec<Row>,
    original_main: Vec<u8>,
}

impl Store {
    fn seeded() -> Self {
        let build = Path::new(env!("CARGO_MANIFEST_DIR")).join(".build");
        fs::create_dir_all(&build).unwrap();
        let mut store = Self {
            root: tempfile::Builder::new()
                .prefix("page-crash-")
                .tempdir_in(build)
                .unwrap(),
            rows: rows(),
            original_main: Vec::new(),
        };
        let seeds: Vec<_> = store
            .rows
            .iter()
            .map(|row| json!([row.table, row.legacy_key, row.value]))
            .collect();
        assert_eq!(
            store.reads("crash-seed", json!([OLD_VERSION, MASTER_CLIENT, seeds])),
            json!([])
        );
        store.original_main = fs::read(store.root.path().join("adapter/store/db_sqlite")).unwrap();
        assert_eq!(&store.original_main[..16], b"SQLite format 3\0");
        assert!(!store
            .root
            .path()
            .join("adapter/store/db_sqlite-wal")
            .try_exists()
            .unwrap());
        store
    }

    fn probe(&self, action: &str, params: Value, exit_code: i32) -> Value {
        let process = tempfile::tempdir_in(self.root.path()).unwrap();
        let path = |name| process.path().join(name);
        let adapter = self.root.path().join("adapter");
        let mode = if action == "crash-seed" {
            fs::create_dir(&adapter).unwrap();
            "create"
        } else {
            "reopen"
        };
        let mut operation = vec![json!("p3mig"), json!(action)];
        operation.extend(params.as_array().unwrap().iter().cloned());
        let request = json!({"version": 1, "case": action, "step": 1, "op": operation});
        fs::write(path("in"), format!("{request}\n")).unwrap();
        let mut child = Command::new(env::var_os("POSTBOX_SWIFT").expect("set POSTBOX_SWIFT"))
            .arg(adapter)
            .arg(mode)
            .env("TMPDIR", process.path())
            .env("LLVM_PROFILE_FILE", path("probe.profraw"))
            .env("POSTBOX_PROBE_STRICT_TRANSACTIONS", "1")
            .env("SWIFT_BACKTRACE", "enable=no")
            .stdin(File::open(path("in")).unwrap())
            .stdout(File::create(path("out")).unwrap())
            .stderr(File::create(path("err")).unwrap())
            .spawn()
            .unwrap();
        let status = child
            .wait_timeout(Duration::from_secs(45))
            .unwrap()
            .unwrap_or_else(|| {
                child.kill().unwrap();
                child.wait().unwrap();
                panic!(
                    "{action} timed out:\n{}",
                    fs::read_to_string(path("err")).unwrap()
                );
            });
        assert_eq!(
            status.code(),
            Some(exit_code),
            "{action} exited with {status}:\n{}",
            fs::read_to_string(path("err")).unwrap()
        );
        let observation: Value = serde_json::from_reader(File::open(path("out")).unwrap())
            .unwrap_or_else(|error| panic!("invalid {action} response: {error}"));
        if let Some(folder) = env::var_os("POSTBOX_PAGE_RESULTS") {
            let name = std::thread::current().name().unwrap().to_owned();
            let file = Path::new(&folder).join(format!("{name}.{action}.json"));
            let mut output = OpenOptions::new()
                .create_new(true)
                .write(true)
                .open(file)
                .unwrap();
            writeln!(output, "{}", json!([request, status.code(), observation])).unwrap();
        }
        observation
    }

    fn reads(&self, action: &str, params: Value) -> Value {
        let mut reply = self.probe(action, params, 0);
        let reads = reply.as_object_mut().unwrap().remove("reads").unwrap();
        assert_eq!(
            reply,
            json!({"version": 1, "case": action, "step": 1, "status": "ok", "events": []})
        );
        reads
    }

    fn crash(&self, cutoff: Option<u32>, observed_version: u32) -> Vec<u8> {
        let marker = self.probe("crash-migrate", json!([OLD_VERSION, cutoff]), 77);
        assert_eq!(
            marker,
            json!(["interrupted", cutoff, observed_version, MASTER_CLIENT])
        );
        assert!(
            fs::read(self.root.path().join("adapter/store/db_sqlite")).unwrap()
                == self.original_main,
            "the main database changed before the recovery open"
        );
        fs::read(self.root.path().join("adapter/store/db_sqlite-wal")).unwrap()
    }

    fn verify(&self, version: u32) {
        let tables = [HISTORY, TAGS, PREFERENCES, TEMP_HISTORY, TEMP_TAGS];
        let mut queries: Vec<_> = tables.iter().map(|table| json!([table, "keys"])).collect();
        queries.extend(
            self.rows
                .iter()
                .map(|row| json!([row.table, row.key(version)])),
        );
        let reads = self.reads("crash-inspect", json!([queries]));
        let reads = reads.as_array().unwrap();
        assert_eq!(reads.len(), 2 + tables.len() + self.rows.len());
        assert_eq!(reads[0], version, "Postbox migration version");
        assert_eq!(reads[1], MASTER_CLIENT, "master client ID");
        for (table, actual) in tables.into_iter().zip(&reads[2..]) {
            let mut keys: Vec<_> = self
                .rows
                .iter()
                .filter(|row| row.table == table)
                .map(|row| row.key(version))
                .collect();
            keys.sort_unstable();
            assert_eq!(actual, &json!(keys), "keys in table {table}");
        }
        for (row, actual) in self.rows.iter().zip(&reads[2 + tables.len()..]) {
            assert!(
                actual.as_str() == Some(row.value.as_str()),
                "wrong bytes in table {} for key {}",
                row.table,
                row.key(version)
            );
        }
    }
}

fn word(bytes: &[u8]) -> u32 {
    u32::from_be_bytes(bytes[..4].try_into().unwrap())
}

fn wal_frames(wal: &[u8]) -> impl Iterator<Item = &[u8]> {
    assert!(matches!(word(wal), 0x377f_0682 | 0x377f_0683));
    let page_size = word(&wal[8..]) as usize;
    assert!(page_size.is_power_of_two() && (512..=65536).contains(&page_size));
    let frames = wal[WAL_HEADER..].chunks_exact(FRAME_HEADER + page_size);
    assert!(frames.remainder().is_empty(), "unexpected torn input WAL");
    frames
}

fn verify_wal(wal: &[u8], committed: bool) {
    let count = wal_frames(wal).count();
    assert!(count > 1, "migration did not write multiple WAL frames");
    let commits: Vec<_> = wal_frames(wal)
        .enumerate()
        .filter_map(|(index, frame)| (word(&frame[4..]) != 0).then_some(index))
        .collect();
    let expected: Vec<_> = committed.then_some(count - 1).into_iter().collect();
    assert_eq!(commits, expected, "WAL commit frame indices");
}

#[test]
fn process_exit_during_copy_recovers_the_previous_rows() {
    let store = Store::seeded();
    let wal = store.crash(Some(2500), OLD_VERSION);
    verify_wal(&wal, false);
    store.verify(OLD_VERSION);
}

#[test]
fn process_exit_with_new_version_inside_transaction_rolls_back() {
    let store = Store::seeded();
    let wal = store.crash(Some(10000), NEW_VERSION);
    verify_wal(&wal, false);
    store.verify(OLD_VERSION);
}

#[test]
fn process_exit_after_commit_recovers_the_migrated_rows() {
    let store = Store::seeded();
    let wal = store.crash(None, NEW_VERSION);
    verify_wal(&wal, true);
    store.verify(NEW_VERSION);
}

#[test]
fn short_write_in_final_wal_page_recovers_the_previous_rows() {
    let store = Store::seeded();
    let wal = store.crash(None, NEW_VERSION);
    verify_wal(&wal, true);
    let page_size = word(&wal[8..]) as usize;
    let path = store.root.path().join("adapter/store");
    let file = OpenOptions::new()
        .write(true)
        .open(path.join("db_sqlite-wal"))
        .unwrap();
    file.set_len((wal.len() - page_size / 2) as u64).unwrap();
    file.sync_all().unwrap();
    fs::remove_file(path.join("db_sqlite-shm")).unwrap();
    store.verify(OLD_VERSION);
}

#[test]
fn committed_wal_page_recovers_an_overwritten_main_schema_page() {
    let store = Store::seeded();
    let wal = store.crash(None, NEW_VERSION);
    verify_wal(&wal, true);
    assert!(wal_frames(&wal).any(|frame| word(frame) == 1));
    assert!([0x05, 0x0d].contains(&store.original_main[100]));
    let mut main = OpenOptions::new()
        .write(true)
        .open(store.root.path().join("adapter/store/db_sqlite"))
        .unwrap();
    main.seek(SeekFrom::Start(100)).unwrap();
    main.write_all(&[0]).unwrap();
    main.sync_all().unwrap();
    store.verify(NEW_VERSION);
}

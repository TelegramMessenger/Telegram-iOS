use std::collections::BTreeMap;
use std::fmt;
use std::fs::{self, File};
use std::io::{self, Read};
use std::path::Path;
use std::time::{Duration, Instant};

use postbox_sqlite::{self as sqlite, Connection};

use crate::files::replace_open;
use crate::key_probe::{probe_key, KeyState};
use crate::value_box::{
    file_length, first_row, open_cipher, probe_schema, remove_item, CipherKey, Encryption, SchemaProbe, BUSY_TIMEOUT,
};

const FREE_SPACE_MARGIN: u64 = 64 * 1024 * 1024;
const OWNER_LOCK_TIMEOUT: Duration = Duration::from_secs(300);
const OWNER_LOCK_RETRY: Duration = Duration::from_millis(20);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Step {
    SourceOpened,
    Checkpointed,
    Exclusive,
    ExportPrepared,
    Exported,
    Verified,
    SourceSidecarsRemoved,
    Renamed,
    SourceClosed,
    CleanedUp,
}

impl Step {
    pub fn name(self) -> &'static str {
        match self {
            Self::SourceOpened => "sourceOpened",
            Self::Checkpointed => "checkpointed",
            Self::Exclusive => "exclusive",
            Self::ExportPrepared => "exportPrepared",
            Self::Exported => "exported",
            Self::Verified => "verified",
            Self::SourceSidecarsRemoved => "sourceSidecarsRemoved",
            Self::Renamed => "renamed",
            Self::SourceClosed => "sourceClosed",
            Self::CleanedUp => "cleanedUp",
        }
    }
}

pub trait OpenObserver {
    fn progress(&mut self, _: f32) {}

    fn key_rejected(&mut self) {}

    fn reencryption_step(&mut self, _: Step) -> bool {
        true
    }

    fn available_space(&mut self, _: &str) -> Option<u64> {
        None
    }
}

impl OpenObserver for () {}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Failure {
    LowDiskSpace,
    CannotOpen,
    Step(Step, String),
}

impl fmt::Display for Failure {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::LowDiskSpace => f.write_str("lowDiskSpace"),
            Self::CannotOpen => f.write_str("open: open"),
            Self::Step(step, reason) => write!(f, "{}: {reason}", step.name()),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Migration {
    Missing,
    AlreadyCurrent,
    PlaintextKept,
    Migrated(KeyState),
    Unreadable,
    Unavailable(i32),
    Failed(KeyState, Failure),
}

pub struct OwnerLock {
    _file: Option<File>,
}

impl OwnerLock {
    pub fn acquire(database_path: &str, timeout: Duration) -> Option<Self> {
        let path = format!("{database_path}-lock");
        let Ok(file) = File::options().read(true).write(true).create(true).truncate(false).open(path) else {
            return Some(Self { _file: None });
        };
        let start = Instant::now();
        loop {
            match file.try_lock() {
                Ok(()) => return Some(Self { _file: Some(file) }),
                Err(fs::TryLockError::Error(error)) if error.kind() != io::ErrorKind::Interrupted => {
                    return Some(Self { _file: None });
                }
                Err(_) if start.elapsed() >= timeout => return None,
                Err(_) => std::thread::sleep(OWNER_LOCK_RETRY),
            }
        }
    }

    pub(crate) fn wait(database_path: &str) -> Option<Self> {
        Self::acquire(database_path, OWNER_LOCK_TIMEOUT)
    }
}

pub fn export_directory(database_path: &str) -> String {
    format!("{database_path}-reencrypt")
}

pub(crate) fn remove_stale_export(database_path: &str) {
    remove_item(&export_directory(database_path));
}

pub(crate) fn lacks_space(database_path: &str, observer: &mut dyn OpenObserver) -> bool {
    let wal = file_length(&format!("{database_path}-wal")).unwrap_or(0);
    let required = file_length(database_path).unwrap_or(0) + wal + FREE_SPACE_MARGIN;
    observer.available_space(database_path).is_some_and(|available| available < required)
}

fn value(connection: &Connection, sql: &str) -> Option<String> {
    first_row(connection, sql).ok()?.into_iter().next()
}

fn answers(connection: &Connection, sql: &str, expected: &str) -> bool {
    value(connection, sql).is_some_and(|answer| answer.eq_ignore_ascii_case(expected))
}

fn executes(connection: &Connection, statements: &[&str]) -> bool {
    statements.iter().all(|sql| connection.execute(sql).is_ok())
}

#[derive(PartialEq)]
struct Contents {
    version: String,
    schema: String,
    rows: BTreeMap<String, String>,
}

impl Contents {
    fn read(connection: &Connection) -> Option<Self> {
        let version = value(connection, "PRAGMA user_version")?;
        let schema = value(connection, "SELECT count(*) FROM sqlite_master")?;
        let mut statement =
            connection.prepare("SELECT name FROM sqlite_master WHERE type='table' AND rootpage>0").ok()?;
        let mut rows = BTreeMap::new();
        while statement.step().ok()? {
            let name = statement.column_text(0)?;
            let count = value(connection, &format!("SELECT count(*) FROM \"{}\"", name.replace('"', "\"\"")))?;
            rows.insert(name, count);
        }
        Some(Self { version, schema, rows })
    }
}

fn is_cold_journal(path: &str) -> bool {
    let mut first = [0u8; 1];
    match File::open(path).and_then(|mut file| file.read(&mut first)) {
        Ok(count) => count == 0 || first[0] == 0,
        Err(_) => false,
    }
}

fn synchronize(path: &Path) -> bool {
    File::options().read(true).write(cfg!(windows)).open(path).and_then(|file| file.sync_all()).is_ok()
}

struct Run<'a> {
    database_path: &'a str,
    export_path: &'a str,
    target: &'a str,
    observer: &'a mut dyn OpenObserver,
    step: Step,
    left_wal: bool,
}

impl Run<'_> {
    fn check(&self, condition: bool, reason: &str) -> Result<(), Failure> {
        if condition {
            Ok(())
        } else {
            Err(Failure::Step(self.step, reason.to_owned()))
        }
    }

    fn finish(&mut self, next: Step) -> Result<(), Failure> {
        let proceeds = self.observer.reencryption_step(self.step);
        self.check(proceeds, "injected")?;
        self.step = next;
        Ok(())
    }

    fn lock(&mut self, source: &Connection) -> Result<(), Failure> {
        let is_readable = probe_schema(source) == SchemaProbe::Readable;
        self.check(is_readable, "the database does not open with the source key")?;
        let synchronous = executes(source, &["PRAGMA fullfsync=1", "PRAGMA checkpoint_fullfsync=1"]);
        self.check(synchronous, "full synchronization is unavailable")?;
        source.set_busy_timeout(0);
        self.finish(Step::Checkpointed)?;
        let checkpointed = answers(source, "PRAGMA wal_checkpoint(TRUNCATE)", "0");
        self.check(checkpointed, "the WAL could not be checkpointed")?;
        self.finish(Step::Exclusive)?;
        let was_wal = answers(source, "PRAGMA journal_mode", "wal");
        let is_alone = answers(source, "PRAGMA journal_mode=DELETE", "delete");
        self.check(is_alone, "another connection has the database open")?;
        self.left_wal = was_wal;
        let in_memory = answers(source, "PRAGMA journal_mode=MEMORY", "memory");
        self.check(in_memory, "the journal could not be kept in memory")?;
        let is_exclusive = answers(source, "PRAGMA locking_mode=EXCLUSIVE", "exclusive");
        self.check(is_exclusive, "exclusive locking mode is unavailable")?;
        self.check(executes(source, &["BEGIN EXCLUSIVE", "COMMIT"]), "the database could not be locked")?;
        source.set_busy_timeout(BUSY_TIMEOUT);
        self.finish(Step::ExportPrepared)
    }

    fn export(&mut self, source: &Connection) -> Result<(), Failure> {
        let unreadable = || Failure::Step(Step::ExportPrepared, "the source schema could not be read".to_owned());
        let contents = Contents::read(source).ok_or_else(unreadable)?;
        let is_created = fs::create_dir_all(export_directory(self.database_path)).is_ok();
        self.check(is_created, "the export directory could not be created")?;
        self.finish(Step::Exported)?;
        let quoted = self.export_path.replace('\'', "''");
        let attached = source.execute(&format!("ATTACH DATABASE '{quoted}' AS reencrypted KEY \"x'{}'\"", self.target));
        self.check(attached.is_ok(), "the export could not be attached")?;
        let set_version = format!("PRAGMA reencrypted.user_version={}", contents.version);
        let is_exported = executes(source, &["SELECT sqlcipher_export('reencrypted')", &set_version]);
        let is_detached = executes(source, &["DETACH DATABASE reencrypted"]);
        self.check(is_exported && is_detached, "the export failed")?;
        self.finish(Step::Verified)?;
        self.verify(&contents)?;
        self.finish(Step::SourceSidecarsRemoved)
    }

    fn verify(&self, contents: &Contents) -> Result<(), Failure> {
        let copy = open_cipher(self.export_path, false, Some(self.target));
        self.check(copy.is_ok(), "the export could not be opened")?;
        let is_verified = copy.is_ok_and(|copy| {
            probe_schema(&copy) == SchemaProbe::Readable
                && executes(&copy, &["PRAGMA fullfsync=1", "PRAGMA checkpoint_fullfsync=1"])
                && Contents::read(&copy).as_ref() == Some(contents)
                && answers(&copy, "PRAGMA journal_mode=WAL", "wal")
                && answers(&copy, "PRAGMA wal_checkpoint(TRUNCATE)", "0")
                && copy.close().is_ok()
        });
        self.check(is_verified, "the export does not open with the new key")?;
        let wal = file_length(&format!("{}-wal", self.export_path)).unwrap_or(0);
        self.check(wal == 0, "the export kept a WAL")?;
        self.check(synchronize(Path::new(self.export_path)), "the export could not be synchronized")
    }

    fn replace(&mut self, source: &mut Option<Connection>) -> Result<(), Failure> {
        let journal = format!("{}-journal", self.database_path);
        let is_hot = Path::new(&journal).exists() && !is_cold_journal(&journal);
        self.check(!is_hot, "the database has a rollback journal")?;
        let wal = file_length(&format!("{}-wal", self.database_path)).unwrap_or(0);
        self.check(wal == 0, "the database has a non-empty WAL")?;
        for suffix in ["-journal", "-wal", "-shm"] {
            let path = format!("{}{suffix}", self.database_path);
            let is_gone = !Path::new(&path).exists() || fs::remove_file(&path).is_ok();
            self.check(is_gone, &format!("{suffix} could not be removed"))?;
        }
        self.finish(Step::Renamed)?;
        if let Err(error) = replace_open(self.export_path, self.database_path, || drop(source.take())) {
            let code = error.raw_os_error().unwrap_or(0);
            return self.check(false, &format!("rename failed with errno {code}"));
        }
        if let Some(parent) = Path::new(self.database_path).parent() {
            synchronize(parent);
        }
        Ok(())
    }
}

pub fn reencrypt(
    database_path: &str,
    source: Option<&CipherKey>,
    target: &CipherKey,
    observer: &mut dyn OpenObserver,
) -> Result<(), Failure> {
    let folder = export_directory(database_path);
    remove_stale_export(database_path);
    if lacks_space(database_path, observer) {
        return Err(Failure::LowDiskSpace);
    }
    let source_key = source.map(CipherKey::hex);
    let source = open_cipher(database_path, false, source_key.as_deref()).map_err(|_| Failure::CannotOpen)?;
    let name = Path::new(database_path).file_name().ok_or(Failure::CannotOpen)?;
    let export_path = Path::new(&folder).join(name).to_string_lossy().into_owned();
    let target = target.hex();
    let mut run = Run {
        database_path,
        export_path: &export_path,
        target: &target,
        observer,
        step: Step::SourceOpened,
        left_wal: false,
    };
    let result = run.lock(&source).and_then(|()| run.export(&source));
    let mut source = Some(source);
    let result = result.and_then(|()| run.replace(&mut source));
    let left_wal = run.left_wal;
    if result.is_err() {
        if let Some(source) = source.as_ref().filter(|_| left_wal) {
            let _ = source.execute("PRAGMA locking_mode=NORMAL");
            let _ = first_row(source, "PRAGMA journal_mode=WAL");
        }
        drop(source);
        remove_item(&folder);
        return result;
    }
    observer.reencryption_step(Step::Renamed);
    drop(source);
    observer.reencryption_step(Step::SourceClosed);
    remove_item(&folder);
    observer.reencryption_step(Step::CleanedUp);
    Ok(())
}

pub fn migrate(base_path: &str, encryption: &Encryption, observer: &mut dyn OpenObserver) -> Migration {
    let database_path = format!("{base_path}/db_sqlite");
    if !Path::new(&database_path).exists() {
        return Migration::Missing;
    }
    let Some(_lock) = OwnerLock::wait(&database_path) else { return Migration::Unavailable(sqlite::BUSY) };
    let state = probe_key(base_path, encryption).state;
    let source = match state {
        KeyState::Missing => return Migration::Missing,
        KeyState::Current => {
            remove_stale_export(&database_path);
            return Migration::AlreadyCurrent;
        }
        KeyState::Unreadable => return Migration::Unreadable,
        KeyState::Unavailable(code) => return Migration::Unavailable(code),
        KeyState::Plaintext if !encryption.force_if_not_set => return Migration::PlaintextKept,
        KeyState::Plaintext => None,
        KeyState::Previous => encryption.previous.as_ref(),
    };
    match reencrypt(&database_path, source, &encryption.current, observer) {
        Ok(()) => Migration::Migrated(state),
        Err(failure) => Migration::Failed(state, failure),
    }
}

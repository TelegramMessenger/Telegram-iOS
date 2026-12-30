use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::fs;
use std::io;
use std::path::Path;

use postbox_sqlite::{self as sqlite, Connection, Statement};

use crate::reencryption::{self, OpenObserver, OwnerLock};

pub const OPEN_FAILURE_WIPE_THRESHOLD: i64 = 3;
const BUSY_SYSTEM: &[i32] = if cfg!(windows) { &[4, 32, 33, 1450, 1455] } else { &[23, 24] };
pub(crate) const BUSY_TIMEOUT: i32 = 5_000;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum KeyType {
    Binary,
    Int64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct TableSpec {
    pub id: i32,
    pub key_type: KeyType,
    pub compact: bool,
}

impl TableSpec {
    pub const fn binary(id: i32) -> Self {
        Self { id, key_type: KeyType::Binary, compact: false }
    }

    pub const fn compact(id: i32) -> Self {
        Self { id, key_type: KeyType::Binary, compact: true }
    }

    pub const fn int64(id: i32) -> Self {
        Self { id, key_type: KeyType::Int64, compact: false }
    }

    pub const fn compact_int64(id: i32) -> Self {
        Self { id, key_type: KeyType::Int64, compact: true }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Filter {
    Accept,
    Skip,
    Stop,
}

#[derive(Clone, PartialEq, Eq)]
pub struct CipherKey {
    pub key: [u8; 32],
    pub salt: [u8; 16],
}

impl CipherKey {
    pub(crate) fn hex(&self) -> String {
        self.key.iter().chain(&self.salt).map(|byte| format!("{byte:02x}")).collect()
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct Encryption {
    pub force_if_not_set: bool,
    pub current: CipherKey,
    pub previous: Option<CipherKey>,
}

#[derive(Clone)]
pub struct Options {
    pub is_temporary: bool,
    pub is_read_only: bool,
    pub use_caches: bool,
    pub remove_on_error: bool,
    pub encryption: Option<Encryption>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum OpenFailure {
    CannotOpen { code: i32, system_errno: i32 },
    Unavailable(i32),
    KeyRejected,
    NotOwner,
    Setup(String),
}

impl From<sqlite::Error> for OpenFailure {
    fn from(error: sqlite::Error) -> Self {
        Self::Setup(error.to_string())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum SchemaProbe {
    Readable,
    Unreadable,
    Unavailable(i32),
}

#[derive(Clone, Copy)]
struct Table {
    spec: TableSpec,
    has_primary_key: bool,
}

#[derive(Clone, Copy, PartialEq, Eq, Hash)]
enum Query {
    Get,
    Exists,
    Range { values: bool, ascending: bool, limited: bool },
    DeleteRange,
    Scan { values: bool },
    Update,
    Insert,
    InsertOrReplace,
    InsertOrIgnore,
    Delete,
    Copy,
    TextInsert,
    TextFind,
    TextDelete,
    TextMatch { collection: bool, tags: bool },
}

pub struct ValueBox {
    base_path: String,
    database_path: String,
    options: Options,
    owns_files: bool,
    statements: RefCell<HashMap<(Query, i32, i32), Statement>>,
    connection: RefCell<Option<Connection>>,
    tables: RefCell<HashMap<i32, Table>>,
    text_tables: RefCell<Vec<i32>>,
    secure_delete: Cell<bool>,
}

pub fn counts_as_open_failure(system_errno: i32) -> bool {
    use io::ErrorKind::*;
    if system_errno == 0 {
        return true;
    }
    let kind = io::Error::from_raw_os_error(system_errno).kind();
    !(BUSY_SYSTEM.contains(&system_errno)
        || matches!(kind, PermissionDenied | OutOfMemory | StorageFull | WouldBlock | Interrupted))
}

pub fn consecutive_open_failures(database_path: &str) -> i64 {
    fs::read_to_string(format!("{database_path}-open-failures"))
        .ok()
        .and_then(|text| text.trim().parse().ok())
        .unwrap_or(0)
}

pub fn should_wipe_after_open_failure(database_path: &str, system_errno: i32) -> bool {
    if !counts_as_open_failure(system_errno) {
        return false;
    }
    let failures = consecutive_open_failures(database_path) + 1;
    let target = format!("{database_path}-open-failures");
    let staged = format!("{target}.tmp");
    if fs::write(&staged, failures.to_string()).is_ok() {
        let _ = fs::rename(&staged, &target);
    }
    failures >= OPEN_FAILURE_WIPE_THRESHOLD
}

pub(crate) fn remove_item(path: &str) {
    if fs::remove_file(path).is_err() {
        let _ = fs::remove_dir_all(path);
    }
}

pub fn remove_database_files(database_path: &str) {
    for suffix in ["", "-shm", "-wal", "-open-failures", "-corrupted"] {
        remove_item(&format!("{database_path}{suffix}"));
    }
}

pub(crate) fn file_length(path: &str) -> Option<u64> {
    fs::metadata(path).ok().map(|metadata| metadata.len())
}

pub fn is_empty_database(database_path: &str) -> bool {
    file_length(database_path) == Some(0) && file_length(&format!("{database_path}-wal")).unwrap_or(0) == 0
}

pub(crate) fn configure_cipher(connection: &Connection, hex_key: Option<&str>) -> Result<(), sqlite::Error> {
    connection.execute("PRAGMA cipher_plaintext_header_size=32")?;
    connection.execute("PRAGMA cipher_default_plaintext_header_size=32")?;
    match hex_key {
        Some(key) => connection.execute(&format!("PRAGMA key=\"x'{key}'\"")),
        None => Ok(()),
    }
}

pub(crate) fn open_cipher(path: &str, read_only: bool, hex_key: Option<&str>) -> Result<Connection, OpenFailure> {
    let connection = Connection::open(path, read_only)
        .map_err(|e| OpenFailure::CannotOpen { code: e.code, system_errno: e.system_errno })?;
    connection.set_busy_timeout(BUSY_TIMEOUT);
    configure_cipher(&connection, hex_key)?;
    Ok(connection)
}

pub fn schema_status(connection: &Connection) -> i32 {
    let attempt = || {
        connection
            .prepare("SELECT * FROM sqlite_master LIMIT 1")
            .and_then(|mut statement| statement.step())
            .map_or_else(|error| error.code, |_| sqlite::OK)
    };
    let code = attempt();
    if sqlite::is_lock_contention(code) {
        attempt()
    } else {
        code
    }
}

pub fn open_connection(path: &str, read_only: bool, key: Option<&CipherKey>) -> Result<Connection, OpenFailure> {
    open_cipher(path, read_only, key.map(CipherKey::hex).as_deref())
}

pub(crate) fn probe_schema(connection: &Connection) -> SchemaProbe {
    let code = schema_status(connection);
    if code == sqlite::OK {
        SchemaProbe::Readable
    } else if sqlite::is_transient(code) {
        SchemaProbe::Unavailable(code)
    } else {
        SchemaProbe::Unreadable
    }
}

pub(crate) fn first_row(connection: &Connection, sql: &str) -> Result<Vec<String>, sqlite::Error> {
    let mut statement = connection.prepare(sql)?;
    if !statement.step()? {
        return Ok(Vec::new());
    }
    Ok((0..statement.column_count()).map(|index| statement.column_text(index).unwrap_or_default()).collect())
}

pub(crate) fn first_rows(connection: &Connection, sql: &str) -> Result<Vec<String>, sqlite::Error> {
    let mut statement = connection.prepare(sql)?;
    let mut rows = Vec::new();
    while statement.step()? {
        rows.push(statement.column_text(0).unwrap_or_default());
    }
    Ok(rows)
}

impl ValueBox {
    pub fn open(base_path: &str, options: Options) -> Result<Self, OpenFailure> {
        Self::open_observed(base_path, options, &mut ())
    }

    pub fn open_observed(
        base_path: &str,
        options: Options,
        observer: &mut dyn OpenObserver,
    ) -> Result<Self, OpenFailure> {
        let value_box = Self::new(base_path, options);
        value_box.connect(observer)?;
        Ok(value_box)
    }

    pub fn open_in_memory() -> Result<Self, OpenFailure> {
        let options = Options {
            is_temporary: true,
            is_read_only: false,
            use_caches: true,
            remove_on_error: false,
            encryption: None,
        };
        let value_box = Self::new("", options);
        value_box.use_connection(open_cipher(":memory:", false, None)?)?;
        Ok(value_box)
    }

    fn new(base_path: &str, options: Options) -> Self {
        let owns_files = options.remove_on_error && !options.is_read_only && !options.is_temporary;
        Self {
            base_path: base_path.to_owned(),
            database_path: format!("{base_path}/db_sqlite"),
            options,
            owns_files,
            statements: RefCell::default(),
            connection: RefCell::default(),
            tables: RefCell::default(),
            text_tables: RefCell::default(),
            secure_delete: Cell::new(false),
        }
    }

    pub fn owns_files(&self) -> bool {
        self.owns_files
    }

    fn connect(&self, observer: &mut dyn OpenObserver) -> Result<(), OpenFailure> {
        let _ = fs::create_dir_all(&self.base_path);
        let path = &self.database_path;
        let needs_lock = self.owns_files
            && self
                .options
                .encryption
                .as_ref()
                .is_some_and(|e| cfg!(windows) || e.force_if_not_set || e.previous.is_some());
        let _lock = needs_lock.then(|| OwnerLock::wait(path));
        if cfg!(windows) && self.owns_files && Path::new(&format!("{path}-corrupted")).exists() {
            remove_database_files(path);
        }

        let connection = match Connection::open(path, self.options.is_read_only) {
            Ok(connection) => connection,
            Err(error) => {
                if self.owns_files && should_wipe_after_open_failure(path, error.system_errno) {
                    remove_database_files(path);
                }
                return Err(OpenFailure::CannotOpen { code: error.code, system_errno: error.system_errno });
            }
        };
        if self.owns_files {
            let _ = fs::remove_file(format!("{path}-open-failures"));
            reencryption::remove_stale_export(path);
        }
        connection.set_busy_timeout(BUSY_TIMEOUT);
        configure_cipher(&connection, None)?;
        self.use_connection(self.unlock(connection, observer)?)
    }

    fn use_connection(&self, connection: Connection) -> Result<(), OpenFailure> {
        if let Err(error) = self.prepare_connection(&connection) {
            drop(connection);
            self.remove_damaged_files(&error);
            return Err(error.into());
        }
        *self.connection.borrow_mut() = Some(connection);
        Ok(())
    }

    fn unlock(&self, connection: Connection, observer: &mut dyn OpenObserver) -> Result<Connection, OpenFailure> {
        match (probe_schema(&connection), &self.options.encryption) {
            (SchemaProbe::Unavailable(code), _) => Err(OpenFailure::Unavailable(code)),
            (SchemaProbe::Readable, Some(encryption)) if encryption.force_if_not_set => {
                self.encrypt_plain(connection, encryption, observer)
            }
            (SchemaProbe::Readable, _) => Ok(connection),
            (SchemaProbe::Unreadable, Some(encryption)) => self.unlock_encrypted(connection, encryption, observer),
            (SchemaProbe::Unreadable, None) => self.recreate(connection, None),
        }
    }

    fn unlock_encrypted(
        &self,
        connection: Connection,
        encryption: &Encryption,
        observer: &mut dyn OpenObserver,
    ) -> Result<Connection, OpenFailure> {
        let path = &self.database_path;
        let read_only = self.options.is_read_only;
        let current = encryption.current.hex();
        connection.execute(&format!("PRAGMA key=\"x'{current}'\""))?;
        connection.execute("PRAGMA encoding='UTF-8'")?;
        match probe_schema(&connection) {
            SchemaProbe::Readable => return Ok(connection),
            SchemaProbe::Unavailable(code) => return Err(OpenFailure::Unavailable(code)),
            SchemaProbe::Unreadable => observer.key_rejected(),
        }
        if let Some(previous) = &encryption.previous {
            let candidate = open_cipher(path, read_only, Some(&previous.hex()))?;
            match probe_schema(&candidate) {
                SchemaProbe::Readable if self.owns_files => {
                    drop(connection);
                    return self.reencrypt(candidate, Some(previous), encryption, observer);
                }
                SchemaProbe::Readable => return Ok(candidate),
                SchemaProbe::Unavailable(code) => return Err(OpenFailure::Unavailable(code)),
                SchemaProbe::Unreadable => {}
            }
        }
        let candidate = open_cipher(path, read_only, Some(&current))?;
        match probe_schema(&candidate) {
            SchemaProbe::Readable => return Ok(candidate),
            SchemaProbe::Unavailable(code) => return Err(OpenFailure::Unavailable(code)),
            SchemaProbe::Unreadable => drop(candidate),
        }
        self.recreate(connection, Some(&current))
    }

    fn encrypt_plain(
        &self,
        connection: Connection,
        encryption: &Encryption,
        observer: &mut dyn OpenObserver,
    ) -> Result<Connection, OpenFailure> {
        if !self.owns_files {
            return Err(OpenFailure::NotOwner);
        }
        if !is_empty_database(&self.database_path) {
            return self.reencrypt(connection, None, encryption, observer);
        }
        drop(connection);
        let current = encryption.current.hex();
        let keyed = open_cipher(&self.database_path, false, Some(&current))?;
        match probe_schema(&keyed) {
            SchemaProbe::Readable => Ok(keyed),
            SchemaProbe::Unavailable(code) => Err(OpenFailure::Unavailable(code)),
            SchemaProbe::Unreadable => self.recreate(keyed, Some(&current)),
        }
    }

    fn recreate(&self, connection: Connection, hex_key: Option<&str>) -> Result<Connection, OpenFailure> {
        if !self.owns_files {
            return Err(OpenFailure::KeyRejected);
        }
        if connection.has_moved() {
            return Err(OpenFailure::Unavailable(sqlite::BUSY));
        }
        drop(connection);
        remove_database_files(&self.database_path);
        open_cipher(&self.database_path, false, hex_key)
    }

    fn reencrypt(
        &self,
        connection: Connection,
        source: Option<&CipherKey>,
        encryption: &Encryption,
        observer: &mut dyn OpenObserver,
    ) -> Result<Connection, OpenFailure> {
        if reencryption::lacks_space(&self.database_path, observer) {
            return Ok(connection);
        }
        if let Err(connection) = connection.close() {
            return Ok(connection);
        }
        observer.progress(0.0);
        let target = Some(&encryption.current);
        let order = match reencryption::reencrypt(&self.database_path, source, &encryption.current, observer) {
            Ok(()) => [target, source],
            Err(_) => [source, target],
        };
        for key in order {
            let reopened = open_cipher(&self.database_path, false, key.map(CipherKey::hex).as_deref())?;
            match probe_schema(&reopened) {
                SchemaProbe::Readable => return Ok(reopened),
                SchemaProbe::Unavailable(code) => return Err(OpenFailure::Unavailable(code)),
                SchemaProbe::Unreadable => {}
            }
        }
        Err(OpenFailure::Unavailable(sqlite::NOTADB))
    }

    fn prepare_connection(&self, connection: &Connection) -> Result<(), sqlite::Error> {
        if !self.options.use_caches {
            connection.execute("PRAGMA cache_size=32")?;
        }
        connection.execute("PRAGMA mmap_size=0")?;
        connection.execute("PRAGMA synchronous=NORMAL")?;
        connection.execute("PRAGMA temp_store=MEMORY")?;
        if let Err(error) = connection.execute("PRAGMA journal_mode=WAL") {
            if !self.options.is_read_only {
                return Err(error);
            }
        }
        connection.execute("PRAGMA cipher_memory_security = OFF")?;
        connection.execute("PRAGMA checkpoint_fullfsync = 1")?;
        connection.execute(self.begin_sql())?;
        let version: i64 =
            first_row(connection, "PRAGMA user_version")?.first().and_then(|v| v.parse().ok()).unwrap_or(0);
        if version < 3 {
            connection.execute("CREATE TABLE __meta_fulltext_tables (name INTEGER)")?;
        }
        if version < 4 {
            connection.execute("PRAGMA user_version=4")?;
        }
        self.load_tables(connection)?;
        connection.execute("COMMIT")?;
        Ok(())
    }

    fn begin_sql(&self) -> &'static str {
        if self.options.is_read_only {
            "BEGIN DEFERRED"
        } else {
            "BEGIN IMMEDIATE"
        }
    }

    fn load_tables(&self, connection: &Connection) -> Result<(), sqlite::Error> {
        let mut tables = HashMap::new();
        let mut statement = connection.prepare("SELECT name, sql FROM sqlite_master WHERE type='table'")?;
        while statement.step()? {
            let (Some(name), Some(sql)) = (statement.column_text(0), statement.column_text(1)) else { continue };
            let Some(id) = name.strip_prefix('t').and_then(|id| id.parse::<i32>().ok()) else { continue };
            let (key_type, has_primary_key) = if sql.contains("(key INTEGER") {
                (KeyType::Int64, true)
            } else if sql.contains("(key BLOB") {
                (KeyType::Binary, sql.contains("(key BLOB PRIMARY KEY"))
            } else {
                continue;
            };
            let spec = TableSpec { id, key_type, compact: sql.contains("WITHOUT ROWID") };
            tables.insert(id, Table { spec, has_primary_key });
        }
        let mut text_tables = Vec::new();
        let mut statement = connection.prepare("SELECT name FROM __meta_fulltext_tables")?;
        while statement.step()? {
            text_tables.push(statement.column_i64(0) as i32);
        }
        *self.tables.borrow_mut() = tables;
        *self.text_tables.borrow_mut() = text_tables;
        Ok(())
    }

    fn with_connection<T>(&self, f: impl FnOnce(&Connection) -> T) -> T {
        f(self.connection.borrow().as_ref().expect("the database is open"))
    }

    fn remove_damaged_files(&self, error: &sqlite::Error) {
        if error.code == sqlite::CORRUPT && self.owns_files {
            remove_database_files(&self.database_path);
            if cfg!(windows) {
                let _ = fs::write(format!("{}-corrupted", self.database_path), []);
            }
        }
    }

    fn fail(&self, error: sqlite::Error) -> ! {
        self.remove_damaged_files(&error);
        panic!("{error}");
    }

    fn execute(&self, sql: &str) {
        if let Err(error) = self.with_connection(|connection| connection.execute(sql)) {
            self.fail(error);
        }
    }

    fn step(&self, statement: &mut Statement) -> bool {
        statement.step().unwrap_or_else(|error| self.fail(error))
    }

    fn run<T>(
        &self,
        query: Query,
        first: i32,
        second: i32,
        sql: impl FnOnce() -> String,
        f: impl FnOnce(&mut Statement) -> T,
    ) -> T {
        let slot = (query, first, second);
        let cached = self.statements.borrow_mut().remove(&slot);
        let mut statement = cached.unwrap_or_else(|| {
            self.with_connection(|connection| connection.prepare(&sql())).unwrap_or_else(|error| self.fail(error))
        });
        let result = f(&mut statement);
        statement.reset();
        self.statements.borrow_mut().insert(slot, statement);
        result
    }

    fn finish(&self, statement: &mut Statement) {
        while self.step(statement) {}
    }

    pub fn options(&self) -> &Options {
        &self.options
    }

    pub fn begin(&self) -> Result<(), sqlite::Error> {
        self.with_connection(|connection| connection.execute(self.begin_sql()))
    }

    pub fn commit(&self) -> Result<(), sqlite::Error> {
        let result = self.with_connection(|connection| connection.execute("COMMIT"));
        if result.is_err() {
            self.reload_tables();
        }
        result
    }

    pub fn reload_tables(&self) {
        if let Err(error) = self.with_connection(|connection| self.load_tables(connection)) {
            self.fail(error);
        }
    }

    pub(crate) fn write_only_at_commit(&self) {
        self.execute("PRAGMA cache_spill=OFF");
    }

    pub fn checkpoint(&self) {
        self.execute("PRAGMA wal_checkpoint(PASSIVE)");
    }

    pub fn release_memory(&self) {
        self.with_connection(Connection::release_memory);
    }

    pub fn database_size(&self) -> i64 {
        let pragma = |name: &str| -> i64 {
            let row = self.with_connection(|connection| first_row(connection, &format!("PRAGMA {name}")));
            row.unwrap_or_else(|error| self.fail(error)).first().and_then(|value| value.parse().ok()).unwrap_or(0)
        };
        pragma("page_size") * pragma("page_count")
    }

    fn table(&self, spec: TableSpec) -> Option<Table> {
        self.tables.borrow().get(&spec.id).copied()
    }

    fn ensure_table(&self, spec: TableSpec) -> Table {
        if let Some(table) = self.table(spec) {
            assert_eq!(table.spec.key_type, spec.key_type, "table t{} has another key type", spec.id);
            return table;
        }
        let id = spec.id;
        self.execute(&match spec.key_type {
            KeyType::Binary => {
                let suffix = if spec.compact { " WITHOUT ROWID" } else { "" };
                format!("CREATE TABLE IF NOT EXISTS t{id} (key BLOB PRIMARY KEY, value BLOB){suffix}")
            }
            KeyType::Int64 => format!("CREATE TABLE IF NOT EXISTS t{id} (key INTEGER PRIMARY KEY, value BLOB)"),
        });
        let table = Table { spec, has_primary_key: true };
        self.tables.borrow_mut().insert(id, table);
        table
    }

    pub fn has_table(&self, spec: TableSpec) -> bool {
        self.table(spec).is_some()
    }

    pub fn get(&self, spec: TableSpec, key: &[u8]) -> Option<Vec<u8>> {
        self.table(spec)?;
        let id = spec.id;
        self.run(
            Query::Get,
            id,
            0,
            || format!("SELECT value FROM t{id} WHERE key=?"),
            |statement| {
                bind_key(statement, 1, spec, key);
                self.step(statement).then(|| statement.column_blob(0).to_vec())
            },
        )
    }

    pub fn exists(&self, spec: TableSpec, key: &[u8]) -> bool {
        if self.table(spec).is_none() {
            return false;
        }
        let id = spec.id;
        self.run(
            Query::Exists,
            id,
            0,
            || format!("SELECT key FROM t{id} WHERE key=?"),
            |statement| {
                bind_key(statement, 1, spec, key);
                self.step(statement)
            },
        )
    }

    pub fn range(
        &self,
        spec: TableSpec,
        start: &[u8],
        end: &[u8],
        limit: i64,
        mut row: impl FnMut(&[u8], &[u8]) -> bool,
    ) {
        self.range_rows(spec, start, end, limit, true, &mut row);
    }

    pub fn range_keys(
        &self,
        spec: TableSpec,
        start: &[u8],
        end: &[u8],
        limit: i64,
        mut row: impl FnMut(&[u8]) -> bool,
    ) {
        self.range_rows(spec, start, end, limit, false, &mut |key, _| row(key));
    }

    fn range_rows(
        &self,
        spec: TableSpec,
        start: &[u8],
        end: &[u8],
        limit: i64,
        values: bool,
        row: &mut dyn FnMut(&[u8], &[u8]) -> bool,
    ) {
        if start == end || self.table(spec).is_none() {
            return;
        }
        let ascending = match spec.key_type {
            KeyType::Binary => start < end,
            KeyType::Int64 => integer_key(start) < integer_key(end),
        };
        let (low, high) = if ascending { (start, end) } else { (end, start) };
        let limited = limit > 0;
        let sql = || {
            let columns = if values { "key, value" } else { "key" };
            let order = if ascending { "ASC" } else { "DESC" };
            let suffix = if limited { " LIMIT ?" } else { "" };
            format!("SELECT {columns} FROM t{} WHERE key > ? AND key < ? ORDER BY key {order}{suffix}", spec.id)
        };
        self.run(Query::Range { values, ascending, limited }, spec.id, 0, sql, |statement| {
            bind_key(statement, 1, spec, low);
            bind_key(statement, 2, spec, high);
            if limited {
                statement.bind_i64(3, limit);
            }
            self.rows(statement, spec, values, row);
        });
    }

    fn rows(
        &self,
        statement: &mut Statement,
        spec: TableSpec,
        values: bool,
        row: &mut dyn FnMut(&[u8], &[u8]) -> bool,
    ) {
        while self.step(statement) {
            let value = if values { statement.column_blob(1) } else { &[] };
            let proceed = match spec.key_type {
                KeyType::Binary => row(statement.column_blob(0), value),
                KeyType::Int64 => row(&statement.column_i64(0).to_be_bytes(), value),
            };
            if !proceed {
                break;
            }
        }
    }

    pub fn filtered_range(
        &self,
        spec: TableSpec,
        start: &[u8],
        end: &[u8],
        limit: i64,
        mut row: impl FnMut(&[u8], &[u8]) -> Filter,
    ) {
        self.filtered_rows(spec, start, end, limit, true, &mut row);
    }

    pub fn filtered_range_keys(
        &self,
        spec: TableSpec,
        start: &[u8],
        end: &[u8],
        limit: i64,
        mut row: impl FnMut(&[u8]) -> Filter,
    ) {
        self.filtered_rows(spec, start, end, limit, false, &mut |key, _| row(key));
    }

    fn filtered_rows(
        &self,
        spec: TableSpec,
        start: &[u8],
        end: &[u8],
        limit: i64,
        values: bool,
        row: &mut dyn FnMut(&[u8], &[u8]) -> Filter,
    ) {
        let mut from = start.to_vec();
        let mut accepted = 0;
        while limit <= 0 || accepted < limit {
            let mut stopped = false;
            let mut last = None;
            self.range_rows(spec, &from, end, limit, values, &mut |key, value| {
                last = Some(key.to_vec());
                match row(key, value) {
                    Filter::Accept => {
                        accepted += 1;
                        stopped = values && limit > 0 && accepted >= limit;
                    }
                    Filter::Skip => {}
                    Filter::Stop => stopped = true,
                }
                !stopped
            });
            match last {
                Some(key) if !stopped => from = key,
                _ => break,
            }
        }
    }

    pub fn scan(&self, spec: TableSpec, mut row: impl FnMut(&[u8], &[u8]) -> bool) {
        self.scan_rows(spec, true, &mut row);
    }

    pub fn scan_keys(&self, spec: TableSpec, mut row: impl FnMut(&[u8]) -> bool) {
        self.scan_rows(spec, false, &mut |key, _| row(key));
    }

    fn scan_rows(&self, spec: TableSpec, values: bool, row: &mut dyn FnMut(&[u8], &[u8]) -> bool) {
        if self.table(spec).is_none() {
            return;
        }
        let sql = || {
            let columns = if values { "key, value" } else { "key" };
            format!("SELECT {columns} FROM t{} ORDER BY key ASC", spec.id)
        };
        self.run(Query::Scan { values }, spec.id, 0, sql, |statement| self.rows(statement, spec, values, row));
    }

    pub fn set(&self, spec: TableSpec, key: &[u8], value: &[u8]) {
        let table = self.ensure_table(spec);
        if !table.has_primary_key {
            let query = if self.exists(spec, key) { Query::Update } else { Query::Insert };
            return self.write(query, spec, key, value);
        }
        self.write(Query::InsertOrReplace, spec, key, value);
    }

    pub fn set_or_ignore(&self, spec: TableSpec, key: &[u8], value: &[u8]) {
        let table = self.ensure_table(spec);
        if table.has_primary_key {
            self.write(Query::InsertOrIgnore, spec, key, value);
        } else if !self.exists(spec, key) {
            self.write(Query::Insert, spec, key, value);
        }
    }

    fn write(&self, query: Query, spec: TableSpec, key: &[u8], value: &[u8]) {
        let id = spec.id;
        let sql = || match query {
            Query::Update => format!("UPDATE t{id} SET value=?2 WHERE key=?1"),
            Query::InsertOrReplace => {
                format!(
                    "INSERT INTO t{id} (key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value=excluded.value"
                )
            }
            Query::InsertOrIgnore => format!("INSERT INTO t{id} (key, value) VALUES(?, ?) ON CONFLICT(key) DO NOTHING"),
            _ => format!("INSERT INTO t{id} (key, value) VALUES(?, ?)"),
        };
        self.run(query, id, 0, sql, |statement| {
            bind_key(statement, 1, spec, key);
            statement.bind_blob(2, value);
            self.finish(statement);
        });
    }

    fn select_secure_delete(&self, secure: bool) {
        if self.secure_delete.replace(secure) != secure {
            self.execute(&format!("PRAGMA secure_delete={}", i32::from(secure)));
        }
    }

    pub fn remove(&self, spec: TableSpec, key: &[u8], secure: bool) {
        if self.table(spec).is_none() {
            return;
        }
        self.select_secure_delete(secure);
        let id = spec.id;
        self.run(
            Query::Delete,
            id,
            0,
            || format!("DELETE FROM t{id} WHERE key=?"),
            |statement| {
                bind_key(statement, 1, spec, key);
                self.finish(statement);
            },
        );
    }

    pub fn remove_range(&self, spec: TableSpec, start: &[u8], end: &[u8]) {
        if self.table(spec).is_none() {
            return;
        }
        let id = spec.id;
        self.run(
            Query::DeleteRange,
            id,
            0,
            || format!("DELETE FROM t{id} WHERE key >= ? AND key <= ?"),
            |statement| {
                bind_key(statement, 1, spec, start.min(end));
                bind_key(statement, 2, spec, start.max(end));
                self.finish(statement);
            },
        );
    }

    pub fn copy(&self, from: TableSpec, from_key: &[u8], to: TableSpec, to_key: &[u8]) {
        if self.table(from).is_none() {
            return;
        }
        self.ensure_table(to);
        let sql =
            || format!("INSERT INTO t{} (key, value) SELECT ?, t{1}.value FROM t{1} WHERE t{1}.key=?", to.id, from.id);
        self.run(Query::Copy, from.id, to.id, sql, |statement| {
            bind_key(statement, 1, to, to_key);
            bind_key(statement, 2, from, from_key);
            let _ = statement.step();
        });
    }

    pub fn rename(&self, from: TableSpec, to: TableSpec) {
        let table = self.ensure_table(from);
        self.execute(&format!("ALTER TABLE t{} RENAME TO t{}", from.id, to.id));
        let mut tables = self.tables.borrow_mut();
        tables.remove(&from.id);
        tables.insert(to.id, Table { spec: TableSpec { id: to.id, ..table.spec }, ..table });
    }

    pub fn remove_all(&self, spec: TableSpec) {
        let _ = self.with_connection(|connection| connection.execute(&format!("DELETE FROM t{}", spec.id)));
    }

    pub fn remove_table(&self, spec: TableSpec) {
        let _ = self.with_connection(|connection| connection.execute(&format!("DROP TABLE t{}", spec.id)));
        self.tables.borrow_mut().remove(&spec.id);
    }

    pub fn count(&self, spec: TableSpec) -> i64 {
        self.ensure_table(spec);
        self.count_rows(&format!("SELECT COUNT(*) FROM t{}", spec.id), |_| {})
    }

    pub fn count_range(&self, spec: TableSpec, start: &[u8], end: &[u8]) -> i64 {
        self.ensure_table(spec);
        self.count_rows(&format!("SELECT COUNT(*) FROM t{} WHERE key > ? AND key < ?", spec.id), |statement| {
            bind_key(statement, 1, spec, start);
            bind_key(statement, 2, spec, end);
        })
    }

    fn count_rows(&self, sql: &str, bind: impl FnOnce(&mut Statement)) -> i64 {
        let prepared = self.with_connection(|connection| connection.prepare(sql));
        let mut statement = prepared.unwrap_or_else(|error| self.fail(error));
        bind(&mut statement);
        if self.step(&mut statement) {
            statement.column_i64(0)
        } else {
            0
        }
    }

    pub fn text_set(&self, id: i32, collection: &str, item: &str, contents: &str, tags: &str) {
        if !self.text_tables.borrow().contains(&id) {
            self.execute(&format!(
                "CREATE VIRTUAL TABLE IF NOT EXISTS ft{id} USING fts5(collectionId, itemId, contents, tags)"
            ));
            self.text_tables.borrow_mut().push(id);
            self.execute(&format!("INSERT OR IGNORE INTO __meta_fulltext_tables(name) VALUES ({id})"));
        }
        let sql = || format!("INSERT INTO ft{id} (collectionId, itemId, contents, tags) VALUES(?, ?, ?, ?)");
        self.run(Query::TextInsert, id, 0, sql, |statement| {
            for (index, text) in [collection, item, contents, tags].into_iter().enumerate() {
                statement.bind_text(index as i32 + 1, text);
            }
            self.finish(statement);
        });
    }

    pub fn text_remove(&self, id: i32, items: &[String], secure: bool) {
        if !self.text_tables.borrow().contains(&id) {
            return;
        }
        let sql = || format!("SELECT rowid FROM ft{id} WHERE ft{id} MATCH 'itemId:\"' || ?1 || '\"' AND itemId=?1");
        let rows = self.run(Query::TextFind, id, 0, sql, |statement| {
            let mut rows = Vec::with_capacity(items.len());
            for item in items {
                statement.bind_text(1, item);
                while self.step(statement) {
                    rows.push(statement.column_i64(0));
                }
                statement.reset();
            }
            rows
        });
        self.select_secure_delete(secure);
        let sql = || format!("DELETE FROM ft{id} WHERE rowid=?");
        self.run(Query::TextDelete, id, 0, sql, |statement| {
            for row in rows {
                statement.bind_i64(1, row);
                self.finish(statement);
                statement.reset();
            }
        });
    }

    pub fn text_match(
        &self,
        id: i32,
        collection: Option<&str>,
        query: &str,
        tags: Option<&str>,
        mut row: impl FnMut(&str, &str) -> bool,
    ) {
        if !self.text_tables.borrow().contains(&id) {
            return;
        }
        let tags = tags.filter(|_| collection.is_some());
        let sql = || {
            let mut pattern = String::from("'contents:\"' || ? || '\"");
            if collection.is_some() {
                pattern.push_str(" AND collectionId:\"' || ? || '\"");
            }
            if tags.is_some() {
                pattern.push_str(" AND tags:\"' || ? || '\"");
            }
            format!("SELECT collectionId, itemId FROM ft{id} WHERE ft{id} MATCH {pattern}'")
        };
        let kind = Query::TextMatch { collection: collection.is_some(), tags: tags.is_some() };
        self.run(kind, id, 0, sql, |statement| {
            let texts = [Some(query), collection, tags];
            for (index, text) in texts.into_iter().flatten().enumerate() {
                statement.bind_text(index as i32 + 1, text);
            }
            while let Ok(true) = statement.step() {
                let (Some(collection), Some(item)) = (statement.column_text(0), statement.column_text(1)) else {
                    continue;
                };
                if !row(&collection, &item) {
                    break;
                }
            }
        });
    }

    pub fn export_encrypted(&self, base_path: &str, key: &CipherKey) {
        let _ = fs::create_dir_all(base_path);
        let path = Path::new(base_path).join("db_sqlite").to_string_lossy().replace('\'', "''");
        self.execute(&format!("ATTACH DATABASE '{path}' AS encrypted KEY \"x'{}'\"", key.hex()));
        self.execute("SELECT sqlcipher_export('encrypted')");
        let version = self.with_connection(|connection| first_row(connection, "PRAGMA user_version"));
        let version = version.unwrap_or_else(|error| self.fail(error));
        self.execute(&format!("PRAGMA encrypted.user_version={}", version.first().map_or("0", String::as_str)));
        self.execute("DETACH DATABASE encrypted");
    }

    pub fn vacuum(&self) {
        self.execute("VACUUM");
        self.execute("PRAGMA wal_checkpoint(TRUNCATE)");
    }

    pub fn drop_database(&self) -> Result<(), OpenFailure> {
        assert!(!self.options.is_read_only, "a read-only connection cannot drop the database");
        self.close();
        remove_database_files(&self.database_path);
        if Path::new(&self.database_path).exists() {
            return Err(OpenFailure::Unavailable(sqlite::BUSY));
        }
        self.connect(&mut ())?;
        self.tables.borrow_mut().clear();
        Ok(())
    }

    pub fn close(&self) {
        self.statements.borrow_mut().clear();
        *self.connection.borrow_mut() = None;
        self.secure_delete.set(false);
    }
}

fn bind_key(statement: &mut Statement, index: i32, spec: TableSpec, key: &[u8]) {
    match spec.key_type {
        KeyType::Binary => statement.bind_blob(index, key),
        KeyType::Int64 => statement.bind_i64(index, integer_key(key)),
    }
}

fn integer_key(key: &[u8]) -> i64 {
    i64::from_be_bytes(key.try_into().expect("an integer key has 8 bytes"))
}

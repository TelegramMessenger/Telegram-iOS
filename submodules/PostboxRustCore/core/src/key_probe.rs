use std::env;
use std::fs::{self, File};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

use postbox_sqlite::{self as sqlite, Connection};

use crate::value_box::{configure_cipher, file_length, first_rows, schema_status, CipherKey, Encryption, BUSY_TIMEOUT};

const PAGE_SIZE: usize = 4096;
const HEADER: &[u8] = b"SQLite format 3\0";
const MAIN_FILE_ATTEMPTS: u32 = 3;
const PAGE_ATTEMPTS: u32 = 4;
const MAIN_FILE_RETRY: Duration = Duration::from_millis(50);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeyState {
    Missing,
    Plaintext,
    Current,
    Previous,
    Unreadable,
    Unavailable(i32),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct KeyProbe {
    pub state: KeyState,
    pub plaintext_code: Option<i32>,
    pub current_code: Option<i32>,
    pub previous_code: Option<i32>,
}

struct TemporaryDirectory(PathBuf);

impl TemporaryDirectory {
    fn create() -> Option<Self> {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let name = format!("postbox-key-probe-{}-{}", process::id(), NEXT.fetch_add(1, Ordering::Relaxed));
        let path = env::temp_dir().join(name);
        fs::create_dir(&path).ok()?;
        Some(Self(path))
    }
}

impl Drop for TemporaryDirectory {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn has_wal(database_path: &str) -> bool {
    file_length(&format!("{database_path}-wal")).is_some_and(|length| length > 0)
}

fn keyed_schema_code(connection: &Connection, hex_key: Option<&str>) -> i32 {
    configure_cipher(connection, hex_key).map_or_else(|error| error.code, |()| schema_status(connection))
}

fn main_file_code(database_path: &str, hex_key: Option<&str>) -> i32 {
    let mut code = sqlite::ERROR;
    for attempt in 0..MAIN_FILE_ATTEMPTS {
        if attempt > 0 {
            std::thread::sleep(MAIN_FILE_RETRY);
        }
        code = match Connection::open_immutable(database_path) {
            Ok(connection) => keyed_schema_code(&connection, hex_key),
            Err(error) => error.code,
        };
        if !sqlite::is_transient(code) && sqlite::primary_code(code) != sqlite::CORRUPT {
            break;
        }
    }
    code
}

fn wal_aware_code(database_path: &str, hex_key: Option<&str>) -> i32 {
    match Connection::open(database_path, true) {
        Ok(connection) => {
            connection.set_busy_timeout(BUSY_TIMEOUT);
            keyed_schema_code(&connection, hex_key)
        }
        Err(error) => error.code,
    }
}

fn read_first_page(database_path: &str) -> Option<Vec<u8>> {
    let mut page = Vec::with_capacity(PAGE_SIZE);
    File::open(database_path).ok()?.take(PAGE_SIZE as u64).read_to_end(&mut page).ok()?;
    Some(page)
}

fn page_integrity_code(page: &[u8], hex_key: &str) -> i32 {
    let Some(directory) = TemporaryDirectory::create() else { return sqlite::CANTOPEN };
    let copy = directory.0.join("db_sqlite");
    if fs::write(&copy, page).is_err() {
        return sqlite::CANTOPEN;
    }
    let connection = match Connection::open(&copy.to_string_lossy(), true) {
        Ok(connection) => connection,
        Err(error) => return error.code,
    };
    let failures = configure_cipher(&connection, Some(hex_key))
        .and_then(|()| first_rows(&connection, "PRAGMA cipher_integrity_check"));
    match failures {
        Ok(failures) if failures.is_empty() => sqlite::OK,
        Ok(failures) if failures == ["HMAC verification failed for page 1"] => sqlite::NOTADB,
        Ok(_) => sqlite::CORRUPT,
        Err(error) => error.code,
    }
}

fn first_page_code(database_path: &str, hex_key: &str) -> i32 {
    let mut rejected = None;
    for _ in 0..PAGE_ATTEMPTS {
        let Some(page) = read_first_page(database_path) else { return sqlite::CANTOPEN };
        if rejected.as_ref() == Some(&page) {
            break;
        }
        let page_size = page
            .get(16..18)
            .filter(|_| page.starts_with(HEADER))
            .map(|size| usize::from(size[0]) << 8 | usize::from(size[1]));
        if page_size.is_some_and(|size| size != PAGE_SIZE) {
            return sqlite::CORRUPT;
        }
        if page_size.is_some() && page.len() == PAGE_SIZE {
            let code = page_integrity_code(&page, hex_key);
            if sqlite::primary_code(code) != sqlite::NOTADB {
                return code;
            }
        }
        rejected = Some(page);
    }
    sqlite::NOTADB
}

fn encrypted_code(database_path: &str, hex_key: &str) -> i32 {
    let page_code = first_page_code(database_path, hex_key);
    let is_key_rejected = sqlite::primary_code(page_code) == sqlite::NOTADB;
    if page_code != sqlite::OK && !is_key_rejected {
        return page_code;
    }
    let code = if is_key_rejected { sqlite::NOTADB } else { main_file_code(database_path, Some(hex_key)) };
    if code == sqlite::OK || sqlite::is_transient(code) {
        return code;
    }
    if has_wal(database_path) {
        let wal_code = wal_aware_code(database_path, Some(hex_key));
        if wal_code == sqlite::OK || sqlite::is_transient(wal_code) {
            return wal_code;
        }
    }
    match sqlite::primary_code(code) {
        sqlite::NOTADB if !is_key_rejected => sqlite::CORRUPT,
        _ => code,
    }
}

pub fn main_file_status(database_path: &str, key: Option<&CipherKey>) -> i32 {
    main_file_code(database_path, key.map(CipherKey::hex).as_deref())
}

pub fn wal_aware_status(database_path: &str, key: Option<&CipherKey>) -> i32 {
    wal_aware_code(database_path, key.map(CipherKey::hex).as_deref())
}

pub fn first_page_status(database_path: &str, key: &CipherKey) -> i32 {
    first_page_code(database_path, &key.hex())
}

pub fn key_status(database_path: &str, key: &CipherKey) -> i32 {
    encrypted_code(database_path, &key.hex())
}

pub fn probe_key(base_path: &str, encryption: &Encryption) -> KeyProbe {
    let database_path = format!("{base_path}/db_sqlite");
    let probe = |state, [plaintext_code, current_code, previous_code]: [Option<i32>; 3]| KeyProbe {
        state,
        plaintext_code,
        current_code,
        previous_code,
    };
    let mut codes = [None; 3];
    if !Path::new(&database_path).exists() {
        return probe(KeyState::Missing, codes);
    }
    let previous = encryption.previous.as_ref();
    if file_length(&database_path) == Some(0) && has_wal(&database_path) {
        let code = Some(sqlite::EMPTY);
        return probe(KeyState::Unavailable(sqlite::EMPTY), [code, code, previous.and(code)]);
    }
    let candidates = [
        (KeyState::Plaintext, Some(None)),
        (KeyState::Current, Some(Some(&encryption.current))),
        (KeyState::Previous, previous.map(Some)),
    ];
    for (index, (state, key)) in candidates.into_iter().enumerate() {
        let Some(key) = key else { continue };
        let code = key.map_or_else(|| main_file_code(&database_path, None), |key| key_status(&database_path, key));
        codes[index] = Some(code);
        if code == sqlite::OK {
            return probe(state, codes);
        }
        if sqlite::is_transient(code) {
            return probe(KeyState::Unavailable(code), codes);
        }
    }
    if has_wal(&database_path) {
        let code = wal_aware_code(&database_path, None);
        if code == sqlite::OK {
            codes[0] = Some(code);
            return probe(KeyState::Plaintext, codes);
        }
        if sqlite::is_transient(code) {
            return probe(KeyState::Unavailable(code), codes);
        }
    }
    probe(KeyState::Unreadable, codes)
}

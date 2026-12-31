#![deny(unsafe_op_in_unsafe_fn)]

pub mod crypto;
pub mod process;
pub mod volume;

use std::ffi::{c_char, c_int, c_uint, c_void, CStr, CString};
use std::rc::Rc;
use std::{ptr, slice};

pub const OK: i32 = 0;
pub const ERROR: i32 = 1;
pub const BUSY: i32 = 5;
pub const LOCKED: i32 = 6;
pub const NOMEM: i32 = 7;
pub const INTERRUPT: i32 = 9;
pub const IOERR: i32 = 10;
pub const CORRUPT: i32 = 11;
pub const FULL: i32 = 13;
pub const CANTOPEN: i32 = 14;
pub const PROTOCOL: i32 = 15;
pub const EMPTY: i32 = 16;
pub const CONSTRAINT: i32 = 19;
pub const NOTADB: i32 = 26;
const ROW: i32 = 100;
const DONE: i32 = 101;

const OPEN_READONLY: c_int = 0x1;
const OPEN_READWRITE: c_int = 0x2;
const OPEN_CREATE: c_int = 0x4;
const OPEN_URI: c_int = 0x40;
const OPEN_FULLMUTEX: c_int = 0x10000;
const PREPARE_PERSISTENT: c_uint = 1;
const FCNTL_HAS_MOVED: c_int = 20;
const DBSTATUS_CACHE_USED: c_int = 1;
const DBCONFIG_ENABLE_QPSG: c_int = 1007;

#[repr(C)]
struct RawDatabase {
    _private: [u8; 0],
}

#[repr(C)]
struct RawStatement {
    _private: [u8; 0],
}

type Destructor = Option<unsafe extern "C" fn(*mut c_void)>;
type ExecCallback = Option<unsafe extern "C" fn(*mut c_void, c_int, *mut *mut c_char, *mut *mut c_char) -> c_int>;

extern "C" {
    fn sqlite3_open_v2(path: *const c_char, db: *mut *mut RawDatabase, flags: c_int, vfs: *const c_char) -> c_int;
    fn sqlite3_close(db: *mut RawDatabase) -> c_int;
    fn sqlite3_db_config(db: *mut RawDatabase, op: c_int, ...) -> c_int;
    fn sqlite3_busy_timeout(db: *mut RawDatabase, milliseconds: c_int) -> c_int;
    fn sqlite3_system_errno(db: *mut RawDatabase) -> c_int;
    fn sqlite3_extended_errcode(db: *mut RawDatabase) -> c_int;
    fn sqlite3_errmsg(db: *mut RawDatabase) -> *const c_char;
    fn sqlite3_exec(
        db: *mut RawDatabase,
        sql: *const c_char,
        callback: ExecCallback,
        context: *mut c_void,
        message: *mut *mut c_char,
    ) -> c_int;
    fn sqlite3_prepare_v3(
        db: *mut RawDatabase,
        sql: *const c_char,
        length: c_int,
        flags: c_uint,
        statement: *mut *mut RawStatement,
        tail: *mut *const c_char,
    ) -> c_int;
    fn sqlite3_step(statement: *mut RawStatement) -> c_int;
    fn sqlite3_reset(statement: *mut RawStatement) -> c_int;
    fn sqlite3_clear_bindings(statement: *mut RawStatement) -> c_int;
    fn sqlite3_finalize(statement: *mut RawStatement) -> c_int;
    fn sqlite3_bind_blob(
        statement: *mut RawStatement,
        index: c_int,
        data: *const c_void,
        length: c_int,
        destructor: Destructor,
    ) -> c_int;
    fn sqlite3_bind_text(
        statement: *mut RawStatement,
        index: c_int,
        data: *const c_char,
        length: c_int,
        destructor: Destructor,
    ) -> c_int;
    fn sqlite3_bind_int64(statement: *mut RawStatement, index: c_int, value: i64) -> c_int;
    fn sqlite3_column_blob(statement: *mut RawStatement, index: c_int) -> *const c_void;
    fn sqlite3_column_bytes(statement: *mut RawStatement, index: c_int) -> c_int;
    fn sqlite3_column_int64(statement: *mut RawStatement, index: c_int) -> i64;
    fn sqlite3_column_count(statement: *mut RawStatement) -> c_int;
    fn sqlite3_file_control(db: *mut RawDatabase, name: *const c_char, op: c_int, argument: *mut c_void) -> c_int;
    fn sqlite3_db_release_memory(db: *mut RawDatabase) -> c_int;
    fn sqlite3_db_status(
        db: *mut RawDatabase,
        op: c_int,
        current: *mut c_int,
        highest: *mut c_int,
        reset: c_int,
    ) -> c_int;
}

fn transient() -> Destructor {
    // SAFETY: SQLite defines SQLITE_TRANSIENT as the destructor value -1, which it compares and never calls.
    unsafe { std::mem::transmute::<isize, Destructor>(-1) }
}

struct Handle(*mut RawDatabase);

impl Drop for Handle {
    fn drop(&mut self) {
        // SAFETY: the pointer came from sqlite3_open_v2, every statement holds this handle alive and finalizes first.
        unsafe { sqlite3_close(self.0) };
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct OpenError {
    pub code: i32,
    pub system_errno: i32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Error {
    pub code: i32,
    pub message: String,
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "SQL error {}: {}", self.code, self.message)
    }
}

impl std::error::Error for Error {}

pub struct Connection {
    handle: Rc<Handle>,
}

impl Connection {
    pub fn open(path: &str, read_only: bool) -> Result<Self, OpenError> {
        Self::open_with(path, if read_only { OPEN_READONLY } else { OPEN_CREATE | OPEN_READWRITE | OPEN_FULLMUTEX })
    }

    pub fn open_immutable(path: &str) -> Result<Self, OpenError> {
        let mut uri = String::from(if path.starts_with("//") { "file://" } else { "file:" });
        for byte in path.bytes() {
            if byte.is_ascii_alphanumeric() || b"/-._~".contains(&byte) {
                uri.push(byte.into());
            } else {
                uri.push_str(&format!("%{byte:02X}"));
            }
        }
        Self::open_with(&(uri + "?immutable=1"), OPEN_READONLY | OPEN_URI)
    }

    fn open_with(location: &str, flags: c_int) -> Result<Self, OpenError> {
        let location = CString::new(location).map_err(|_| OpenError { code: CANTOPEN, system_errno: 0 })?;
        let mut raw = ptr::null_mut();
        // SAFETY: the path is NUL terminated and `raw` is a valid place for the handle.
        let code = unsafe { sqlite3_open_v2(location.as_ptr(), &mut raw, flags, ptr::null()) };
        if code != OK {
            // SAFETY: a failed open still returns a handle or null; both functions accept that handle once.
            let system_errno = if raw.is_null() { 0 } else { unsafe { sqlite3_system_errno(raw) } };
            unsafe { sqlite3_close(raw) };
            return Err(OpenError { code, system_errno });
        }
        // SAFETY: the handle is open, and this option takes an int and a pointer to an int, which may be null.
        unsafe { sqlite3_db_config(raw, DBCONFIG_ENABLE_QPSG, 1 as c_int, ptr::null_mut::<c_int>()) };
        Ok(Self { handle: Rc::new(Handle(raw)) })
    }

    pub fn close(self) -> Result<(), Self> {
        match Rc::try_unwrap(self.handle) {
            Ok(_) => Ok(()),
            Err(handle) => Err(Self { handle }),
        }
    }

    pub fn set_busy_timeout(&self, milliseconds: i32) {
        // SAFETY: the handle is open.
        unsafe { sqlite3_busy_timeout(self.handle.0, milliseconds) };
    }

    pub fn error(&self, code: i32) -> Error {
        // SAFETY: SQLite returns a NUL terminated text that stays valid until the next call on this handle.
        let message = unsafe {
            let text = sqlite3_errmsg(self.handle.0);
            if text.is_null() {
                String::new()
            } else {
                CStr::from_ptr(text).to_string_lossy().into_owned()
            }
        };
        Error { code, message }
    }

    pub fn extended_error_code(&self) -> i32 {
        // SAFETY: the handle is open.
        unsafe { sqlite3_extended_errcode(self.handle.0) }
    }

    pub fn execute(&self, sql: &str) -> Result<(), Error> {
        let text = CString::new(sql).map_err(|_| Error { code: ERROR, message: "NUL in SQL".into() })?;
        // SAFETY: the handle is open, the text is NUL terminated and no callback is given.
        let code = unsafe { sqlite3_exec(self.handle.0, text.as_ptr(), None, ptr::null_mut(), ptr::null_mut()) };
        if code == OK {
            Ok(())
        } else {
            Err(self.error(code))
        }
    }

    pub fn prepare(&self, sql: &str) -> Result<Statement, Error> {
        let length = c_int::try_from(sql.len()).map_err(|_| Error { code: ERROR, message: "SQL too long".into() })?;
        let mut raw = ptr::null_mut();
        // SAFETY: the handle is open and the text is read for exactly `length` bytes.
        let code = unsafe {
            sqlite3_prepare_v3(
                self.handle.0,
                sql.as_ptr().cast(),
                length,
                PREPARE_PERSISTENT,
                &mut raw,
                ptr::null_mut(),
            )
        };
        if code != OK || raw.is_null() {
            return Err(self.error(if code == OK { ERROR } else { code }));
        }
        Ok(Statement { raw, connection: Connection { handle: self.handle.clone() } })
    }

    pub fn has_moved(&self) -> bool {
        let mut moved: c_int = 0;
        // SAFETY: this file control writes one int to the argument.
        let code = unsafe {
            sqlite3_file_control(self.handle.0, c"main".as_ptr(), FCNTL_HAS_MOVED, (&mut moved as *mut c_int).cast())
        };
        code == OK && moved != 0
    }

    pub fn release_memory(&self) {
        // SAFETY: the handle is open.
        unsafe { sqlite3_db_release_memory(self.handle.0) };
    }

    pub fn cache_used(&self) -> i32 {
        let (mut current, mut highest) = (0, 0);
        // SAFETY: both places are valid ints.
        unsafe { sqlite3_db_status(self.handle.0, DBSTATUS_CACHE_USED, &mut current, &mut highest, 0) };
        current
    }
}

pub struct Statement {
    raw: *mut RawStatement,
    connection: Connection,
}

impl Statement {
    pub fn bind_blob(&mut self, index: i32, value: &[u8]) {
        let length = c_int::try_from(value.len()).expect("blob longer than SQLite allows");
        // SAFETY: SQLite copies `length` bytes before the call returns.
        let code = unsafe { sqlite3_bind_blob(self.raw, index, value.as_ptr().cast(), length, transient()) };
        assert_eq!(code, OK, "bind");
    }

    pub fn bind_text(&mut self, index: i32, value: &str) {
        let length = c_int::try_from(value.len()).expect("text longer than SQLite allows");
        // SAFETY: SQLite copies `length` bytes before the call returns.
        let code = unsafe { sqlite3_bind_text(self.raw, index, value.as_ptr().cast(), length, transient()) };
        assert_eq!(code, OK, "bind");
    }

    pub fn bind_i64(&mut self, index: i32, value: i64) {
        // SAFETY: the statement is valid until drop.
        let code = unsafe { sqlite3_bind_int64(self.raw, index, value) };
        assert_eq!(code, OK, "bind");
    }

    pub fn step(&mut self) -> Result<bool, Error> {
        // SAFETY: the statement is valid until drop.
        match unsafe { sqlite3_step(self.raw) } {
            ROW => Ok(true),
            DONE => Ok(false),
            code => Err(self.connection.error(code)),
        }
    }

    pub fn reset(&mut self) {
        // SAFETY: the statement is valid until drop.
        unsafe {
            sqlite3_reset(self.raw);
            sqlite3_clear_bindings(self.raw);
        }
    }

    pub fn column_count(&self) -> i32 {
        // SAFETY: the statement is valid until drop.
        unsafe { sqlite3_column_count(self.raw) }
    }

    pub fn column_blob(&self, index: i32) -> &[u8] {
        // SAFETY: the bytes stay valid until the next step or reset, which need `&mut self`.
        unsafe {
            let data = sqlite3_column_blob(self.raw, index);
            let length = sqlite3_column_bytes(self.raw, index);
            if data.is_null() || length <= 0 {
                &[]
            } else {
                slice::from_raw_parts(data.cast(), length as usize)
            }
        }
    }

    pub fn column_text(&self, index: i32) -> Option<String> {
        String::from_utf8(self.column_blob(index).to_vec()).ok().filter(|text| !text.is_empty())
    }

    pub fn column_i64(&self, index: i32) -> i64 {
        // SAFETY: the statement is valid until drop.
        unsafe { sqlite3_column_int64(self.raw, index) }
    }
}

impl Drop for Statement {
    fn drop(&mut self) {
        // SAFETY: the statement is finalized once, before the connection it keeps alive.
        unsafe { sqlite3_finalize(self.raw) };
    }
}

pub fn primary_code(code: i32) -> i32 {
    code & 0xff
}

pub fn is_transient(code: i32) -> bool {
    matches!(primary_code(code), BUSY | LOCKED | IOERR | CANTOPEN | PROTOCOL | NOMEM | FULL | INTERRUPT)
}

pub fn is_lock_contention(code: i32) -> bool {
    matches!(primary_code(code), BUSY | LOCKED | PROTOCOL)
}

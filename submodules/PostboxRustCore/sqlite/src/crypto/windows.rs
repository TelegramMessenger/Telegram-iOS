use std::ffi::{c_char, c_int, c_void};
use std::sync::OnceLock;
use std::{ptr, slice};

use crate::{ERROR, OK};

const USE_SYSTEM_RANDOM: u32 = 2;
const HMAC_FLAG: u32 = 8;
const BLOCK: usize = 16;
const BLOCKS_AT_ONCE: usize = 4096;
const LARGEST_INPUT: usize = 1 << 30;
const DECRYPT: c_int = 0;

#[link(name = "bcrypt")]
extern "system" {
    fn BCryptOpenAlgorithmProvider(
        algorithm: *mut *mut c_void,
        name: *const u16,
        implementation: *const u16,
        flags: u32,
    ) -> i32;
    fn BCryptSetProperty(object: *mut c_void, name: *const u16, value: *const u8, length: u32, flags: u32) -> i32;
    fn BCryptGenRandom(algorithm: *mut c_void, output: *mut u8, length: u32, flags: u32) -> i32;
    fn BCryptCreateHash(
        algorithm: *mut c_void,
        hash: *mut *mut c_void,
        object: *mut u8,
        object_length: u32,
        secret: *const u8,
        secret_length: u32,
        flags: u32,
    ) -> i32;
    fn BCryptHashData(hash: *mut c_void, input: *const u8, length: u32, flags: u32) -> i32;
    fn BCryptFinishHash(hash: *mut c_void, output: *mut u8, length: u32, flags: u32) -> i32;
    fn BCryptDestroyHash(hash: *mut c_void) -> i32;
    fn BCryptDeriveKeyPBKDF2(
        algorithm: *mut c_void,
        password: *const u8,
        password_length: u32,
        salt: *const u8,
        salt_length: u32,
        rounds: u64,
        key: *mut u8,
        key_length: u32,
        flags: u32,
    ) -> i32;
    fn BCryptGenerateSymmetricKey(
        algorithm: *mut c_void,
        key: *mut *mut c_void,
        object: *mut u8,
        object_length: u32,
        secret: *const u8,
        secret_length: u32,
        flags: u32,
    ) -> i32;
    fn BCryptEncrypt(
        key: *mut c_void,
        input: *const u8,
        input_length: u32,
        padding: *const c_void,
        iv: *mut u8,
        iv_length: u32,
        output: *mut u8,
        output_length: u32,
        written: *mut u32,
        flags: u32,
    ) -> i32;
    fn BCryptDecrypt(
        key: *mut c_void,
        input: *const u8,
        input_length: u32,
        padding: *const c_void,
        iv: *mut u8,
        iv_length: u32,
        output: *mut u8,
        output_length: u32,
        written: *mut u32,
        flags: u32,
    ) -> i32;
    fn BCryptDestroyKey(key: *mut c_void) -> i32;
}

struct Algorithm {
    name: &'static str,
    chaining: Option<&'static str>,
    flags: u32,
    handle: OnceLock<Handle>,
}

#[derive(Clone, Copy)]
struct Handle(*mut c_void);

// SAFETY: Windows allows the use of an algorithm's handle in any thread, and it stays open until the process ends.
unsafe impl Send for Handle {}
// SAFETY: as above.
unsafe impl Sync for Handle {}

static MD5: Algorithm = Algorithm::new("MD5", None, 0);
static HMACS: [Algorithm; 3] = [
    Algorithm::new("SHA1", None, HMAC_FLAG),
    Algorithm::new("SHA256", None, HMAC_FLAG),
    Algorithm::new("SHA512", None, HMAC_FLAG),
];
const HMAC_LENGTHS: [usize; 3] = [20, 32, 64];
const SHA256: usize = 1;
static BLOCK_CIPHER: Algorithm = Algorithm::new("AES", Some("ChainingModeECB"), 0);
static PAGE_CIPHER: Algorithm = Algorithm::new("AES", Some("ChainingModeCBC"), 0);

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

impl Algorithm {
    const fn new(name: &'static str, chaining: Option<&'static str>, flags: u32) -> Self {
        Self { name, chaining, flags, handle: OnceLock::new() }
    }

    fn open(&self) -> Option<Handle> {
        let mut handle = ptr::null_mut();
        // SAFETY: the name ends in a zero, no implementation is asked for, and `handle` is a valid place.
        let status =
            unsafe { BCryptOpenAlgorithmProvider(&mut handle, wide(self.name).as_ptr(), ptr::null(), self.flags) };
        if status != 0 {
            return None;
        }
        let Some(mode) = self.chaining.map(wide) else { return Some(Handle(handle)) };
        let length = size_of_val(mode.as_slice()) as u32;
        let name = wide("ChainingMode");
        // SAFETY: the handle is open, both texts end in a zero, and the value is passed with its length in bytes.
        let status = unsafe { BCryptSetProperty(handle, name.as_ptr(), mode.as_ptr().cast(), length, 0) };
        (status == 0).then_some(Handle(handle))
    }

    fn handle(&self) -> Option<*mut c_void> {
        if let Some(handle) = self.handle.get() {
            return Some(handle.0);
        }
        let handle = self.open()?;
        Some(self.handle.get_or_init(|| handle).0)
    }
}

struct Hash(*mut c_void);

impl Hash {
    fn new(algorithm: &Algorithm, secret: &[u8]) -> Option<Self> {
        let length = u32::try_from(secret.len()).ok()?;
        let secret = if secret.is_empty() { ptr::null() } else { secret.as_ptr() };
        let mut hash = ptr::null_mut();
        // SAFETY: the handle is open, Windows makes the object itself, and the secret is passed with its length.
        let status = unsafe { BCryptCreateHash(algorithm.handle()?, &mut hash, ptr::null_mut(), 0, secret, length, 0) };
        (status == 0).then_some(Self(hash))
    }

    fn add(&mut self, data: &[u8]) -> bool {
        // SAFETY: the hash is valid until drop, and each part is passed with its length.
        data.chunks(LARGEST_INPUT)
            .all(|part| unsafe { BCryptHashData(self.0, part.as_ptr(), part.len() as u32, 0) } == 0)
    }

    fn finish(self, output: &mut [u8]) -> bool {
        // SAFETY: the hash is valid until drop, and the output is passed with its length, which Windows checks.
        unsafe { BCryptFinishHash(self.0, output.as_mut_ptr(), output.len() as u32, 0) == 0 }
    }
}

impl Drop for Hash {
    fn drop(&mut self) {
        // SAFETY: the hash came from BCryptCreateHash and is destroyed once.
        unsafe { BCryptDestroyHash(self.0) };
    }
}

fn hash(algorithm: &Algorithm, secret: &[u8], parts: &[&[u8]], output: &mut [u8]) -> bool {
    Hash::new(algorithm, secret).is_some_and(|mut hash| parts.iter().all(|part| hash.add(part)) && hash.finish(output))
}

pub fn hmac_sha256(key: &[u8], data: &[u8]) -> [u8; 32] {
    let mut output = [0; 32];
    assert!(hash(&HMACS[SHA256], key, &[data], &mut output), "HMAC failed");
    output
}

pub fn md5(data: &[u8]) -> [u8; 16] {
    let mut output = [0; 16];
    assert!(hash(&MD5, &[], &[data], &mut output), "MD5 failed");
    output
}

pub fn fill_random(output: &mut [u8]) -> bool {
    output.chunks_mut(LARGEST_INPUT).all(|part| {
        // SAFETY: the part is writable for its whole length, and this flag goes without an algorithm.
        unsafe { BCryptGenRandom(ptr::null_mut(), part.as_mut_ptr(), part.len() as u32, USE_SYSTEM_RANDOM) == 0 }
    })
}

struct Key(*mut c_void);

impl Key {
    fn new(algorithm: &Algorithm, secret: &[u8]) -> Option<Self> {
        let length = u32::try_from(secret.len()).ok()?;
        let mut key = ptr::null_mut();
        // SAFETY: the handle is open, Windows makes the object itself, and the secret is passed with its length.
        let status = unsafe {
            BCryptGenerateSymmetricKey(algorithm.handle()?, &mut key, ptr::null_mut(), 0, secret.as_ptr(), length, 0)
        };
        (status == 0).then_some(Self(key))
    }

    fn encrypt_blocks(&self, data: &mut [u8]) -> bool {
        let (bytes, length) = (data.as_mut_ptr(), data.len() as u32);
        let mut written = 0;
        // SAFETY: the key is valid until drop, this mode takes no vector, and it may work in place.
        let status = unsafe {
            BCryptEncrypt(self.0, bytes, length, ptr::null(), ptr::null_mut(), 0, bytes, length, &mut written, 0)
        };
        status == 0 && written == length
    }
}

impl Drop for Key {
    fn drop(&mut self) {
        // SAFETY: the key came from BCryptGenerateSymmetricKey and is destroyed once.
        unsafe { BCryptDestroyKey(self.0) };
    }
}

pub struct Cipher {
    key: Key,
    counter: u128,
    keystream: Vec<u8>,
    used: usize,
}

impl Cipher {
    pub fn new(key: &[u8; 32], counter: &[u8; 16]) -> Option<Self> {
        let key = Key::new(&BLOCK_CIPHER, key)?;
        Some(Self { key, counter: u128::from_be_bytes(*counter), keystream: Vec::new(), used: 0 })
    }

    fn refill(&mut self, length: usize) -> bool {
        self.keystream.clear();
        self.used = 0;
        for _ in 0..length.div_ceil(BLOCK).min(BLOCKS_AT_ONCE) {
            self.keystream.extend(self.counter.to_be_bytes());
            self.counter = self.counter.wrapping_add(1);
        }
        self.key.encrypt_blocks(&mut self.keystream)
    }

    pub fn apply(&mut self, mut data: &mut [u8]) -> bool {
        while !data.is_empty() {
            if self.used == self.keystream.len() && !self.refill(data.len()) {
                return false;
            }
            let count = data.len().min(self.keystream.len() - self.used);
            let (part, rest) = data.split_at_mut(count);
            part.iter_mut().zip(&self.keystream[self.used..]).for_each(|(byte, key)| *byte ^= key);
            self.used += count;
            data = rest;
        }
        true
    }
}

type Context = *mut c_void;
type Size = Option<unsafe extern "C" fn(Context) -> c_int>;
type Text = Option<unsafe extern "C" fn(Context) -> *const c_char>;
type Change = Option<unsafe extern "C" fn(*mut Context) -> c_int>;

#[repr(C)]
pub struct Provider {
    initialize: Option<unsafe extern "C" fn() -> c_int>,
    shutdown: Option<unsafe extern "C" fn()>,
    name: Text,
    add_random: Option<unsafe extern "C" fn(Context, *const c_void, c_int) -> c_int>,
    random: Option<unsafe extern "C" fn(Context, *mut c_void, c_int) -> c_int>,
    hmac: Option<
        unsafe extern "C" fn(Context, c_int, *const u8, c_int, *const u8, c_int, *const u8, c_int, *mut u8) -> c_int,
    >,
    derive_key: Option<
        unsafe extern "C" fn(Context, c_int, *const u8, c_int, *const u8, c_int, c_int, c_int, *mut u8) -> c_int,
    >,
    cipher:
        Option<unsafe extern "C" fn(Context, c_int, *const u8, c_int, *const u8, *const u8, c_int, *mut u8) -> c_int>,
    cipher_name: Text,
    key_length: Size,
    vector_length: Size,
    block_length: Size,
    hmac_length: Option<unsafe extern "C" fn(Context, c_int) -> c_int>,
    create_context: Change,
    free_context: Change,
    fips_status: Size,
    version: Text,
    next: *mut Provider,
}

fn code(is_done: bool) -> c_int {
    if is_done {
        OK
    } else {
        ERROR
    }
}

fn hmac_algorithm(algorithm: c_int) -> Option<&'static Algorithm> {
    HMACS.get(usize::try_from(algorithm).ok()?)
}

unsafe fn input<'a>(data: *const u8, length: c_int) -> &'a [u8] {
    match usize::try_from(length) {
        // SAFETY: the caller passes `length` readable bytes.
        Ok(length) if !data.is_null() => unsafe { slice::from_raw_parts(data, length) },
        _ => &[],
    }
}

unsafe extern "C" fn provider_name(_: Context) -> *const c_char {
    c"cng".as_ptr()
}

unsafe extern "C" fn provider_version(_: Context) -> *const c_char {
    c"1".as_ptr()
}

unsafe extern "C" fn cipher_name(_: Context) -> *const c_char {
    c"aes-256-cbc".as_ptr()
}

unsafe extern "C" fn key_length(_: Context) -> c_int {
    32
}

unsafe extern "C" fn block_length(_: Context) -> c_int {
    BLOCK as c_int
}

unsafe extern "C" fn fips_status(_: Context) -> c_int {
    0
}

unsafe extern "C" fn keep_context(_: *mut Context) -> c_int {
    OK
}

unsafe extern "C" fn add_random(_: Context, _: *const c_void, _: c_int) -> c_int {
    OK
}

unsafe extern "C" fn random(_: Context, output: *mut c_void, length: c_int) -> c_int {
    let Ok(length) = usize::try_from(length) else { return ERROR };
    // SAFETY: SQLCipher passes `length` writable bytes.
    code(fill_random(unsafe { slice::from_raw_parts_mut(output.cast(), length) }))
}

unsafe extern "C" fn hmac_length(_: Context, algorithm: c_int) -> c_int {
    usize::try_from(algorithm)
        .ok()
        .and_then(|algorithm| HMAC_LENGTHS.get(algorithm))
        .map_or(0, |length| *length as c_int)
}

unsafe extern "C" fn hmac(
    context: Context,
    algorithm: c_int,
    key: *const u8,
    key_length: c_int,
    first: *const u8,
    first_length: c_int,
    second: *const u8,
    second_length: c_int,
    output: *mut u8,
) -> c_int {
    let Some(kind) = hmac_algorithm(algorithm).filter(|_| !first.is_null()) else { return ERROR };
    // SAFETY: SQLCipher passes each input with its length, the second may be null, and room for the whole code.
    let (key, parts, output) = unsafe {
        let parts = [input(first, first_length), input(second, second_length)];
        let output = slice::from_raw_parts_mut(output, hmac_length(context, algorithm) as usize);
        (input(key, key_length), parts, output)
    };
    code(hash(kind, key, &parts, output))
}

unsafe extern "C" fn derive_key(
    _: Context,
    algorithm: c_int,
    password: *const u8,
    password_length: c_int,
    salt: *const u8,
    salt_length: c_int,
    rounds: c_int,
    key_length: c_int,
    key: *mut u8,
) -> c_int {
    let lengths = [password_length, salt_length, key_length].map(u32::try_from);
    let [Ok(password_length), Ok(salt_length), Ok(key_length)] = lengths else { return ERROR };
    let handle = hmac_algorithm(algorithm).and_then(Algorithm::handle).filter(|_| PAGE_CIPHER.handle().is_some());
    let (Some(handle), Ok(rounds)) = (handle, u64::try_from(rounds)) else { return ERROR };
    // SAFETY: the handle is open, and SQLCipher passes both inputs and the place for the key with their lengths.
    let status = unsafe {
        BCryptDeriveKeyPBKDF2(handle, password, password_length, salt, salt_length, rounds, key, key_length, 0)
    };
    code(status == 0)
}

unsafe extern "C" fn cipher(
    _: Context,
    mode: c_int,
    key: *const u8,
    key_length: c_int,
    vector: *const u8,
    data: *const u8,
    length: c_int,
    output: *mut u8,
) -> c_int {
    // SAFETY: SQLCipher passes the key with its length.
    let key = Key::new(&PAGE_CIPHER, unsafe { input(key, key_length) });
    let (Some(key), Ok(length)) = (key, u32::try_from(length)) else { return ERROR };
    // SAFETY: the vector has the length that `block_length` gives.
    let mut vector: [u8; BLOCK] = unsafe { ptr::read(vector.cast()) };
    let work = if mode == DECRYPT { BCryptDecrypt } else { BCryptEncrypt };
    let (vector, mut written) = (vector.as_mut_ptr(), 0);
    // SAFETY: the key is valid, Windows changes only this copy of the vector, and `output` has room for `length` bytes.
    let status =
        unsafe { work(key.0, data, length, ptr::null(), vector, BLOCK as u32, output, length, &mut written, 0) };
    code(status == 0 && written == length)
}

#[no_mangle]
unsafe extern "C" fn postbox_cipher_setup(provider: *mut Provider) -> c_int {
    let filled = Provider {
        initialize: None,
        shutdown: None,
        name: Some(provider_name),
        add_random: Some(add_random),
        random: Some(random),
        hmac: Some(hmac),
        derive_key: Some(derive_key),
        cipher: Some(cipher),
        cipher_name: Some(cipher_name),
        key_length: Some(key_length),
        vector_length: Some(block_length),
        block_length: Some(block_length),
        hmac_length: Some(hmac_length),
        create_context: Some(keep_context),
        free_context: Some(keep_context),
        fips_status: Some(fips_status),
        version: Some(provider_version),
        next: ptr::null_mut(),
    };
    // SAFETY: SQLCipher passes a place for one provider, which has the layout above.
    unsafe { ptr::write(provider, filled) };
    OK
}

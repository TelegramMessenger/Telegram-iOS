use std::ffi::{c_int, c_void};
use std::ptr;

pub const KEY_SIZE: usize = 32;
pub const BLOCK_SIZE: usize = 16;

#[cfg(target_vendor = "apple")]
mod system {
    use super::*;

    const ENCRYPT: u32 = 0;
    const MODE_CTR: u32 = 4;
    const ALGORITHM_AES: u32 = 0;
    const NO_PADDING: u32 = 0;
    const CTR_BIG_ENDIAN: u32 = 2;
    const HMAC_SHA256: u32 = 2;

    extern "C" {
        fn CC_MD5(data: *const c_void, length: u32, output: *mut u8) -> *mut u8;
        fn CCHmac(
            algorithm: u32,
            key: *const c_void,
            key_length: usize,
            data: *const c_void,
            data_length: usize,
            output: *mut c_void,
        );
        fn CCRandomGenerateBytes(bytes: *mut c_void, count: usize) -> i32;
        fn CCCryptorCreateWithMode(
            operation: u32,
            mode: u32,
            algorithm: u32,
            padding: u32,
            iv: *const c_void,
            key: *const c_void,
            key_length: usize,
            tweak: *const c_void,
            tweak_length: usize,
            rounds: c_int,
            options: u32,
            cryptor: *mut *mut c_void,
        ) -> i32;
        fn CCCryptorUpdate(
            cryptor: *mut c_void,
            input: *const c_void,
            input_length: usize,
            output: *mut c_void,
            output_available: usize,
            moved: *mut usize,
        ) -> i32;
        fn CCCryptorRelease(cryptor: *mut c_void) -> i32;
    }

    pub fn md5(data: &[u8], output: &mut [u8; 16]) -> bool {
        let Ok(length) = u32::try_from(data.len()) else { return false };
        // SAFETY: the pointer and the length describe a live slice, and MD5 writes 16 bytes.
        unsafe { !CC_MD5(data.as_ptr().cast(), length, output.as_mut_ptr()).is_null() }
    }

    pub fn hmac(key: &[u8], data: &[u8], output: &mut [u8; 32]) -> bool {
        // SAFETY: the pointers and lengths describe live slices, and SHA-256 writes 32 bytes.
        unsafe {
            CCHmac(
                HMAC_SHA256,
                key.as_ptr().cast(),
                key.len(),
                data.as_ptr().cast(),
                data.len(),
                output.as_mut_ptr().cast(),
            );
        }
        true
    }

    pub fn random(bytes: &mut [u8]) -> bool {
        // SAFETY: the pointer and the length describe a live slice.
        unsafe { CCRandomGenerateBytes(bytes.as_mut_ptr().cast(), bytes.len()) == 0 }
    }

    pub fn create(key: &[u8; KEY_SIZE], counter: &[u8; BLOCK_SIZE]) -> *mut c_void {
        let mut cryptor = ptr::null_mut();
        // SAFETY: the key and the counter have the sizes AES-256 reads, and `cryptor` is a valid place for the result.
        let status = unsafe {
            CCCryptorCreateWithMode(
                ENCRYPT,
                MODE_CTR,
                ALGORITHM_AES,
                NO_PADDING,
                counter.as_ptr().cast(),
                key.as_ptr().cast(),
                KEY_SIZE,
                ptr::null(),
                0,
                0,
                CTR_BIG_ENDIAN,
                &mut cryptor,
            )
        };
        if status == 0 {
            cryptor
        } else {
            ptr::null_mut()
        }
    }

    pub fn update(cryptor: *mut c_void, bytes: &mut [u8]) -> bool {
        let mut moved = 0;
        let pointer = bytes.as_mut_ptr();
        // SAFETY: `cryptor` is live, and a stream cipher may write over its input of the same length.
        let status =
            unsafe { CCCryptorUpdate(cryptor, pointer.cast(), bytes.len(), pointer.cast(), bytes.len(), &mut moved) };
        status == 0 && moved == bytes.len()
    }

    pub fn release(cryptor: *mut c_void) {
        // SAFETY: the owner calls this once.
        unsafe { CCCryptorRelease(cryptor) };
    }
}

#[cfg(not(target_vendor = "apple"))]
mod system {
    use super::*;

    extern "C" {
        fn EVP_md5() -> *const c_void;
        fn EVP_Digest(
            data: *const c_void,
            length: usize,
            output: *mut u8,
            output_length: *mut u32,
            digest: *const c_void,
            engine: *mut c_void,
        ) -> c_int;
        fn EVP_sha256() -> *const c_void;
        fn HMAC(
            digest: *const c_void,
            key: *const c_void,
            key_length: c_int,
            data: *const u8,
            data_length: usize,
            output: *mut u8,
            output_length: *mut u32,
        ) -> *mut u8;
        fn RAND_bytes(bytes: *mut u8, count: c_int) -> c_int;
        fn EVP_aes_256_ctr() -> *const c_void;
        fn EVP_CIPHER_CTX_new() -> *mut c_void;
        fn EVP_CIPHER_CTX_free(context: *mut c_void);
        fn EVP_EncryptInit_ex(
            context: *mut c_void,
            cipher: *const c_void,
            engine: *mut c_void,
            key: *const u8,
            iv: *const u8,
        ) -> c_int;
        fn EVP_EncryptUpdate(
            context: *mut c_void,
            output: *mut u8,
            output_length: *mut c_int,
            input: *const u8,
            input_length: c_int,
        ) -> c_int;
    }

    pub fn md5(data: &[u8], output: &mut [u8; 16]) -> bool {
        let (length, none) = (data.len(), ptr::null_mut());
        // SAFETY: the pointer and the length describe a live slice, and MD5 writes 16 bytes.
        unsafe { EVP_Digest(data.as_ptr().cast(), length, output.as_mut_ptr(), ptr::null_mut(), EVP_md5(), none) == 1 }
    }

    pub fn hmac(key: &[u8], data: &[u8], output: &mut [u8; 32]) -> bool {
        let Ok(key_length) = c_int::try_from(key.len()) else { return false };
        // SAFETY: the pointers and lengths describe live slices, and SHA-256 writes 32 bytes.
        let result = unsafe {
            HMAC(
                EVP_sha256(),
                key.as_ptr().cast(),
                key_length,
                data.as_ptr(),
                data.len(),
                output.as_mut_ptr(),
                ptr::null_mut(),
            )
        };
        !result.is_null()
    }

    pub fn random(bytes: &mut [u8]) -> bool {
        let Ok(count) = c_int::try_from(bytes.len()) else { return false };
        // SAFETY: the pointer and the length describe a live slice.
        unsafe { RAND_bytes(bytes.as_mut_ptr(), count) == 1 }
    }

    pub fn create(key: &[u8; KEY_SIZE], counter: &[u8; BLOCK_SIZE]) -> *mut c_void {
        // SAFETY: the key and the counter have the sizes AES-256 reads. A context that fails to start is freed here.
        unsafe {
            let context = EVP_CIPHER_CTX_new();
            if context.is_null() {
                return context;
            }
            let cipher = EVP_aes_256_ctr();
            if EVP_EncryptInit_ex(context, cipher, ptr::null_mut(), key.as_ptr(), counter.as_ptr()) != 1 {
                EVP_CIPHER_CTX_free(context);
                return ptr::null_mut();
            }
            context
        }
    }

    pub fn update(context: *mut c_void, bytes: &mut [u8]) -> bool {
        bytes.chunks_mut(1 << 30).all(|chunk| {
            let mut moved = 0;
            let (pointer, count) = (chunk.as_mut_ptr(), chunk.len() as c_int);
            // SAFETY: `context` is live, and a stream cipher may write over its input of the same length.
            let status = unsafe { EVP_EncryptUpdate(context, pointer, &mut moved, pointer, count) };
            status == 1 && moved == count
        })
    }

    pub fn release(context: *mut c_void) {
        // SAFETY: the owner calls this once.
        unsafe { EVP_CIPHER_CTX_free(context) };
    }
}

pub fn md5(data: &[u8]) -> [u8; 16] {
    let mut output = [0; 16];
    assert!(system::md5(data, &mut output), "MD5 is available");
    output
}

pub fn hmac_sha256(key: &[u8], data: &[u8]) -> [u8; 32] {
    let mut output = [0; 32];
    assert!(system::hmac(key, data, &mut output), "HMAC-SHA256 is available");
    output
}

pub fn random_bytes<const N: usize>() -> [u8; N] {
    let mut bytes = [0; N];
    assert!(system::random(&mut bytes), "the system gives random bytes");
    bytes
}

pub struct AesCtr(*mut c_void);

impl AesCtr {
    pub fn new(key: &[u8; KEY_SIZE], counter: &[u8; BLOCK_SIZE]) -> Option<Self> {
        let state = system::create(key, counter);
        (!state.is_null()).then_some(Self(state))
    }

    pub fn apply(&mut self, bytes: &mut [u8]) -> bool {
        bytes.is_empty() || system::update(self.0, bytes)
    }
}

impl Drop for AesCtr {
    fn drop(&mut self) {
        system::release(self.0);
    }
}

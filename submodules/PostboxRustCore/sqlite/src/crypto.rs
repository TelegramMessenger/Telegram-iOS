#[cfg(target_vendor = "apple")]
mod library {
    use std::ffi::{c_int, c_void};
    use std::ptr;

    const SHA256: u32 = 2;
    const ENCRYPT: u32 = 0;
    const COUNTER_MODE: u32 = 4;
    const AES: u32 = 0;
    const NO_PADDING: u32 = 0;
    const BIG_ENDIAN_COUNTER: u32 = 2;

    extern "C" {
        fn CCHmac(
            algorithm: u32,
            key: *const c_void,
            key_length: usize,
            data: *const c_void,
            length: usize,
            output: *mut c_void,
        );
        fn CC_MD5(data: *const c_void, length: u32, output: *mut u8) -> *mut u8;
        fn CCRandomGenerateBytes(output: *mut c_void, length: usize) -> i32;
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
            length: usize,
            output: *mut c_void,
            available: usize,
            moved: *mut usize,
        ) -> i32;
        fn CCCryptorRelease(cryptor: *mut c_void) -> i32;
    }

    pub fn hmac_sha256(key: &[u8], data: &[u8]) -> [u8; 32] {
        let mut output = [0; 32];
        // SAFETY: both inputs are passed with their lengths, and SHA-256 writes 32 bytes.
        unsafe {
            CCHmac(SHA256, key.as_ptr().cast(), key.len(), data.as_ptr().cast(), data.len(), output.as_mut_ptr().cast())
        };
        output
    }

    pub fn md5(data: &[u8]) -> [u8; 16] {
        let mut output = [0; 16];
        let length = u32::try_from(data.len()).expect("data length");
        // SAFETY: the input is passed with its length, and MD5 writes 16 bytes.
        unsafe { CC_MD5(data.as_ptr().cast(), length, output.as_mut_ptr()) };
        output
    }

    pub fn fill_random(output: &mut [u8]) -> bool {
        // SAFETY: the buffer is writable for its whole length.
        unsafe { CCRandomGenerateBytes(output.as_mut_ptr().cast(), output.len()) == 0 }
    }

    pub struct Cipher(*mut c_void);

    impl Cipher {
        pub fn new(key: &[u8; 32], counter: &[u8; 16]) -> Option<Self> {
            let mut cryptor = ptr::null_mut();
            // SAFETY: the key and the counter have the sizes that AES-256 reads, and no tweak is given.
            let status = unsafe {
                CCCryptorCreateWithMode(
                    ENCRYPT,
                    COUNTER_MODE,
                    AES,
                    NO_PADDING,
                    counter.as_ptr().cast(),
                    key.as_ptr().cast(),
                    key.len(),
                    ptr::null(),
                    0,
                    0,
                    BIG_ENDIAN_COUNTER,
                    &mut cryptor,
                )
            };
            (status == 0 && !cryptor.is_null()).then_some(Self(cryptor))
        }

        pub fn apply(&mut self, data: &mut [u8]) -> bool {
            let mut moved = 0;
            let bytes = data.as_mut_ptr().cast();
            // SAFETY: the cryptor is valid until drop, and in counter mode it may work in place.
            let status = unsafe { CCCryptorUpdate(self.0, bytes, data.len(), bytes, data.len(), &mut moved) };
            status == 0 && moved == data.len()
        }
    }

    impl Drop for Cipher {
        fn drop(&mut self) {
            // SAFETY: the cryptor came from CCCryptorCreateWithMode and is released once.
            unsafe { CCCryptorRelease(self.0) };
        }
    }
}

#[cfg(not(any(target_vendor = "apple", windows)))]
mod library {
    use std::ffi::{c_int, c_uchar, c_uint, c_void};
    use std::ptr;

    const LARGEST_UPDATE: usize = 1 << 30;

    extern "C" {
        fn EVP_sha256() -> *const c_void;
        fn EVP_md5() -> *const c_void;
        fn EVP_Digest(
            data: *const c_void,
            length: usize,
            output: *mut c_uchar,
            output_length: *mut c_uint,
            digest: *const c_void,
            engine: *mut c_void,
        ) -> c_int;
        fn HMAC(
            digest: *const c_void,
            key: *const c_void,
            key_length: c_int,
            data: *const c_uchar,
            length: usize,
            output: *mut c_uchar,
            output_length: *mut c_uint,
        ) -> *mut c_uchar;
        fn RAND_bytes(output: *mut c_uchar, length: c_int) -> c_int;
        fn EVP_aes_256_ctr() -> *const c_void;
        fn EVP_CIPHER_CTX_new() -> *mut c_void;
        fn EVP_CIPHER_CTX_free(context: *mut c_void);
        fn EVP_EncryptInit_ex(
            context: *mut c_void,
            cipher: *const c_void,
            engine: *mut c_void,
            key: *const c_uchar,
            iv: *const c_uchar,
        ) -> c_int;
        fn EVP_EncryptUpdate(
            context: *mut c_void,
            output: *mut c_uchar,
            output_length: *mut c_int,
            input: *const c_uchar,
            length: c_int,
        ) -> c_int;
    }

    pub fn hmac_sha256(key: &[u8], data: &[u8]) -> [u8; 32] {
        let mut output = [0; 32];
        let key_length = c_int::try_from(key.len()).expect("key length");
        // SAFETY: both inputs are passed with their lengths, and SHA-256 writes 32 bytes.
        let written = unsafe {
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
        assert!(!written.is_null(), "HMAC failed");
        output
    }

    pub fn md5(data: &[u8]) -> [u8; 16] {
        let mut output = [0; 16];
        // SAFETY: the input is passed with its length, no engine is given, and MD5 writes 16 bytes.
        let status = unsafe {
            EVP_Digest(
                data.as_ptr().cast(),
                data.len(),
                output.as_mut_ptr(),
                ptr::null_mut(),
                EVP_md5(),
                ptr::null_mut(),
            )
        };
        assert!(status == 1, "MD5 failed");
        output
    }

    pub fn fill_random(output: &mut [u8]) -> bool {
        // SAFETY: each part is writable for its whole length.
        output.chunks_mut(LARGEST_UPDATE).all(|part| unsafe { RAND_bytes(part.as_mut_ptr(), part.len() as c_int) == 1 })
    }

    pub struct Cipher(*mut c_void);

    impl Cipher {
        pub fn new(key: &[u8; 32], counter: &[u8; 16]) -> Option<Self> {
            // SAFETY: a context without a cipher has no requirements, null is checked below.
            let cipher = Self(unsafe { EVP_CIPHER_CTX_new() });
            if cipher.0.is_null() {
                return None;
            }
            // SAFETY: the key and the counter have the sizes that AES-256 reads, and no engine is given.
            let status = unsafe {
                EVP_EncryptInit_ex(cipher.0, EVP_aes_256_ctr(), ptr::null_mut(), key.as_ptr(), counter.as_ptr())
            };
            (status == 1).then_some(cipher)
        }

        pub fn apply(&mut self, data: &mut [u8]) -> bool {
            data.chunks_mut(LARGEST_UPDATE).all(|part| {
                let (bytes, length) = (part.as_mut_ptr(), part.len() as c_int);
                let mut moved = 0;
                // SAFETY: the context is valid until drop, and in counter mode it may work in place.
                let status = unsafe { EVP_EncryptUpdate(self.0, bytes, &mut moved, bytes, length) };
                status == 1 && moved == length
            })
        }
    }

    impl Drop for Cipher {
        fn drop(&mut self) {
            // SAFETY: the context is freed once, and freeing null does nothing.
            unsafe { EVP_CIPHER_CTX_free(self.0) };
        }
    }
}

#[cfg(windows)]
#[path = "crypto/windows.rs"]
mod library;

pub use library::{fill_random, hmac_sha256, md5};

pub fn aes256_ctr(key: &[u8; 32], counter: &[u8; 16], skip: usize, data: &mut [u8]) -> bool {
    assert!(skip < 16, "at most a part of the first block is skipped");
    library::Cipher::new(key, counter)
        .is_some_and(|mut cipher| cipher.apply(&mut [0; 16][..skip]) && cipher.apply(data))
}

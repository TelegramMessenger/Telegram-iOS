#[cfg(target_vendor = "apple")]
pub fn is_local(path: &str) -> bool {
    use std::ffi::{c_char, c_int, c_void, CString};

    const INFO_WORDS: usize = 271;
    const FLAGS_WORD: usize = 8;
    const LOCAL: u64 = 0x1000;

    extern "C" {
        #[cfg_attr(target_arch = "x86_64", link_name = "statfs$INODE64")]
        fn statfs(path: *const c_char, info: *mut c_void) -> c_int;
    }

    let Ok(path) = CString::new(path) else { return false };
    let mut info = [0_u64; INFO_WORDS];
    // SAFETY: the path ends in a zero, `info` has the size of `struct statfs`.
    let status = unsafe { statfs(path.as_ptr(), info.as_mut_ptr().cast()) };
    status == 0 && info[FLAGS_WORD] & LOCAL != 0
}

#[cfg(not(target_vendor = "apple"))]
pub fn is_local(path: &str) -> bool {
    std::fs::metadata(path).is_ok()
}

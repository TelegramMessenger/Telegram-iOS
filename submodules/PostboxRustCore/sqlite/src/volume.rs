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

#[cfg(target_vendor = "apple")]
pub fn run_in_background() {
    use std::ffi::{c_int, c_uint};

    const BACKGROUND: c_uint = 0x09;

    extern "C" {
        fn pthread_set_qos_class_self_np(class: c_uint, relative_priority: c_int) -> c_int;
    }

    // SAFETY: the call changes the priority of its own thread, `BACKGROUND` is `QOS_CLASS_BACKGROUND`.
    let _ = unsafe { pthread_set_qos_class_self_np(BACKGROUND, 0) };
}

#[cfg(not(target_vendor = "apple"))]
pub fn run_in_background() {}

#[cfg(target_vendor = "apple")]
pub fn clone_file(source: &std::fs::File, destination: &str) -> bool {
    use std::ffi::{c_char, c_int, CString};
    use std::os::fd::AsRawFd;

    const WORKING_FOLDER: c_int = -2;

    extern "C" {
        fn fclonefileat(source: c_int, folder: c_int, destination: *const c_char, flags: u32) -> c_int;
    }

    let Ok(destination) = CString::new(destination) else { return false };
    // SAFETY: the descriptor is open while `source` is borrowed, the path ends in a zero.
    unsafe { fclonefileat(source.as_raw_fd(), WORKING_FOLDER, destination.as_ptr(), 0) == 0 }
}

#[cfg(not(target_vendor = "apple"))]
pub fn clone_file(_source: &std::fs::File, _destination: &str) -> bool {
    false
}

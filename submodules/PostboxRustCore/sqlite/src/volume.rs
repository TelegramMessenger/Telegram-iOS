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

#[cfg(windows)]
pub fn is_local(path: &str) -> bool {
    const LONGEST_PATH: usize = 32_768;
    const REMOVABLE: u32 = 2;
    const FIXED: u32 = 3;
    const IN_MEMORY: u32 = 6;

    extern "system" {
        fn GetVolumePathNameW(path: *const u16, volume: *mut u16, length: u32) -> i32;
        fn GetDriveTypeW(volume: *const u16) -> u32;
    }

    if std::fs::metadata(path).is_err() {
        return false;
    }
    let path: Vec<u16> = path.encode_utf16().chain([0]).collect();
    let mut volume = vec![0; LONGEST_PATH];
    // SAFETY: both texts end in a zero, and `volume` is passed with its length.
    let kind = unsafe {
        if GetVolumePathNameW(path.as_ptr(), volume.as_mut_ptr(), LONGEST_PATH as u32) == 0 {
            return false;
        }
        GetDriveTypeW(volume.as_ptr())
    };
    matches!(kind, REMOVABLE | FIXED | IN_MEMORY)
}

#[cfg(not(any(target_vendor = "apple", windows)))]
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

#[cfg(windows)]
pub fn run_in_background() {
    use std::ffi::c_void;

    const BEGIN_BACKGROUND_MODE: i32 = 0x1_0000;

    extern "system" {
        fn GetCurrentThread() -> *mut c_void;
        fn SetThreadPriority(thread: *mut c_void, priority: i32) -> i32;
    }

    // SAFETY: the call changes the priority of its own thread.
    let _ = unsafe { SetThreadPriority(GetCurrentThread(), BEGIN_BACKGROUND_MODE) };
}

#[cfg(not(any(target_vendor = "apple", windows)))]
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

#[cfg(windows)]
pub struct FileInformation {
    pub volume: u32,
    pub id: u64,
    pub links: u32,
    pub allocated: i64,
    pub modified: i64,
    pub changed: i64,
}

#[cfg(windows)]
pub fn file_information(file: &std::fs::File) -> std::io::Result<FileInformation> {
    use std::ffi::c_void;
    use std::io;
    use std::os::windows::io::AsRawHandle;

    const TIMES: i32 = 0;
    const SIZES: i32 = 1;

    extern "system" {
        fn GetFileInformationByHandle(file: *mut c_void, information: *mut [u32; 13]) -> i32;
        fn GetFileInformationByHandleEx(file: *mut c_void, kind: i32, information: *mut c_void, length: u32) -> i32;
    }

    let handle = file.as_raw_handle();
    let mut identity = [0; 13];
    let mut times = [0_i64; 5];
    let mut sizes = [0_i64; 3];
    // SAFETY: the handle is open while `file` is borrowed, and each place has the size of the structure that is written.
    let is_known = unsafe {
        GetFileInformationByHandle(handle, &mut identity) != 0
            && GetFileInformationByHandleEx(handle, TIMES, times.as_mut_ptr().cast(), size_of_val(&times) as u32) != 0
            && GetFileInformationByHandleEx(handle, SIZES, sizes.as_mut_ptr().cast(), size_of_val(&sizes) as u32) != 0
    };
    if !is_known {
        return Err(io::Error::last_os_error());
    }
    let [.., volume, _, _, links, high, low] = identity;
    let [_, _, modified, changed, _] = times;
    let [allocated, ..] = sizes;
    Ok(FileInformation { volume, id: u64::from(high) << 32 | u64::from(low), links, allocated, modified, changed })
}

#[cfg(windows)]
pub fn allow_holes(file: &std::fs::File) {
    use std::ffi::c_void;
    use std::os::windows::io::AsRawHandle;
    use std::ptr::{null, null_mut};

    const SET_SPARSE: u32 = 0x9_00C4;

    extern "system" {
        fn DeviceIoControl(
            file: *mut c_void,
            request: u32,
            input: *const c_void,
            input_length: u32,
            output: *mut c_void,
            output_length: u32,
            written: *mut u32,
            overlapped: *mut c_void,
        ) -> i32;
    }

    let mut written = 0;
    // SAFETY: the handle is open while `file` is borrowed, and this request takes and gives no data.
    let _ = unsafe {
        DeviceIoControl(file.as_raw_handle(), SET_SPARSE, null(), 0, null_mut(), 0, &mut written, null_mut())
    };
}

#[cfg(not(windows))]
pub fn allow_holes(_: &std::fs::File) {}

#[cfg(unix)]
use std::ffi::c_uint;

#[cfg(unix)]
extern "C" {
    fn getuid() -> c_uint;
}

#[cfg(unix)]
pub fn user_id() -> u32 {
    // SAFETY: the call takes nothing and can't fail.
    unsafe { getuid() }
}

#[cfg(target_vendor = "apple")]
pub fn start_time(process: u32) -> Option<i64> {
    use std::ffi::{c_int, c_void};
    use std::ptr;

    const PROCESS_BY_ID: [c_int; 3] = [1, 14, 1];
    const INFO_WORDS: usize = 81;

    extern "C" {
        fn sysctl(
            name: *mut c_int,
            name_length: c_uint,
            old: *mut c_void,
            old_length: *mut usize,
            new: *mut c_void,
            new_length: usize,
        ) -> c_int;
    }

    let [first, second, third] = PROCESS_BY_ID;
    let mut name = [first, second, third, c_int::try_from(process).ok()?];
    let mut info = [0_u64; INFO_WORDS];
    let mut length = size_of_val(&info);
    // SAFETY: `name` has four parts, `info` is writable for `length` bytes, nothing is changed.
    let status = unsafe {
        sysctl(name.as_mut_ptr(), name.len() as c_uint, info.as_mut_ptr().cast(), &mut length, ptr::null_mut(), 0)
    };
    let microseconds = i64::from(info[1] as u32);
    (status == 0 && length > 0).then(|| info[0] as i64 * 1_000_000 + microseconds)
}

#[cfg(windows)]
pub fn start_time(process: u32) -> Option<i64> {
    use std::ffi::c_void;

    const LIMITED_INFORMATION: u32 = 0x1000;
    const SYNCHRONIZE: u32 = 0x10_0000;
    const STILL_RUNNING: u32 = 0x102;

    extern "system" {
        fn OpenProcess(access: u32, inherits: i32, process: u32) -> *mut c_void;
        fn WaitForSingleObject(handle: *mut c_void, milliseconds: u32) -> u32;
        fn GetProcessTimes(
            process: *mut c_void,
            created: *mut [u32; 2],
            exited: *mut [u32; 2],
            kernel: *mut [u32; 2],
            user: *mut [u32; 2],
        ) -> i32;
        fn CloseHandle(handle: *mut c_void) -> i32;
    }

    let [mut created, mut exited, mut kernel, mut user] = [[0; 2]; 4];
    // SAFETY: the handle is checked before its use and closed once, each time has the size of `FILETIME`.
    let is_running = unsafe {
        let handle = OpenProcess(LIMITED_INFORMATION | SYNCHRONIZE, 0, process);
        if handle.is_null() {
            return None;
        }
        let is_running = WaitForSingleObject(handle, 0) == STILL_RUNNING
            && GetProcessTimes(handle, &mut created, &mut exited, &mut kernel, &mut user) != 0;
        CloseHandle(handle);
        is_running
    };
    let [low, high] = created;
    is_running.then_some(i64::from(high) << 32 | i64::from(low))
}

#[cfg(not(any(target_vendor = "apple", windows)))]
pub fn start_time(process: u32) -> Option<i64> {
    const FIELDS_BEFORE: usize = 19;
    let status = std::fs::read_to_string(format!("/proc/{process}/stat")).ok()?;
    let (_, fields) = status.rsplit_once(") ")?;
    fields.split(' ').nth(FIELDS_BEFORE)?.parse().ok()
}

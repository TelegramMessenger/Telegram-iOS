use std::ffi::c_uint;

extern "C" {
    fn getuid() -> c_uint;
}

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

#[cfg(not(target_vendor = "apple"))]
pub fn start_time(process: u32) -> Option<i64> {
    const FIELDS_BEFORE: usize = 19;
    let status = std::fs::read_to_string(format!("/proc/{process}/stat")).ok()?;
    let (_, fields) = status.rsplit_once(") ")?;
    fields.split(' ').nth(FIELDS_BEFORE)?.parse().ok()
}

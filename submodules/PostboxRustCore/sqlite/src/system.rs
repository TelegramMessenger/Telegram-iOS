#[cfg(target_vendor = "apple")]
mod apple {
    use std::ffi::{c_char, c_int, c_uint, c_void, CString};
    use std::fs::File;
    use std::io;
    use std::os::fd::AsRawFd;
    use std::os::unix::ffi::OsStrExt;
    use std::path::Path;
    use std::ptr;

    const CURRENT_FOLDER: c_int = -2;
    const LOCAL_VOLUME: u32 = 0x1000;
    const FLAGS_WORD: usize = 8;
    const PROCESS_BY_ID: [c_int; 3] = [1, 14, 1];

    extern "C" {
        fn fclonefileat(source: c_int, folder: c_int, destination: *const c_char, flags: c_uint) -> c_int;
        #[cfg_attr(all(target_os = "macos", target_arch = "x86_64"), link_name = "statfs$INODE64")]
        fn statfs(path: *const c_char, info: *mut u32) -> c_int;
        fn sysctl(
            name: *mut c_int,
            name_length: c_uint,
            old: *mut c_void,
            old_length: *mut usize,
            new: *mut c_void,
            new_length: usize,
        ) -> c_int;
    }

    pub fn clone_file(source: &File, destination: &Path) -> io::Result<()> {
        let destination = CString::new(destination.as_os_str().as_bytes())?;
        // SAFETY: the descriptor is open while `source` lives, and the path ends with a zero.
        match unsafe { fclonefileat(source.as_raw_fd(), CURRENT_FOLDER, destination.as_ptr(), 0) } {
            0 => Ok(()),
            _ => Err(io::Error::last_os_error()),
        }
    }

    pub fn is_local_volume(path: &Path) -> bool {
        let Ok(path) = CString::new(path.as_os_str().as_bytes()) else { return false };
        let mut info = [0_u64; 512];
        // SAFETY: the path ends with a zero, and the buffer is larger and more aligned than `struct statfs`.
        let status = unsafe { statfs(path.as_ptr(), info.as_mut_ptr().cast()) };
        status == 0 && (info[FLAGS_WORD] as u32) & LOCAL_VOLUME != 0
    }

    pub fn process_start(process: i32) -> Option<i64> {
        let mut name = [PROCESS_BY_ID[0], PROCESS_BY_ID[1], PROCESS_BY_ID[2], process];
        let mut info = [0_i64; 128];
        let mut size = size_of_val(&info);
        // SAFETY: the pointers and lengths describe live arrays, and `sysctl` writes at most `size` bytes.
        let status = unsafe { sysctl(name.as_mut_ptr(), 4, info.as_mut_ptr().cast(), &mut size, ptr::null_mut(), 0) };
        let microseconds = i64::from(info[1] as i32);
        (status == 0 && size > 0).then(|| info[0] * 1_000_000 + microseconds)
    }
}

#[cfg(target_vendor = "apple")]
pub use apple::{clone_file, is_local_volume, process_start};

#[cfg(not(target_vendor = "apple"))]
pub fn is_local_volume(_: &std::path::Path) -> bool {
    true
}

#[cfg(not(target_vendor = "apple"))]
pub fn clone_file(_: &std::fs::File, _: &std::path::Path) -> std::io::Result<()> {
    Err(std::io::ErrorKind::Unsupported.into())
}

#[cfg(not(target_vendor = "apple"))]
pub fn process_start(process: i32) -> Option<i64> {
    let status = std::fs::read_to_string(format!("/proc/{process}/stat")).ok()?;
    status.rsplit_once(") ")?.1.split(' ').nth(19)?.parse().ok()
}

extern "C" {
    fn getuid() -> u32;
}

pub fn user_id() -> u32 {
    // SAFETY: `getuid` takes nothing and cannot fail.
    unsafe { getuid() }
}

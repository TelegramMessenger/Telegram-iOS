#[cfg(unix)]
#[path = "files/unix.rs"]
mod system;
#[cfg(windows)]
#[path = "files/windows.rs"]
mod system;

pub(crate) use system::{
    allowed_name, normal_path, original_name, private, private_folder, read_at, replace_open, write_all_at,
    ALREADY_EXISTS, INVALID_ARGUMENT,
};
pub use system::{file_name, open_for_times, symlink};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FileInfo {
    pub is_file: bool,
    pub is_folder: bool,
    pub volume: u64,
    pub id: u64,
    pub links: u64,
    pub size: u64,
    pub allocated: u64,
    pub modified: (i64, i64),
    pub changed: (i64, i64),
}

impl FileInfo {
    pub fn identity(&self) -> (u64, u64) {
        (self.volume, self.id)
    }
}

use std::borrow::Cow;
use std::ffi::OsString;
use std::fs::{self, DirBuilder, File, Metadata, OpenOptions, Permissions};
use std::io;
use std::os::unix::fs::{DirBuilderExt, FileExt, MetadataExt, OpenOptionsExt, PermissionsExt};
use std::path::Path;

use postbox_sqlite::process::user_id;

use super::FileInfo;

pub use std::os::unix::fs::symlink;

pub const ALREADY_EXISTS: i32 = 17;
pub const INVALID_ARGUMENT: i32 = 22;
const PRIVATE_FILE: u32 = 0o600;
const PRIVATE_FOLDER: u32 = 0o700;
const BLOCK_LENGTH: u64 = 512;

impl From<Metadata> for FileInfo {
    fn from(file: Metadata) -> Self {
        Self {
            is_file: file.is_file(),
            is_folder: file.is_dir(),
            volume: file.dev(),
            id: file.ino(),
            links: file.nlink(),
            size: file.len(),
            allocated: file.blocks() * BLOCK_LENGTH,
            modified: (file.mtime(), file.mtime_nsec()),
            changed: (file.ctime(), file.ctime_nsec()),
        }
    }
}

impl FileInfo {
    pub fn of(file: &File) -> io::Result<Self> {
        file.metadata().map(Self::from)
    }

    pub fn at(path: impl AsRef<Path>) -> io::Result<Self> {
        fs::symlink_metadata(path).map(Self::from)
    }

    pub fn following(path: impl AsRef<Path>) -> io::Result<Self> {
        fs::metadata(path).map(Self::from)
    }
}

pub fn private(options: &mut OpenOptions) -> &mut OpenOptions {
    options.mode(PRIVATE_FILE)
}

pub fn read_at(file: &File, buffer: &mut [u8], offset: u64) -> io::Result<usize> {
    file.read_at(buffer, offset)
}

pub fn write_all_at(file: &File, data: &[u8], offset: u64) -> io::Result<()> {
    file.write_all_at(data, offset)
}

pub fn open_for_times(path: &Path) -> io::Result<File> {
    File::open(path)
}

pub fn replace_open(new: &str, path: &str, _: impl FnOnce()) -> io::Result<()> {
    fs::rename(new, path)
}

pub fn private_folder(path: &str) -> io::Result<()> {
    let created = DirBuilder::new().mode(PRIVATE_FOLDER).create(path);
    if created.as_ref().is_err_and(|error| error.kind() == io::ErrorKind::AlreadyExists) {
        let metadata = fs::symlink_metadata(path)?;
        if !metadata.is_dir() || metadata.uid() != user_id() {
            return created;
        }
        return fs::set_permissions(path, Permissions::from_mode(PRIVATE_FOLDER));
    }
    created
}

pub fn allowed_name(name: String) -> String {
    name
}

pub fn file_name(name: &str) -> Cow<'_, str> {
    name.into()
}

pub fn original_name(name: OsString) -> Option<String> {
    name.into_string().ok()
}

pub fn normal_path(path: &str) -> Cow<'_, str> {
    path.into()
}

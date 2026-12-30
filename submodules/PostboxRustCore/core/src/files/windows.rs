use std::borrow::Cow;
use std::ffi::OsString;
use std::fs::{self, File, OpenOptions};
use std::io::{self, ErrorKind, Read};
use std::os::windows::fs::{symlink_dir, symlink_file, FileExt, OpenOptionsExt};
use std::path::Path;
use std::thread;
use std::time::{Duration, Instant};

use postbox_sqlite::volume::file_information;

use super::FileInfo;

pub const ALREADY_EXISTS: i32 = 80;
pub const INVALID_ARGUMENT: i32 = 87;
const FORBIDDEN: &str = "\\:*?\"<>|";
const REPLACEMENTS: u32 = 0xf000;
const DEVICES: [&str; 6] = ["CON", "PRN", "AUX", "NUL", "COM", "LPT"];
const READ_ATTRIBUTES: u32 = 0x80;
const WRITE_ATTRIBUTES: u32 = 0x100;
const OPEN_FOLDERS: u32 = 0x0200_0000;
const OPEN_LINKS: u32 = 0x0020_0000;
const SHARE_DELETE: u32 = 4;
const SHARING_VIOLATION: i32 = 32;
const HOLD_TIMEOUT: Duration = Duration::from_secs(1);
const HOLD_RETRY: Duration = Duration::from_millis(20);
const FIRST_PAGE: u64 = 4096;
const TICKS: i64 = 10_000_000;
const SECONDS_BEFORE_1970: i64 = 11_644_473_600;

fn time(ticks: i64) -> (i64, i64) {
    (ticks.div_euclid(TICKS) - SECONDS_BEFORE_1970, ticks.rem_euclid(TICKS) * 100)
}

fn open_for_information(path: &Path, flags: u32) -> io::Result<File> {
    OpenOptions::new().access_mode(READ_ATTRIBUTES).custom_flags(OPEN_FOLDERS | flags).open(path)
}

impl FileInfo {
    pub fn of(file: &File) -> io::Result<Self> {
        let (metadata, information) = (file.metadata()?, file_information(file)?);
        Ok(Self {
            is_file: metadata.is_file(),
            is_folder: metadata.is_dir(),
            volume: information.volume.into(),
            id: information.id,
            links: information.links.into(),
            size: metadata.len(),
            allocated: information.allocated.unsigned_abs(),
            modified: time(information.modified),
            changed: time(information.changed),
        })
    }

    pub fn at(path: impl AsRef<Path>) -> io::Result<Self> {
        Self::of(&open_for_information(path.as_ref(), OPEN_LINKS)?)
    }

    pub fn following(path: impl AsRef<Path>) -> io::Result<Self> {
        Self::of(&open_for_information(path.as_ref(), 0)?)
    }
}

pub fn private(options: &mut OpenOptions) -> &mut OpenOptions {
    options
}

pub fn read_at(file: &File, buffer: &mut [u8], offset: u64) -> io::Result<usize> {
    file.seek_read(buffer, offset)
}

pub fn write_all_at(file: &File, mut data: &[u8], mut offset: u64) -> io::Result<()> {
    while !data.is_empty() {
        match file.seek_write(data, offset) {
            Ok(0) => return Err(ErrorKind::WriteZero.into()),
            Ok(count) => {
                data = &data[count..];
                offset += count as u64;
            }
            Err(error) if error.kind() == ErrorKind::Interrupted => {}
            Err(error) => return Err(error),
        }
    }
    Ok(())
}

pub fn open_for_times(path: &Path) -> io::Result<File> {
    OpenOptions::new().access_mode(WRITE_ATTRIBUTES).custom_flags(OPEN_FOLDERS).open(path)
}

fn first_page(file: &File) -> io::Result<Vec<u8>> {
    let mut page = Vec::new();
    file.take(FIRST_PAGE).read_to_end(&mut page)?;
    Ok(page)
}

fn hold(path: &str) -> io::Result<File> {
    let start = Instant::now();
    loop {
        match OpenOptions::new().read(true).share_mode(SHARE_DELETE).open(path) {
            Err(error) if error.raw_os_error() == Some(SHARING_VIOLATION) && start.elapsed() < HOLD_TIMEOUT => {
                thread::sleep(HOLD_RETRY);
            }
            held => return held,
        }
    }
}

pub fn replace_open(new: &str, path: &str, close: impl FnOnce()) -> io::Result<()> {
    let before = first_page(&File::open(path)?)?;
    close();
    let held = hold(path)?;
    let has_journal = fs::metadata(format!("{path}-journal")).is_ok_and(|journal| journal.len() > 0);
    if has_journal || first_page(&held)? != before {
        return Err(io::Error::from_raw_os_error(SHARING_VIOLATION));
    }
    fs::rename(new, path).or_else(|_| {
        drop(held);
        fs::rename(new, path)
    })
}

pub fn private_folder(path: &str) -> io::Result<()> {
    match fs::create_dir(path) {
        Err(error) if error.kind() == ErrorKind::AlreadyExists && fs::symlink_metadata(path)?.is_dir() => Ok(()),
        created => created,
    }
}

pub fn symlink(target: impl AsRef<Path>, link: impl AsRef<Path>) -> io::Result<()> {
    let is_folder = link.as_ref().parent().is_some_and(|parent| parent.join(&target).is_dir());
    if is_folder {
        symlink_dir(target, link)
    } else {
        symlink_file(target, link)
    }
}

fn is_forbidden(letter: char) -> bool {
    letter.is_ascii_control() || FORBIDDEN.contains(letter)
}

fn is_device(name: &str) -> bool {
    let name = name.split('.').next().unwrap_or_default().trim_end().to_ascii_uppercase();
    let is_numbered =
        |device: &str| matches!(name.strip_prefix(device), Some("1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9"));
    DEVICES[..4].contains(&name.as_str()) || DEVICES[4..].iter().any(|device| is_numbered(device))
}

pub fn allowed_name(name: String) -> String {
    let mut name = name.replace(is_forbidden, "_");
    if name.ends_with(['.', ' ']) {
        name.pop();
        name.push('_');
    }
    if is_device(&name) {
        name.insert(0, '_');
    }
    name
}

pub fn file_name(name: &str) -> Cow<'_, str> {
    let is_last_forbidden = name.ends_with(['.', ' ']);
    if !is_last_forbidden && !name.contains(is_forbidden) {
        return name.into();
    }
    let last = name.len() - usize::from(is_last_forbidden);
    let replaced = |(index, letter): (usize, char)| match index == last || is_forbidden(letter) {
        true => char::from_u32(REPLACEMENTS + u32::from(letter)).unwrap_or(letter),
        false => letter,
    };
    name.char_indices().map(replaced).collect()
}

pub fn original_name(name: OsString) -> Option<String> {
    let original = |letter: char| match u32::from(letter).checked_sub(REPLACEMENTS).and_then(char::from_u32) {
        Some(original) if original.is_ascii() => original,
        _ => letter,
    };
    Some(name.into_string().ok()?.chars().map(original).collect())
}

pub fn normal_path(path: &str) -> Cow<'_, str> {
    if !path.contains('\\') {
        return path.into();
    }
    let path = path.replace('\\', "/");
    match path.strip_prefix("//?/") {
        Some(path) => path.strip_prefix("UNC/").map_or_else(|| path.to_owned(), |share| format!("//{share}")).into(),
        None => path.into(),
    }
}

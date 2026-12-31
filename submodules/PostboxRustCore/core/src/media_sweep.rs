use std::fs::{self, File, OpenOptions};
use std::io::{self, Write};
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::thread::sleep;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use postbox_sqlite::crypto::random_bytes;
use postbox_sqlite::system::is_local_volume;

use crate::media_cipher::{
    read_up_to, with_suffix, FileCipher, FileFormat, MarkerKind, MediaEncryption, SIGNATURE_SIZE,
};
use crate::media_cleanup::CONFIGURED_MARKER;
use crate::media_content::{is_scratch_name, random_name};

pub const UNREADABLE_MARKER: &str = ".unreadable-scanned";

pub const WATERMARK_SLACK: i64 = 2;
const LARGEST_DRIFT: i64 = 1_000_000_000;
const LONGEST_WAIT: Duration = Duration::from_millis(1100);

pub fn remove_scratch_files(base_path: &Path, older_than: i64) -> bool {
    if base_path.join(CONFIGURED_MARKER).symlink_metadata().is_err() {
        return false;
    }
    for folder in [base_path.to_owned(), base_path.join("cache"), base_path.join("short-cache")] {
        for entry in fs::read_dir(folder).into_iter().flatten().flatten() {
            let is_old = |metadata: fs::Metadata| metadata.is_file() && metadata.mtime() < older_than;
            if is_scratch_name(&entry.file_name().to_string_lossy()) && entry.metadata().is_ok_and(is_old) {
                let _ = fs::remove_file(entry.path());
            }
        }
    }
    true
}

#[derive(Debug, Clone, Copy)]
pub struct Moment {
    pub wall: i64,
    pub monotonic: i64,
}

pub fn trusts_change_times(folder: &Path) -> bool {
    is_local_volume(folder) && changes_time_on_rename(folder).unwrap_or(false)
}

fn changes_time_on_rename(folder: &Path) -> io::Result<bool> {
    let name = format!(".encryption-probe-{}", random_name());
    let paths = ["a", "b"].map(|side| folder.join(format!("{name}-{side}.mbtmp")));
    let result = compare_change_times(&paths[0], &paths[1]);
    for path in paths {
        let _ = fs::remove_file(path);
    }
    result
}

fn compare_change_times(first: &Path, second: &Path) -> io::Result<bool> {
    OpenOptions::new().write(true).create_new(true).mode(0o600).open(first)?;
    let created = fs::symlink_metadata(first)?;
    let identity = |metadata: &fs::Metadata| (metadata.dev(), metadata.ino());
    let changed = |metadata: &fs::Metadata| (metadata.ctime(), metadata.ctime_nsec());
    for (attempt, (source, destination)) in [(first, second), (second, first)].into_iter().enumerate() {
        if attempt == 1 {
            let next_second = UNIX_EPOCH + Duration::from_millis((created.ctime().max(0) as u64 + 1) * 1000 + 10);
            sleep(next_second.duration_since(SystemTime::now()).unwrap_or_default().min(LONGEST_WAIT));
        }
        let before = fs::symlink_metadata(source)?;
        fs::rename(source, destination)?;
        let after = fs::symlink_metadata(destination)?;
        if identity(&before) != identity(&created) || identity(&after) != identity(&created) {
            return Ok(false);
        }
        if changed(&after) > changed(&before) {
            return Ok(true);
        }
    }
    Ok(false)
}

fn write_marker(path: &Path, marker: &[u8]) -> io::Result<()> {
    let temporary = with_suffix(path, ".mbtmp");
    let _ = fs::remove_file(&temporary);
    let file = OpenOptions::new().write(true).create_new(true).mode(0o600).open(&temporary);
    let result = file.and_then(|mut file| file.write_all(marker)).and_then(|()| fs::rename(&temporary, path));
    if result.is_err() {
        let _ = fs::remove_file(&temporary);
    }
    result
}

pub struct SweepOptions<'a> {
    pub trusts_change_times: bool,
    pub rescans_all: bool,
    pub clock: &'a dyn Fn() -> Moment,
}

pub(crate) fn is_missing(error: &io::Error) -> bool {
    error.kind() == io::ErrorKind::NotFound
}

pub(crate) fn system_clock() -> impl Fn() -> Moment {
    let started = Instant::now();
    move || Moment {
        wall: SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_nanos() as i64,
        monotonic: started.elapsed().as_nanos() as i64,
    }
}

pub(crate) struct ScanPass<'a> {
    pub cipher: &'a FileCipher,
    pub kind: MarkerKind,
    pub marker: PathBuf,
    pub trusts_change_times: bool,
    pub clock: &'a dyn Fn() -> Moment,
    pub started: Moment,
}

impl ScanPass<'_> {
    pub fn second(&self) -> i64 {
        self.started.wall / 1_000_000_000
    }

    pub fn changed_since(&self) -> i64 {
        if !self.trusts_change_times {
            let _ = fs::remove_file(&self.marker);
        }
        let stored = fs::read(&self.marker).ok().and_then(|bytes| self.cipher.read_marker(self.kind, &bytes));
        stored.filter(|watermark| *watermark <= self.second()).unwrap_or(i64::MIN)
    }

    pub fn finish(&self, watermark: i64, is_complete: bool) -> bool {
        let finished = (self.clock)();
        let drift = (finished.wall - self.started.wall) - (finished.monotonic - self.started.monotonic);
        is_complete
            && self.trusts_change_times
            && drift.abs() <= LARGEST_DRIFT
            && write_marker(&self.marker, &self.cipher.marker(self.kind, watermark)).is_ok()
    }
}

pub fn remove_unreadable_files(encryption: &MediaEncryption, folder: &Path) -> usize {
    if encryption.cipher().is_none() {
        return 0;
    }
    let clock = system_clock();
    let [chance] = random_bytes();
    let trusts_change_times = trusts_change_times(folder);
    sweep(encryption, folder, &SweepOptions { trusts_change_times, rescans_all: chance % 16 == 0, clock: &clock })
}

pub fn sweep(encryption: &MediaEncryption, folder: &Path, options: &SweepOptions) -> usize {
    let (Some(cipher), Ok(entries)) = (encryption.cipher(), fs::read_dir(folder)) else { return 0 };
    let pass = ScanPass {
        cipher: &cipher,
        kind: MarkerKind::Unreadable,
        marker: folder.join(UNREADABLE_MARKER),
        trusts_change_times: options.trusts_change_times,
        clock: options.clock,
        started: (options.clock)(),
    };
    let watermark = pass.changed_since();
    let changed_since = if options.rescans_all { i64::MIN } else { watermark };
    let mut watermark = pass.second() - WATERMARK_SLACK;
    let (mut is_complete, mut removed) = (true, 0);
    for entry in entries {
        let Ok(entry) = entry else {
            is_complete = false;
            continue;
        };
        if entry.file_name().as_encoded_bytes().starts_with(b".") {
            continue;
        }
        let path = entry.path();
        let metadata = match entry.metadata() {
            Ok(metadata) => metadata,
            Err(error) => {
                is_complete &= is_missing(&error);
                continue;
            }
        };
        if !metadata.is_file() || metadata.ctime() < changed_since {
            continue;
        }
        let checked = File::open(&path).and_then(|file| match encryption.format(&file) {
            FileFormat::Unavailable => fs::remove_file(&path).map(|()| true),
            FileFormat::Plain if metadata.len() >= SIGNATURE_SIZE as u64 => {
                match read_up_to(&file, &mut [0; SIGNATURE_SIZE], 0)? {
                    SIGNATURE_SIZE => Ok(false),
                    _ => Err(io::ErrorKind::UnexpectedEof.into()),
                }
            }
            _ => Ok(false),
        });
        match checked {
            Ok(is_removed) => removed += usize::from(is_removed),
            Err(error) if is_missing(&error) => {}
            Err(_) => watermark = watermark.min(metadata.ctime()),
        }
    }
    pass.finish(watermark, is_complete);
    removed
}

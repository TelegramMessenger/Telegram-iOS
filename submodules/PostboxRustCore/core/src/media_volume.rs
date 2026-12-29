use std::fs::{self, DirEntry, File, Metadata, OpenOptions, ReadDir};
use std::io;
use std::os::unix::fs::MetadataExt;
use std::path::PathBuf;
use std::thread::sleep;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use postbox_sqlite::{crypto, volume};

use crate::media_contents::random_name;
use crate::media_files::read_full;

const FULL_SCAN_EVERY: u8 = 16;
const WATERMARK_SLACK: i64 = 2;
const AFTER_THE_SECOND: Duration = Duration::from_millis(10);
const LONGEST_WAIT: Duration = Duration::from_millis(1100);

pub trait Volume {
    fn now(&self) -> SystemTime {
        SystemTime::now()
    }

    fn is_local(&self, folder: &str) -> bool {
        volume::is_local(folder)
    }

    fn renaming_changes_time(&self, folder: &str) -> bool {
        renaming_updates_change_time(folder).unwrap_or(false)
    }

    fn records_changes(&self, folder: &str) -> bool {
        self.is_local(folder) && self.renaming_changes_time(folder)
    }

    fn watermark_slack(&self) -> i64 {
        WATERMARK_SLACK
    }

    fn will_replace(&self, _path: &str) {}

    fn wants_full_scan(&self) -> bool {
        let mut random = [0];
        crypto::fill_random(&mut random) && random[0].is_multiple_of(FULL_SCAN_EVERY)
    }

    fn next_entry(&self, entries: &mut ReadDir) -> Option<io::Result<DirEntry>> {
        entries.next()
    }

    fn read_start(&self, file: &File, buffer: &mut [u8]) -> io::Result<usize> {
        read_full(file, buffer, 0)
    }
}

pub struct SystemVolume;

impl Volume for SystemVolume {}

fn changed(metadata: &Metadata) -> (i64, i64) {
    (metadata.ctime(), metadata.ctime_nsec())
}

fn renaming_updates_change_time(folder: &str) -> io::Result<bool> {
    let name = random_name()?;
    let paths = ["a", "b"].map(|end| PathBuf::from(format!("{folder}/.encryption-probe-{name}-{end}.mbtmp")));
    let updates = OpenOptions::new().write(true).create_new(true).open(&paths[0]).and_then(|file| {
        let created = file.metadata()?;
        let [first, second] = &paths;
        Ok(is_newer_after_renaming(first, second, &created)? || {
            let next_second = UNIX_EPOCH + Duration::from_secs(created.ctime().unsigned_abs() + 1) + AFTER_THE_SECOND;
            sleep(next_second.duration_since(SystemTime::now()).unwrap_or_default().min(LONGEST_WAIT));
            is_newer_after_renaming(second, first, &created)?
        })
    });
    for path in &paths {
        let _ = fs::remove_file(path);
    }
    updates
}

fn is_newer_after_renaming(source: &PathBuf, destination: &PathBuf, created: &Metadata) -> io::Result<bool> {
    let before = fs::symlink_metadata(source)?;
    fs::rename(source, destination)?;
    let after = fs::symlink_metadata(destination)?;
    if [&before, &after].iter().any(|file| (file.dev(), file.ino()) != (created.dev(), created.ino())) {
        return Err(io::ErrorKind::NotFound.into());
    }
    Ok(changed(&after) > changed(&before))
}

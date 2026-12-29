use std::fs::{self, DirEntry, File, ReadDir};
use std::io::{self, ErrorKind};
use std::os::unix::fs::MetadataExt;
use std::sync::Arc;
use std::time::{Duration, Instant, UNIX_EPOCH};

use crate::media_cipher::{has_signature, Marker, HEADER_LENGTH, SIGNATURE_LENGTH};
use crate::media_contents::{as_folder, MediaContents};
use crate::media_files::{is_scratch_name, write_marker, MediaEncryption, CONFIGURED_MARKER_NAME};
use crate::media_volume::Volume;

pub const SCANNED_MARKER_NAME: &str = ".unreadable-scanned";
pub(crate) const WATERMARK_SLACK: i64 = 2;
const LARGEST_CLOCK_DRIFT: Duration = Duration::from_secs(1);

pub(crate) struct ScanClock {
    wall: Duration,
    monotonic: Instant,
}

enum Outcome {
    Kept,
    Removed,
    TryAgain,
}

impl ScanClock {
    pub(crate) fn start(volume: &dyn Volume) -> Self {
        Self { wall: volume.now().duration_since(UNIX_EPOCH).unwrap_or_default(), monotonic: Instant::now() }
    }

    pub(crate) fn seconds(&self) -> i64 {
        self.wall.as_secs() as i64
    }

    pub(crate) fn is_steady(&self, volume: &dyn Volume) -> bool {
        let finished = Self::start(volume);
        let (expected, observed) = (self.wall + (finished.monotonic - self.monotonic), finished.wall);
        expected.abs_diff(observed) <= LARGEST_CLOCK_DRIFT
    }
}

fn is_unreadable(encryption: &MediaEncryption, header: &[u8]) -> bool {
    has_signature(header) && encryption.cipher().is_some_and(|cipher| cipher.keystream(header).is_none())
}

fn remove_if_unreadable(entry: &DirEntry, encryption: &MediaEncryption, volume: &dyn Volume) -> io::Result<Outcome> {
    let file = File::open(entry.path())?;
    let mut header = [0; HEADER_LENGTH];
    if file.metadata()?.len() < SIGNATURE_LENGTH as u64 {
        return Ok(Outcome::Kept);
    }
    let count = volume.read_start(&file, &mut header)?;
    if count < SIGNATURE_LENGTH {
        return Ok(Outcome::TryAgain);
    }
    if !is_unreadable(encryption, &header[..count]) {
        return Ok(Outcome::Kept);
    }
    fs::remove_file(entry.path()).map(|()| Outcome::Removed)
}

struct Sweep {
    changed_since: Option<i64>,
    watermark: i64,
    removed: usize,
}

impl Sweep {
    fn visit(&mut self, entry: &DirEntry, encryption: &MediaEncryption, volume: &dyn Volume) -> io::Result<()> {
        if entry.file_name().as_encoded_bytes().starts_with(b".") {
            return Ok(());
        }
        let metadata = entry.metadata()?;
        if !metadata.is_file() || self.changed_since.is_some_and(|since| metadata.ctime() < since) {
            return Ok(());
        }
        match remove_if_unreadable(entry, encryption, volume) {
            Ok(Outcome::Removed) => self.removed += 1,
            Ok(Outcome::Kept) => {}
            Err(error) if error.kind() == ErrorKind::NotFound => {}
            Ok(Outcome::TryAgain) | Err(_) => self.watermark = self.watermark.min(metadata.ctime()),
        }
        Ok(())
    }

    fn run(&mut self, mut entries: ReadDir, encryption: &MediaEncryption, volume: &dyn Volume) -> bool {
        let mut is_complete = true;
        while let Some(entry) = volume.next_entry(&mut entries) {
            let Ok(entry) = entry else { return false };
            match self.visit(&entry, encryption, volume) {
                Err(error) if error.kind() != ErrorKind::NotFound => is_complete = false,
                Ok(()) | Err(_) => {}
            }
        }
        is_complete
    }
}

pub fn remove_scratch_files(media_folder: &str, older_than: i64) -> bool {
    if fs::symlink_metadata(format!("{media_folder}/{CONFIGURED_MARKER_NAME}")).is_err() {
        return false;
    }
    let folders = ["", "/cache", "/short-cache"].map(|name| format!("{media_folder}{name}"));
    for entry in folders.iter().filter_map(|folder| fs::read_dir(folder).ok()).flatten().flatten() {
        let is_scratch = entry.file_name().to_str().is_some_and(is_scratch_name);
        let is_old = |metadata: fs::Metadata| metadata.is_file() && metadata.mtime() < older_than;
        if is_scratch && entry.metadata().is_ok_and(is_old) {
            let _ = fs::remove_file(entry.path());
        }
    }
    true
}

impl MediaContents {
    pub fn remove_unreadable_files(&self, folder: &str, volume: &dyn Volume) -> usize {
        let encryption = self.encryption(&as_folder(folder));
        let Some(cipher) = encryption.is_configured().then(|| encryption.cipher()).flatten() else { return 0 };
        let clock = ScanClock::start(volume);
        let Ok(entries) = fs::read_dir(folder) else { return 0 };
        let marker_path = format!("{folder}/{SCANNED_MARKER_NAME}");
        let uses_watermark = volume.records_changes(folder);
        if !uses_watermark {
            let _ = fs::remove_file(&marker_path);
        }
        let marker = fs::read(&marker_path).ok().filter(|_| !volume.wants_full_scan());
        let scanned = marker.and_then(|marker| cipher.watermark(Marker::UnreadableScanned, &marker));
        let changed_since = scanned.filter(|watermark| *watermark <= clock.seconds());
        let mut sweep = Sweep { changed_since, watermark: clock.seconds() - WATERMARK_SLACK, removed: 0 };
        let is_complete = sweep.run(entries, &encryption, volume);
        let is_same_key = || encryption.cipher().is_some_and(|current| Arc::ptr_eq(&current, &cipher));
        if uses_watermark && is_complete && clock.is_steady(volume) && is_same_key() {
            let _ = write_marker(&cipher.marker(Marker::UnreadableScanned, sweep.watermark), &marker_path);
        }
        sweep.removed
    }
}

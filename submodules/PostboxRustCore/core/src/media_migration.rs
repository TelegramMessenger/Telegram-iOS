use std::collections::{BTreeSet, HashMap, HashSet};
use std::fs::{self, Metadata};
use std::io::{self, ErrorKind};
use std::ops::ControlFlow;
use std::os::unix::fs::MetadataExt;
use std::sync::{Arc, Weak};
use std::thread;
use std::time::Duration;

use postbox_sqlite::volume::run_in_background;

use crate::media_box::MediaBox;
use crate::media_cipher::MediaCipher;
use crate::media_files::{
    encrypt_file, is_scratch_name, migration_watermark, write_marker, write_migration_watermark, Opened,
    CONFIGURED_MARKER_NAME, MIGRATED_MARKER_NAME,
};
use crate::media_leftovers::ScanClock;
use crate::media_volume::{SystemVolume, Volume};
use crate::metadata::MediaEncryptionKey;
use crate::partial_file::encrypt_partial_file;

const STAGED_SUFFIX: &str = ".mbcopy";
const PARTIAL_SUFFIX: &str = "_partial";
const OWN_FOLDERS: [&str; 5] = ["storage", "cache-storage", "cache", "short-cache", "animation-cache"];
const DELAY: Duration = Duration::from_secs(60);
const STALE_AGE: i64 = 7 * 24 * 60 * 60;
const QUIET_AGE: i64 = 60 * 60;

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Migrated {
    pub encrypted: usize,
    pub already_encrypted: usize,
    pub deferred: usize,
    pub failed: usize,
    pub stale_partials: usize,
    pub unreadable: usize,
    pub unchanged: usize,
    pub watermark_lag: Option<i64>,
}

#[derive(Debug, Clone)]
pub struct LinkedNames {
    pub folder: String,
    pub names: Vec<String>,
    pub metadata: Metadata,
}

enum Outcome {
    Vanished,
    Encrypted,
    AlreadyEncrypted,
    Deferred,
    Failed,
    StalePartial,
    UnreadablePreview,
    Unreadable(BTreeSet<String>),
}

struct Migration<'a> {
    media: &'a Weak<MediaBox>,
    cipher: Arc<MediaCipher>,
    volume: &'a dyn Volume,
    now: i64,
    watermark: i64,
    unreadable: BTreeSet<String>,
    result: Migrated,
}

fn is_candidate(name: &str) -> bool {
    !name.starts_with('.') && !is_scratch_name(name) && !name.ends_with(".meta") && !OWN_FOLDERS.contains(&name)
}

pub fn share_device(folders: &[String]) -> bool {
    let devices = folders.iter().map(|folder| fs::metadata(folder).map(|metadata| metadata.dev()));
    let mut known = devices.filter(|device| !device.as_ref().is_err_and(|error| error.kind() == ErrorKind::NotFound));
    let Some(first) = known.next() else { return true };
    first.is_ok_and(|first| known.all(|device| device.is_ok_and(|device| device == first)))
}

pub fn scan(
    folder: &str,
    changed_since: Option<i64>,
    volume: &dyn Volume,
    unchanged: &mut usize,
    mut visit: impl FnMut(LinkedNames) -> ControlFlow<()>,
) -> ControlFlow<(), bool> {
    let mut entries = match fs::read_dir(folder) {
        Ok(entries) => entries,
        Err(error) => return ControlFlow::Continue(error.kind() == ErrorKind::NotFound),
    };
    let mut is_complete = true;
    let mut linked = HashMap::<_, LinkedNames>::new();
    let mut counted = HashSet::new();
    while let Some(entry) = volume.next_entry(&mut entries) {
        let Ok(entry) = entry else {
            is_complete = false;
            break;
        };
        let Some(name) = entry.file_name().into_string().ok().filter(|name| is_candidate(name)) else { continue };
        let metadata = match entry.metadata() {
            Ok(metadata) => metadata,
            Err(error) => {
                is_complete &= error.kind() == ErrorKind::NotFound;
                continue;
            }
        };
        if !metadata.is_file() {
            continue;
        }
        let key = (metadata.dev(), metadata.ino());
        if changed_since.is_some_and(|since| metadata.ctime() < since) {
            *unchanged += usize::from(metadata.nlink() == 1 || counted.insert(key));
            continue;
        }
        let mut file = linked.remove(&key).unwrap_or_else(|| LinkedNames {
            folder: folder.to_owned(),
            names: Vec::new(),
            metadata,
        });
        file.names.push(name);
        if file.has_every_name() {
            visit(file.sorted())?;
        } else {
            linked.insert(key, file);
        }
    }
    linked.into_values().try_for_each(|file| visit(file.sorted()))?;
    ControlFlow::Continue(is_complete)
}

impl LinkedNames {
    fn sorted(mut self) -> Self {
        self.names.sort_unstable();
        self
    }

    fn path(&self, name: &str) -> String {
        format!("{}/{name}", self.folder)
    }

    fn has_every_name(&self) -> bool {
        self.names.len() as u64 >= self.metadata.nlink()
    }

    fn is_partial(&self) -> bool {
        self.names.iter().all(|name| name.ends_with(PARTIAL_SUFFIX))
    }

    pub fn primary_name(&self) -> &str {
        let is_plain = |name: &&String| !name.ends_with(PARTIAL_SUFFIX) && !name.contains('.');
        self.names.iter().find(is_plain).unwrap_or(&self.names[0])
    }

    pub fn owners(&self, are_previews: bool) -> BTreeSet<&str> {
        let owners = self.names.iter().flat_map(|name| {
            let id = name.split_once(':').filter(|_| are_previews).map_or(name.as_str(), |(id, _)| id);
            let id = id.strip_suffix(PARTIAL_SUFFIX).unwrap_or(id);
            [id, id.split_once('.').map_or(id, |(owner, _)| owner)]
        });
        owners.collect()
    }

    fn is_unchanged(&self) -> bool {
        let state = |file: &Metadata| {
            let id = (file.dev(), file.ino(), file.nlink());
            (id, file.len(), file.mtime(), file.mtime_nsec())
        };
        let is_same = |file: Metadata| state(&file) == state(&self.metadata);
        self.names.len() as u64 == self.metadata.nlink()
            && self.names.iter().all(|name| fs::symlink_metadata(self.path(name)).is_ok_and(is_same))
    }

    fn remove(&self) {
        for path in self.names.iter().map(|name| self.path(name)) {
            let _ = fs::remove_file(format!("{path}.meta"));
            let _ = fs::remove_file(path);
        }
    }

    fn replace(&self, staged: &str) -> io::Result<()> {
        let primary = self.path(self.primary_name());
        fs::rename(staged, &primary)?;
        for path in self.names.iter().map(|name| self.path(name)).filter(|path| *path != primary) {
            let link = format!("{path}{STAGED_SUFFIX}");
            let _ = fs::remove_file(&link);
            if fs::hard_link(&primary, &link).and_then(|()| fs::rename(&link, &path)).is_err() {
                let _ = fs::remove_file(link);
                let _ = fs::remove_file(path);
            }
        }
        Ok(())
    }
}

impl Outcome {
    fn is_final(&self) -> bool {
        matches!(self, Self::Encrypted | Self::AlreadyEncrypted | Self::StalePartial | Self::UnreadablePreview)
    }
}

impl Migration<'_> {
    fn count(&mut self, outcome: Outcome) {
        let result = &mut self.result;
        let count = match outcome {
            Outcome::Vanished => return,
            Outcome::Encrypted => &mut result.encrypted,
            Outcome::AlreadyEncrypted => &mut result.already_encrypted,
            Outcome::Deferred => &mut result.deferred,
            Outcome::Failed => &mut result.failed,
            Outcome::StalePartial => &mut result.stale_partials,
            Outcome::UnreadablePreview => &mut result.unreadable,
            Outcome::Unreadable(ids) => {
                self.unreadable.extend(ids);
                &mut result.unreadable
            }
        };
        *count += 1;
    }

    fn visit(&mut self, file: LinkedNames, are_previews: bool) -> ControlFlow<()> {
        let Some(media) = self.media.upgrade() else { return ControlFlow::Break(()) };
        let changed = file.metadata.ctime();
        let outcome = self.convert(&media, file, are_previews);
        if !outcome.is_final() {
            self.watermark = self.watermark.min(changed);
        }
        self.count(outcome);
        ControlFlow::Continue(())
    }

    fn convert(&self, media: &Arc<MediaBox>, file: LinkedNames, are_previews: bool) -> Outcome {
        let path = file.path(file.primary_name());
        let encryption = media.encryption();
        let is_unreadable = match encryption.open(&path) {
            Opened::Missing => return Outcome::Vanished,
            Opened::Reader(reader) if reader.is_encrypted() => return Outcome::AlreadyEncrypted,
            Opened::Reader(_) => false,
            Opened::Unavailable if encryption.cipher().is_none() => return Outcome::Failed,
            Opened::Unavailable if are_previews => true,
            Opened::Unavailable => {
                let owners = file.owners(false);
                return match owners.iter().any(|id| media.is_suspended(id)) {
                    true => Outcome::Deferred,
                    false => Outcome::Unreadable(owners.into_iter().map(str::to_owned).collect()),
                };
            }
        };
        let is_partial = file.is_partial();
        let age = self.now - file.metadata.mtime();
        let is_stale = is_partial && age > STALE_AGE;
        if is_unreadable || is_stale {
            let removed = if is_unreadable { Outcome::UnreadablePreview } else { Outcome::StalePartial };
            return media.while_unused(file, are_previews, LinkedNames::remove).map_or(Outcome::Deferred, |()| removed);
        }
        let meta = format!("{path}.meta");
        let is_waiting = is_partial && (file.names.len() > 1 || age <= QUIET_AGE || fs::metadata(&meta).is_err());
        if is_waiting || media.while_unused(file.clone(), are_previews, |_| ()).is_none() {
            return Outcome::Deferred;
        }
        let staged = format!("{path}{STAGED_SUFFIX}");
        let written = match is_partial {
            true => encrypt_partial_file(&path, &meta, &staged, &self.cipher),
            false => encrypt_file(&path, &staged, &self.cipher),
        };
        if written.is_err() {
            return Outcome::Failed;
        }
        self.volume.will_replace(&path);
        let source = staged.clone();
        let replaced = media.while_unused(file, are_previews, move |file| file.replace(&source));
        let _ = fs::remove_file(staged);
        match replaced {
            None => Outcome::Deferred,
            Some(Ok(())) => Outcome::Encrypted,
            Some(Err(_)) => Outcome::Failed,
        }
    }
}

fn migrate(folder: &str, media: &Weak<MediaBox>, volume: &dyn Volume) -> (Migrated, BTreeSet<String>) {
    let Some(cipher) = media.upgrade().and_then(|media| media.encryption().write_cipher()) else {
        return Default::default();
    };
    let clock = ScanClock::start(volume);
    let now = clock.seconds();
    let folders = ["", "/cache", "/short-cache"].map(|name| format!("{folder}{name}"));
    let uses_watermark = share_device(&folders) && volume.records_changes(folder);
    if !uses_watermark {
        let _ = fs::remove_file(format!("{folder}/{MIGRATED_MARKER_NAME}"));
    }
    let changed_since = migration_watermark(folder, &cipher, now);
    let watermark = now - volume.watermark_slack();
    let (unreadable, result) = Default::default();
    let mut migration = Migration { media, cipher, volume, now, watermark, unreadable, result };
    let mut unchanged = 0;
    let scanned = folders.iter().zip([false, true, true]).try_fold(true, |is_complete, (folder, are_previews)| {
        let visit = |file| migration.visit(file, are_previews);
        scan(folder, changed_since, volume, &mut unchanged, visit).map_continue(|is_scanned| is_complete && is_scanned)
    });
    let Migration { cipher, watermark, unreadable, mut result, .. } = migration;
    result.unchanged = unchanged;
    let is_complete = scanned == ControlFlow::Continue(true) && media.strong_count() > 0;
    if uses_watermark && is_complete && clock.is_steady(volume) {
        let written = write_migration_watermark(folder, &cipher, watermark);
        result.watermark_lag = written.ok().map(|()| now - watermark);
    }
    (result, unreadable)
}

impl MediaBox {
    fn while_unused<T: Send + 'static>(
        self: &Arc<Self>,
        file: LinkedNames,
        are_previews: bool,
        change: impl FnOnce(&LinkedNames) -> T + Send + 'static,
    ) -> Option<T> {
        let media = self.clone();
        let change = self.wait_active(move |active| {
            let is_used = |id: &str| {
                let has_preview = active.previews.keys().any(|place| place.id() == id);
                has_preview || media.is_kept(active, id) || media.is_suspended(id)
            };
            let is_free = !file.owners(are_previews).into_iter().any(is_used) && file.is_unchanged();
            is_free.then(|| change(&file))
        });
        change.flatten()
    }

    pub fn configure_encryption(
        self: &Arc<Self>,
        key: MediaEncryptionKey,
        encrypts_writes: bool,
        done: impl FnOnce(Migrated) + Send + 'static,
    ) {
        let marker = format!("{}/{CONFIGURED_MARKER_NAME}", self.folder);
        let recorded = fs::read(&marker).ok().and_then(|id| <[u8; 4]>::try_from(id).ok());
        let id = key.id.to_le_bytes();
        self.encryption().set_key_provider(Some(Arc::new(move || Some(key.clone()))));
        self.encryption().set_encrypts_writes(encrypts_writes);
        if !self.is_owner {
            return;
        }
        if recorded != Some(id) {
            let _ = write_marker(&id, &marker);
        }
        if encrypts_writes {
            let has_new_key = recorded.is_some_and(|recorded| recorded != id);
            let media = Arc::downgrade(self);
            thread::spawn(move || {
                thread::sleep(if has_new_key { Duration::ZERO } else { DELAY });
                if let Some(media) = media.upgrade() {
                    media.encrypt_stored_files(SystemVolume, done);
                }
            });
        }
    }

    pub fn encrypt_stored_files(
        self: &Arc<Self>,
        volume: impl Volume + Send + 'static,
        done: impl FnOnce(Migrated) + Send + 'static,
    ) {
        let (folder, media) = (self.folder.clone(), Arc::downgrade(self));
        thread::spawn(move || {
            run_in_background();
            let (result, unreadable) = migrate(&folder, &media, &volume);
            let Some(media) = media.upgrade().filter(|_| !unreadable.is_empty()) else { return done(result) };
            let owner = Arc::downgrade(&media);
            media.purge(unreadable.clone().iter().map(String::as_str), true, move || {
                if let Some(media) = owner.upgrade() {
                    unreadable.iter().for_each(|id| media.resume(id));
                }
                done(result);
            });
        });
    }
}

use std::collections::{HashMap, HashSet};
use std::fs;
use std::io;
use std::ops::Range;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError, Weak};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use crate::downloads::{Download, Downloads};
use crate::files::{file_name, original_name, FileInfo};
use crate::media_access::{Generations, MediaAccess, MediaPermit};
use crate::media_cleanup::{remove_file, Cleaned, CleanupObserver, Folders, Limits, MediaCleanup, PURGE_JOURNAL_NAME};
use crate::media_contents::MediaContents;
use crate::media_files::{copy_new, link_or_copy, move_new, MediaEncryption, Opened, CONFIGURED_MARKER_NAME};
use crate::media_index::{MediaIndex, ResourceId};
use crate::media_leftovers::remove_scratch_files;
use crate::media_map::MediaMap;
use crate::purge_journal::PurgeJournal;
use crate::representations::{cancel, Contexts, Part};
use crate::temporary_files::TemporaryFile;
use crate::worker::Worker;

const CLEANUP_DELAY: Duration = Duration::from_secs(10);
const STALE_BATCH: usize = 64;
const STALE_DELAY: Duration = Duration::from_secs(30);
const STALE_AGE: i64 = 24 * 60 * 60;
const SCRATCH_AGE: i64 = 10 * 60;

pub type IndexWorker = Worker<Option<MediaIndex>>;

#[derive(Debug)]
pub enum StoreError {
    Suspended,
    Failed(io::Error),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MediaPaths {
    pub complete: String,
    pub partial: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MediaFile {
    pub path: String,
    pub size: u64,
    pub is_complete: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Lifetime {
    General,
    Short,
}

pub struct KeptMedia {
    _holder: Arc<()>,
}

pub struct MediaBox {
    pub(crate) folder: String,
    pub(crate) is_owner: bool,
    encryption: Arc<MediaEncryption>,
    pub(crate) access: MediaAccess,
    pub(crate) purge_journal: PurgeJournal,
    kept: Mutex<HashMap<String, Weak<()>>>,
    files: Worker<Active>,
    index: Arc<IndexWorker>,
    cache_index: Arc<IndexWorker>,
    cleanup: MediaCleanup,
}

#[derive(Default)]
pub(crate) struct Active {
    pub(crate) previews: Contexts,
    pub(crate) downloads: Downloads,
}

struct IndexCleaner {
    index: Arc<IndexWorker>,
    cache_index: Arc<IndexWorker>,
}

fn unix_time() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |time| time.as_secs() as i64)
}

pub(crate) fn update(worker: &IndexWorker, change: impl FnOnce(&mut MediaIndex) + Send + 'static) {
    worker.later(|index| {
        if let Some(index) = index {
            index.when_allowed(change);
        }
    });
}

pub(crate) fn remove_all(worker: &IndexWorker, ids: Vec<ResourceId>) {
    if !ids.is_empty() {
        update(worker, move |index| drop(index.remove(&ids)));
    }
}

impl CleanupObserver for IndexCleaner {
    fn finished(&mut self, cleaned: Cleaned) {
        let paths = cleaned.cached_paths.into_iter().map(|path| path.into_os_string().into_encoded_bytes());
        remove_all(&self.index, cleaned.resource_ids);
        remove_all(&self.cache_index, paths.collect());
    }
}

impl Active {
    pub(crate) fn stop(&mut self, ids: &Generations) {
        cancel(&mut self.previews, ids);
        for id in ids.keys() {
            self.change_download(id, Download::stop);
        }
    }

    pub(crate) fn reopen(&mut self, media: &MediaBox, id: &str) {
        self.change_download(id, |download| {
            download.stop();
            download.reopen(media);
        });
    }
}

impl MediaPaths {
    pub fn meta(&self) -> String {
        format!("{}.meta", self.partial)
    }

    pub(crate) fn remove(&self) -> bool {
        let paths = [&self.complete, &self.partial, &self.meta()];
        paths.iter().filter(|path| !remove_file(path.as_ref())).count() == 0
    }

    fn remove_if_stale(&self, older_than: i64) -> bool {
        let meta_path = self.meta();
        let is_old = |file: &FileInfo| file.is_file && file.modified.0 < older_than;
        let meta = FileInfo::at(&meta_path);
        if meta.as_ref().is_ok_and(|meta| !is_old(meta)) {
            return false;
        }
        match FileInfo::at(&self.partial) {
            Ok(partial) if is_old(&partial) && partial.size == 0 && partial.links == 1 => {
                let _ = fs::remove_file(&self.partial);
            }
            Err(error) if error.kind() == io::ErrorKind::NotFound && meta.is_ok() => {}
            Ok(_) | Err(_) => return false,
        }
        let _ = fs::remove_file(meta_path);
        true
    }
}

impl MediaBox {
    pub fn new(folder: &str, is_owner: bool, contents: &MediaContents) -> Arc<Self> {
        let path = |name: &str| format!("{folder}/{name}");
        for name in ["cache", "short-cache"] {
            let _ = fs::create_dir_all(path(name));
        }
        let encryption = Arc::new(MediaEncryption::new(path(CONFIGURED_MARKER_NAME).into()));
        contents.protect(folder, &encryption);
        let open_index = |name| {
            let path = path(name);
            Arc::new(Worker::start(move || MediaIndex::open(&path, is_owner).ok()))
        };
        let (index, cache_index) = (open_index("storage"), open_index("cache-storage"));
        let folders = Folders {
            caches: vec![path("cache").into(), path("animation-cache").into()],
            short_lived: vec![path("short-cache").into()],
            resources: folder.into(),
        };
        let cleaner = IndexCleaner { index: index.clone(), cache_index: cache_index.clone() };
        let media = Arc::new(Self {
            folder: folder.to_owned(),
            is_owner,
            encryption,
            access: MediaAccess::default(),
            purge_journal: PurgeJournal::new(path(PURGE_JOURNAL_NAME)),
            kept: Mutex::default(),
            files: Worker::start(Active::default),
            index,
            cache_index,
            cleanup: MediaCleanup::new(folders, CLEANUP_DELAY, cleaner),
        });
        if is_owner {
            media.tidy_up();
        }
        media
    }

    fn tidy_up(self: &Arc<Self>) {
        let interrupted = self.purge_journal.abandoned();
        if !interrupted.is_empty() {
            self.purge(interrupted.iter().map(String::as_str), true, || ());
        }
        let (folder, media) = (self.folder.clone(), Arc::downgrade(self));
        thread::spawn(move || {
            remove_scratch_files(&folder, unix_time() - SCRATCH_AGE);
            thread::sleep(STALE_DELAY);
            if let Some(media) = media.upgrade() {
                media.remove_stale_partials(unix_time() - STALE_AGE);
            }
        });
    }

    pub fn encryption(&self) -> &Arc<MediaEncryption> {
        &self.encryption
    }

    pub fn index(&self) -> &IndexWorker {
        &self.index
    }

    pub fn cache_index(&self) -> &IndexWorker {
        &self.cache_index
    }

    pub fn set_limits(&self, limits: Limits) {
        self.cleanup.set_limits(limits);
    }

    pub fn later(self: &Arc<Self>, work: impl FnOnce(&Arc<Self>) + Send + 'static) {
        self.with_active(|media, _| work(media));
    }

    pub(crate) fn with_active(self: &Arc<Self>, work: impl FnOnce(&Arc<Self>, &mut Active) + Send + 'static) {
        let media = self.clone();
        self.files.later(move |active| work(&media, active));
    }

    pub(crate) fn wait_active<T: Send + 'static>(
        &self,
        work: impl FnOnce(&mut Active) -> T + Send + 'static,
    ) -> Option<T> {
        self.files.wait(work)
    }

    pub fn finish_writes(&self) {
        self.files.wait(|_| ());
    }

    pub fn paths(&self, id: &str) -> MediaPaths {
        let path = |name: &str| format!("{}/{}", self.folder, file_name(name));
        MediaPaths { complete: path(id), partial: path(&format!("{id}_partial")) }
    }

    pub fn representation_paths(&self, id: &str, name: &str, lifetime: Lifetime) -> MediaPaths {
        let folder = match lifetime {
            Lifetime::General => "cache",
            Lifetime::Short => "short-cache",
        };
        let path = |id: &str| format!("{}/{folder}/{}", self.folder, file_name(&format!("{id}:{name}")));
        MediaPaths { complete: path(id), partial: path(&format!("{id}_partial")) }
    }

    pub fn file(&self, id: &str) -> MediaFile {
        let MediaPaths { complete, partial } = self.paths(id);
        if let Some(size) = self.encryption.content_size(&complete) {
            self.touch(&complete);
            return MediaFile { path: complete, size, is_complete: true };
        }
        let size = self.encryption.content_size(&partial).unwrap_or(0);
        MediaFile { path: partial, size, is_complete: false }
    }

    pub fn read(&self, id: &str, range: Range<i64>) -> Option<Vec<u8>> {
        let MediaFile { path, is_complete, .. } = self.file(id);
        let range = match is_complete {
            true => range,
            false => MediaMap::read(&self.paths(id).meta()).ok()?.stored_part(range)?,
        };
        match self.encryption.open(&path) {
            Opened::Reader(reader) => {
                let count = range.end.saturating_sub(range.start);
                reader.read_part(range.start, count).filter(|data| is_complete || data.len() as i64 == count)
            }
            Opened::Missing | Opened::Unavailable => None,
        }
    }

    pub fn complete_path(&self, id: &str, extension: Option<&str>) -> Option<String> {
        let path = self.paths(id).complete;
        fs::metadata(&path).ok()?;
        self.touch(&path);
        match extension {
            Some(_) => self.link(&self.permit(id).ok()?, &path, extension).ok(),
            None => Some(path),
        }
    }

    pub(crate) fn touch(&self, path: &str) {
        self.cleanup.touch([PathBuf::from(path)]);
    }

    pub(crate) fn link(&self, permit: &MediaPermit, path: &str, extension: Option<&str>) -> Result<String, StoreError> {
        let Some(extension) = extension else { return Ok(path.to_owned()) };
        let link = format!("{path}.{extension}");
        self.write(permit, &[&link], || {
            if fs::metadata(&link).is_err() {
                let _ = link_or_copy(path, &link);
            }
            Ok(())
        })?;
        Ok(link)
    }

    pub fn permit(&self, id: &str) -> Result<MediaPermit, StoreError> {
        self.access.permit(id).ok_or(StoreError::Suspended)
    }

    pub fn is_suspended(&self, id: &str) -> bool {
        self.access.is_suspended(id)
    }

    pub fn suspend<'a>(self: &Arc<Self>, ids: impl IntoIterator<Item = &'a str>) {
        let ids = self.access.invalidate(ids);
        self.access.wait_for_writers(&ids);
        self.with_active(move |_, active| active.stop(&ids));
    }

    pub fn resume(&self, id: &str) {
        self.access.resume(id);
    }

    pub(crate) fn write<T>(
        &self,
        permit: &MediaPermit,
        paths: &[&str],
        write: impl FnOnce() -> io::Result<T>,
    ) -> Result<T, StoreError> {
        let written = self.access.write(permit, paths, write).ok_or(StoreError::Suspended)?;
        written.map_err(StoreError::Failed)
    }

    pub fn store(&self, permit: &MediaPermit, data: Vec<u8>) -> Result<(), StoreError> {
        let path = self.paths(permit.id()).complete;
        self.write(permit, &[], || self.encryption.write(data, &path))
    }

    pub fn copy_in(&self, permit: &MediaPermit, source: &str) -> Result<(), StoreError> {
        let path = self.paths(permit.id()).complete;
        self.write(permit, &[], || self.encryption.copy_in(source, &path))
    }

    pub fn move_in(&self, permit: &MediaPermit, source: &str) -> Result<(), StoreError> {
        let path = self.paths(permit.id()).complete;
        self.write(permit, &[], || self.encryption.move_in(source, &path))
    }

    pub fn move_out(&self, permit: &MediaPermit, destination: &str) -> Result<(), StoreError> {
        let path = self.paths(permit.id()).complete;
        self.write(permit, &[], || match self.encryption.open(&path) {
            Opened::Missing => Err(io::ErrorKind::NotFound.into()),
            Opened::Unavailable => Err(io::ErrorKind::PermissionDenied.into()),
            Opened::Reader(reader) if reader.is_encrypted() => {
                self.encryption.decrypt_file(&path, destination).and_then(|()| fs::remove_file(&path))
            }
            Opened::Reader(_) => move_new(&path, destination),
        })
    }

    fn between(
        &self,
        source: &MediaPermit,
        target: &MediaPermit,
        transfer: impl Fn(&str, &str) -> io::Result<()>,
    ) -> Result<(), StoreError> {
        if source.id() == target.id() {
            return Ok(());
        }
        let (from, to) = (self.paths(source.id()), self.paths(target.id()));
        let transfer_all = || {
            let _ = transfer(&from.partial, &to.partial);
            let _ = transfer(&from.complete, &to.complete);
            Ok(())
        };
        let written = self.access.write(source, &[], || self.write(target, &[], transfer_all));
        written.ok_or(StoreError::Suspended)?
    }

    pub fn copy_to(&self, source: &MediaPermit, target: &MediaPermit) -> Result<(), StoreError> {
        self.between(source, target, copy_new)
    }

    pub fn move_to(&self, source: &MediaPermit, target: &MediaPermit) -> Result<(), StoreError> {
        self.between(source, target, |from, to| match fs::hard_link(from, to).or_else(|_| move_new(from, to)) {
            Err(error) if error.kind() != io::ErrorKind::AlreadyExists => Err(error),
            _ => fs::remove_file(from),
        })
    }

    pub fn store_representation(
        &self,
        permit: &MediaPermit,
        name: &str,
        lifetime: Lifetime,
        data: Vec<u8>,
    ) -> Result<String, StoreError> {
        let path = self.representation_paths(permit.id(), name, lifetime).complete;
        self.write(permit, &[&path], || {
            let size = data.len() as u64;
            self.encryption.overwrite(data, &path)?;
            self.set_cached_size(&path, size);
            Ok(())
        })?;
        Ok(path)
    }

    pub fn move_representation(
        &self,
        permit: &MediaPermit,
        name: &str,
        lifetime: Lifetime,
        file: TemporaryFile,
    ) -> Result<String, StoreError> {
        let paths = self.representation_paths(permit.id(), name, lifetime);
        self.write(permit, &[&paths.complete], || self.write_part(&paths, Part::Temporary(file)))?;
        Ok(paths.complete)
    }

    pub(crate) fn set_cached_size(&self, path: &str, size: u64) {
        let id = path.as_bytes().to_vec();
        update(&self.cache_index, move |index| drop(index.set_size(&id, size as i64)));
    }

    pub(crate) fn set_size(&self, id: &str, size: i64) {
        let id = id.as_bytes().to_vec();
        update(&self.index, move |index| drop(index.set_size(&id, size)));
    }

    fn kept(&self) -> MutexGuard<'_, HashMap<String, Weak<()>>> {
        self.kept.lock().unwrap_or_else(PoisonError::into_inner)
    }

    pub fn keep(&self, id: &str) -> KeptMedia {
        let mut kept = self.kept();
        let holder = kept.get(id).and_then(Weak::upgrade).unwrap_or_default();
        kept.retain(|_, holder| holder.strong_count() > 0);
        kept.insert(id.to_owned(), Arc::downgrade(&holder));
        KeptMedia { _holder: holder }
    }

    pub(crate) fn is_kept(&self, active: &Active, id: &str) -> bool {
        active.downloads.get(id).is_some_and(Download::is_open)
            || self.kept().get(id).is_some_and(|holder| holder.strong_count() > 0)
    }

    pub fn remove(self: &Arc<Self>, id: &str, includes_kept: bool) -> bool {
        let (media, id) = (self.clone(), id.to_owned());
        let remove = move |active: &mut Active| {
            let is_removable = includes_kept || !media.is_kept(active, &id);
            if is_removable {
                media.paths(&id).remove();
                active.reopen(&media, &id);
            }
            is_removable
        };
        self.files.wait(remove).unwrap_or(false)
    }

    pub fn open_downloads(&self) -> Vec<String> {
        self.files.wait(|active| active.downloads.keys().cloned().collect()).unwrap_or_default()
    }

    pub fn remove_stale_partials(self: &Arc<Self>, older_than: i64) -> usize {
        let owner = |entry: fs::DirEntry| {
            let name = original_name(entry.file_name())?;
            let id = name.strip_suffix(".meta").unwrap_or(&name).strip_suffix("_partial")?;
            (!id.is_empty()).then(|| id.to_owned())
        };
        let entries = fs::read_dir(&self.folder).into_iter().flatten().flatten();
        let ids: HashSet<_> = entries.filter_map(owner).collect();
        let ids: Vec<_> = ids.into_iter().collect();
        let remove = |batch: &[String]| {
            let (media, batch) = (self.clone(), batch.to_vec());
            self.files.wait(move |active| {
                let is_unused = |id: &&String| !media.is_kept(active, id);
                batch.iter().filter(is_unused).filter(|id| media.paths(id).remove_if_stale(older_than)).count()
            })
        };
        ids.chunks(STALE_BATCH).filter_map(remove).sum()
    }
}

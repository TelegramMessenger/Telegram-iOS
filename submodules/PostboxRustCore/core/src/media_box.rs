use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::fs;
use std::io;
use std::ops::Range;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use postbox_sqlite as sqlite;

use crate::cached_media::{CachedEvent, CachedMedia, CachedPart, CachedQuery, MakeId};
use crate::media_access::AccessTicket;
use crate::media_cipher::MediaEncryption;
use crate::media_cleanup::Removed;
use crate::media_file::{FetchPriority, FileEvent, MediaFile, RequestId};
use crate::media_folder::{CacheKind, CachedContent, MediaFolder, Purge};
use crate::media_migration::{Applied, FileChange};
use crate::storage_box::{MediaReference, StorageBox};
use crate::value_box::OpenFailure;

pub struct MediaBox {
    folder: Arc<MediaFolder>,
    pub storage: StorageBox,
    pub cached_storage: StorageBox,
    files: BTreeMap<String, MediaFile>,
    cached: CachedMedia,
    kept: HashMap<String, usize>,
    events: Vec<(String, FileEvent)>,
}

impl MediaBox {
    pub fn open(path: &str, is_main_process: bool, encryption: MediaEncryption) -> Result<(Self, Purge), OpenFailure> {
        let folder = Arc::new(MediaFolder::open(Path::new(path), encryption));
        let media = Self {
            storage: StorageBox::open(&format!("{path}/storage"), is_main_process)?,
            cached_storage: StorageBox::open(&format!("{path}/cache-storage"), is_main_process)?,
            folder,
            files: BTreeMap::new(),
            cached: CachedMedia::default(),
            kept: HashMap::new(),
            events: Vec::new(),
        };
        let purge = if is_main_process { media.folder.begin_abandoned_purges() } else { Purge::default() };
        Ok((media, purge))
    }

    pub fn folder(&self) -> &Arc<MediaFolder> {
        &self.folder
    }

    pub fn file(&mut self, id: &str) -> Option<&mut MediaFile> {
        let folder = &self.folder;
        let open = || MediaFile::new(folder.files(id), folder.encryption().clone());
        (!folder.is_suspended(id)).then(|| self.files.entry(id.to_owned()).or_insert_with(open))
    }

    pub fn open_files(&self) -> impl Iterator<Item = &String> {
        self.files.keys()
    }

    pub fn fetch(
        &mut self,
        id: &str,
        range: Option<(Range<i64>, FetchPriority)>,
        reference: MediaReference,
        content_type: u8,
    ) -> Result<Option<RequestId>, sqlite::Error> {
        if range.is_none() || !self.folder.files(id).complete.exists() {
            self.storage.add(reference, id.as_bytes(), content_type)?;
        }
        Ok(self.file(id).map(|file| match range {
            Some((range, priority)) => file.fetch(range, priority),
            None => file.fetch_whole(),
        }))
    }

    pub fn store_range(&mut self, ticket: &AccessTicket, offset: i64, bytes: &[u8]) -> io::Result<()> {
        self.folder.clone().write(ticket, &[], || {
            if let Some(file) = self.file(ticket.id()) {
                file.store(offset, bytes);
            }
            Ok(())
        })
    }

    pub fn take_events(&mut self) -> Result<Vec<(String, FileEvent)>, sqlite::Error> {
        let mut sizes = BTreeMap::new();
        for (id, file) in &mut self.files {
            for event in file.take_events() {
                match event {
                    FileEvent::Stored(size) => drop(sizes.insert(id.clone(), size)),
                    event => self.events.push((id.clone(), event)),
                }
            }
        }
        self.files.retain(|_, file| !file.is_idle());
        for (id, size) in sizes {
            self.storage.set_size(id.as_bytes(), size)?;
        }
        Ok(std::mem::take(&mut self.events))
    }

    pub fn close(&mut self, ids: &BTreeSet<String>) {
        self.cached.close(ids);
        for id in ids {
            if let Some(mut file) = self.files.remove(id) {
                file.close();
                self.events.extend(file.take_events().into_iter().map(|event| (id.clone(), event)));
            }
        }
    }

    pub fn purge(&mut self, purge: &Purge) -> BTreeSet<String> {
        self.close(&purge.ids().cloned().collect());
        self.folder.finish_purge(purge)
    }

    pub fn keep(&mut self, id: &str) {
        *self.kept.entry(id.to_owned()).or_default() += 1;
    }

    pub fn release(&mut self, id: &str) {
        if let Some(count) = self.kept.get_mut(id) {
            *count -= 1;
            if *count == 0 {
                self.kept.remove(id);
            }
        }
    }

    fn is_used(&self, id: &str) -> bool {
        self.files.contains_key(id) || self.kept.contains_key(id)
    }

    pub fn remove(&mut self, id: &str, is_forced: bool) -> bool {
        if !is_forced && self.is_used(id) {
            return false;
        }
        self.close(&BTreeSet::from([id.to_owned()]));
        self.folder.remove(id);
        true
    }

    pub fn remove_other(&self, path: &str) -> bool {
        let is_removed = !self.kept.keys().any(|id| path.starts_with(id.as_str()));
        if is_removed {
            let _ = fs::remove_file(self.folder.path().join(path));
        }
        is_removed
    }

    pub fn forget(&mut self, removed: &Removed) -> Result<(), sqlite::Error> {
        let resources: Vec<_> = removed.resources.iter().map(|id| id.as_bytes().to_vec()).collect();
        let cached: Vec<_> = removed.cached.iter().map(|path| path.as_os_str().as_encoded_bytes().to_vec()).collect();
        self.storage.remove(&resources)?;
        self.cached_storage.remove(&cached)
    }

    pub fn remove_stale_partial(&self, id: &str, older_than: i64) -> bool {
        !self.is_used(id) && self.folder.remove_stale_partial(id, older_than)
    }

    pub fn apply(&self, change: &FileChange) -> Applied {
        let ids: Vec<_> = change.group().ids().into_iter().collect();
        let mut applied = Applied::InUse;
        if !ids.iter().any(|id| self.is_used(id) || self.cached.is_making(id)) {
            self.folder.write_all(&ids, &mut || applied = change.apply());
        }
        applied
    }

    pub fn store_cached(
        &mut self,
        ticket: &AccessTicket,
        variant: &str,
        kind: CacheKind,
        content: CachedContent,
    ) -> Result<io::Result<PathBuf>, sqlite::Error> {
        let result = self.folder.store_cached(ticket, variant, kind, content);
        if let Ok(path) = &result {
            let size = match content {
                CachedContent::Bytes(bytes) => bytes.len() as i64,
                CachedContent::File(_) => fs::metadata(path).map_or(0, |metadata| metadata.len() as i64),
            };
            self.cached_storage.set_size(path.as_os_str().as_encoded_bytes(), size)?;
        }
        Ok(result)
    }

    pub fn cached(&mut self, ticket: &AccessTicket, query: &CachedQuery, is_made_if_missing: bool) -> RequestId {
        self.cached.request(&self.folder, ticket, query, is_made_if_missing)
    }

    pub fn receive_cached(&mut self, make: MakeId, part: CachedPart) -> Result<io::Result<()>, sqlite::Error> {
        let Some((path, size)) = self.cached.receive(&self.folder, make, part) else { return Ok(Ok(())) };
        if let Ok(size) = size {
            self.cached_storage.set_size(path.as_os_str().as_encoded_bytes(), size)?;
        }
        Ok(size.map(|_| ()))
    }

    pub fn fail_cached(&mut self, make: MakeId) {
        self.cached.stop(make);
    }

    pub fn cancel_cached(&mut self, id: RequestId) {
        self.cached.cancel(id);
    }

    pub fn is_making(&self, id: &str) -> bool {
        self.cached.is_making(id)
    }

    pub fn take_cached_events(&mut self) -> Vec<CachedEvent> {
        self.cached.take_events()
    }
}

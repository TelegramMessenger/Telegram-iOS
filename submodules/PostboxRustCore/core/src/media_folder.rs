use std::collections::{BTreeSet, HashMap};
use std::fs::{self, File};
use std::io;
use std::ops::Range;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use crate::media_access::{AccessTicket, MediaAccess};
use crate::media_cipher::{with_suffix, MediaEncryption, ReadFailure};
use crate::media_cleanup::{MediaFolders, CONFIGURED_MARKER, PURGE_JOURNAL};
use crate::media_content::replace_file;
use crate::media_file::{mark_used, FilePaths};
use crate::media_file_map::FileMap;
use crate::purge_journal::PurgeJournal;

const LARGEST_READ: i64 = 64 * 1024 * 1024;
pub(crate) const PARTIAL: &str = "_partial";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CacheKind {
    General,
    ShortLived,
}

impl CacheKind {
    const ALL: [Self; 2] = [Self::General, Self::ShortLived];

    fn folder(self) -> &'static str {
        match self {
            Self::General => "cache",
            Self::ShortLived => "short-cache",
        }
    }
}

#[derive(Debug, Clone, Copy)]
pub enum CachedContent<'a> {
    Bytes(&'a [u8]),
    File(&'a Path),
}

#[must_use]
#[derive(Debug, Default)]
pub struct Purge {
    generations: HashMap<String, u64>,
    scans_folders: bool,
}

impl Purge {
    pub fn ids(&self) -> impl Iterator<Item = &String> {
        self.generations.keys()
    }
}

pub struct MediaFolder {
    path: PathBuf,
    encryption: Arc<MediaEncryption>,
    access: MediaAccess,
    journal: PurgeJournal,
}

fn move_file(source: &Path, destination: &Path) -> io::Result<()> {
    if fs::symlink_metadata(destination).is_ok() {
        return Err(io::ErrorKind::AlreadyExists.into());
    }
    match fs::rename(source, destination) {
        Err(error) if error.kind() == io::ErrorKind::CrossesDevices => {
            copy_file(source, destination)?;
            fs::remove_file(source)
        }
        result => result,
    }
}

fn copy_file(source: &Path, destination: &Path) -> io::Result<()> {
    MediaEncryption::default().copy(source, destination)
}

fn move_link(source: &Path, destination: &Path) {
    let result = fs::hard_link(source, destination);
    if result.map_or_else(|error| error.kind() == io::ErrorKind::AlreadyExists, |()| true) {
        let _ = fs::remove_file(source);
    }
}

fn is_link_suffix(suffix: &str, owner: &str) -> bool {
    if owner.contains('.') {
        !suffix.is_empty() && suffix.len() <= 8 && suffix.bytes().all(|byte| byte.is_ascii_alphanumeric())
    } else {
        !suffix.is_empty() && !suffix.contains(char::is_whitespace)
    }
}

fn file_names(folder: &Path) -> impl Iterator<Item = String> {
    fs::read_dir(folder).into_iter().flatten().flatten().filter_map(|entry| entry.file_name().into_string().ok())
}

impl MediaFolder {
    pub fn open(path: &Path, encryption: MediaEncryption) -> Self {
        for folder in CacheKind::ALL.map(CacheKind::folder) {
            let _ = fs::create_dir_all(path.join(folder));
        }
        let marker = path.join(CONFIGURED_MARKER);
        let was_configured = fs::symlink_metadata(&marker).is_ok();
        if encryption.is_configured() && !was_configured {
            let _ = File::create_new(marker);
        }
        let is_locked = was_configured && !encryption.is_configured();
        let encryption = if is_locked { MediaEncryption::new(|| None, false) } else { encryption };
        let (access, journal) = (MediaAccess::default(), PurgeJournal::new(&path.join(PURGE_JOURNAL)));
        Self { path: path.to_owned(), encryption: Arc::new(encryption), access, journal }
    }

    pub fn record_key(&self, id: u32) -> io::Result<bool> {
        let marker = self.path.join(CONFIGURED_MARKER);
        let recorded = fs::read(&marker).ok().and_then(|bytes| bytes.try_into().ok()).map(u32::from_le_bytes);
        if recorded != Some(id) {
            replace_file(&marker, |file| io::Write::write_all(file, &id.to_le_bytes()))?;
        }
        Ok(recorded.is_some_and(|recorded| recorded != id))
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    pub fn cleanup_folders(&self) -> MediaFolders {
        let general = ["cache", "animation-cache"].map(|name| self.path.join(name)).to_vec();
        MediaFolders { media: self.path.clone(), general, short_lived: vec![self.path.join("short-cache")] }
    }

    pub fn encryption(&self) -> &Arc<MediaEncryption> {
        &self.encryption
    }

    pub fn files(&self, id: &str) -> FilePaths {
        let partial = self.path.join(format!("{id}{PARTIAL}"));
        FilePaths { complete: self.path.join(id), map: with_suffix(&partial, ".meta"), partial }
    }

    pub fn cached(&self, id: &str, variant: &str, kind: CacheKind) -> PathBuf {
        self.path.join(kind.folder()).join(format!("{id}:{variant}"))
    }

    pub(crate) fn cached_files(&self, id: &str, variant: &str, kind: CacheKind) -> (PathBuf, PathBuf) {
        (self.cached(&format!("{id}{PARTIAL}"), variant, kind), self.cached(id, variant, kind))
    }

    pub fn ticket(&self, id: &str) -> Option<AccessTicket> {
        self.access.ticket(id)
    }

    pub(crate) fn is_valid(&self, ticket: &AccessTicket) -> bool {
        self.access.is_valid(ticket)
    }

    pub fn is_suspended(&self, id: &str) -> bool {
        self.access.is_suspended(id)
    }

    pub fn suspend(&self, ids: &BTreeSet<String>) {
        self.access.suspend(ids);
    }

    pub fn resume(&self, id: &str) {
        self.access.resume(id);
    }

    pub fn track(&self, id: &str) {
        if self.access.track(id) {
            self.journal.add(&BTreeSet::from([id.to_owned()]));
        }
    }

    pub(crate) fn write<T>(
        &self,
        ticket: &AccessTicket,
        paths: &[&Path],
        write: impl FnOnce() -> io::Result<T>,
    ) -> io::Result<T> {
        self.access.write(ticket, paths, write).unwrap_or_else(|| Err(io::ErrorKind::PermissionDenied.into()))
    }

    pub(crate) fn write_all(&self, ids: &[String], write: &mut dyn FnMut()) -> bool {
        let Some((id, others)) = ids.split_first() else {
            write();
            return true;
        };
        let ticket = self.ticket(id);
        ticket.and_then(|ticket| self.access.write(&ticket, &[], || self.write_all(others, write))).unwrap_or(false)
    }

    pub fn store(&self, ticket: &AccessTicket, bytes: &[u8]) -> io::Result<()> {
        self.write(ticket, &[], || self.encryption.write(bytes, &self.files(ticket.id()).complete))
    }

    pub fn move_in(&self, ticket: &AccessTicket, source: &Path) -> io::Result<()> {
        let complete = self.files(ticket.id()).complete;
        self.write(ticket, &[], || match self.encryption.write_cipher() {
            Some(cipher) => {
                cipher.write(&mut File::open(source)?, &complete)?;
                fs::remove_file(source)
            }
            None => move_file(source, &complete),
        })
    }

    pub fn copy_in(&self, ticket: &AccessTicket, source: &Path) -> io::Result<()> {
        let complete = self.files(ticket.id()).complete;
        self.write(ticket, &[], || match self.encryption.write_cipher() {
            Some(cipher) => cipher.write(&mut File::open(source)?, &complete),
            None => copy_file(source, &complete),
        })
    }

    pub fn move_out(&self, ticket: &AccessTicket, destination: &Path) -> io::Result<()> {
        let complete = self.files(ticket.id()).complete;
        self.write(ticket, &[], || {
            if !self.encryption.is_protected(&complete) {
                return move_file(&complete, destination);
            }
            self.encryption.export(&complete, destination)?;
            fs::remove_file(&complete)
        })
    }

    pub fn move_to(&self, source: &AccessTicket, target: &AccessTicket) -> io::Result<()> {
        self.transfer(source, target, |source, target| {
            move_link(&source.partial, &target.partial);
            move_link(&source.complete, &target.complete);
        })
    }

    pub fn copy_to(&self, source: &AccessTicket, target: &AccessTicket) -> io::Result<()> {
        self.transfer(source, target, |source, target| {
            let _ = copy_file(&source.partial, &target.partial);
            let _ = copy_file(&source.complete, &target.complete);
        })
    }

    fn transfer(
        &self,
        source: &AccessTicket,
        target: &AccessTicket,
        transfer: impl FnOnce(FilePaths, FilePaths),
    ) -> io::Result<()> {
        if source.id() == target.id() {
            return Ok(());
        }
        self.write(source, &[], || {
            self.write(target, &[], || {
                transfer(self.files(source.id()), self.files(target.id()));
                Ok(())
            })
        })
    }

    pub fn store_cached(
        &self,
        ticket: &AccessTicket,
        variant: &str,
        kind: CacheKind,
        content: CachedContent,
    ) -> io::Result<PathBuf> {
        let path = self.cached(ticket.id(), variant, kind);
        self.write(ticket, &[&path], || self.write_cached(&path, content))?;
        Ok(path)
    }

    pub(crate) fn write_cached(&self, path: &Path, content: CachedContent) -> io::Result<()> {
        match (content, self.encryption.write_cipher()) {
            (CachedContent::Bytes(bytes), _) => self.encryption.write(bytes, path),
            (CachedContent::File(source), Some(cipher)) => {
                cipher.write(&mut File::open(source)?, path)?;
                fs::remove_file(source)
            }
            (CachedContent::File(source), None) => {
                let _ = fs::remove_file(path);
                move_file(source, path)
            }
        }
    }

    pub fn link(&self, ticket: &AccessTicket, extension: &str) -> io::Result<PathBuf> {
        let complete = self.files(ticket.id()).complete;
        mark_used(&complete);
        self.link_file(ticket, &complete, extension)
    }

    pub(crate) fn link_file(&self, ticket: &AccessTicket, complete: &Path, extension: &str) -> io::Result<PathBuf> {
        let path = with_suffix(complete, &format!(".{extension}"));
        self.write(ticket, &[&path], || match fs::hard_link(complete, &path) {
            Err(error) if error.kind() != io::ErrorKind::AlreadyExists => Err(error),
            _ => Ok(()),
        })?;
        Ok(path)
    }

    pub fn read(&self, id: &str, range: Range<i64>) -> Option<Vec<u8>> {
        let files = self.files(id);
        if range.end.saturating_sub(range.start) > LARGEST_READ {
            return None;
        }
        match self.encryption.open(&files.complete) {
            Ok(reader) => {
                mark_used(&files.complete);
                let clamp = |position: i64| (position.max(0) as u64).min(reader.size());
                let (start, end) = (clamp(range.start), clamp(range.end));
                (start < end).then(|| reader.read(start, end - start)).flatten()
            }
            Err(ReadFailure::Missing) => files.read_partial(&self.encryption, range),
            Err(ReadFailure::Unavailable) => None,
        }
    }

    pub fn is_stored(&self, id: &str, range: &Range<i64>) -> bool {
        let files = self.files(id);
        let has_part = || files.partial.exists() && FileMap::read(&files.map).is_some_and(|map| map.contains(range));
        files.complete.exists() || has_part()
    }

    pub fn begin_purge(&self, ids: &BTreeSet<String>, scans_folders: bool) -> Purge {
        let generations = self.access.invalidate(ids);
        self.journal.add(ids);
        Purge { generations, scans_folders }
    }

    pub fn begin_abandoned_purges(&self) -> Purge {
        self.begin_purge(&self.journal.abandoned(), true)
    }

    pub fn finish_purge(&self, purge: &Purge) -> BTreeSet<String> {
        self.access.wait_for_writers(&purge.generations);
        let mut purged = self.remove_files(purge, &mut HashMap::new());
        if purge.scans_folders && !purge.generations.is_empty() {
            purged = self.remove_files(purge, &mut self.leftovers(&purge.generations));
        }
        self.journal.remove(&purged, purge.scans_folders, |id| self.access.is_purged(id, purge.generations[id]));
        purged
    }

    fn remove_files(&self, purge: &Purge, leftovers: &mut HashMap<String, Vec<PathBuf>>) -> BTreeSet<String> {
        let mut purged = BTreeSet::new();
        for (id, generation) in &purge.generations {
            let leftovers = leftovers.remove(id).unwrap_or_default();
            let is_purged = self.access.purge(id, *generation, |recorded| {
                self.remove(id);
                for path in recorded.into_iter().chain(leftovers) {
                    let _ = fs::remove_file(path);
                }
            });
            if is_purged {
                purged.insert(id.clone());
            }
        }
        purged
    }

    pub(crate) fn remove(&self, id: &str) {
        let files = self.files(id);
        for path in [files.complete, files.partial, files.map] {
            let _ = fs::remove_file(path);
        }
    }

    fn leftovers(&self, ids: &HashMap<String, u64>) -> HashMap<String, Vec<PathBuf>> {
        let mut found: HashMap<String, Vec<PathBuf>> = HashMap::new();
        for name in file_names(&self.path) {
            let mut parts = name.match_indices('.').map(|(index, _)| (&name[..index], &name[index + 1..]));
            if let Some((owner, _)) =
                parts.find(|(owner, rest)| ids.contains_key(*owner) && is_link_suffix(rest, owner))
            {
                found.entry(owner.to_owned()).or_default().push(self.path.join(&name));
            }
        }
        for folder in CacheKind::ALL.map(|kind| self.path.join(kind.folder())) {
            for name in file_names(&folder) {
                let mut owners = name.match_indices(':').filter_map(|(index, _)| {
                    let owner = &name[..index];
                    [Some(owner), owner.strip_suffix(PARTIAL)]
                        .into_iter()
                        .flatten()
                        .find(|owner| ids.contains_key(*owner))
                });
                if let Some(owner) = owners.next() {
                    found.entry(owner.to_owned()).or_default().push(folder.join(&name));
                }
            }
        }
        found
    }

    pub fn stale_partials(&self, older_than: i64) -> BTreeSet<String> {
        let id = |name: String| {
            let id = name.strip_suffix(".meta").unwrap_or(&name).strip_suffix(PARTIAL)?;
            Some(id.to_owned()).filter(|id| !id.is_empty() && self.is_stale(id, older_than))
        };
        file_names(&self.path).filter_map(id).collect()
    }

    fn is_stale(&self, id: &str, older_than: i64) -> bool {
        let files = self.files(id);
        let is_old = |metadata: &fs::Metadata| metadata.is_file() && metadata.mtime() < older_than;
        let map = fs::symlink_metadata(files.map).ok();
        if map.as_ref().is_some_and(|map| !is_old(map)) {
            return false;
        }
        match fs::symlink_metadata(files.partial) {
            Ok(partial) => is_old(&partial) && partial.len() == 0 && partial.nlink() == 1,
            Err(error) => error.kind() == io::ErrorKind::NotFound && map.is_some(),
        }
    }

    pub(crate) fn remove_stale_partial(&self, id: &str, older_than: i64) -> bool {
        let is_stale = self.is_stale(id, older_than);
        if is_stale {
            let files = self.files(id);
            let _ = fs::remove_file(files.partial);
            let _ = fs::remove_file(files.map);
        }
        is_stale
    }
}

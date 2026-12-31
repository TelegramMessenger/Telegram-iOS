use std::collections::{BTreeMap, BTreeSet, HashSet};
use std::fs::{self, DirEntry, File, Metadata, ReadDir};
use std::io;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};

use crate::media_cipher::{with_suffix, FileCipher, FileFormat, MarkerKind};
use crate::media_content::is_scratch_name;
use crate::media_file_map::FileMap;
use crate::media_folder::{MediaFolder, PARTIAL};
use crate::media_sweep::{is_missing, system_clock, trusts_change_times, Moment, ScanPass, WATERMARK_SLACK};

pub const MIGRATED_MARKER: &str = ".encryption-migrated";

const COPY: &str = ".mbcopy";
const MAP: &str = ".meta";
const STALE_AGE: i64 = 7 * 24 * 60 * 60;
const QUIET_AGE: i64 = 60 * 60;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FileGroup {
    pub folder: PathBuf,
    pub names: Vec<String>,
    pub is_cached: bool,
    pub identity: (u64, u64),
    pub size: u64,
    pub modified: (i64, i64),
    pub changed: i64,
}

impl FileGroup {
    pub fn main_name(&self) -> &str {
        let is_main = |name: &&String| !name.ends_with(PARTIAL) && !name.contains('.');
        self.names.iter().find(is_main).unwrap_or(&self.names[0])
    }

    pub fn path(&self) -> PathBuf {
        self.folder.join(self.main_name())
    }

    pub fn ids(&self) -> BTreeSet<String> {
        let mut ids = BTreeSet::new();
        for name in &self.names {
            let id = if self.is_cached { name.split(':').next().unwrap_or(name) } else { name };
            let id = id.strip_suffix(PARTIAL).unwrap_or(id);
            ids.insert(id.to_owned());
            ids.extend(id.split_once('.').map(|(owner, _)| owner.to_owned()));
        }
        ids
    }

    fn is_partial(&self) -> bool {
        self.names.iter().all(|name| name.ends_with(PARTIAL))
    }

    fn is_unchanged(&self) -> bool {
        let is_same = |metadata: Metadata| {
            (metadata.dev(), metadata.ino()) == self.identity
                && metadata.nlink() == self.names.len() as u64
                && metadata.len() == self.size
                && (metadata.mtime(), metadata.mtime_nsec()) == self.modified
        };
        self.names.iter().all(|name| fs::symlink_metadata(self.folder.join(name)).is_ok_and(is_same))
    }

    fn remove(&self) {
        for name in &self.names {
            let path = self.folder.join(name);
            let _ = fs::remove_file(with_suffix(&path, MAP));
            let _ = fs::remove_file(path);
        }
    }

    fn replace(&self) -> io::Result<()> {
        let main = self.path();
        fs::rename(with_suffix(&main, COPY), &main)?;
        for path in self.names.iter().map(|name| self.folder.join(name)).filter(|path| *path != main) {
            let link = with_suffix(&path, COPY);
            let _ = fs::remove_file(&link);
            if fs::hard_link(&main, &link).and_then(|()| fs::rename(&link, &path)).is_err() {
                let _ = fs::remove_file(link);
                let _ = fs::remove_file(path);
            }
        }
        Ok(())
    }
}

pub struct GroupScan {
    folder: PathBuf,
    is_cached: bool,
    changed_since: i64,
    entries: Option<ReadDir>,
    linked: BTreeMap<(u64, u64), (u64, FileGroup)>,
    unchanged_links: HashSet<(u64, u64)>,
    pub unchanged: usize,
    pub is_complete: bool,
}

impl GroupScan {
    pub fn new(folder: &Path, is_cached: bool, changed_since: i64) -> Self {
        let entries = fs::read_dir(folder);
        Self {
            folder: folder.to_owned(),
            is_cached,
            changed_since,
            is_complete: entries.as_ref().err().is_none_or(is_missing),
            entries: entries.ok(),
            linked: BTreeMap::new(),
            unchanged_links: HashSet::new(),
            unchanged: 0,
        }
    }

    fn read(&mut self, entry: &DirEntry) -> io::Result<Option<FileGroup>> {
        let Ok(name) = entry.file_name().into_string() else { return Ok(None) };
        if name.starts_with('.') || name.ends_with(MAP) || is_scratch_name(&name) {
            return Ok(None);
        }
        let metadata = entry.metadata()?;
        if !metadata.is_file() {
            return Ok(None);
        }
        let identity = (metadata.dev(), metadata.ino());
        if metadata.ctime() < self.changed_since {
            if metadata.nlink() == 1 || self.unchanged_links.insert(identity) {
                self.unchanged += 1;
            }
            return Ok(None);
        }
        if let Some((links, group)) = self.linked.get_mut(&identity) {
            group.names.push(name);
            group.names.sort();
            let is_whole = group.names.len() as u64 >= *links;
            return Ok(is_whole.then(|| self.linked.remove(&identity)).flatten().map(|(_, group)| group));
        }
        let group = FileGroup {
            folder: self.folder.clone(),
            names: vec![name],
            is_cached: self.is_cached,
            identity,
            size: metadata.len(),
            modified: (metadata.mtime(), metadata.mtime_nsec()),
            changed: metadata.ctime(),
        };
        if metadata.nlink() == 1 {
            return Ok(Some(group));
        }
        self.linked.insert(identity, (metadata.nlink(), group));
        Ok(None)
    }
}

impl Iterator for GroupScan {
    type Item = FileGroup;

    fn next(&mut self) -> Option<FileGroup> {
        while let Some(entry) = self.entries.as_mut().and_then(Iterator::next) {
            match entry.and_then(|entry| self.read(&entry)) {
                Ok(None) => {}
                Ok(group) => return group,
                Err(error) => self.is_complete &= is_missing(&error),
            }
        }
        self.linked.pop_first().map(|(_, (_, group))| group)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Action {
    Replace,
    Remove,
}

pub struct FileChange {
    group: FileGroup,
    action: Action,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Applied {
    Done,
    InUse,
    Failed,
    Closed,
}

impl FileChange {
    pub fn group(&self) -> &FileGroup {
        &self.group
    }

    pub fn is_removal(&self) -> bool {
        self.action == Action::Remove
    }

    pub(crate) fn apply(&self) -> Applied {
        if !self.group.is_unchanged() {
            return Applied::InUse;
        }
        match self.action {
            Action::Remove => self.group.remove(),
            Action::Replace if self.group.replace().is_err() => return Applied::Failed,
            Action::Replace => {}
        }
        Applied::Done
    }
}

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
    pub unreadable_ids: BTreeSet<String>,
}

pub struct MigrationOptions<'a> {
    pub trusts_change_times: bool,
    pub watermark_slack: i64,
    pub clock: &'a dyn Fn() -> Moment,
}

type Apply<'a> = &'a mut dyn FnMut(&FileChange) -> Applied;

pub fn is_one_device(folders: &[&Path]) -> bool {
    let mut devices = BTreeSet::new();
    let mut add = |folder: &&Path| match fs::metadata(folder) {
        Ok(metadata) => {
            devices.insert(metadata.dev());
            true
        }
        Err(error) => is_missing(&error),
    };
    folders.iter().all(&mut add) && devices.len() <= 1
}

fn encrypt(group: &FileGroup, file: &mut File, cipher: &FileCipher) -> io::Result<()> {
    let path = group.path();
    let copy = with_suffix(&path, COPY);
    let _ = fs::remove_file(&copy);
    if group.is_partial() {
        let map = FileMap::read(&with_suffix(&path, MAP)).ok_or(io::ErrorKind::InvalidData)?;
        cipher.write_parts(file, &map, &copy)?;
    } else {
        cipher.write(file, &copy)?;
    }
    File::options().write(true).open(copy)?.set_modified(file.metadata()?.modified()?)
}

impl MediaFolder {
    fn migrated_folders(&self) -> [(PathBuf, bool); 3] {
        [(self.path().to_owned(), false), (self.path().join("cache"), true), (self.path().join("short-cache"), true)]
    }

    pub fn encrypt_old_files(&self, apply: Apply) -> Migrated {
        let folders = self.migrated_folders();
        let folders = folders.each_ref().map(|(folder, _)| folder.as_path());
        let trusts_change_times = is_one_device(&folders) && trusts_change_times(self.path());
        let clock = system_clock();
        let options = MigrationOptions { trusts_change_times, watermark_slack: WATERMARK_SLACK, clock: &clock };
        self.encrypt_old_files_with(&options, apply)
    }

    pub fn encrypt_old_files_with(&self, options: &MigrationOptions, apply: Apply) -> Migrated {
        let mut result = Migrated::default();
        let Some(cipher) = self.encryption().write_cipher() else { return result };
        let pass = ScanPass {
            cipher: &cipher,
            kind: MarkerKind::Migrated,
            marker: self.path().join(MIGRATED_MARKER),
            trusts_change_times: options.trusts_change_times,
            clock: options.clock,
            started: (options.clock)(),
        };
        let changed_since = pass.changed_since();
        let mut watermark = pass.second() - options.watermark_slack;
        let mut is_complete = true;
        for (folder, is_cached) in self.migrated_folders() {
            let mut scan = GroupScan::new(&folder, is_cached, changed_since);
            for group in &mut scan {
                let changed = group.changed;
                match self.encrypt_group(group, &cipher, pass.second(), apply, &mut result) {
                    None => return result,
                    Some(true) => {}
                    Some(false) => watermark = watermark.min(changed),
                }
            }
            result.unchanged += scan.unchanged;
            is_complete &= scan.is_complete;
        }
        if pass.finish(watermark, is_complete) {
            result.watermark_lag = Some(pass.second() - watermark);
        }
        result
    }

    fn encrypt_group(
        &self,
        group: FileGroup,
        cipher: &FileCipher,
        now: i64,
        apply: Apply,
        result: &mut Migrated,
    ) -> Option<bool> {
        let path = group.path();
        let Ok(mut file) = File::open(&path) else { return Some(false) };
        let (action, count) = match self.encryption().format(&file) {
            FileFormat::Encrypted(_) => {
                result.already_encrypted += 1;
                return Some(true);
            }
            FileFormat::Unavailable if group.is_cached => (Action::Remove, &mut result.unreadable),
            FileFormat::Unavailable => {
                result.unreadable += 1;
                result.unreadable_ids.extend(group.ids());
                return Some(false);
            }
            FileFormat::Plain if group.is_partial() && group.modified.0 < now - STALE_AGE => {
                (Action::Remove, &mut result.stale_partials)
            }
            FileFormat::Plain => {
                let is_quiet = group.names.len() == 1 && group.modified.0 < now - QUIET_AGE;
                if group.is_partial() && !(is_quiet && with_suffix(&path, MAP).exists()) {
                    result.deferred += 1;
                    return Some(false);
                }
                (Action::Replace, &mut result.encrypted)
            }
        };
        let is_ready = action == Action::Remove || encrypt(&group, &mut file, cipher).is_ok();
        let applied = if is_ready { apply(&FileChange { group, action }) } else { Applied::Failed };
        if action == Action::Replace {
            let _ = fs::remove_file(with_suffix(&path, COPY));
        }
        match applied {
            Applied::Done => *count += 1,
            Applied::InUse => result.deferred += 1,
            Applied::Failed => result.failed += 1,
            Applied::Closed => return None,
        }
        Some(applied == Applied::Done)
    }
}

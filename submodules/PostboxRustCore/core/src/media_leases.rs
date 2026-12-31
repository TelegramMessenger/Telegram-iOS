use std::collections::HashMap;
use std::fs::{self, DirBuilder, Permissions};
use std::io;
use std::os::unix::fs::{DirBuilderExt, MetadataExt, PermissionsExt};
use std::path::Path;
use std::sync::{Arc, Condvar, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};
use std::{process, thread};

use postbox_sqlite::process::{start_time, user_id};

use crate::media_contents::{random_name, MediaContents};

const PRIVATE_FOLDER: u32 = 0o700;
const LONGEST_NAME: usize = 200;
const SHORTENED_NAME: usize = 120;

#[derive(Clone, PartialEq, Eq, Hash)]
struct Source {
    device: u64,
    inode: u64,
    modified: (i64, i64),
    size: u64,
    file_name: String,
}

struct Item {
    folder: String,
    path: String,
    is_decrypted: bool,
    leases: usize,
    remove_at: Option<Instant>,
}

#[derive(Default)]
struct State {
    items: HashMap<Source, Item>,
    kept: Vec<(Instant, MediaLease)>,
    purges: u64,
    is_closed: bool,
}

struct Shared {
    grace: Duration,
    state: Mutex<State>,
    changed: Condvar,
}

pub struct MediaLeases {
    root: String,
    process_folder: String,
    shared: Arc<Shared>,
}

pub struct MediaLease {
    path: String,
    is_decrypted: bool,
    source: Source,
    shared: Arc<Shared>,
}

fn this_process() -> String {
    let id = process::id();
    format!("{id}-{}", start_time(id).unwrap_or(0))
}

fn is_running(process: &str) -> bool {
    let parts = process.split_once('-').and_then(|(id, start)| Some((id.parse().ok()?, start.parse().ok()?)));
    parts.is_some_and(|(id, start): (u32, i64)| id > 0 && start_time(id) == Some(start))
}

fn safe_file_name(name: &str) -> String {
    let name = name.trim_end_matches('/').rsplit('/').next().unwrap_or_default().replace(':', "_");
    let name = match name.trim() {
        "" | "." | ".." => String::from("file"),
        name => name.strip_prefix('.').map_or_else(|| name.to_owned(), |rest| format!("_{rest}")),
    };
    if name.len() <= LONGEST_NAME {
        return name;
    }
    let (base, extension) = name.rsplit_once('.').unwrap_or((&name, ""));
    let base: String = base.chars().take(SHORTENED_NAME).collect();
    if extension.is_empty() {
        base
    } else {
        format!("{base}.{extension}")
    }
}

fn private_folder(path: &str) -> io::Result<()> {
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

fn remove_folders(items: impl IntoIterator<Item = Item>) {
    for item in items {
        let _ = fs::remove_dir_all(item.folder);
    }
}

impl State {
    fn lease(&mut self, source: &Source, shared: &Arc<Shared>) -> Option<MediaLease> {
        let item = self.items.get_mut(source).filter(|item| Path::new(&item.path).exists())?;
        item.leases += 1;
        item.remove_at = None;
        let (path, is_decrypted) = (item.path.clone(), item.is_decrypted);
        Some(MediaLease { path, is_decrypted, source: source.clone(), shared: shared.clone() })
    }

    fn next_due(&self) -> Option<Instant> {
        let removals = self.items.values().filter_map(|item| item.remove_at);
        removals.chain(self.kept.iter().map(|(due, _)| *due)).min()
    }
}

impl Shared {
    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn release(&self, lease: &MediaLease) {
        let mut state = self.state();
        let is_closed = state.is_closed;
        let Some(item) = state.items.get_mut(&lease.source).filter(|item| item.path == lease.path && !is_closed) else {
            return;
        };
        item.leases -= 1;
        if item.leases > 0 {
            return;
        }
        if !self.grace.is_zero() {
            item.remove_at = Some(Instant::now() + self.grace);
            self.changed.notify_one();
            return;
        }
        let removed = state.items.remove(&lease.source);
        drop(state);
        remove_folders(removed);
    }

    fn remove_when_due(&self) {
        let mut state = self.state();
        while !state.is_closed {
            let time = Instant::now();
            state = match state.next_due() {
                None => self.changed.wait(state).unwrap_or_else(PoisonError::into_inner),
                Some(due) if due > time => {
                    self.changed.wait_timeout(state, due - time).unwrap_or_else(PoisonError::into_inner).0
                }
                Some(_) => {
                    let is_due = |_: &Source, item: &mut Item| item.remove_at.is_some_and(|due| due <= time);
                    let removed: Vec<_> = state.items.extract_if(is_due).map(|(_, item)| item).collect();
                    let released: Vec<_> = state.kept.extract_if(.., |(due, _)| *due <= time).collect();
                    drop(state);
                    remove_folders(removed);
                    drop(released);
                    self.state()
                }
            };
        }
    }
}

impl MediaLeases {
    pub fn new(root: String, grace: Duration) -> Self {
        let shared = Arc::new(Shared { grace, state: Mutex::default(), changed: Condvar::new() });
        let removing = shared.clone();
        thread::spawn(move || removing.remove_when_due());
        Self { process_folder: format!("{root}/{}", this_process()), root, shared }
    }

    pub fn process_folder(&self) -> &str {
        &self.process_folder
    }

    pub fn active_paths(&self) -> Vec<String> {
        self.shared.state().items.values().map(|item| item.path.clone()).collect()
    }

    pub fn lease(&self, contents: &MediaContents, path: &str, file_name: &str) -> Option<MediaLease> {
        let metadata = fs::metadata(path).ok().filter(fs::Metadata::is_file)?;
        let source = Source {
            device: metadata.dev(),
            inode: metadata.ino(),
            modified: (metadata.mtime(), metadata.mtime_nsec()),
            size: metadata.len(),
            file_name: safe_file_name(file_name),
        };
        let purges = {
            let mut state = self.shared.state();
            if let Some(lease) = state.lease(&source, &self.shared) {
                return Some(lease);
            }
            state.purges
        };
        let item = self.copy(contents, path, &source.file_name)?;
        let mut state = self.shared.state();
        let is_purged = state.purges != purges;
        let existing = if is_purged { None } else { state.lease(&source, &self.shared) };
        if is_purged || existing.is_some() {
            drop(state);
            remove_folders([item]);
            return existing;
        }
        state.items.insert(source.clone(), item);
        state.lease(&source, &self.shared)
    }

    fn copy(&self, contents: &MediaContents, path: &str, file_name: &str) -> Option<Item> {
        let reader = contents.reader(path)?;
        let is_decrypted = reader.is_encrypted();
        [&self.root, &self.process_folder].into_iter().try_for_each(|folder| private_folder(folder)).ok()?;
        let folder = format!("{}/{}", self.process_folder, random_name().ok()?);
        DirBuilder::new().mode(PRIVATE_FOLDER).create(&folder).ok()?;
        let path = format!("{folder}/{file_name}");
        let copied = if is_decrypted { reader.export(&path) } else { reader.copy_plain_file(&path) };
        let item = Item { folder, path, is_decrypted, leases: 0, remove_at: None };
        if copied.is_err() {
            remove_folders([item]);
            return None;
        }
        Some(item)
    }

    pub fn keep(&self, lease: MediaLease, time: Duration) {
        self.shared.state().kept.push((Instant::now() + time, lease));
        self.shared.changed.notify_one();
    }

    pub fn purge(&self, paths: &[&str]) {
        let files: Vec<_> =
            paths.iter().filter_map(|path| fs::metadata(path).ok()).map(|file| (file.dev(), file.ino())).collect();
        let is_purged = |source: &Source, _: &mut Item| files.contains(&(source.device, source.inode));
        let removed: Vec<_> = self.shared.state().items.extract_if(is_purged).map(|(_, item)| item).collect();
        remove_folders(removed);
    }

    pub fn purge_all(&self) {
        let (items, kept) = {
            let mut state = self.shared.state();
            state.purges += 1;
            (std::mem::take(&mut state.items), std::mem::take(&mut state.kept))
        };
        drop(kept);
        remove_folders(items.into_values());
        let _ = fs::remove_dir_all(&self.process_folder);
    }

    pub fn remove_abandoned(&self) -> usize {
        let Ok(entries) = fs::read_dir(&self.root) else { return 0 };
        let is_abandoned = |entry: &fs::DirEntry| {
            let is_own = entry.path() == Path::new(&self.process_folder);
            !is_own && !entry.file_name().to_str().is_some_and(is_running)
        };
        let remove = |entry: fs::DirEntry| match entry.file_type().is_ok_and(|kind| kind.is_dir()) {
            true => fs::remove_dir_all(entry.path()).is_ok(),
            false => fs::remove_file(entry.path()).is_ok(),
        };
        entries.flatten().filter(is_abandoned).map(remove).filter(|is_removed| *is_removed).count()
    }
}

impl Drop for MediaLeases {
    fn drop(&mut self) {
        let mut state = self.shared.state();
        state.is_closed = true;
        let kept = std::mem::take(&mut state.kept);
        self.shared.changed.notify_one();
        drop(state);
        drop(kept);
    }
}

impl MediaLease {
    pub fn path(&self) -> &str {
        &self.path
    }

    pub fn is_decrypted(&self) -> bool {
        self.is_decrypted
    }
}

impl Drop for MediaLease {
    fn drop(&mut self) {
        self.shared.release(self);
    }
}

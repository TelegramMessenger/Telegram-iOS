use std::collections::HashMap;
use std::ffi::OsStr;
use std::fs::{self, DirBuilder, Permissions};
use std::io;
use std::os::unix::fs::{DirBuilderExt, MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError, Weak};
use std::time::{Duration, Instant};

use postbox_sqlite::system::{process_start, user_id};

use crate::media_cipher::MediaEncryption;
use crate::media_content::random_name;

const LONGEST_NAME: usize = 200;
const SHORTENED_NAME: usize = 120;

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
struct LeaseKey {
    device: u64,
    file: u64,
    changed: (i64, i64),
    size: u64,
    name: String,
}

struct Item {
    folder: PathBuf,
    is_decrypted: bool,
    users: usize,
    unused_since: Option<Instant>,
}

#[derive(Default)]
struct State {
    items: HashMap<LeaseKey, Item>,
    purges: u64,
}

struct Shared {
    root: PathBuf,
    folder: PathBuf,
    grace: Duration,
    state: Mutex<State>,
}

impl Shared {
    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

pub struct Lease {
    pub path: PathBuf,
    pub is_decrypted: bool,
    key: LeaseKey,
    owner: Weak<Shared>,
}

impl Drop for Lease {
    fn drop(&mut self) {
        let Some(owner) = self.owner.upgrade() else { return };
        let mut state = owner.state();
        let Some(item) = state.items.get_mut(&self.key).filter(|item| self.path.starts_with(&item.folder)) else {
            return;
        };
        item.users -= 1;
        if item.users > 0 {
            return;
        }
        item.unused_since = Some(Instant::now());
        if owner.grace.is_zero() {
            let item = state.items.remove(&self.key);
            drop(state);
            remove_folders(item);
        }
    }
}

fn remove_folders(items: impl IntoIterator<Item = Item>) {
    for item in items {
        let _ = fs::remove_dir_all(item.folder);
    }
}

fn create_private_folder(path: &Path) -> io::Result<()> {
    DirBuilder::new().mode(0o700).create(path)
}

fn ensure_private_folder(path: &Path) -> io::Result<()> {
    let Ok(metadata) = fs::symlink_metadata(path) else {
        return match create_private_folder(path) {
            Err(error) if error.kind() != io::ErrorKind::AlreadyExists => Err(error),
            _ => Ok(()),
        };
    };
    if !metadata.is_dir() || metadata.uid() != user_id() {
        return Err(io::ErrorKind::PermissionDenied.into());
    }
    fs::set_permissions(path, Permissions::from_mode(0o700))
}

fn safe_name(name: &str) -> String {
    let name = name.trim_end_matches('/').rsplit('/').next().unwrap_or_default().replace(':', "_");
    let name = match name.trim() {
        "" | "." | ".." => "file",
        name => name,
    };
    let name = name.strip_prefix('.').map_or_else(|| name.to_owned(), |rest| format!("_{rest}"));
    if name.len() <= LONGEST_NAME {
        return name;
    }
    let part = |part: Option<&OsStr>| part.and_then(OsStr::to_str).unwrap_or_default().to_owned();
    let (base, extension) = (part(Path::new(&name).file_stem()), part(Path::new(&name).extension()));
    let base: String = base.chars().take(SHORTENED_NAME).collect();
    if extension.is_empty() {
        base
    } else {
        format!("{base}.{extension}")
    }
}

pub struct PlaintextLeases(Arc<Shared>);

impl PlaintextLeases {
    pub fn new(root: &Path, grace: Duration) -> Self {
        let process = std::process::id();
        let started = i32::try_from(process).ok().and_then(process_start).unwrap_or(0);
        let folder = root.join(format!("{process}-{started}"));
        Self(Arc::new(Shared { root: root.to_owned(), folder, grace, state: Mutex::default() }))
    }

    pub fn folder(&self) -> &Path {
        &self.0.folder
    }

    pub fn paths(&self) -> Vec<PathBuf> {
        self.0.state().items.iter().map(|(key, item)| item.folder.join(&key.name)).collect()
    }

    pub fn lease(&self, encryption: &MediaEncryption, source: &Path, name: &str) -> io::Result<Lease> {
        let metadata = fs::metadata(source)?;
        if !metadata.is_file() {
            return Err(io::ErrorKind::InvalidInput.into());
        }
        let key = LeaseKey {
            device: metadata.dev(),
            file: metadata.ino(),
            changed: (metadata.mtime(), metadata.mtime_nsec()),
            size: metadata.len(),
            name: safe_name(name),
        };
        let mut state = self.0.state();
        if let Some(lease) = self.share(&mut state, &key) {
            return Ok(lease);
        }
        let purges = state.purges;
        drop(state);
        let mut item = self.copy(encryption, source, &key.name)?;
        let mut state = self.0.state();
        if state.purges != purges {
            drop(state);
            remove_folders([item]);
            return Err(io::ErrorKind::Interrupted.into());
        }
        if let Some(lease) = self.share(&mut state, &key) {
            drop(state);
            remove_folders([item]);
            return Ok(lease);
        }
        item.users = 1;
        let lease = self.new_lease(&key, &item);
        let previous = state.items.insert(key, item);
        drop(state);
        remove_folders(previous);
        Ok(lease)
    }

    fn share(&self, state: &mut State, key: &LeaseKey) -> Option<Lease> {
        let item = state.items.get_mut(key).filter(|item| item.folder.join(&key.name).exists())?;
        item.users += 1;
        item.unused_since = None;
        Some(self.new_lease(key, item))
    }

    fn new_lease(&self, key: &LeaseKey, item: &Item) -> Lease {
        let path = item.folder.join(&key.name);
        Lease { path, is_decrypted: item.is_decrypted, key: key.clone(), owner: Arc::downgrade(&self.0) }
    }

    fn copy(&self, encryption: &MediaEncryption, source: &Path, name: &str) -> io::Result<Item> {
        let reader = encryption.open(source)?;
        ensure_private_folder(&self.0.root)?;
        ensure_private_folder(&self.0.folder)?;
        let folder = self.0.folder.join(random_name());
        create_private_folder(&folder)?;
        let path = folder.join(name);
        let is_decrypted = reader.is_encrypted();
        let copied = if is_decrypted { reader.export(&path) } else { reader.copy_plain(&path) };
        let item = Item { folder, is_decrypted, users: 0, unused_since: None };
        match copied.and_then(|()| fs::set_permissions(&path, Permissions::from_mode(0o600))) {
            Ok(()) => Ok(item),
            Err(error) => {
                remove_folders([item]);
                Err(error)
            }
        }
    }

    pub fn remove_unused(&self, now: Instant) -> Option<Instant> {
        let grace = self.0.grace;
        let mut state = self.0.state();
        let is_over = |item: &Item| item.unused_since.is_some_and(|since| since + grace <= now);
        let unused: Vec<_> = state.items.extract_if(|_, item| is_over(item)).map(|(_, item)| item).collect();
        let next = state.items.values().filter_map(|item| item.unused_since).min();
        drop(state);
        remove_folders(unused);
        next.map(|since| since + grace)
    }

    pub fn purge(&self, sources: &[&Path]) {
        let files: Vec<_> = sources.iter().filter_map(|path| fs::metadata(path).ok()).collect();
        let is_source = |key: &LeaseKey| files.iter().any(|file| (file.dev(), file.ino()) == (key.device, key.file));
        let removed: Vec<_> = self.0.state().items.extract_if(|key, _| is_source(key)).map(|(_, item)| item).collect();
        remove_folders(removed);
    }

    pub fn purge_all(&self) {
        let mut state = self.0.state();
        state.purges += 1;
        let items = std::mem::take(&mut state.items);
        drop(state);
        remove_folders(items.into_values());
        let _ = fs::remove_dir_all(&self.0.folder);
    }

    pub fn remove_abandoned(&self) -> usize {
        let is_alive = |name: &str| {
            let (process, started) = name.split_once('-')?;
            let process: i32 = process.parse().ok().filter(|process| *process > 0)?;
            (process_start(process)? == started.parse().ok()?).then_some(())
        };
        let mut count = 0;
        for entry in fs::read_dir(&self.0.root).into_iter().flatten().flatten() {
            let path = entry.path();
            if path != self.0.folder && entry.file_name().to_str().and_then(is_alive).is_none() {
                let removed = if path.is_dir() { fs::remove_dir_all(&path) } else { fs::remove_file(&path) };
                count += usize::from(removed.is_ok());
            }
        }
        count
    }
}

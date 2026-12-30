use std::collections::hash_map::Entry;
use std::collections::{HashMap, HashSet};
use std::ffi::OsStr;
use std::fs::{self, FileTimes};
use std::io::ErrorKind;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex, MutexGuard, PoisonError};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use crate::files::{open_for_times, original_name, FileInfo};
use crate::media_files::CONFIGURED_MARKER_NAME;
use crate::media_index::ResourceId;

pub const NO_LIMIT: i32 = i32::MAX;
pub(crate) const PURGE_JOURNAL_NAME: &str = ".purge-journal";
const KEPT_NAMES: [&str; 2] = [CONFIGURED_MARKER_NAME, PURGE_JOURNAL_NAME];
const TOUCH_INTERVAL: Duration = Duration::from_secs(10);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Limits {
    pub cache_age: i32,
    pub short_lived_age: i32,
    pub gigabytes: i32,
}

pub struct Folders {
    pub caches: Vec<PathBuf>,
    pub short_lived: Vec<PathBuf>,
    pub resources: PathBuf,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Cleaned {
    pub short_lived: usize,
    pub caches: usize,
    pub over_limit: usize,
    pub resource_ids: Vec<ResourceId>,
    pub cached_paths: Vec<PathBuf>,
    pub is_cancelled: bool,
}

pub trait CleanupObserver: Send {
    fn started(&mut self) {}
    fn finished(&mut self, cleaned: Cleaned);
}

pub struct FoundFile {
    pub modified: i32,
    pub size: u64,
    pub paths: Vec<PathBuf>,
}

#[derive(Default)]
pub struct FoundFiles {
    files: Vec<FoundFile>,
    linked: HashMap<(u64, u64), usize>,
}

pub struct Scan<'a> {
    pub older_than: i32,
    pub is_recursive: bool,
    pub is_cancelled: &'a dyn Fn() -> bool,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Scanned {
    pub size: u64,
    pub removed: Vec<PathBuf>,
}

pub fn clamped_time(seconds: i64) -> i32 {
    seconds.clamp(0, i64::from(i32::MAX) - 1) as i32
}

pub fn resource_id(file_name: &[u8]) -> &[u8] {
    let suffixes: [&[u8]; 2] = [b"_partial.meta", b"_partial"];
    suffixes.iter().find_map(|suffix| file_name.strip_suffix(*suffix)).unwrap_or(file_name)
}

pub(crate) fn remove_file(path: &Path) -> bool {
    fs::remove_file(path).map_or_else(|error| error.kind() == ErrorKind::NotFound, |()| true)
}

impl FoundFiles {
    fn add(&mut self, path: PathBuf, info: &FileInfo, is_symlink: bool) -> u64 {
        let modified = clamped_time(info.modified.0);
        let size = if is_symlink { 0 } else { info.size };
        let next = self.files.len();
        if info.links > 1 {
            match self.linked.entry(info.identity()) {
                Entry::Occupied(known) => {
                    self.files[*known.get()].paths.push(path);
                    return 0;
                }
                Entry::Vacant(place) if !is_symlink => {
                    place.insert(next);
                }
                Entry::Vacant(_) => {}
            }
        }
        self.files.push(FoundFile { modified, size, paths: vec![path] });
        size
    }

    pub fn oldest_first(mut self) -> Vec<FoundFile> {
        self.files.sort_by_key(|file| file.modified);
        self.files
    }

    pub fn scan(&mut self, folder: &Path, scan: &Scan) -> Scanned {
        let mut scanned = Scanned::default();
        let mut subfolders = Vec::new();
        for entry in fs::read_dir(folder).into_iter().flatten().flatten() {
            if (scan.is_cancelled)() {
                return scanned;
            }
            let mut path = folder.as_os_str().to_owned();
            path.extend([OsStr::new("/"), &entry.file_name()]);
            let path = PathBuf::from(path);
            if KEPT_NAMES.iter().any(|name| entry.file_name() == *name) {
                continue;
            }
            let is_symlink = entry.file_type().is_ok_and(|kind| kind.is_symlink());
            let Ok(info) = FileInfo::following(&path) else { continue };
            if info.is_folder {
                if scan.is_recursive && !is_symlink {
                    subfolders.push(path);
                }
            } else if info.modified.0 < i64::from(scan.older_than) {
                if remove_file(&path) {
                    scanned.removed.push(path);
                }
            } else {
                scanned.size += self.add(path, &info, is_symlink);
            }
        }
        for subfolder in subfolders {
            if (scan.is_cancelled)() {
                break;
            }
            let inner = self.scan(&subfolder, scan);
            scanned.size += inner.size;
            scanned.removed.extend(inner.removed);
        }
        scanned
    }
}

fn now() -> i32 {
    clamped_time(SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |time| time.as_secs() as i64))
}

pub fn clean(folders: &Folders, limits: Limits, is_cancelled: &dyn Fn() -> bool) -> Cleaned {
    let mut cleaned = Cleaned::default();
    let mut found = FoundFiles::default();
    let mut size = 0;
    let time = now();
    let has_size_limit = limits.gigabytes != NO_LIMIT;
    let mut remove_older = |paths: &[PathBuf], older_than, is_recursive| -> Vec<PathBuf> {
        let scan = Scan { older_than, is_recursive, is_cancelled };
        let scans = paths.iter().map(|path| found.scan(path, &scan));
        scans
            .flat_map(|scanned| {
                size += scanned.size;
                scanned.removed
            })
            .collect()
    };
    let short_lived_age = if has_size_limit { limits.short_lived_age } else { NO_LIMIT };
    cleaned.cached_paths = remove_older(&folders.short_lived, time - short_lived_age, true);
    cleaned.short_lived = cleaned.cached_paths.len();
    if limits.cache_age != NO_LIMIT || has_size_limit {
        let removed = remove_older(&folders.caches, time - limits.cache_age, true);
        cleaned.caches = removed.len();
        cleaned.cached_paths.extend(removed);
    }
    if has_size_limit {
        remove_older(std::slice::from_ref(&folders.resources), 0, false);
        remove_over_limit(&mut cleaned, found, folders, size, (limits.gigabytes as u64) << 30, is_cancelled);
    }
    cleaned.is_cancelled = is_cancelled();
    cleaned
}

fn remove_over_limit(
    cleaned: &mut Cleaned,
    found: FoundFiles,
    folders: &Folders,
    mut size: u64,
    limit: u64,
    is_cancelled: &dyn Fn() -> bool,
) {
    let mut resource_ids = HashSet::new();
    for file in found.oldest_first() {
        if size <= limit || is_cancelled() {
            break;
        }
        size = size.saturating_sub(file.size);
        for path in file.paths.into_iter().filter(|path| remove_file(path)) {
            cleaned.over_limit += 1;
            if path.parent() != Some(&folders.resources) {
                cleaned.cached_paths.push(path);
                continue;
            }
            let Some(name) = path.file_name().and_then(|name| original_name(name.to_owned())) else { continue };
            let id = resource_id(name.as_bytes()).to_vec();
            if !name.ends_with("_partial.meta") && resource_ids.insert(id.clone()) {
                cleaned.resource_ids.push(id);
            }
        }
    }
}

#[derive(Default)]
struct State {
    limits: Option<Limits>,
    scan: Option<(Instant, Limits, Arc<AtomicBool>)>,
    current: Arc<AtomicBool>,
    touched: HashSet<PathBuf>,
    touch_at: Option<Instant>,
    is_closed: bool,
}

#[derive(Default)]
struct Shared {
    state: Mutex<State>,
    changed: Condvar,
}

impl Shared {
    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

pub struct MediaCleanup {
    shared: Arc<Shared>,
    delay: Duration,
}

enum Step {
    Touch(HashSet<PathBuf>),
    Clean(Limits, Arc<AtomicBool>),
}

fn next_step(shared: &Shared) -> Option<Step> {
    let mut state = shared.state();
    loop {
        if state.is_closed {
            return None;
        }
        let time = Instant::now();
        if state.touch_at.is_some_and(|due| due <= time) {
            state.touch_at = None;
            return Some(Step::Touch(std::mem::take(&mut state.touched)));
        }
        let scan_at = state.scan.as_ref().map(|(due, ..)| *due);
        if scan_at.is_some_and(|due| due <= time) {
            return state.scan.take().map(|(_, limits, cancelled)| Step::Clean(limits, cancelled));
        }
        let due = scan_at.into_iter().chain(state.touch_at).min();
        state = match due {
            Some(due) => {
                let waited = shared.changed.wait_timeout(state, due - time);
                waited.unwrap_or_else(PoisonError::into_inner).0
            }
            None => shared.changed.wait(state).unwrap_or_else(PoisonError::into_inner),
        };
    }
}

fn touch(path: &Path) {
    let time = SystemTime::now();
    let times = FileTimes::new().set_accessed(time).set_modified(time);
    let _ = open_for_times(path).and_then(|file| file.set_times(times));
}

impl MediaCleanup {
    pub fn new(folders: Folders, delay: Duration, mut observer: impl CleanupObserver + 'static) -> Self {
        let shared = Arc::<Shared>::default();
        let state = shared.clone();
        thread::spawn(move || {
            while let Some(step) = next_step(&state) {
                match step {
                    Step::Touch(paths) => paths.iter().for_each(|path| touch(path)),
                    Step::Clean(limits, cancelled) => {
                        observer.started();
                        observer.finished(clean(&folders, limits, &|| cancelled.load(Ordering::Relaxed)));
                    }
                }
            }
        });
        Self { shared, delay }
    }

    pub fn set_limits(&self, limits: Limits) {
        let mut state = self.shared.state();
        if state.limits.replace(limits) == Some(limits) {
            return;
        }
        state.current.store(true, Ordering::Relaxed);
        state.current = Arc::default();
        let has_limits = limits.cache_age != NO_LIMIT || limits.gigabytes != NO_LIMIT;
        state.scan = has_limits.then(|| (Instant::now() + self.delay, limits, state.current.clone()));
        self.shared.changed.notify_one();
    }

    pub fn touch(&self, paths: impl IntoIterator<Item = PathBuf>) {
        let mut state = self.shared.state();
        state.touched.extend(paths);
        if state.touch_at.is_none() && !state.touched.is_empty() {
            state.touch_at = Some(Instant::now() + TOUCH_INTERVAL);
            self.shared.changed.notify_one();
        }
    }
}

impl Drop for MediaCleanup {
    fn drop(&mut self) {
        let mut state = self.shared.state();
        state.current.store(true, Ordering::Relaxed);
        state.is_closed = true;
        self.shared.changed.notify_one();
    }
}

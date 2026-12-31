use std::collections::HashMap;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};

pub const CONFIGURED_MARKER: &str = ".encryption-configured";
pub const PURGE_JOURNAL: &str = ".purge-journal";
pub const FOREVER: i32 = i32::MAX;

pub struct File {
    pub paths: Vec<PathBuf>,
    pub size: u64,
    timestamp: i32,
}

#[derive(Default)]
pub struct FileList {
    files: Vec<File>,
    linked: HashMap<(u64, u64), usize>,
}

impl FileList {
    pub fn add(&mut self, path: PathBuf, size: u64, timestamp: i32) {
        self.files.push(File { paths: vec![path], size, timestamp });
    }

    pub fn oldest_first(mut self) -> impl Iterator<Item = File> {
        self.files.sort_by_key(|file| file.timestamp);
        self.files.into_iter()
    }
}

#[derive(Debug, Default)]
pub struct ScanResult {
    pub total_size: u64,
    pub removed: Vec<PathBuf>,
}

pub fn scan_timestamp(seconds: i64) -> i32 {
    seconds.clamp(0, i64::from(i32::MAX) - 1) as i32
}

pub fn scan(
    folder: &Path,
    older_than: i32,
    enters_folders: bool,
    files: &mut FileList,
    result: &mut ScanResult,
    is_cancelled: &dyn Fn() -> bool,
) {
    let mut folders = Vec::new();
    for entry in fs::read_dir(folder).into_iter().flatten().flatten() {
        if is_cancelled() {
            return;
        }
        if [CONFIGURED_MARKER, PURGE_JOURNAL].iter().any(|name| entry.file_name() == *name) {
            continue;
        }
        let path = entry.path();
        let is_link = entry.file_type().is_ok_and(|kind| kind.is_symlink());
        let Ok(metadata) = fs::metadata(&path) else { continue };
        if metadata.is_dir() {
            if enters_folders && !is_link {
                folders.push(path);
            }
            continue;
        }
        if metadata.mtime() < older_than.into() {
            let _ = fs::remove_file(&path);
            result.removed.push(path);
            continue;
        }
        let identity = (metadata.nlink() > 1).then(|| (metadata.dev(), metadata.ino()));
        if let Some(index) = identity.and_then(|identity| files.linked.get(&identity)) {
            files.files[*index].paths.push(path);
            continue;
        }
        let size = if is_link { 0 } else { metadata.len() };
        if let Some(identity) = identity.filter(|_| !is_link) {
            files.linked.insert(identity, files.files.len());
        }
        files.add(path, size, scan_timestamp(metadata.mtime()));
        result.total_size += size;
    }
    for folder in folders {
        scan(&folder, older_than, enters_folders, files, result, is_cancelled);
    }
}

pub struct MediaFolders {
    pub media: PathBuf,
    pub general: Vec<PathBuf>,
    pub short_lived: Vec<PathBuf>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Limits {
    pub general_seconds: i32,
    pub short_lived_seconds: i32,
    pub gigabytes: i32,
}

#[derive(Debug, Default)]
pub struct Removed {
    pub resources: Vec<String>,
    pub cached: Vec<PathBuf>,
}

pub fn resource_id(file_name: &str) -> &str {
    file_name.strip_suffix("_partial.meta").or_else(|| file_name.strip_suffix("_partial")).unwrap_or(file_name)
}

pub fn clean(folders: &MediaFolders, limits: Limits, now: i64, is_cancelled: &dyn Fn() -> bool) -> Removed {
    let now = scan_timestamp(now);
    let has_size_limit = limits.gigabytes != FOREVER;
    let (mut files, mut result, mut removed) = (FileList::default(), ScanResult::default(), Removed::default());
    if has_size_limit {
        for folder in &folders.short_lived {
            scan(folder, now - limits.short_lived_seconds, true, &mut files, &mut result, is_cancelled);
        }
    }
    if has_size_limit || limits.general_seconds != FOREVER {
        for folder in &folders.general {
            scan(folder, now - limits.general_seconds, true, &mut files, &mut result, is_cancelled);
        }
    }
    removed.cached.append(&mut result.removed);
    if has_size_limit {
        scan(&folders.media, 0, false, &mut files, &mut result, is_cancelled);
    }
    let limit = limits.gigabytes as u64 * 1024 * 1024 * 1024;
    let mut remaining = result.total_size;
    for file in files.oldest_first() {
        if remaining <= limit || is_cancelled() {
            break;
        }
        remaining -= file.size;
        for path in file.paths {
            let _ = fs::remove_file(&path);
            match path.file_name().and_then(|name| name.to_str()).filter(|_| path.parent() == Some(&folders.media)) {
                Some(name) if name.ends_with("_partial.meta") => {}
                Some(name) => removed.resources.push(resource_id(name).to_owned()),
                None => removed.cached.push(path),
            }
        }
    }
    removed.resources.sort_unstable();
    removed.resources.dedup();
    removed
}

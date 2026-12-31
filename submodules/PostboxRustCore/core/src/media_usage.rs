use std::collections::BTreeSet;
use std::fs::{self, Metadata, ReadDir};
use std::os::unix::fs::MetadataExt;
use std::path::Path;

use postbox_sqlite as sqlite;

use crate::media_cleanup::{resource_id, CONFIGURED_MARKER};
use crate::media_content::is_scratch_name;
use crate::media_folder::MediaFolder;
use crate::storage_box::{ItemHash, StorageBox};

const NAMES_AT_ONCE: usize = 32_000;
const ITEMS_AT_ONCE: i64 = 1000;
const BLOCK_SIZE: u64 = 512;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResourceFile {
    pub id: Option<String>,
    pub name: String,
    pub size: i64,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct OtherFiles {
    pub size: i64,
    pub cached_size: i64,
    pub paths: Vec<String>,
}

fn is_internal(name: &str) -> bool {
    name == CONFIGURED_MARKER || is_scratch_name(name)
}

fn visit(folder: &Path, prefix: &str, enters_folders: bool, visitor: &mut dyn FnMut(&str, String, &Metadata)) {
    for entry in fs::read_dir(folder).into_iter().flatten().flatten() {
        let Ok(name) = entry.file_name().into_string() else { continue };
        let Ok(metadata) = entry.metadata() else { continue };
        if name.starts_with('.') {
            continue;
        }
        let path = format!("{prefix}{name}");
        if metadata.is_file() && metadata.len() > 0 {
            visitor(&name, path, &metadata);
        } else if metadata.is_dir() && enters_folders {
            visit(&entry.path(), &format!("{path}/"), true, visitor);
        }
    }
}

impl MediaFolder {
    pub fn resource_size(&self, id: &str) -> Option<i64> {
        let files = self.files(id);
        let size = |metadata: Metadata| if metadata.is_symlink() { 0 } else { metadata.len() };
        let allocated = |metadata: Metadata| if metadata.is_symlink() { 0 } else { metadata.blocks() * BLOCK_SIZE };
        let complete = fs::symlink_metadata(files.complete).map(size);
        complete.or_else(|_| fs::symlink_metadata(files.partial).map(allocated)).ok().map(|size| size as i64)
    }

    pub fn last_used(&self, id: &str) -> Option<i64> {
        let files = self.files(id);
        let metadata = fs::metadata(files.complete).or_else(|_| fs::metadata(files.partial)).ok()?;
        Some(metadata.mtime())
    }

    pub fn resource_files(&self) -> Vec<ResourceFile> {
        let (mut seen, mut files) = (BTreeSet::new(), Vec::new());
        visit(self.path(), "", false, &mut |name, _, metadata| {
            if seen.insert((metadata.dev(), metadata.ino())) {
                let id = (!is_internal(name)).then(|| resource_id(name).to_owned());
                files.push(ResourceFile { id, name: name.to_owned(), size: metadata.len() as i64 });
            }
        });
        files
    }

    pub fn other_files(&self, known: &BTreeSet<String>, known_with_cached: &BTreeSet<String>) -> OtherFiles {
        let (mut seen, mut other) = (BTreeSet::new(), OtherFiles::default());
        let mut count = |metadata: &Metadata| {
            let is_new = seen.insert((metadata.dev(), metadata.ino()));
            if is_new {
                metadata.len() as i64
            } else {
                0
            }
        };
        visit(self.path(), "", false, &mut |name, path, metadata| {
            if !known.contains(resource_id(name)) {
                other.size += count(metadata);
                other.paths.push(path);
            }
        });
        for (folder, enters_folders) in [("cache", false), ("animation-cache", true), ("short-cache", false)] {
            visit(&self.path().join(folder), &format!("{folder}/"), enters_folders, &mut |name, path, metadata| {
                let owner = name.split(':').next().unwrap_or(name);
                if !known_with_cached.contains(resource_id(owner)) {
                    other.cached_size += count(metadata);
                    other.paths.push(path);
                }
            });
        }
        other
    }
}

pub struct IndexUpdate {
    names: Option<ReadDir>,
    after: Option<ItemHash>,
    content_type: u8,
}

impl IndexUpdate {
    pub fn new(folder: &MediaFolder, content_type: u8) -> Self {
        Self { names: fs::read_dir(folder.path()).ok(), after: None, content_type }
    }

    pub fn step(&mut self, folder: &MediaFolder, storage: &mut StorageBox) -> Result<bool, sqlite::Error> {
        if let Some(names) = &mut self.names {
            let names = names.flatten().filter(|entry| entry.file_type().is_ok_and(|kind| kind.is_file()));
            let names: Vec<_> =
                names.filter_map(|entry| entry.file_name().into_string().ok()).take(NAMES_AT_ONCE).collect();
            if !names.is_empty() {
                let item = |name: &String| {
                    let files = folder.files(resource_id(name));
                    let metadata =
                        fs::symlink_metadata(files.complete).or_else(|_| fs::symlink_metadata(files.partial));
                    (resource_id(name).as_bytes().to_vec(), metadata.map_or(0, |metadata| metadata.len() as i64))
                };
                let items: Vec<_> = names.iter().filter(|name| !is_internal(name)).map(item).collect();
                storage.add_unreferenced(&items, self.content_type)?;
                return Ok(true);
            }
            self.names = None;
        }
        let (ids, after) = storage.page(self.after, ITEMS_AT_ONCE)?;
        let is_missing = |id: &Vec<u8>| {
            let size = std::str::from_utf8(id).ok().and_then(|id| folder.resource_size(id));
            size.unwrap_or(0) == 0
        };
        let missing: Vec<_> = ids.into_iter().filter(is_missing).collect();
        if !missing.is_empty() {
            storage.remove(&missing)?;
        }
        self.after = after;
        Ok(after.is_some())
    }
}

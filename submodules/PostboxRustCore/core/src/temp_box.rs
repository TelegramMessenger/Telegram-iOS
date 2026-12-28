use std::collections::HashMap;
use std::ffi::OsString;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

pub fn safe_file_name(name: &str) -> String {
    let name = name.strip_prefix("..").map_or_else(|| name.to_owned(), |rest| format!("__{rest}"));
    name.replace('/', "_")
}

type LinkKey = (PathBuf, String);

struct Link {
    folder: PathBuf,
    users: usize,
}

#[derive(Debug)]
pub struct TempItem {
    pub path: PathBuf,
    folder: PathBuf,
    link: Option<LinkKey>,
}

pub struct TempBox {
    launches: PathBuf,
    current: OsString,
    next_folder: u64,
    links: HashMap<LinkKey, Link>,
}

impl TempBox {
    pub fn new(base_path: &Path, process_type: &str, launch_id: i64) -> Self {
        let current = format!("temp-{launch_id:x}").into();
        Self { launches: base_path.join("temp").join(process_type), current, next_folder: 0, links: HashMap::new() }
    }

    pub fn remove_previous_launches(&self) {
        for entry in fs::read_dir(&self.launches).into_iter().flatten().flatten() {
            let name = entry.file_name();
            if name.as_encoded_bytes().starts_with(b"temp-") && name != self.current {
                let _ = fs::remove_dir_all(entry.path());
            }
        }
    }

    pub fn link(&mut self, source: &Path, name: &str) -> io::Result<TempItem> {
        let key = (source.to_owned(), name.to_owned());
        let folder = match self.links.get(&key) {
            Some(link) => link.folder.clone(),
            None => {
                let folder = self.new_folder()?;
                fs::hard_link(source, folder.join(safe_file_name(name)))?;
                folder
            }
        };
        self.links.entry(key.clone()).or_insert_with(|| Link { folder: folder.clone(), users: 0 }).users += 1;
        Ok(TempItem { path: folder.join(safe_file_name(name)), folder, link: Some(key) })
    }

    pub fn file(&mut self, name: &str) -> io::Result<TempItem> {
        let folder = self.new_folder()?;
        Ok(TempItem { path: folder.join(safe_file_name(name)), folder, link: None })
    }

    pub fn folder(&mut self) -> io::Result<TempItem> {
        let folder = self.new_folder()?;
        Ok(TempItem { path: folder.clone(), folder, link: None })
    }

    pub fn dispose(&mut self, item: TempItem) {
        if let Some(key) = item.link {
            if let Some(link) = self.links.get_mut(&key) {
                link.users -= 1;
                if link.users > 0 {
                    return;
                }
                self.links.remove(&key);
            }
        }
        let _ = fs::remove_dir_all(item.folder);
    }

    fn new_folder(&mut self) -> io::Result<PathBuf> {
        let folder = self.launches.join(&self.current).join(self.next_folder.to_string());
        self.next_folder += 1;
        fs::create_dir_all(&folder)?;
        Ok(folder)
    }
}

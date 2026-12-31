use std::collections::HashMap;
use std::fs;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError, Weak};
use std::thread;

use crate::files::allowed_name;
use crate::media_files::link_or_copy;

type Linked = (String, String);

#[derive(Default)]
struct State {
    last_folder: usize,
    linked: HashMap<Linked, Weak<TemporaryFile>>,
}

pub struct TemporaryFiles {
    folder: String,
    state: Mutex<State>,
}

pub struct TemporaryFile {
    folder: String,
    path: String,
}

fn safe_file_name(name: &str) -> String {
    let name = name.strip_prefix("..").map_or_else(|| name.to_owned(), |rest| format!("__{rest}"));
    allowed_name(name.replace('/', "_"))
}

fn remove_other_launches(folder: &str, current: &str) {
    for entry in fs::read_dir(folder).into_iter().flatten().flatten() {
        let name = entry.file_name();
        let is_other = name.to_str().is_some_and(|name| name.starts_with("temp-") && name != current);
        if is_other {
            let _ = fs::remove_dir_all(entry.path());
        }
    }
}

impl TemporaryFiles {
    pub fn new(folder: &str, process_kind: &str, launch: i64) -> Self {
        let (launches, current) = (format!("{folder}/temp/{process_kind}"), format!("temp-{launch:x}"));
        let folder = format!("{launches}/{current}");
        thread::spawn(move || remove_other_launches(&launches, &current));
        Self { folder, state: Mutex::default() }
    }

    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn create(&self, state: &mut State, name: Option<&str>) -> TemporaryFile {
        state.last_folder += 1;
        let folder = format!("{}/{}", self.folder, state.last_folder);
        let _ = fs::create_dir_all(&folder);
        let path = name.map_or_else(|| folder.clone(), |name| format!("{folder}/{}", safe_file_name(name)));
        TemporaryFile { folder, path }
    }

    pub fn file(&self, name: &str) -> TemporaryFile {
        self.create(&mut self.state(), Some(name))
    }

    pub fn folder(&self) -> TemporaryFile {
        self.create(&mut self.state(), None)
    }

    pub fn link(&self, path: &str, name: &str) -> Arc<TemporaryFile> {
        let mut state = self.state();
        let key = (path.to_owned(), name.to_owned());
        if let Some(file) = state.linked.get(&key).and_then(Weak::upgrade) {
            return file;
        }
        let file = Arc::new(self.create(&mut state, Some(name)));
        let _ = link_or_copy(path, &file.path);
        state.linked.retain(|_, file| file.strong_count() > 0);
        state.linked.insert(key, Arc::downgrade(&file));
        file
    }
}

impl TemporaryFile {
    pub fn path(&self) -> &str {
        &self.path
    }
}

impl Drop for TemporaryFile {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.folder);
    }
}

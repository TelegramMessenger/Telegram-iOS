use std::collections::{BTreeMap, BTreeSet};
use std::fs::{self, File, OpenOptions};
use std::io::{ErrorKind, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::process;
use std::sync::{Mutex, MutexGuard, PoisonError};

use postbox_codec::json::Json;
use postbox_sqlite::process::start_time;

use crate::media_contents::random_name;
use crate::media_files::replace_file;

static LIVE_INSTANCES: Mutex<BTreeSet<String>> = Mutex::new(BTreeSet::new());

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Owner {
    process: i32,
    started: i64,
}

type Entries = BTreeMap<(String, String), Owner>;

pub struct PurgeJournal {
    folder: String,
    owner: Owner,
    instance: String,
    lock: Mutex<()>,
}

fn live_instances() -> MutexGuard<'static, BTreeSet<String>> {
    LIVE_INSTANCES.lock().unwrap_or_else(PoisonError::into_inner)
}

fn parse(line: &str) -> Option<((String, String), Owner)> {
    let fields = Json::parse(line)?;
    let (name, process, started, instance) = match fields.as_list()? {
        [name] => (name, 0, 0, ""),
        [name, process, instance] => (name, process.as_i32()?, 0, instance.as_str()?),
        [name, process, started, instance] => (name, process.as_i32()?, started.as_i64()?, instance.as_str()?),
        _ => return None,
    };
    Some(((name.as_str()?.to_owned(), instance.to_owned()), Owner { process, started }))
}

impl Owner {
    fn is_running(self) -> bool {
        let process = u32::try_from(self.process).ok().filter(|process| *process > 0);
        self.started != 0 && process.and_then(start_time) == Some(self.started)
    }
}

impl PurgeJournal {
    pub fn new(folder: String) -> Self {
        let id = process::id();
        let owner = Owner { process: id as i32, started: start_time(id).unwrap_or(0) };
        let instance = random_name().unwrap_or_default();
        live_instances().insert(instance.clone());
        Self { folder, owner, instance, lock: Mutex::default() }
    }

    fn path(&self) -> String {
        format!("{}/pending", self.folder)
    }

    fn is_abandoned(&self, instance: &str, owner: Owner) -> bool {
        !owner.is_running() || owner.process == self.owner.process && !live_instances().contains(instance)
    }

    pub fn abandoned(&self) -> BTreeSet<String> {
        if fs::metadata(self.path()).is_err() {
            return BTreeSet::new();
        }
        self.update(|entries| {
            let is_abandoned =
                |((_, instance), owner): &(&(String, String), &Owner)| self.is_abandoned(instance, **owner);
            entries.iter().filter(is_abandoned).map(|((name, _), _)| name.clone()).collect()
        })
    }

    pub fn add<'a>(&self, names: impl IntoIterator<Item = &'a str>) {
        let mut names = names.into_iter().peekable();
        if names.peek().is_some() {
            self.update(|entries| {
                entries.extend(names.map(|name| ((name.to_owned(), self.instance.clone()), self.owner)));
            });
        }
    }

    pub fn remove(&self, includes_abandoned: bool, should_remove: impl Fn(&str) -> bool) {
        self.update(|entries| {
            entries.retain(|(name, instance), owner| {
                let is_own = *instance == self.instance;
                let is_removable = is_own || includes_abandoned && self.is_abandoned(instance, *owner);
                !(is_removable && should_remove(name))
            });
        });
    }

    fn update<T>(&self, change: impl FnOnce(&mut Entries) -> T) -> T {
        let _guard = self.lock.lock().unwrap_or_else(PoisonError::into_inner);
        let _ = fs::create_dir_all(&self.folder);
        let lock_path = format!("{}/pending.lock", self.folder);
        let lock = OpenOptions::new().read(true).write(true).create(true).truncate(false).mode(0o600).open(lock_path);
        let _ = lock.as_ref().map(File::lock);
        let (stored, is_damaged) = self.read();
        let mut entries = stored.clone();
        let result = change(&mut entries);
        if is_damaged || entries != stored {
            self.write(&entries);
        }
        result
    }

    fn read(&self) -> (Entries, bool) {
        let text = match fs::read_to_string(self.path()) {
            Ok(text) => text,
            Err(error) => return (Entries::new(), error.kind() == ErrorKind::InvalidData),
        };
        let lines: Vec<_> = text.lines().filter(|line| !line.is_empty()).map(parse).collect();
        let is_damaged = lines.contains(&None);
        (lines.into_iter().flatten().collect(), is_damaged)
    }

    fn write(&self, entries: &Entries) {
        if entries.is_empty() {
            let _ = fs::remove_file(self.path());
            return;
        }
        let line = |((name, instance), owner): (&(String, String), &Owner)| {
            let fields = [name.as_str().into(), owner.process.into(), owner.started.into(), instance.as_str().into()];
            format!("{}\n", Json::List(fields.into()))
        };
        let text: String = entries.iter().map(line).collect();
        let _ = replace_file(&self.path(), |file| file.write_all(text.as_bytes()));
    }
}

impl Drop for PurgeJournal {
    fn drop(&mut self) {
        live_instances().remove(&self.instance);
    }
}

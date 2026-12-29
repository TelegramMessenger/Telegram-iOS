use std::collections::HashMap;
use std::fs::{self, File};
use std::os::unix::fs::symlink;
use std::path::Path;
use std::sync::mpsc::{channel, Sender};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, SystemTime};

use postbox_core::media_box::{Lifetime, MediaBox, MediaFile};
use postbox_core::media_cleanup::Limits;
use postbox_core::media_contents::MediaContents;
use postbox_core::media_map::MediaMap;
use serde_json::{json, Value};

use crate::media_cleanup::{exists, seconds_now, set_time};
use crate::media_contents::raw;
use crate::{bytes, hex, int, list, long, text, unsupported};

const PATIENCE: Duration = Duration::from_secs(25);
const DAY: u64 = 86_400;

pub struct Media {
    root: String,
    contents: MediaContents,
    files: Arc<MediaBox>,
}

fn lifetime(is_short: &Value) -> Lifetime {
    if is_short == true {
        Lifetime::Short
    } else {
        Lifetime::General
    }
}

fn is_present(path: &str) -> bool {
    exists(Path::new(path))
}

fn count(folder: &str, prefix: &str, suffix: &str) -> usize {
    let names = fs::read_dir(folder).expect("folder").map(|entry| entry.expect("entry").file_name());
    names.filter(|name| name.to_str().is_some_and(|name| name.starts_with(prefix) && name.ends_with(suffix))).count()
}

fn age(path: &str, seconds: u64) {
    set_time(Path::new(path), SystemTime::now() - Duration::from_secs(seconds));
}

impl Media {
    pub fn open(directory: &str, name: &str, is_owner: bool) -> Self {
        let root = format!("{directory}/{name}");
        let contents = MediaContents::default();
        let files = MediaBox::new(&root, is_owner, &contents);
        Self { root, contents, files }
    }

    fn settle(&self) {
        self.files.finish_writes();
        for index in [self.files.index(), self.files.cache_index()] {
            index.wait(|_| ());
        }
    }

    fn path(&self, name: &str) -> String {
        format!("{}/{name}", self.root)
    }

    fn store(&self, id: &str, data: Vec<u8>) -> bool {
        self.files.permit(id).and_then(|permit| self.files.store(&permit, data)).is_ok()
    }

    fn store_later(&self, id: &str, data: &[u8]) {
        let (permit, data) = (self.files.permit(id), data.to_vec());
        self.files.later(move |files| drop(permit.and_then(|permit| files.store(&permit, data))));
    }

    fn represent_later(&self, id: &str, name: &str, lifetime: Lifetime, data: Vec<u8>, done: Sender<Option<String>>) {
        let (permit, name) = (self.files.permit(id), name.to_owned());
        self.files.later(move |files| {
            let stored = permit.and_then(|permit| files.store_representation(&permit, &name, lifetime, data));
            let _ = done.send(stored.ok());
        });
    }

    fn represent(&self, id: &str, name: &str, lifetime: Lifetime, data: Vec<u8>) -> Option<String> {
        let (done, stored) = channel();
        self.represent_later(id, name, lifetime, data, done);
        stored.recv_timeout(PATIENCE).expect("stored representation")
    }

    fn between(&self, action: &str, source: &str, target: &str) {
        let (source, target) = (self.files.permit(source), self.files.permit(target));
        if let (Ok(source), Ok(target)) = (source, target) {
            let transfer = if action == "copy" { MediaBox::copy_to } else { MediaBox::move_to };
            transfer(&self.files, &source, &target).expect("transfer");
        }
    }

    fn observe(&self, file: &MediaFile) -> Vec<Value> {
        let content = file.is_complete.then(|| self.contents.read(&file.path)).flatten();
        vec![json!(file.is_complete), json!(0), json!(file.size), json!(content.map(|data| hex(&data)))]
    }

    fn while_blocked(&self, work: impl FnOnce()) {
        let (started, has_started) = channel();
        let (release, is_released) = channel::<()>();
        self.files.later(move |_| {
            let _ = started.send(());
            let _ = is_released.recv_timeout(PATIENCE);
        });
        has_started.recv_timeout(PATIENCE).expect("blocked files");
        work();
        let _ = release.send(());
        self.files.finish_writes();
    }

    pub fn run(&self, op: &[Value]) -> Vec<Value> {
        let name = text(&op[1]);
        if name == "setMaxStoreTimes" {
            return self.clean_up(op);
        }
        let id = hex(text(&op[2]).as_bytes());
        match name {
            "put" => drop(self.store(&id, bytes(&op[3]))),
            "read" => return self.observe(&self.files.file(&id)),
            "slice" => {
                let part = self.files.read(&id, long(&op[4])..long(&op[5]));
                return vec![json!(part.is_some()), json!(part.is_some()), json!(hex(&part.unwrap_or_default()))];
            }
            "cache" => {
                let path = self.represent(&id, text(&op[3]), lifetime(&op[4]), bytes(&op[5]));
                return vec![json!(path.unwrap_or_default())];
            }
            "remove" => {
                let _keeper = (op[3] == true).then(|| self.files.keep(&id));
                let is_removed = self.files.remove(&id, op[4] == true);
                return is_removed.then(|| json!(id)).into_iter().collect();
            }
            "copy" | "move" => self.between(name, &id, &hex(text(&op[3]).as_bytes())),
            name => unsupported(name),
        }
        Vec::new()
    }

    fn clean_up(&self, op: &[Value]) -> Vec<Value> {
        let store = |row: &Value| {
            let row = list(row);
            let path = self.represent(text(&row[0]), text(&row[1]), lifetime(&row[2]), bytes(&row[4]));
            let path = path.expect("stored representation");
            age(&path, row[3].as_u64().expect("age"));
            path
        };
        let paths: Vec<_> = list(&op[5]).iter().map(store).collect();
        let snapshot = || {
            let ids: Vec<_> = paths.iter().map(|path| path.clone().into_bytes()).collect();
            let entries = self.files.cache_index().wait(move |index| index.as_ref()?.entries(&ids).ok()).flatten();
            let entries = entries.expect("entries");
            let is_indexed = |path: &str| entries.iter().any(|entry| entry.id == path.as_bytes());
            paths.iter().map(|path| json!([raw(path), is_indexed(path)])).collect::<Vec<_>>()
        };
        let before = snapshot();
        let (changed, sizes) = channel();
        self.files.cache_index().later(move |index| {
            let observer = Box::new(move |size| _ = changed.send(size));
            index.as_mut().expect("index").observe_total_size(observer);
        });
        let size = sizes.recv_timeout(PATIENCE).expect("size");
        let limits = Limits { cache_age: int(&op[2]), short_lived_age: int(&op[3]), gigabytes: int(&op[4]) };
        self.files.set_limits(limits);
        while sizes.recv_timeout(PATIENCE).expect("cleanup") == size {}
        vec![json!(before), json!(snapshot())]
    }

    pub fn queue(&self, op: &[Value]) -> Vec<Value> {
        let (done, stored) = channel();
        self.while_blocked(|| {
            for action in &op[2..] {
                let id = format!("queued-{}", action[1]);
                match text(&action[0]) {
                    "write" if action[3] == true => drop(self.store(&id, bytes(&action[2]))),
                    "write" => self.store_later(&id, &bytes(&action[2])),
                    "cache" => self.represent_later(&id, "p", Lifetime::General, bytes(&action[2]), done.clone()),
                    "suspend" => self.files.suspend([id.as_str()]),
                    "resume" => self.files.resume(&id),
                    name => unsupported(name),
                }
            }
        });
        let _ = done;
        vec![json!(stored.try_iter().map(|path| path.is_some()).collect::<Vec<_>>())]
    }

    fn leave(&self, name: &str, partial: Option<&[u8]>, meta: Option<&[u8]>, seconds: u64) {
        let path = self.path(name);
        for (path, data) in [(format!("{path}_partial"), partial), (format!("{path}_partial.meta"), meta)] {
            if let Some(data) = data {
                fs::write(&path, data).expect("file");
                age(&path, seconds);
            }
        }
    }

    fn sweep(&self) -> usize {
        self.files.remove_stale_partials(seconds_now() - DAY as i64)
    }

    fn has_partial(&self, name: &str) -> [bool; 2] {
        ["_partial", "_partial.meta"].map(|suffix| is_present(&self.path(&format!("{name}{suffix}"))))
    }
}

impl Drop for Media {
    fn drop(&mut self) {
        self.settle();
    }
}

pub fn requests(directory: &str, op: &[Value]) -> Vec<Value> {
    let media = Media::open(directory, "files-media", true);
    let id = |number: &Value| format!("test-{number}");
    let mut held = HashMap::new();
    let mut output = Vec::new();
    for action in &op[2..] {
        let action = list(action);
        match text(&action[0]) {
            "keep" => drop(held.insert(text(&action[2]), media.files.keep(&id(&action[1])))),
            "release" => drop(held.remove(text(&action[1]))),
            "suspend" => media.files.suspend([id(&action[1]).as_str()]),
            "resume" => media.files.resume(&id(&action[1])),
            "write" => drop(media.store(&id(&action[1]), bytes(&action[2]))),
            "remove" => {
                let ids = action[2..].iter().map(id);
                let removed: Vec<_> = ids.filter(|id| media.files.remove(id, action[1] == true)).collect();
                output.push(json!(removed));
            }
            "read" => {
                let id = id(&action[1]);
                let data = media.files.complete_path(&id, None).map(|path| raw(&path));
                output.push(json!([media.files.is_suspended(&id), data]));
            }
            name => unsupported(name),
        }
    }
    output
}

fn keeps_the_complete_file(media: &Media) -> Vec<Value> {
    let path = media.path("done");
    fs::write(&path, [1; 100]).expect("file");
    age(&path, 2 * DAY);
    media.leave("done", Some(&[]), Some(&[0; 20]), 2 * DAY);
    let removed = media.sweep();
    let [partial, meta] = media.has_partial("done");
    let size = fs::metadata(&path).map(|file| file.len());
    vec![json!(removed), json!(is_present(&path)), json!(size.expect("size")), json!(partial), json!(meta)]
}

fn removes_many(media: &Media) -> Vec<Value> {
    (0..300).for_each(|index| media.leave(&format!("bulk-{index}"), Some(&[]), Some(&[0; 20]), 2 * DAY));
    let removed = media.sweep();
    vec![json!(removed), json!(count(&media.root, "bulk-", "")), json!(media.sweep())]
}

fn yields_between_batches(media: &Media) -> Vec<Value> {
    (0..2000).for_each(|index| media.leave(&format!("yield-{index}"), Some(&[]), Some(&[0; 20]), 2 * DAY));
    let remaining = |folder: &str| count(folder, "yield-", "_partial");
    let (counted, seen) = channel();
    thread::scope(|scope| {
        let (sender, swept) = channel();
        media.while_blocked(|| {
            let files = media.files.clone();
            scope.spawn(move || sender.send(files.remove_stale_partials(seconds_now() - DAY as i64)));
            thread::sleep(Duration::from_secs(1));
            let root = media.root.clone();
            media.files.later(move |_| _ = counted.send(remaining(&root)));
        });
        let removed = swept.recv_timeout(PATIENCE);
        let outcome = if removed.is_ok() { "success" } else { "timedOut" };
        let seen = seen.recv_timeout(PATIENCE).ok();
        vec![json!(outcome), json!(removed.unwrap_or(0)), json!(seen), json!(remaining(&media.root))]
    })
}

fn keeps_recent(media: &Media) -> Vec<Value> {
    let path = media.path("recent_partial.meta");
    MediaMap::default().write(&path).expect("map");
    media.leave("recent", Some(&[]), Some(&fs::read(&path).expect("map")), 3600);
    let removed = media.sweep();
    let [partial, meta] = media.has_partial("recent");
    vec![json!(removed), json!(partial), json!(meta)]
}

fn keeps_started(media: &Media) -> Vec<Value> {
    media.leave("started", Some(&[1]), Some(&[0; 20]), 2 * DAY);
    let removed = media.sweep();
    let [partial, meta] = media.has_partial("started");
    vec![json!(removed), json!(partial), json!(meta)]
}

fn keeps_links_and_folders(media: &Media) -> Vec<Value> {
    let [target, link, folder] = ["target", "linked_partial", "folder_partial"].map(|name| media.path(name));
    File::create(&target).expect("file");
    fs::create_dir(&folder).expect("folder");
    age(&target, 2 * DAY);
    age(&folder, 2 * DAY);
    symlink(&target, &link).expect("link");
    let removed = media.sweep();
    let kept = [link, folder, target].map(|path| json!(is_present(&path)));
    [json!(removed)].into_iter().chain(kept).collect()
}

fn resumes_without_old_writes(media: &Media) -> Vec<Value> {
    let (secret, name) = ("private-file", "thumbnail");
    let (done, _stored) = channel();
    media.while_blocked(|| {
        media.store_later(secret, b"stale-original");
        media.represent_later(secret, name, Lifetime::General, b"stale-cache".to_vec(), done);
        media.files.suspend([secret]);
        media.files.resume(secret);
    });
    let original = media.path(secret);
    let cached = media.files.representation_path(secret, name, Lifetime::General);
    let stale = [&original, &cached].map(|path| json!(is_present(path)));
    media.store(secret, b"authorized".to_vec());
    media.represent(secret, name, Lifetime::General, b"fresh".to_vec());
    let fresh = [original, cached].map(|path| json!(fs::read_to_string(path).unwrap_or_default()));
    stale.into_iter().chain(fresh).collect()
}

fn writes_other_files(media: &Media) -> Vec<Value> {
    let (secret, ordinary) = ("private-file", "ordinary-file");
    media.files.suspend([secret]);
    media.store(ordinary, b"ordinary".to_vec());
    let cached = media.represent(ordinary, "thumbnail", Lifetime::General, b"ordinary-cache".to_vec());
    media.between("copy", ordinary, secret);
    let read = |path: &str| json!(fs::read_to_string(path).unwrap_or_default());
    vec![read(&media.path(ordinary)), read(&cached.unwrap_or_default()), json!(is_present(&media.path(secret)))]
}

fn links_no_suspended_file(media: &Media) -> Vec<Value> {
    let (secret, ordinary) = ("private-file", "ordinary-file");
    media.store(secret, b"private".to_vec());
    media.store(ordinary, b"ordinary".to_vec());
    media.files.suspend([secret]);
    let link = |id| media.files.complete_path(id, Some("mp4"));
    let (secret_link, ordinary_link) = (link(secret), link(ordinary));
    let content = ordinary_link.as_ref().and_then(|path| fs::read_to_string(path).ok());
    vec![
        json!(secret_link),
        json!(is_present(&media.path("private-file.mp4"))),
        json!(ordinary_link.as_deref().and_then(|path| path.strip_prefix(&media.path("")))),
        json!(content),
    ]
}

pub fn checks(directory: &str, name: &str) -> Option<Vec<Value>> {
    let run = match name {
        "stale_empty_next_to_complete" => keeps_the_complete_file,
        "stale_many_leftovers" => removes_many,
        "stale_sweep_yields_between_batches" => yields_between_batches,
        "stale_recent_empty_kept" => keeps_recent,
        "stale_old_with_data_kept" => keeps_started,
        "stale_symlinks_dirs_kept" => keeps_links_and_folders,
        "susp_resume_no_revive" => resumes_without_old_writes,
        "susp_unrelated_write_copy" => writes_other_files,
        "susp_completed_path_no_link" => links_no_suspended_file,
        _ => return None,
    };
    Some(run(&Media::open(directory, name, false)))
}

use std::collections::HashMap;
use std::fs::{self, File};
use std::path::Path;
use std::sync::mpsc::{channel, Sender};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant, SystemTime};

use postbox_core::media_box::{Lifetime, MediaBox, MediaFile};
use postbox_core::media_cleanup::Limits;
use postbox_core::media_contents::MediaContents;
use postbox_core::media_map::MediaMap;
use postbox_core::purge_journal::PurgeJournal;
use serde_json::{json, Value};

use crate::downloads::Session;
use crate::media_cleanup::{exists, seconds_now};
use crate::media_contents::{optional, raw};
use crate::media_leftovers::{seed, CUTOFF};
use crate::system::{file_name, set_time, symlink};
use crate::{bytes, download_checks, hex, int, list, long, purge_checks, representations, text, unsupported};

pub const PATIENCE: Duration = Duration::from_secs(25);
pub const SECRET: &str = "private-file";
pub const ORDINARY: &str = "ordinary-file";
pub const DAY: u64 = 86_400;

pub struct Media {
    pub root: String,
    pub contents: MediaContents,
    pub files: Arc<MediaBox>,
}

pub fn lifetime(is_short: &Value) -> Lifetime {
    if is_short == true {
        Lifetime::Short
    } else {
        Lifetime::General
    }
}

pub fn wait_until(is_done: impl Fn() -> bool) {
    let deadline = Instant::now() + Duration::from_secs(5);
    while !is_done() && Instant::now() < deadline {
        thread::sleep(Duration::from_millis(10));
    }
}

pub fn is_present(path: &str) -> bool {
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
        Self::reopen(&format!("{directory}/{name}"), is_owner)
    }

    pub fn reopen(root: &str, is_owner: bool) -> Self {
        let contents = MediaContents::default();
        let files = MediaBox::new(root, is_owner, &contents);
        Self { root: root.to_owned(), contents, files }
    }

    pub fn settle(&self) {
        self.files.finish_writes();
        for index in [self.files.index(), self.files.cache_index()] {
            index.wait(|_| ());
        }
    }

    pub fn path(&self, name: &str) -> String {
        format!("{}/{}", self.root, file_name(name))
    }

    pub fn store(&self, id: &str, data: Vec<u8>) -> bool {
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

    pub fn represent(&self, id: &str, name: &str, lifetime: Lifetime, data: Vec<u8>) -> Option<String> {
        let (done, stored) = channel();
        self.represent_later(id, name, lifetime, data, done);
        stored.recv_timeout(PATIENCE).expect("stored representation")
    }

    pub fn between(&self, action: &str, source: &str, target: &str) {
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

    pub fn while_blocked(&self, work: impl FnOnce()) {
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
        if name == "contextIds" {
            return self.opened_downloads(list(&op[3]));
        }
        let id = hex(text(&op[2]).as_bytes());
        match name {
            "part" => Session::new(self, &id).store(long(&op[3]), bytes(&op[4])),
            "ranges" => return self.stored_ranges(&id),
            "fetch" => return self.fetch_whole(&id, bytes(&op[3])),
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
            "representation" => return self.stored_representation(&id, text(&op[3]), lifetime(&op[4])),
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
                    "purge" => self.files.purge([id.as_str()], false, || ()),
                    name => unsupported(name),
                }
            }
        });
        let _ = done;
        vec![json!(stored.try_iter().map(|path| path.is_some()).collect::<Vec<_>>())]
    }

    pub fn purge(&self, id: &str, scans_folders: bool) {
        let (done, purged) = channel();
        self.files.purge([id], scans_folders, move || _ = done.send(()));
        purged.recv_timeout(PATIENCE).expect("purge");
    }

    pub fn change_files(&self, op: &[Value]) -> Vec<Value> {
        let mut kept = HashMap::new();
        let mut output = Vec::new();
        for action in &op[2..] {
            let path = |index: usize| self.path(text(&action[index]));
            match text(&action[0]) {
                "seed" => list(&action[1]).iter().for_each(|item| seed(&self.root, list(item))),
                "link" => fs::hard_link(path(1), path(2)).expect("link"),
                "exist" => {
                    let is_present = |name: &&Value| Path::new(&self.path(text(name))).exists();
                    output.push(json!(list(&action[1]).iter().filter(is_present).collect::<Vec<_>>()));
                }
                "read" => output.push(optional(self.contents.read(&path(1)))),
                "keep" => drop(kept.insert(text(&action[1]), self.files.keep(text(&action[1])))),
                "release" => drop(kept.remove(text(&action[1]))),
                "clean" => output.push(json!(self.files.remove_stale_partials(CUTOFF))),
                "track" => self.files.track(text(&action[1])),
                "startup" => {
                    let journal = PurgeJournal::new(self.path(".purge-journal"));
                    wait_until(|| journal.abandoned().is_empty());
                    output.push(json!(journal.abandoned()));
                }
                name => unsupported(name),
            }
        }
        output
    }

    pub fn scheduled(&self) -> Vec<Value> {
        let [empty, full] = [("empty_partial", ""), ("full_partial", "fe")].map(|(name, data)| {
            seed(&self.root, &[json!(name), json!(data), json!(-1)]);
            self.path(name)
        });
        let deadline = Instant::now() + Duration::from_secs(48);
        while is_present(&empty) && Instant::now() < deadline {
            thread::sleep(Duration::from_millis(100));
        }
        vec![json!(!is_present(&empty)), raw(&full)]
    }

    pub fn leave(&self, name: &str, partial: Option<&[u8]>, meta: Option<&[u8]>, seconds: u64) {
        let path = self.path(name);
        for (path, data) in [(format!("{path}_partial"), partial), (format!("{path}_partial.meta"), meta)] {
            if let Some(data) = data {
                fs::write(&path, data).expect("file");
                age(&path, seconds);
            }
        }
    }

    pub fn sweep(&self) -> usize {
        self.files.remove_stale_partials(seconds_now() - DAY as i64)
    }

    pub fn has_partial(&self, name: &str) -> [bool; 2] {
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
    let (secret, name) = (SECRET, "thumbnail");
    let (done, _stored) = channel();
    media.while_blocked(|| {
        media.store_later(secret, b"stale-original");
        media.represent_later(secret, name, Lifetime::General, b"stale-cache".to_vec(), done);
        media.files.suspend([secret]);
        media.files.resume(secret);
    });
    let original = media.path(secret);
    let cached = media.files.representation_paths(secret, name, Lifetime::General).complete;
    let stale = [&original, &cached].map(|path| json!(is_present(path)));
    media.store(secret, b"authorized".to_vec());
    media.represent(secret, name, Lifetime::General, b"fresh".to_vec());
    let fresh = [original, cached].map(|path| json!(fs::read_to_string(path).unwrap_or_default()));
    stale.into_iter().chain(fresh).collect()
}

fn writes_other_files(media: &Media) -> Vec<Value> {
    let (secret, ordinary) = (SECRET, ORDINARY);
    media.files.suspend([secret]);
    media.store(ordinary, b"ordinary".to_vec());
    let cached = media.represent(ordinary, "thumbnail", Lifetime::General, b"ordinary-cache".to_vec());
    media.between("copy", ordinary, secret);
    let read = |path: &str| json!(fs::read_to_string(path).unwrap_or_default());
    vec![read(&media.path(ordinary)), read(&cached.unwrap_or_default()), json!(is_present(&media.path(secret)))]
}

fn links_no_suspended_file(media: &Media) -> Vec<Value> {
    let (secret, ordinary) = (SECRET, ORDINARY);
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

pub fn journal_path(media: &Media) -> String {
    media.path(".purge-journal/pending")
}

pub fn read_text(path: &str) -> Option<String> {
    fs::read_to_string(path).ok()
}

pub fn simulate_crash(media: &Media) {
    let path = journal_path(media);
    let own = format!(",{},", std::process::id());
    let journal = read_text(&path).expect("journal").replace(&own, ",999999,");
    fs::write(path, journal).expect("journal");
}

pub fn relaunch_until_gone(media: &Media, paths: &[String]) {
    let relaunched = Media::reopen(&media.root, true);
    wait_until(|| !paths.iter().any(|path| is_present(path)));
    drop(relaunched);
}

fn restores_during_a_purge(media: &Media) -> Vec<Value> {
    media.store(SECRET, b"voice".to_vec());
    let (done, purged) = channel();
    let mut is_restored = false;
    media.while_blocked(|| {
        media.files.purge([SECRET], false, move || _ = done.send(()));
        if media.files.complete_path(SECRET, None).is_none() || media.files.is_suspended(SECRET) {
            is_restored = true;
            media.files.resume(SECRET);
            media.store(SECRET, b"voice".to_vec());
        }
    });
    purged.recv_timeout(PATIENCE).expect("purge");
    let content = read_text(&media.path(SECRET)).unwrap_or_default();
    vec![json!(is_restored), json!(media.files.is_suspended(SECRET)), json!(content)]
}

fn keeps_entries_of_other_instances(media: &Media) -> Vec<Value> {
    let other = Media::reopen(&media.root, false);
    let mut journal = None;
    media.while_blocked(|| {
        media.files.purge([SECRET], false, || ());
        other.purge(ORDINARY, false);
        journal = read_text(&journal_path(media));
    });
    vec![json!(journal)]
}

fn replaces_a_damaged_journal(media: &Media) -> Vec<Value> {
    media.store(SECRET, b"private".to_vec());
    fs::create_dir_all(media.path(".purge-journal")).expect("folder");
    fs::write(journal_path(media), format!("{{broken\n[\"{SECRET}\"]\n")).expect("journal");
    relaunch_until_gone(media, &[journal_path(media)]);
    [media.path(SECRET), journal_path(media)].map(|path| json!(is_present(&path))).into()
}

fn finds_ids_with_dots(media: &Media) -> Vec<Value> {
    let [short, long] = ["AlbumCoverResource-2-Mr", "AlbumCoverResource-2-Mr. Brightside-Killers"];
    for (id, data) in [(short, "short"), (long, "long")] {
        media.store(id, data.into());
        media.files.complete_path(id, Some("jpg")).expect("link");
    }
    media.purge(short, true);
    let paths = |id| [media.path(id), media.path(&format!("{id}.jpg"))];
    let short = paths(short).map(|path| json!(is_present(&path)));
    let long = paths(long).map(|path| json!(read_text(&path).unwrap_or_default()));
    short.into_iter().chain(long).collect()
}

fn finds_links_with_any_extension(media: &Media) -> Vec<Value> {
    media.store(SECRET, b"private".to_vec());
    let links = ["properties", "текст", "tar_gz", "jpg"].map(|name| media.path(&format!("{SECRET}.{name}")));
    links.iter().for_each(|link| fs::hard_link(media.path(SECRET), link).expect("link"));
    media.purge(SECRET, true);
    vec![json!(links.iter().filter(|link| is_present(link)).count())]
}

fn finds_ids_with_colons(media: &Media) -> Vec<Value> {
    let (colon, plain, sticker) =
        ("AlbumCoverResource-2-Re: Song-Artist", "AlbumCoverResource-2-Re", "telegram-local-file-7");
    let preview = "2animated-sticker-w:240.0-h:240.0-v1";
    let path = |name: String| {
        let path = media.path(&format!("cache/{name}"));
        fs::write(&path, "cache").expect("file");
        path
    };
    let plain_preview = path(format!("{plain}:thumb"));
    let songs = [path(format!("{colon}:thumb")), path(format!("{colon}_partial:thumb")), plain_preview.clone()];
    let stickers = [
        path(format!("{sticker}:{preview}")),
        path(format!("{sticker}_partial:{preview}")),
        path("telegram-local-file-70:thumb".to_owned()),
    ];
    let purge = |id, paths: &[String]| {
        media.purge(id, true);
        json!(paths.iter().map(|path| is_present(path)).collect::<Vec<_>>())
    };
    vec![purge(colon, &songs), purge(sticker, &stickers), purge(plain, &[plain_preview])]
}

fn keeps_the_entry_of_a_crashed_launch(media: &Media) -> Vec<Value> {
    media.files.track(SECRET);
    media.store(SECRET, b"voice".to_vec());
    let link = media.files.complete_path(SECRET, Some("ogg")).expect("link");
    let preview = media.represent(SECRET, "waveform", Lifetime::General, b"waveform".to_vec()).expect("preview");
    let leftovers = [link, preview];
    simulate_crash(media);
    let launched = Media::reopen(&media.root, false);
    let (done, purged) = channel();
    launched.while_blocked(|| {
        launched.files.purge([SECRET], true, move || _ = done.send(()));
        launched.files.track(SECRET);
        launched.files.resume(SECRET);
        launched.store(SECRET, b"restored".to_vec());
    });
    purged.recv_timeout(PATIENCE).expect("purge");
    launched.purge(SECRET, false);
    let count = || json!(leftovers.iter().filter(|path| is_present(path)).count());
    let kept = count();
    relaunch_until_gone(media, &leftovers);
    vec![kept, count()]
}

pub fn suffixes(root: &str, op: &[Value]) -> Vec<Value> {
    let media = Media::reopen(root, false);
    let data = bytes(&op[2]);
    let (done, purged) = channel();
    media.files.purge([], false, move || _ = done.send(()));
    let is_done = purged.try_recv().is_ok();
    let names = ["audit.", "audit.one two", "audit.long-extension", "audit.pdf", "another.pdf"];
    names.iter().for_each(|name| fs::write(media.path(name), &data).expect("file"));
    media.store("audit", data);
    let file = media.files.file("audit");
    let content = file.is_complete.then(|| media.contents.read(&file.path)).flatten();
    media.purge("audit", true);
    let kept = names.map(|name| is_present(&media.path(name)));
    vec![json!(is_done), optional(content), json!(kept)]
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
        "susp_restore_pending_purge" => restores_during_a_purge,
        "susp_journal_keeps_other_instance" => keeps_entries_of_other_instances,
        "susp_damaged_journal_replaced" => replaces_a_damaged_journal,
        "susp_scan_dotted_ids" => finds_ids_with_dots,
        "susp_scan_any_ext_dot_free" => finds_links_with_any_extension,
        "susp_scan_colons" => finds_ids_with_colons,
        "susp_lock_purge_keeps_backstop" => keeps_the_entry_of_a_crashed_launch,
        name => representations::checks(name)
            .or_else(|| purge_checks::checks(name))
            .or_else(|| download_checks::checks(name))?,
    };
    Some(run(&Media::open(directory, name, false)))
}

pub fn transfers(directory: &str, media: &Media, op: &[Value]) -> Vec<Value> {
    let id = "content-probe";
    let files = &media.files;
    let temporary = format!("{directory}/transfer");
    let mut output = Vec::new();
    for action in &op[2..] {
        let permit = files.permit(id);
        match text(&action[0]) {
            "track" => files.track(id),
            "purge" => media.purge(id, action[1] == true),
            "suspend" => files.suspend([id]),
            "resume" => files.resume(id),
            "put" => drop(media.store(id, bytes(&action[1]))),
            "cache" => {
                let stored = media.represent(id, "preview", Lifetime::General, bytes(&action[1]));
                output.push(json!(stored.is_some()));
            }
            "temp" => output.push(json!(media.contents.write(bytes(&action[1]), &temporary).is_ok())),
            "copyIn" => output.push(json!(permit.and_then(|permit| files.copy_in(&permit, &temporary)).is_ok())),
            "moveIn" => drop(permit.and_then(|permit| files.move_in(&permit, &temporary))),
            "moveOut" => drop(permit.and_then(|permit| files.move_out(&permit, &temporary))),
            "state" => {
                let cached = files.representation_paths(id, "preview", Lifetime::General).complete;
                let [path, cached, temporary] =
                    [&media.path(id), &cached, &temporary].map(|path| optional(media.contents.read(path)));
                output.push(json!([files.is_suspended(id), path, cached, temporary]));
            }
            name => unsupported(name),
        }
    }
    output
}

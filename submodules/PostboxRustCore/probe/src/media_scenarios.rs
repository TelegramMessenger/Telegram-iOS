use std::collections::BTreeSet;
use std::fs;
use std::os::unix::fs::symlink;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::mpsc::channel;
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use postbox_core::cached_media::{CachedEvent, CachedPart};
use postbox_core::media_access::MediaAccess;
use postbox_core::media_cipher::{MediaEncryption, MediaKey};
use postbox_core::media_cleanup::{scan, FileList, ScanResult, CONFIGURED_MARKER, PURGE_JOURNAL};
use postbox_core::media_file::RequestId;
use postbox_core::media_file_map::FileMap;
use postbox_core::media_folder::{CacheKind, CachedContent};
use postbox_core::media_sweep::remove_scratch_files;
use postbox_core::storage_box::MediaReference;
use serde_json::{json, Value};

use crate::cached::{query, Requests};
use crate::content::{names, new_folder, put, read};
use crate::media::{contents, payload};
use crate::media_box::MediaProbe;
use crate::{hex, text, unsupported};

const DAY: u64 = 86_400;
const PATIENCE: Duration = Duration::from_secs(5);
const SECRET: &str = "private-file";
const ORDINARY: &str = "ordinary-file";

pub fn ago(seconds: u64) -> SystemTime {
    SystemTime::now() - Duration::from_secs(seconds)
}

fn timestamp(time: SystemTime) -> i64 {
    time.duration_since(UNIX_EPOCH).expect("a date").as_secs() as i64
}

fn set_time(path: &Path, time: SystemTime) {
    crate::files::set_time(path, time);
}

fn id_set(id: &str) -> BTreeSet<String> {
    BTreeSet::from([id.to_owned()])
}

fn string(path: &Path) -> Option<String> {
    fs::read_to_string(path).ok()
}

struct Fixture {
    root: PathBuf,
    probe: MediaProbe,
}

impl Fixture {
    fn new(directory: &str, name: &str, is_main_process: bool, encryption: MediaEncryption) -> Self {
        let root = new_folder(Path::new(directory), name).join("media");
        Self { probe: open(&root, is_main_process, encryption), root }
    }

    fn path(&self, name: &str) -> PathBuf {
        self.root.join(name)
    }

    fn exists(&self, name: &str) -> Value {
        json!(self.path(name).symlink_metadata().is_ok())
    }

    fn string(&self, name: &str) -> String {
        string(&self.path(name)).unwrap_or_default()
    }

    fn put(&self, name: &str, bytes: &[u8], age: u64) {
        set_time(&put(self.path(name), bytes), ago(age));
    }

    fn leave_partial(&self, id: &str, age: u64) {
        self.put(&format!("{id}_partial"), &[], age);
        let map = self.path(&format!("{id}_partial.meta"));
        FileMap::default().write(&map).expect("map");
        set_time(&map, ago(age));
    }

    fn remove_stale(&mut self) -> Value {
        json!(self.probe.remove_stale(timestamp(ago(DAY))))
    }

    fn store(&self, id: &str, content: &str) {
        self.probe.store(id, content.as_bytes()).expect("file");
    }

    fn cache(&mut self, id: &str, variant: &str, kind: CacheKind, content: &str) {
        self.probe.store_cached(id, variant, kind, CachedContent::Bytes(content.as_bytes())).expect("cached file");
    }

    fn link(&self, id: &str, extension: &str) -> Option<PathBuf> {
        let folder = self.probe.folder();
        folder.link(&folder.ticket(id)?, extension).ok()
    }

    fn fetch(&mut self, id: &str) -> RequestId {
        let request = self.probe.media.fetch(id, None, MediaReference::NONE, 0).expect("storage").expect("request");
        self.probe.media.take_events().expect("events");
        request
    }

    fn cancel(&mut self, id: &str, request: RequestId) {
        self.probe.media.file(id).expect("file").cancel(request);
        self.probe.media.take_events().expect("events");
    }

    fn journal(&self) -> PathBuf {
        self.path(PURGE_JOURNAL).join("pending")
    }

    fn journal_names(&self) -> Value {
        let text = string(&self.journal()).unwrap_or_default();
        let rows = text.lines().map(|line| serde_json::from_str::<Vec<Value>>(line).expect("a row"));
        rows.map(|row| row[0].clone()).collect()
    }

    fn simulate_crash(&self) {
        let text = string(&self.journal()).expect("journal");
        let text = text.replace(&format!(",{},", std::process::id()), ",999999,");
        put(self.journal(), text.as_bytes());
    }

    fn relaunch(&self) -> MediaProbe {
        open(&self.root, true, MediaEncryption::default())
    }

    fn seed(&mut self, id: &str, is_tracked: bool) -> Vec<PathBuf> {
        if is_tracked {
            self.probe.folder().track(id);
        }
        self.store(id, id);
        self.link(id, "jpg").expect("link");
        self.cache(id, "thumbnail", CacheKind::General, "thumbnail");
        self.cache(id, "blur", CacheKind::ShortLived, "blur");
        let ticket = self.probe.folder().ticket(id).expect("ticket");
        self.probe.media.cached(&ticket, &query("thumbnail", Some("png"), true), true);
        let preview = self.probe.media.cached(&ticket, &query("preview", None, false), true);
        for event in self.probe.media.take_cached_events() {
            if let CachedEvent::Make(make, _) = event {
                let result = self.probe.media.receive_cached(make, CachedPart::Bytes(b"preview"));
                result.expect("cached storage").expect("a part");
            }
        }
        self.probe.media.cancel_cached(preview);
        self.probe.media.take_cached_events();
        for name in ["_partial", "_partial.meta"] {
            put(self.path(&format!("{id}{name}")), id.as_bytes());
        }
        let files = [
            id.to_owned(),
            format!("{id}.jpg"),
            format!("{id}_partial"),
            format!("{id}_partial.meta"),
            format!("cache/{id}:thumbnail"),
            format!("cache/{id}:thumbnail.png"),
            format!("cache/{id}_partial:preview"),
            format!("short-cache/{id}:blur"),
        ];
        let files: Vec<_> = files.iter().map(|name| self.path(name)).collect();
        assert_eq!(remaining(&files), files.len(), "every file is there");
        files
    }

    fn rewrite_journal(&self, change: impl Fn(&mut Vec<Value>)) {
        let text = string(&self.journal()).expect("journal");
        let rows = text.lines().map(|line| {
            let mut row = serde_json::from_str(line).expect("a row");
            change(&mut row);
            format!("{}\n", json!(row))
        });
        put(self.journal(), rows.collect::<String>().as_bytes());
    }
}

fn remaining(files: &[PathBuf]) -> usize {
    files.iter().filter(|path| path.exists()).count()
}

pub fn open(root: &Path, is_main_process: bool, encryption: MediaEncryption) -> MediaProbe {
    MediaProbe::open(root.to_str().expect("text"), is_main_process, encryption)
}

fn spread_key(encrypts_writes: bool) -> MediaEncryption {
    let key = std::array::from_fn(|index| (index as u8).wrapping_mul(7).wrapping_add(1));
    MediaEncryption::new(move || Some(MediaKey { id: 1, key }), encrypts_writes)
}

fn stale(directory: &str, name: &str) -> Vec<Value> {
    let mut fixture = Fixture::new(directory, name, false, MediaEncryption::default());
    match name {
        "stale_empty_next_to_complete" => {
            fixture.put("done", &[1; 100], 2 * DAY);
            fixture.put("done_partial", &[], 2 * DAY);
            fixture.put("done_partial.meta", &[0; 20], 2 * DAY);
            let removed = fixture.remove_stale();
            let size = fs::metadata(fixture.path("done")).map_or(-1, |metadata| metadata.len() as i64);
            let exists = |name| fixture.exists(name);
            vec![removed, exists("done"), json!(size), exists("done_partial"), exists("done_partial.meta")]
        }
        "stale_many_leftovers" => {
            for index in 0..300 {
                fixture.put(&format!("bulk-{index}_partial"), &[], 2 * DAY);
                fixture.put(&format!("bulk-{index}_partial.meta"), &[0; 20], 2 * DAY);
            }
            let removed = fixture.remove_stale();
            let remaining = names(&fixture.root).iter().filter(|name| name.starts_with("bulk-")).count();
            vec![removed, json!(remaining), fixture.remove_stale()]
        }
        "stale_recent_empty_kept" => {
            fixture.leave_partial("recent", 3600);
            vec![fixture.remove_stale(), fixture.exists("recent_partial"), fixture.exists("recent_partial.meta")]
        }
        "stale_old_with_data_kept" => {
            fixture.put("started_partial", &[1], 2 * DAY);
            fixture.put("started_partial.meta", &[0; 20], 2 * DAY);
            vec![fixture.remove_stale(), fixture.exists("started_partial"), fixture.exists("started_partial.meta")]
        }
        "stale_active_download_cancel" => {
            fixture.leave_partial("active", 2 * DAY);
            let request = fixture.fetch("active");
            let mut reads = vec![fixture.exists("active_partial")];
            for name in ["active_partial", "active_partial.meta"] {
                set_time(&fixture.path(name), ago(2 * DAY));
            }
            reads.push(fixture.remove_stale());
            let files = |fixture: &Fixture| ["active_partial", "active_partial.meta"].map(|name| fixture.exists(name));
            reads.extend(files(&fixture));
            fixture.cancel("active", request);
            reads.push(fixture.remove_stale());
            reads.extend(files(&fixture));
            reads
        }
        "stale_symlinks_dirs_kept" => {
            fixture.put("target", &[], 2 * DAY);
            let link = fixture.path("linked_partial");
            symlink(fixture.path("target"), &link).expect("link");
            let date = format!("@{}", timestamp(ago(2 * DAY)));
            assert!(Command::new("touch").args(["-h", "-d", &date]).arg(link).status().expect("touch").success());
            set_time(&new_folder(&fixture.root, "folder_partial"), ago(2 * DAY));
            let removed = fixture.remove_stale();
            let kept = ["linked_partial", "folder_partial", "target"].map(|name| fixture.exists(name));
            [removed].into_iter().chain(kept).collect()
        }
        "stale_removed_downloads_again" => {
            fixture.leave_partial("again", 2 * DAY);
            let removed = fixture.remove_stale();
            let request = fixture.fetch("again");
            let is_recreated = fixture.exists("again_partial.meta");
            fixture.cancel("again", request);
            vec![removed, is_recreated]
        }
        name => unsupported(name),
    }
}

fn waits_for_active_write() -> Vec<Value> {
    let access = &MediaAccess::default();
    let ticket = &access.ticket("private").expect("ticket");
    let ((entered, has_entered), (finish, may_finish)) = (channel(), channel::<()>());
    let ((written, is_written), (suspended, is_suspended)) = (channel(), channel());
    let mut reads = thread::scope(|scope| {
        scope.spawn(move || {
            access.write(ticket, &[], || {
                entered.send(()).expect("receiver");
                let _ = may_finish.recv_timeout(PATIENCE);
            });
            written.send(()).expect("receiver");
        });
        has_entered.recv_timeout(PATIENCE).expect("the write starts");
        scope.spawn(|| {
            access.suspend(&id_set("private"));
            suspended.send(()).expect("receiver");
        });
        let is_blocked = is_suspended.recv_timeout(Duration::from_millis(50)).is_err();
        finish.send(()).expect("receiver");
        let is_done = [&is_written, &is_suspended].map(|receiver| receiver.recv_timeout(PATIENCE).is_ok());
        vec![json!(is_blocked), json!(is_done[0]), json!(is_done[1])]
    });
    let mut stale_writes = 0;
    reads.push(json!(access.write(ticket, &[], || stale_writes += 1).is_some()));
    access.resume("private");
    reads.push(json!(access.write(ticket, &[], || stale_writes += 1).is_some()));
    reads.push(json!(access.write(&access.ticket("private").expect("ticket"), &[], || ()).is_some()));
    reads.push(json!(stale_writes));
    reads
}

fn beside_slow_write() -> Vec<Value> {
    let access = &MediaAccess::default();
    let ((entered, has_entered), (finish, may_finish)) = (channel(), channel::<()>());
    let (done, is_done) = channel();
    thread::scope(|scope| {
        scope.spawn(move || {
            access.write(&access.ticket("slow").expect("ticket"), &[], || {
                entered.send(()).expect("receiver");
                let _ = may_finish.recv_timeout(PATIENCE);
            })
        });
        has_entered.recv_timeout(PATIENCE).expect("the write starts");
        scope.spawn(|| {
            let is_written = access.write(&access.ticket("other").expect("ticket"), &[], || ()).is_some();
            access.suspend(&id_set("third"));
            access.resume("third");
            done.send(is_written).expect("receiver");
        });
        let result = is_done.recv_timeout(Duration::from_secs(1));
        finish.send(()).expect("receiver");
        vec![json!(if result.is_ok() { "success" } else { "timedOut" }), json!(result.ok())]
    })
}

fn inside_own_write() -> Vec<Value> {
    let access = Arc::new(MediaAccess::default());
    let (done, is_done) = channel();
    let writer = access.clone();
    thread::spawn(move || {
        let ticket = || writer.ticket("private").expect("ticket");
        writer.write(&ticket(), &[], || writer.write(&ticket(), &[], || writer.suspend(&id_set("private"))));
        done.send(()).expect("receiver");
    });
    let result = is_done.recv_timeout(Duration::from_secs(2));
    let result = if result.is_ok() { "success" } else { "timedOut" };
    vec![json!(result), json!(access.ticket("private").map(|_| "lease"))]
}

fn wait_after_resume() -> Vec<Value> {
    let access = &MediaAccess::default();
    let generations = access.invalidate(&id_set("private"));
    access.resume("private");
    let events = Mutex::new(Vec::new());
    let log = &|event: &'static str| events.lock().expect("events").push(event);
    let ((entered, has_entered), (finish, may_finish)) = (channel(), channel::<()>());
    let (waited, has_waited) = channel();
    let is_waited = thread::scope(|scope| {
        scope.spawn(move || {
            access.write(&access.ticket("private").expect("ticket"), &[], || {
                log("writer");
                entered.send(()).expect("receiver");
                let _ = may_finish.recv_timeout(PATIENCE);
            });
            log("released");
        });
        has_entered.recv_timeout(PATIENCE).expect("the write starts");
        scope.spawn(|| {
            access.wait_for_writers(&generations);
            log("wait returned");
            waited.send(()).expect("receiver");
        });
        let is_waited = has_waited.recv_timeout(Duration::from_secs(1)).is_ok();
        log("release");
        finish.send(()).expect("receiver");
        is_waited
    });
    vec![json!(is_waited), json!(events.into_inner().expect("events"))]
}

fn suspension(directory: &str, name: &str) -> Vec<Value> {
    match name {
        "susp_waits_active_write" => return waits_for_active_write(),
        "susp_unrelated_no_wait_slow" => return beside_slow_write(),
        "susp_inside_own_write_no_deadlock" => return inside_own_write(),
        "susp_purge_no_wait_post_resume" => return wait_after_resume(),
        _ => {}
    }
    let mut fixture = Fixture::new(directory, name, true, MediaEncryption::default());
    if name.contains("repr") || name == "susp_new_fetch_restart" {
        return cached(fixture, name);
    }
    let folder = fixture.probe.folder().clone();
    let cached = |id: &str| format!("cache/{id}:thumbnail");
    match name {
        "susp_resume_no_revive" => {
            let ticket = folder.ticket(SECRET).expect("ticket");
            folder.suspend(&id_set(SECRET));
            folder.resume(SECRET);
            let _ = folder.store(&ticket, b"stale-original");
            let content = CachedContent::Bytes(b"stale-cache");
            let result = fixture.probe.media.store_cached(&ticket, "thumbnail", CacheKind::General, content);
            drop(result.expect("cached storage"));
            let mut reads = vec![fixture.exists(SECRET), fixture.exists(&cached(SECRET))];
            fixture.store(SECRET, "authorized");
            fixture.cache(SECRET, "thumbnail", CacheKind::General, "fresh");
            reads.extend([SECRET, &cached(SECRET)].map(|name| json!(fixture.string(name))));
            reads
        }
        "susp_unrelated_write_copy" => {
            folder.suspend(&id_set(SECRET));
            fixture.store(ORDINARY, "ordinary");
            fixture.cache(ORDINARY, "thumbnail", CacheKind::General, "ordinary-cache");
            if let (Some(source), Some(target)) = (folder.ticket(ORDINARY), folder.ticket(SECRET)) {
                folder.copy_to(&source, &target).expect("files");
            }
            let contents = [ORDINARY, &cached(ORDINARY)].map(|name| json!(fixture.string(name)));
            contents.into_iter().chain([fixture.exists(SECRET)]).collect()
        }
        "susp_completed_path_no_link" => {
            fixture.store(SECRET, "private");
            fixture.store(ORDINARY, "ordinary");
            folder.suspend(&id_set(SECRET));
            let link =
                |id| fixture.link(id, "mp4").map(|path| path.strip_prefix(&fixture.root).expect("root").to_owned());
            let secret = format!("{SECRET}.mp4");
            let ordinary = format!("{ORDINARY}.mp4");
            vec![json!(link(SECRET)), fixture.exists(&secret), json!(link(ORDINARY)), json!(fixture.string(&ordinary))]
        }
        "susp_restore_pending_purge" => {
            fixture.store(SECRET, "voice");
            let purge = folder.begin_purge(&id_set(SECRET), false);
            let is_restored = folder.is_suspended(SECRET);
            if is_restored {
                folder.resume(SECRET);
                fixture.store(SECRET, "voice");
            }
            fixture.probe.media.purge(&purge);
            vec![json!(is_restored), json!(folder.is_suspended(SECRET)), json!(fixture.string(SECRET))]
        }
        "susp_journal_keeps_other_instance" => {
            let mut other = open(&fixture.root, false, MediaEncryption::default());
            let purge = folder.begin_purge(&id_set(SECRET), false);
            other.purge_ids(&[ORDINARY], false);
            let text = string(&fixture.journal());
            fixture.probe.media.purge(&purge);
            vec![json!(text)]
        }
        "susp_damaged_journal_replaced" => {
            fixture.store(SECRET, "private");
            new_folder(&fixture.root, PURGE_JOURNAL);
            put(fixture.journal(), format!("{{broken\n[\"{SECRET}\"]\n").as_bytes());
            fixture.relaunch();
            vec![fixture.exists(SECRET), json!(fixture.journal().exists())]
        }
        "susp_scan_dotted_ids" => {
            let ids = ["AlbumCoverResource-2-Mr", "AlbumCoverResource-2-Mr. Brightside-Killers"];
            for (id, content) in ids.iter().zip(["short", "long"]) {
                fixture.store(id, content);
                fixture.link(id, "jpg").expect("link");
            }
            fixture.probe.purge_ids(&ids[..1], true);
            let links = ids.map(|id| format!("{id}.jpg"));
            let strings = [ids[1], &links[1]].map(|name| json!(fixture.string(name)));
            [ids[0], &links[0]].map(|name| fixture.exists(name)).into_iter().chain(strings).collect()
        }
        "susp_scan_any_ext_dot_free" => {
            fixture.store(SECRET, "private");
            let links = ["properties", "текст", "tar_gz", "jpg"].map(|name| fixture.path(&format!("{SECRET}.{name}")));
            for link in &links {
                fs::hard_link(fixture.path(SECRET), link).expect("link");
            }
            fixture.probe.purge_ids(&[SECRET], true);
            vec![json!(links.iter().filter(|link| link.exists()).count())]
        }
        "susp_scan_colons" => {
            let ids = ["AlbumCoverResource-2-Re: Song-Artist", "telegram-local-file-7", "AlbumCoverResource-2-Re"];
            let sticker = "2animated-sticker-w:240.0-h:240.0-v1";
            let plain = format!("cache/{}:thumb", ids[2]);
            let steps = [
                vec![format!("cache/{}:thumb", ids[0]), format!("cache/{}_partial:thumb", ids[0]), plain.clone()],
                vec![
                    format!("cache/{}:{sticker}", ids[1]),
                    format!("cache/{}_partial:{sticker}", ids[1]),
                    "cache/telegram-local-file-70:thumb".to_owned(),
                ],
                vec![plain],
            ];
            for name in steps.iter().flatten() {
                put(fixture.path(name), b"cache");
            }
            let purge = |(id, files): (&str, &Vec<String>)| {
                fixture.probe.purge_ids(&[id], true);
                files.iter().map(|name| fixture.exists(name)).collect()
            };
            ids.into_iter().zip(&steps).map(purge).collect()
        }
        "susp_purge_tracked_no_scan" => {
            let (secret, ordinary) = (fixture.seed(SECRET, true), fixture.seed(ORDINARY, true));
            fixture.probe.purge_ids(&[SECRET], false);
            let left = [&secret, &ordinary].map(|files| json!(remaining(files)));
            let is_stored = fixture.probe.store(SECRET, b"stale").is_ok();
            assert_eq!(is_stored, secret[0].exists());
            let counts = [json!(secret.len()), json!(ordinary.len())];
            counts.into_iter().chain(left).chain([json!(is_stored)]).collect()
        }
        "susp_purge_scan_untracked" => {
            let (secret, ordinary) = (fixture.seed(SECRET, false), fixture.seed(ORDINARY, false));
            fixture.probe.purge_ids(&[SECRET], true);
            [secret.len(), ordinary.len(), remaining(&secret), remaining(&ordinary)].map(|count| json!(count)).to_vec()
        }
        "susp_relaunch_interrupted_purge" => {
            let files = fixture.seed(SECRET, false);
            let _unfinished = folder.begin_purge(&id_set(SECRET), false);
            let is_there = files[0].exists();
            fixture.simulate_crash();
            fixture.relaunch();
            vec![json!(files.len()), json!(is_there), json!(remaining(&files))]
        }
        "susp_launch_leaves_live_alone" => {
            let files = fixture.seed(SECRET, true);
            fixture.relaunch();
            vec![json!(files.len()), json!(remaining(&files))]
        }
        "susp_relaunch_reused_pid" => {
            let files = [fixture.seed(SECRET, true), fixture.seed(ORDINARY, true)].concat();
            let mut other = Command::new("sleep").arg("30").spawn().expect("sleep");
            let process = other.id();
            fixture.rewrite_journal(|row| row[1] = json!(if row[0] == SECRET { process } else { 1 }));
            fixture.relaunch();
            other.kill().and_then(|()| other.wait()).expect("the end of sleep");
            vec![json!(files.len()), json!(remaining(&files))]
        }
        "susp_relaunch_dead_instance_same_pid" => {
            let files = fixture.seed(SECRET, true);
            fixture.rewrite_journal(|row| *row.last_mut().expect("instance") = json!("another-instance"));
            fixture.relaunch();
            vec![json!(files.len()), json!(remaining(&files))]
        }
        "susp_second_lock_cycle_journal" => {
            fixture.seed(SECRET, true);
            let mut reads = vec![fixture.journal_names()];
            fixture.probe.purge_ids(&[SECRET], false);
            reads.push(fixture.journal_names());
            folder.track(SECRET);
            folder.resume(SECRET);
            fixture.store(SECRET, "again");
            fixture.link(SECRET, "jpg").expect("link");
            reads.push(fixture.journal_names());
            fixture.simulate_crash();
            fixture.relaunch();
            reads.extend([SECRET.to_owned(), format!("{SECRET}.jpg")].map(|name| fixture.exists(&name)));
            reads
        }
        "susp_journal_hidden_in_root" => {
            fixture.seed(SECRET, true);
            let mut visible = names(&fixture.root);
            visible.retain(|name| !name.starts_with('.'));
            visible.sort();
            vec![json!(visible), fixture.journal_names()]
        }
        "susp_lock_purge_keeps_backstop" => {
            folder.track(SECRET);
            fixture.store(SECRET, "voice");
            fixture.link(SECRET, "ogg").expect("link");
            fixture.cache(SECRET, "waveform", CacheKind::General, "waveform");
            let leftovers = [format!("{SECRET}.ogg"), format!("cache/{SECRET}:waveform")];
            let remaining = || json!(leftovers.iter().filter(|name| fixture.path(name).exists()).count());
            fixture.simulate_crash();
            let mut launched = open(&fixture.root, false, MediaEncryption::default());
            let purge = launched.folder().begin_purge(&id_set(SECRET), true);
            launched.folder().track(SECRET);
            launched.folder().resume(SECRET);
            launched.store(SECRET, b"restored").expect("file");
            launched.media.purge(&purge);
            launched.purge_ids(&[SECRET], false);
            let kept = remaining();
            fixture.relaunch();
            vec![kept, remaining()]
        }
        name => unsupported(name),
    }
}

fn cached(fixture: Fixture, name: &str) -> Vec<Value> {
    let folder = fixture.probe.folder().clone();
    let is_there = |id: &str| {
        let names = [format!("cache/{id}_partial:thumbnail"), format!("cache/{id}:thumbnail")];
        names.map(|name| json!(fixture.root.join(name).exists()))
    };
    let mut requests = Requests::new(fixture.probe, &|_, data| json!(data.is_complete));
    let whole = query("thumbnail", None, true);
    match name {
        "susp_async_repr_no_partial" => {
            requests.request(SECRET, &whole, true);
            folder.suspend(&id_set(SECRET));
            requests.close(SECRET);
            let is_stopped = requests.stopped == requests.makes;
            requests.receive(CachedPart::Bytes(b"late secret"));
            requests.receive(CachedPart::End);
            [json!(if is_stopped { "success" } else { "timedOut" })].into_iter().chain(is_there(SECRET)).collect()
        }
        "susp_drops_queued_repr" | "susp_custom_repr_old_gen" => {
            requests.request(SECRET, &whole, true);
            folder.suspend(&id_set(SECRET));
            folder.resume(SECRET);
            requests.receive(CachedPart::Bytes(b"late secret"));
            requests.receive(CachedPart::End);
            requests.close(SECRET);
            is_there(SECRET).to_vec()
        }
        "susp_queued_temp_repr_discarded" => {
            requests.request(SECRET, &whole, true);
            let source = put(fixture.root.join("temporary-thumbnail"), b"private thumbnail");
            folder.suspend(&id_set(SECRET));
            requests.receive(CachedPart::File(&source));
            requests.close(SECRET);
            let [_, is_complete] = is_there(SECRET);
            vec![json!(source.exists()), is_complete]
        }
        "susp_one_no_cancel_other_repr" => {
            requests.request(SECRET, &whole, true);
            requests.request(ORDINARY, &whole, true);
            folder.suspend(&id_set(SECRET));
            requests.close(SECRET);
            let [secret, ordinary] = requests.makes[..] else { panic!("two things to make") };
            requests.receive_for(secret, CachedPart::Bytes(b"private"));
            requests.receive_for(ordinary, CachedPart::Bytes(b"ordinary"));
            requests.receive_for(ordinary, CachedPart::End);
            let [is_partial, _] = is_there(SECRET);
            vec![is_partial, json!(string(&folder.cached(ORDINARY, "thumbnail", CacheKind::General)))]
        }
        "susp_new_fetch_restart" => {
            let ticket = folder.ticket(SECRET).expect("ticket");
            folder.suspend(&id_set(SECRET));
            let refused = requests.request_with(&ticket, &whole, true);
            let is_refused = folder.ticket(SECRET).is_none() && requests.seen(refused) == [json!("failed")];
            let mut reads = vec![json!(is_refused), json!(requests.makes.len())];
            folder.resume(SECRET);
            requests.request(SECRET, &query("thumbnail", None, false), true);
            requests.receive(CachedPart::Bytes(b"new"));
            let partial = string(&fixture.root.join(format!("cache/{SECRET}_partial:thumbnail")));
            reads.extend([json!(requests.makes.len()), json!(partial)]);
            reads
        }
        name => unsupported(name),
    }
}

pub fn signature(path: &Path) -> Value {
    json!(fs::read(path).ok().map(|bytes| hex(&bytes[..8])))
}

fn base64(bytes: &[u8]) -> String {
    const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut encoded = String::new();
    for chunk in bytes.chunks(3) {
        let bits = (0..3).fold(0, |bits, index| bits << 8 | usize::from(chunk.get(index).copied().unwrap_or(0)));
        let digits = (0..4).map(|index| char::from(ALPHABET[bits >> (18 - 6 * index) & 63]));
        encoded.extend(digits.take(chunk.len() + 1));
        encoded.extend(std::iter::repeat_n('=', 3 - chunk.len()));
    }
    encoded
}

fn encrypted_copies(fixture: Fixture) -> Vec<Value> {
    let mut probe = fixture.probe;
    let folder = probe.folder().clone();
    let data = payload(50_000, 1);
    let read = |path: &Path| {
        let content = folder.encryption().open(path).ok().and_then(|reader| reader.read_all());
        json!(content.map(|bytes| base64(&bytes)))
    };
    let stored = probe.store_cached("res", "data-repr", CacheKind::General, CachedContent::Bytes(&data));
    let stored = stored.expect("cached file");
    let mut reads = vec![signature(&stored), read(&stored)];
    let source = put(fixture.root.with_file_name("repr-temp"), &data);
    let streamed = [CachedPart::Bytes(&data[..20_000]), CachedPart::Bytes(&data[20_000..]), CachedPart::End];
    let mut requests = Requests::new(probe, &|_, data| json!([data.path, data.size]));
    for (variant, parts) in [("temp", &[CachedPart::File(&source)][..]), ("streamed", &streamed)] {
        let whole = query(variant, None, true);
        let made = requests.request("res", &whole, true);
        for part in parts {
            requests.receive(*part);
        }
        let again = requests.request("res", &whole, false);
        let (made, again) = (&requests.seen(made)[1], &requests.seen(again)[0]);
        let path = Path::new(text(&made[0]));
        reads.push(json!([made[1], signature(path), read(path), again[1]]));
    }
    let mut probe = requests.probe;
    probe.store("from", &data).expect("file");
    let [from, copied, moved] = ["from", "copied", "moved"].map(|id| folder.ticket(id).expect("ticket"));
    folder.copy_to(&from, &copied).expect("a copy");
    folder.move_to(&from, &moved).expect("a new place");
    reads.push(json!(folder.files("from").complete.exists()));
    for id in ["copied", "moved"] {
        let whole = probe.data(id, 0, i64::MAX);
        reads.extend([json!(whole.size), read(&whole.path)]);
    }
    probe.purge_ids(&["moved"], false);
    reads.push(json!(folder.files("moved").complete.exists()));
    reads
}

fn encryption(directory: &str, name: &str) -> Vec<Value> {
    let fixture = |encryption| Fixture::new(directory, name, false, encryption);
    match name {
        "enc_writes_flag_off" => {
            let mut fixture = fixture(spread_key(false));
            let folder = fixture.probe.folder().clone();
            let ticket = |id: &str| folder.ticket(id).expect("ticket");
            let data = payload(70_000, 1);
            let source = put(fixture.root.with_file_name("copy-source"), &data);
            fixture.probe.store("a", &data).expect("file");
            let is_copied = folder.copy_in(&ticket("b"), &source).is_ok();
            folder.move_in(&ticket("c"), &source).expect("file");
            let cached =
                fixture.probe.store_cached("a", "repr", CacheKind::General, CachedContent::Bytes(&data)).expect("file");
            fixture.probe.store_range("p", 100, &data[100..200]);
            fixture.probe.store_range("p", 0, &data[..100]);
            let [first, second, third] = ["a", "b", "c"].map(|name| contents(&fixture.path(name)));
            let partial = contents(&fixture.path("p_partial"));
            vec![first, json!(is_copied), second, third, json!(source.exists()), contents(&cached), partial]
        }
        "enc_no_key_plain" => {
            let mut fixture = fixture(MediaEncryption::new(|| None, true));
            let data = payload(4096, 1);
            fixture.probe.store("a", &data).expect("file");
            fixture.probe.store_range("p", 0, &data[..100]);
            vec![contents(&fixture.path("a")), contents(&fixture.path("p_partial"))]
        }
        "enc_relaunch_no_provider" => {
            let mut writer = fixture(spread_key(true));
            let data = payload(20_000, 1);
            writer.probe.store("complete", &data).expect("file");
            writer.probe.store_range("partial", 0, &data[..100]);
            let (complete, partial) = (writer.path("complete"), writer.path("partial_partial"));
            let root = writer.root.clone();
            drop(writer);
            let before = contents(&partial);
            let mut probe = open(&root, false, MediaEncryption::default());
            let folder = probe.folder().clone();
            let mut reads = vec![signature(&complete), signature(&partial), json!(folder.encryption().is_configured())];
            reads.push(read(folder.encryption(), &complete));
            reads.push(json!(folder.read("complete", 0..100).map(|bytes| bytes.len())));
            let whole = probe.data("complete", 0, i64::MAX);
            reads.push(json!(if whole.is_complete { whole.size } else { -1 }));
            for _ in 0..2 {
                let part = probe.data("complete", 0, 100);
                let content = probe.read(&part);
                let is_complete = part.is_complete && content.is_some();
                reads.push(json!([hex(&content.unwrap_or_default()), is_complete]));
            }
            probe.store_range("partial", 100, &data[100..200]);
            let size = fs::metadata(&complete).map_or(-1, |metadata| metadata.len() as i64);
            reads.extend([before, contents(&partial), json!(root.join("partial").exists()), json!(size)]);
            reads
        }
        "enc_scratch_swept_not_indexed" => {
            let fixture = fixture(MediaEncryption::default());
            let leftovers =
                ["a.mbtmp", "b_partial.mbrotate", "c.mbcopy", "cache/d:repr.mbtmp", "short-cache/e:repr.mbtmp"];
            let files = [&leftovers[..], &["f.mbtmpx", "g", "h.mbtmp.jpg"]].concat();
            files.iter().for_each(|name| fixture.put(name, &[0; 10], 3600));
            fixture.put("i.mbtmp", &[0; 10], 0);
            new_folder(&fixture.root, "j.mbtmp");
            let used = fixture.probe.folder().resource_files();
            let used = used.iter().map(|file| json!([file.name, file.id, file.size])).collect();
            put(fixture.path(CONFIGURED_MARKER), &[]);
            remove_scratch_files(&fixture.root, timestamp(ago(600)));
            let all = files.into_iter().chain(["i.mbtmp", "j.mbtmp"]);
            vec![used, all.map(|name| fixture.exists(name)).collect()]
        }
        "enc_repr_copy_move_purge" => encrypted_copies(fixture(spread_key(true))),
        "enc_cleanup_keeps_marker_journal" => {
            let root = new_folder(Path::new(directory), name);
            new_folder(&root, PURGE_JOURNAL);
            let files = [CONFIGURED_MARKER.to_owned(), format!("{PURGE_JOURNAL}/entry"), "ordinary".to_owned()];
            let files = files.map(|name| put(root.join(name), &[0; 4]));
            files.iter().for_each(|path| set_time(path, ago(30 * DAY)));
            let now = SystemTime::now();
            set_time(&put(root.join("fresh"), &[0; 4]), now + Duration::from_secs(3600));
            let mut found = FileList::default();
            for older_than in [timestamp(now) as i32, 0] {
                scan(&root, older_than, true, &mut found, &mut ScanResult::default(), &|| false);
            }
            let mut mapped: Vec<_> = found.oldest_first().flat_map(|file| file.paths).collect();
            mapped.sort();
            [json!(mapped)].into_iter().chain(files.map(|path| json!(path.exists()))).collect()
        }
        name => unsupported(name),
    }
}

pub fn run(directory: &str, name: &str) -> Option<Vec<Value>> {
    let run = match name.split_once('_')?.0 {
        "stale" => stale,
        "susp" => suspension,
        "enc"
            if ["flag_off", "key_plain", "no_provider", "marker_journal", "move_purge", "not_indexed"]
                .iter()
                .any(|end| name.ends_with(end)) =>
        {
            encryption
        }
        _ => return None,
    };
    Some(run(directory, name))
}

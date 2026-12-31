use std::collections::BTreeSet;
use std::fs::{self, File};
use std::path::{Path, PathBuf};
use std::sync::mpsc::{self, Receiver, Sender};
use std::thread;
use std::time::{Duration, Instant, SystemTime};

use postbox_core::files::FileInfo;
use postbox_core::media_cleanup::{
    clamped_time, Cleaned, CleanupObserver, Folders, FoundFiles, Limits, MediaCleanup, Scan, Scanned, NO_LIMIT,
};
use postbox_core::media_index::{MediaIndex, MediaReference};
use serde_json::{json, Value};

use crate::media_index::{id, names, open};
use crate::system::{file_name, remove_folder, set_time, symlink};
use crate::{int, list, long, text, unsupported};

const DAY: u64 = 86_400;
const MEBIBYTE: u64 = 1 << 20;
const PATIENCE: Duration = Duration::from_secs(25);

enum Event {
    Started,
    Finished(Cleaned),
}

struct Reporter(Sender<Event>);

impl CleanupObserver for Reporter {
    fn started(&mut self) {
        let _ = self.0.send(Event::Started);
    }

    fn finished(&mut self, cleaned: Cleaned) {
        let _ = self.0.send(Event::Finished(cleaned));
    }
}

struct Media {
    root: PathBuf,
    folder: PathBuf,
}

struct Running {
    cleanup: MediaCleanup,
    events: Receiver<Event>,
}

impl Media {
    fn new(directory: &str, name: &str) -> Self {
        let root = Path::new(directory).join(format!("cleanup-{name}"));
        let folder = root.join("media");
        for name in ["cache", "animation-cache", "short-cache"] {
            fs::create_dir_all(folder.join(name)).expect("folder");
        }
        Self { root, folder }
    }

    fn path(&self, name: &str) -> PathBuf {
        self.folder.join(&*file_name(name))
    }

    fn write(&self, name: &str, size: u64) -> PathBuf {
        let path = self.path(name);
        fs::create_dir_all(path.parent().expect("folder")).expect("folder");
        File::create(&path).and_then(|file| file.set_len(size)).expect("file");
        path
    }

    fn write_aged(&self, name: &str, size: u64, age: u64) -> PathBuf {
        let path = self.write(name, size);
        set_time(&path, SystemTime::now() - Duration::from_secs(age));
        path
    }

    fn write_many(&self, count: usize) {
        (0..count).for_each(|index| drop(self.write(&format!("cache/many/f{index}"), 0)));
    }

    fn start(&self, delay: Duration) -> Running {
        let folders = Folders {
            caches: vec![self.path("cache"), self.path("animation-cache"), self.path("absent")],
            short_lived: vec![self.path("short-cache")],
            resources: self.folder.clone(),
        };
        let (sender, events) = mpsc::channel();
        Running { cleanup: MediaCleanup::new(folders, delay, Reporter(sender)), events }
    }

    fn clean(&self, limits: Limits, watched: &[&Path]) -> Vec<Value> {
        let running = self.start(Duration::ZERO);
        running.cleanup.set_limits(limits);
        let finished = running.finished().is_some();
        let kept = watched.iter().map(|path| json!(exists(path)));
        [json!(u8::from(finished))].into_iter().chain(kept).collect()
    }
}

impl Running {
    fn next(&self) -> Option<Event> {
        self.events.recv_timeout(PATIENCE).ok()
    }

    fn finished(&self) -> Option<Cleaned> {
        loop {
            if let Event::Finished(cleaned) = self.next()? {
                return Some(cleaned);
            }
        }
    }
}

fn limits(cache_age: i32, short_lived_age: i32, gigabytes: i32) -> Limits {
    Limits { cache_age, short_lived_age, gigabytes }
}

fn at(seconds: u64) -> SystemTime {
    SystemTime::UNIX_EPOCH + Duration::from_secs(seconds)
}

pub fn exists(path: &Path) -> bool {
    path.symlink_metadata().is_ok()
}

fn modified(path: &Path) -> Option<i64> {
    FileInfo::following(path).ok().map(|file| file.modified.0)
}

pub fn seconds_now() -> i64 {
    SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).expect("time").as_secs() as i64
}

fn slashed(path: &Path) -> String {
    path.to_string_lossy().replace('\\', "/")
}

fn relative(path: &Path, root: &Path) -> String {
    slashed(path.strip_prefix(root).unwrap_or(path))
}

fn sorted_names(paths: &[PathBuf], root: &Path) -> Vec<String> {
    paths.iter().map(|path| relative(path, root)).collect::<BTreeSet<_>>().into_iter().collect()
}

fn list_files(found: FoundFiles, root: &Path) -> Vec<Value> {
    found.oldest_first().iter().map(|file| json!([file.size, sorted_names(&file.paths, root)])).collect()
}

fn scan(found: &mut FoundFiles, folder: &Path, older_than: i32, is_recursive: bool) -> Scanned {
    found.scan(folder, &Scan { older_than, is_recursive, is_cancelled: &|| false })
}

pub fn times(seconds: &[Value]) -> Vec<Value> {
    seconds.iter().map(|value| json!(clamped_time(long(value)))).collect()
}

pub fn scan_cache(directory: &str, op: &[Value]) -> Vec<Value> {
    let root = Path::new(directory).join("files-scan");
    let cache = root.join("cache");
    fs::create_dir_all(cache.join("sub")).expect("folder");
    fs::create_dir_all(root.join("outside")).expect("folder");
    let write = |path: &str, size: usize, time| {
        fs::write(root.join(path), vec![42; size]).expect("file");
        set_time(root.join(path), at(time));
    };
    write("cache/old", 5, 100);
    write("cache/item", 17, 200);
    fs::hard_link(cache.join("item"), cache.join("item_partial")).expect("link");
    write("cache/new", 23, 300);
    write("cache/sub/child", 11, 150);
    write("cache/.purge-journal", 7, 10);
    write("cache/.encryption-configured", 8, 10);
    write("outside/safe", 9, 10);
    symlink(root.join("outside"), cache.join("outside-link")).expect("link");
    let mut found = FoundFiles::default();
    let is_cancelled = op[5].as_bool().expect("cancelled");
    let is_recursive = op[3].as_bool().expect("recursive");
    let scan = Scan { older_than: int(&op[2]), is_recursive, is_cancelled: &|| is_cancelled };
    let scanned = found.scan(&cache, &scan);
    let mut order = list_files(found, &cache);
    order.truncate(op[4].as_u64().expect("limit") as usize);
    let kept =
        ["outside/safe", "cache/.encryption-configured", "cache/.purge-journal"].map(|path| exists(&root.join(path)));
    let removed = sorted_names(&scanned.removed, &cache);
    remove_folder(&root);
    vec![json!(scanned.size), json!(scanned.removed.len()), json!(removed), json!(order), json!(kept)]
}

pub fn cancelled_scan(folder: &str) -> Vec<Value> {
    const CHECKS_BEFORE_THE_SUBFOLDER: usize = 1;
    let scanned = Path::new(folder).join("scan");
    let value = scanned.join("nested/value");
    fs::create_dir_all(scanned.join("nested")).expect("folder");
    fs::write(&value, [0, 1, 2]).expect("file");
    let checks = std::cell::Cell::new(0);
    let is_cancelled = || checks.replace(checks.get() + 1) >= CHECKS_BEFORE_THE_SUBFOLDER;
    let mut found = FoundFiles::default();
    let stopped = found.scan(&scanned, &Scan { older_than: 0, is_recursive: true, is_cancelled: &is_cancelled });
    let finished = scan(&mut found, &scanned, 0, true);
    vec![
        json!(stopped.size),
        json!(stopped.removed.len()),
        json!(finished.size),
        json!(finished.removed.len()),
        json!(value.exists()),
    ]
}

pub fn scan_beside_state(folder: &str) -> Vec<Value> {
    let folder = Path::new(folder).join("scan");
    fs::create_dir_all(folder.join(".purge-journal")).expect("folder");
    let now = SystemTime::now();
    let old = [".encryption-configured", ".purge-journal/entry", "ordinary"].map(|name| folder.join(name));
    for path in &old {
        fs::write(path, [0; 4]).expect("file");
        set_time(path, now - Duration::from_secs(30 * DAY));
    }
    fs::write(folder.join("fresh"), [0; 4]).expect("file");
    set_time(folder.join("fresh"), now + Duration::from_secs(3600));
    let mut found = FoundFiles::default();
    scan(&mut found, &folder, seconds_now() as i32, true);
    scan(&mut found, &folder, 0, true);
    let paths: BTreeSet<_> = found.oldest_first().into_iter().flat_map(|file| file.paths).collect();
    let paths: Vec<_> = paths.iter().map(|path| slashed(path)).collect();
    [json!(paths)].into_iter().chain(old.iter().map(|path| json!(exists(path)))).collect()
}

fn seed(root: &Path, files: &Value, links: &Value) {
    for row in list(files) {
        let path = root.join(text(&row[0]));
        fs::create_dir_all(path.parent().expect("folder")).expect("folder");
        File::create(&path).and_then(|file| file.set_len(row[1].as_u64().expect("size"))).expect("file");
        if let Some(time) = row[2].as_i64() {
            let distance = Duration::from_secs(time.unsigned_abs());
            let epoch = SystemTime::UNIX_EPOCH;
            set_time(&path, if time < 0 { epoch - distance } else { epoch + distance });
        }
    }
    for row in list(links) {
        let (path, target) = (root.join(text(&row[0])), root.join(text(&row[1])));
        fs::create_dir_all(path.parent().expect("folder")).expect("folder");
        match text(&row[2]) {
            "hard" => fs::hard_link(target, path).expect("link"),
            _ => symlink(target, path).expect("link"),
        }
    }
}

fn scan_folders(directory: &str, op: &[Value]) -> Vec<Value> {
    let root = Path::new(directory).join("retention-scan");
    seed(&root, &op[2], &op[3]);
    let (mut listed, mut unlisted) = (FoundFiles::default(), FoundFiles::default());
    let mut output = Vec::new();
    for row in list(&op[4]) {
        let found = if row[2].as_bool().expect("listed") { &mut listed } else { &mut unlisted };
        let scanned = scan(found, &root.join(text(&row[0])), int(&row[1]), false);
        output.push(json!([scanned.size, scanned.removed.len()]));
    }
    output.push(json!(list_files(listed, &root)));
    remove_folder(&root);
    output
}

fn apply(cleaned: &Cleaned, resources: &mut MediaIndex, cache: &mut MediaIndex) {
    let paths: Vec<_> = cleaned.cached_paths.iter().map(|path| slashed(path).into_bytes()).collect();
    resources.remove(&cleaned.resource_ids).and_then(|()| cache.remove(&paths)).expect("the indexes are written");
}

fn clean_media(directory: &str, op: &[Value]) -> Vec<Value> {
    let media = Media::new(directory, "retention");
    let [mut resources, mut cache] =
        ["resources", "cache-index"].map(|name| open(&media.root.join(name).to_string_lossy(), false));
    seed(&media.folder, &op[5], &op[6]);
    let reference = MediaReference { peer: 1, namespace: 0, message: 1 };
    let path = |name: &Value| slashed(&media.path(text(name))).into_bytes();
    let resource_ids: Vec<_> = list(&op[7]).iter().map(id).collect();
    let cache_ids: Vec<_> = list(&op[8]).iter().map(path).collect();
    for (index, ids) in [(&mut resources, &resource_ids), (&mut cache, &cache_ids)] {
        ids.iter().for_each(|id| index.add(reference, id, 0).expect("the index is written"));
    }
    let running = media.start(Duration::ZERO);
    running.cleanup.set_limits(limits(NO_LIMIT, NO_LIMIT, NO_LIMIT));
    running.cleanup.set_limits(limits(int(&op[2]), int(&op[3]), int(&op[4])));
    let cleaned = running.finished().expect("the cleanup finishes");
    apply(&cleaned, &mut resources, &mut cache);
    let all = list(&op[5]).iter().chain(list(&op[6])).map(|row| text(&row[0]));
    let existing: BTreeSet<_> = all.filter(|name| exists(&media.path(name))).collect();
    let known = |index: &MediaIndex, ids: &[_]| -> Vec<_> {
        index.entries(ids).expect("the index is read").into_iter().map(|entry| entry.id).collect()
    };
    let cached = known(&cache, &cache_ids);
    let cached = cached.iter().map(|id| relative(Path::new(&*String::from_utf8_lossy(id)), &media.folder).into_bytes());
    let counts = (cleaned.short_lived, cleaned.caches, cleaned.over_limit);
    let summary = (counts != (0, 0, 0))
        .then(|| format!("{} short-lived files, {} general files, {} limit files", counts.0, counts.1, counts.2));
    vec![json!(existing), names(known(&resources, &resource_ids)), names(cached.collect()), json!(summary)]
}

fn wait_for_touch(path: &Path, after: i64) -> bool {
    let start = Instant::now();
    while start.elapsed() < Duration::from_secs(20) {
        if modified(path).is_some_and(|time| time > after) {
            return true;
        }
        thread::sleep(Duration::from_millis(25));
    }
    false
}

fn touch_media(directory: &str, op: &[Value]) -> Vec<Value> {
    let media = Media::new(directory, "touch");
    seed(&media.folder, &op[5], &op[6]);
    let watched = media.path(text(&op[5][0][0]));
    let absent = media.path("absent-file");
    let running = media.start(Duration::ZERO);
    running.cleanup.touch([watched.clone(), absent.clone()]);
    running.cleanup.touch([watched.clone()]);
    let touched = wait_for_touch(&watched, 100);
    vec![json!(touched), json!(modified(&media.path(text(&op[5][1][0])))), json!(exists(&absent))]
}

pub fn retention(directory: &str, op: &[Value]) -> Vec<Value> {
    match text(&op[1]) {
        "cleanup" => clean_media(directory, op),
        "touch" => touch_media(directory, op),
        "scan" => scan_folders(directory, op),
        name => unsupported(name),
    }
}

fn touch_batch(media: &Media) -> Vec<Value> {
    let [touched, untouched] = ["touched", "untouched"].map(|name| media.write_aged(name, 10, 5 * DAY));
    let (missing, before) = (media.path("missing"), modified(&untouched));
    let running = media.start(Duration::from_secs(10));
    let now = seconds_now();
    running.cleanup.touch([touched.clone(), missing.clone()]);
    wait_for_touch(&touched, now - 60);
    vec![json!(now), json!(modified(&touched)), json!(before), json!(modified(&untouched)), json!(exists(&missing))]
}

fn touch_thousands(media: &Media) -> Vec<Value> {
    let marker = media.write_aged("marker", 1, 5 * DAY);
    let running = media.start(Duration::from_secs(10));
    let (start, now) = (Instant::now(), seconds_now());
    (0..30_000).for_each(|index| running.cleanup.touch([media.path(&format!("resource-{index}"))]));
    running.cleanup.touch([marker.clone()]);
    wait_for_touch(&marker, now - 60);
    vec![json!(now), json!(modified(&marker)), json!(start.elapsed().as_secs_f64())]
}

fn log_line(event: &Event) -> String {
    match event {
        Event::Started => "started".into(),
        Event::Finished(cleaned) => format!("finished{}", if cleaned.is_cancelled { " (cancelled)" } else { "" }),
    }
}

fn change_limits(media: &Media) -> Vec<Value> {
    media.write_many(8_000);
    let oldest = media.write_aged("oldest", 700 * MEBIBYTE, 3 * DAY);
    let newest = media.write_aged("newest", 500 * MEBIBYTE, DAY);
    let running = media.start(Duration::ZERO);
    running.cleanup.set_limits(limits(NO_LIMIT, 3600, 1));
    let mut events: Vec<Event> = running.next().into_iter().collect();
    let started = events.len();
    running.cleanup.set_limits(limits(NO_LIMIT, 3600, 100));
    let mut finished = 0;
    while let Some(event) = Some(()).filter(|()| finished < 2).and_then(|()| running.next()) {
        finished += usize::from(matches!(event, Event::Finished(_)));
        events.push(event);
    }
    let log: Vec<String> = events.iter().map(log_line).collect();
    vec![
        json!(started),
        json!(finished.min(1)),
        json!(finished),
        json!(exists(&oldest)),
        json!(exists(&newest)),
        json!(log),
    ]
}

fn overlap(media: &Media) -> Vec<Value> {
    media.write_many(6_000);
    let running = media.start(Duration::ZERO);
    let age = |days: i32| days * DAY as i32;
    running.cleanup.set_limits(limits(age(30), 3600, 1));
    let mut events: Vec<Event> = running.next().into_iter().collect();
    running.cleanup.set_limits(limits(age(31), 3600, 1));
    running.cleanup.set_limits(limits(age(32), 3600, 2));
    while let Ok(event) = running.events.recv_timeout(Duration::from_secs(2)) {
        events.push(event);
    }
    let finished = events.iter().filter(|event| matches!(event, Event::Finished(_))).count();
    let mut scans = 0;
    let mut row = |event: &Event| {
        scans += usize::from(matches!(event, Event::Started));
        json!([scans.to_string(), matches!(event, Event::Finished(_))])
    };
    let rows: Vec<Value> = events.iter().map(&mut row).collect();
    vec![json!(finished.min(1)), json!(finished), json!(rows)]
}

fn release(media: &Media) -> Vec<Value> {
    media.write_many(8_000);
    let oldest = media.write_aged("oldest", 700 * MEBIBYTE, 3 * DAY);
    media.write_aged("newest", 500 * MEBIBYTE, DAY);
    let Running { cleanup, events } = media.start(Duration::ZERO);
    cleanup.set_limits(limits(NO_LIMIT, 3600, 1));
    let mut seen: Vec<Event> = events.recv_timeout(PATIENCE).ok().into_iter().collect();
    drop(cleanup);
    seen.extend(events.recv_timeout(PATIENCE).ok());
    let finished = seen.iter().filter(|event| matches!(event, Event::Finished(_))).count();
    vec![json!(finished), json!(exists(&oldest)), json!(seen.iter().map(log_line).collect::<Vec<_>>())]
}

fn scan_link_to_device(media: &Media) -> Vec<Value> {
    symlink("/dev/null", media.path("disabled-cache")).expect("link");
    media.write("normal", 10);
    let mut found = FoundFiles::default();
    let size = scan(&mut found, &media.folder, 0, false).size;
    let paths: Vec<PathBuf> = found.oldest_first().into_iter().flat_map(|file| file.paths).collect();
    vec![json!(size), json!(sorted_names(&paths, &media.folder))]
}

fn scan_equal_sizes(media: &Media) -> Vec<Value> {
    ["one", "two"].iter().for_each(|name| drop(media.write(name, 250)));
    let mut found = FoundFiles::default();
    let size = scan(&mut found, &media.folder, 0, false).size;
    vec![json!(size), json!(found.oldest_first().len())]
}

fn scan_in_order(media: &Media, names: &[String], time: impl Fn(u64) -> u64) -> Vec<Vec<String>> {
    for (index, name) in names.iter().enumerate().rev() {
        set_time(media.write(name, 1), at(time(index as u64)));
    }
    let mut found = FoundFiles::default();
    scan(&mut found, &media.folder, 0, false);
    let paths = |paths: Vec<PathBuf>| paths.iter().map(|path| format!("/{}", relative(path, &media.folder))).collect();
    found.oldest_first().into_iter().map(|file| paths(file.paths)).collect()
}

fn scan_equal_times(media: &Media) -> Vec<Value> {
    let visited = scan_in_order(media, &["x", "y", "z"].map(String::from), |_| 5_000);
    vec![json!(visited.iter().flatten().collect::<BTreeSet<_>>()), json!(visited.len())]
}

pub fn checks(directory: &str, name: &str) -> Vec<Value> {
    let media = Media::new(directory, name);
    let result = match name {
        "scan_1300_pages" => {
            let names: Vec<_> = (0..1_300).map(|index| format!("file-{index:05}")).collect();
            vec![json!(scan_in_order(&media, &names, |index| 10_000 + index))]
        }
        "scan_equal_ts" => scan_equal_times(&media),
        "scan_distinct_equal_size" => scan_equal_sizes(&media),
        "cleanup_device_symlink" => scan_link_to_device(&media),
        "cleanup_touch_batch" => touch_batch(&media),
        "cleanup_touch_30k" => touch_thousands(&media),
        "cleanup_symlink_under_limit" => {
            let target = media.write_aged("big", 600 * MEBIBYTE, 3 * DAY);
            let link = media.path("big.mp4");
            symlink(&target, &link).expect("link");
            let newer = media.write_aged("newer", 300 * MEBIBYTE, DAY);
            media.clean(limits(NO_LIMIT, 3600, 1), &[&target, &link, &newer])
        }
        "cleanup_pre_epoch_eviction" => {
            let ancient = media.write("ancient", 700 * MEBIBYTE);
            set_time(&ancient, SystemTime::UNIX_EPOCH - Duration::from_secs(DAY));
            let recent = media.write_aged("recent", 500 * MEBIBYTE, DAY);
            media.clean(limits(NO_LIMIT, 3600, 1), &[&ancient, &recent])
        }
        "cleanup_short_lived_limit" => {
            let stream = media.write_aged("short-cache/stream", 600 * MEBIBYTE, 30 * 60);
            let older = media.write_aged("resource-a", 700 * MEBIBYTE, 20 * 60);
            let newer = media.write_aged("resource-b", 500 * MEBIBYTE, 10 * 60);
            media.clean(limits(NO_LIMIT, 3600, 1), &[&stream, &older, &newer])
        }
        "cleanup_forever_old_kept" => {
            let paths = ["cache/ancient-representation", "animation-cache/ancient-frames"];
            let [image, frames] = paths.map(|name| media.write_aged(name, 10, 400 * DAY));
            media.clean(limits(NO_LIMIT, 3600, 1), &[&image, &frames])
        }
        "cleanup_no_size_limit" => {
            let old = media.write_aged("cache/old-representation", 700 * MEBIBYTE, 3 * DAY);
            let resource = media.write_aged("resource", 900 * MEBIBYTE, DAY);
            media.clean(limits(7 * DAY as i32, 3600, NO_LIMIT), &[&old, &resource])
        }
        "cleanup_settings_cancel" => change_limits(&media),
        "cleanup_no_overlap" => overlap(&media),
        "cleanup_release_cancel" => release(&media),
        name => unsupported(name),
    };
    remove_folder(&media.root);
    result
}

pub fn cancelled_eviction(directory: &str) -> Vec<Value> {
    let media = Media::new(directory, "eviction");
    let count = 500;
    for index in 0..count {
        let path = media.write(&format!("f{index:04}"), 1);
        set_time(&path, at(1_700_000_000 + index));
    }
    let running = media.start(Duration::ZERO);
    running.cleanup.set_limits(limits(1000, 1000, 0));
    let first = media.path("f0000");
    let start = Instant::now();
    while exists(&first) && start.elapsed() < Duration::from_secs(5) {
        thread::sleep(Duration::from_micros(200));
    }
    running.cleanup.set_limits(limits(NO_LIMIT, NO_LIMIT, NO_LIMIT));
    running.finished().expect("the cleanup finishes");
    let left = (0..count).filter(|index| exists(&media.path(&format!("f{index:04}")))).count();
    vec![json!(left)]
}

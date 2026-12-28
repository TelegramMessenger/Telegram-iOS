use std::cell::Cell;
use std::fs::{self, File, FileTimes};
use std::os::unix::fs::symlink;
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use postbox_core::media_cleanup::{clean, scan, scan_timestamp, FileList, Limits, MediaFolders, ScanResult, FOREVER};
use postbox_core::storage_box::{ContentStats, MediaReference, Stats, StorageBox, StoredItem};
use postbox_core::temp_box::{TempBox, TempItem};
use serde_json::{json, Value};

use crate::{hex, int, list, long, text, unsupported};

fn id(value: &Value) -> Vec<u8> {
    text(value).into()
}

fn ids(values: &[Value]) -> Vec<Vec<u8>> {
    values.iter().map(id).collect()
}

fn names(ids: Vec<Vec<u8>>) -> Value {
    let mut names: Vec<_> = ids.into_iter().map(|id| String::from_utf8(id).expect("text")).collect();
    names.sort_unstable();
    json!(names)
}

fn byte(value: &Value) -> u8 {
    u8::try_from(long(value)).expect("a byte")
}

fn reference(row: &[Value]) -> MediaReference {
    MediaReference { peer: long(&row[0]), message_namespace: byte(&row[1]), message: int(&row[2]) }
}

fn sizes(stats: Option<&Stats>, types: &[Value]) -> Value {
    let size = |kind| stats.and_then(|stats| stats.get(&byte(kind))).map_or(0, |content| content.size);
    types.iter().map(size).collect()
}

fn storage_action(storage: &mut StorageBox, action: &[Value]) -> Result<Option<Value>, postbox_sqlite::Error> {
    match text(&action[0]) {
        "add" => storage.add(reference(&action[1..]), &id(&action[4]), byte(&action[5]))?,
        "batch" => {
            let item = |row: &Value| StoredItem {
                reference: reference(list(row)),
                id: id(&row[3]),
                content_type: byte(&row[4]),
                size: long(&row[5]),
            };
            storage.add_all(&list(&action[1]).iter().map(item).collect::<Vec<_>>())?;
        }
        "size" => storage.set_size(&id(&action[1]), long(&action[2]))?,
        "remove" => storage.remove(&ids(&action[1..]))?,
        "prune" => {
            let types: Vec<_> = list(&action[2]).iter().map(byte).collect();
            let (including, excluding) = (ids(list(&action[3])), ids(list(&action[4])));
            return storage.remove_types(action[1].as_i64(), &types, &including, &excluding).map(names).map(Some);
        }
        "refs" => {
            let mut entries = Vec::new();
            for name in &action[1..] {
                let references = storage.references(&id(name))?;
                if !references.is_empty() {
                    let rows =
                        references.iter().map(|entry| json!([entry.peer, entry.message_namespace, entry.message]));
                    entries.push(json!([name, rows.collect::<Vec<_>>()]));
                }
            }
            return Ok(Some(json!(entries)));
        }
        "filter" => {
            let (peer, kind) = (long(&action[1]), byte(&action[2]));
            let only = storage.items(peer, |own| own == kind)?;
            let others = storage.items(peer, |own| own != kind)?;
            return Ok(Some(json!([names(only), names(others)])));
        }
        "stats" => {
            let (stats, types) = (storage.stats()?, list(&action[1]));
            let peers = list(&action[2]).iter().map(|peer| sizes(stats.peers.get(&long(peer)), types));
            let peers: Value = peers.collect();
            return Ok(Some(json!([storage.total_size(), sizes(Some(&stats.total), types), peers])));
        }
        name => panic!("unknown files storage action {name}"),
    }
    Ok(None)
}

fn seed(path: PathBuf, size: usize, timestamp: u64) {
    fs::write(&path, vec![42; size]).expect("file");
    set_time(&path, UNIX_EPOCH + Duration::from_secs(timestamp));
}

pub fn set_time(path: &Path, time: SystemTime) {
    let file = File::options().write(true).open(path).expect("file");
    file.set_times(FileTimes::new().set_modified(time)).expect("a new date");
}

fn scan_case(root: &str, op: &[Value]) -> Vec<Value> {
    let (root, cache) = (Path::new(root), Path::new(root).join("cache"));
    fs::create_dir_all(cache.join("sub")).expect("folder");
    fs::create_dir_all(root.join("outside")).expect("folder");
    seed(cache.join("old"), 5, 100);
    seed(cache.join("item"), 17, 200);
    fs::hard_link(cache.join("item"), cache.join("item_partial")).expect("link");
    seed(cache.join("new"), 23, 300);
    seed(cache.join("sub/child"), 11, 150);
    seed(cache.join(".purge-journal"), 7, 10);
    seed(cache.join(".encryption-configured"), 8, 10);
    seed(root.join("outside/safe"), 9, 10);
    symlink(root.join("outside"), cache.join("outside-link")).expect("link");
    let relative = |paths: &[PathBuf]| -> Value {
        let mut names: Vec<_> = paths.iter().map(|path| path.strip_prefix(&cache).expect("a file here")).collect();
        names.sort_unstable();
        json!(names)
    };
    let (mut files, mut result) = (FileList::default(), ScanResult::default());
    scan(&cache, int(&op[0]), op[1] == true, &mut files, &mut result, &|| op[3] == true);
    let order = files.oldest_first().take(long(&op[2]) as usize);
    let order: Value = order.map(|file| json!([file.size, relative(&file.paths)])).collect();
    let kept = ["outside/safe", "cache/.encryption-configured", "cache/.purge-journal"];
    let kept = kept.map(|name| root.join(name).exists());
    vec![json!(result.total_size), json!(result.removed.len()), relative(&result.removed), order, json!(kept)]
}

fn temp_case(root: &Path, names: &[Value]) -> Vec<Value> {
    let mut temp = TempBox::new(root, "tests", 1);
    let folder = temp.folder().expect("folder");
    let source = folder.path.join("source");
    fs::write(&source, [0, 1, 255]).expect("file");
    let relative = |path: &Path| json!(path.strip_prefix(root).expect("a temporary path"));
    let base = relative(folder.path.parent().expect("folder"));
    let read = |name| {
        let mut link = || temp.link(&source, text(name)).expect("link");
        let (link, other) = (link(), link());
        let (file, extra) = (temp.file(text(name)).expect("file"), temp.file(text(name)).expect("file"));
        let paths: Value = [&file, &extra, &link, &other].iter().map(|item| relative(&item.path)).collect();
        temp.dispose(link);
        let normalized = relative(&file.path);
        let read = json!([normalized, base, paths, hex(&fs::read(&other.path).expect("file"))]);
        [file, extra, other].into_iter().for_each(|item: TempItem| temp.dispose(item));
        read
    };
    names.iter().map(read).collect()
}

pub fn run(directory: &str, op: &[Value]) -> Vec<Value> {
    let root = format!("{directory}/files-probe");
    match text(&op[1]) {
        "storage" => {
            let mut storage = StorageBox::open(&format!("{root}/storage"), true).expect("storage");
            let read = |action| storage_action(&mut storage, list(action)).expect("a transaction");
            op[2..].iter().filter_map(read).collect()
        }
        "scan" => {
            let folder = format!("{root}/scan");
            let reads = scan_case(&folder, &op[2..]);
            fs::remove_dir_all(&folder).expect("folder");
            reads
        }
        "temp" => temp_case(Path::new(&root), &op[2..]),
        "timestamps" => op[2..].iter().map(|seconds| json!(scan_timestamp(long(seconds)))).collect(),
        name => unsupported(&format!("files {name}")),
    }
}

pub fn stats(directory: &str) -> Vec<Value> {
    let mut storage = StorageBox::open(&format!("{directory}/files-stats"), false).expect("storage");
    let peer = 65;
    let item = |message, id: &str, content_type, size| {
        let reference = MediaReference { peer, message_namespace: 0, message };
        StoredItem { reference, id: id.into(), content_type, size }
    };
    storage.add_all(&[item(21, "generic", 0, 13), item(22, "typed", 2, 7)]).expect("a transaction");
    let stats = storage.stats().expect("a transaction");
    let count = |content: &ContentStats| [json!(content.size), json!(content.messages.len())];
    let sizes = |content: &ContentStats| [json!(content.size), content.messages.values().copied().collect()];
    let own = &stats.peers[&peer];
    [count(&stats.total[&0]), count(&own[&0]), sizes(&stats.total[&2]), sizes(&own[&2])].concat()
}

const DAY: u64 = 86_400;

struct Cleanup {
    folders: MediaFolders,
}

impl Cleanup {
    fn new(directory: &str, name: &str) -> Self {
        let media = Path::new(directory).join(format!("p2mb-{name}/media"));
        let folder = |name: &str| media.join(name);
        let general = vec![folder("cache"), folder("animation-cache")];
        let short_lived = vec![folder("short-cache")];
        for folder in general.iter().chain(&short_lived) {
            fs::create_dir_all(folder).expect("folder");
        }
        Self { folders: MediaFolders { media, general, short_lived } }
    }

    fn file(&self, name: &str, megabytes: u64, age: u64) -> PathBuf {
        let path = self.folders.media.join(name);
        File::create(&path).and_then(|file| file.set_len(megabytes << 20)).expect("file");
        set_time(&path, SystemTime::now() - Duration::from_secs(age));
        path
    }

    fn run(&self, general_seconds: i32, gigabytes: i32, kept: &[&Path]) -> Vec<Value> {
        let now = SystemTime::now().duration_since(UNIX_EPOCH).expect("the current time").as_secs();
        clean(&self.folders, Limits { general_seconds, short_lived_seconds: 3600, gigabytes }, now as i64, &|| false);
        let exists = kept.iter().map(|path| json!(path.symlink_metadata().is_ok()));
        std::iter::once(json!(1)).chain(exists).collect()
    }
}

fn visit(files: FileList) -> Vec<Vec<PathBuf>> {
    files.oldest_first().map(|file| file.paths).collect()
}

pub fn cleanup(directory: &str, name: &str) -> Vec<Value> {
    let cleanup = Cleanup::new(directory, name);
    let media = &cleanup.folders.media;
    let mut files = FileList::default();
    match name {
        "scan_eviction_limit" => {
            for (index, name) in ["/oldest", "/older", "/newer", "/newest"].into_iter().enumerate() {
                files.add(name.into(), 300, 1000 * (index as i32 + 1));
            }
            let remaining = Cell::new(1200);
            let evicted = files.oldest_first().take_while(|_| remaining.get() > 700);
            let evicted = evicted.inspect(|file| remaining.set(remaining.get() - file.size));
            let evicted: Vec<_> = evicted.flat_map(|file| file.paths).collect();
            vec![json!(evicted), json!(remaining.get())]
        }
        "scan_1300_pages" => {
            for index in (0..1300).map(|index| index * 7 % 1300) {
                files.add(format!("/file-{index:05}").into(), 1, 10_000 + index);
            }
            vec![json!(visit(files))]
        }
        "scan_equal_ts" => {
            for name in ["/x", "/y", "/z"] {
                files.add(name.into(), 10, 5000);
            }
            let visited = visit(files);
            vec![json!(visited.concat()), json!(visited.len())]
        }
        "scan_distinct_equal_size" | "cleanup_device_symlink" => {
            if name == "cleanup_device_symlink" {
                symlink("/dev/null", media.join("disabled-cache")).expect("link");
                seed(media.join("normal"), 10, 1000);
            } else {
                seed(media.join("one"), 250, 1000);
                seed(media.join("two"), 250, 1000);
            }
            let mut result = ScanResult::default();
            scan(media, 0, false, &mut files, &mut result, &|| false);
            let visited = visit(files);
            let mut names: Vec<_> =
                visited.concat().iter().map(|path| json!(path.file_name().unwrap().to_str())).collect();
            names.sort_unstable_by_key(Value::to_string);
            let seen = if name == "cleanup_device_symlink" { json!(names) } else { json!(visited.len()) };
            vec![json!(result.total_size), seen]
        }
        "cleanup_symlink_under_limit" => {
            let (target, link) = (cleanup.file("big", 600, 3 * DAY), media.join("big.mp4"));
            symlink(&target, &link).expect("link");
            let newer = cleanup.file("newer", 300, DAY);
            cleanup.run(FOREVER, 1, &[&target, &link, &newer])
        }
        "cleanup_pre_epoch_eviction" => {
            let ancient = cleanup.file("ancient", 700, 0);
            set_time(&ancient, UNIX_EPOCH - Duration::from_secs(DAY));
            let recent = cleanup.file("recent", 500, DAY);
            cleanup.run(FOREVER, 1, &[&ancient, &recent])
        }
        "cleanup_short_lived_limit" => {
            let short_lived = cleanup.file("short-cache/stream", 600, 30 * 60);
            let older = cleanup.file("resource-a", 700, 20 * 60);
            let newer = cleanup.file("resource-b", 500, 10 * 60);
            cleanup.run(FOREVER, 1, &[&short_lived, &older, &newer])
        }
        "cleanup_forever_old_kept" => {
            let cached = cleanup.file("cache/ancient-representation", 0, 400 * DAY);
            let frames = cleanup.file("animation-cache/ancient-frames", 0, 400 * DAY);
            cleanup.run(FOREVER, 1, &[&cached, &frames])
        }
        "cleanup_no_size_limit" => {
            let cached = cleanup.file("cache/old-representation", 700, 3 * DAY);
            let resource = cleanup.file("resource", 900, DAY);
            cleanup.run(7 * DAY as i32, FOREVER, &[&cached, &resource])
        }
        _ => unsupported(name),
    }
}

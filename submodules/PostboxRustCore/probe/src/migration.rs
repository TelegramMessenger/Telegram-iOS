use std::collections::{BTreeMap, BTreeSet};
use std::fs::{self, hard_link, Permissions};
use std::ops::ControlFlow;
use std::os::unix::fs::{symlink, MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::thread::sleep;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use postbox_core::media_cipher::{FileCipher, MediaEncryption, MediaKey};
use postbox_core::media_file_map::FileMap;
use postbox_core::media_folder::{CacheKind, CachedContent};
use postbox_core::media_migration::{
    is_one_device, Applied, FileChange, FileGroup, GroupScan, Migrated, MigrationOptions, MIGRATED_MARKER,
};
use postbox_core::media_sweep::{trusts_change_times, Moment, WATERMARK_SLACK};
use postbox_sqlite::system::is_local_volume;
use serde_json::{json, Value};

use crate::content::{names, new_folder, put, read};
use crate::media::{contents, observe, payload};
use crate::media_box::{key, MediaProbe};
use crate::media_scenarios::{ago, open, signature};
use crate::{bytes, hex, text, unsupported};

const HOUR: u64 = 3600;
const DAY: u64 = 24 * HOUR;
const LONG_WAIT: Duration = Duration::from_millis(500);

fn fixture_key(encrypts_writes: bool) -> MediaEncryption {
    let key = std::array::from_fn(|index| index as u8 * 3 + 1);
    MediaEncryption::new(move || Some(MediaKey { id: 5, key }), encrypts_writes)
}

fn set_age(path: &Path, seconds: u64) {
    crate::files::set_time(path, ago(seconds));
}

fn wall() -> Duration {
    SystemTime::now().duration_since(UNIX_EPOCH).expect("a date")
}

fn wait_next_second() {
    sleep(Duration::from_secs(1) - Duration::from_nanos(wall().subsec_nanos().into()) + Duration::from_millis(20));
}

fn set_mode(path: &Path, mode: u32) {
    fs::set_permissions(path, Permissions::from_mode(mode)).expect("permissions");
}

fn still(path: &Path, is_trusted: bool) -> MigrationOptions<'static> {
    MigrationOptions {
        trusts_change_times: is_trusted && trusts_change_times(path),
        watermark_slack: 0,
        clock: &|| Moment { wall: wall().as_nanos() as i64, monotonic: wall().as_nanos() as i64 },
    }
}

fn run(probe: &mut MediaProbe, options: Option<&MigrationOptions>, before_commit: &mut dyn FnMut(&Path)) -> Migrated {
    let folder = probe.folder().clone();
    let media = &probe.media;
    let mut apply = |change: &FileChange| {
        if !change.is_removal() {
            before_commit(&change.group().path());
        }
        media.apply(change)
    };
    let result = match options {
        Some(options) => folder.encrypt_old_files_with(options, &mut apply),
        None => folder.encrypt_old_files(&mut apply),
    };
    if !result.unreadable_ids.is_empty() {
        let purge = folder.begin_purge(&result.unreadable_ids, true);
        probe.media.purge(&purge);
        result.unreadable_ids.iter().for_each(|id| folder.resume(id));
    }
    result
}

fn migrate(probe: &mut MediaProbe) -> Migrated {
    run(probe, None, &mut |_| {})
}

fn row(result: &Migrated) -> Value {
    json!([
        result.encrypted,
        result.already_encrypted,
        result.unchanged,
        result.deferred,
        result.failed,
        result.stale_partials,
        result.unreadable,
        result.watermark_lag
    ])
}

fn each(paths: &[PathBuf], value: impl Fn(&Path) -> Value) -> Value {
    paths.iter().map(|path| value(path)).collect()
}

fn inode(path: &Path) -> Value {
    json!(path.symlink_metadata().ok().map(|metadata| metadata.ino()))
}

struct Media {
    root: PathBuf,
}

impl Media {
    fn new(directory: &str, name: &str) -> Self {
        Self { root: new_folder(Path::new(directory), name).join("media") }
    }

    fn path(&self, name: &str) -> PathBuf {
        self.root.join(name)
    }

    fn plain(&self) -> MediaProbe {
        open(&self.root, false, MediaEncryption::default())
    }

    fn sealed(&self) -> MediaProbe {
        open(&self.root, false, fixture_key(true))
    }

    fn read(&self, name: &str) -> Value {
        read(&fixture_key(true), &self.path(name))
    }

    fn read_part(&self, name: &str, offset: u64) -> Value {
        let reader = fixture_key(true).open(&self.path(name)).ok();
        json!(reader.and_then(|reader| reader.read(offset, 1000)).map(|bytes| hex(&bytes)))
    }

    fn signature(&self, name: &str) -> Value {
        signature(&self.path(name))
    }

    fn exists(&self, name: &str) -> Value {
        json!(self.path(name).exists())
    }
}

fn cache(probe: &mut MediaProbe, id: &str, variant: &str, bytes: &[u8]) -> PathBuf {
    probe.store_cached(id, variant, CacheKind::General, CachedContent::Bytes(bytes)).expect("cached file")
}

fn link(probe: &MediaProbe, id: &str, extension: &str) -> PathBuf {
    let ticket = probe.folder().ticket(id).expect("ticket");
    probe.folder().link(&ticket, extension).expect("link")
}

fn keeps_links(media: &Media) -> Vec<Value> {
    let (first, second, thumbnail) = (payload(120_000, 1), payload(70, 2), payload(4000, 3));
    let mut plain = media.plain();
    plain.store("first", &first).expect("file");
    plain.store("second", &second).expect("file");
    let linked = link(&plain, "first", "jpg");
    let cached = cache(&mut plain, "first", "thumb", &thumbnail);
    let paths = [media.path("first"), media.path("first.jpg"), media.path("second"), cached.clone()];
    let before = json!([signature(&paths[0]), signature(&cached)]);
    drop(plain);
    let mut sealed = media.sealed();
    let result = migrate(&mut sealed);
    let after =
        [each(&paths, signature), each(&paths[..2], inode), each(&paths, |path| read(&fixture_key(true), path))];
    let listing = json!(names(&media.root));
    let again = migrate(&mut sealed);
    let head = [json!([linked, paths[1]]), before, json!([result.encrypted, result.failed])];
    let tail = [listing, json!([again.encrypted, again.already_encrypted])];
    head.into_iter().chain(after).chain(tail).collect()
}

fn in_use(media: &Media) -> Vec<Value> {
    media.plain().store("kept", &[1; 100]).expect("file");
    let mut sealed = media.sealed();
    sealed.media.keep("kept");
    let deferred = migrate(&mut sealed).deferred;
    let state = || json!([media.signature("kept"), media.read("kept")]);
    let while_kept = state();
    sealed.media.release("kept");
    let encrypted = migrate(&mut sealed).encrypted;
    vec![json!(deferred), while_kept, json!(encrypted), state()]
}

fn stale_partials(media: &Media) -> Vec<Value> {
    let mut plain = media.plain();
    plain.store_range("stale", 0, &[2; 1000]);
    plain.store_range("fresh", 0, &[3; 1000]);
    drop(plain);
    set_age(&media.path("stale_partial"), 8 * DAY);
    set_age(&media.path("fresh_partial"), 2 * HOUR);
    let result = migrate(&mut media.sealed());
    let is_encrypted = fixture_key(true).open(&media.path("fresh_partial")).is_ok_and(|reader| reader.is_encrypted());
    vec![
        json!(result.stale_partials),
        media.exists("stale_partial"),
        media.exists("stale_partial.meta"),
        media.exists("fresh_partial"),
        media.exists("fresh_partial.meta"),
        json!(is_encrypted),
        json!(media.read_part("fresh_partial", 0) == hex(&[3; 1000])),
    ]
}

fn replaced_key(media: &Media) -> Vec<Value> {
    let mut previous = open(&media.root, false, key(4, 9));
    previous.store("sealed", &payload(5000, 5)).expect("file");
    let paths =
        [media.path("sealed"), link(&previous, "sealed", "mp4"), cache(&mut previous, "sealed", "thumb", &[4; 300])];
    let before = json!([signature(&paths[0]), signature(&paths[2])]);
    drop(previous);
    put(media.path("plain"), &payload(700, 6));
    let mut current = media.sealed();
    let unreadable = media.read("sealed");
    let result = migrate(&mut current);
    let remaining = each(&paths, |path| json!(path.exists()));
    let plain = json!([media.read("plain"), media.signature("plain")]);
    let is_suspended = current.folder().is_suspended("sealed");
    let _ = current.store("sealed", &payload(5000, 15));
    let stored = json!([media.signature("sealed"), media.read("sealed")]);
    let data = current.data("sealed", 0, i64::MAX);
    let delivered = data.is_complete.then(|| current.read(&data)).flatten();
    vec![
        before,
        unreadable,
        json!([result.unreadable, result.encrypted]),
        remaining,
        plain,
        json!(is_suspended),
        stored,
        json!([if delivered.is_some() { "success" } else { "timedOut" }, delivered.map(|bytes| hex(&bytes))]),
    ]
}

fn late_link(media: &Media) -> Vec<Value> {
    media.plain().store("late", &payload(4000, 8)).expect("file");
    let mut sealed = media.sealed();
    let paths = [media.path("late"), media.path("late.mp4")];
    let deferred = run(&mut sealed, None, &mut |path| hard_link(path, &paths[1]).expect("link"));
    let state = || json!([each(&paths, signature), each(&paths, inode), [media.read("late"), media.read("late.mp4")]]);
    let before = state();
    let encrypted = migrate(&mut sealed).encrypted;
    vec![json!([deferred.deferred, deferred.encrypted]), before, json!(encrypted), state()]
}

fn sparse_partial(media: &Media) -> Vec<Value> {
    const FAR: i64 = 48 * 1024 * 1024;
    let mut plain = media.plain();
    plain.store_range("sparse", 0, &payload(1000, 21));
    plain.store_range("sparse", FAR, &payload(1000, 22));
    drop(plain);
    let (partial, map) = (media.path("sparse_partial"), media.path("sparse_partial.meta"));
    let (before, map_before) = (signature(&partial), contents(&map));
    let mut sealed = media.sealed();
    let recent = migrate(&mut sealed).deferred;
    let after_recent = signature(&partial);
    set_age(&partial, 2 * HOUR);
    let result = migrate(&mut sealed);
    let read = |offset| media.read_part("sparse_partial", offset);
    let metadata = partial.symlink_metadata().expect("partial");
    let mut reads = vec![
        json!(recent),
        json!([before, after_recent]),
        json!([result.encrypted, result.failed]),
        signature(&partial),
        json!([map_before, contents(&map)]),
        json!([read(0), read(FAR as u64)]),
        json!([metadata.len(), metadata.blocks()]),
        media.exists("sparse_partial.mbcopy"),
    ];
    sealed.store_range("sparse", 1000, &payload(1000, 23));
    reads.extend([signature(&partial), json!([read(1000), read(0)])]);
    reads
}

fn nothing_to_do(media: &Media) -> Vec<Value> {
    let path = media.path("a");
    let mut plain = media.plain();
    plain.store("a", &payload(500, 9)).expect("file");
    let mut inodes = vec![inode(&path)];
    let first = migrate(&mut plain);
    inodes.push(inode(&path));
    let after_first = contents(&path);
    let second = migrate(&mut open(&media.root, false, fixture_key(false)));
    inodes.push(inode(&path));
    vec![json!([row(&first), row(&second)]), json!(inodes), after_first, contents(&path)]
}

fn candidates(root: &Path) -> Vec<Value> {
    let folder = new_folder(root, "scan");
    new_folder(&folder, "storage");
    for name in [
        "resource",
        "resource.jpg",
        "resource_partial",
        "resource_partial.meta",
        ".encryption-configured",
        ".hidden",
        "x.mbtmp",
        "x.mbcopy",
    ] {
        put(folder.join(name), &[1]);
    }
    hard_link(folder.join("resource"), folder.join("resource.link")).expect("link");
    let groups: Vec<_> = GroupScan::new(&folder, false, i64::MIN).collect();
    let names: BTreeSet<_> = groups.iter().flat_map(|group| &group.names).collect();
    let linked = groups.iter().find(|group| group.names.iter().any(|name| name == "resource")).expect("a group");
    let cached = FileGroup {
        folder,
        names: ["abc:thumb", "abc:thumb_partial"].map(str::to_owned).to_vec(),
        is_cached: true,
        identity: (0, 0),
        size: 0,
        modified: (0, 0),
        changed: 0,
    };
    vec![json!(names), json!(linked.names), json!(linked.main_name()), json!(linked.ids()), json!(cached.ids())]
}

fn describe(group: &FileGroup) -> Value {
    let ((device, inode), (seconds, nanoseconds)) = (group.identity, group.modified);
    json!([group.names, device, inode, group.size, seconds, nanoseconds, group.main_name()])
}

fn listed(folder: &Path) -> Vec<Value> {
    let mut groups: BTreeMap<(u64, u64), Vec<String>> = BTreeMap::new();
    for name in names(folder) {
        let metadata = folder.join(&name).symlink_metadata().expect("file");
        let is_internal = name.starts_with('.') || [".meta", ".mbtmp", ".mbcopy"].iter().any(|end| name.ends_with(end));
        if metadata.is_file() && !is_internal {
            groups.entry((metadata.dev(), metadata.ino())).or_default().push(name);
        }
    }
    let describe = |((device, inode), names): ((u64, u64), Vec<String>)| {
        let metadata = folder.join(&names[0]).symlink_metadata().expect("file");
        let is_main = |name: &&String| !name.ends_with("_partial") && !name.contains('.');
        let main = names.iter().find(is_main).unwrap_or(&names[0]).clone();
        json!([names, device, inode, metadata.len(), metadata.mtime(), metadata.mtime_nsec(), main])
    };
    groups.into_iter().map(describe).collect()
}

fn visit(scan: &mut GroupScan, mut visitor: impl FnMut(FileGroup) -> ControlFlow<()>) -> &'static str {
    match scan.try_for_each(&mut visitor) {
        ControlFlow::Break(()) => "stopped",
        ControlFlow::Continue(()) if scan.is_complete => "finished",
        ControlFlow::Continue(()) => "incomplete",
    }
}

fn scans(root: &Path) -> Vec<Value> {
    let folder = new_folder(root, "stream");
    ["storage", "cache", "sub"].iter().for_each(|name| drop(new_folder(&folder, name)));
    for index in 0..600 {
        put(folder.join(format!("file{index}")), &vec![(index % 251) as u8; index % 17]);
    }
    for name in [
        "a",
        "b",
        "c",
        "p_partial",
        "p_partial.meta",
        "q_partial",
        "abc:thumb",
        "abc:thumb_partial",
        ".encryption-configured",
        ".encryption-migrated",
        ".hidden",
        "x.mbtmp",
        "x.mbcopy",
        "sub/inner",
    ] {
        put(folder.join(name), name.as_bytes());
    }
    for (name, link) in [("a", "a.jpg"), ("b", "b.mp4"), ("b", "b.mov"), ("c", "sub/c.link"), ("file7", "file7.png")] {
        hard_link(folder.join(name), folder.join(link)).expect("link");
    }
    symlink(folder.join("file1"), folder.join("symlinked")).expect("link");
    let groups =
        |changed_since| GroupScan::new(&folder, false, changed_since).map(|group| describe(&group)).collect::<Value>();
    let mut taken = Vec::new();
    let stopped = visit(&mut GroupScan::new(&folder, false, i64::MIN), |group| {
        taken.push(describe(&group));
        if taken.len() < 10 {
            ControlFlow::Continue(())
        } else {
            ControlFlow::Break(())
        }
    });
    let mut later = GroupScan::new(&folder, false, i32::MAX.into());
    let mut visited = Vec::new();
    let finished = visit(&mut later, |group| {
        visited.push(describe(&group));
        ControlFlow::Continue(())
    });
    vec![
        json!(listed(&folder)),
        (0..4).map(|_| groups(i64::MIN)).collect(),
        groups(i64::MIN),
        json!([stopped, [taken]]),
        json!([finished, visited, later.unchanged]),
        groups(0),
        GroupScan::new(&folder.join("missing"), false, i64::MIN).map(|group| describe(&group)).collect(),
    ]
}

fn unchanged_files(media: &Media) -> Vec<Value> {
    media.plain().store("plain", &payload(3000, 31)).expect("file");
    let mut sealed = media.sealed();
    for index in 0..5 {
        sealed.store(&format!("sealed{index}"), &payload(500, 40 + index)).expect("file");
    }
    let options = still(&media.root, true);
    let mut again = || run(&mut sealed, Some(&options), &mut |_| {});
    let marker_before = media.exists(MIGRATED_MARKER);
    wait_next_second();
    let full = again();
    let marker_after = media.exists(MIGRATED_MARKER);
    wait_next_second();
    let second = again();
    let quiet = again();
    media.plain().store("late", &payload(800, 32)).expect("file");
    put(media.path("sealed3"), &payload(500, 33));
    let before = json!([media.signature("late"), media.signature("sealed3")]);
    let found = again();
    let quiet = [
        quiet.encrypted,
        quiet.already_encrypted,
        quiet.deferred,
        quiet.failed,
        quiet.stale_partials,
        quiet.unreadable,
        quiet.unchanged,
    ]
    .map(|count| json!(count))
    .into_iter()
    .chain([json!(quiet.watermark_lag)]);
    vec![
        marker_before,
        json!([full.encrypted, full.already_encrypted, full.unchanged, full.watermark_lag]),
        marker_after,
        json!([second.encrypted, second.already_encrypted, second.unchanged]),
        quiet.collect(),
        before,
        json!([found.encrypted, found.unchanged]),
        json!([media.read("late"), media.read("sealed3"), media.read("plain")]),
    ]
}

fn interrupted(media: &Media) -> Vec<Value> {
    let marker = media.path(MIGRATED_MARKER);
    let mut sealed = media.sealed();
    let options = still(&media.root, true);
    sealed.store("sealed", &[1; 100]).expect("file");
    wait_next_second();
    let first = run(&mut sealed, Some(&options), &mut |_| {}).already_encrypted;
    drop(sealed);
    let mut markers = vec![contents(&marker)];
    let plain = media.plain();
    for index in 0..3 {
        plain.store(&format!("late{index}"), &payload(400, 50 + index)).expect("file");
    }
    drop(plain);
    wait_next_second();
    let mut owner = Some(media.sealed());
    let folder = owner.as_ref().expect("media box").folder().clone();
    let result = folder.encrypt_old_files_with(&options, &mut |change| {
        let Some(probe) = owner.take() else { return Applied::Closed };
        markers.push(contents(&marker));
        probe.media.apply(change)
    });
    markers.push(contents(&marker));
    let finished = run(&mut media.sealed(), Some(&options), &mut |_| {});
    markers.push(contents(&marker));
    vec![
        json!(first),
        json!(owner.map(|probe| probe.folder().path().to_owned())),
        json!(result.encrypted),
        json!(markers),
        json!([finished.encrypted, finished.already_encrypted, finished.unchanged]),
        (0..3).map(|index| media.signature(&format!("late{index}"))).collect(),
    ]
}

fn held_watermark(media: &Media) -> Vec<Value> {
    let mut plain = media.plain();
    plain.store("kept", &[5; 300]).expect("file");
    plain.store_range("young", 0, &[6; 1000]);
    drop(plain);
    wait_next_second();
    let mut sealed = media.sealed();
    sealed.media.keep("kept");
    let options = still(&media.root, true);
    let first = run(&mut sealed, Some(&options), &mut |_| {});
    let kept = media.signature("kept");
    wait_next_second();
    wait_next_second();
    sealed.media.release("kept");
    let later = || {
        let now = (options.clock)();
        Moment { wall: now.wall + 2 * HOUR as i64 * 1_000_000_000, monotonic: now.monotonic }
    };
    let second = run(&mut sealed, Some(&MigrationOptions { clock: &later, ..still(&media.root, true) }), &mut |_| {});
    vec![
        json!(first.deferred),
        kept,
        json!(second.encrypted),
        json!(second.unchanged),
        media.read("kept"),
        media.read_part("young_partial", 0),
    ]
}

fn unreadable_folders(media: &Media) -> Vec<Value> {
    let marker = media.path(MIGRATED_MARKER);
    let mut sealed = media.sealed();
    sealed.store("sealed", &[1; 100]).expect("file");
    let options = still(&media.root, true);
    let mut reads = Vec::new();
    for (index, (folder, mode)) in [("short-cache", 0), ("cache", 0o444), ("cache", 0o333)].into_iter().enumerate() {
        let _ = fs::remove_file(&marker);
        let folder = media.path(folder);
        let hidden = put(folder.join(format!("hidden{index}:thumb")), &[0x42; 500]);
        wait_next_second();
        set_mode(&folder, mode);
        let failed = run(&mut sealed, Some(&options), &mut |_| {});
        set_mode(&folder, 0o755);
        let after = [json!(marker.exists()), signature(&hidden)];
        wait_next_second();
        let restored = run(&mut sealed, Some(&options), &mut |_| {});
        reads.push(json!([
            failed.watermark_lag,
            after[0],
            after[1],
            restored.unchanged,
            restored.watermark_lag,
            signature(&hidden),
            read(&fixture_key(true), &hidden)
        ]));
    }
    fs::remove_dir_all(media.path("short-cache")).expect("folder");
    let missing = run(&mut sealed, Some(&options), &mut |_| {});
    reads.extend([json!(missing.watermark_lag), json!(marker.exists())]);
    reads
}

fn renamed_in(media: &Media, root: &Path) -> Vec<Value> {
    let folder = new_folder(root, "probe");
    let is_trusted = trusts_change_times(&folder);
    let left = json!(names(&folder));
    let missing = trusts_change_times(&folder.join("missing"));
    let started = Instant::now();
    let is_trusted_again = trusts_change_times(&folder);
    let waits: Vec<_> = (started.elapsed() > LONG_WAIT).then_some(&folder).into_iter().collect();
    let mut reads = [
        json!(is_trusted),
        left,
        json!(missing),
        json!(is_trusted_again),
        json!(waits),
        json!(is_local_volume(&folder)),
    ]
    .to_vec();
    let mut sealed = media.sealed();
    sealed.store("sealed", &[1; 100]).expect("file");
    let marker = media.path(MIGRATED_MARKER);
    let mut move_in = |name: &str, seed, is_trusted| {
        let options = still(&media.root, is_trusted);
        let outside = put(root.join(name), &payload(600, seed));
        wait_next_second();
        let before = run(&mut sealed, Some(&options), &mut |_| {});
        let has_marker = marker.exists();
        wait_next_second();
        fs::rename(outside, media.path(name)).expect("a new place");
        let found = run(&mut sealed, Some(&options), &mut |_| {});
        (before, has_marker, found, media.read(name))
    };
    let (before, _, found, content) = move_in("first", 61, true);
    reads.extend([json!(before.watermark_lag), json!(found.encrypted), json!(found.unchanged), content]);
    reads.push(json!(marker.exists()));
    let (before, has_marker, found, content) = move_in("second", 62, false);
    reads.extend([
        json!(before.unchanged),
        json!(before.already_encrypted),
        json!(before.watermark_lag),
        json!(has_marker),
        json!(found.encrypted),
        json!(found.unchanged),
        json!(found.watermark_lag),
        content,
    ]);
    reads
}

fn written_behind(media: &Media) -> Vec<Value> {
    let mut sealed = media.sealed();
    sealed.store("sealed", &[1; 100]).expect("file");
    let thumbnail = put(media.path("cache/sealed:thumb"), &[2; 300]);
    wait_next_second();
    let options = still(&media.root, true);
    let first = run(&mut sealed, Some(&options), &mut |path| {
        if path == thumbnail {
            put(media.path("late"), &payload(700, 71));
            wait_next_second();
        }
    });
    let after_first = media.signature("late");
    let second = run(&mut sealed, Some(&options), &mut |_| {});
    vec![json!(first.encrypted), json!(first.watermark_lag), after_first, json!(second.encrypted), media.read("late")]
}

fn default_slack(media: &Media) -> Vec<Value> {
    let mut sealed = media.sealed();
    sealed.store("sealed", &[1; 100]).expect("file");
    (0..3).for_each(|_| wait_next_second());
    let first = migrate(&mut sealed);
    put(media.path("recent"), &payload(400, 81));
    let second = migrate(&mut sealed);
    vec![
        json!(WATERMARK_SLACK),
        json!(first.already_encrypted),
        json!(first.watermark_lag),
        json!(second.unchanged),
        json!(second.encrypted),
        media.read("recent"),
    ]
}

fn clock_steps(media: &Media) -> Vec<Value> {
    let mut sealed = media.sealed();
    sealed.store("sealed", &[1; 100]).expect("file");
    let start = wall().as_secs() as i64 * 1_000_000_000;
    let steps = [5_000_000_000, -5_000_000_000, 500_000_000];
    let run_with = |step: i64| {
        let _ = fs::remove_file(media.path(MIGRATED_MARKER));
        let samples = std::cell::RefCell::new(Vec::new());
        let clock = || {
            let is_first = samples.borrow().is_empty();
            let (wall, monotonic) = if is_first { (start, 0) } else { (start + step, 500_000_000) };
            samples.borrow_mut().push(json!([wall, monotonic]));
            Moment { wall, monotonic }
        };
        let options = MigrationOptions { clock: &clock, watermark_slack: WATERMARK_SLACK, ..still(&media.root, true) };
        let result = run(&mut sealed, Some(&options), &mut |_| {});
        let has_marker = media.exists(MIGRATED_MARKER);
        json!([step, samples.take(), result.already_encrypted, result.watermark_lag, has_marker])
    };
    steps.map(run_with).to_vec()
}

fn other_volume(media: &Media, root: &Path, directory: &Path) -> Vec<Value> {
    let device = |path: &Path| json!(fs::metadata(path).ok().map(|metadata| metadata.dev()));
    let compare =
        |paths: &[&Path]| json!([is_one_device(paths), paths.iter().map(|path| device(path)).collect::<Value>()]);
    let mut reads = vec![compare(&[root, &root.join("missing"), directory])];
    let mut sealed = media.sealed();
    sealed.store("sealed", &[1; 100]).expect("file");
    let first = migrate(&mut sealed);
    let has_marker = media.exists(MIGRATED_MARKER);
    let elsewhere = new_folder(Path::new("/dev/shm"), &format!("postbox-probe-{}", std::process::id()));
    reads.push(compare(&[root, &elsewhere]));
    fs::remove_dir_all(media.path("short-cache")).expect("folder");
    symlink(&elsewhere, media.path("short-cache")).expect("link");
    put(elsewhere.join("sealed:thumb"), &payload(300, 91));
    let result = migrate(&mut sealed);
    reads.extend([
        json!(first.watermark_lag),
        has_marker,
        json!(result.unchanged),
        json!(result.already_encrypted),
        json!(result.encrypted),
        json!(result.watermark_lag),
        media.exists(MIGRATED_MARKER),
        media.read("short-cache/sealed:thumb"),
    ]);
    fs::remove_dir_all(elsewhere).expect("folder");
    reads
}

pub fn scenario(directory: &str, name: &str) -> Vec<Value> {
    let root = new_folder(Path::new(directory), name);
    let media = Media::new(directory, name);
    match name {
        "mig_encrypts_plain_keeps_links" => keeps_links(&media),
        "mig_in_use_deferred" => in_use(&media),
        "mig_stale_removed_fresh_kept" => stale_partials(&media),
        "mig_replaced_key_removed" => replaced_key(&media),
        "mig_late_link_defers" => late_link(&media),
        "mig_fresh_partial_sparse" => sparse_partial(&media),
        "mig_no_key_or_writes_off" => nothing_to_do(&media),
        "mig_internal_never_candidates" => candidates(&root),
        "mig_streaming_scan_matches_full" => scans(&root),
        "mig_completed_skips_unchanged" => unchanged_files(&media),
        "mig_interrupted_keeps_watermark" => interrupted(&media),
        "mig_deferred_holds_watermark" => held_watermark(&media),
        "mig_failed_dir_read_no_watermark" => unreadable_folders(&media),
        "mig_renamed_in_after_scan" => renamed_in(&media, &root),
        "mig_written_behind_cursor" => written_behind(&media),
        "mig_default_slack_two_seconds" => default_slack(&media),
        "mig_clock_step_no_watermark" => clock_steps(&media),
        "mig_other_volume_no_watermark" => other_volume(&media, &root, Path::new(directory)),
        name => unsupported(name),
    }
}

pub fn steps(directory: &str, op: &[Value]) -> Vec<Value> {
    let media = Media { root: Path::new(directory).join("encryption-probe/media") };
    let identities = || {
        let identity = |path: &Path| {
            let metadata = path.symlink_metadata().expect("file");
            json!([metadata.dev().to_string(), metadata.ino().to_string()])
        };
        each(&[media.path("first"), media.path("first.jpg")], identity)
    };
    let encryption = fixture_key(true);
    let observed = |name: &str| Value::Array(observe(&encryption, &media.path(name), None));
    match text(&op[2]) {
        "seed" => {
            let mut plain = media.plain();
            plain.store("first", &bytes(&op[3])).expect("file");
            plain.store("second", &bytes(&op[4])).expect("file");
            let alias = link(&plain, "first", "jpg");
            vec![json!(alias), json!(cache(&mut plain, "first", "thumb", &bytes(&op[5]))), identities()]
        }
        "seed-busy" => {
            media.plain().store("busy", &bytes(&op[3])).expect("file");
            Vec::new()
        }
        "seed-partial" => {
            let mut plain = media.plain();
            plain.store_range("sparse", 0, &bytes(&op[3]));
            plain.store_range("sparse", 2 * 1024 * 1024, &bytes(&op[4]));
            Vec::new()
        }
        "age-partial" => {
            set_age(&media.path("sparse_partial"), 2 * HOUR);
            Vec::new()
        }
        "run" => {
            let mut probe = open(&media.root, false, fixture_key(op[3] == true));
            let replacement = op.get(4).map(bytes);
            let result = run(&mut probe, None, &mut |path| {
                if let Some(bytes) = replacement.as_ref().filter(|_| path.ends_with("busy")) {
                    fs::rename(put(media.path(".replacement"), bytes), path).expect("a new file");
                }
            });
            let folders = [media.root.clone(), media.path("cache"), media.path("short-cache")];
            let is_scratch = |name: &String| name.ends_with(".mbcopy") || name.ends_with(".mbtmp");
            let scratch = folders.iter().flat_map(|folder| names(folder)).filter(is_scratch).count();
            vec![
                json!(result.encrypted),
                json!([result.already_encrypted, result.unchanged]),
                json!(result.deferred),
                json!(result.failed),
                json!(result.stale_partials),
                json!(result.unreadable),
                json!(scratch),
            ]
        }
        "read" => {
            let files = ["first", "first.jpg", "second", "cache/first:thumb"].map(observed);
            vec![json!(files), identities()]
        }
        "read-busy" => observe(&encryption, &media.path("busy"), None),
        "read-partial" => observe(&encryption, &media.path("sparse_partial"), op.get(3)),
        name => unsupported(&format!("encryption migration {name}")),
    }
}

fn format(encryption: &MediaEncryption, path: &Path) -> Value {
    let mut observed = observe(encryption, path, None);
    if observed.len() > 1 {
        observed.drain(1..3);
    }
    json!(observed)
}

fn untrusted() -> MigrationOptions<'static> {
    still(Path::new("/"), false)
}

fn busy(media: &Media) -> Vec<Value> {
    let mut previous = open(&media.root, false, key(50, 17));
    let preview = cache(&mut previous, "thumb", "small", &[0x10, 0xaa]);
    drop(previous);
    let mut plain = media.plain();
    plain.store_range("stale", 0, &[0x11, 0x22]);
    plain.store("suspended", &[0xee, 0xff]).expect("file");
    drop(plain);
    let partial = media.path("stale_partial");
    set_age(&partial, 8 * DAY);
    let mut current = open(&media.root, false, key(51, 18));
    let state = |probe: &mut MediaProbe| {
        let result = run(probe, Some(&untrusted()), &mut |_| {});
        let held = format(probe.folder().encryption(), &media.path("suspended"));
        json!([row(&result), partial.exists(), preview.exists(), held])
    };
    current.media.keep("stale");
    current.media.keep("thumb");
    current.folder().suspend(&BTreeSet::from(["suspended".to_owned()]));
    let deferred = state(&mut current);
    current.media.release("stale");
    current.media.release("thumb");
    current.folder().resume("suspended");
    vec![deferred, state(&mut current)]
}

fn staging(media: &Media) -> Vec<Value> {
    let mut probe = open(&media.root, false, key(51, 18));
    for name in ["blocked", "removed", "commit", "linked"] {
        put(media.path(name), &[0, 1, 2]);
    }
    hard_link(media.path("linked"), media.path("linked.jpg")).expect("link");
    new_folder(&media.root, "blocked.mbcopy.mbtmp");
    new_folder(&media.root, "linked.jpg.mbcopy");
    let result = run(&mut probe, Some(&untrusted()), &mut |path| {
        if path.ends_with("removed") {
            fs::remove_file(path).expect("file");
        } else if path.ends_with("commit") {
            fs::remove_file(media.path("commit.mbcopy")).expect("copy");
        }
    });
    let files = ["blocked", "removed", "commit", "linked", "linked.jpg"];
    let files = files.map(|name| format(probe.folder().encryption(), &media.path(name)));
    let copies = ["blocked", "removed", "commit", "linked"].map(|name| media.exists(&format!("{name}.mbcopy")));
    vec![row(&result), json!(files), json!(copies)]
}

fn partial_failures(media: &Media, root: &Path) -> Vec<Value> {
    let bytes = [0xee, 0xbb, 0xaa, 0x11];
    let mut probe = open(&media.root, false, key(51, 18));
    let (partial, map) = (media.path("partial_partial"), media.path("partial_partial.meta"));
    put(partial.clone(), &bytes);
    put(map.clone(), &[]);
    set_age(&partial, 2 * HOUR);
    let mut state = || {
        let result = run(&mut probe, Some(&untrusted()), &mut |_| {});
        vec![row(&result), format(probe.folder().encryption(), &partial)]
    };
    let mut failed = state();
    failed.push(media.exists("partial_partial.mbcopy"));
    let mut full = FileMap::default();
    full.fill(0..4);
    full.write(&map).expect("map");
    let repaired = state();
    let blocked = new_folder(root, "blocked");
    let sentinel = put(blocked.join("sentinel"), &[1]);
    let source = put(root.join("source"), &bytes);
    let (dangling, target) = (root.join("dangling"), root.join("target"));
    symlink(root.join("missing"), &dangling).expect("link");
    let cipher = FileCipher::new(&MediaKey { id: 51, key: [18; 32] });
    let write = |source: &Path, target: &Path| {
        fs::File::open(source).and_then(|source| cipher.write_parts(&source, &full, target)).is_ok()
    };
    let written = [write(&dangling, &target), write(&source, &blocked), write(&blocked, &target)];
    vec![json!(failed), json!(repaired), json!(written), contents(&sentinel)]
}

fn first_group(folder: &Path) -> Value {
    let mut scan = GroupScan::new(folder, false, i64::MIN);
    let mut groups = Vec::new();
    let status = visit(&mut scan, |group| {
        groups.push(json!([[group.main_name(), group.names, group.size]]));
        ControlFlow::Break(())
    });
    json!([status, groups, scan.unchanged])
}

fn batches(root: &Path) -> Vec<Value> {
    let folder = new_folder(root, "scan");
    let (item, outside) = (put(folder.join("item"), &[0x11, 0x22, 0x33]), root.join("outside"));
    hard_link(&item, &outside).expect("link");
    let mut reads = vec![first_group(&folder), first_group(&folder)];
    fs::remove_file(outside).expect("file");
    hard_link(&item, folder.join("item.jpg")).expect("link");
    hard_link(&item, folder.join("item.png")).expect("link");
    let groups = GroupScan::new(&folder, false, i64::MIN);
    reads.push(groups.map(|group| json!([group.main_name(), group.names, group.size])).collect());
    reads
}

pub fn gaps(directory: &str, op: &[Value]) -> Vec<Value> {
    let name = format!("file-gaps-{}", text(&op[1]));
    let root = new_folder(Path::new(directory), &name);
    let media = Media::new(directory, &name);
    match text(&op[1]) {
        "busy" => busy(&media),
        "staging" => staging(&media),
        "partial-failures" => partial_failures(&media, &root),
        "batches" => batches(&root),
        name => unsupported(&format!("filegaps {name}")),
    }
}

pub fn recovery(directory: &str) -> Vec<Value> {
    let media = Media::new(directory, "migration-recovery");
    let active =
        |encrypts_writes| MediaEncryption::new(move || Some(MediaKey { id: 9, key: [0x5b; 32] }), encrypts_writes);
    let mut retired = open(&media.root, false, key(8, 0x31));
    retired.store("retired", &[0xab, 0x01, 0xcd]).expect("file");
    let cached = cache(&mut retired, "retired", "preview", &[0xab, 0xcd]);
    let alias = link(&retired, "retired", "jpg");
    drop(retired);
    open(&media.root, false, active(true)).store("live", &[0x88, 0xaa]).expect("file");
    let mut plain = open(&media.root, false, active(false));
    plain.store("retained", &[0x01, 0xff, 0x02]).expect("file");
    plain.store_range("stale", 0, &[0x12, 0x34]);
    drop(plain);
    let partial = media.path("stale_partial");
    set_age(&partial, 8 * DAY);
    let mut probe = open(&media.root, false, active(true));
    let result = migrate(&mut probe);
    let removed = [media.path("retired"), alias, cached, partial, media.path("stale_partial.meta")];
    let encryption = active(true);
    let recovered = ["retained", "live"].map(|name| {
        let path = media.path(name);
        json!([encryption.open(&path).is_ok_and(|reader| reader.is_encrypted()), read(&encryption, &path)])
    });
    vec![
        json!([
            result.encrypted,
            [result.already_encrypted, result.unchanged],
            result.deferred,
            result.failed,
            result.stale_partials,
            result.unreadable
        ]),
        each(&removed, |path| json!(path.exists())),
        json!(recovered),
        json!(probe.folder().is_suspended("retired")),
    ]
}

pub fn groups(directory: &str) -> Vec<Value> {
    let root = new_folder(Path::new(directory), "migration-groups");
    let folder = new_folder(&root, "scan");
    let put = |name: &str, bytes: &[u8]| put(folder.join(name), bytes);
    hard_link(put("joined", &[0x12, 0x34]), folder.join("joined.jpg")).expect("link");
    hard_link(put("external", &[0xef]), root.join("outside-link")).expect("link");
    let solo = put("solo", &[1, 2, 3]);
    [".hidden", "staged.mbcopy", "joined_partial.meta"].iter().for_each(|name| drop(put(name, &[1])));
    symlink(solo, folder.join("symlink")).expect("link");
    let mut groups: Vec<_> = GroupScan::new(&folder, false, i64::MIN).collect();
    groups.sort_by(|a, b| a.main_name().cmp(b.main_name()));
    let mut later = GroupScan::new(&folder, false, i64::MAX);
    let quiet = visit(&mut later, |_| ControlFlow::Continue(()));
    let mut count = 0;
    let stopped = visit(&mut GroupScan::new(&folder, false, i64::MIN), |_| {
        count += 1;
        ControlFlow::Break(())
    });
    vec![
        groups.iter().map(|group| json!([group.main_name(), group.names, group.size, group.ids()])).collect(),
        json!(quiet),
        json!(later.unchanged),
        json!(stopped),
        json!(count),
        json!(GroupScan::new(&root.join("missing"), false, i64::MIN).count()),
    ]
}

pub fn closed_boxes(directory: &str) -> Vec<Value> {
    let run = |name: &str, is_populated: bool| {
        let root = new_folder(Path::new(directory), "file-audit").join(name);
        let owner = open(&root, false, key(7, 19));
        let file = root.join("fixture");
        if is_populated {
            put(file.clone(), &[0xab, 0xc0]);
        }
        let folder = owner.folder().clone();
        let owner = std::cell::RefCell::new(Some(owner));
        let clock = || {
            drop(owner.take());
            Moment { wall: wall().as_nanos() as i64, monotonic: 0 }
        };
        let options = MigrationOptions { clock: &clock, ..untrusted() };
        let result = folder.encrypt_old_files_with(&options, &mut |change| {
            owner.borrow().as_ref().map_or(Applied::Closed, |probe| probe.media.apply(change))
        });
        let is_closed = owner.take().is_none();
        json!([is_closed, result.encrypted, result.failed, result.watermark_lag, contents(&file)])
    };
    vec![run("populated", true), run("empty", false)]
}

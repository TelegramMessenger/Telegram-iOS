use std::fs::{self, DirEntry, Permissions, ReadDir};
use std::io;
use std::ops::ControlFlow;
use std::os::unix::fs::{symlink, MetadataExt, PermissionsExt};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use postbox_core::media_box::Lifetime;
use postbox_core::media_cipher::MediaCipher;
use postbox_core::media_files::{Opened, CONFIGURED_MARKER_NAME, MIGRATED_MARKER_NAME};
use postbox_core::media_map::MediaMap;
use postbox_core::media_migration::{scan, share_device, LinkedNames, Migrated};
use postbox_core::media_volume::{SystemVolume, Volume};
use postbox_core::metadata::MediaEncryptionKey;
use postbox_core::partial_file::encrypt_partial_file;
use serde_json::{json, Value};

use crate::downloads::Session;
use crate::media_box::{is_present, Media, DAY, PATIENCE};
use crate::media_cleanup::{seconds_now, set_time};
use crate::media_contents::{names, numbered_key, optional, raw};
use crate::media_files::observe;
use crate::{bytes, hex, text, unsupported};

const KEY: MediaEncryptionKey = MediaEncryptionKey { id: 51, key: [18; 32] };
const OLD_KEY: MediaEncryptionKey = MediaEncryptionKey { id: 50, key: [17; 32] };
const FAR: i64 = 2 << 20;
const HOUR: u64 = 3600;

type Replace = Box<dyn Fn(&str) + Send>;
type NextEntry = Box<dyn FnMut(&mut ReadDir) -> Option<io::Result<DirEntry>> + Send>;

#[derive(Default)]
pub struct TestVolume {
    pub slack: Option<i64>,
    pub is_local: Option<bool>,
    pub follows_renames: Option<bool>,
    pub clock: Option<Box<dyn Fn() -> SystemTime + Send>>,
    pub entries: Option<Mutex<NextEntry>>,
    pub replace: Option<Replace>,
    pub asked: Option<[Sender<String>; 2]>,
}

impl TestVolume {
    pub fn at(time: SystemTime) -> Self {
        Self { clock: Some(Box::new(move || time)), ..Self::default() }
    }

    pub fn replacing(work: impl Fn(&str) + Send + 'static) -> Self {
        Self { replace: Some(Box::new(work)), ..Self::default() }
    }

    pub fn reading(next: impl FnMut(&mut ReadDir) -> Option<io::Result<DirEntry>> + Send + 'static) -> Self {
        Self { entries: Some(Mutex::new(Box::new(next))), ..Self::default() }
    }

    pub fn unreadable() -> Self {
        Self::reading(|_| Some(Err(io::Error::other("no entry"))))
    }

    pub fn remote() -> Self {
        Self { is_local: Some(false), ..Self::default() }
    }

    fn ask(&self, index: usize, folder: &str) {
        if let Some(asked) = &self.asked {
            let _ = asked[index].send(folder.to_owned());
        }
    }
}

impl Volume for TestVolume {
    fn now(&self) -> SystemTime {
        self.clock.as_ref().map_or_else(SystemTime::now, |clock| clock())
    }

    fn is_local(&self, folder: &str) -> bool {
        self.ask(0, folder);
        self.is_local.unwrap_or_else(|| SystemVolume.is_local(folder))
    }

    fn renaming_changes_time(&self, folder: &str) -> bool {
        self.ask(1, folder);
        self.follows_renames.unwrap_or_else(|| SystemVolume.renaming_changes_time(folder))
    }

    fn watermark_slack(&self) -> i64 {
        self.slack.unwrap_or_else(|| SystemVolume.watermark_slack())
    }

    fn will_replace(&self, path: &str) {
        if let Some(work) = &self.replace {
            work(path);
        }
    }

    fn next_entry(&self, entries: &mut ReadDir) -> Option<io::Result<DirEntry>> {
        match &self.entries {
            Some(next) => next.lock().expect("entries")(entries),
            None => entries.next(),
        }
    }
}

pub struct Scanned {
    pub end: &'static str,
    pub files: Vec<LinkedNames>,
    pub unchanged: usize,
}

pub fn set_key(media: &Media, key: Option<MediaEncryptionKey>) {
    media.files.encryption().set_key_provider(Some(Arc::new(move || key.clone())));
}

pub fn encrypting(root: &str, key: MediaEncryptionKey) -> Media {
    let media = Media::reopen(root, false);
    set_key(&media, Some(key));
    media.files.encryption().set_encrypts_writes(true);
    media
}

pub fn migrate(media: &Media, volume: TestVolume) -> Migrated {
    let (done, result) = channel();
    media.files.encrypt_stored_files(volume, move |migrated| _ = done.send(migrated));
    result.recv_timeout(PATIENCE).expect("migration")
}

pub fn files_in(folder: &str, changed_since: Option<i64>) -> Vec<LinkedNames> {
    scanned(folder, changed_since, usize::MAX).files
}

pub fn scanned(folder: &str, changed_since: Option<i64>, limit: usize) -> Scanned {
    let (mut files, mut unchanged) = (Vec::new(), 0);
    let end = scan(folder, changed_since, &SystemVolume, &mut unchanged, |file| {
        files.push(file);
        if files.len() < limit {
            ControlFlow::Continue(())
        } else {
            ControlFlow::Break(())
        }
    });
    let end = match end {
        ControlFlow::Continue(true) => "finished",
        ControlFlow::Continue(false) => "incomplete",
        ControlFlow::Break(()) => "stopped",
    };
    Scanned { end, files, unchanged }
}

pub fn age(path: &str, seconds: u64) {
    set_time(path.as_ref(), SystemTime::now() - Duration::from_secs(seconds));
}

pub fn read(media: &Media, path: &str) -> Value {
    optional(media.contents.read(path))
}

fn format(media: &Media, path: &str) -> Value {
    match media.files.encryption().open(path) {
        Opened::Missing => json!(["missing"]),
        Opened::Unavailable => json!(["unavailable"]),
        Opened::Reader(reader) => {
            let name = if reader.is_encrypted() { "encrypted" } else { "plain" };
            json!([name, reader.read_all().map(|data| hex(&data))])
        }
    }
}

fn counts(result: &Migrated) -> Value {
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

fn has_marker(media: &Media) -> bool {
    is_present(&media.path(MIGRATED_MARKER_NAME))
}

pub fn stages(directory: &str, op: &[Value]) -> Vec<Value> {
    let root = format!("{directory}/encryption-probe/media");
    let media = Media::reopen(&root, false);
    let [first, link, second, busy, partial, preview] =
        ["first", "first.jpg", "second", "busy", "sparse_partial", "cache/first:thumb"].map(|name| media.path(name));
    let identities = || {
        let id = |path: &String| fs::metadata(path).map(|file| [file.dev(), file.ino()].map(|part| part.to_string()));
        json!([id(&first).expect("file"), id(&link).expect("link")])
    };
    match text(&op[2]) {
        "seed" => {
            media.store("first", bytes(&op[3]));
            media.store("second", bytes(&op[4]));
            let link = media.files.complete_path("first", Some("jpg"));
            let preview = media.represent("first", "thumb", Lifetime::General, bytes(&op[5]));
            return vec![json!(link), json!(preview), identities()];
        }
        "seed-busy" => _ = media.store("busy", bytes(&op[3])),
        "seed-partial" => {
            let session = Session::new(&media, "sparse");
            session.store(0, bytes(&op[3]));
            session.store(FAR, bytes(&op[4]));
        }
        "age-partial" => age(&partial, 2 * HOUR),
        action => {
            let key = MediaEncryptionKey { id: 5, key: std::array::from_fn(|index| index as u8 * 3 + 1) };
            set_key(&media, Some(key));
            let seen = |path: &str, ranges| observe(media.files.encryption(), path, ranges);
            match action {
                "run" => {
                    media.files.encryption().set_encrypts_writes(op[3] == true);
                    let replacement = op.get(4).map(bytes);
                    let result = migrate(
                        &media,
                        TestVolume::replacing(move |path| {
                            if let Some(data) = replacement.as_ref().filter(|_| path == busy) {
                                let new = format!("{path}.new");
                                fs::write(&new, data).and_then(|()| fs::rename(new, path)).expect("file");
                            }
                        }),
                    );
                    let names = ["", "cache", "short-cache"].map(|folder| names(&media.path(folder)));
                    let is_scratch = |name: &&String| name.ends_with(".mbcopy") || name.ends_with(".mbtmp");
                    return vec![
                        json!(result.encrypted),
                        json!([result.already_encrypted, result.unchanged]),
                        json!(result.deferred),
                        json!(result.failed),
                        json!(result.stale_partials),
                        json!(result.unreadable),
                        json!(names.iter().flatten().filter(is_scratch).count()),
                    ];
                }
                "read" => {
                    let files = [&first, &link, &second, &preview].map(|path| seen(path, None));
                    return vec![json!(files), identities()];
                }
                "read-busy" => return seen(&busy, None),
                "read-partial" => return seen(&partial, op.get(3)),
                name => unsupported(name),
            }
        }
    }
    Vec::new()
}

pub fn scans(root: &str) -> Vec<Value> {
    let media = encrypting(&format!("{root}/media"), KEY);
    let path = media.path("entry");
    fs::write(&path, [0, 1, 2]).expect("file");
    let wall = UNIX_EPOCH + Duration::from_secs(seconds_now() as u64);
    let steady = || TestVolume { is_local: Some(true), follows_renames: Some(true), ..TestVolume::at(wall) };
    let entries = TestVolume::unreadable().entries;
    let run = |volume| counts(&migrate(&media, volume));
    let mut output = vec![
        json!([run(TestVolume { entries, ..steady() }), has_marker(&media), format(&media, &path)]),
        json!([run(steady()), has_marker(&media), format(&media, &path)]),
        json!([run(TestVolume { is_local: Some(false), ..steady() }), has_marker(&media)]),
    ];
    let calls = Arc::new(AtomicU32::new(0));
    let counted = calls.clone();
    let clock = Box::new(move || wall + Duration::from_secs(5) * counted.fetch_add(1, Ordering::Relaxed));
    let stepped = run(TestVolume { clock: Some(clock), ..steady() });
    output.push(json!([stepped, has_marker(&media), calls.load(Ordering::Relaxed)]));
    let encryption = media.files.encryption().clone();
    let locking = Box::new(move || {
        encryption.set_key_provider(Some(Arc::new(|| None)));
        wall
    });
    let locked = run(TestVolume { clock: Some(locking), ..TestVolume::remote() });
    output.push(json!([locked, format(&media, &path)]));
    set_key(&media, Some(KEY));
    output.push(format(&media, &path));
    let missing = format!("{root}/missing");
    output.push(json!(share_device(&[root.to_owned(), missing.clone()])));
    output.push(json!(share_device(&[root.to_owned(), format!("{path}/child")])));
    output.push(json!(SystemVolume.is_local(&missing)));
    output.push(json!(SystemVolume.renaming_changes_time(&missing)));
    output
}

pub fn busy(root: &str) -> Vec<Value> {
    let media = encrypting(&format!("{root}/media"), OLD_KEY);
    let preview = media.represent("thumb", "small", Lifetime::General, vec![0x10, 0xaa]).expect("preview");
    media.files.encryption().set_encrypts_writes(false);
    Session::new(&media, "stale").store(0, vec![0x11, 0x22]);
    media.store("suspended", vec![0xee, 0xff]);
    let keepers = ["stale", "thumb"].map(|id| media.files.keep(id));
    media.files.suspend(["suspended"]);
    let (partial, held) = (media.path("stale_partial"), media.path("suspended"));
    age(&partial, 8 * DAY);
    set_key(&media, Some(KEY));
    media.files.encryption().set_encrypts_writes(true);
    let run = || {
        let result = counts(&migrate(&media, TestVolume::remote()));
        json!([result, is_present(&partial), is_present(&preview), format(&media, &held)])
    };
    let deferred = run();
    drop(keepers);
    media.files.resume("suspended");
    vec![deferred, run()]
}

pub fn staging(root: &str) -> Vec<Value> {
    let media = encrypting(&format!("{root}/media"), KEY);
    let paths = ["blocked", "removed", "commit", "linked", "linked.jpg"].map(|name| media.path(name));
    paths[..4].iter().for_each(|path| fs::write(path, [0, 1, 2]).expect("file"));
    fs::hard_link(&paths[3], &paths[4]).expect("link");
    ["blocked.mbcopy.mbtmp", "linked.jpg.mbcopy"]
        .iter()
        .for_each(|name| fs::create_dir(media.path(name)).expect("folder"));
    let [_, removed, commit, ..] = paths.clone();
    let volume = TestVolume::replacing(move |path| {
        if path == removed {
            fs::remove_file(path).expect("file");
        } else if path == commit {
            fs::remove_file(format!("{path}.mbcopy")).expect("file");
        }
    });
    let result = migrate(&media, TestVolume { is_local: Some(false), ..volume });
    let staged: Vec<_> = paths[..4].iter().map(|path| is_present(&format!("{path}.mbcopy"))).collect();
    vec![counts(&result), json!(paths.each_ref().map(|path| format(&media, path))), json!(staged)]
}

pub fn partial_failures(root: &str) -> Vec<Value> {
    let media = encrypting(&format!("{root}/media"), KEY);
    let path = media.path("partial_partial");
    let meta = format!("{path}.meta");
    let data = [0xee, 0xbb, 0xaa, 0x11];
    fs::write(&path, data).and_then(|()| fs::write(&meta, [])).expect("file");
    age(&path, 2 * HOUR);
    let run = || counts(&migrate(&media, TestVolume::remote()));
    let failed = json!([run(), format(&media, &path), is_present(&format!("{path}.mbcopy"))]);
    let mut map = MediaMap::default();
    map.fill(0..4);
    map.write(&meta).expect("map");
    let repaired = json!([run(), format(&media, &path)]);
    let [missing, blocked, target, source] =
        ["dangling", "blocked", "target", "source"].map(|name| format!("{root}/{name}"));
    symlink(format!("{root}/missing"), &missing).expect("link");
    fs::create_dir(&blocked).expect("folder");
    let sentinel = format!("{blocked}/sentinel");
    fs::write(&sentinel, [1]).and_then(|()| fs::write(&source, data)).expect("file");
    let cipher = MediaCipher::new(&KEY);
    let errors = [(&missing, &target), (&source, &blocked), (&blocked, &target)]
        .map(|(source, target)| encrypt_partial_file(source, &meta, target, &cipher).is_ok());
    vec![failed, repaired, json!(errors), raw(&sentinel)]
}

fn row(file: &LinkedNames) -> Value {
    json!([file.primary_name(), file.names, file.metadata.len()])
}

pub fn batches(root: &str) -> Vec<Value> {
    let folder = format!("{root}/scan");
    let (path, outside) = (format!("{folder}/item"), format!("{root}/outside"));
    fs::create_dir(&folder).and_then(|()| fs::write(&path, [0x11, 0x22, 0x33])).expect("file");
    fs::hard_link(&path, &outside).expect("link");
    let stopped = || {
        let Scanned { end, files, unchanged } = scanned(&folder, None, 1);
        json!([end, files.iter().map(|file| json!([row(file)])).collect::<Vec<_>>(), unchanged])
    };
    let mut output = vec![stopped(), stopped()];
    fs::remove_file(outside).expect("link");
    ["jpg", "png"].iter().for_each(|extension| fs::hard_link(&path, format!("{path}.{extension}")).expect("link"));
    output.push(files_in(&folder, None).iter().map(row).collect());
    output
}

pub fn recovery(root: &str) -> Vec<Value> {
    let media = encrypting(root, OLD_KEY);
    media.store("retired", vec![0xab, 0x01, 0xcd]);
    let preview = media.represent("retired", "preview", Lifetime::General, vec![0xab, 0xcd]).expect("preview");
    let link = media.files.complete_path("retired", Some("jpg")).expect("link");
    set_key(&media, Some(KEY));
    media.store("live", vec![0x88, 0xaa]);
    media.files.encryption().set_encrypts_writes(false);
    media.store("retained", vec![1, 0xff, 2]);
    Session::new(&media, "stale").store(0, vec![0x12, 0x34]);
    media.settle();
    let stale = media.path("stale_partial");
    age(&stale, 8 * DAY);
    media.files.encryption().set_encrypts_writes(true);
    let result = migrate(&media, TestVolume::default());
    let meta = format!("{stale}.meta");
    let left = [&media.path("retired"), &link, &preview, &stale, &meta].map(|path| is_present(path));
    let recovered = ["retained", "live"].map(|name| {
        let path = media.path(name);
        json!([media.contents.is_protected(&path), read(&media, &path)])
    });
    let handled = json!([result.already_encrypted, result.unchanged]);
    let counts = [result.deferred, result.failed, result.stale_partials, result.unreadable].map(|count| json!(count));
    vec![
        [json!(result.encrypted), handled].into_iter().chain(counts).collect(),
        json!(left),
        json!(recovered),
        json!(media.files.is_suspended("retired")),
    ]
}

pub fn groups(root: &str) -> Vec<Value> {
    let folder = format!("{root}/scan");
    fs::create_dir(&folder).expect("folder");
    let path = |name: &str| format!("{folder}/{name}");
    let written: [(&str, &[u8]); 6] = [
        ("joined", &[0x12, 0x34]),
        ("external", &[0xef]),
        ("solo", &[1, 2, 3]),
        (".hidden", &[1]),
        ("staged.mbcopy", &[1]),
        ("joined_partial.meta", &[1]),
    ];
    written.iter().for_each(|(name, data)| fs::write(path(name), data).expect("file"));
    fs::hard_link(path("joined"), path("joined.jpg")).expect("link");
    fs::hard_link(path("external"), format!("{root}/outside-link")).expect("link");
    symlink(path("solo"), path("symlink")).expect("link");
    let mut files = files_in(&folder, None);
    files.sort_by(|one, other| one.names.cmp(&other.names));
    let inventory: Vec<_> = files
        .iter()
        .map(|file| json!([file.primary_name(), file.names, file.metadata.len(), file.owners(false)]))
        .collect();
    let quiet = scanned(&folder, Some(i64::MAX), usize::MAX);
    let first = scanned(&folder, None, 1);
    vec![
        json!(inventory),
        json!(quiet.end),
        json!(quiet.unchanged),
        json!(first.end),
        json!(first.files.len()),
        json!(files_in(&format!("{root}/missing"), None).len()),
    ]
}

pub fn vanished(root: &str, op: &[Value]) -> Vec<Value> {
    let media = encrypting(root, numbered_key(31, 31));
    fs::write(media.path("vanished"), bytes(&op[2])).expect("file");
    let (removed, is_removed) = channel();
    let volume = TestVolume::reading(move |entries| {
        let entry = entries.next();
        if let Some(Ok(entry)) =
            entry.as_ref().filter(|entry| entry.as_ref().is_ok_and(|entry| entry.file_name() == "vanished"))
        {
            let _ = removed.send(fs::remove_file(entry.path()).is_ok());
        }
        entry
    });
    let result = migrate(&media, TestVolume { is_local: Some(false), ..volume });
    let is_removed = is_removed.try_recv() == Ok(true);
    vec![json!(is_removed), json!(result.encrypted), json!(result.failed), json!(result.deferred)]
}

pub fn lookup(root: &str, op: &[Value]) -> Vec<Value> {
    const NAME: &str = "migration-lookup-fixture-long-name";
    let vanishes = op[1] == "lookup-vanish";
    let media = encrypting(root, numbered_key(31, 31));
    let folder = media.path("cache");
    let path = format!("{folder}/{NAME}");
    fs::write(&path, bytes(&op[2])).expect("file");
    let steady = || TestVolume {
        is_local: Some(true),
        follows_renames: Some(true),
        ..TestVolume::at(UNIX_EPOCH + Duration::from_secs(4_000_000_000))
    };
    let run = |volume| {
        let result = migrate(&media, volume);
        json!([result.encrypted, result.failed, result.deferred, has_marker(&media)])
    };
    let (touched, was_touched) = channel();
    let set_mode = move |mode| fs::set_permissions(&folder, Permissions::from_mode(mode)).expect("permissions");
    let mut is_blocked = false;
    let volume = TestVolume::reading(move |entries| {
        if std::mem::take(&mut is_blocked) {
            set_mode(0o700);
        }
        let entry = entries.next();
        if let Some(Ok(found)) =
            entry.as_ref().filter(|found| found.as_ref().is_ok_and(|found| found.file_name() == NAME))
        {
            let _ = touched.send(());
            if vanishes {
                fs::remove_file(found.path()).expect("file");
            } else {
                set_mode(0o600);
                is_blocked = true;
            }
        }
        entry
    });
    let before = run(TestVolume { entries: volume.entries, ..steady() });
    let original = raw(&path);
    let retry = run(steady());
    vec![json!(was_touched.try_recv().is_ok()), before, original, retry, read(&media, &path)]
}

pub fn lifetime(root: &str) -> Vec<Value> {
    let run = |name: &str, data: Option<[u8; 2]>| {
        let media = encrypting(&format!("{root}/{name}"), numbered_key(7, 19));
        media.settle();
        let path = media.path("fixture");
        if let Some(data) = data {
            fs::write(&path, data).expect("file");
        }
        let files = Arc::downgrade(&media.files);
        let (start, started) = channel();
        let (done, result) = channel();
        let owner = Mutex::new(Some(media));
        let clock = move || {
            if let Some(media) = owner.lock().expect("owner").take() {
                started.recv_timeout(PATIENCE).expect("start");
                drop(media);
            }
            SystemTime::now()
        };
        let volume = TestVolume { clock: Some(Box::new(clock)), ..TestVolume::remote() };
        files.upgrade().expect("files").encrypt_stored_files(volume, move |migrated| _ = done.send(migrated));
        start.send(()).expect("start");
        let result: Migrated = result.recv_timeout(PATIENCE).expect("migration");
        let is_released = files.upgrade().is_none();
        json!([is_released, result.encrypted, result.failed, result.watermark_lag, raw(&path)])
    };
    vec![run("populated", Some([0xab, 0xc0])), run("empty", None)]
}

pub fn scheduled(root: &str, op: &[Value]) -> Vec<Value> {
    let media = Media::reopen(root, true);
    fs::write(media.path(CONFIGURED_MARKER_NAME), [9, 0, 0, 0]).expect("marker");
    media.store("audit", bytes(&op[2]));
    let (done, result) = channel();
    media.files.configure_encryption(numbered_key(51, 51), true, move |migrated| _ = done.send(migrated));
    result.recv_timeout(PATIENCE).expect("migration");
    let path = media.path("audit");
    vec![json!(media.contents.is_protected(&path)), read(&media, &path)]
}

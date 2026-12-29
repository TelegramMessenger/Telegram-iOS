use std::cell::{Cell, RefCell};
use std::fs::{self, DirEntry, File, Permissions, ReadDir};
use std::io;
use std::os::unix::fs::{symlink, MetadataExt, PermissionsExt};
use std::path::Path;
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use postbox_core::media_cipher::Marker;
use postbox_core::media_contents::MediaContents;
use postbox_core::media_files::{KeyProvider, MediaEncryption};
use postbox_core::media_leftovers::{remove_scratch_files, SCANNED_MARKER_NAME};
use postbox_core::media_volume::{SystemVolume, Volume};
use postbox_core::metadata::MediaEncryptionKey;
use serde_json::{json, Value};

use crate::media_contents::{names, numbered_key, optional, raw, Media};
use crate::media_files::payload;
use crate::{bytes, list, long, text, unsupported};

pub const CUTOFF: i64 = 1_000_000_000;
const FAULT_TIME: u64 = 4_000_000_000;

fn key(id: u32) -> MediaEncryptionKey {
    MediaEncryptionKey { id, key: [id as u8; 32] }
}

fn provider(key: MediaEncryptionKey) -> KeyProvider {
    Arc::new(move || Some(key.clone()))
}

fn at(seconds: i64) -> SystemTime {
    UNIX_EPOCH + Duration::from_secs(seconds as u64)
}

pub fn seed(root: &str, item: &[Value]) {
    let path = format!("{root}/{}", text(&item[0]));
    fs::create_dir_all(Path::new(&path).parent().expect("folder")).expect("folder");
    match item[1].as_str() {
        Some(_) => fs::write(&path, bytes(&item[1])).expect("file"),
        None => fs::create_dir_all(&path).expect("folder"),
    }
    let time = at(CUTOFF + long(&item[2]));
    File::open(&path).and_then(|file| file.set_modified(time)).expect("time");
}

fn change_time(path: &str) -> i64 {
    fs::symlink_metadata(path).expect("metadata").ctime()
}

struct TestVolume {
    time: Cell<u64>,
    drift: Cell<u64>,
    records_changes: bool,
    full_scan: bool,
}

impl Volume for TestVolume {
    fn now(&self) -> SystemTime {
        let time = self.time.get();
        self.time.set(time + self.drift.get());
        UNIX_EPOCH + Duration::from_secs(time)
    }

    fn records_changes(&self, _: &str) -> bool {
        self.records_changes
    }

    fn wants_full_scan(&self) -> bool {
        self.full_scan
    }
}

struct FaultyVolume<'a> {
    root: &'a str,
    kind: &'a str,
    encryption: &'a MediaEncryption,
    provider: Option<KeyProvider>,
    changed: Cell<bool>,
    is_blocked: Cell<bool>,
    unread: RefCell<Vec<u64>>,
}

impl<'a> FaultyVolume<'a> {
    fn new(root: &'a str, kind: &'a str, encryption: &'a MediaEncryption) -> Self {
        let provider = encryption.key_provider();
        let (changed, is_blocked) = (Cell::default(), Cell::default());
        Self { root, kind, encryption, provider, changed, is_blocked, unread: RefCell::default() }
    }

    fn set_mode(&self, mode: u32) {
        fs::set_permissions(self.root, Permissions::from_mode(mode)).expect("permissions");
    }

    fn unblock(&self) {
        if self.is_blocked.take() {
            self.set_mode(0o700);
        }
    }
}

impl Volume for FaultyVolume<'_> {
    fn now(&self) -> SystemTime {
        UNIX_EPOCH + Duration::from_secs(FAULT_TIME)
    }

    fn records_changes(&self, _: &str) -> bool {
        true
    }

    fn wants_full_scan(&self) -> bool {
        false
    }

    fn next_entry(&self, entries: &mut ReadDir) -> Option<io::Result<DirEntry>> {
        self.unblock();
        if !self.changed.get() && matches!(self.kind, "replace" | "reinstall") {
            let provider = if self.kind == "replace" { Some(provider(key(2))) } else { self.provider.clone() };
            self.encryption.set_key_provider(provider);
            self.changed.set(true);
        }
        let entry = entries.next();
        let Some(Ok(found)) = &entry else {
            if self.kind == "replace" {
                self.encryption.set_key_provider(self.provider.clone());
            }
            return if self.kind == "directory" { Some(Err(io::Error::other("no entry"))) } else { entry };
        };
        if found.file_name() == "candidate" {
            match self.kind {
                "vanish" => self.changed.set(fs::remove_file(found.path()).is_ok()),
                "lookup" => {
                    self.set_mode(0o600);
                    self.is_blocked.set(true);
                    self.changed.set(true);
                }
                _ => {}
            }
        }
        entry
    }

    fn read_start(&self, file: &File, buffer: &mut [u8]) -> io::Result<usize> {
        if self.kind != "header" {
            return SystemVolume.read_start(file, buffer);
        }
        self.unread.borrow_mut().push(file.metadata()?.len());
        Err(io::Error::other("no signature"))
    }
}

pub fn unreadable(directory: &str, op: &[Value]) -> Vec<Value> {
    let root = format!("{directory}/scan");
    fs::create_dir_all(&root).expect("folder");
    let encryption = Arc::new(MediaEncryption::default());
    let contents = MediaContents::default();
    contents.protect(&root, &encryption);
    let marker = format!("{root}/{SCANNED_MARKER_NAME}");
    let watermark = || {
        let marker = fs::read(&marker).ok()?;
        encryption.cipher()?.watermark(Marker::UnreadableScanned, &marker)
    };
    let mut volume = TestVolume { time: Cell::new(0), drift: Cell::new(0), records_changes: true, full_scan: false };
    let (mut follows_renames, mut blocked) = (true, None);
    let mut output = Vec::new();
    for action in &op[2..] {
        let path = || format!("{root}/{}", text(&action[1]));
        let observed = match text(&action[0]) {
            "key" => {
                encryption.set_key_provider(Some(provider(key(long(&action[1]) as u32))));
                encryption.set_encrypts_writes(true);
                continue;
            }
            "write" => json!(contents.write(bytes(&action[2]), &path()).is_ok()),
            "read" => optional(contents.read(&path())),
            "exists" => json!(Path::new(&path()).exists()),
            "plain" => {
                seed(&root, &list(action)[1..]);
                continue;
            }
            "publish" => {
                fs::rename(path(), format!("{root}/{}", text(&action[2]))).expect("file");
                continue;
            }
            "damage-marker" => {
                let mut data = fs::read(&marker).expect("marker");
                data[20] ^= 1;
                fs::write(&marker, data).expect("marker");
                continue;
            }
            "marker-present" => json!(Path::new(&marker).exists()),
            "marker-at-change" => json!(watermark() == Some(change_time(&path()))),
            "marker" => json!(watermark()),
            "temporary-count" => json!(names(&root).iter().filter(|name| name.ends_with(".mbtmp")).count()),
            "block-open" => {
                fs::set_permissions(path(), Permissions::from_mode(0o0)).expect("permissions");
                blocked = Some(path());
                continue;
            }
            "unblock" => {
                fs::set_permissions(blocked.take().expect("blocked"), Permissions::from_mode(0o600))
                    .expect("permissions");
                continue;
            }
            "rename-updates" => {
                follows_renames = action[1].as_bool().expect("updates");
                continue;
            }
            "drift-limit" => {
                volume.drift.set(if long(&action[1]) < 0 { 2 } else { 0 });
                continue;
            }
            "scan-fault" => {
                let volume = FaultyVolume::new(&root, text(&action[1]), &encryption);
                output.push(json!(contents.remove_unreadable_files(&root, &volume)));
                volume.unblock();
                output.push(json!(volume.changed));
                json!(volume.unread)
            }
            "scan" => {
                volume.time.set(long(&action[1]) as u64);
                volume.records_changes = follows_renames && action[2].as_bool().expect("local");
                volume.full_scan = action[3].as_bool().expect("full scan");
                json!(contents.remove_unreadable_files(&root, &volume))
            }
            name => unsupported(name),
        };
        output.push(observed);
    }
    output
}

pub fn scratch(directory: &str, op: &[Value]) -> Vec<Value> {
    let root = format!("{directory}/scratch");
    let mut output = Vec::new();
    for action in &op[2..] {
        match text(&action[0]) {
            "seed" => list(&action[1]).iter().for_each(|item| seed(&root, list(item))),
            "scratch" => output.push(json!(remove_scratch_files(&root, CUTOFF))),
            "exist" => {
                let exists = |name: &&Value| Path::new(&format!("{root}/{}", text(name))).exists();
                output.push(json!(list(&action[1]).iter().filter(exists).collect::<Vec<_>>()));
            }
            name => unsupported(name),
        }
    }
    output
}

pub fn recovery(root: &str) -> Vec<Value> {
    let [old_key, new_key] = [(11, 31), (12, 32)].map(|(id, byte)| MediaEncryptionKey { id, key: [byte; 32] });
    let media = Media::new(root, old_key, true);
    let contents = &media.contents;
    let path = |name: &str| format!("{root}/{name}");
    let [old, current, plain, alias, export] = ["old", "current", "plain", "plain-link", "exported"].map(path);
    let exists = |path: &str| json!(Path::new(path).exists());
    let old_written = contents.write(vec![1, 2, 3], &old).is_ok();
    media.encryption.set_key_provider(Some(provider(new_key.clone())));
    let current_written = contents.write(vec![0xff, 0xff, 0, 0x11], &current).is_ok();
    fs::write(&plain, (0..9).collect::<Vec<u8>>()).expect("file");
    symlink(&plain, &alias).expect("link");
    media.encryption.set_key_provider(Some(Arc::new(|| None)));
    let before = json!([contents.is_protected(&old), contents.is_protected(&current), exists(&old)]);
    let locked =
        [media.part(&current, 1, 2), json!(contents.remove_unreadable_files(root, &SystemVolume)), exists(&old)];
    media.encryption.set_key_provider(Some(provider(new_key)));
    let mut output = vec![json!(old_written), json!(current_written), before];
    output.extend(locked);
    output.extend([(); 2].map(|()| json!(contents.remove_unreadable_files(root, &SystemVolume))));
    output.extend([exists(&old), optional(contents.read(&current)), optional(contents.read(&alias))]);
    output.extend([json!(contents.export(&current, &export).is_ok()), raw(&export)]);
    output.push(json!(contents.export(&current, &path("missing/file")).is_ok()));
    let [source, copy] = ["source-folder", "copied-folder"].map(path);
    fs::create_dir(&source).expect("folder");
    fs::write(format!("{source}/item"), [0xdd, 0xee]).expect("file");
    assert!(media.copy(&source, &copy).is_none(), "folder copy");
    output.push(raw(&format!("{copy}/item")));
    output.push(json!(media.copy(&old, &path("missing-copy"))));
    output
}

pub fn expired(root: &str, op: &[Value]) -> Vec<Value> {
    let (path, missing) = (format!("{root}/source"), format!("{root}/dest"));
    let Media { contents, encryption } = Media::new(root, MediaEncryptionKey { id: 77, key: [9; 32] }, true);
    let mut output = vec![
        json!(contents.write(bytes(&op[2]), &path).is_ok()),
        json!(contents.encrypt_plain_files(&missing)),
        json!(contents.remove_unreadable_files(&missing, &SystemVolume)),
    ];
    drop(encryption);
    let leases = postbox_core::media_leases::MediaLeases::new(format!("{root}/leases"), Duration::ZERO);
    output.push(json!(contents.read(&path).is_none()));
    output.push(json!(contents.appender(&path).is_none()));
    output.push(json!(leases.lease(&contents, &path, "file").is_none()));
    output
}

pub fn interrupted(root: &str, op: &[Value]) -> Vec<Value> {
    let (path, marker) = (format!("{root}/source"), format!("{root}/{SCANNED_MARKER_NAME}"));
    let media = Media::new(root, MediaEncryptionKey { id: 77, key: [9; 32] }, true);
    fs::write(&path, bytes(&op[2])).expect("file");
    let faulty = |kind| FaultyVolume::new(root, kind, &media.encryption);
    let mut output = vec![
        json!(media.contents.remove_unreadable_files(root, &faulty("directory"))),
        json!(Path::new(&marker).exists()),
        json!(media.contents.remove_unreadable_files(root, &faulty("header"))),
    ];
    let scanned = fs::read(&marker).ok().and_then(|marker| {
        let cipher = media.encryption.cipher()?;
        cipher.watermark(Marker::UnreadableScanned, &marker)
    });
    output.push(json!(scanned.map(|time| time > 0 && time < 3_000_000_000)));
    output.push(raw(&path));
    output
}

pub fn protected_folders(root: &str) -> Vec<Value> {
    let media = Media::new(&format!("{root}/media"), numbered_key(3, 4), true);
    let contents = &media.contents;
    let (legacy, fresh) = (payload(20_000, 7), payload(5000, 3));
    let header = |path: &str| optional(fs::read(path).ok().map(|data| data[..8].to_vec()));
    let folder = format!("{root}/Wallpapers");
    let [old, hidden, new] = ["legacy.png", ".hidden", "fresh.png"].map(|name| format!("{folder}/{name}"));
    fs::create_dir(&folder).expect("folder");
    fs::write(&old, &legacy).expect("file");
    fs::write(&hidden, [1]).expect("file");
    let outside = format!("{root}/outside.png");
    let wrote_outside = contents.write(legacy, &outside).is_ok();
    let outside_header = header(&outside);
    contents.protect(&folder, &media.encryption);
    let mut output = vec![json!(wrote_outside), outside_header, json!(contents.write(fresh.clone(), &new).is_ok())];
    output.extend([header(&new), optional(contents.read(&new)), header(&old), optional(contents.read(&old))]);
    output.push(json!(contents.encrypt_plain_files(&folder)));
    output.extend([header(&old), optional(contents.read(&old)), raw(&hidden)]);
    output.extend([json!(contents.encrypt_plain_files(&folder)), json!(names(&folder))]);
    let keyless = format!("{root}/keyless");
    let without_key = Arc::new(MediaEncryption::default());
    fs::create_dir(&keyless).expect("folder");
    contents.protect(&keyless, &without_key);
    let path = format!("{keyless}/a.png");
    output.extend([json!(contents.write(fresh, &path).is_ok()), header(&path)]);
    output.push(json!(contents.encrypt_plain_files(&keyless)));
    output.push(json!(contents.remove_unreadable_files(&keyless, &SystemVolume)));
    output.push(json!(Path::new(&path).exists()));
    output.extend([optional(contents.read(&outside)), optional(contents.read(&path))]);
    output
}

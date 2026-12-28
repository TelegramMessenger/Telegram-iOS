use std::fs;
use std::io::{self, Read, Seek, SeekFrom};
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};
use std::thread::sleep;
use std::time::{Duration, Instant};

use postbox_core::media_cipher::{MediaEncryption, MediaKey, HEADER_SIZE};
use postbox_core::media_content::{AppendWriter, MediaCursor, ProtectedFolders};
use postbox_core::media_leases::{Lease, PlaintextLeases};
use postbox_core::media_sweep::remove_unreadable_files;
use postbox_sqlite::system::process_start;
use serde_json::{json, Value};

use crate::media::{contents, payload};
use crate::{bytes, hex, list, long, text, unsupported};

pub fn encryption(id: u32, key: [u8; 32], encrypts_writes: bool) -> Arc<MediaEncryption> {
    Arc::new(MediaEncryption::new(move || Some(MediaKey { id, key }), encrypts_writes))
}

fn spread_key(id: u32, seed: u8) -> Arc<MediaEncryption> {
    encryption(id, std::array::from_fn(|index| (index as u8).wrapping_mul(11).wrapping_add(seed)), true)
}

fn optional(bytes: Option<Vec<u8>>) -> Value {
    json!(bytes.map(|bytes| hex(&bytes)))
}

pub fn read(encryption: &MediaEncryption, path: &Path) -> Value {
    optional(encryption.open(path).ok().and_then(|reader| reader.read_all()))
}

fn window(encryption: &MediaEncryption, path: &Path, offset: i64, count: i64) -> Value {
    let start = offset.max(0);
    let count = (offset + count.max(0)).max(start) - start;
    optional(encryption.open(path).ok().and_then(|reader| reader.read(start as u64, count as u64)))
}

fn is_encrypted(encryption: &MediaEncryption, path: &Path) -> bool {
    encryption.open(path).is_ok_and(|reader| reader.is_encrypted())
}

fn copy_code(encryption: &MediaEncryption, source: &Path, destination: &Path) -> Option<i32> {
    let error = encryption.copy(source, destination).err()?;
    let code = if encryption.open(source).is_ok() { 512 } else { 260 };
    Some(if error.kind() == io::ErrorKind::AlreadyExists { 516 } else { code })
}

fn copy_error(encryption: &MediaEncryption, source: &Path, destination: &Path) -> Value {
    json!(copy_code(encryption, source, destination).map(|code| json!(["NSCocoaErrorDomain", code])))
}

fn relative(path: &Path, root: &Path) -> Value {
    json!(path.strip_prefix(root).unwrap_or(path))
}

pub fn names(folder: &Path) -> Vec<String> {
    let entries = fs::read_dir(folder).expect("folder");
    let mut names: Vec<_> = entries.map(|entry| entry.expect("entry").file_name().into_string().unwrap()).collect();
    names.sort_unstable();
    names
}

pub fn new_folder(root: &Path, name: &str) -> PathBuf {
    let folder = root.join(name);
    fs::create_dir_all(&folder).expect("folder");
    folder
}

pub fn put(path: PathBuf, bytes: &[u8]) -> PathBuf {
    fs::write(&path, bytes).expect("file");
    path
}

pub fn run(directory: &str, op: &[Value]) -> Vec<Value> {
    let is_protected = op[1] == "protected";
    if op[1] != "plain" && !is_protected {
        unsupported(&format!("content {}", op[1]));
    }
    let directory = Path::new(directory);
    let (path, destination) = (new_folder(directory, "probe-content").join("payload"), directory.join("probe-export"));
    let own = encryption(42, [9; 32], is_protected);
    let mut reads = Vec::new();
    for action in &op[2..] {
        let read = match text(&action[0]) {
            "write" => json!(own.write(&bytes(&action[1]), &path).is_ok()),
            "migrate" => json!(own.encrypt_plain_files(path.parent().expect("folder"))),
            "info" => json!([own.content_size(&path), is_encrypted(&own, &path), own.is_protected(&path)]),
            "read" => read(&own, &path),
            "slice" => {
                let slice = window(&own, &path, long(&action[1]), long(&action[2]));
                json!([slice, slice, is_encrypted(&own, &path)])
            }
            "append" => {
                let mut writer = AppendWriter::open(&own, &path).expect("file");
                list(&action[1]).iter().map(|part| json!(writer.append(&bytes(part)).ok())).collect()
            }
            "copy" => copy_code(&own, &path, &destination).map_or(json!("copied"), |code| json!(code)),
            "export" => json!(own.export(&path, &destination).is_ok()),
            "destination" => contents(&destination),
            "lease" => {
                let leases = PlaintextLeases::new(&directory.join("probe-leases"), Duration::ZERO);
                let lease = |name| leases.lease(&own, &path, name).expect("lease");
                let (one, two) = (lease(text(&action[1])), lease(text(&action[1])));
                let other = lease("separate.bin");
                let paths = [&one, &two, &other].map(|lease| relative(&lease.path, directory));
                let path_of_two = two.path.clone();
                reads.push(json!([paths, one.is_decrypted, contents(&one.path)]));
                drop(one);
                reads.push(json!(path_of_two.exists()));
                drop(two);
                reads.push(json!(path_of_two.exists()));
                leases.purge(&[&path]);
                reads.push(json!(other.path.exists()));
                json!(leases.paths().len())
            }
            name => panic!("unknown content action {name}"),
        };
        reads.push(read);
    }
    reads
}

struct Fixture {
    root: PathBuf,
    own: Arc<MediaEncryption>,
    folders: ProtectedFolders,
}

impl Fixture {
    fn new(directory: &str, name: &str, own: Arc<MediaEncryption>) -> Self {
        let root = new_folder(Path::new(directory), &format!("p2mb-{name}"));
        let mut folders = ProtectedFolders::default();
        folders.add(&new_folder(&root, "media"), &own);
        Self { root, own, folders }
    }

    fn store(&self, name: &str, bytes: &[u8]) -> PathBuf {
        let path = self.root.join("media").join(name);
        self.own.write(bytes, &path).expect("file");
        path
    }

    fn header(&self, path: &Path) -> Value {
        json!(hex(&fs::read(path).expect("file")[..8]))
    }

    fn leases(&self, grace: Duration) -> PlaintextLeases {
        PlaintextLeases::new(&self.root.join("leases"), grace)
    }
}

pub fn scenario(directory: &str, name: &str) -> Vec<Value> {
    let own = match name {
        "content_append_writer" => spread_key(6, 7),
        "content_protected_dirs" => spread_key(3, 4),
        _ => spread_key(1, 1),
    };
    let mut files = Fixture::new(directory, name, own.clone());
    let root = files.root.clone();
    let mode = |path: &Path| fs::symlink_metadata(path).expect("file").mode() & 0o777;
    match name {
        "content_reads_decrypt" => {
            let data = payload(200_000, 7);
            let path = files.store("resource", &data);
            let stored = fs::read(&path).expect("file");
            let own = files.folders.encryption(&path);
            let plain = put(root.join("plain.bin"), &data[..1000]);
            let other = files.folders.encryption(&plain);
            vec![
                json!(hex(&stored[HEADER_SIZE..])),
                read(&own, &path),
                json!(is_encrypted(&own, &path)),
                json!(own.is_protected(&path)),
                json!(own.content_size(&path)),
                window(&own, &path, 70_001, 333),
                window(&own, &path, 199_990, 100),
                read(&own, &path),
                json!(is_encrypted(&own, &path)),
                read(&other, &plain),
                json!(is_encrypted(&other, &plain)),
                json!(other.is_protected(&plain)),
                read(&other, &root.join("missing")),
            ]
        }
        "content_keyless_refuses" => {
            let path = files.store("resource", &payload(5000, 7));
            let copied = new_folder(&root, "other").join("copied");
            fs::copy(path, &copied).expect("file");
            let keyless = Arc::new(MediaEncryption::new(|| None, false));
            files.folders.add(copied.parent().expect("folder"), &keyless);
            let keyless = files.folders.encryption(&copied);
            let lease = files.leases(Duration::ZERO).lease(&keyless, &copied, "x").ok();
            vec![
                read(&keyless, &copied),
                json!(keyless.is_protected(&copied)),
                copy_error(&keyless, &copied, &root.join("out")),
                json!(lease.map(|lease| lease.path.clone())),
            ]
        }
        "content_copy_semantics" => {
            let data = payload(50_000, 7);
            let path = files.store("resource", &data);
            let copy = root.join("copy.bin");
            own.copy(&path, &copy).expect("a copy");
            let mut reads = vec![contents(&copy), copy_error(&own, &path, &copy), contents(&copy)];
            let never = root.join("never");
            reads.extend([copy_error(&own, &root.join("missing"), &never), json!(never.exists())]);
            let folder = new_folder(&root, "folder");
            put(folder.join("inner"), &[1, 2, 3]);
            own.copy(&folder, &root.join("folder-copy")).expect("a copy");
            reads.push(contents(&root.join("folder-copy/inner")));
            let (plain, plain_copy) = (put(root.join("plain"), &data[..10]), root.join("plain-copy"));
            own.copy(&plain, &plain_copy).expect("a copy");
            reads.extend([contents(&plain_copy), copy_error(&own, &plain, &plain_copy)]);
            let replaced = put(root.join("replaced"), &data[..20]);
            let reader = own.open(&replaced).expect("file");
            let replaced_copy = root.join("replaced-copy");
            reads.push(json!(i32::from(fs::rename(path, replaced).is_err())));
            reads.push(json!(i32::from(reader.copy_plain(&replaced_copy).is_err())));
            reads.push(contents(&replaced_copy));
            reads
        }
        "content_export_atomic" => {
            let path = files.store("resource", &payload(30_000, 7));
            let folder = new_folder(&root, "exports");
            let destination = put(folder.join("photo.jpg"), b"old");
            let is_exported = own.export(&path, &destination).is_ok();
            let before = names(&folder);
            let is_missing_exported = own.export(&root.join("missing"), &folder.join("other")).is_ok();
            let after = names(&folder);
            vec![json!(is_exported), contents(&destination), json!(before), json!(is_missing_exported), json!(after)]
        }
        "content_leases_private" => {
            let path = files.store("resource", &payload(40_000, 7));
            let leases = files.leases(Duration::ZERO);
            let lease = |name| leases.lease(&own, &path, name).expect("lease");
            let (first, second, other) = (lease("photo.jpg"), lease("photo.jpg"), lease("other.png"));
            let folder = first.path.parent().expect("folder").to_owned();
            let paths = [&first.path, &second.path, leases.folder(), &other.path].map(|path| relative(path, &root));
            let mut reads = vec![json!(first.is_decrypted), json!(paths), contents(&first.path)];
            reads.extend([&first.path, &folder, leases.folder()].map(|path| json!(mode(path))));
            let shared = first.path.clone();
            drop(first);
            reads.extend([json!(shared.exists()), json!(shared.exists())]);
            drop(second);
            reads.extend([json!(shared.exists()), json!(folder.exists())]);
            let last = other.path.clone();
            drop(other);
            reads.extend([json!(last.exists()), json!(leases.paths())]);
            reads
        }
        "content_lease_drop" => {
            let path = files.store("resource", &payload(1000, 7));
            let leases = files.leases(Duration::ZERO);
            let lease = leases.lease(&own, &path, "a.bin").expect("lease");
            let copy = lease.path.clone();
            let existed = copy.exists();
            drop(lease);
            vec![json!(existed), json!(copy), json!(copy.exists())]
        }
        "content_plain_lease_sanitize" => {
            let plain = put(root.join("plain.mp4"), &[9, 8, 7]);
            let leases = files.leases(Duration::ZERO);
            let lease = leases.lease(&own, &plain, "../../escape/../video.mp4").expect("lease");
            let info = fs::symlink_metadata(&lease.path).expect("file");
            let initial = contents(&lease.path);
            put(plain.clone(), &[1]);
            let hidden = leases.lease(&own, &plain, ".hidden").expect("lease");
            let empty = leases.lease(&own, &plain, "  ").expect("lease");
            let paths = [&lease.path, leases.folder(), &hidden.path, &empty.path].map(|path| relative(path, &root));
            vec![
                json!(lease.is_decrypted),
                json!(0),
                json!(info.mode() & 0o170_000),
                json!(info.nlink()),
                json!(mode(&lease.path)),
                initial,
                contents(&lease.path),
                json!(paths),
                json!(plain.exists()),
                json!(leases.lease(&own, &root, "dir").ok().map(|lease| lease.path.clone())),
            ]
        }
        "content_lease_grace" => {
            let path = files.store("resource", &payload(2000, 7));
            let grace = Duration::from_millis(300);
            let leases = files.leases(grace);
            let first = leases.lease(&own, &path, "a.jpg").expect("lease");
            let copy = first.path.clone();
            let mut reads = vec![json!(copy)];
            let released = Instant::now();
            drop(first);
            let is_kept = copy.exists();
            assert!(leases.remove_unused(released).is_some());
            let again = leases.lease(&own, &path, "a.jpg").expect("lease");
            reads.extend([json!(again.path), json!(is_kept)]);
            assert!(leases.remove_unused(released + 2 * grace).is_none());
            reads.push(json!(copy.exists()));
            drop(again);
            let next = leases.remove_unused(Instant::now()).expect("an unused lease");
            reads.push(json!(copy.exists()));
            assert!(leases.remove_unused(next).is_none());
            reads.push(json!(copy.exists()));
            reads
        }
        "content_lease_purge" => {
            let data = payload(3000, 7);
            let (path, second) = (files.store("resource", &data), files.store("second", &data[..100]));
            let leases = files.leases(Duration::from_secs(60));
            let held = leases.lease(&own, &path, "held.jpg").expect("lease");
            let retained = leases.lease(&own, &second, "retained.jpg").expect("lease");
            let by_source = leases.lease(&own, &second, "by-source.jpg").expect("lease");
            leases.purge(&[&path]);
            let mut reads = vec![json!(held.path.exists()), json!(by_source.path.exists())];
            leases.purge_all();
            reads.extend([&retained.path, &by_source.path, leases.folder()].map(|path| json!(path.exists())));
            reads.push(json!(leases.paths().len()));
            reads.push(contents(&leases.lease(&own, &path, "fresh.jpg").expect("lease").path));
            reads
        }
        "content_abandoned_dirs" => {
            let leases = files.leases(Duration::ZERO);
            let parent = std::os::unix::process::parent_id();
            let started = process_start(parent as i32).unwrap_or(0);
            let names = [
                format!("{parent}-{started}"),
                format!("{parent}-{}", started + 1),
                "999999-1".to_owned(),
                "garbage".to_owned(),
            ];
            let [live, reused, dead, garbage] = names.map(|name| root.join("leases").join(name));
            let folders = [&live, leases.folder(), &reused, &dead, &garbage];
            for folder in folders {
                fs::create_dir_all(folder).expect("folder");
                put(folder.join("copy"), &[1]);
            }
            let removed = json!(leases.remove_abandoned());
            std::iter::once(removed).chain(folders.map(|folder| json!(folder.exists()))).collect()
        }
        "content_outside_box" => {
            let data = payload(3000, 7);
            let elsewhere = new_folder(&root, "elsewhere");
            let (copied, plain) = (elsewhere.join("copied"), put(elsewhere.join("plain"), &data));
            fs::copy(files.store("resource", &data), &copied).expect("file");
            let other = files.folders.encryption(&copied);
            let lease = files.leases(Duration::ZERO).lease(&other, &copied, "x").ok();
            vec![
                read(&other, &copied),
                json!(other.open(&copied).ok().map(|reader| reader.size())),
                json!(other.is_protected(&copied)),
                copy_error(&other, &copied, &elsewhere.join("out")),
                json!(lease.map(|lease| lease.path.clone())),
                read(&other, &plain),
                json!(other.is_protected(&plain)),
            ]
        }
        "content_append_writer" => {
            let folder = new_folder(&root, "frames");
            files.folders.add(&folder, &own);
            let path = put(folder.join("animation-data"), &[]);
            let [first, second, third] = [(3000, 11), (17, 12), (70_000, 13)].map(|(count, seed)| payload(count, seed));
            let mut writer = AppendWriter::open(&files.folders.encryption(&path), &path).expect("file");
            let mut offsets = vec![writer.append(&first).ok(), writer.append(&second).ok()];
            let mut again = AppendWriter::open(&files.folders.encryption(&path), &path).expect("file");
            offsets.push(again.append(&third).ok());
            let mut reads = vec![json!(writer.is_encrypted()), json!(again.is_encrypted()), json!(offsets)];
            let reader = own.open(&path).expect("file");
            reads.extend([contents(&path), json!(reader.size())]);
            reads.extend(
                [(3000, 17), (3017, 70_000), (0, 3000)].map(|(from, count)| optional(reader.read(from, count))),
            );
            let plain = root.join("plain-data");
            let mut writer = AppendWriter::open(&files.folders.encryption(&plain), &plain).expect("file");
            reads.extend([json!(writer.is_encrypted()), json!(writer.append(&first).ok()), contents(&plain)]);
            let copied = new_folder(&root, "keyless-frames").join("animation-data");
            fs::copy(&path, &copied).expect("file");
            let writer = AppendWriter::open(&files.folders.encryption(&copied), &copied).ok();
            reads.push(json!(writer.map(|writer| writer.is_encrypted())));
            reads
        }
        "content_protected_dirs" => {
            let folder = new_folder(&root, "Wallpapers");
            let (legacy, fresh) = (payload(20_000, 7), payload(5000, 3));
            let old = put(folder.join("legacy.png"), &legacy);
            put(folder.join(".hidden"), &[1]);
            let outside = root.join("outside.png");
            let other = files.folders.encryption(&outside);
            let mut reads = vec![json!(other.write(&legacy, &outside).is_ok()), files.header(&outside)];
            files.folders.add(&folder, &own);
            let own = files.folders.encryption(&old);
            let new = folder.join("fresh.png");
            reads.extend([json!(own.write(&fresh, &new).is_ok()), files.header(&new), read(&own, &new)]);
            reads.extend([files.header(&old), read(&own, &old), json!(own.encrypt_plain_files(&folder))]);
            reads.extend([files.header(&old), read(&own, &old), contents(&folder.join(".hidden"))]);
            reads.extend([json!(own.encrypt_plain_files(&folder)), json!(names(&folder))]);
            let keyless = new_folder(&root, "keyless");
            let unused = Arc::new(MediaEncryption::default());
            files.folders.add(&keyless, &unused);
            let path = keyless.join("a.png");
            let plain = files.folders.encryption(&path);
            reads.extend([json!(plain.write(&fresh, &path).is_ok()), files.header(&path)]);
            reads.extend([
                json!(plain.encrypt_plain_files(&keyless)),
                json!(remove_unreadable_files(&plain, &keyless)),
                json!(path.exists()),
            ]);
            reads.extend([read(&other, &outside), read(&plain, &path)]);
            reads
        }
        name => unsupported(name),
    }
}

pub fn lease_race(directory: &str, op: &[Value]) -> Vec<Value> {
    let root = new_folder(Path::new(directory), "leasenext");
    let (source, data) = (root.join("source.bin"), bytes(&op[1]));
    let mode = op.get(2).map_or("", text);
    if mode == "drop-owner" {
        put(source.clone(), &data);
        let leases = PlaintextLeases::new(&root.join("leases"), Duration::from_millis(100));
        let plain = MediaEncryption::default();
        let lease = |name| leases.lease(&plain, &source, name).expect("lease");
        let (first, second) = (lease("first.bin"), lease("second.bin"));
        let paths = [&first, &second].map(|lease| lease.path.clone());
        drop(first);
        drop(leases);
        sleep(Duration::from_millis(350));
        let retained = contents(&second.path);
        drop(second);
        let parts = paths
            .each_ref()
            .map(|path| json!(path.strip_prefix(&root).unwrap().iter().map(|part| part.to_str()).collect::<Vec<_>>()));
        return vec![json!(true), json!(parts), contents(&paths[0]), retained, contents(&paths[1]), contents(&source)];
    }
    if mode != "purge" && mode != "compete" {
        unsupported("an immutable folder");
    }
    encryption(31, [11; 32], true).write(&data, &source).expect("file");
    let leases = Arc::new(PlaintextLeases::new(&root.join("leases"), Duration::ZERO));
    let own: Arc<OnceLock<Arc<MediaEncryption>>> = Arc::default();
    let winner: Arc<Mutex<Option<Lease>>> = Arc::default();
    let entered = Arc::new(OnceLock::new());
    let provider = {
        let (own, winner, entered) = (own.clone(), winner.clone(), entered.clone());
        let (leases, source, is_purge) = (leases.clone(), source.clone(), mode == "purge");
        move || {
            if entered.set(()).is_ok() {
                if is_purge {
                    leases.purge_all();
                } else {
                    let lease = leases.lease(own.get().expect("encryption"), &source, "race.bin").expect("lease");
                    *winner.lock().unwrap() = Some(lease);
                }
            }
            Some(MediaKey { id: 31, key: [11; 32] })
        }
    };
    let own = own.get_or_init(|| Arc::new(MediaEncryption::new(provider, true)));
    let outer = leases.lease(own, &source, "race.bin").ok();
    let counts = || json!([leases.paths().len(), names(leases.folder()).len()]);
    let mut reads = vec![json!(entered.get().is_some()), json!(outer.is_some()), counts()];
    if let Some(winner) = winner.lock().unwrap().take() {
        let outer = outer.expect("lease");
        reads.extend([json!(outer.path == winner.path), json!(outer.is_decrypted)]);
        drop(outer);
        reads.extend([counts(), contents(&winner.path)]);
        drop(winner);
        reads.push(counts());
    }
    let retry = leases.lease(own, &source, "after.bin").expect("lease");
    reads.push(contents(&retry.path));
    drop(retry);
    reads.push(counts());
    reads
}

pub fn cursor(directory: &str, op: &[Value]) -> Vec<Value> {
    let folder = new_folder(Path::new(directory), "gap-docs");
    let (path, data) = (folder.join("frames"), bytes(&op[3]));
    let own = encryption(92, [18; 32], op[2] == true);
    let mut reads = vec![json!(own.open(&path).is_err()), json!(AppendWriter::open(&own, &folder).is_err())];
    for part in [&data[..], &[0xff]] {
        let mut writer = AppendWriter::open(&own, &path).expect("file");
        reads.push(json!([writer.is_encrypted(), writer.append(part).ok()]));
    }
    let reader = own.open(&path).expect("file");
    reads.push(json!(reader.size()));
    let mut cursor = MediaCursor::new(reader);
    for action in list(&op[4]) {
        let action: Vec<_> = list(action).iter().map(long).collect();
        if action.len() == 2 {
            cursor.seek(SeekFrom::Start(action[0].max(0) as u64)).expect("a position");
        }
        let mut buffer = vec![0; action[action.len() - 1].clamp(0, 256) as usize];
        let count = cursor.read(&mut buffer).expect("bytes");
        reads.push(json!([count, hex(&buffer[..count]), cursor.stream_position().expect("a position")]));
    }
    let missing = folder.join("absent/target");
    reads.push(json!(own.write(&data, &missing).is_ok()));
    reads.push(json!(own.export(&path, &folder).is_ok()));
    reads.push(json!(copy_code(&own, &path, &missing)));
    reads
}

pub fn failed_export(directory: &str, op: &[Value]) -> Vec<Value> {
    let root = new_folder(Path::new(directory), "medialast");
    let (path, destination, data) = (root.join("source"), root.join("dest"), bytes(&op[2]));
    let own = encryption(77, [9; 32], true);
    let mut reads = vec![json!(own.write(&data, &path).is_ok())];
    let (reader, mut writer) = (own.open(&path).expect("file"), AppendWriter::open(&own, &path).expect("file"));
    put(destination.clone(), &[42]);
    put(path, &[]);
    reads.push(json!(writer.append(&data).is_err()));
    reads.push(json!(reader.read(1, 2).is_none()));
    reads.extend([json!(reader.export(&destination).is_ok()), contents(&destination)]);
    reads.push(json!(names(&root).iter().filter(|name| name.ends_with(".tgexport")).count()));
    reads
}

pub fn recreated_leases(directory: &str) -> Vec<Value> {
    let root = new_folder(Path::new(directory), "protected");
    let (source, plain) = (put(root.join("source"), &[0, 0x11, 0x22]), MediaEncryption::default());
    let leases = PlaintextLeases::new(&root.join("leases"), Duration::from_secs(30));
    let lease = leases.lease(&plain, &source, &format!("{}.mp4", "x".repeat(220))).expect("lease");
    let abandoned = new_folder(&root, "leases/fixture-abandoned");
    put(abandoned.join("leftover"), &[1]);
    let removed = json!(leases.remove_abandoned());
    let name = json!(lease.path.file_name().and_then(|name| name.to_str()));
    let is_kept = abandoned.exists();
    let before = json!([name, lease.is_decrypted, contents(&lease.path), is_kept, leases.paths().len()]);
    leases.purge_all();
    let after = json!([lease.path.exists(), leases.folder().exists(), leases.paths().len()]);
    let recreated = leases.lease(&plain, &source, "restored.mp4").expect("lease");
    vec![removed, before, after, contents(&recreated.path)]
}

pub fn temporary_copy(directory: &str, op: &[Value]) -> Vec<Value> {
    let root = new_folder(Path::new(directory), "media-audit");
    let source = put(root.join("source"), &bytes(&op[2]));
    let leases = PlaintextLeases::new(&root.join("leases"), Duration::ZERO);
    let lease = leases.lease(&MediaEncryption::default(), &source, "lease.bin").expect("lease");
    let parent = Path::new(directory).parent().expect("folder");
    vec![contents(&lease.path), json!([relative(&source, parent), relative(&lease.path, parent)])]
}

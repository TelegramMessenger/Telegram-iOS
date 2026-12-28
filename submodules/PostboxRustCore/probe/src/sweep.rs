use std::cell::Cell;
use std::collections::{BTreeSet, HashMap};
use std::fs::{self, Permissions};
use std::os::unix::fs::{symlink, MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::mpsc::{channel, Receiver, RecvTimeoutError};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, UNIX_EPOCH};

use postbox_core::media_access::MediaAccess;
use postbox_core::media_cipher::{MarkerKind, MediaEncryption, MediaKey};
use postbox_core::media_content::{AppendWriter, ProtectedFolders};
use postbox_core::media_leases::PlaintextLeases;
use postbox_core::media_sweep::{
    remove_scratch_files, remove_unreadable_files, sweep, Moment, SweepOptions, UNREADABLE_MARKER,
};
use postbox_core::purge_journal::PurgeJournal;
use postbox_core::temp_box::TempBox;
use postbox_sqlite::system::process_start;
use serde_json::{json, Value};

use crate::content::{encryption, new_folder, put, read};
use crate::files::set_time;
use crate::media::contents;
use crate::{bytes, list, long, text, unsupported};

pub const CUTOFF: i64 = 1_000_000_000;
const SCAN_TIME: i64 = 4_000_000_000;
const PATIENCE: Duration = Duration::from_secs(3);

pub fn seed(root: &Path, item: &[Value]) {
    let path = root.join(text(&item[0]));
    fs::create_dir_all(path.parent().expect("folder")).expect("folder");
    if item[1].is_null() {
        fs::create_dir_all(path).expect("folder");
        return;
    }
    let path = put(path, &bytes(&item[1]));
    set_time(&path, UNIX_EPOCH + Duration::from_secs((CUTOFF + long(&item[2])) as u64));
}

fn set_mode(path: &Path, mode: u32) {
    fs::set_permissions(path, Permissions::from_mode(mode)).expect("permissions");
}

fn scan_time(seconds: i64) -> Moment {
    Moment { wall: seconds * 1_000_000_000, monotonic: 0 }
}

fn failed_lookup(encryption: &MediaEncryption, root: &Path) -> Vec<Value> {
    let is_started = Cell::new(false);
    let clock = || {
        set_mode(root, if is_started.replace(true) { 0o700 } else { 0o600 });
        scan_time(SCAN_TIME)
    };
    let removed =
        sweep(encryption, root, &SweepOptions { trusts_change_times: true, rescans_all: false, clock: &clock });
    vec![json!(removed), json!(is_started.get()), json!([])]
}

fn scan(directory: &str, actions: &[Value]) -> Vec<Value> {
    let root = new_folder(Path::new(directory), "scan");
    let marker = root.join(UNREADABLE_MARKER);
    let (mut own, mut blocked) = (Arc::new(MediaEncryption::default()), PathBuf::new());
    let mut reads = Vec::new();
    for action in actions {
        let action = list(action);
        let path = || root.join(text(&action[1]));
        let watermark = || {
            let bytes = fs::read(&marker).ok()?;
            own.cipher()?.read_marker(MarkerKind::Unreadable, &bytes)
        };
        reads.push(match text(&action[0]) {
            "key" => {
                let id = long(&action[1]) as u32;
                own = encryption(id, [id as u8; 32], true);
                continue;
            }
            "plain" => {
                seed(&root, &action[1..]);
                continue;
            }
            "publish" => {
                fs::rename(path(), root.join(text(&action[2]))).expect("a new name");
                continue;
            }
            "damage-marker" => {
                let mut bytes = fs::read(&marker).expect("marker");
                bytes[20] ^= 1;
                put(marker.clone(), &bytes);
                continue;
            }
            "block-open" => {
                blocked = path();
                set_mode(&blocked, 0);
                continue;
            }
            "unblock" => {
                set_mode(&blocked, 0o600);
                continue;
            }
            "scan-fault" if action[1] == "lookup" => {
                reads.extend(failed_lookup(&own, &root));
                continue;
            }
            "write" => json!(own.write(&bytes(&action[2]), &path()).is_ok()),
            "read" => read(&own, &path()),
            "exists" => json!(path().exists()),
            "marker" => json!(watermark()),
            "marker-present" => json!(marker.exists()),
            "marker-at-change" => json!(watermark() == Some(path().symlink_metadata().expect("file").ctime())),
            "temporary-count" => {
                let names = crate::content::names(&root);
                json!(names.iter().filter(|name| name.ends_with(".mbtmp")).count())
            }
            "scan" => {
                let clock = || scan_time(long(&action[1]));
                let (trusts_change_times, rescans_all) = (action[2] == true, action[3] == true);
                json!(sweep(&own, &root, &SweepOptions { trusts_change_times, rescans_all, clock: &clock }))
            }
            name => unsupported(&format!("purge scan {name}")),
        });
    }
    reads
}

fn journal(directory: &str, actions: &[Value]) -> Vec<Value> {
    let root = new_folder(Path::new(directory), "journal");
    let path = root.join("pending");
    let journal = PurgeJournal::new(&root);
    let mut owner = None;
    let mut reads = Vec::new();
    for action in actions {
        let action = list(action);
        let names = || list(&action[1]).iter().map(|name| text(name).to_owned()).collect::<BTreeSet<_>>();
        match text(&action[0]) {
            "fixture" => drop(put(path.clone(), &bytes(&action[1]))),
            "add" => owner.get_or_insert_with(|| PurgeJournal::new(&root)).add(&names()),
            "close" => owner = None,
            "abandoned" => reads.push(json!(journal.abandoned())),
            "remove" => journal.remove(&names(), action[2] == true, |_| true),
            "exists" => reads.push(json!(path.exists())),
            name => unsupported(&format!("purge journal {name}")),
        }
    }
    reads
}

fn scratch(directory: &str, actions: &[Value]) -> Vec<Value> {
    let root = new_folder(Path::new(directory), "scratch");
    let mut reads = Vec::new();
    for action in actions {
        let action = list(action);
        match text(&action[0]) {
            "seed" => list(&action[1]).iter().for_each(|item| seed(&root, list(item))),
            "scratch" => reads.push(json!(remove_scratch_files(&root, CUTOFF))),
            "exist" => {
                let names = list(&action[1]).iter().filter(|name| root.join(text(name)).exists());
                reads.push(names.cloned().collect());
            }
            name => unsupported(&format!("purge scratch {name}")),
        }
    }
    reads
}

pub fn run(directory: &str, op: &[Value]) -> Vec<Value> {
    match text(&op[1]) {
        "scan" => scan(directory, &op[2..]),
        "journal" => journal(directory, &op[2..]),
        "scratch" => scratch(directory, &op[2..]),
        name => unsupported(&format!("purge {name}")),
    }
}

pub fn dropped_key(directory: &str, op: &[Value]) -> Vec<Value> {
    let root = new_folder(Path::new(directory), "medialast");
    let (path, destination, data) = (root.join("source"), root.join("dest"), bytes(&op[2]));
    let mut folders = ProtectedFolders::default();
    let own = encryption(77, [9; 32], true);
    folders.add(&root, &own);
    let mut reads = vec![json!(folders.encryption(&path).write(&data, &path).is_ok())];
    reads.push(json!(folders.encryption(&destination).encrypt_plain_files(&destination)));
    reads.push(json!(remove_unreadable_files(&folders.encryption(&destination), &destination)));
    drop(own);
    let left = folders.encryption(&path);
    let leases = PlaintextLeases::new(&root.join("leases"), Duration::from_secs(30));
    reads.push(json!(read(&left, &path).is_null()));
    reads.push(json!(AppendWriter::open(&left, &path).is_err()));
    reads.push(json!(leases.lease(&left, &path, "file").is_err()));
    reads
}

pub fn recovery(directory: &str) -> Vec<Value> {
    let root = new_folder(Path::new(directory), "protected");
    let (old, current) = (root.join("old"), root.join("current"));
    let (export, copy) = (root.join("exported"), root.join("copied-folder"));
    let (retired, own) = (encryption(11, [31; 32], true), encryption(12, [32; 32], true));
    let locked = MediaEncryption::new(|| None::<MediaKey>, true);
    let mut reads = vec![json!(retired.write(&[1, 2, 3], &old).is_ok())];
    reads.push(json!(own.write(&[255, 255, 0, 17], &current).is_ok()));
    let plain = put(root.join("plain"), &[0, 1, 2, 3, 4, 5, 6, 7, 8]);
    symlink(&plain, root.join("plain-link")).expect("link");
    reads.push(json!([locked.is_protected(&old), locked.is_protected(&current), old.exists()]));
    reads.extend([read(&locked, &current), json!(remove_unreadable_files(&locked, &root)), json!(old.exists())]);
    reads.extend([(); 2].map(|()| json!(remove_unreadable_files(&own, &root))));
    reads.extend([json!(old.exists()), read(&own, &current), read(&own, &root.join("plain-link"))]);
    reads.extend([json!(own.export(&current, &export).is_ok()), contents(&export)]);
    reads.push(json!(own.export(&current, &root.join("missing/file")).is_ok()));
    let folder = new_folder(&root, "source-folder");
    put(folder.join("item"), &[0xdd, 0xee]);
    own.copy(&folder, &copy).expect("a copy of the folder");
    reads.push(contents(&copy.join("item")));
    reads.push(json!(own.copy(&old, &root.join("missing-copy")).err().map(|_| 260)));
    reads
}

fn blocked(operation: impl FnOnce(&dyn Fn()) + Send, waiter: impl FnOnce() + Send) -> Value {
    let ((entered, has_entered), (release, is_released)) = (channel(), channel::<()>());
    let (done, is_done) = channel();
    let is_received = |receiver: &Receiver<()>, time| match receiver.recv_timeout(time) {
        Ok(()) => true,
        Err(RecvTimeoutError::Timeout) => false,
        Err(RecvTimeoutError::Disconnected) => panic!("a thread stopped early"),
    };
    thread::scope(|scope| {
        scope.spawn(move || {
            operation(&|| {
                entered.send(()).expect("receiver");
                let _ = is_released.recv_timeout(PATIENCE);
            });
        });
        assert!(is_received(&has_entered, PATIENCE), "the operation starts");
        scope.spawn(move || {
            waiter();
            done.send(()).expect("receiver");
        });
        let is_early = is_received(&is_done, Duration::from_millis(40));
        release.send(()).expect("receiver");
        json!([is_early, (!is_early).then(|| is_received(&is_done, PATIENCE))])
    })
}

pub fn access() -> Vec<Value> {
    let (access, id) = (MediaAccess::default(), "resource");
    let mut reads = vec![json!([access.track(id), access.track(id)])];
    let ticket = access.ticket(id).expect("ticket");
    reads.push(json!(access.is_valid(&ticket)));
    let generations = Mutex::new(HashMap::new());
    let paths = Mutex::new(BTreeSet::new());
    reads.push(blocked(
        |hold| {
            access.write(&ticket, &[Path::new("partial"), Path::new("complete")], hold);
        },
        || {
            let current = access.invalidate(&BTreeSet::from([id.to_owned()]));
            access.wait_for_writers(&current);
            *generations.lock().expect("generations") = current;
        },
    ));
    reads.push(json!(access.is_valid(&ticket)));
    let generation = generations.lock().expect("generations")[id];
    reads.push(blocked(
        |hold| {
            access.purge(id, generation, |recorded| {
                *paths.lock().expect("paths") = recorded;
                hold();
            });
        },
        || access.resume(id),
    ));
    let ticket = access.ticket(id).expect("ticket");
    reads.extend([json!(*paths.lock().expect("paths")), json!(access.is_valid(&ticket))]);
    reads.push(json!(MediaAccess::default().write(&ticket, &[], || ()).is_some()));
    reads
}

pub fn launches(directory: &str) -> Vec<Value> {
    let root = new_folder(Path::new(directory), "file-audit");
    let folder = root.join("journal");
    let journal = PurgeJournal::new(&folder);
    journal.add(&BTreeSet::new());
    let is_created = folder.exists();
    let parent = std::os::unix::process::parent_id();
    let started = process_start(parent as i32).expect("the parent process");
    let row = json!(["parent-resource", parent, started, "parent-fixture"]).to_string();
    let pending = put(new_folder(&root, "journal").join("pending"), row.as_bytes());
    let abandoned = journal.abandoned();
    let prior = new_folder(&root, "temp/audit/temp-1");
    let mut temp = TempBox::new(&root, "audit", 2);
    temp.remove_previous_launches();
    let current = temp.folder().expect("folder");
    let path = current.path.clone();
    temp.dispose(current);
    vec![json!(is_created), json!(abandoned), json!(pending.exists()), json!(prior.exists()), json!(path.exists())]
}

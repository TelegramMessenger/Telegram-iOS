use std::fs::{self, File};
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::sleep;
use std::time::Duration;

use postbox_core::files::FileInfo;
use postbox_core::media_contents::MediaContents;
use postbox_core::media_leases::{MediaLease, MediaLeases};
use postbox_core::metadata::MediaEncryptionKey;
use postbox_sqlite::process::start_time;
use serde_json::{json, Value};

use crate::media_box::Media as BoxMedia;
use crate::media_contents::{names, optional, raw, stored, Media};
use crate::media_files::payload;
use crate::system::{mode, OtherProcess};
use crate::{bytes, hex, text, unsupported};

const MINUTE: Duration = Duration::from_secs(60);

fn leases(root: &str, grace: Duration) -> MediaLeases {
    MediaLeases::new(format!("{root}/leases"), grace)
}

const REGULAR_FILE: u32 = 0o100_000;

fn exists(path: &str) -> bool {
    Path::new(path).exists()
}

fn relative<'a>(path: &'a str, folder: &str) -> &'a str {
    path.strip_prefix(folder).and_then(|path| path.strip_prefix('/')).unwrap_or(path)
}

pub fn named(directory: &str, media: &Media, path: &str, name: &str) -> Vec<Value> {
    let leases = MediaLeases::new(format!("{directory}/probe-leases"), Duration::ZERO);
    let lease = |name| leases.lease(&media.contents, path, name).expect("lease");
    let (first, second, other) = (lease(name), lease(name), lease("separate.bin"));
    let paths = [&first, &second, &other].map(|lease| relative(lease.path(), directory).to_owned());
    let shared = second.path().to_owned();
    let mut output = vec![json!([paths, first.is_decrypted(), raw(&shared)])];
    drop(first);
    output.push(json!(exists(&shared)));
    drop(second);
    output.push(json!(exists(&shared)));
    leases.purge(&[path]);
    output.push(json!(exists(other.path())));
    output.push(json!(leases.active_paths().len()));
    output
}

fn private_copies(root: &str) -> Vec<Value> {
    let (media, path) = stored(root, payload(40_000, 7));
    let leases = leases(root, Duration::ZERO);
    let lease = |name| leases.lease(&media.contents, &path, name).expect("lease");
    let (first, second) = (lease("photo.jpg"), lease("photo.jpg"));
    let shared = first.path().to_owned();
    let folder = Path::new(&shared).parent().expect("folder").to_owned();
    let mut output = vec![json!(first.is_decrypted())];
    let observed = [raw(&shared), json!(mode(&shared)), json!(mode(&folder)), json!(mode(leases.process_folder()))];
    let other = lease("other.png");
    let paths = [first.path(), second.path(), leases.process_folder(), other.path()].map(|path| relative(path, root));
    output.push(json!(paths));
    output.extend(observed);
    drop(first);
    output.extend([json!(exists(&shared)), json!(exists(&shared))]);
    drop(second);
    output.extend([json!(exists(&shared)), json!(folder.exists())]);
    let other_path = other.path().to_owned();
    drop(other);
    output.extend([json!(exists(&other_path)), json!(leases.active_paths())]);
    output
}

fn dropped(root: &str) -> Vec<Value> {
    let (media, path) = stored(root, payload(1000, 7));
    let leases = leases(root, Duration::ZERO);
    let lease = leases.lease(&media.contents, &path, "a.bin").expect("lease");
    let copy = lease.path().to_owned();
    let existed = exists(&copy);
    drop(lease);
    vec![json!(existed), json!(copy), json!(exists(&copy))]
}

fn plain_copies(root: &str) -> Vec<Value> {
    let contents = MediaContents::default();
    let plain = format!("{root}/plain.mp4");
    fs::write(&plain, [9, 8, 7]).expect("file");
    let leases = leases(root, Duration::ZERO);
    let lease = |name| leases.lease(&contents, &plain, name).expect("lease");
    let copy = lease("../../escape/../video.mp4");
    let info = FileInfo::at(copy.path());
    let kind = info.as_ref().map_or(0, |file| if file.is_file { REGULAR_FILE } else { 0 });
    let links = info.as_ref().map_or(0, |file| file.links);
    let initial = raw(copy.path());
    fs::write(&plain, [1]).expect("file");
    let isolated = raw(copy.path());
    let (hidden, blank) = (lease(".hidden"), lease("  "));
    let paths = [copy.path(), leases.process_folder(), hidden.path(), blank.path()].map(|path| relative(path, root));
    let mut output = vec![
        json!(copy.is_decrypted()),
        json!(info.map_or(-1, |_| 0)),
        json!(kind),
        json!(links),
        json!(mode(copy.path())),
        initial,
        isolated,
        json!(paths),
    ];
    drop([copy, hidden, blank]);
    output.push(json!(exists(&plain)));
    output.push(json!(leases.lease(&contents, root, "dir").map(|lease| lease.path().to_owned())));
    output
}

fn grace(root: &str) -> Vec<Value> {
    let (media, path) = stored(root, payload(2000, 7));
    let leases = leases(root, Duration::from_millis(300));
    let lease = || leases.lease(&media.contents, &path, "a.jpg").expect("lease");
    let first = lease();
    let copy = first.path().to_owned();
    drop(first);
    let on_release = exists(&copy);
    let again = lease();
    let reused = again.path().to_owned();
    sleep(Duration::from_millis(500));
    let while_reused = exists(&copy);
    drop(again);
    let on_second_release = exists(&copy);
    sleep(Duration::from_millis(500));
    vec![
        json!(copy),
        json!(reused),
        json!(on_release),
        json!(while_reused),
        json!(on_second_release),
        json!(exists(&copy)),
    ]
}

fn purged(root: &str) -> Vec<Value> {
    let data = payload(3000, 7);
    let (media, path) = stored(root, data.clone());
    let second = format!("{root}/box/second");
    media.contents.write(data[..100].to_vec(), &second).expect("file");
    let leases = leases(root, MINUTE);
    let lease = |path, name| leases.lease(&media.contents, path, name).expect("lease");
    let (held, kept, by_source) =
        (lease(&path, "held.jpg"), lease(&second, "retained.jpg"), lease(&second, "by-source.jpg"));
    let kept_path = kept.path().to_owned();
    leases.keep(kept, MINUTE);
    leases.purge(&[&path]);
    let mut output = vec![json!(exists(held.path())), json!(exists(by_source.path()))];
    leases.purge_all();
    output.extend([&kept_path, by_source.path(), leases.process_folder()].map(|path| json!(exists(path))));
    output.push(json!(leases.active_paths().len()));
    output.push(raw(lease(&path, "fresh.jpg").path()));
    output
}

fn kept(root: &str) -> Vec<Value> {
    let (media, path) = stored(root, payload(500, 7));
    let leases = leases(root, Duration::ZERO);
    let lease = leases.lease(&media.contents, &path, "t.jpg").expect("lease");
    let copy = lease.path().to_owned();
    leases.keep(lease, Duration::from_millis(300));
    let kept = exists(&copy);
    sleep(Duration::from_millis(600));
    vec![json!(kept), json!(exists(&copy))]
}

fn abandoned(root: &str) -> Vec<Value> {
    let leases = leases(root, MINUTE);
    let process = OtherProcess::start();
    let running = process.id();
    let start = start_time(running).expect("running process");
    let folder = |name: &str| format!("{root}/leases/{name}");
    let live = folder(&format!("{running}-{start}"));
    let reused = folder(&format!("{running}-{}", start + 1));
    let folders = [live, leases.process_folder().to_owned(), reused, folder("999999-1"), folder("garbage")];
    for folder in &folders {
        fs::create_dir_all(folder).expect("folder");
        File::create(format!("{folder}/copy")).expect("file");
    }
    let mut output = vec![json!(leases.remove_abandoned())];
    output.extend(folders.map(|folder| json!(exists(&folder))));
    output
}

fn locked_away(root: &str, media: &Media, path: &str) -> [Value; 5] {
    let copy = format!("{root}/copied");
    fs::copy(path, &copy).expect("file");
    let lease = leases(root, MINUTE).lease(&media.contents, &copy, "x").map(|lease| lease.path().to_owned());
    [
        optional(media.contents.read(&copy)),
        media.info(&copy)[0].clone(),
        json!(media.contents.is_protected(&copy)),
        json!(media.copy(&copy, &format!("{root}/out")).map(|code| json!(["NSCocoaErrorDomain", code]))),
        json!(lease),
    ]
}

fn without_key(root: &str) -> Vec<Value> {
    let (media, path) = stored(root, payload(5000, 7));
    let [read, _, is_protected, copied, lease] = locked_away(root, &media, &path);
    vec![read, is_protected, copied, lease]
}

fn outside(root: &str) -> Vec<Value> {
    let data = payload(3000, 7);
    let (media, path) = stored(root, data.clone());
    let plain = format!("{root}/plain");
    fs::write(&plain, data).expect("file");
    let mut output = locked_away(root, &media, &path).to_vec();
    output.push(optional(media.contents.read(&plain)));
    output.push(json!(media.contents.is_protected(&plain)));
    output
}

pub fn checks(name: &str) -> Option<fn(&str) -> Vec<Value>> {
    match name {
        "content_keyless_refuses" => Some(without_key),
        "content_outside_box" => Some(outside),
        "content_leases_private" => Some(private_copies),
        "content_lease_drop" => Some(dropped),
        "content_plain_lease_sanitize" => Some(plain_copies),
        "content_lease_grace" => Some(grace),
        "content_lease_purge" => Some(purged),
        "content_lease_retain" => Some(kept),
        "content_abandoned_dirs" => Some(abandoned),
        _ => None,
    }
}

pub fn recovery(root: &str) -> Vec<Value> {
    let contents = MediaContents::default();
    let source = format!("{root}/source");
    fs::write(&source, [0, 0x11, 0x22]).expect("file");
    let leases = leases(root, MINUTE);
    let name = format!("{}.mp4", "x".repeat(220));
    let lease = leases.lease(&contents, &source, &name).expect("lease");
    let (path, is_decrypted) = (lease.path().to_owned(), lease.is_decrypted());
    leases.keep(lease, MINUTE);
    let abandoned = format!("{root}/leases/fixture-abandoned");
    fs::create_dir(&abandoned).expect("folder");
    fs::write(format!("{abandoned}/leftover"), [1]).expect("file");
    let removed = leases.remove_abandoned();
    let file_name = Path::new(&path).file_name().and_then(|name| name.to_str());
    let before = json!([file_name, is_decrypted, raw(&path), exists(&abandoned), leases.active_paths().len()]);
    leases.purge_all();
    let after = json!([exists(&path), exists(leases.process_folder()), leases.active_paths().len()]);
    let available = leases.lease(&contents, &source, "restored.mp4").map(|lease| raw(lease.path()));
    vec![json!(removed), before, after, json!(available)]
}

pub fn interleaved(root: &str, op: &[Value]) -> Vec<Value> {
    let data = bytes(&op[1]);
    match op.get(2).map(text) {
        Some("drop-owner") => dropped_owner(root, &data),
        Some("purge") => during_a_copy(root, data, true),
        Some("compete") => during_a_copy(root, data, false),
        _ => unsupported("a folder that can't be changed"),
    }
}

fn dropped_owner(root: &str, data: &[u8]) -> Vec<Value> {
    let contents = MediaContents::default();
    let source = format!("{root}/source.bin");
    fs::write(&source, data).expect("file");
    let owner = Arc::new(leases(root, Duration::from_millis(100)));
    let observer = Arc::downgrade(&owner);
    let lease = |name| owner.lease(&contents, &source, name).expect("lease");
    let (first, second) = (lease("first.bin"), lease("second.bin"));
    let paths = [&first, &second].map(|lease| lease.path().to_owned());
    drop(first);
    owner.keep(second, Duration::from_millis(100));
    drop(owner);
    sleep(Duration::from_millis(350));
    let parts = paths.each_ref().map(|path| relative(path, root).split('/').collect::<Vec<_>>());
    vec![
        json!(observer.upgrade().is_none()),
        json!(parts),
        raw(&paths[0]),
        raw(&paths[1]),
        raw(&paths[1]),
        raw(&source),
    ]
}

fn during_a_copy(root: &str, data: Vec<u8>, purges: bool) -> Vec<Value> {
    let key = MediaEncryptionKey { id: 31, key: [11; 32] };
    let media = Arc::new(Media::new(root, key.clone(), true));
    let source = format!("{root}/source.bin");
    media.contents.write(data, &source).expect("file");
    let leases = Arc::new(leases(root, Duration::ZERO));
    let winner = Arc::new(Mutex::new(None::<MediaLease>));
    let entered = Arc::new(AtomicBool::new(false));
    let meanwhile = {
        let (contents, leases) = (Arc::downgrade(&media), leases.clone());
        let (source, winner, entered) = (source.clone(), winner.clone(), entered.clone());
        move || {
            if entered.swap(true, Ordering::Relaxed) {
                return Some(key.clone());
            }
            if purges {
                leases.purge_all();
            } else {
                *winner.lock().expect("winner") = leases.lease(&contents.upgrade()?.contents, &source, "race.bin");
            }
            Some(key.clone())
        }
    };
    media.encryption.set_key_provider(Some(Arc::new(meanwhile)));
    let outer = leases.lease(&media.contents, &source, "race.bin");
    let counts = || json!([leases.active_paths().len(), names(leases.process_folder()).len()]);
    let mut output = vec![json!(entered.load(Ordering::Relaxed)), json!(outer.is_some()), counts()];
    let winner = winner.lock().expect("winner").take();
    if let Some(winner) = winner {
        output.push(json!(outer.as_ref().is_some_and(|outer| outer.path() == winner.path())));
        output.push(json!(outer.as_ref().map(MediaLease::is_decrypted)));
        drop(outer);
        output.extend([counts(), raw(winner.path())]);
        drop(winner);
        output.push(counts());
    }
    let retry = leases.lease(&media.contents, &source, "after.bin").expect("lease");
    output.push(raw(retry.path()));
    drop(retry);
    output.push(counts());
    output
}

pub fn refused_and_purged(root: &str, op: &[Value]) -> Vec<Value> {
    let media = BoxMedia::reopen(root, false);
    let paths = media.files.paths("audit");
    let store = |name| MediaLeases::new(format!("{root}/{name}"), Duration::from_millis(1));
    let (blocked, leases) = (store("absent/child"), store("private"));
    let lease = |leases: &MediaLeases, name| leases.lease(&media.contents, &paths.complete, name);
    let missing = lease(&leases, "missing").is_none();
    let missing_copy = lease(&leases, "missing").map(|copy| leases.keep(copy, MINUTE)).is_none();
    media.store("audit", bytes(&op[2]));
    let is_blocked = lease(&blocked, "copy").is_none();
    let copy = lease(&leases, "copy").expect("lease");
    let path = copy.path().to_owned();
    leases.purge(&[&paths.partial]);
    let content = raw(&path);
    drop(copy);
    leases.purge(&[&paths.complete]);
    vec![json!(missing), json!(missing_copy), json!(is_blocked), content, json!(exists(&path))]
}

pub fn temporary_copy(root: &str, op: &[Value]) -> Vec<Value> {
    let source = format!("{root}/source");
    fs::write(&source, bytes(&op[2])).expect("file");
    let leases = leases(root, Duration::ZERO);
    let lease = leases.lease(&MediaContents::default(), &source, "lease.bin").expect("lease");
    let copy = lease.path().to_owned();
    leases.keep(lease, MINUTE);
    let folder = Path::new(root).ancestors().nth(2).and_then(Path::to_str).expect("folder");
    vec![
        json!(hex(&fs::read(&copy).expect("file"))),
        json!([source, copy].map(|path| relative(&path, folder).to_owned())),
    ]
}

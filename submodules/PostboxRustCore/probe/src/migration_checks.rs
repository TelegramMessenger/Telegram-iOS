use std::cell::Cell;
use std::fs::{self, Permissions};
use std::os::unix::fs::{symlink, MetadataExt, PermissionsExt};
use std::slice;
use std::sync::mpsc::channel;
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use postbox_core::media_box::Lifetime;
use postbox_core::media_cipher::{Marker, MediaCipher};
use postbox_core::media_files::{
    is_scratch_name, migration_watermark, write_migration_watermark, MIGRATED_MARKER_NAME,
};
use postbox_core::media_migration::{share_device, LinkedNames, Migrated};
use postbox_core::media_volume::{SystemVolume, Volume};
use postbox_core::metadata::MediaEncryptionKey;
use serde_json::{json, Value};

use crate::bytes;
use crate::downloads::Session;
use crate::media_box::{is_present, Media, DAY, PATIENCE};
use crate::media_cleanup::seconds_now;
use crate::media_contents::{names, optional, raw};
use crate::media_files::payload;
use crate::migration::{age, encrypting, files_in, migrate, read, scanned, set_key, TestVolume};

const KEY: MediaEncryptionKey = MediaEncryptionKey { id: 5, key: [3; 32] };
const HOUR: u64 = 3600;

fn wait_for_next_second() {
    let time = SystemTime::now().duration_since(UNIX_EPOCH).expect("time");
    thread::sleep(Duration::from_secs(time.as_secs() + 1) - time + Duration::from_millis(20));
}

fn header(path: &str) -> Value {
    optional(fs::read(path).ok().map(|data| data[..data.len().min(8)].to_vec()))
}

fn inode(path: &str) -> Value {
    json!(fs::symlink_metadata(path).ok().map(|file| file.ino()))
}

fn seen(media: &Media, paths: &[String]) -> Value {
    let each = |observe: &dyn Fn(&str) -> Value| paths.iter().map(|path| observe(path)).collect::<Vec<_>>();
    json!([each(&header), each(&inode), each(&|path| read(media, path))])
}

fn exact() -> TestVolume {
    TestVolume { slack: Some(0), ..TestVolume::default() }
}

fn plain(root: &str) -> Media {
    Media::reopen(&format!("{root}/media"), false)
}

fn sealed(root: &str) -> Media {
    let media = encrypting(&format!("{root}/media"), KEY);
    media.store("sealed", vec![1; 100]);
    media
}

fn marker(media: &Media) -> String {
    media.path(MIGRATED_MARKER_NAME)
}

fn has_marker(media: &Media) -> Value {
    json!(is_present(&marker(media)))
}

fn keeps_links(root: &str) -> Vec<Value> {
    let (first, second, preview) = (payload(120_000, 1), payload(70, 2), payload(4000, 3));
    let media = plain(root);
    media.store("first", first);
    media.store("second", second);
    let link = media.files.complete_path("first", Some("jpg"));
    let preview = media.represent("first", "thumb", Lifetime::General, preview).expect("preview");
    let before = [&media.path("first"), &preview].map(|path| header(path));
    drop(media);
    let media = encrypting(&format!("{root}/media"), KEY);
    let result = migrate(&media, TestVolume::default());
    let paths = [media.path("first"), media.path("first.jpg"), media.path("second"), preview];
    let observed = seen(&media, &paths);
    let again = migrate(&media, TestVolume::default());
    vec![
        json!([link, paths[1]]),
        json!(before),
        json!([result.encrypted, result.failed]),
        observed[0].clone(),
        json!([observed[1][0], observed[1][1]]),
        observed[2].clone(),
        json!(names(&media.root)),
        json!([again.encrypted, again.already_encrypted]),
    ]
}

fn waits_for_users(root: &str) -> Vec<Value> {
    plain(root).store("kept", vec![1; 100]);
    let media = encrypting(&format!("{root}/media"), KEY);
    let observe = |media: &Media| json!([header(&media.path("kept")), read(media, &media.path("kept"))]);
    let keeper = media.files.keep("kept");
    let first = migrate(&media, TestVolume::default());
    let while_kept = observe(&media);
    drop(keeper);
    let second = migrate(&media, TestVolume::default());
    vec![json!(first.deferred), while_kept, json!(second.encrypted), observe(&media)]
}

fn removes_stale_partials(root: &str) -> Vec<Value> {
    let media = plain(root);
    Session::new(&media, "stale").store(0, vec![2; 1000]);
    Session::new(&media, "fresh").store(0, vec![3; 1000]);
    drop(media);
    let media = encrypting(&format!("{root}/media"), KEY);
    let fresh = media.path("fresh_partial");
    age(&media.path("stale_partial"), 8 * DAY);
    age(&fresh, 2 * HOUR);
    let result = migrate(&media, TestVolume::default());
    let ([stale, stale_meta], [partial, meta]) = (media.has_partial("stale"), media.has_partial("fresh"));
    vec![
        json!(result.stale_partials),
        json!(stale),
        json!(stale_meta),
        json!(partial),
        json!(meta),
        json!(media.contents.is_protected(&fresh)),
        json!(media.contents.read(&fresh) == Some(vec![3; 1000])),
    ]
}

fn removes_files_of_an_old_key(root: &str) -> Vec<Value> {
    let media = encrypting(&format!("{root}/media"), MediaEncryptionKey { id: 4, key: [9; 32] });
    let path = media.path("sealed");
    media.store("sealed", payload(5000, 5));
    let link = media.files.complete_path("sealed", Some("mp4")).expect("link");
    let preview = media.represent("sealed", "thumb", Lifetime::General, vec![4; 300]).expect("preview");
    let before = [&path, &preview].map(|path| header(path));
    drop(media);
    let media = encrypting(&format!("{root}/media"), KEY);
    let plain = media.path("plain");
    fs::write(&plain, payload(700, 6)).expect("file");
    let unreadable = read(&media, &path);
    let result = migrate(&media, TestVolume::default());
    let remaining = [&path, &link, &preview].map(|path| is_present(path));
    let converted = json!([read(&media, &plain), header(&plain)]);
    let is_suspended = media.files.is_suspended("sealed");
    media.store("sealed", payload(5000, 15));
    let stored = json!([header(&path), read(&media, &path)]);
    let file = media.files.file("sealed");
    let delivered = file.is_complete.then(|| read(&media, &file.path));
    vec![
        json!(before),
        unreadable,
        json!([result.unreadable, result.encrypted]),
        json!(remaining),
        converted,
        json!(is_suspended),
        stored,
        json!([if delivered.is_some() { "success" } else { "timedOut" }, delivered]),
    ]
}

fn waits_for_a_late_link(root: &str) -> Vec<Value> {
    plain(root).store("late", payload(4000, 8));
    let media = encrypting(&format!("{root}/media"), KEY);
    let paths = [media.path("late"), media.path("late.mp4")];
    let link = paths[1].clone();
    let volume = TestVolume::replacing(move |path| fs::hard_link(path, &link).expect("link"));
    let first = migrate(&media, volume);
    let before = seen(&media, &paths);
    let second = migrate(&media, TestVolume::default());
    vec![json!([first.deferred, first.encrypted]), before, json!(second.encrypted), seen(&media, &paths)]
}

fn keeps_partials_sparse(root: &str) -> Vec<Value> {
    const FAR: i64 = 48 << 20;
    let media = plain(root);
    let session = Session::new(&media, "sparse");
    session.store(0, payload(1000, 21));
    session.store(FAR, payload(1000, 22));
    drop(session);
    drop(media);
    let media = encrypting(&format!("{root}/media"), KEY);
    let partial = media.path("sparse_partial");
    let meta = format!("{partial}.meta");
    let part = |offset| optional(media.contents.reader(&partial).and_then(|reader| reader.read_part(offset, 1000)));
    let (before, old_meta) = (header(&partial), raw(&meta));
    let recent = migrate(&media, TestVolume::default());
    let after_recent = header(&partial);
    age(&partial, 2 * HOUR);
    let result = migrate(&media, TestVolume::default());
    let migrated = header(&partial);
    let new_meta = raw(&meta);
    let parts = json!([part(0), part(FAR)]);
    let file = fs::symlink_metadata(&partial).expect("file");
    let is_staged = is_present(&format!("{partial}.mbcopy"));
    Session::new(&media, "sparse").store(1000, payload(1000, 23));
    vec![
        json!(recent.deferred),
        json!([before, after_recent]),
        json!([result.encrypted, result.failed]),
        migrated,
        json!([old_meta, new_meta]),
        parts,
        json!([file.len(), file.blocks()]),
        json!(is_staged),
        header(&partial),
        json!([part(1000), part(0)]),
    ]
}

fn needs_a_key(root: &str) -> Vec<Value> {
    let media = plain(root);
    media.store("a", payload(500, 9));
    let path = media.path("a");
    let before = inode(&path);
    let counts = |result: Migrated| {
        json!([
            result.encrypted,
            result.already_encrypted,
            result.deferred,
            result.failed,
            result.stale_partials,
            result.unreadable,
            result.unchanged,
            result.watermark_lag
        ])
    };
    let first = counts(migrate(&media, TestVolume::default()));
    let (after_first, content) = (inode(&path), raw(&path));
    let keyed = plain(root);
    set_key(&keyed, Some(KEY));
    let second = counts(migrate(&keyed, TestVolume::default()));
    vec![json!([first, second]), json!([before, after_first, inode(&path)]), content, raw(&path)]
}

fn rows(files: &[LinkedNames]) -> Value {
    let row = |LinkedNames { names, metadata, .. }: &LinkedNames, primary: &str| {
        json!([names, metadata.dev(), metadata.ino(), metadata.len(), metadata.mtime(), metadata.mtime_nsec(), primary])
    };
    files.iter().map(|file| row(file, file.primary_name())).collect()
}

fn skips_internal_files(root: &str) -> Vec<Value> {
    let folder = format!("{root}/scan");
    let path = |name: &str| format!("{folder}/{name}");
    fs::create_dir_all(path("storage")).expect("folder");
    let created = ["resource", "resource.jpg", "resource_partial", "resource_partial.meta"];
    let hidden = [".encryption-configured", ".hidden", "x.mbtmp", "x.mbcopy"];
    created.iter().chain(&hidden).for_each(|name| fs::write(path(name), [1]).expect("file"));
    fs::hard_link(path("resource"), path("resource.link")).expect("link");
    let files = files_in(&folder, None);
    let mut found: Vec<_> = files.iter().flat_map(|file| &file.names).collect();
    found.sort();
    let linked = files.iter().find(|file| file.names.contains(&"resource".to_owned())).expect("linked file");
    let previews =
        LinkedNames { names: ["abc:thumb", "abc:thumb_partial"].map(str::to_owned).to_vec(), ..linked.clone() };
    vec![
        json!(found),
        json!(linked.names),
        json!(linked.primary_name()),
        json!(linked.owners(false)),
        json!(previews.owners(true)),
    ]
}

fn listed(folder: &str) -> Vec<LinkedNames> {
    let mut files = Vec::<LinkedNames>::new();
    for name in names(folder) {
        let metadata = fs::symlink_metadata(format!("{folder}/{name}")).expect("metadata");
        if !metadata.is_file() || name.starts_with('.') || is_scratch_name(&name) || name.ends_with(".meta") {
            continue;
        }
        match files.iter_mut().find(|file| file.metadata.ino() == metadata.ino()) {
            Some(file) => file.names.push(name),
            None => files.push(LinkedNames { folder: folder.to_owned(), names: vec![name], metadata }),
        }
    }
    files
}

fn finds_every_file(root: &str) -> Vec<Value> {
    let folder = format!("{root}/stream");
    let path = |name: &str| format!("{folder}/{name}");
    ["storage", "cache", "sub"].iter().for_each(|name| fs::create_dir_all(path(name)).expect("folder"));
    (0..600).for_each(|index| fs::write(path(&format!("file{index}")), vec![index as u8; index % 17]).expect("file"));
    let ordinary = ["a", "b", "c", "p_partial", "p_partial.meta", "q_partial", "abc:thumb", "abc:thumb_partial"];
    let hidden = [".encryption-configured", ".encryption-migrated", ".hidden", "x.mbtmp", "x.mbcopy", "sub/inner"];
    ordinary.iter().chain(&hidden).for_each(|name| fs::write(path(name), name).expect("file"));
    let links = [("a", "a.jpg"), ("b", "b.mp4"), ("b", "b.mov"), ("c", "sub/c.link"), ("file7", "file7.png")];
    links.iter().for_each(|(name, link)| fs::hard_link(path(name), path(link)).expect("link"));
    symlink(path("file1"), path("symlinked")).expect("link");
    let each = |files: &[LinkedNames]| files.iter().map(|file| rows(slice::from_ref(file))).collect::<Vec<_>>();
    let stopped = scanned(&folder, None, 10);
    let quiet = scanned(&folder, Some(i32::MAX.into()), usize::MAX);
    vec![
        rows(&listed(&folder)),
        json!([(); 4].map(|()| rows(&files_in(&folder, None)))),
        rows(&files_in(&folder, None)),
        json!([stopped.end, each(&stopped.files)]),
        json!([quiet.end, each(&quiet.files), quiet.unchanged]),
        rows(&files_in(&folder, Some(0))),
        rows(&files_in(&path("missing"), None)),
    ]
}

fn skips_unchanged_files(root: &str) -> Vec<Value> {
    plain(root).store("plain", payload(3000, 31));
    let media = encrypting(&format!("{root}/media"), KEY);
    (0..5).for_each(|index| _ = media.store(&format!("sealed{index}"), payload(500, 40 + index)));
    let before = has_marker(&media);
    wait_for_next_second();
    let full = migrate(&media, exact());
    let after = has_marker(&media);
    wait_for_next_second();
    let second = migrate(&media, exact());
    let quiet = migrate(&media, exact());
    plain(root).store("late", payload(800, 32));
    let [late, overwritten, first] = ["late", "sealed3", "plain"].map(|name| media.path(name));
    fs::write(&overwritten, payload(500, 33)).expect("file");
    let headers = [&late, &overwritten].map(|path| header(path));
    let found = migrate(&media, exact());
    vec![
        before,
        json!([full.encrypted, full.already_encrypted, full.unchanged, full.watermark_lag]),
        after,
        json!([second.encrypted, second.already_encrypted, second.unchanged]),
        json!([
            quiet.encrypted,
            quiet.already_encrypted,
            quiet.deferred,
            quiet.failed,
            quiet.stale_partials,
            quiet.unreadable,
            quiet.unchanged,
            quiet.watermark_lag
        ]),
        json!(headers),
        json!([found.encrypted, found.unchanged]),
        json!([&late, &overwritten, &first].map(|path| read(&media, path))),
    ]
}

fn binds_the_watermark(root: &str) -> Vec<Value> {
    let (cipher, other) = (MediaCipher::new(&KEY), MediaCipher::new(&MediaEncryptionKey { id: KEY.id, key: [7; 32] }));
    let decoded = |cipher: &MediaCipher, bytes: &[u8]| cipher.watermark(Marker::Migrated, bytes);
    let written = |watermark| json!([watermark, decoded(&cipher, &cipher.marker(Marker::Migrated, watermark))]);
    let sample = cipher.marker(Marker::Migrated, 1_700_000_000);
    let damaged = [0, 8, 9, 12, 16, 23, 24, 55].map(|index| {
        let mut damaged = sample;
        damaged[index] ^= 1;
        json!([index, decoded(&cipher, &damaged)])
    });
    let media = sealed(root);
    let now = seconds_now();
    let future = now + 1000;
    let wrote_future = write_migration_watermark(&media.root, &cipher, future).is_ok();
    let read_future = migration_watermark(&media.root, &cipher, now);
    let unchanged = migrate(&media, TestVolume::default()).unchanged;
    let wrote_other = write_migration_watermark(&media.root, &other, future).is_ok();
    let read_other = migration_watermark(&media.root, &cipher, now + 2000);
    let result = migrate(&media, TestVolume::default());
    let rewritten = fs::read(marker(&media)).expect("marker");
    vec![
        json!(sample.len()),
        written(1_700_000_000),
        written(-5),
        json!(decoded(&other, &sample)),
        json!(damaged),
        json!([55, decoded(&cipher, &sample[..55])]),
        json!(files_in(&media.root, None).iter().all(|file| !file.names.contains(&MIGRATED_MARKER_NAME.to_owned()))),
        json!(wrote_future),
        json!([now, future, read_future]),
        json!(unchanged),
        json!(wrote_other),
        json!([now + 2000, future, read_other]),
        json!(result.unchanged),
        json!(result.already_encrypted),
        json!(decoded(&cipher, &rewritten)),
        json!(decoded(&other, &rewritten)),
        json!(is_present(&format!("{}.mbtmp", marker(&media)))),
    ]
}

fn keeps_the_watermark_when_stopped(root: &str) -> Vec<Value> {
    let media = sealed(root);
    let marker = marker(&media);
    wait_for_next_second();
    let first = migrate(&media, exact());
    let earlier = raw(&marker);
    drop(media);
    let media = plain(root);
    (0..3).for_each(|index| _ = media.store(&format!("late{index}"), payload(400, 50 + index)));
    drop(media);
    wait_for_next_second();
    let media = encrypting(&format!("{root}/media"), KEY);
    let released = Arc::downgrade(&media.files);
    let held = Arc::new(Mutex::new(Some(media)));
    let (owner, (during, seen)) = (held.clone(), channel());
    let path = marker.clone();
    let volume = TestVolume {
        slack: Some(0),
        ..TestVolume::replacing(move |_| {
            let _ = during.send(raw(&path));
            drop(owner.lock().expect("owner").take());
        })
    };
    let files = released.upgrade().expect("files");
    let (done, result) = channel();
    files.encrypt_stored_files(volume, move |migrated| _ = done.send(migrated));
    drop(files);
    let interrupted = result.recv_timeout(PATIENCE).expect("migration");
    let is_released = held.lock().expect("owner").is_none() && released.upgrade().is_none();
    let after = raw(&marker);
    let media = encrypting(&format!("{root}/media"), KEY);
    let finished = migrate(&media, exact());
    let headers = [0, 1, 2].map(|index| header(&media.path(&format!("late{index}"))));
    vec![
        json!(first.already_encrypted),
        json!((!is_released).then_some("held")),
        json!(interrupted.encrypted),
        json!([earlier, seen.recv_timeout(PATIENCE).expect("marker"), after, raw(&marker)]),
        json!([finished.encrypted, finished.already_encrypted, finished.unchanged]),
        json!(headers),
    ]
}

fn returns_to_deferred_files(root: &str) -> Vec<Value> {
    let media = plain(root);
    media.store("kept", vec![5; 300]);
    Session::new(&media, "young").store(0, vec![6; 1000]);
    drop(media);
    wait_for_next_second();
    let media = encrypting(&format!("{root}/media"), KEY);
    let keeper = media.files.keep("kept");
    let first = migrate(&media, exact());
    let before = header(&media.path("kept"));
    wait_for_next_second();
    wait_for_next_second();
    drop(keeper);
    let later = SystemTime::now() + Duration::from_secs(2 * HOUR);
    let second = migrate(&media, TestVolume { slack: Some(0), ..TestVolume::at(later) });
    vec![
        json!(first.deferred),
        before,
        json!(second.encrypted),
        json!(second.unchanged),
        read(&media, &media.path("kept")),
        read(&media, &media.path("young_partial")),
    ]
}

fn repeats_a_failed_scan(root: &str) -> Vec<Value> {
    let media = sealed(root);
    let mut output = Vec::new();
    for (index, (folder, mode)) in
        [("short-cache", Some(0)), ("cache", Some(0o444)), ("cache", None)].iter().enumerate()
    {
        let _ = fs::remove_file(marker(&media));
        let folder = media.path(folder);
        let path = format!("{folder}/hidden{index}:thumb");
        fs::write(&path, [0x42; 500]).expect("file");
        wait_for_next_second();
        let set_mode = |mode| fs::set_permissions(&folder, Permissions::from_mode(mode)).expect("permissions");
        let failed = match mode {
            Some(mode) => {
                set_mode(*mode);
                migrate(&media, exact())
            }
            None => migrate(&media, TestVolume { slack: Some(0), ..TestVolume::unreadable() }),
        };
        set_mode(0o755);
        let (after, unchanged_header) = (has_marker(&media), header(&path));
        wait_for_next_second();
        let restored = migrate(&media, exact());
        output.push(json!([
            failed.watermark_lag,
            after,
            unchanged_header,
            restored.unchanged,
            restored.watermark_lag,
            header(&path),
            read(&media, &path)
        ]));
    }
    fs::remove_dir_all(media.path("short-cache")).expect("folder");
    output.push(json!(migrate(&media, exact()).watermark_lag));
    output.push(has_marker(&media));
    output
}

fn finds_renamed_files(root: &str) -> Vec<Value> {
    let probed = format!("{root}/probe");
    fs::create_dir(&probed).expect("folder");
    let follows = SystemVolume.renaming_changes_time(&probed);
    let left = names(&probed);
    let follows_missing = SystemVolume.renaming_changes_time(&format!("{probed}/missing"));
    let started = Instant::now();
    let follows_again = SystemVolume.renaming_changes_time(&probed);
    let waits = usize::from(started.elapsed() > Duration::from_millis(900));
    let media = sealed(root);
    let outside = format!("{root}/outside");
    fs::create_dir(&outside).expect("folder");
    let prepare = |name: &str, seed| {
        fs::write(format!("{outside}/{name}"), payload(600, seed)).expect("file");
        wait_for_next_second();
    };
    let publish = |name: &str| {
        wait_for_next_second();
        fs::rename(format!("{outside}/{name}"), media.path(name)).expect("file");
    };
    let unproven = || TestVolume { slack: Some(0), follows_renames: Some(false), ..TestVolume::default() };
    prepare("first", 61);
    let lag = migrate(&media, exact()).watermark_lag;
    publish("first");
    let renamed = migrate(&media, exact());
    let first = read(&media, &media.path("first"));
    let before = has_marker(&media);
    prepare("second", 62);
    let full = migrate(&media, unproven());
    let after = has_marker(&media);
    publish("second");
    let found = migrate(&media, unproven());
    vec![
        json!(follows),
        json!(left),
        json!(follows_missing),
        json!(follows_again),
        json!(vec!["waited"; waits]),
        json!(SystemVolume.is_local(&probed)),
        json!(lag),
        json!(renamed.encrypted),
        json!(renamed.unchanged),
        first,
        before,
        json!(full.unchanged),
        json!(full.already_encrypted),
        json!(full.watermark_lag),
        after,
        json!(found.encrypted),
        json!(found.unchanged),
        json!(found.watermark_lag),
        read(&media, &media.path("second")),
    ]
}

fn finds_files_behind_the_scan(root: &str) -> Vec<Value> {
    let media = sealed(root);
    let (preview, late) = (media.path("cache/sealed:thumb"), media.path("late"));
    fs::write(&preview, [2; 300]).expect("file");
    wait_for_next_second();
    let written = late.clone();
    let volume = TestVolume::replacing(move |path| {
        if path == preview {
            fs::write(&written, payload(700, 71)).expect("file");
            wait_for_next_second();
        }
    });
    let first = migrate(&media, TestVolume { slack: Some(0), ..volume });
    let after = header(&late);
    let second = migrate(&media, exact());
    vec![json!(first.encrypted), json!(first.watermark_lag), after, json!(second.encrypted), read(&media, &late)]
}

fn keeps_two_seconds(root: &str) -> Vec<Value> {
    let media = sealed(root);
    (0..3).for_each(|_| wait_for_next_second());
    let first = migrate(&media, TestVolume::default());
    let recent = media.path("recent");
    fs::write(&recent, payload(400, 81)).expect("file");
    let second = migrate(&media, TestVolume::default());
    vec![
        json!(SystemVolume.watermark_slack()),
        json!(first.already_encrypted),
        json!(first.watermark_lag),
        json!(second.unchanged),
        json!(second.encrypted),
        read(&media, &recent),
    ]
}

fn rejects_a_moved_clock(root: &str) -> Vec<Value> {
    const LATER: Duration = Duration::from_millis(500);
    let media = sealed(root);
    let wall = seconds_now() * 1_000_000_000;
    let run = |step: i64| {
        let _ = fs::remove_file(marker(&media));
        let (sender, samples) = channel();
        let started = Cell::new(None::<Instant>);
        let clock = move || {
            let sample = match started.get() {
                None => {
                    started.set(Some(Instant::now()));
                    (wall, 0)
                }
                Some(started) => {
                    thread::sleep(LATER);
                    let halves = started.elapsed().as_millis() / LATER.as_millis();
                    (wall + step, halves as i64 * LATER.as_nanos() as i64)
                }
            };
            let _ = sender.send([sample.0, sample.1]);
            UNIX_EPOCH + Duration::from_nanos(sample.0 as u64)
        };
        let result = migrate(&media, TestVolume { clock: Some(Box::new(clock)), ..TestVolume::default() });
        let samples: Vec<_> = samples.try_iter().collect();
        json!([step, samples, result.already_encrypted, result.watermark_lag, has_marker(&media)])
    };
    [5_000_000_000, -5_000_000_000, 500_000_000].map(run).to_vec()
}

fn needs_one_device(root: &str) -> Vec<Value> {
    let device = |path: &str| json!(fs::metadata(path).ok().map(|folder| folder.dev()));
    let observe = |paths: Vec<String>| {
        let devices: Vec<_> = paths.iter().map(|path| device(path)).collect();
        json!([share_device(&paths), devices])
    };
    let same = observe(vec![root.to_owned(), format!("{root}/missing"), format!("{root}/..")]);
    let other = observe(vec![root.to_owned(), "/dev".to_owned()]);
    let media = sealed(root);
    let lag = migrate(&media, TestVolume::default()).watermark_lag;
    let before = has_marker(&media);
    let folder = media.path("short-cache");
    fs::remove_dir_all(&folder).and_then(|()| symlink("/dev", &folder)).expect("link");
    let path = media.path("plain");
    fs::write(&path, payload(300, 91)).expect("file");
    let result = migrate(&media, TestVolume::default());
    vec![
        same,
        other,
        json!(lag),
        before,
        json!(result.unchanged),
        json!(result.already_encrypted),
        json!(result.encrypted),
        json!(result.watermark_lag),
        has_marker(&media),
        read(&media, &path),
    ]
}

fn needs_a_local_volume(root: &str) -> Vec<Value> {
    let media = sealed(root);
    wait_for_next_second();
    let lag = migrate(&media, exact()).watermark_lag;
    let before = has_marker(&media);
    let ((asked, folders), (probed, probes)) = (channel(), channel());
    let volume = TestVolume {
        slack: Some(0),
        is_local: Some(false),
        follows_renames: Some(true),
        asked: Some([asked, probed]),
        ..TestVolume::default()
    };
    let result = migrate(&media, volume);
    vec![
        json!(lag),
        before,
        json!([folders.try_iter().collect::<Vec<_>>(), media.root]),
        json!(probes.try_iter().collect::<Vec<_>>()),
        json!(result.unchanged),
        json!(result.already_encrypted),
        json!(result.watermark_lag),
        has_marker(&media),
    ]
}

pub fn edge_cases(root: &str, op: &[Value]) -> Vec<Value> {
    let count = |index: usize| op[index].as_u64().expect("count") as usize;
    let (data, previews, links, blocked) = (bytes(&op[2]), count(3), count(4), count(5));
    let is_shared = share_device(&[root.to_owned(), "/dev".to_owned()]);
    let locked = format!("{root}/locked");
    fs::create_dir(&locked).and_then(|()| fs::set_permissions(&locked, Permissions::from_mode(0o500))).expect("folder");
    let follows = SystemVolume.renaming_changes_time(&locked);
    let key = MediaEncryptionKey { id: 73, key: [73; 32] };
    let (events, replaced) = channel();
    let volume = |work: Box<dyn Fn() + Send>| {
        let events = events.clone();
        TestVolume::replacing(move |path| {
            let _ = events.send(path.rsplit('/').next().map(str::to_owned));
            work();
        })
    };
    let first = encrypting(&format!("{root}/first"), key.clone());
    let preview = first.path("cache/res:0");
    fs::write(&preview, &data).expect("file");
    (1..previews).for_each(|index| fs::hard_link(&preview, first.path(&format!("cache/res:{index}"))).expect("link"));
    let files = Arc::downgrade(&first.files);
    let suspend = move || files.upgrade().expect("files").suspend(["res"]);
    let deferred = migrate(&first, volume(Box::new(suspend)));
    let prior = raw(&preview);
    let second = encrypting(&format!("{root}/second"), key);
    let primary = second.path("res");
    fs::write(&primary, &data).expect("file");
    let names: Vec<_> = (0..links).map(|index| format!("{primary}_{index:04}")).collect();
    names.iter().for_each(|name| fs::hard_link(&primary, name).expect("link"));
    let blocker = format!("{}.mbcopy", names[blocked]);
    let folder = blocker.clone();
    let encrypted = migrate(&second, volume(Box::new(move || fs::create_dir(&folder).expect("folder"))));
    let missing: Vec<_> = (0..links).filter(|index| !is_present(&names[*index])).collect();
    let link_count = fs::metadata(&primary).expect("file").nlink();
    let removed = fs::remove_dir(blocker).map_or(-1, |()| 0);
    let staged: Vec<_> =
        crate::media_contents::names(&second.root).into_iter().filter(|name| is_scratch_name(name)).collect();
    vec![
        json!(is_shared),
        json!(follows),
        json!(deferred.deferred),
        json!(deferred.encrypted),
        json!(encrypted.encrypted),
        json!(replaced.try_iter().collect::<Vec<_>>()),
        prior,
        json!(missing),
        json!(link_count),
        json!(removed),
        json!(staged),
        read(&second, &primary),
    ]
}

pub fn checks(name: &str) -> Option<fn(&str) -> Vec<Value>> {
    Some(match name {
        "mig_encrypts_plain_keeps_links" => keeps_links,
        "mig_in_use_deferred" => waits_for_users,
        "mig_stale_removed_fresh_kept" => removes_stale_partials,
        "mig_replaced_key_removed" => removes_files_of_an_old_key,
        "mig_late_link_defers" => waits_for_a_late_link,
        "mig_fresh_partial_sparse" => keeps_partials_sparse,
        "mig_no_key_or_writes_off" => needs_a_key,
        "mig_internal_never_candidates" => skips_internal_files,
        "mig_streaming_scan_matches_full" => finds_every_file,
        "mig_completed_skips_unchanged" => skips_unchanged_files,
        "mig_watermark_key_clock" => binds_the_watermark,
        "mig_interrupted_keeps_watermark" => keeps_the_watermark_when_stopped,
        "mig_deferred_holds_watermark" => returns_to_deferred_files,
        "mig_failed_dir_read_no_watermark" => repeats_a_failed_scan,
        "mig_renamed_in_after_scan" => finds_renamed_files,
        "mig_written_behind_cursor" => finds_files_behind_the_scan,
        "mig_default_slack_two_seconds" => keeps_two_seconds,
        "mig_clock_step_no_watermark" => rejects_a_moved_clock,
        "mig_other_volume_no_watermark" => needs_one_device,
        "mig_non_local_no_watermark" => needs_a_local_volume,
        _ => return None,
    })
}

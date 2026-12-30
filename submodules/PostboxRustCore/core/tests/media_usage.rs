use std::fs::{self, File};
#[cfg(unix)]
use std::os::unix::fs::symlink;
#[cfg(windows)]
use std::os::windows::fs::symlink_file as symlink;
use std::sync::mpsc::{channel, RecvTimeoutError};
use std::sync::Arc;
use std::thread::sleep;
use std::time::{Duration, Instant, UNIX_EPOCH};
use std::{env, process};

use postbox_core::media_box::{Lifetime, MediaBox};
use postbox_core::media_contents::MediaContents;

const PATIENCE: Duration = Duration::from_secs(20);

fn with_media(name: &str, check: impl FnOnce(&str, &Arc<MediaBox>)) {
    let folder = env::temp_dir().join(format!("postbox-{name}-{}", process::id()));
    fs::create_dir_all(&folder).unwrap();
    let path = folder.to_str().unwrap();
    let media = MediaBox::new(path, false, &MediaContents::default());
    check(path, &media);
    for index in [media.index(), media.cache_index()] {
        index.wait(|_| ());
    }
    drop(media);
    let start = Instant::now();
    while let Err(error) = fs::remove_dir_all(&folder) {
        assert!(start.elapsed() < PATIENCE, "{error}");
        sleep(Duration::from_millis(10));
    }
}

fn ids(media: &MediaBox) -> Vec<String> {
    let page = media.index().wait(|index| index.as_ref().unwrap().page(None, 100).unwrap().0).unwrap();
    let mut names: Vec<_> = page.into_iter().map(|id| String::from_utf8(id).unwrap()).collect();
    names.sort();
    names
}

#[test]
fn a_partial_file_takes_the_space_it_has_on_the_disk() {
    with_media("usage", |folder, media| {
        fs::write(format!("{folder}/whole"), [0; 10]).unwrap();
        let partial = File::create(format!("{folder}/half_partial")).unwrap();
        partial.set_len(1 << 30).unwrap();
        partial.set_modified(UNIX_EPOCH + Duration::from_secs(1_700_000_000)).unwrap();
        symlink("whole", format!("{folder}/link")).unwrap();
        assert_eq!(media.space_used("whole"), 10);
        assert!(cfg!(windows) || media.space_used("half") < 1 << 20);
        assert_eq!(media.changed_at("half"), Some(1_700_000_000));
        assert_eq!((media.space_used("link"), media.space_used("none")), (0, 0));
        assert_eq!(media.changed_at("none"), None);
    });
}

#[test]
fn an_update_waits_while_the_index_is_paused_and_skips_files_of_its_own() {
    with_media("update", |folder, media| {
        for name in ["a", "a.mp4", "b_partial", "b_partial.meta", "c.mbtmp", ".unreadable-scanned"] {
            fs::write(format!("{folder}/{name}"), [1]).unwrap();
        }
        File::create(format!("{folder}/empty")).unwrap();
        media.index().later(|index| index.as_mut().unwrap().allow_transactions(false));
        let (done, is_done) = channel();
        let _update = media.update_index(5, false, move || done.send(()).unwrap());
        assert!(is_done.recv_timeout(Duration::from_millis(100)).is_err());
        assert!(ids(media).is_empty());
        media.index().later(|index| index.as_mut().unwrap().allow_transactions(true));
        is_done.recv_timeout(PATIENCE).unwrap();
        assert_eq!(ids(media), ["a", "a.mp4", "b"]);
    });
}

#[test]
fn an_update_that_is_dropped_ends_without_an_answer() {
    with_media("cancel", |folder, media| {
        fs::write(format!("{folder}/a"), [1]).unwrap();
        media.index().later(|index| index.as_mut().unwrap().allow_transactions(false));
        let (done, is_done) = channel::<()>();
        drop(media.update_index(5, false, move || done.send(()).unwrap()));
        media.index().later(|index| index.as_mut().unwrap().allow_transactions(true));
        assert!(is_done.recv_timeout(PATIENCE).is_err_and(|error| error == RecvTimeoutError::Disconnected));
    });
}

#[test]
fn an_update_ends_when_the_index_cannot_be_opened() {
    let folder = env::temp_dir().join(format!("postbox-closed-{}", process::id()));
    fs::create_dir_all(folder.join("storage/db/db_sqlite")).unwrap();
    with_media("closed", |folder, media| {
        fs::write(format!("{folder}/a"), [1]).unwrap();
        let (done, is_done) = channel();
        let _update = media.update_index(5, false, move || done.send(()).unwrap());
        is_done.recv_timeout(PATIENCE).unwrap();
    });
}

#[test]
fn media_whose_name_a_file_cannot_have_is_stored_and_purged() {
    with_media("names", |folder, media| {
        let names = ["cover-\"a\" <b> | c*", "cover-Re: Who?", "cover-end."];
        for name in names {
            let permit = media.permit(name).unwrap();
            media.store(&permit, vec![1, 2]).unwrap();
            media.store_representation(&permit, "small:2", Lifetime::General, vec![3]).unwrap();
            assert_eq!(media.read(name, 0..2), Some(vec![1, 2]));
        }
        let count = |name: &str| fs::read_dir(format!("{folder}/{name}")).unwrap().flatten().count();
        assert_eq!(count("cache"), names.len());
        let (done, is_done) = channel();
        let _update = media.update_index(5, false, move || done.send(()).unwrap());
        is_done.recv_timeout(PATIENCE).unwrap();
        assert_eq!(ids(media), names);

        let (done, is_done) = channel();
        media.purge(names, true, move || done.send(()).unwrap());
        is_done.recv_timeout(PATIENCE).unwrap();
        assert_eq!(count("cache"), 0);
        assert!(names.iter().all(|name| media.read(name, 0..2).is_none()));
    });
}

#[cfg(unix)]
#[test]
fn a_purge_that_leaves_a_file_stays_in_the_journal() {
    use std::os::unix::fs::PermissionsExt;

    with_media("locked", |folder, media| {
        let permit = media.permit("photo").unwrap();
        let path = media.store_representation(&permit, "small", Lifetime::General, vec![3]).unwrap();
        let set_mode = |mode| fs::set_permissions(format!("{folder}/cache"), fs::Permissions::from_mode(mode)).unwrap();
        for (mode, is_kept) in [(0o500, true), (0o700, false)] {
            set_mode(mode);
            let (done, is_done) = channel();
            media.purge(["photo"], true, move || done.send(()).unwrap());
            is_done.recv_timeout(PATIENCE).unwrap();
            assert_eq!(fs::metadata(&path).is_ok(), is_kept);
            assert_eq!(fs::metadata(format!("{folder}/.purge-journal/pending")).is_ok(), is_kept);
        }
    });
}

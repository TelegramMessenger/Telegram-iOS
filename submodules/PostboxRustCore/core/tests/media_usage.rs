use std::fs::{self, File};
use std::os::unix::fs::symlink;
use std::sync::mpsc::{channel, RecvTimeoutError};
use std::sync::Arc;
use std::time::{Duration, UNIX_EPOCH};
use std::{env, process};

use postbox_core::media_box::MediaBox;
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
    fs::remove_dir_all(folder).unwrap();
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
        assert!(media.space_used("half") < 1 << 20);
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

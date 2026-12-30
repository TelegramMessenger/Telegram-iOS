mod common;

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::Arc;
use std::{fs, thread};

use postbox_core::downloads::{Arrival, ArrivalSink, DownloadWatch, Priority, Status, Wanted};
use postbox_core::media_box::MediaBox;

use common::{with_media, PATIENCE};

struct Request {
    watch: Option<DownloadWatch>,
    sink: ArrivalSink,
    wanted: Receiver<Vec<Wanted>>,
    finished: Receiver<bool>,
}

fn request(media: &Arc<MediaBox>, id: &str) -> Request {
    let (sinks, sink) = channel();
    let (wants, wanted): (Sender<Vec<Wanted>>, _) = channel();
    let (finishes, finished) = channel();
    let loader = Box::new(move |sink| {
        sinks.send(sink).unwrap();
        Box::new(move |wanted: &[Wanted]| wants.send(wanted.to_vec()).unwrap()) as _
    });
    let watch = media.download(id, None, Priority::Default, loader, move |is_stored| finishes.send(is_stored).unwrap());
    Request { watch, sink: sink.recv_timeout(PATIENCE).unwrap(), wanted, finished }
}

#[cfg(unix)]
fn set_map_mode(folder: &str, mode: u32) {
    use std::os::unix::fs::PermissionsExt;
    fs::set_permissions(format!("{folder}/a_partial.meta"), fs::Permissions::from_mode(mode)).unwrap();
}

#[cfg(unix)]
#[test]
fn a_download_is_complete_when_its_last_map_cannot_be_saved() {
    with_media("last-map", |folder, media| {
        let (statuses, status) = channel();
        let _status = media.observe_status("a", None, move |status| statuses.send(status).unwrap());
        let request = request(media, "a");
        request.sink.send(Arrival::Size(20));
        request.sink.send(Arrival::Data { offset: 0, data: vec![7; 10], is_last: false });
        media.finish_writes();
        set_map_mode(folder, 0);
        request.sink.send(Arrival::Data { offset: 10, data: vec![7; 10], is_last: false });
        assert!(request.finished.recv_timeout(PATIENCE).unwrap());
        media.finish_writes();
        set_map_mode(folder, 0o600);
        assert_eq!(media.complete_path("a", None), Some(format!("{folder}/a")));
        assert_eq!(media.read("a", 0..20), Some(vec![7; 20]));
        assert_eq!(status.try_iter().last(), Some(Status::Local));
    });
}

#[cfg(unix)]
#[test]
fn a_failed_download_goes_on_where_it_stopped() {
    with_media("failed", |folder, media| {
        let _status = media.observe_status("a", None, |_| ());
        let first = request(media, "a");
        assert_eq!(first.wanted.recv_timeout(PATIENCE).unwrap()[0].range, 0..i64::MAX);
        first.sink.send(Arrival::Size(3000));
        first.sink.send(Arrival::Data { offset: 0, data: vec![7; 2000], is_last: false });
        media.finish_writes();
        set_map_mode(folder, 0);
        first.sink.send(Arrival::Data { offset: 2000, data: vec![7; 10], is_last: false });
        assert!(!first.finished.recv_timeout(PATIENCE).unwrap());
        set_map_mode(folder, 0o600);

        let second = request(media, "a");
        assert_eq!(second.wanted.recv_timeout(PATIENCE).unwrap()[0].range.start, 2010);
        second.sink.send(Arrival::Data { offset: 2010, data: vec![7; 990], is_last: false });
        assert!(second.finished.recv_timeout(PATIENCE).unwrap());
        assert_eq!(media.read("a", 0..3000), Some(vec![7; 3000]));
    });
}

#[test]
fn a_status_goes_on_after_the_end_of_the_download() {
    with_media("status", |_, media| {
        let (statuses, status) = channel();
        let watch = media.observe_status("a", Some(4), move |status| statuses.send(status).unwrap());
        for _ in 0..2 {
            let download = request(media, "a");
            download.sink.send(Arrival::Size(4));
            download.sink.send(Arrival::Data { offset: 0, data: vec![7; 4], is_last: false });
            assert!(download.finished.recv_timeout(PATIENCE).unwrap());
            assert!(media.remove("a", true));
        }
        drop(watch);
        media.finish_writes();
        let [none, loading, local] = [Status::Remote(0.0), Status::Loading(0.0), Status::Local];
        assert_eq!(status.iter().collect::<Vec<_>>(), [none, loading, local, none, loading, local, none]);
        assert!(media.open_downloads().is_empty());
    });
}

#[test]
fn a_reset_gives_no_short_part() {
    with_media("reset", |_, media| {
        let download = request(media, "a");
        let is_over = AtomicBool::new(false);
        thread::scope(|scope| {
            for _ in 0..4 {
                scope.spawn(|| {
                    while !is_over.load(Ordering::SeqCst) {
                        assert!(media.read("a", 0..1000).is_none_or(|data| data == [7; 1000]));
                    }
                });
            }
            for _ in 0..200 {
                download.sink.send(Arrival::Data { offset: 0, data: vec![7; 1000], is_last: false });
                download.sink.send(Arrival::Reset);
            }
            media.finish_writes();
            is_over.store(true, Ordering::SeqCst);
        });
    });
}

#[test]
fn a_part_that_was_deleted_is_loaded_again() {
    with_media("deleted", |folder, media| {
        let _status = media.observe_status("a", Some(2000), |_| ());
        let mut first = request(media, "a");
        first.sink.send(Arrival::Data { offset: 0, data: vec![7; 1000], is_last: false });
        media.finish_writes();
        first.watch = None;
        media.finish_writes();
        fs::remove_file(format!("{folder}/a_partial")).unwrap();
        fs::remove_file(format!("{folder}/a_partial.meta")).unwrap();
        let second = request(media, "a");
        assert_eq!(second.wanted.recv_timeout(PATIENCE).unwrap()[0].range.start, 0);
        second.sink.send(Arrival::Data { offset: 0, data: vec![7; 2000], is_last: true });
        assert!(second.finished.recv_timeout(PATIENCE).unwrap());
        assert_eq!(media.read("a", 0..2000), Some(vec![7; 2000]));
    });
}

#[test]
fn a_copy_replaces_what_a_crash_left() {
    with_media("copy", |folder, media| {
        fs::write(format!("{folder}/a.mbcopy"), b"con").unwrap();
        let download = request(media, "a");
        download.sink.send(Arrival::Copy(Box::new(|path| {
            fs::File::create_new(path)?;
            fs::write(path, b"content")
        })));
        assert!(download.finished.recv_timeout(PATIENCE).unwrap());
        assert_eq!(media.read("a", 0..7).as_deref(), Some(&b"content"[..]));
    });
}

mod common;

use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::Arc;

use postbox_core::downloads::{Arrival, ArrivalSink, DownloadWatch, Priority, Status, Wanted};
use postbox_core::media_box::MediaBox;

use common::{with_media, PATIENCE};

struct Request {
    _watch: Option<DownloadWatch>,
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
    Request { _watch: watch, sink: sink.recv_timeout(PATIENCE).unwrap(), wanted, finished }
}

#[cfg(unix)]
#[test]
fn a_failed_download_goes_on_where_it_stopped() {
    use std::fs::{set_permissions, Permissions};
    use std::os::unix::fs::PermissionsExt;

    with_media("failed", |folder, media| {
        let _status = media.observe_status("a", None, |_| ());
        let first = request(media, "a");
        assert_eq!(first.wanted.recv_timeout(PATIENCE).unwrap()[0].range, 0..i64::MAX);
        first.sink.send(Arrival::Size(3000));
        first.sink.send(Arrival::Data { offset: 0, data: vec![7; 2000], is_last: false });
        media.finish_writes();
        let set_mode = |mode| {
            let meta = format!("{folder}/a_partial.meta");
            set_permissions(meta, Permissions::from_mode(mode)).unwrap();
        };
        set_mode(0);
        first.sink.send(Arrival::Data { offset: 2000, data: vec![7; 10], is_last: false });
        assert!(!first.finished.recv_timeout(PATIENCE).unwrap());
        set_mode(0o600);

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

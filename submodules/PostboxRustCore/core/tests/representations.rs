mod common;

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::Arc;
use std::{fs, thread};

use postbox_core::media_box::{Lifetime, MediaBox};
use postbox_core::representations::{Event, Part, PartSink, Place, Request, Watch};

use common::with_media;

fn place() -> Place {
    Place::Representation { id: "a".into(), name: "small".into(), lifetime: Lifetime::General }
}

fn preview(media: &Arc<MediaBox>, sinks: &Sender<PartSink>) -> (Option<Watch>, Receiver<Event>) {
    let (events, event) = channel();
    let request = Request { place: place(), extension: None, is_complete_only: true };
    let sinks = sinks.clone();
    let maker = Box::new(move |sink| {
        sinks.send(sink).unwrap();
        Box::new(()) as _
    });
    (media.representation(request, Some(maker), move |shown| drop(events.send(shown))), event)
}

fn complete_sizes(events: &Receiver<Event>) -> Vec<u64> {
    let size = |event| match event {
        Event::File(file) => file.is_complete.then_some(file.size),
        Event::Finished => None,
    };
    events.try_iter().filter_map(size).collect()
}

#[test]
fn a_preview_is_made_once() {
    with_media("preview", |_, media| {
        let (sinks, sink) = channel();
        let (_first, first) = preview(media, &sinks);
        media.finish_writes();
        let maker = sink.recv().unwrap();
        maker.send(Part::Data(b"content".to_vec()));
        let (goes_on, waits) = channel::<()>();
        media.later(move |_| waits.recv().unwrap());
        maker.send(Part::Done);
        let (_second, second) = preview(media, &sinks);
        goes_on.send(()).unwrap();
        media.finish_writes();
        assert!(sink.try_recv().is_err());
        assert_eq!([complete_sizes(&first), complete_sizes(&second)], [[7], [7]]);
    });
}

#[test]
fn a_copied_file_shows_up_whole() {
    with_media("whole", |folder, media| {
        const SIZE: usize = 20_000_000;
        let source = format!("{folder}/source");
        fs::write(&source, vec![7; SIZE]).unwrap();
        let is_over = AtomicBool::new(false);
        thread::scope(|scope| {
            scope.spawn(|| {
                while !is_over.load(Ordering::SeqCst) {
                    let file = media.file("a");
                    assert!(!file.is_complete || file.size == SIZE as u64);
                }
            });
            media.copy_in(&media.permit("a").unwrap(), &source).unwrap();
            is_over.store(true, Ordering::SeqCst);
        });
        assert!(media.copy_in(&media.permit("a").unwrap(), &source).is_err());
    });
}

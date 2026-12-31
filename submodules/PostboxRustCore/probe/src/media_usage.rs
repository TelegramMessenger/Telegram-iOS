use std::fs;
use std::sync::mpsc::channel;
use std::thread;
use std::time::Duration;

use postbox_core::media_index::{MediaReference, NewMedia, ResourceId};
use serde_json::{json, Value};

use crate::media_box::{Media, PATIENCE};
use crate::{bytes, hex};

const PAGE: usize = 2000;
const STALE: usize = 200;
const LISTING: Duration = Duration::from_millis(50);

fn ids(media: &Media) -> Vec<ResourceId> {
    let page = media.files.index().wait(|index| index.as_ref().expect("index").page(None, PAGE).expect("page"));
    page.expect("ids").0
}

pub fn updated(root: &str, op: &[Value]) -> Vec<Value> {
    let media = Media::reopen(root, false);
    let missing = (0..1000).map(|number| format!("gone-{number}").into_bytes()).chain([vec![0xff]]);
    let reference = MediaReference { peer: 0, namespace: 0, message: 0 };
    let item = |id| NewMedia { reference, id, content_type: 5, size: 1 };
    let items: Vec<_> = missing.map(item).collect();
    media.files.index().later(move |index| index.as_mut().expect("index").add_all(&items).expect("items"));
    media.store("audit", bytes(&op[2]));
    let before = ids(&media).len();
    let (done, is_done) = channel();
    let update = media.files.update_index(5, true, move || _ = done.send(()));
    is_done.recv_timeout(PATIENCE).expect("update");
    drop(update);
    let after: Vec<_> = ids(&media).iter().map(|id| hex(id)).collect();
    let size = media.files.index().wait(|index| index.as_ref().expect("index").total_size());
    vec![json!(before), json!(after), json!(size)]
}

pub fn cancelled(root: &str) -> Vec<Value> {
    let media = Media::reopen(root, true);
    let paths: Vec<_> = (0..STALE).map(|number| media.path(&format!("stale{number:03}_partial"))).collect();
    paths.iter().for_each(|path| fs::write(path, []).expect("file"));
    let files = media.files.clone();
    let mut removal = None;
    media.while_blocked(|| {
        removal = Some(thread::spawn(move || files.remove_stale_partials(i64::MAX)));
        thread::sleep(LISTING);
        paths.iter().step_by(2).for_each(|path| fs::remove_file(path).expect("vanished file"));
    });
    let removed = removal.expect("thread").join().expect("removal");
    fs::write(media.path("item1"), [1, 2, 3, 4]).expect("file");
    for (wait, is_gentle) in [(120, true)].into_iter().chain((0..160).map(|number| (number % 4, false))) {
        let update = media.files.update_index(0, is_gentle, || ());
        thread::sleep(Duration::from_millis(wait));
        drop(update);
    }
    vec![json!(removed), json!(hex(&fs::read(media.path("item1")).expect("file")))]
}
